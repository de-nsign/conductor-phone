import SwiftUI

struct DocView: View {
    @Environment(AppModel.self) private var model
    var ref: DocRef
    @State private var doc: JSON?
    @State private var error: String?

    private var name: String { doc?.s("name") ?? ref.name }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let error { Text(error).font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.top, 80) }
                else if let doc {
                    let sub = [doc.s("dir") ?? "", doc.s("from").map { "из \($0)" } ?? ""].filter { !$0.isEmpty }.joined(separator: " · ")
                    if !sub.isEmpty { Text(sub).font(.ui(13)).foregroundStyle(Theme.faint) }
                    if let text = doc.s("text") {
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
        .environment(\.chatComputer, ref.pc)
        .environment(\.openURL, OpenURLAction { url in model.open(url, sid: ref.sid, ws: ref.ws, base: doc?.s("dir") ?? "") })
        .task {
            guard doc == nil else { return }
            do {
                let got = try await model.api(pc: ref.pc).get("/api/file?" + ref.query)
                if got.s("text") == nil {
                    if model.path.last == .doc(ref) { model.path.removeLast() }
                    model.openFile(ref)
                } else { doc = got }
            } catch { self.error = error.localizedDescription }
        }
    }
}
