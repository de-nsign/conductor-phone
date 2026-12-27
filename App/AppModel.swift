import SwiftUI

struct DocRef: Hashable { var path: String; var base: String = ""; var sid: String? = nil; var ws: String? = nil; var pc = "" }

enum Route: Hashable {
    case chat(String)
    case new(ws: String? = nil, repo: String? = nil, pc: String? = nil)
    case history
    case doc(DocRef)
}

struct Pic: Codable, Equatable { var file: String; var name: String; var ws: String; var mention: String? = nil }

struct Parcel { var typed: String; var up: [Pic] = []; var voice: String? = nil; var mode = "steer" }

enum Keep {
    static let dir: URL = {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("out", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }()
    static func url(_ name: String) -> URL { dir.appendingPathComponent(name) }
    static func save(_ d: Data) -> String? {
        let n = UUID().uuidString + ".jpg"
        return (try? d.write(to: url(n), options: .atomic)) == nil ? nil : n
    }

    static func take(_ from: URL) -> String? {
        let n = UUID().uuidString + ".m4a"
        return (try? FileManager.default.moveItem(at: from, to: url(n))) == nil ? nil : n
    }
    static func drop(_ name: String) { if !name.isEmpty { try? FileManager.default.removeItem(at: url(name)) } }
    static func sweep(_ keep: Set<String>) {
        for n in (try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? [] where !keep.contains(n) { drop(n) }
    }
}

struct Outgoing: Identifiable, Codable, Equatable {
    var id: String
    var path: String
    var sid: String?
    var pc: String?
    var text: String
    var typed: String
    var files: [String]
    var body: [String: String]
    var draft: String
    var at: Double
    var state: String = "up"
    var json: String? = nil
    var why: String? = nil
    var up: [Pic]? = nil
    var voice: String? = nil
    var payload: JSON {
        var b: JSON = json.flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? JSON } ?? body
        b["key"] = id
        if path == "/api/new" { b["ack"] = "1" }
        return b
    }
    var norm: String { AppModel.norm(text.isEmpty ? typed : text) }

    var shown: String { [norm, voice == nil ? "" : "🎤 голосовое"].filter { !$0.isEmpty }.joined(separator: " ") }
    var names: [String] { up?.map(\.name) ?? files }
}

@MainActor @Observable
final class AppModel {
    let api = API()
    @ObservationIgnored private(set) lazy var voice = Voice(api: api) { [weak self] in self?.metric($0) }

    var tabs: [Tab] = []
    @ObservationIgnored private var own: [Tab] = []
    private(set) var computers: [Computer] = []
    private(set) var others: [String: FarComputer] = [:]
    private(set) var home: [String: String] = [:]
    var loaded = false
    var workspaces: [Workspace] = []
    var limits: Limits?
    var uiWarn = ""
    var update: AppUpdate?
    var updating = false
    var updateLater = false
    var recording = false
    var linkError: String?
    var closing: Set<String> = []
    var path: [Route] = []
    var alert: String?
    var out: [Outgoing] = []
    var archived: [String: Tab] = [:]
    var image: ImageRef?
    var file: FileOpen?
    var preview: URL?
    @ObservationIgnored var fileTask: Task<Void, Never>?
    @ObservationIgnored var lastFile: URL?
    var showLimits = false
    var showSettings = false
    var asks: [String: AskState] = [:]

    private(set) var seen: [String: String]
    private var moves: [String: String] = [:]
    @ObservationIgnored private var folded = UserDefaults.standard.stringArray(forKey: "phone.folded") ?? []
    private(set) var marked: Set<String>
    private var edits: [String: TabEdit] = [:]
    private(set) var drafts: [String: String]
    private var chats: [String: ChatModel] = [:]
    private var fails = 0
    private var wsAt = Date.distantPast
    var attached: [String: [Attachment]] = [:]
    var hearing: [String: URL] = [:]
    @ObservationIgnored private var undone: Set<String> = []
    @ObservationIgnored private var delivering: Set<String> = []
    @ObservationIgnored private var loads: [String: Task<JSON, Error>] = [:]
    private var sendTail: [String: Task<Void, Never>] = [:]
    private var loop: Task<Void, Never>?
    let uiTest = ProcessInfo.processInfo.arguments.contains("-uitest")

    static let outboxTTL: Double = 13 * 86400

    init() {
        let d = UserDefaults.standard
        seen = (d.dictionary(forKey: "phone.seen") as? [String: String]) ?? [:]
        marked = Set(d.stringArray(forKey: "phone.marked") ?? [])
        drafts = (d.dictionary(forKey: "phone.drafts") as? [String: String]) ?? [:]
        if let data = d.data(forKey: "phone.outbox"), let v = try? JSONDecoder().decode([Outgoing].self, from: data) { out = v }
        undone = Set(out.filter { $0.state == "cancel" }.map(\.id))
        Keep.sweep(Set(out.flatMap { ($0.up ?? []).map(\.file) + [$0.voice].compactMap { $0 } }))
        if let data = try? Data(contentsOf: Self.modelsFile), let r = (try? JSONSerialization.jsonObject(with: data)) as? JSON { setModels(r) }

        if let data = try? Data(contentsOf: Self.tabsFile), let r = (try? JSONSerialization.jsonObject(with: data)) as? JSON {
            own = r.a("tabs").map(Tab.init); limits = Limits(r.o("limits")); loaded = !own.isEmpty
        }
        home = (d.dictionary(forKey: "phone.home") as? [String: String]) ?? [:]

        if let data = d.data(forKey: "phone.computers"), let v = try? JSONDecoder().decode([Computer].self, from: data) { setComputers(v) }
        merge()
    }

    private func setComputers(_ list: [Computer]) {
        guard list != computers else { return }
        computers = list
        UserDefaults.standard.set(try? JSONEncoder().encode(list), forKey: "phone.computers")
        let live = list.filter { !$0.main && $0.connected }
        for (id, f) in others where !live.contains(where: { $0 == f.pc }) { f.stop(); others[id] = nil }
        for c in live where others[c.id] == nil {
            let f = FarComputer(c) { [weak self] in self?.merge() }
            others[c.id] = f
            if loop != nil { f.start() }
        }
        merge()
    }

    private func merge() {
        var list = own.map(edited)
        for t in others.values.flatMap(\.tabs).sorted(by: { $0.createdAt > $1.createdAt }) {
            let i = list.firstIndex { !$0.createdAt.isEmpty && $0.createdAt < t.createdAt } ?? list.count
            list.insert(edited(t), at: i)
            setHome(t.id, t.pc)
        }
        if list != tabs { tabs = list }
        closing.formIntersection(Set(list.map(\.id)))
        if !others.isEmpty { prefetch() }
    }
    func setHome(_ sid: String, _ pc: String) {
        guard !pc.isEmpty, home[sid] != pc else { return }
        home[sid] = pc
        if home.count > 500 { let known = Set(tabs.map(\.id)); home = home.filter { known.contains($0.key) || $0.key == sid } }
        UserDefaults.standard.set(home, forKey: "phone.home")
    }

    private static let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
    private static let tabsFile = caches.appendingPathComponent("tabs.json")
    private static let metricsFile = caches.appendingPathComponent("timing.log")
    @ObservationIgnored private var savedTabs = Date.distantPast
    @ObservationIgnored private var prefetching = false

    func metric(_ line: String) {
        let f = Self.metricsFile
        let row = Date.now.formatted(.iso8601) + " " + line + "\n"
        Task.detached(priority: .utility) {
            var all = (try? String(contentsOf: f, encoding: .utf8)) ?? ""
            all += row
            let lines = all.split(separator: "\n", omittingEmptySubsequences: true)
            if lines.count > 200 { all = lines.suffix(200).joined(separator: "\n") + "\n" }
            try? all.write(to: f, atomically: true, encoding: .utf8)
        }
    }

    private func prefetch() {
        guard !prefetching else { return }
        prefetching = true
        Task {
            let t0 = Date.now
            var n = 0
            for t in tabs.sorted(by: { ($0.lastAt ?? "") > ($1.lastAt ?? "") }) where tab(t.id) != nil && !isOff(t.pc) {
                let c = chat(t.id)
                if !c.loaded { await c.load(); if c.loaded { n += 1 } }
            }
            if n > 0 { metric("заранее загружено чатов: \(n) за \(Int(Date.now.timeIntervalSince(t0) * 1000)) мс") }
            prefetching = false
            if ProcessInfo.processInfo.arguments.contains("-measure"), !measured {
                measured = true
                for t in tabs.prefix(12) { metric("замер " + (await ChatModel(sid: t.id, app: self).measure())) }
                metric("замер окончен")
            }
        }
    }
    @ObservationIgnored private var measured = false
    @ObservationIgnored private var checked = false
    @ObservationIgnored private var askedModels = false

    var models: [FavModel] = []
    var efforts: [String: [String]] = [:]
    var catalog: [CatalogModel] = []
    func catalogModel(_ m: String?, _ agent: String) -> CatalogModel? { catalog.first { $0.model == m && $0.agent == agent } }

    func modelName(_ m: String?, _ agent: String = "claude") -> String { catalogModel(m, agent)?.label ?? Fmt.model(m) }

    func modelLabel(_ m: String?, _ effort: String?, _ agent: String = "claude") -> String {
        [modelName(m, agent), Fmt.effortShort(effort)].filter { !$0.isEmpty }.joined(separator: " ")
    }
    var modelsError: String?
    private static let modelsFile = caches.appendingPathComponent("models.json")
    private func setModels(_ r: JSON) {
        let l = r.a("models").map(FavModel.init)
        if !l.isEmpty, l != models { models = l }
        let e = (r["efforts"] as? [String: [String]]) ?? [:]
        if !e.isEmpty, e != efforts { efforts = e }
        let c = r.a("all").map(CatalogModel.init).filter { !$0.model.isEmpty }
        if !c.isEmpty, c != catalog { catalog = c }
    }
    func loadModels() async {
        let t0 = Date.now
        do {
            let r = try await api.get("/api/models")
            setModels(r); modelsError = nil
            metric("модели: с Мака \(Int(Date.now.timeIntervalSince(t0) * 1000)) мс")
            let f = Self.modelsFile
            if let d = try? JSONSerialization.data(withJSONObject: r) { Task.detached(priority: .utility) { try? d.write(to: f, options: .atomic) } }
        } catch is CancellationError {} catch { if models.isEmpty { modelsError = "Не загрузились модели: \(error.localizedDescription)" } }
    }

    var wake = 0

    func start() {
        wake += 1
        if !uiTest { voice.prepare() }
        if ProcessInfo.processInfo.arguments.contains("-voicecheck"), !checked { checked = true; Task { await voice.check() } }
        guard loop == nil else { return }
        loop = Task { [weak self] in
            while !Task.isCancelled {
                await self?.loadMain()
                try? await Task.sleep(for: .seconds(3))
            }
        }
        others.values.forEach { $0.start() }
        resendOutbox()
    }
    func stop() { loop?.cancel(); loop = nil; updateLater = false; others.values.forEach { $0.stop() } }

    private func connect() async -> Bool {
        var list = API.candidates()

        if let last = UserDefaults.standard.string(forKey: "phone.lastBase"), let i = list.firstIndex(where: { $0.absoluteString == last }), i > 0 {
            list.insert(list.remove(at: i), at: 0)
        }
        if list.isEmpty { linkError = "Адрес Мака не задан"; return false }
        for u in list {
            if let r = try? await api.get("/api/tabs", on: u, timeout: 8), r["tabs"] != nil {
                api.base = u; UserDefaults.standard.set(u.absoluteString, forKey: "phone.lastBase"); return true
            }
        }
        linkError = "Нет связи с Маком. Проверь, что Tailscale на iPhone включён."
        return false
    }
    func reconnect() { api.base = nil; fails = 0; Task { await loadTabs() } }

    func loadTabs(_ pc: String? = nil) async {
        if let pc {
            if let f = far(pc) { await f.load() } else { await loadMain() }
            return
        }
        await withTaskGroup(of: Void.self) { g in
            g.addTask { await self.loadMain() }
            for f in others.values { g.addTask { await f.load() } }
        }
    }

    private func loadMain() async {
        if api.base == nil, !(await connect()) { loaded = true; return }
        do {
            let r = try await api.get("/api/tabs")
            let fresh = r.a("tabs").map(Tab.init)
            own = fresh
            setComputers(r.a("computers").map(Computer.init).filter { $0.main || !$0.id.isEmpty })
            merge()
            setUnsent(r.a("unsent"))
            let warn = r.s("ui") ?? ""
            if warn != uiWarn { uiWarn = warn }
            let l = Limits(r.o("limits"))
            if l != limits { limits = l }
            let u = AppUpdate(r.o("app"))
            if u != update { update = u; updating = false; updateLater = false }
            fails = 0; loaded = true
            if !askedModels { askedModels = true; Task { await loadModels() } }
            if linkError != nil { linkError = nil }
            let ids = Set(tabs.map(\.id))
            for k in chats.keys where !ids.contains(k) && archived[k] == nil && !path.contains(where: { if case .chat(let s) = $0 { return now(s) == k }; return false }) { chats[k] = nil; ChatModel.dropCache(k) }
            if Date.now.timeIntervalSince(savedTabs) > 30, let d = try? JSONSerialization.data(withJSONObject: ["tabs": r.a("tabs"), "limits": r.o("limits") ?? [:]]) {
                savedTabs = .now
                let f = Self.tabsFile
                Task.detached(priority: .utility) { try? d.write(to: f, options: .atomic) }
            }
            prefetch()
            let known = Set(workspaces.map(\.id))
            if (workspaces.isEmpty || fresh.contains { !known.contains($0.workspaceId) }) && Date.now.timeIntervalSince(wsAt) > 10 {
                await loadWorkspaces()
            }
        } catch is CancellationError {} catch {
            fails += 1
            if fails >= 3 { linkError = "Нет связи с Маком"; if fails % 5 == 0 { api.base = nil } }
        }
    }

    func install() {
        guard let u = update else { return }
        updating = true
        UIApplication.shared.open(u.url) { ok in
            if !ok { self.updating = false; self.alert = "Установка не открылась" }
        }
    }

    var repos: [Repo] = (UserDefaults.standard.array(forKey: "phone.repos") as? [[String: String]] ?? []).map { Repo(["id": $0["id"] ?? "", "name": $0["name"] ?? ""]) }
    func loadRepos() async {
        guard let r = try? await api.get("/api/repos") else { return }
        let list = r.a("repos").map(Repo.init).filter { !$0.name.isEmpty }
        if !list.isEmpty, list != repos {
            repos = list
            UserDefaults.standard.set(list.map { ["id": $0.id, "name": $0.name] }, forKey: "phone.repos")
        }
    }

    @discardableResult
    func loadWorkspaces() async -> Bool {
        wsAt = .now
        guard let r = try? await api.get("/api/workspaces") else { return false }
        let w = r.a("workspaces").map(Workspace.init)
        if w != workspaces { workspaces = w }
        return true
    }

    func tab(_ sid: String) -> Tab? { tabs.first { $0.id == sid } }
    func workspace(_ id: String) -> Workspace? { workspaces.first { $0.id == id } }

    func now(_ sid: String) -> String {
        var s = sid
        while let n = moves[s] { s = n }
        return s
    }
    func moved(_ old: String, to id: String, _ c: ChatModel) {
        guard now(id) != old else { return }
        chats[id] = c; chats[old] = nil; moves[old] = id
        if let a = attached.removeValue(forKey: old) { attached[id, default: []] += a }
    }
    func isOpen(_ sid: String) -> Bool { if case .chat(let s) = path.last { return now(s) == now(sid) }; return false }

    func chat(_ opened: String) -> ChatModel {
        let sid = now(opened)
        if let c = chats[sid] { return c }
        let c = ChatModel(sid: sid, app: self)
        chats[sid] = c
        return c
    }
    func dropChat(_ sid: String) { chats[sid] = nil }

    func isUnread(_ t: Tab) -> Bool {
        if marked.contains(t.id) { return true }
        guard t.unread, let end = t.endAt else { return false }
        if let s = seen[t.id], end <= s { return false }
        return true
    }
    func setUnread(_ t: Tab, _ on: Bool) {
        if on { mark(t.id, true) } else { markSeen(t.id) }
    }
    private func mark(_ sid: String, _ on: Bool) {
        guard marked.contains(sid) != on else { return }
        if on { marked.insert(sid) } else { marked.remove(sid) }
        let open = Set(tabs.map(\.id))
        UserDefaults.standard.set(Array(marked.filter { open.contains($0) }), forKey: "phone.marked")
    }
    func markSeen(_ sid: String) {
        mark(sid, false)
        guard let t = tab(sid), let last = t.lastAt, seen[sid] != last else { return }
        seen[sid] = last
        let open = Set(tabs.map(\.id))
        seen = seen.filter { open.contains($0.key) }
        UserDefaults.standard.set(seen, forKey: "phone.seen")
    }

    private func foldKey(_ text: String) -> String {
        String(text.utf8.reduce(UInt64(5381)) { ($0 &* 33) ^ UInt64($1) }, radix: 36)
    }
    func isFolded(_ text: String) -> Bool { !folded.isEmpty && folded.contains(foldKey(text)) }
    func fold(_ text: String, _ on: Bool) {
        let k = foldKey(text)
        folded.removeAll { $0 == k }
        if on { folded = Array((folded + [k]).suffix(500)) }
        UserDefaults.standard.set(folded, forKey: "phone.folded")
    }

    func draft(_ key: String) -> String { drafts[key] ?? "" }
    func setDraft(_ key: String, _ v: String) {
        if v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { drafts[key] = nil } else { drafts[key] = v }
        UserDefaults.standard.set(drafts, forKey: "phone.drafts")
    }
    func addDraft(_ key: String, _ text: String) {
        setDraft(key, [draft(key), text].filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.joined(separator: " "))
    }

    private func edited(_ t: Tab) -> Tab {
        guard let e = edits[t.id] else { return t }
        var t = t
        if let v = e.title { t.title = v }
        if let v = e.notify { t.notify = v }
        return t
    }
    private func edit(_ sid: String, _ change: (inout TabEdit) -> Void) {
        var e = edits[sid] ?? TabEdit()
        change(&e)
        edits[sid] = e
        if let i = tabs.firstIndex(where: { $0.id == sid }) { tabs[i] = edited(tabs[i]) }
    }

    private func change(_ t: Tab, _ path: String, _ body: JSON, fail: String, _ apply: @escaping (inout TabEdit) -> Void,
                        done: @escaping (JSON) -> Void = { _ in }) {
        let id = UUID()
        edit(t.id) { apply(&$0); $0.id = id }
        Task {
            do {
                done(try await api(pc: t.pc).act("/api/tabs/\(t.id)/\(path)", body))
                try? await Task.sleep(for: .seconds(8))
            } catch { alert = "\(fail): \(error.localizedDescription)" }
            if edits[t.id]?.id == id { edits[t.id] = nil }
            await loadTabs(t.pc); merge()
        }
    }

    func rename(_ t: Tab, _ raw: String) {
        let name = raw.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard !name.isEmpty, name != t.title else { return }
        change(t, "title", ["title": name], fail: "Не переименовалась «\(t.title)»", { $0.title = name })
    }

    func setNotify(_ t: Tab, _ on: Bool) {
        Task {
            if on, !(await Push.allow()) {
                alert = "Уведомления запрещены. Включи их: Настройки iPhone → Уведомления → Кондуктор."
                return
            }
            change(t, "notify", ["on": on], fail: "Уведомление не \(on ? "включилось" : "выключилось")", { $0.notify = on }) { r in
                if let why = r.s("why"), !why.isEmpty { self.alert = why }
            }
        }
    }

    func stopAgent(_ t: Tab) {
        Task {
            do { _ = try await api(pc: t.pc).act("/api/tabs/\(t.id)/stop", [:]) } catch { alert = "Не остановилось: \(error.localizedDescription)" }
            await loadTabs(t.pc)
        }
    }

    func openPushed(sid: String, ws: String) {
        showLimits = false; showSettings = false; image = nil
        if isOpen(sid) { return }
        path = []
        if tab(sid) != nil { path = [.chat(sid)]; return }
        Task {
            await loadTabs()
            guard path.isEmpty else { return }
            openChatLink(sid: sid, ws: ws)
        }
    }

    func close(_ t: Tab) {
        closing.insert(t.id)
        Task {
            do {
                var body: JSON = [:]
                if uiTest { body["auto"] = true }
                _ = try await api(pc: t.pc).act("/api/tabs/\(t.id)/close", body)
                setDraft(t.id, ""); dropChat(t.id)
                await loadTabs(t.pc)
            } catch {
                closing.remove(t.id)
                alert = "Не закрылась «\(t.title)»: \(error.localizedDescription)"
            }
        }
    }

    nonisolated static let mention = try! NSRegularExpression(pattern: "@⟦[^⟧]*⟧\\([^)]*\\)")
    nonisolated static func norm(_ t: String) -> String {
        let s = mention.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        return s.split(whereSeparator: \.isWhitespace).joined(separator: " ")
    }
    nonisolated static func names(_ t: String) -> [String] {
        mention.matches(in: t, range: NSRange(t.startIndex..., in: t)).compactMap { Range($0.range, in: t).map { String(t[$0].dropFirst(2).prefix { $0 != "⟧" }) } }
    }
    private func keepOutbox() {
        UserDefaults.standard.set(try? JSONEncoder().encode(out.filter { $0.state != "ok" }), forKey: "phone.outbox")
    }
    private func edit(_ key: String, _ f: (inout Outgoing) -> Void) {
        if let i = out.firstIndex(where: { $0.id == key }), out[i].state != "cancel" { f(&out[i]) }
    }
    private func setState(_ key: String, _ s: String) { if out.first(where: { $0.id == key })?.state != s { edit(key) { $0.state = s } } }
    private func dropOut(_ key: String) { out.removeAll { $0.id == key }; keepOutbox() }

    func matchOut(_ sid: String, _ text: String, key: String = "") {
        let n = AppModel.norm(text)
        if let o = out.first(where: { key.isEmpty ? $0.sid == sid && $0.state == "ok" && $0.norm == n : $0.id == key && $0.state != "cancel" }) { dropOut(o.id) }
    }
    func outgoing(_ sid: String) -> [Outgoing] { out.filter { $0.sid == sid && $0.state != "cancel" } }

    func send(sid: String, _ p: Parcel) {
        let key = API.newKey()
        let o = Outgoing(id: key, path: "/api/tabs/\(sid)/send", sid: sid, text: "", typed: p.typed, files: p.up.map(\.name),
                         body: ["text": "", "mode": p.mode, "key": key, "hold": "1"], draft: sid, at: Date.now.timeIntervalSince1970, up: p.up, voice: p.voice)
        out.append(o); keepOutbox()
        enqueue(o)
    }

    func sendAnswer(sid: String, _ body: JSON, text: String) {
        guard let d = try? JSONSerialization.data(withJSONObject: body) else { return }
        var o = Outgoing(id: API.newKey(), path: "/api/tabs/\(sid)/answer", sid: sid, text: text, typed: text, files: [], body: [:], draft: sid, at: Date.now.timeIntervalSince1970)
        o.json = String(decoding: d, as: UTF8.self)
        out.append(o); keepOutbox()
        enqueue(o)
    }

    private func enqueue(_ o: Outgoing) {
        guard delivering.insert(o.id).inserted else { return }
        let chat = o.sid.map(now) ?? o.id
        let prev = sendTail[chat]
        sendTail[chat] = Task { [weak self] in
            await prev?.value
            await self?.deliver(o)
            self?.delivering.remove(o.id)
        }
    }

    private func deliver(_ o: Outgoing) async {
        let at = o.pc ?? o.sid.map(pc) ?? ""
        do {
            let r = try await persist(o.id, pc: at) {}
            if o.path == "/api/new" {
                Task { [weak self] in
                    do { _ = try await self?.follow(o, r, pc: at) { _ in }; self?.dropOut(o.id); await self?.loadTabs(at) }
                    catch { self?.refused(o.id, error) }
                }
                return
            }
            if ["sent", "cancelled"].contains(r.s("state") ?? "") { dropOut(o.id) } else {
                setState(o.id, "ok"); keepOutbox()
                Task { [weak self] in try? await Task.sleep(for: .seconds(20)); self?.dropOut(o.id) }
            }
            await loadTabs(at)
            if let sid = o.sid { await chats[now(sid)]?.poll() }
        } catch { refused(o.id, error) }
    }
    private func refused(_ id: String, _ error: Error) {
        guard let o = out.first(where: { $0.id == id }), o.state != "cancel" else { return }

        if error is CancellationError || o.path.hasSuffix("/answer") && o.text.isEmpty || (error as? APIError)?.status == 410 { dropOut(id); return }
        edit(id) { $0.state = "stuck"; $0.why = error.localizedDescription }
        keepOutbox()
    }

    private func carry<T>(_ id: String, _ api: API, limit: Int = .max, _ lost: @escaping @Sendable () -> Void, _ fn: () async throws -> T) async throws -> T {
        var bad = 0
        while true {
            do {
                let r = try await api.again(forever: true, onRetry: { [weak self] in lost(); Task { @MainActor in self?.stall(id) } }) {
                    if undone.contains(id) { throw CancellationError() }
                    return try await fn()
                }
                if undone.contains(id) { throw CancellationError() }
                return r
            } catch let e as APIError where (e.status ?? 0) >= 500 && bad + 1 < limit {
                bad += 1
                stall(id); lost()
                try await Task.sleep(for: .seconds(min(60, 5 * bad)))
            }
        }
    }

    private func stall(_ id: String) {
        setState(id, "net")
        guard let sid = out.first(where: { $0.id == id })?.sid else { return }
        for o in out where o.sid == sid && o.state == "up" { setState(o.id, "net") }
    }

    private func persist(_ id: String, pc: String, lost: @escaping @Sendable () -> Void) async throws -> JSON {
        let api = api(pc: pc)
        guard let o = out.first(where: { $0.id == id }) else { throw CancellationError() }
        if let v = o.voice {
            let t = try await carry(id, self.api, lost) { try await self.voice.text(Keep.url(v), patient: false) }
            edit(id) { $0.typed = [$0.typed, t].filter { !$0.isEmpty }.joined(separator: " "); $0.voice = nil }
            keepOutbox(); Keep.drop(v)
        }
        for (i, p) in (o.up ?? []).enumerated() where p.mention == nil {
            let r = try await carry(id, api, lost) { try await self.load(p, pc: pc) }
            edit(id) { $0.up?[i].mention = r.s("mention"); $0.up?[i].name = r.s("name") ?? p.name }
            keepOutbox()
        }
        if o.up != nil || o.voice != nil {
            edit(id) { x in
                x.text = ([x.typed] + (x.up ?? []).compactMap(\.mention)).filter { !$0.isEmpty }.joined(separator: " ")
                x.body["text"] = x.text
            }
            keepOutbox()
        }
        guard let ready = out.first(where: { $0.id == id }) else { throw CancellationError() }
        return try await carry(id, api, limit: pc.isEmpty ? .max : 3, lost) { try await api.post(ready.path, ready.payload) }
    }

    private func load(_ p: Pic, pc: String) async throws -> JSON {
        let k = "\(pc)|\(p.ws)|\(p.file)"
        if let t = loads[k] { return try await t.value }
        let api = api(pc: pc)
        let t = Task { () async throws -> JSON in
            defer { loads[k] = nil }
            guard let d = try? Data(contentsOf: Keep.url(p.file)) else { throw APIError(message: "фото не сохранилось на телефоне", status: 400) }
            return try await api.postBlob("/api/attach?ws=\(q(p.ws))&name=\(q(p.name))", d, type: "image/jpeg")
        }
        loads[k] = t
        return try await t.value
    }

    func upload(_ key: String, _ id: UUID, ws: String, pc: String) {
        func change(_ f: (inout Attachment) -> Void) { if let i = attached[key]?.firstIndex(where: { $0.id == id }) { f(&attached[key]![i]) } }
        change { $0.state = "up"; $0.mention = nil; $0.pc = pc; $0.ws = ws }
        guard let a = attached[key]?.first(where: { $0.id == id }) else { return }

        let mine = { [weak self] in self?.attached[key]?.first { $0.id == id }.map { $0.pc == pc && $0.ws == ws } ?? false }
        Task {
            do {
                let r = try await api(pc: pc).again {
                    guard mine() else { throw CancellationError() }
                    return try await self.load(Pic(file: a.file, name: a.name, ws: ws), pc: pc)
                }
                if mine() { change { $0.state = "ok"; $0.mention = r.s("mention"); $0.name = r.s("name") ?? a.name } }
            } catch { if mine() { change { $0.state = "err" } } }
        }
    }

    func giveBack(_ key: String, _ p: Parcel) {
        let r = NSRange(p.typed.startIndex..., in: p.typed)
        let links = AppModel.mention.matches(in: p.typed, range: r).compactMap { Range($0.range, in: p.typed).map { String(p.typed[$0]) } }
        let typed = links.isEmpty ? p.typed : AppModel.norm(p.typed)
        if !typed.isEmpty { addDraft(key, typed) }
        for m in links { attached[key, default: []].append(Attachment(name: String(m.dropFirst(2).prefix { $0 != "⟧" }), state: "ok", mention: m, anywhere: true)) }
        for x in p.up {
            let img = UIImage(contentsOfFile: Keep.url(x.file).path)
            attached[key, default: []].append(Attachment(image: img?.preparingThumbnail(of: CGSize(width: 180, height: 180)), name: x.name, state: x.mention == nil ? "err" : "ok",
                                                         file: x.file, ws: x.ws, mention: x.mention, anywhere: img == nil))
        }
        if let v = p.voice {
            let to = Voice.file(for: key)
            if (try? FileManager.default.moveItem(at: Keep.url(v), to: to)) != nil { voice.keep(to) }
        }
    }

    private(set) var unsent: [Unsent] = []
    private func setUnsent(_ list: [JSON]) {
        let l = list.map(Unsent.init)
        if l != unsent { unsent = l }
    }

    var strays: [Unsent] {
        let known = Set(unsent.map(\.key))
        return unsent + out.filter { !known.contains($0.id) && $0.state != "cancel" && ($0.state == "stuck" || $0.sid == nil && $0.state == "net") }.map { Unsent($0, lost: api(pc: $0.pc ?? "").lost) }
    }

    func cancelOut(_ o: Outgoing) {
        guard let o = out.first(where: { $0.id == o.id }) else { return }
        let p = parcel(o)
        undo(o.id) { [weak self] in self?.takeOut(o.draft, p) }
        if o.path.hasSuffix("/answer") { if let s = o.sid { askAgain(s) }; return }
        giveBack(o.draft, p)
    }

    private func takeOut(_ key: String, _ p: Parcel) {
        let typed = AppModel.norm(p.typed)
        if !typed.isEmpty, let r = draft(key).range(of: typed, options: .backwards) { setDraft(key, draft(key).replacingCharacters(in: r, with: "").trimmingCharacters(in: .whitespaces)) }
        attached[key]?.removeAll { a in a.mention.map { p.typed.contains($0) || p.up.contains { $0.mention == a.mention } } ?? false }
    }

    func canCancel(_ o: Outgoing) -> Bool {
        o.state == "stuck" || o.state == "net" && ((o.pc ?? o.sid.map(pc) ?? "").isEmpty || o.voice != nil || o.up?.contains { $0.mention == nil } == true)
    }
    private func parcel(_ o: Outgoing) -> Parcel {
        var up = o.up ?? []
        let at = o.pc ?? o.sid.map(pc) ?? ""
        if !at.isEmpty { for i in up.indices { up[i].mention = nil } }
        return Parcel(typed: o.up == nil && !o.text.isEmpty ? o.text : o.typed, up: up, voice: o.voice)
    }

    func askAgain(_ sid: String) { asks[sid]?.sent = false; Task { await loadTabs(pc(sid)) } }

    private func undo(_ id: String, late: @escaping () -> Void = {}) {
        guard let i = out.firstIndex(where: { $0.id == id }), out[i].state != "cancel" else { return }
        undone.insert(id); out[i].state = "cancel"; keepOutbox()
        settleUndo(out[i], late: late)
    }
    private func settleUndo(_ o: Outgoing, late: @escaping () -> Void = {}) {
        let api = api(pc: o.pc ?? o.sid.map(pc) ?? "")
        Task {
            while true {
                do {
                    let r = try await api.again(forever: true) { try await api.post("/api/unsend", ["of": o.id, "key": API.newKey()]) }
                    if !r.b("busy") { if r.b("sent") { late() }; break }
                } catch let e as APIError { if (e.status ?? 0) < 500 { break } } catch { break }
                try? await Task.sleep(for: .seconds(2))
            }
            dropOut(o.id); await loadTabs("")
        }
    }
    func retryOut(_ id: String) {
        guard let i = out.firstIndex(where: { $0.id == id }) else { return }
        var o = out[i]
        o.id = API.newKey(); o.state = "up"; o.why = nil; o.at = Date.now.timeIntervalSince1970
        if o.body["key"] != nil { o.body["key"] = o.id }
        out[i] = o; keepOutbox()
        enqueue(o)
    }

    func unsend(_ id: String, key: String = "", pc: String = "") async -> Bool? {
        while true {
            do {
                let r = try await api(pc: pc).act("/api/unsend", ["id": id, "of": key], timeout: 60)
                if !r.b("busy") { return !r.b("sent") }
                try? await Task.sleep(for: .seconds(1.5))
            } catch let e as APIError { return e.status == 404 ? true : nil } catch { return nil }
        }
    }
    func discard(_ u: Unsent) {
        if u.local { undo(u.id); return }
        Task { _ = await unsend(u.id, key: u.key); await loadTabs("") }
    }
    func toNewChat(_ u: Unsent) {
        if u.local {
            guard let o = out.first(where: { $0.id == u.id }) else { return }
            undo(o.id); giveBack("new", parcel(o)); path.append(.new())
            return
        }
        Task {
            if await unsend(u.id, key: u.key) == true { giveBack("new", Parcel(typed: u.text)); path.append(.new()) }
            await loadTabs("")
        }
    }

    func handOff() {
        let mine = out.filter { ["up", "net", "cancel"].contains($0.state) && ($0.pc ?? $0.sid.map(pc) ?? "").isEmpty }
        guard !mine.isEmpty, let base = api.base ?? UserDefaults.standard.string(forKey: "phone.lastBase").flatMap(URL.init(string:)) else { return }
        func file(_ n: String) -> String? { (try? Data(contentsOf: Keep.url(n)))?.base64EncodedString() }
        var held = Set<String>()
        let items = mine.compactMap { o -> JSON? in
            if o.state == "cancel" { return ["path": "/api/unsend", "body": ["of": o.id]] }
            if let s = o.sid, held.contains(s) { return nil }
            var it: JSON = ["path": o.path, "body": o.payload]
            if !o.path.hasSuffix("/answer"), o.voice != nil || o.up?.contains(where: { $0.mention == nil }) == true || o.text.isEmpty {
                it["typed"] = o.typed
                let up = (o.up ?? []).compactMap { p -> JSON? in p.mention.map { ["mention": $0] } ?? file(p.file).map { ["name": p.name, "ws": p.ws, "data": $0] } }
                let said = o.voice.map(file)
                if up.count < o.up?.count ?? 0 || said == .some(.none) { if let s = o.sid { held.insert(s) }; return nil }
                if let said { it["voice"] = said }
                it["up"] = up
            }
            return it
        }
        if !items.isEmpty { Courier.shared.send(api, base: base, ["items": items]) }
    }

    func sendNew(ws: String?, repo: String? = nil, pc: String = "", _ p: Parcel, model: String?, effort: String?,
                 agent: String, onNote: @escaping @Sendable (String) -> Void) async throws -> String {
        let key = API.newKey()
        var body = ["text": "", "agent": agent, "key": key]
        if let repo { body["repo"] = repo; UserDefaults.standard.set(repo, forKey: "newRepo"); UserDefaults.standard.set(pc, forKey: "newComputer") }
        if let ws { body["workspace_id"] = ws }
        if let model { body["model"] = model }
        if let effort { body["effort"] = effort }
        let o = Outgoing(id: key, path: "/api/new", sid: nil, pc: pc, text: "", typed: p.typed, files: p.up.map(\.name), body: body,
                         draft: "new", at: Date.now.timeIntervalSince1970, up: p.up, voice: p.voice)
        out.append(o); keepOutbox()
        delivering.insert(key); defer { delivering.remove(key) }
        do {
            let gone = api(pc: pc).lost
            let id = try await follow(o, try await persist(key, pc: pc) { onNote("\(gone), уйдёт само") }, pc: pc, onNote)
            dropOut(key)
            return id
        } catch { refused(key, error); throw error }
    }

    private func follow(_ o: Outgoing, _ first: JSON, pc: String, _ onNote: @escaping @Sendable (String) -> Void) async throws -> String {
        let api = api(pc: pc), who = pc.isEmpty ? "Мак" : "Компьютер"
        let lost: @Sendable () -> Void = { onNote("\(api.lost), уйдёт само") }
        var r = first
        while r.s("state") == "creating" {
            onNote((r.i("tries") ?? 0) > 0 ? "\(who) принял, Кондуктор не отвечает: уйдёт само" : o.body["repo"] == nil ? "\(who) принял, создаётся вкладка…" : pc.isEmpty ? "Мак принял, создаётся рабочее место…" : "Компьютер принял, готовит папку задачи…")
            try await Task.sleep(for: .seconds(1))
            if undone.contains(o.id) { throw CancellationError() }
            r = try await api.again(forever: true, onRetry: lost) { try await api.get("/api/new?key=" + q(o.id)) }
        }
        if r.s("state") == "cancelled" { throw CancellationError() }
        if r.s("state") == "failed" { throw APIError(message: r.s("error") ?? "чат не создался", status: pc.isEmpty ? 410 : 422) }
        let id = r.s("id") ?? ""
        setHome(id, pc)
        return id
    }

    private func resendOutbox() {
        let now = Date.now.timeIntervalSince1970
        for o in out {
            switch o.state {
            case "ok", "stuck": continue
            case "cancel": settleUndo(o)
            default:
                if now - o.at > AppModel.outboxTTL || o.at > now + 60 { edit(o.id) { $0.state = "stuck"; $0.why = "давно лежит" } } else { enqueue(o) }
            }
        }
        keepOutbox()
    }

    func openExternal(_ url: URL) {
        guard url.scheme == "conductorphone" else { return }
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func v(_ n: String) -> String { c?.queryItems?.first { $0.name == n }?.value ?? "" }
        if url.host == "chat", !v("sid").isEmpty || !v("ws").isEmpty {
            path = []
            openChatLink(sid: v("sid"), ws: v("ws"))
        }
    }

    func open(_ url: URL, sid: String?, ws: String?, base: String = "") -> OpenURLAction.Result {
        guard url.scheme == "cphone" else { return .systemAction }
        let c = URLComponents(url: url, resolvingAgainstBaseURL: false)
        func v(_ n: String) -> String { c?.queryItems?.first { $0.name == n }?.value ?? "" }
        switch url.host {
        case "file":
            let ref = DocRef(path: v("path"), base: base, sid: sid, ws: ws, pc: sid.map(pc) ?? "")
            if ref.viewed { openFile(ref) } else { path.append(.doc(ref)) }
        case "chat": openChatLink(sid: v("sid"), ws: v("ws"))
        case "image": image = ImageRef(src: v("src"), alt: v("alt"), pc: sid.map(pc) ?? "")
        default: break
        }
        return .handled
    }

    func openChatLink(sid: String, ws: String) {
        if !sid.isEmpty, tab(sid) != nil { pushChat(sid); return }
        Task {
            do {
                var at = home[sid] ?? "", found: JSON?, lost: Error?
                for pc in [at] + ([""] + others.keys.sorted()).filter({ $0 != at }) where found == nil {
                    do { found = try await api(pc: pc).get("/api/chat?sid=\(q(sid))&ws=\(q(ws))").o("chat"); at = pc } catch { lost = lost ?? error }
                }
                guard let j = found else { if let lost { throw lost }; alert = "Такого чата нет"; return }
                var t = Tab(j)
                t.pc = at; setHome(t.id, at)
                if tab(t.id) == nil { archived[t.id] = t }
                pushChat(t.id)
            } catch { alert = "Чат не открылся: \(error.localizedDescription)" }
        }
    }
    private func pushChat(_ sid: String) {
        if isOpen(sid) { return }
        path.append(.chat(sid))
    }
}

struct TabEdit { var id = UUID(); var title: String?; var notify: Bool? }

struct ImageRef: Identifiable { var src: String; var alt: String; var pc = ""; var local: URL? = nil; var id: String { src } }
