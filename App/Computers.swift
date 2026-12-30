import SwiftUI

struct Computer: Identifiable, Equatable, Codable, Hashable {
    var id: String; var label: String; var urls: [String]; var conductor: Bool
    init(_ j: JSON) {
        id = j.b("self") ? "" : j.s("id") ?? ""; label = j.s("label") ?? ""; urls = j.strings("urls"); conductor = j.s("kind") == "conductor"
    }
    var main: Bool { id.isEmpty }
    var connected: Bool { main || !urls.isEmpty }
}

@MainActor @Observable
final class FarComputer {
    var pc: Computer
    let api: API
    var tabs: [Tab] = []
    var repos: [Repo] = []
    var models: [FavModel] = []
    var efforts: [String: [String]] = [:]
    var off = false
    var denied = false
    var why: String { denied ? "нет доступа" : "нет связи" }
    @ObservationIgnored private var fails = 0
    @ObservationIgnored private var saved = Date.distantPast
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private let changed: () -> Void

    init(_ pc: Computer, changed: @escaping () -> Void) {
        self.pc = pc; self.changed = changed
        api = API(lost: "\(pc.label): нет связи")
        if let r = cached("tabs") { tabs = parse(r) }
        if let r = cached("repos") { repos = r.a("repos").map(Repo.init) }
        if let r = cached("models") { setModels(r) }
    }

    private func file(_ what: String) -> URL {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("pc-\(pc.id)-\(what).json")
    }
    private func cached(_ what: String) -> JSON? {
        (try? Data(contentsOf: file(what))).flatMap { (try? JSONSerialization.jsonObject(with: $0)) as? JSON }
    }
    private func keep(_ what: String, _ r: JSON) {
        let f = file(what)
        if let d = try? JSONSerialization.data(withJSONObject: r) { Task.detached(priority: .utility) { try? d.write(to: f, options: .atomic) } }
    }
    private func parse(_ r: JSON) -> [Tab] { r.a("tabs").map { var t = Tab($0); t.pc = pc.id; return t } }
    private func setModels(_ r: JSON) {
        models = r.a("models").map(FavModel.init); efforts = (r["efforts"] as? [String: [String]]) ?? [:]
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in
            await self?.loadLists()
            while !Task.isCancelled {
                await self?.load()
                try? await Task.sleep(for: .seconds(self?.off == true ? 6 : 3))
            }
        }
    }
    func stop() { loop?.cancel(); loop = nil }

    private func connect() async {
        for u in pc.urls.compactMap(API.normalize) {
            do {
                if try await api.get("/api/tabs", on: u, timeout: 8)["tabs"] != nil { api.base = u; denied = false; return }
            } catch let e as APIError { denied = e.status == 403 } catch {}
        }
    }

    func load() async {
        if api.base == nil { await connect() }
        guard api.base != nil else { if !Task.isCancelled { lost() }; return }
        do {
            let r = try await api.get("/api/tabs", timeout: 10)
            let fresh = parse(r), was = off
            fails = 0; off = false; denied = false
            if fresh != tabs || was { tabs = fresh; changed() }
            if Date.now.timeIntervalSince(saved) > 30 { saved = .now; keep("tabs", ["tabs": r.a("tabs")]) }
            if was || repos.isEmpty { await loadLists() }
        } catch is CancellationError {} catch {
            denied = (error as? APIError)?.status == 403
            lost()
        }
    }
    private func lost() {
        fails += 1
        if fails >= 2 || api.base == nil, !off { off = true; changed() }
        if off { api.base = nil }
    }

    func loadLists() async {
        if api.base == nil { await connect() }
        if let r = try? await api.get("/api/repos"), !r.a("repos").isEmpty { repos = r.a("repos").map(Repo.init); keep("repos", r) }
        if let r = try? await api.get("/api/models"), !r.a("models").isEmpty { setModels(r); keep("models", r) }
    }
}

extension AppModel {
    func far(_ pc: String) -> FarComputer? { pc.isEmpty ? nil : others[pc] }

    func api(pc: String) -> API { pc.isEmpty ? api : far(pc)?.api ?? Self.gone }
    private static let gone = API(lost: "этого компьютера больше нет в списке")

    func pc(_ sid: String) -> String { home[now(sid)] ?? "" }
    func api(sid: String) -> API { api(pc: pc(sid)) }

    func pcLabel(_ pc: String) -> String { computers.count > 1 ? computers.first { $0.id == pc }?.label ?? "" : "" }

    var shownPc: String { computers.contains { $0.id == listPc } ? listPc : "" }
    var listed: [Tab] { let pc = shownPc; return tabs.filter { $0.pc == pc } }
    func offText(_ pc: String) -> String { far(pc)?.why ?? "нет связи" }
    func isOff(_ pc: String) -> Bool { pc.isEmpty ? linkError != nil : far(pc)?.off ?? true }

    func canNotify(_ t: Tab) -> Bool { t.pc.isEmpty }
    func models(pc: String) -> [FavModel] { far(pc)?.models ?? models }
    func efforts(pc: String) -> [String: [String]] { far(pc)?.efforts ?? efforts }
    func catalog(pc: String) -> [CatalogModel] { pc.isEmpty ? catalog : [] }
    func repos(pc: String) -> [Repo] { far(pc)?.repos ?? repos }
}

struct ComputerMenu: View {
    @Environment(AppModel.self) private var model
    @Binding var pc: String

    var body: some View {
        Menu {
            ForEach(model.computers) { c in
                let why = !c.connected ? "не подключён" : model.isOff(c.id) && !c.main ? model.offText(c.id) : ""
                Button { pc = c.id } label: {
                    if c.id == pc { Label(c.label, systemImage: "checkmark") } else { Text(c.label) }
                    if !why.isEmpty { Text(why) }
                }
                .disabled(!why.isEmpty)
            }
        } label: {
            HStack(spacing: 5) {
                Image(systemName: "desktopcomputer").font(.system(size: 12, weight: .medium))
                Text(model.pcLabel(pc) + (!pc.isEmpty && model.isOff(pc) ? " · " + model.offText(pc) : "")).font(.ui(14.5)).lineLimit(1)
                Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
            }
            .foregroundStyle(Theme.dim)
        }
    }
}

private struct ChatComputerKey: EnvironmentKey { static let defaultValue = "" }
extension EnvironmentValues {
    var chatComputer: String { get { self[ChatComputerKey.self] } set { self[ChatComputerKey.self] = newValue } }
}
