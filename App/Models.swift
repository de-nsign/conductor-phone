import Foundation

struct QOption: Equatable { var label: String; var description: String? }

struct Question: Equatable, Identifiable {
    var id: String; var header: String?; var question: String; var options: [QOption]
    var multi: Bool; var other: Bool; var secret: Bool
    init(_ j: JSON) {
        id = j.s("id") ?? ""; header = j.s("header"); question = j.s("question") ?? ""
        options = j.a("options").map { QOption(label: $0.s("label") ?? "", description: $0.s("description")) }
        multi = j.b("multi"); other = j.b("other"); secret = j.b("secret")
    }
}

enum TabState: String { case working, ask, waiting, queued, error, idle

    var text: String {
        switch self {
        case .working: "Working"; case .ask: "Needs answer"; case .waiting: "Waiting"; case .queued: "Queued"
        case .error: "Error"; case .idle: ""
        }
    }
}

struct BgTask: Equatable {
    var type: String; var text: String; var since: String?
    init(_ j: JSON) { type = j.s("type") ?? ""; text = j.s("text") ?? ""; since = j.s("since") }
}

struct Tab: Identifiable, Equatable, Hashable {
    var id: String; var title: String; var status: String; var model: String?; var effort: String?
    var unread: Bool; var lastAt: String?; var endAt: String?; var workspaceId: String; var branch: String?
    var repo: String; var agent: String; var question: [Question]?
    var running: Bool; var queued: Int; var archived: Bool; var fast: Bool
    var tasks: [BgTask]
    var notify: Bool
    var pc = ""
    var createdAt: String

    init(_ j: JSON) {
        id = j.s("id") ?? ""; title = j.s("title") ?? "Untitled"; status = j.s("status") ?? "idle"
        model = j.s("model"); effort = j.s("effort"); unread = (j.i("unread") ?? 0) > 0
        lastAt = j.s("last_at"); endAt = j.s("end_at"); workspaceId = j.s("workspace_id") ?? ""
        branch = j.s("branch"); repo = j.s("repo") ?? ""; agent = j.s("agent") ?? "claude"
        let qs = j.a("question").map(Question.init); question = qs.isEmpty ? nil : qs
        let p = j.o("phone") ?? [:]; running = p.b("running"); queued = p.i("queued") ?? 0
        archived = j.b("archived"); fast = j.b("fast"); tasks = j.a("tasks").map(BgTask.init); notify = j.b("notify")
        createdAt = j.s("created_at") ?? ""
    }

    static func == (a: Tab, b: Tab) -> Bool {
        a.id == b.id && a.title == b.title && a.status == b.status && a.model == b.model && a.effort == b.effort
            && a.unread == b.unread && a.lastAt == b.lastAt && a.endAt == b.endAt && a.workspaceId == b.workspaceId
            && a.branch == b.branch && a.repo == b.repo && a.question == b.question && a.running == b.running
            && a.queued == b.queued && a.fast == b.fast && a.tasks == b.tasks && a.notify == b.notify && a.pc == b.pc
    }
    func hash(into h: inout Hasher) { h.combine(id) }

    var state: TabState {
        if running { return .working }
        if question != nil { return .ask }
        if status == "working" { return .working }
        if queued > 0 { return .queued }
        if status == "waiting" { return .waiting }
        if status == "error" { return .error }
        return .idle
    }
    var canStop: Bool { running || queued > 0 || status == "working" }
}

struct AppUpdate: Equatable {
    var build: Int; var url: URL
    init?(_ j: JSON?) {
        guard let j, let b = j.i("build"), b > API.build, let u = URL(string: j.s("url") ?? "") else { return nil }
        build = b; url = u
    }
}

struct Repo: Identifiable, Equatable, Hashable {
    var id: String; var name: String
    init(_ j: JSON) { id = j.s("id") ?? ""; name = j.s("name") ?? "" }
}

struct Workspace: Identifiable, Equatable, Hashable {
    var id: String; var name: String; var branch: String?; var repo: String; var model: String?; var effort: String?
    init(_ j: JSON) {
        id = j.s("id") ?? ""; name = j.s("name") ?? ""; branch = j.s("branch"); repo = j.s("repo") ?? ""
        model = j.s("model"); effort = j.s("effort")
    }
    var title: String { "\(repo) · \(name)" }
}

struct Window: Equatable { var used: Int?; var reset: Double?
    init(_ j: JSON?) { used = j?.i("used"); reset = j?.d("reset") }
}

struct Account: Equatable, Identifiable {
    var name: String; var group: String; var kind: String?; var note: String; var five: Window; var week: Window
    var id: String { group + "/" + name }
    init(_ j: JSON) {
        name = j.s("name") ?? ""; group = j.s("group") ?? ""; kind = j.s("kind"); note = j.s("note") ?? ""
        five = Window(j.o("five")); week = Window(j.o("week"))
    }
}

struct Limits: Equatable {
    var main: Account; var accounts: [Account]
    init?(_ j: JSON?) {
        guard let j else { return nil }
        main = Account(j)
        let list = j.a("accounts").map(Account.init)
        accounts = list.isEmpty ? [main] : list
    }
}

struct FavModel: Identifiable, Equatable {
    var id: String; var model: String; var level: String?; var agent: String
    init(_ j: JSON) { id = j.s("id") ?? UUID().uuidString; model = j.s("model") ?? ""; level = j.s("thinkingLevel"); agent = j.s("agent") ?? "claude" }
}

struct CatalogModel: Identifiable, Equatable {
    var agent: String; var model: String; var label: String; var efforts: [String]; var fast: Bool
    var id: String { agent + "/" + model }
    init(_ j: JSON) { agent = j.s("agent") ?? "claude"; model = j.s("model") ?? ""; label = j.s("label") ?? ""; efforts = j.strings("efforts"); fast = j.b("fast") }
}

enum Fmt {
    static let iso: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]; return f }()
    static let iso2: ISO8601DateFormatter = { let f = ISO8601DateFormatter(); f.formatOptions = [.withInternetDateTime]; return f }()
    static func date(_ s: String?) -> Date? {
        guard let s, !s.isEmpty else { return nil }
        if let d = iso.date(from: s) ?? iso2.date(from: s) { return d }
        return iso2.date(from: s.replacingOccurrences(of: " ", with: "T") + (s.hasSuffix("Z") ? "" : "Z"))
    }

    static func ran(_ s: String?, now: Date = .now) -> String {
        guard let d = date(s) else { return "" }
        let t = max(0, Int(now.timeIntervalSince(d)))
        return t < 60 ? "\(t)s" : "\(t / 60)m, \(t % 60)s"
    }

    static func ago(_ s: String?, now: Date = .now) -> String {
        guard let d = date(s) else { return "" }
        let t = now.timeIntervalSince(d)
        if t < 60 { return "Now" }
        if t < 3600 { return "\(Int(t / 60))m" }
        if t < 86400 { return "\(Int(t / 3600))h" }
        return "\(Int(t / 86400))d"
    }
    static func clock(_ s: String?) -> String {
        guard let d = date(s) else { return "" }
        let f = DateFormatter(); f.locale = Locale(identifier: "ru_RU"); f.dateFormat = "HH:mm"
        return f.string(from: d)
    }
    static func dur(_ a: String?, _ b: String?) -> String? {
        guard let x = date(a), let y = date(b) else { return nil }
        let s = max(0, Int(y.timeIntervalSince(x).rounded()))
        if s < 60 { return "\(s)s" }
        let m = s / 60
        return m < 60 ? "\(m)m \(s % 60)s" : "\(m / 60)h \(m % 60)m"
    }

    static func model(_ m: String?) -> String {
        var parts = (m ?? "").replacingOccurrences(of: "-1m", with: "").split(separator: "-").map(String.init)
        guard !parts.isEmpty else { return "" }
        let name = parts.removeFirst()
        return name.prefix(1).uppercased() + name.dropFirst() + (parts.isEmpty ? "" : " " + parts.joined(separator: "."))
    }
    static func effort(_ e: String?) -> String {
        guard let e, !e.isEmpty else { return "" }
        if e == "xhigh" { return "XHigh" }
        return e.prefix(1).uppercased() + e.dropFirst()
    }

    static func effortShort(_ e: String?) -> String {
        switch e ?? "" {
        case "minimal": "Min"
        case "low": "L"
        case "medium": "M"
        case "high": "H"
        case "xhigh": "xH"
        case "max": "Max"
        case "ultra", "ultracode": "Ultra"
        default: ""
        }
    }

    static func effortLong(_ e: String?) -> String { e == "xhigh" ? "Extra high" : effort(e) }
    static func modelLine(_ m: String?, _ e: String?) -> String {
        [model(m), effort(e)].filter { !$0.isEmpty }.joined(separator: " · ")
    }
    static let days = ["в воскресенье", "в понедельник", "во вторник", "в среду", "в четверг", "в пятницу", "в субботу"]
    static func reset(_ ts: Double?, five: Bool) -> String {
        guard let ts, ts > 0 else { return five ? "Новое окно начнётся с первого сообщения" : "" }
        let d = Date(timeIntervalSince1970: ts), cal = Calendar.current
        let f = DateFormatter(); f.dateFormat = "HH:mm"
        let hm = f.string(from: d)
        let diff = cal.dateComponents([.day], from: cal.startOfDay(for: .now), to: cal.startOfDay(for: d)).day ?? 0
        if diff <= 0 { return "Сброс в \(hm)" }
        if diff == 1 { return "Сброс завтра в \(hm)" }
        return "Сброс \(days[cal.component(.weekday, from: d) - 1]) в \(hm)"
    }

    static func count(_ n: Int, _ word: String) -> String { "\(n) \(word)\(n == 1 ? "" : "s")" }
    static func plural(_ n: Int, _ one: String, _ few: String, _ many: String) -> String {
        let m = n % 100, k = n % 10
        return "\(n) " + (m > 10 && m < 20 ? many : k == 1 ? one : k > 1 && k < 5 ? few : many)
    }
}
