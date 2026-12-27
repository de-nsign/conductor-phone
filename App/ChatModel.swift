import SwiftUI

@MainActor @Observable
final class Entry: Identifiable {
    enum Kind { case user, text, thinking, tool, error, end }
    let id: Int
    let kind: Kind
    var text: String
    let ts: String?
    var name = ""
    var label = ""
    var detail = ""
    var agent = ""
    var add: Int?
    var del: Int?
    var result: String?
    var images: [String] = []
    var failed = false
    var done = false
    var files: [String] = []
    var paths: [String] = []
    var russian = false
    var pending = false
    var cancelled = false
    var note = ""
    @ObservationIgnored private var parsed: [MDBlock]?

    init(id: Int, kind: Kind, text: String, ts: String?) { self.id = id; self.kind = kind; self.text = text; self.ts = ts }

    @ObservationIgnored private(set) lazy var firstLine: String = {
        for l in text.split(separator: "\n") {
            let s = l.replacingOccurrences(of: #"^\s*(#{1,6}|>|[-*•])\s+"#, with: "", options: .regularExpression)
                .replacingOccurrences(of: #"\*\*|`"#, with: "", options: .regularExpression).trimmingCharacters(in: .whitespaces)
            if !s.isEmpty { return String(s.prefix(200)) }
        }
        return ""
    }()

    var blocks: [MDBlock] {
        if let parsed { return parsed }
        let b = Markdown.parse(text)
        parsed = b
        return b
    }
}

struct QueueItem: Identifiable, Equatable { var id: String; var text: String; var failed: Bool; var wait = false; var tries = 0; var key = ""; var why = ""; var answer = false }

enum Row: Identifiable {
    case entry(Entry)
    case steps(Int, [Entry], String)
    case group(Int, [Entry], String)
    case end(Int, String, String?)
    var isUser: Bool { if case .entry(let e) = self { return e.kind == .user }; return false }
    var id: String {
        switch self {
        case .entry(let e): "e\(e.id)"
        case .steps(let i, _, _): "s\(i)"
        case .group(let i, _, _): "g\(i)"
        case .end(let i, _, _): "n\(i)"
        }
    }
}

@MainActor @Observable
final class ChatModel {
    private(set) var sid: String
    @ObservationIgnored weak var app: AppModel?
    var rows: [Row] = []
    var queue: [QueueItem] = []
    var paused = false
    var archived: String?
    var canRestore = false
    var restoring = false
    var restoreSlow = false
    var restoreError: String?
    var askBranch: String?
    var more = false
    var loaded = false
    var loadingEarlier = false
    var stale = false
    var error: String?
    var version = 0

    static let turns = 8
    static let cacheFresh: TimeInterval = 120

    @ObservationIgnored private var entries: [Entry] = []
    @ObservationIgnored private var tools: [String: Entry] = [:]
    @ObservationIgnored private var users: [String: Entry] = [:]
    @ObservationIgnored private var cursor: (db: Int, ph: Int)?
    @ObservationIgnored private var first: (db: Int, ts: String) = (0, "")
    @ObservationIgnored private var nextId = 1
    @ObservationIgnored private var prevId = 0
    @ObservationIgnored private var gen = 0
    @ObservationIgnored private var polling = false
    @ObservationIgnored private var loading = false

    init(sid: String, app: AppModel) { self.sid = sid; self.app = app }

    @ObservationIgnored var lastLoad = ""

    private static let cacheDir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("chats")
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    private var cacheFile: URL { Self.cacheDir.appendingPathComponent(sid + ".json") }
    static func dropCache(_ sid: String) { try? FileManager.default.removeItem(at: cacheDir.appendingPathComponent(sid + ".json")) }
    private var tailPath: String { "/api/tabs/\(sid)/messages?turns=\(Self.turns)" }

    func measure() async -> String {
        guard let app else { return "" }
        var t = Date.now
        guard let r = try? await app.api(sid: sid).get(tailPath) else { return "чат \(sid.prefix(8)): Мак не ответил" }
        apply(r)
        let net = Int(Date.now.timeIntervalSince(t) * 1000)
        t = .now
        guard let d = try? Data(contentsOf: cacheFile), let c = (try? JSONSerialization.jsonObject(with: d)) as? JSON else { return "чат \(sid.prefix(8)): с Мака \(net) мс, копии нет" }
        apply(c)
        return "чат \(sid.prefix(8)): с Мака \(net) мс, с диска \(Int(Date.now.timeIntervalSince(t) * 1000)) мс, элементов \(r.a("items").count), \(d.count / 1024) КБ"
    }

    private func apply(_ r: JSON) {
        entries = []; tools = [:]; users = [:]; nextId = 1; prevId = 0
        entries = make(r.a("items"), earlier: false)
        if let c = r.o("cursor") { cursor = (c.i("db") ?? 0, c.i("ph") ?? 0) }
        if let f = r.o("first") { first = (f.i("db") ?? 0, f.s("ts") ?? "") }
        more = r.b("more")
        setQueue(r)
        rebuild(); loaded = true; error = nil; version += 1
    }

    private func cache() -> (JSON, TimeInterval)? {
        guard let d = try? Data(contentsOf: cacheFile), let r = (try? JSONSerialization.jsonObject(with: d)) as? JSON else { return nil }
        let at = (try? cacheFile.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
        return (r, Date.now.timeIntervalSince(at))
    }

    func load(force: Bool = false) async {
        if loading { while loading { try? await Task.sleep(for: .milliseconds(40)) }; if !force { return } }
        guard let app, !loading, force || !loaded else { return }
        loading = true; defer { loading = false }
        gen += 1; let g = gen
        let t0 = Date.now
        var cacheMs = -1
        var fallback: Task<Void, Never>?
        if !loaded, let (r, age) = cache() {
            if age < Self.cacheFresh { apply(r); cacheMs = Int(Date.now.timeIntervalSince(t0) * 1000) }
            else {
                fallback = Task { [weak self] in
                    try? await Task.sleep(for: .milliseconds(2500))
                    guard let self, !Task.isCancelled, !self.loaded, g == self.gen else { return }
                    self.apply(r); self.stale = true
                }
            }
        }
        defer { fallback?.cancel() }
        do {
            let r = try await app.api(sid: sid).get(tailPath)
            guard g == gen else { return }
            fallback?.cancel()
            let netMs = Int(Date.now.timeIntervalSince(t0) * 1000)
            apply(r); stale = false
            lastLoad = (cacheMs >= 0 ? "с диска \(cacheMs) мс, " : "копия старая или её нет, ") + "с Мака \(netMs) мс, элементов \(r.a("items").count)"
            let file = cacheFile
            if let d = try? JSONSerialization.data(withJSONObject: r) { Task.detached(priority: .utility) { try? d.write(to: file, options: .atomic) } }
        } catch is CancellationError {} catch {
            fallback?.cancel()
            if !loaded, let (r, _) = cache() { apply(r); stale = true }
            lastLoad = "Мак не ответил" + (cacheMs >= 0 ? ", показана копия с диска за \(cacheMs) мс" : "")
            if !loaded { self.error = "Не загрузилось: \(error.localizedDescription)" }
        }
    }

    func poll() async {
        guard let app, loaded, !polling, !loading, let c = cursor else { return }
        polling = true
        let g = gen
        let r = try? await app.api(sid: sid).get("/api/tabs/\(sid)/messages?db=\(c.db)&ph=\(c.ph)&turns=\(Self.turns)")
        polling = false
        guard let r, g == gen else { return }
        if r.b("more") { await load(force: true); return }
        if let n = r.o("cursor") { cursor = (n.i("db") ?? c.db, n.i("ph") ?? c.ph) }
        let items = r.a("items")
        if !items.isEmpty {
            entries += make(items, earlier: false)
            rebuild(); version += 1
        }
        if stale { stale = false }
        setQueue(r)
    }

    static let restoreLimit: TimeInterval = 100
    func restore(newBranch: Bool = false) async {
        guard let app, !restoring else { return }
        restoring = true; restoreSlow = false; restoreError = nil
        let slow = Task { [weak self] in try await Task.sleep(for: .seconds(20)); self?.restoreSlow = true }
        defer { restoring = false; restoreSlow = false; slow.cancel() }
        let old = sid
        do {
            let r = try await app.api(sid: sid).post("/api/tabs/\(old)/unarchive", ["new": newBranch, "key": API.newKey()], timeout: Self.restoreLimit)
            if let ask = r.s("ask") { askBranch = ask; return }
            let id = r.s("id") ?? old
            if let words = r.s("draft"), app.draft(id).isEmpty { app.setDraft(id, words) }
            if id == old { await app.loadTabs(); await poll() } else { await move(to: id) }
            if app.tab(sid) == nil { restoreError = "чат вернулся, но в списке его ещё нет" }
        } catch {
            guard archived != nil else { return }
            restoreError = (error as? APIError)?.net == true ? "Мак не ответил" : error.localizedDescription
        }
    }

    private func move(to id: String) async {
        guard let app, id != sid, loaded else { return }
        for _ in 0..<10 where app.tab(id) == nil {
            await app.loadTabs()
            if app.tab(id) == nil { try? await Task.sleep(for: .milliseconds(500)) }
        }
        guard app.tab(id) != nil, id != sid else { return }
        let old = sid
        gen += 1
        cursor = (cursor?.db ?? 0, 0)
        app.moved(old, to: id, self)
        sid = id
        archived = nil; canRestore = false; restoreError = nil; paused = false; queue = []
        await poll()
    }

    func refresh() async {
        guard loaded else { await load(); return }
        for _ in 0..<250 where polling || loading { try? await Task.sleep(for: .milliseconds(40)) }
        await poll()
    }

    func loadEarlier() async {
        guard let app, more, !loadingEarlier, loaded else { return }
        loadingEarlier = true; defer { loadingEarlier = false }
        let g = gen
        guard let r = try? await app.api(sid: sid).get("/api/tabs/\(sid)/messages?before=\(first.db)&ts=\(q(first.ts))&turns=\(Self.turns)"), g == gen else { return }
        if let f = r.o("first") { first = (f.i("db") ?? first.db, f.s("ts") ?? first.ts) }
        more = r.b("more")
        entries = make(r.a("items"), earlier: true) + entries
        rebuild()
    }

    private func setQueue(_ r: JSON) {
        let list = r.a("queue").map { QueueItem(id: $0.s("id") ?? UUID().uuidString, text: $0.s("text") ?? "", failed: $0.b("failed"), wait: $0.b("wait"), tries: $0.i("tries") ?? 0, key: $0.s("key") ?? "", why: $0.s("why") ?? "", answer: $0.b("answer")) }
        for it in list { app?.matchOut(sid, it.text, key: it.key) }
        if list != queue { queue = list; version += 1 }
        let a = r.s("archived")
        if a != archived { archived = a }
        if let id = r.s("moved"), id != sid { Task { await move(to: id) } }
        if canRestore != r.b("can_restore") { canRestore = r.b("can_restore") }
        let p = r.b("paused")
        if p != paused { paused = p }
    }

    private func make(_ items: [JSON], earlier: Bool) -> [Entry] {
        var out: [Entry] = []

        var ids = earlier ? Array((prevId - items.count)..<prevId) : []
        if earlier { prevId -= items.count }
        func id() -> Int { if earlier { return ids.removeFirst() }; nextId += 1; return nextId }
        for it in items {
            let ts = it.s("ts"), text = it.s("text") ?? ""
            switch it.s("k") {
            case "user":
                let e = Entry(id: id(), kind: .user, text: text, ts: ts)
                e.files = it.strings("files"); e.paths = it.strings("paths")
                e.pending = it.b("pending"); e.cancelled = it.b("cancelled")
                e.note = e.cancelled ? "отменено" : e.pending ? "в очереди: вкладка занята" : (it.s("why") ?? (it.s("source") == "phone" ? "с телефона" : ""))
                if let mid = it.s("id") { users[mid] = e }
                app?.matchOut(sid, text)
                out.append(e)
            case "text": out.append(Entry(id: id(), kind: .text, text: text, ts: ts))
            case "thinking":
                let e = Entry(id: id(), kind: .thinking, text: text.trimmingCharacters(in: .whitespacesAndNewlines), ts: ts)
                e.russian = it.b("ru")
                out.append(e)
            case "tool":
                let e = Entry(id: id(), kind: .tool, text: "", ts: ts)
                e.name = it.s("name") ?? ""; e.label = it.s("label") ?? ""; e.detail = it.s("detail") ?? ""
                e.agent = it.s("agent") ?? ""; e.add = it.i("add"); e.del = it.i("del")
                if let tid = it.s("id") { tools[tid] = e }
                out.append(e)
            case "result":
                if let tid = it.s("id"), let t = tools[tid] { t.done = true; t.failed = it.b("err"); if !text.isEmpty { t.result = text }; t.images = it.strings("images") }
            case "end": out.append(Entry(id: id(), kind: .end, text: "", ts: ts))
            case "error": out.append(Entry(id: id(), kind: .error, text: text, ts: ts))
            case "started": if let mid = it.s("id"), let u = users[mid] { u.pending = false; u.note = "с телефона" }
            case "cancelled": if let mid = it.s("id"), let u = users[mid] { u.pending = false; u.cancelled = true; u.note = "отменено" }
            default: break
            }
        }
        return out
    }

    private func rebuild() {
        var out: [Row] = []
        var seg: [Entry] = []
        var lastUser: String?
        for e in entries {
            switch e.kind {
            case .user:
                out += Self.done(seg); seg = []
                out.append(.entry(e)); lastUser = e.ts
            case .end:
                let final = seg.last { $0.kind == .text }
                out += Self.done(seg)
                let d = Fmt.dur(lastUser, e.ts)
                out.append(.end(e.id, [d, Fmt.clock(e.ts)].compactMap { $0 }.joined(separator: " · "), final?.text))
                seg = []
            default: seg.append(e)
            }
        }
        out += Self.live(seg)
        rows = out
    }

    private static func special(_ e: Entry) -> Bool { e.kind == .tool && (e.name == "AskUserQuestion" || e.name == "ExitPlanMode") }

    static func label(_ list: [Entry]) -> String {
        let agents = list.filter { $0.kind == .tool && ($0.name == "Agent" || $0.name == "Task") }.count
        let tools = list.filter { $0.kind == .tool }.count - agents
        let msgs = list.filter { $0.kind == .text }.count
        let parts = [tools > 0 ? Fmt.count(tools, "tool") : nil, agents > 0 ? Fmt.count(agents, "agent") : nil,
                     msgs > 0 ? Fmt.count(msgs, "message") : nil].compactMap { $0 }
        return parts.isEmpty ? "Thinking" : parts.joined(separator: ", ")
    }

    static func done(_ seg: [Entry]) -> [Row] {
        guard !seg.isEmpty else { return [] }

        var shown = Set<Int>()
        var sawText = false, sawBreak = false
        for e in seg.reversed() {
            let brk = e.kind == .error || special(e)
            if brk { shown.insert(e.id); sawBreak = true }
            if e.kind == .text {
                if !sawText && !sawBreak { shown.insert(e.id) }
                sawText = true
            }
        }
        var out: [Row] = []
        var run: [Entry] = []
        func flush() {
            if run.count >= 3, let f = run.first { out.append(.steps(f.id, run, label(run))) }
            else { out += run.map(Row.entry) }
            run = []
        }
        for e in seg {
            if shown.contains(e.id) { flush(); out.append(.entry(e)) } else { run.append(e) }
        }
        flush()
        return out
    }

    static func live(_ seg: [Entry]) -> [Row] {
        guard !seg.isEmpty else { return [] }
        var out: [Row] = []

        var chunk: [Entry] = []
        func flush(_ isLast: Bool) {
            defer { chunk = [] }
            guard !chunk.isEmpty else { return }
            var body = chunk
            var trailing: [Entry] = []
            while let l = body.last, l.kind == .text { trailing.insert(l, at: 0); body.removeLast() }
            var latest: Entry?
            if isLast, let l = body.last { latest = l; body.removeLast() }
            if body.filter({ $0.kind == .tool }).count >= 2, let f = body.first {
                out.append(.group(f.id, body, label(body)))
            } else {
                out += body.map(Row.entry)
            }
            if let latest { out.append(.entry(latest)) }
            out += trailing.map(Row.entry)
        }
        for e in seg {
            if e.kind == .error || special(e) { flush(false); out.append(.entry(e)) } else { chunk.append(e) }
        }
        flush(true)
        return out
    }
}
