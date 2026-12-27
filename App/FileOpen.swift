import SwiftUI
import QuickLook
import UniformTypeIdentifiers

struct FileOpen: Equatable {
    var ref: DocRef
    var name: String
    var progress: Double?
    var error: String?
    var local: URL?

    static let kinds: Set<String> = ["pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "pages", "numbers",
                                     "png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff",
                                     "mp4", "mov", "m4v", "mp3", "m4a", "wav", "aac", "flac", "zip", "usdz"]

    static let foreign: Set<String> = ["webm", "mkv", "avi", "ogg", "epub", "7z", "rar", "dmg", "pkg", "bin", "db", "sqlite"]
}

extension DocRef {
    var name: String {
        let clean = path.replacingOccurrences(of: #":\d+([-:]\d+)*$"#, with: "", options: .regularExpression)
        return clean.split(separator: "/").last.map(String.init) ?? clean
    }
    var query: String {
        var s = "path=\(q(path))"
        if let sid { s += "&sid=\(q(sid))" } else if let ws { s += "&ws=\(q(ws))" }
        if !base.isEmpty { s += "&base=\(q(base))" }
        return s
    }
    var viewed: Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return FileOpen.kinds.contains(ext) || FileOpen.foreign.contains(ext)
    }
}

extension AppModel {
    func openFile(_ ref: DocRef) {
        fileTask?.cancel()
        if let old = lastFile { try? FileManager.default.removeItem(at: old.deletingLastPathComponent()); lastFile = nil }
        file = FileOpen(ref: ref, name: ref.name)
        fileTask = Task {
            do {
                let api = api(pc: ref.pc)
                let info = try await api.get("/api/file?" + ref.query)
                try Task.checkCancellation()
                if info.s("text") != nil { file = nil; path.append(.doc(ref)); return }
                let name = info.s("name") ?? ref.name
                let url = try await api.download("/api/raw?" + ref.query, name: name) { p in
                    Task { @MainActor [weak self] in if self?.file?.ref == ref, self?.file?.error == nil { self?.file?.progress = p } }
                }
                lastFile = url
                try Task.checkCancellation()

                if Self.pictures.contains(url.pathExtension.lowercased()), UIImage(contentsOfFile: url.path) != nil {
                    file = nil; image = ImageRef(src: url.path, alt: name, local: url)
                } else if Self.shows(url) { file = nil; preview = url }
                else { file?.local = url; file?.error = "iPhone не умеет показывать такой файл" }
            } catch {
                if Task.isCancelled || error is CancellationError { return }
                file?.error = error.localizedDescription.prefix(1).uppercased() + error.localizedDescription.dropFirst()
            }
        }
    }

    private static let pictures: Set<String> = ["png", "jpg", "jpeg", "gif", "webp", "heic", "heif", "bmp", "tif", "tiff"]

    private static func shows(_ url: URL) -> Bool {
        let ext = url.pathExtension.lowercased()
        guard FileOpen.kinds.contains(ext) || UTType(filenameExtension: ext)?.conforms(to: .text) == true else { return false }
        #if targetEnvironment(macCatalyst)
        return QLPreviewController.canPreviewItem(url as NSURL)
        #else
        return QLPreviewController.canPreview(url as NSURL)
        #endif
    }

    func closeFile() { fileTask?.cancel(); file = nil }
}

struct FileCard: View {
    @Environment(AppModel.self) private var model
    var file: FileOpen
    @State private var shown = false

    var body: some View {
        ZStack {
            Color.black.opacity(shown ? 0.35 : 0.001).ignoresSafeArea()
            if shown || file.error != nil { card.transition(.opacity) }
        }
        .animation(.easeOut(duration: 0.15), value: shown)
        .task { try? await Task.sleep(for: .milliseconds(250)); shown = true }
    }

    private var card: some View {
        VStack(spacing: 16) {
            HStack(alignment: .top, spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(file.name).font(.ui(17, .semibold)).foregroundStyle(Theme.text).lineLimit(2).truncationMode(.middle)
                    Text(status).font(.ui(15)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("fileStatus")
                }
                Spacer(minLength: 0)
                Button { model.closeFile() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.dim)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Закрыть").accessibilityIdentifier("fileClose")
            }
            if file.error == nil {
                ProgressView(value: file.progress ?? 0).tint(Theme.link)
            } else {
                HStack(spacing: 10) {
                    if let local = file.local { ShareLink(item: local) { label("Поделиться") }.buttonStyle(.plain) }
                    Button { model.openFile(file.ref) } label: { label("Повторить") }.buttonStyle(.plain).accessibilityIdentifier("fileRetry")
                }
            }
        }
        .padding(18)
        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
        .padding(.horizontal, 24)
    }

    private var status: String {
        if let e = file.error { return e }
        guard let p = file.progress, p > 0 else { return "Загружаю…" }
        return "Загружаю… \(Int(p * 100)) %"
    }

    private func label(_ s: String) -> some View {
        Text(s).font(.ui(17, .semibold)).foregroundStyle(Theme.onSolid)
            .frame(maxWidth: .infinity).frame(height: 48).background(Theme.solid, in: .capsule).contentShape(.capsule)
    }
}
