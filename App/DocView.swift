import SwiftUI
import QuickLook

struct DocView: View {
    @Environment(AppModel.self) private var model
    var ref: DocRef
    @State private var doc: JSON?
    @State private var error: String?
    @State private var preview: URL?
    @State private var opening = false

    private var query: String {
        var s = "path=\(q(ref.path))"
        if let sid = ref.sid { s += "&sid=\(q(sid))" } else if let ws = ref.ws { s += "&ws=\(q(ws))" }
        if !ref.base.isEmpty { s += "&base=\(q(ref.base))" }
        return s
    }
    private var name: String {
        doc?.s("name") ?? ref.path.replacingOccurrences(of: #":\d+([-:]\d+)*$"#, with: "", options: .regularExpression).split(separator: "/").last.map(String.init) ?? ref.path
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let error { Text(error).font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.top, 80) }
                else if let doc {
                    let sub = [doc.s("dir") ?? "", doc.s("from").map { "из \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !sub.isEmpty { Text(sub).font(.ui(13)).foregroundStyle(Theme.faint) }
                    if let img = doc.s("image") { FeedImage(src: img, alt: name) }
                    else if doc["raw"] != nil {
                        Text("Это не текст: откроется просмотром iPhone").font(.ui(15)).foregroundStyle(Theme.dim)
                        Button(opening ? "Загружаю…" : "Открыть файл") { openRaw() }.buttonStyle(.glassProminent).disabled(opening)
                    } else if let text = doc.s("text") {
                        if doc.b("md") || name.lowercased().hasSuffix(".md") || name.lowercased().hasSuffix(".markdown") {
                            MarkdownView(blocks: Markdown.parse(text))
                        } else {
                            RichText(text: AttributedString(text), size: 12.5, color: Theme.body, mono: true, lineSpacing: 2)
                        }
                    }
                } else { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
            }
            .padding(.horizontal, 20).padding(.vertical, 12)
            .frame(maxWidth: .infinity, alignment: .leading)
            .containerRelativeFrame(.horizontal)
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(Theme.bg)
        .navigationTitle(name).navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let text = doc?.s("text") {
                ToolbarItem(placement: .topBarTrailing) { CopyButton(text: text) }
            }
        }
        .quickLookPreview($preview)
        .environment(\.openURL, OpenURLAction { url in model.open(url, sid: ref.sid, ws: ref.ws, base: doc?.s("dir") ?? "") })
        .task {
            guard doc == nil else { return }
            do { doc = try await model.api.get("/api/file?" + query) } catch { self.error = error.localizedDescription }
        }
    }

    private func openRaw() {
        opening = true
        Task {
            defer { opening = false }
            do { preview = try await model.api.download("/api/raw?" + query, name: name) }
            catch { model.alert = "Файл не открылся: \(error.localizedDescription)" }
        }
    }
}
