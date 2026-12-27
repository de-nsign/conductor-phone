import SwiftUI

struct Unsent: Identifiable, Equatable {
    var id: String, key: String, sid: String, text: String, why: String
    var local = false

    init(_ j: JSON) { id = j.s("id") ?? ""; key = j.s("key") ?? ""; sid = j.s("sid") ?? ""; text = j.s("text") ?? ""; why = j.s("why") ?? "" }
    init(_ o: Outgoing, lost: String) {
        id = o.id; key = o.id; sid = o.sid ?? ""; text = o.shown.isEmpty ? o.names.joined(separator: ", ") : o.shown; local = true
        why = o.state == "stuck" ? (o.why ?? "Мак не принял") : "новый чат: \(lost), уйдёт само"
    }
}

struct UnsentRow: View {
    @Environment(AppModel.self) private var model
    var item: Unsent

    var body: some View {
        Menu {
            if item.local, item.why != "" , model.out.contains(where: { $0.id == item.id && $0.state == "stuck" }) {
                Button { model.retryOut(item.id) } label: { Label("Отправить ещё раз", systemImage: "arrow.clockwise") }
            }
            Button { model.toNewChat(item) } label: { Label("В новый чат", systemImage: "square.and.pencil") }
            if !item.sid.isEmpty { Button { model.openChatLink(sid: item.sid, ws: "") } label: { Label("Открыть чат", systemImage: "bubble.left") } }
            Button { UIPasteboard.general.string = item.text } label: { Label("Скопировать", systemImage: "doc.on.doc") }
            Divider()
            Button(role: .destructive) { model.discard(item) } label: { Label("Удалить", systemImage: "trash") }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                Text("Не отправлено: \(item.why)").font(.ui(13)).foregroundStyle(Theme.yellow)
                Text(AppModel.norm(item.text).isEmpty ? "Фото" : AppModel.norm(item.text)).font(.ui(15.5)).foregroundStyle(Theme.text).lineLimit(2).multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 8).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityIdentifier("unsent")
    }
}

final class Courier: NSObject, URLSessionDelegate, @unchecked Sendable {
    static let shared = Courier()
    static let name = "outbox"
    @MainActor static var finished: (() -> Void)?

    private lazy var session: URLSession = {
        let c = URLSessionConfiguration.background(withIdentifier: Courier.name)
        c.isDiscretionary = false
        c.sessionSendsLaunchEvents = true
        return URLSession(configuration: c, delegate: self, delegateQueue: nil)
    }()

    func wakeUp() { _ = session }

    func send(_ api: API, base: URL, _ body: JSON) {
        guard let r = try? api.postRequest("/api/outbox", on: base), let d = try? JSONSerialization.data(withJSONObject: body) else { return }
        let f = FileManager.default.temporaryDirectory.appendingPathComponent("outbox.json")
        guard (try? d.write(to: f, options: .atomic)) != nil else { return }
        let task = session.uploadTask(with: r, fromFile: f)
        session.getAllTasks { all in all.filter { $0.taskIdentifier != task.taskIdentifier }.forEach { $0.cancel() } }
        task.resume()
    }

    func stop() { session.getAllTasks { $0.forEach { $0.cancel() } } }

    func urlSessionDidFinishEvents(forBackgroundURLSession session: URLSession) {
        Task { @MainActor in Courier.finished?(); Courier.finished = nil }
    }
}
