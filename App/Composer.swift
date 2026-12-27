import SwiftUI
import PhotosUI
import AVFoundation

struct Attachment: Identifiable {
    let id = UUID()
    var image: UIImage
    var name: String
    var state = "up"
    var data: Data?
    var pc = ""
    var mention: String?
}

struct Composer: View {
    @Environment(AppModel.self) private var model
    var draftKey: String
    var wsId: String?
    var pc = ""
    var placeholder: String
    var modelLabel: String
    var modelIcon = false
    var canStop: Bool
    var focusOnAppear = false
    var header: (() -> AnyView)? = nil
    var onModel: () -> Void
    var onStop: () -> Void
    var onSend: (_ typed: String, _ mentions: [String], _ files: [String], _ mode: String) -> Void

    @State private var files: [Attachment] = []
    @State private var picks: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showCamera = false
    @State private var confirmStop = false
    @State private var rec = Recorder()
    @State private var transcribing = false
    @State private var micAsked = false

    @State private var after: String?

    @State private var pausedAt = Date.distantPast
    @State private var intents: [URL: String] = [:]
    @FocusState private var focused: Bool
    @State private var open = false

    private var text: Binding<String> {
        Binding(get: { model.draft(draftKey) }, set: { model.setDraft(draftKey, $0) })
    }
    private var hasText: Bool { !model.draft(draftKey).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }

    private var canSend: Bool { transcribing ? after == nil : hasText && !files.contains { $0.mention == nil } }

    private var expanded: Bool {
        if rec.recording { return hasText || header != nil }
        return open || focused || hasText || transcribing || header != nil || !model.voice.kept(draftKey).isEmpty
    }
    private var recOnly: Bool { rec.recording && !expanded }

    private func circle(_ fill: Color) -> some View { Circle().fill(fill).frame(width: 36, height: 36) }
    private var micButton: some View {
        Button { mic() } label: {
            ZStack {
                circle(Theme.ink(0.1))
                if transcribing { ProgressView().tint(Theme.text) }
                else { Image(systemName: "mic").font(.system(size: 17)).foregroundStyle(Theme.text) }
            }
        }
        .buttonStyle(.plain).disabled(transcribing)
        .accessibilityLabel("Голос").accessibilityIdentifier("mic")
    }
    private var stopButton: some View {
        Button { confirmStop = true } label: {
            ZStack { circle(Theme.solid); Image(systemName: "stop.fill").font(.system(size: 13, weight: .bold)).foregroundStyle(Theme.onSolid) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Остановить").accessibilityIdentifier("stopButton")
    }

    private var recBar: some View {
        HStack(spacing: 8) {
            recButton("xmark", Theme.ink(0.06), Theme.text, 17, "Отменить запись", "recCancel") { rec.cancel() }
            RecWave(rec: rec).padding(.horizontal, 8)
            recButton("pause.fill", Theme.ink(0.1), Theme.text, 15, "Пауза: текст в поле", "recPause") { finish(nil) }
            recButton("arrow.up", Theme.solid, Theme.onSolid, 17, "Закончить и отправить", "recSend") { finish("steer") }
        }
    }
    private func recButton(_ icon: String, _ fill: Color, _ ink: Color, _ size: CGFloat, _ label: String, _ id: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            ZStack { circle(fill); Image(systemName: icon).font(.system(size: size, weight: .medium)).foregroundStyle(ink) }.contentShape(Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityIdentifier(id)
    }
    private var plusMenu: some View {
        Menu {
            Button("Фото из галереи", systemImage: "photo.on.rectangle") { showPhotos = true }
            Button("Снять камерой", systemImage: "camera") { showCamera = true }
        } label: {
            Image(systemName: "plus").font(.system(size: 20, weight: .regular)).foregroundStyle(Theme.text).frame(width: 30, height: 36)
        }
        .accessibilityLabel("Приложить фото")
        .accessibilityIdentifier("plusMenu")
    }

    private var field: some View {
        VStack(alignment: .leading, spacing: 0) {
            if expanded, let header { header().padding(.bottom, 10) }
            if expanded, !files.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(files) { f in
                            ZStack(alignment: .topTrailing) {
                                Image(uiImage: f.image).resizable().aspectRatio(contentMode: .fill).frame(width: 60, height: 60)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay { if f.state == "up" { ProgressView().tint(.white) } else if f.state == "err" { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.red) } }
                                    .opacity(f.state == "ok" ? 1 : 0.55)
                                Button { files.removeAll { $0.id == f.id } } label: {
                                    Image(systemName: "xmark.circle.fill").font(.system(size: 18)).symbolRenderingMode(.palette).foregroundStyle(.white, .black.opacity(0.7))
                                }
                                .offset(x: 6, y: -6).accessibilityLabel("Убрать")
                            }
                        }
                    }
                    .padding(.top, 6).padding(.trailing, 6)
                }
                .padding(.bottom, 10)
            }
            if expanded, !rec.recording { keptRecs }
            HStack(spacing: 0) {
                if !expanded, !rec.recording { plusMenu.padding(.trailing, 13).transition(.opacity) }
                TextField(transcribing ? "Расшифровываю…" : placeholder, text: text, axis: .vertical)
                    .font(.ui(17)).lineLimit(expanded ? 1...8 : 1...1).focused($focused).tint(Theme.link)

                    .frame(minHeight: recOnly ? 0 : expanded ? 61 : 47, maxHeight: recOnly ? 0 : nil, alignment: expanded ? .topLeading : .leading)
                    .opacity(recOnly ? 0 : 1).allowsHitTesting(!recOnly).accessibilityHidden(recOnly)
                    .accessibilityIdentifier("composerField")
                if !expanded, !rec.recording {
                    HStack(spacing: 8) { if canStop { stopButton }; micButton }.padding(.leading, 8).transition(.opacity)
                }
            }
            if rec.recording {
                recBar.padding(.leading, expanded ? -5 : 0).transition(.opacity)
            } else if expanded {
                HStack(spacing: 12) {
                    plusMenu.padding(.leading, -7)
                    Spacer(minLength: 0)
                    Button(action: onModel) {
                        HStack(spacing: 8) {
                            if modelIcon { ClaudeIcon(size: 16) }
                            Text(modelLabel).font(.ui(14, .medium)).foregroundStyle(Theme.text.opacity(0.9)).lineLimit(1)
                        }
                        .padding(.trailing, 5).frame(height: 36).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("modelButton")
                    if canStop && transcribing && !hasText { stopButton }
                    if canStop && hasText {
                        Button { send("queue") } label: {
                            ZStack { circle(Theme.ink(0.14)); Image(systemName: "text.line.last.and.arrowtriangle.forward").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text) }
                        }
                        .buttonStyle(.plain).disabled(!canSend)
                        .accessibilityLabel("В очередь").accessibilityIdentifier("queueButton")
                    }
                    micButton
                    if canStop && !hasText && !transcribing { stopButton } else {
                        Button { send("steer") } label: {
                            ZStack { circle(canSend ? Theme.solid : Theme.solidOff); Image(systemName: "arrow.up").font(.system(size: 16, weight: .semibold)).foregroundStyle(canSend ? Theme.onSolid : Theme.onSolidOff) }
                        }
                        .buttonStyle(.plain).disabled(!canSend)
                        .accessibilityLabel("Отправить").accessibilityIdentifier("sendButton")
                    }
                }
                .transition(.opacity)
            }
        }
        .padding(.leading, expanded ? 21 : recOnly ? 10 : 9).padding(.trailing, expanded ? 16 : recOnly ? 10 : 5.5)
        .padding(.top, expanded ? 22 : recOnly ? 10 : 0).padding(.bottom, expanded ? 16 : recOnly ? 10 : 0)
        .frame(minHeight: 47)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: expanded ? 30 : recOnly ? 28 : 23.5, style: .continuous))
        .contentShape(RoundedRectangle(cornerRadius: 30, style: .continuous))
        .onTapGesture { if !recOnly { focused = true } }
    }

    var body: some View {
        field
        .padding(.horizontal, expanded ? -4 : 4)
        .padding(.bottom, focused ? 7 : 0)
        .animation(.snappy(duration: 0.22), value: expanded)
        .animation(.snappy(duration: 0.22), value: rec.recording)
        .onChange(of: rec.recording) { _, r in model.recording = r }
        .onChange(of: focused) { _, f in if !f { open = false } }
        .onChange(of: open) { _, o in if o { focused = true } }
        .photosPicker(isPresented: $showPhotos, selection: $picks, maxSelectionCount: 8, matching: .images)
        .onChange(of: picks) { _, items in
            guard !items.isEmpty else { return }
            picks = []
            for it in items {
                Task {
                    guard let data = try? await it.loadTransferable(type: Data.self), let img = UIImage(data: data) else { return }
                    attach(img, name: "photo-\(Int(Date().timeIntervalSince1970) % 100000).jpg")
                }
            }
        }
        .fullScreenCover(isPresented: $showCamera) { CameraPicker { img in attach(img, name: "camera.jpg") }.ignoresSafeArea() }
        .confirmationDialog("Остановить агента в этой вкладке?", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("Остановить", role: .destructive, action: onStop)
        }
        .onChange(of: wsId) { _, _ in files = [] }
        .onChange(of: pc) { _, to in for f in files { upload(f, to: to) } }
        .onAppear { if focusOnAppear { open = true; focused = true } }
        .onDisappear { if rec.recording { rec.cancel(); model.recording = false } }
    }

    private func send(_ mode: String) {
        if transcribing { if after == nil { after = mode }; return }
        if files.contains(where: { $0.state == "up" }) { model.alert = "Фото ещё загружается"; return }
        if files.contains(where: { $0.state == "err" }) { model.alert = "Одно фото не загрузилось: убери его крестиком"; return }
        let typed = model.draft(draftKey).trimmingCharacters(in: .whitespacesAndNewlines)
        let mentions = files.compactMap(\.mention), names = files.map(\.name)
        guard !typed.isEmpty || !mentions.isEmpty else { return }
        model.setDraft(draftKey, ""); files = []
        onSend(typed, mentions, names, mode)
    }

    private func attach(_ img: UIImage, name: String) {
        let small = shrink(img)
        let a = Attachment(image: small.preparingThumbnail(of: CGSize(width: 180, height: 180)) ?? small, name: name,
                           data: small.jpegData(compressionQuality: 0.88))
        files.append(a)
        upload(a, to: pc)
    }
    private func upload(_ a: Attachment, to: String) {
        mark(a.id) { $0.state = "up"; $0.mention = nil; $0.pc = to }

        let current = { files.first { $0.id == a.id }?.pc == to }
        let api = model.api(pc: to), ws = wsId ?? "", name = a.name
        Task {
            guard let data = a.data else { mark(a.id) { $0.state = "err" }; return }
            do {
                let r = try await api.again { try await api.postBlob("/api/attach?ws=\(q(ws))&name=\(q(name))", data, type: "image/jpeg") }
                guard current() else { return }
                mark(a.id) { $0.state = "ok"; $0.mention = r.s("mention"); $0.name = r.s("name") ?? name }
            } catch {
                guard current() else { return }
                mark(a.id) { $0.state = "err" }
                model.alert = "Фото не загрузилось: \(error.localizedDescription)"
            }
        }
    }
    private func mark(_ id: UUID, _ f: (inout Attachment) -> Void) {
        if let i = files.firstIndex(where: { $0.id == id }) { f(&files[i]) }
    }

    private func shrink(_ img: UIImage) -> UIImage {
        let side = max(img.size.width, img.size.height) * img.scale
        let k = min(1, 2000 / side)
        let size = CGSize(width: (img.size.width * img.scale * k).rounded(), height: (img.size.height * img.scale * k).rounded())
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        return UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
    }

    private func mic() {
        guard !rec.recording, !micAsked, !justPaused else { return }
        micAsked = true
        Task {
            defer { micAsked = false }
            if await rec.start(Voice.file(for: draftKey)) { model.voice.warm() }
            else { model.alert = "Нет доступа к микрофону: разреши его в Настройках iPhone" }
        }
    }

    private func finish(_ mode: String?) {
        guard rec.recording else { return }
        if mode == nil { pausedAt = .now }
        guard let url = rec.stop() else { return }
        hear(url, mode)
    }
    private var justPaused: Bool { Date.now.timeIntervalSince(pausedAt) < 0.8 }

    private func hear(_ url: URL, _ mode: String?) {
        let key = draftKey
        after = mode; transcribing = true
        Task {
            do {
                let t = try await model.voice.text(url)
                let before = model.draft(key)
                model.setDraft(key, before.isEmpty ? t : before.trimmingCharacters(in: .whitespaces) + " " + t)
                model.voice.forget(url); intents[url] = nil
                let go = mode ?? after
                transcribing = false; after = nil
                if let go { send(go) } else { pausedAt = .now }
            } catch {
                intents[url] = mode ?? after
                transcribing = false; after = nil
                model.voice.keep(url)
                model.alert = "Не расшифровалось: \(error.localizedDescription). Запись сохранена, нажми «Ещё раз»"
            }
        }
    }

    @ViewBuilder private var keptRecs: some View {
        ForEach(transcribing ? [] : model.voice.kept(draftKey)) { r in
            HStack(spacing: 8) {
                Image(systemName: "waveform").font(.system(size: 14)).foregroundStyle(Theme.dim)
                Text("Запись \(r.clock)").font(.ui(14)).foregroundStyle(Theme.body).monospacedDigit()
                Spacer(minLength: 0)
                Button("Ещё раз") { hear(r.url, intents[r.url]) }.font(.ui(14, .semibold)).foregroundStyle(Theme.link).accessibilityIdentifier("voiceRetry")
                Button { model.voice.forget(r.url) } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim).frame(width: 30, height: 30) }
                    .accessibilityLabel("Удалить запись")
            }
            .buttonStyle(.plain).padding(.bottom, 8)
        }
    }
}

@MainActor @Observable
final class Recorder {
    var recording = false
    var clock = "0:00"

    private(set) var levels: [Double] = []
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var timer: Timer?
    @ObservationIgnored private var started = Date()
    @ObservationIgnored private var url: URL?

    func start(_ to: URL) async -> Bool {
        if ProcessInfo.processInfo.arguments.contains("-uitest") { return fake(to) }
        guard await AVAudioApplication.requestRecordPermission() else { return false }
        do {
            let s = AVAudioSession.sharedInstance()
            try s.setCategory(.playAndRecord, mode: .default, options: [.defaultToSpeaker, .allowBluetoothHFP])
            try s.setActive(true)
            let r = try AVAudioRecorder(url: to, settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1,
                AVEncoderAudioQualityKey: AVAudioQuality.high.rawValue])
            r.isMeteringEnabled = true
            guard r.record() else { return false }
            recorder = r; url = to
            run()
            return true
        } catch { return false }
    }

    private func run() {
        started = .now; clock = "0:00"; levels = []; recording = true
        let t = Timer(timeInterval: 0.07, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        RunLoop.main.add(t, forMode: .common)
        timer = t
    }

    private func tick() {
        guard recording else { return }
        let past = Date.now.timeIntervalSince(started), s = Int(past)
        let now = "\(s / 60):" + String(format: "%02d", s % 60)
        if now != clock { clock = now }
        var level = abs(sin(past * 2.1) * sin(past * 9))
        if let r = recorder {
            r.updateMeters()
            level = min(1, max(0, (Double(r.averagePower(forChannel: 0)) + 45) / 35))
        }
        levels.append(level)
        if levels.count > 120 { levels.removeFirst(levels.count - 120) }
    }

    func stop() -> URL? {
        recorder?.stop(); recorder = nil
        timer?.invalidate(); timer = nil
        recording = false
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        guard let u = url else { return nil }
        url = nil
        let size = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? Int ?? 0
        if size > 1000 { return u }
        try? FileManager.default.removeItem(at: u)
        return nil
    }
    func cancel() { if let u = stop() { try? FileManager.default.removeItem(at: u) } }

    private func fake(_ to: URL) -> Bool {
        do {
            let f = try AVAudioFile(forWriting: to, settings: [AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 44100, AVNumberOfChannelsKey: 1])
            guard let b = AVAudioPCMBuffer(pcmFormat: f.processingFormat, frameCapacity: 88200) else { return false }
            b.frameLength = 88200
            for i in 0..<88200 { b.floatChannelData![0][i] = 0.2 * sin(Float(i) * 0.06) }
            try f.write(from: b)
        } catch { return false }
        url = to
        run()
        return true
    }
}

private struct RecWave: View {
    var rec: Recorder
    var body: some View {
        HStack(spacing: 8) {
            Canvas { c, size in
                let step = 5.5, dot = 2.5
                let n = Int(size.width / step), tail = Array(rec.levels.suffix(n))
                for i in 0..<n {
                    let k = i - (n - tail.count)
                    let h = dot + (k >= 0 ? tail[k] : 0) * (size.height - dot)
                    let r = CGRect(x: Double(i) * step, y: (size.height - h) / 2, width: dot, height: h)
                    c.fill(Path(roundedRect: r, cornerRadius: dot / 2), with: .color(Theme.text.opacity(0.75)))
                }
            }
            .frame(height: 28).frame(maxWidth: .infinity)
            Text(rec.clock).font(.ui(12)).monospacedDigit().foregroundStyle(Theme.dim)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Идёт запись").accessibilityValue(rec.clock).accessibilityIdentifier("recWave")
    }
}

struct CameraPicker: UIViewControllerRepresentable {
    var done: (UIImage) -> Void
    @Environment(\.dismiss) private var dismiss
    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIViewController(context: Context) -> UIImagePickerController {
        let p = UIImagePickerController()
        p.sourceType = UIImagePickerController.isSourceTypeAvailable(.camera) ? .camera : .photoLibrary
        p.delegate = context.coordinator
        return p
    }
    func updateUIViewController(_ c: UIImagePickerController, context: Context) {}
    final class Coord: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        var parent: CameraPicker
        init(_ p: CameraPicker) { parent = p }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) {
            if let img = info[.originalImage] as? UIImage { parent.done(img) }
            parent.dismiss()
        }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { parent.dismiss() }
    }
}
