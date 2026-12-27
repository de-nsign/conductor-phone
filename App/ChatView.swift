import SwiftUI

struct ChatView: View {
    @Environment(AppModel.self) private var model
    let opened: String
    private var sid: String { model.now(opened) }
    @State private var showModels = false
    @State private var atBottom = true
    @State private var holding = true
    @State private var keyboard = false
    @State private var jump = 0

    var body: some View {
        let live = model.tab(sid)
        let t = live ?? model.archived[sid]
        let chat = model.chat(sid)
        FeedView(chat: chat, sid: sid, working: live?.state == .working,
                 atBottom: $atBottom, holding: $holding, jump: jump)
            .background(Theme.bg)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                VStack(spacing: 8) {
                    if let live {
                        if model.isOff(live.pc), !model.pcLabel(live.pc).isEmpty {
                            Text("\(model.pcLabel(live.pc)): \(model.offText(live.pc))").font(.ui(12)).foregroundStyle(Theme.dim).accessibilityIdentifier("chatOff")
                        }
                        if !model.uiWarn.isEmpty, live.pc.isEmpty {
                            Text("Сообщения ждут на Маке, до Кондуктора не дойти: \(model.uiWarn)").font(.ui(12)).foregroundStyle(Theme.yellow)
                        }
                        if live.question != nil, !(model.asks[sid].map { $0.sent && $0.key == live.question?.map(\.id).joined(separator: "\n") } ?? false) { AskCard(tab: live) }
                        if !live.tasks.isEmpty { TasksBar(tasks: live.tasks) }
                        Composer(draftKey: sid, wsId: live.workspaceId, pc: live.pc, placeholder: live.question != nil ? "Или напиши сообщение" : "Ask to make changes",
                                 modelLabel: model.modelLabel(live.model, live.effort, live.agent), modelIcon: live.agent == "claude", canStop: live.canStop,
                                 onModel: { showModels = true },
                                 onStop: { stop() },
                                 onSend: { model.send(sid: sid, $0); return true })
                    } else if chat.archived != nil { ArchivedBar(chat: chat) }
                }
                .padding(.horizontal, 12).padding(.bottom, live == nil && chat.archived == nil ? 0 : 6)
                .overlay(alignment: .topTrailing) { floatingButtons }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text(t?.title ?? "Чат").font(.ui(16, .semibold)).foregroundStyle(Theme.text).lineLimit(1)
                        .padding(.horizontal, 14).frame(height: 44).frame(maxWidth: 260)
                        .glassEffect(.regular, in: .capsule)
                        .accessibilityIdentifier("chatTitle")
                }
                if let repo = t?.repo, !repo.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        Button { model.path.append(.new(repo: repo, pc: t?.pc)) } label: { Image(systemName: "plus") }
                            .accessibilityLabel("Новый чат в \(repo)").accessibilityIdentifier("newHere")
                    }
                }
            }
            .sheet(isPresented: $showModels) {
                if let live {
                    ModelSheet(current: (live.model, live.effort, live.agent), lockAgent: true, pc: live.pc, fast: live.fast, onFast: { on in
                        Task {
                            do { _ = try await model.api(sid: sid).act("/api/tabs/\(sid)/model", ["model": live.model ?? "", "effort": live.effort ?? "", "agent": live.agent, "fast": on]); await model.loadTabs(model.pc(sid)) }
                            catch { model.alert = "Fast mode не переключился: \(error.localizedDescription)" }
                        }
                    }) { m in
                        Task {
                            do { _ = try await model.api(sid: sid).act("/api/tabs/\(sid)/model", ["model": m.model, "effort": m.level ?? "", "agent": m.agent]); await model.loadTabs(model.pc(sid)) }
                            catch { model.alert = "Модель не сменилась: \(error.localizedDescription)" }
                        }
                    }
                }
            }
            .environment(\.chatComputer, model.pc(sid))
            .environment(\.openURL, OpenURLAction { url in model.open(url, sid: sid, ws: nil) })
            .onChange(of: live != nil) { _, open in
                if open { Task { try? await Task.sleep(for: .milliseconds(400)); jump += 1 } }
            }
            .onChange(of: model.wake) { _, _ in Task { await chat.poll() } }
            .task(id: sid) {
                let t0 = Date.now, had = chat.loaded
                if had { model.metric("чат \(sid.prefix(8)): открыт сразу, загружен заранее, строк \(chat.rows.count)"); await chat.poll() }
                else {
                    await chat.load()
                    model.metric("чат \(sid.prefix(8)): загрузка при открытии \(Int(Date.now.timeIntervalSince(t0) * 1000)) мс, \(chat.lastLoad)")
                }
                while !Task.isCancelled {
                    model.markSeen(sid)
                    try? await Task.sleep(for: .seconds(2))
                    if chat.loaded { await chat.poll() } else { await chat.load() }
                }
            }
    }

    private var floatingButtons: some View {
        VStack(spacing: 10) {

            if keyboard {
                round("keyboard.chevron.compact.down", "Убрать клавиатуру", "hideKeyboard") {
                    UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
                }
            } else if !atBottom {
                round("chevron.down.2", "В конец", "toBottom") { jump += 1 }
            }
        }
        .padding(.trailing, 16)
        .background(alignment: .topLeading) {
            if model.uiTest {
                Color.clear.frame(width: 1, height: 1).accessibilityElement()
                    .accessibilityIdentifier("floatState").accessibilityValue("kb=\(keyboard) holding=\(holding) atBottom=\(atBottom)")
            }
        }
        .alignmentGuide(.top) { d in d[.bottom] + 13 }
        .animation(.snappy(duration: 0.2), value: atBottom)
        .animation(.snappy(duration: 0.2), value: keyboard)
    }

    private func round(_ icon: String, _ label: String, _ id: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon).font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.text).frame(width: 40, height: 40)
        }
        .glassEffect(.regular.interactive(), in: .circle)
        .transition(.opacity.combined(with: .scale(scale: 0.8)))
        .accessibilityLabel(label).accessibilityIdentifier(id)
    }

    private func stop() {
        Task {
            do { _ = try await model.api(sid: sid).act("/api/tabs/\(sid)/stop", [:]) } catch { model.alert = "Не остановилось: \(error.localizedDescription)" }
            await model.loadTabs(model.pc(sid))
        }
    }
}

struct ArchivedBar: View {
    var chat: ChatModel

    private var line: String {
        if chat.restoring { return chat.restoreSlow ? "Возвращаю, это дольше обычного…" : "Возвращаю чат…" }
        if let why = chat.restoreError { return "Не вернулось: \(why)" }
        if chat.archived != "place" { return "Чат закрыт" }
        return chat.canRestore ? "Рабочее место в архиве" : "Рабочее место в архиве. Вернуть его пока можно только на Маке"
    }

    var body: some View {
        HStack(spacing: 10) {
            Image(systemName: "archivebox").font(.system(size: 16)).foregroundStyle(Theme.dim)
            Text(line).font(.ui(15)).foregroundStyle(Theme.text).lineLimit(3).fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("archivedText")
            Spacer(minLength: 4)
            if chat.restoring {
                ProgressView().frame(width: 40, height: 40).accessibilityIdentifier("restoring")
            } else if chat.canRestore {
                Button { Task { await chat.restore() } } label: {
                    Text(chat.restoreError == nil ? "Вернуть" : "Повторить").font(.ui(15, .semibold)).foregroundStyle(Theme.onSolid)
                        .padding(.horizontal, 18).frame(height: 40).background(Theme.solid, in: .capsule).contentShape(.capsule)
                }
                .buttonStyle(.plain).accessibilityIdentifier("unarchive")
            }
        }
        .padding(.leading, 18).padding(.trailing, chat.canRestore ? 8 : 18).padding(.vertical, chat.canRestore ? 8 : 14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .alert("Вернуть в новую ветку?", isPresented: Binding(get: { chat.askBranch != nil }, set: { if !$0 { chat.askBranch = nil } })) {
            Button("Отмена", role: .cancel) {}
            Button("Вернуть") { Task { await chat.restore(newBranch: true) } }
        } message: { Text(chat.askBranch ?? "") }
    }
}

struct FeedView: View {
    @Environment(AppModel.self) private var model
    var chat: ChatModel
    var sid: String
    var working: Bool
    @Binding var atBottom: Bool
    @Binding var holding: Bool
    var jump: Int

    final class Box {
        var g = Geo()
        var touching = false
        weak var sv: UIScrollView?
    }
    @State private var box = Box()
    @State private var pull = Pull()
    @State private var diag = ""
    private var g: Geo { box.g }
    @State private var stick = true
    @State private var nearTop = false

    struct Geo: Equatable {
        var y: CGFloat = 0, h: CGFloat = 0, content: CGFloat = 0, top: CGFloat = 0, bottom: CGFloat = 0
        var visibleTop: CGFloat { y + top }
        var visibleBottom: CGFloat { y + top + h }
        var atBottom: Bool { visibleBottom >= content - 40 }
        var over: CGFloat { y + top - max(0, content - h) }
    }

    private func toBottom() {
        guard let sv = box.sv else { return }
        let inset = sv.adjustedContentInset
        sv.setContentOffset(CGPoint(x: sv.contentOffset.x, y: max(-inset.top, sv.contentSize.height - sv.bounds.height + inset.bottom)), animated: true)
    }

    private func pulling() {
        guard box.touching, !pull.busy, !pull.armed, chat.loaded else { return }
        let p = min(1, max(0, (g.over / Pull.go * 20).rounded(.down) / 20))
        if p != pull.progress { pull.progress = p }
        if p >= 1 { pull.armed = true }
    }
    private func released() {
        guard pull.armed else { pull.progress = 0; return }
        pull.armed = false; pull.busy = true; pull.count += 1
        stick = true
        Task {
            let t0 = Date.now
            try? await Task.sleep(for: .milliseconds(300))
            await chat.refresh(); await model.loadTabs(model.pc(sid))
            let rest = (model.uiTest ? 4 : 0.8) - Date.now.timeIntervalSince(t0)
            if rest > 0 { try? await Task.sleep(for: .seconds(rest)) }
            pull.busy = false; pull.progress = 0
            update()
        }
    }

    private func earlier() { if nearTop, chat.more, !chat.loadingEarlier { Task { await chat.loadEarlier() } } }

    private func update() {
        if model.uiTest {
            diag = "y=\(Int(g.y)) h=\(Int(g.h)) content=\(Int(g.content)) top=\(Int(g.top)) stick=\(stick) atBottom=\(g.atBottom) pulls=\(pull.count)"
        }
        if g.atBottom != atBottom { atBottom = g.atBottom }
        let near = g.content > 0 && g.visibleTop < 700
        if near != nearTop { nearTop = near }
    }

    private func cancel(_ it: QueueItem) {
        Task {
            if await model.unsend(it.id, key: it.key, pc: model.pc(sid)) == true {
                if it.answer { model.askAgain(sid) } else { model.giveBack(sid, Parcel(typed: it.text)) }
            }
            await chat.poll()
        }
    }

    var body: some View {
        ScrollViewReader { proxy in
        ScrollView(.vertical) {
            VStack(alignment: .leading, spacing: 14) {
                if let err = chat.error { Text(err).font(.ui(15)).foregroundStyle(Theme.red) }
                if !chat.loaded && chat.error == nil { ProgressView().frame(maxWidth: .infinity).padding(.top, 80) }
                if chat.more {
                    ProgressView().frame(maxWidth: .infinity).frame(height: 28).opacity(chat.loadingEarlier ? 1 : 0.5)
                        .accessibilityIdentifier("loadingEarlier")
                }
                ForEach(chat.rows) { row in
                    RowView(row: row).id(row.id)
                }
                if working { MatrixIcon(state: .working, size: 22).padding(.vertical, 4).accessibilityIdentifier("working") }
                ForEach(chat.queue) { it in
                    Bubble(text: AttributedString(it.wait ? AppModel.norm(it.text) : it.text), files: it.wait ? AppModel.names(it.text) : [], note: it.wait && !it.failed && chat.archived == nil ? (!it.why.isEmpty ? "ждёт доставки: \(it.why)" : it.tries > 0 ? "ждёт доставки: Кондуктор не отвечает" : "отправляется…") : it.failed ? "Кондуктор не смог отправить" : chat.archived == "place" ? "ждёт: рабочее место в архиве" : chat.archived != nil ? "ждёт: чат закрыт" : chat.paused ? "очередь на паузе" : model.pc(sid).isEmpty ? "в очереди Кондуктора" : "в очереди", pending: true,
                           onCancel: it.wait && (it.tries > 0 || it.failed || chat.archived != nil) ? { cancel(it) } : nil)
                }
                if chat.paused && chat.archived == nil && !chat.queue.isEmpty {
                    Button("Продолжить очередь") {
                        Task {
                            do { _ = try await model.api(sid: sid).act("/api/tabs/\(sid)/resume", [:]); await chat.poll(); await model.loadTabs(model.pc(sid)) }
                            catch { model.alert = "Очередь не продолжилась: \(error.localizedDescription)" }
                        }
                    }
                    .buttonStyle(.glass).frame(maxWidth: .infinity, alignment: .trailing)
                }
                ForEach(model.outgoing(sid)) { o in
                    Bubble(text: AttributedString(o.shown), files: o.names,
                           note: o.state == "ok" ? (o.body["mode"] == "queue" ? "в очереди" : "отправлено") : o.state == "net" ? "\(model.api(sid: sid).lost), уйдёт само" : o.state == "stuck" ? "не отправлено: \(o.why ?? "Мак не принял")" : "отправляется…",
                           pending: true, onCancel: model.canCancel(o) ? { model.cancelOut(o) } : nil,
                           onRetry: o.state == "stuck" ? { model.retryOut(o.id) } : nil)
                }
                if chat.stale && chat.loaded {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(model.isOff(model.pc(sid)) ? "\(model.api(sid: sid).lost), показана копия" : "Обновляю…").font(.ui(13)).foregroundStyle(Theme.faint) }
                        .frame(maxWidth: .infinity).accessibilityIdentifier("stale")
                }
                Color.clear.frame(height: 1).id("bottom")
            }
            .padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 16)
            .containerRelativeFrame(.horizontal)
            .clipped()
            .background(ScrollFinder(box: box))
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .onScrollGeometryChange(for: Geo.self) { s in
            Geo(y: s.contentOffset.y, h: s.containerSize.height, content: s.contentSize.height, top: s.contentInsets.top, bottom: s.contentInsets.bottom)
        } action: { old, n in
            box.g = n
            update()
            pulling()
            if n.h != old.h, stick { proxy.scrollTo("bottom", anchor: .bottom) }
        }

        .onScrollPhaseChange { old, p in
            let was = box.touching
            box.touching = p == .interacting
            if was, !box.touching { released() }
            if p == .interacting { stick = false } else if p == .idle, old == .interacting || old == .decelerating { stick = g.atBottom }
        }

        .onChange(of: stick) { _, v in holding = v }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardDidShowNotification)) { _ in
            if stick { withAnimation(.snappy(duration: 0.2)) { proxy.scrollTo("bottom", anchor: .bottom) } }
        }
        .task(id: nearTop) { earlier() }
        .onChange(of: chat.loadingEarlier) { _, _ in earlier() }

        .onChange(of: model.outgoing(sid).count) { old, n in if n > old || stick { stick = true; proxy.scrollTo("bottom", anchor: .bottom) } }
        .onChange(of: chat.queue) { _, _ in if stick { proxy.scrollTo("bottom", anchor: .bottom) } }
        .onChange(of: chat.rows.count) { _, _ in if stick { proxy.scrollTo("bottom", anchor: .bottom) } }
        .task(id: chat.loaded) {
            guard chat.loaded else { return }
            for ms in [0, 150, 500] {
                try? await Task.sleep(for: .milliseconds(ms))
                if stick { proxy.scrollTo("bottom", anchor: .bottom) }
            }
            earlier()
        }

        .onChange(of: jump) { _, _ in stick = true; toBottom() }
        .defaultScrollAnchor(.bottom, for: .initialOffset)

        .defaultScrollAnchor(stick || chat.loadingEarlier ? .bottom : .top, for: .sizeChanges)
        .scrollDismissesKeyboard(.interactively)
        .overlay(alignment: .bottom) { PullBadge(pull: pull) }
        .sensoryFeedback(.impact(weight: .light), trigger: pull.armed) { _, on in on }
        .overlay(alignment: .topLeading) {
            if model.uiTest {
                Color.clear.frame(width: 1, height: 1).accessibilityElement()
                    .accessibilityIdentifier("feedState")
                    .accessibilityValue(diag)
            }
        }
        }
    }
}

@MainActor @Observable
final class Pull {
    static let go: CGFloat = 70
    var progress: CGFloat = 0
    var armed = false
    var busy = false
    @ObservationIgnored var count = 0
}

struct PullBadge: View {
    var pull: Pull
    var body: some View {
        let on = pull.busy || pull.progress > 0.15
        ZStack {
            if pull.busy { ProgressView().controlSize(.small) }
            else {
                Circle().trim(from: 0, to: pull.progress).stroke(Theme.dim, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(-90)).frame(width: 18, height: 18)
            }
        }
        .frame(width: 36, height: 36)
        .glassEffect(.regular, in: .circle)
        .opacity(on ? 1 : 0).scaleEffect(on ? 1 : 0.7)
        .padding(.bottom, 10)
        .animation(.snappy(duration: 0.2), value: on)
        .allowsHitTesting(false)
        .accessibilityElement().accessibilityLabel("Обновляю чат").accessibilityIdentifier("pullBadge").accessibilityHidden(!pull.busy)
    }
}

struct ScrollFinder: UIViewRepresentable {
    let box: FeedView.Box
    func makeUIView(context: Context) -> UIView { let v = UIView(); v.isUserInteractionEnabled = false; return v }
    func updateUIView(_ v: UIView, context: Context) {
        DispatchQueue.main.async {
            var s = v.superview
            while let x = s, !(x is UIScrollView) { s = x.superview }
            box.sv = s as? UIScrollView
        }
    }
}

struct RowView: View {
    var row: Row
    var body: some View {
        switch row {
        case .entry(let e): EntryView(e: e)
        case .steps(_, let list, let label): StepsView(entries: list, label: label)
        case .group(_, let list, let label): StepsView(entries: list, label: label, live: true)
        case .end(_, let text, let answer):
            HStack(spacing: 2) {
                Text(text).font(.ui(12.5)).foregroundStyle(Theme.faint).monospacedDigit()
                if let answer { CopyButton(text: answer, small: true) }
            }
            .padding(.top, -6)
        }
    }
}

struct StepsView: View {
    var entries: [Entry]
    var label: String
    var live = false
    @State private var toggled: Bool?
    private var open: Bool { toggled ?? live }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Button { withAnimation(.snappy(duration: 0.2)) { toggled = !open } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                        .frame(width: 18)
                    Text(label).font(.ui(14.5))
                }
                .foregroundStyle(Theme.dim).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("steps")
            if open { ForEach(entries) { EntryView(e: $0) }.padding(.leading, 4) }
        }
    }
}

struct EntryView: View {
    @Environment(AppModel.self) private var model
    var e: Entry
    @State private var toggled: Bool?

    private var open: Bool { toggled ?? (e.russian && !model.isFolded(e.text)) }
    private func toggle() {
        let on = !open
        toggled = on
        if e.russian { model.fold(e.text, !on) }
    }

    var body: some View {
        switch e.kind {
        case .user:
            Bubble(text: Markdown.inline(e.text, plain: true), files: e.files, paths: e.paths, note: e.note, pending: e.pending, cancelled: e.cancelled)
        case .text: MarkdownView(blocks: e.blocks)
        case .thinking:
            stepRow(icon: "", title: "Thinking", chip: e.firstLine, mono: false, id: "thinking") {
                RichText(text: AttributedString(e.text), size: 14, color: Theme.dim)
            }
        case .tool: tool
        case .error: RichText(text: AttributedString(e.text), size: 15, color: Theme.red)
        case .end: EmptyView()
        }
    }

    @ViewBuilder private var tool: some View {
        let edit = ["Edit", "Write", "MultiEdit", "NotebookEdit"].contains(e.name)
        let agent = e.name == "Agent" || e.name == "Task"
        let icon = edit ? "pencil" : agent ? "diamond" : e.name == "Bash" ? "terminal" : e.name == "Read" ? "doc.text" : "chevron.right"
        let title = agent ? "Agent" : edit ? e.label : e.name == "Bash" ? (e.label.isEmpty ? "Bash" : e.label) : "\(e.name) \(e.label)".trimmingCharacters(in: .whitespaces)
        let chip = agent ? [e.agent, e.label].filter { !$0.isEmpty }.joined(separator: " · ")
            : e.name == "Bash" ? (e.detail.split(separator: "\n").first.map(String.init) ?? "") : ""
        stepRow(icon: icon, title: title, chip: chip, mono: e.name == "Bash", trailing: {
            if edit, let a = e.add { Text("+\(a)").foregroundStyle(Theme.green) }
            if edit, let d = e.del, d > 0 { Text("−\(d)").foregroundStyle(Theme.red) }
            if e.failed { Text("ошибка").foregroundStyle(Theme.red) }
        }) {
            VStack(alignment: .leading, spacing: 8) {
                if !e.detail.isEmpty { RichText(text: AttributedString(e.detail), size: 12.5, color: Theme.body, mono: true, lineSpacing: 2) }
                if let r = e.result { RichText(text: AttributedString(r), size: 12.5, color: Theme.dim, mono: true, lineSpacing: 2) }

                ForEach(Array(e.images.enumerated()), id: \.offset) { _, src in FeedImage(src: src, alt: e.name == "Read" ? e.label : "", width: 800) }
            }
        }
    }

    private func stepRow<T: View, D: View>(icon: String, title: String, chip: String, mono: Bool, id: String = "step",
                                           @ViewBuilder trailing: () -> T = { EmptyView() }, @ViewBuilder detail: () -> D) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
            Button { toggle() } label: {
                HStack(spacing: 8) {
                    Group {
                        if icon.isEmpty { Image("Brain").renderingMode(.template).resizable().frame(width: 15, height: 15) }
                        else { Image(systemName: icon).font(.system(size: 12, weight: .medium)) }
                    }
                    .foregroundStyle(Theme.dim).frame(width: 18)
                    Text(title).font(.ui(14.5, .semibold)).foregroundStyle(Theme.body).lineLimit(1).layoutPriority(1)
                    if !chip.isEmpty { Text(chip).font(mono ? .mono(12.5) : .ui(13.5)).foregroundStyle(Theme.dim).lineLimit(1) }
                    Spacer(minLength: 0)
                    HStack(spacing: 6) { trailing() }.font(.ui(13)).monospacedDigit().fixedSize().layoutPriority(2)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain).accessibilityIdentifier(id)
            if !e.images.isEmpty { StepThumbs(images: e.images, alt: e.name == "Read" ? e.label : "") { toggle() } }
            }
            if open {
                detail().padding(12).frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.card, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            }
        }
    }
}

struct StepThumbs: View {
    static let shown = 3
    var images: [String]
    var alt: String
    var more: () -> Void
    var body: some View {
        HStack(spacing: 4) {
            ForEach(Array(images.prefix(Self.shown).enumerated()), id: \.offset) { _, src in Thumb(src: src, alt: alt) }
            if images.count > Self.shown {
                Button(action: more) { Text("+\(images.count - Self.shown)").font(.ui(13)).foregroundStyle(Theme.dim).padding(.vertical, 8) }
                    .buttonStyle(.plain)
            }
        }
        .fixedSize()
    }
}

struct Thumb: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatComputer) private var pc
    var src: String
    var alt: String
    @State private var image: UIImage?
    @State private var failed = false
    @State private var visible = false

    var body: some View {
        Button { model.image = ImageRef(src: src, alt: alt, pc: pc) } label: {
            Theme.card.frame(width: 48, height: 36)
                .overlay(alignment: .top) {
                    if let image { Image(uiImage: image).resizable().aspectRatio(contentMode: .fill) }
                }
                .overlay { if failed { Image(systemName: "photo").font(.system(size: 13)).foregroundStyle(Theme.faint) } }
                .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay { RoundedRectangle(cornerRadius: 7, style: .continuous).strokeBorder(Theme.line) }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(alt.isEmpty ? "Миниатюра" : "Миниатюра \(alt)")
        .accessibilityValue(image != nil ? "видна" : failed ? "не открылась" : "")
        .accessibilityIdentifier("thumb")

        .onScrollVisibilityChange(threshold: 0.01) { visible = $0 }
        .task(id: visible) {
            guard visible, image == nil else { return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let got = await ImageStore.load(model.api(pc: pc), src: src, width: 160)
            if Task.isCancelled && got == nil { return }
            image = got; failed = got == nil
        }
    }
}

struct Bubble: View {
    @Environment(\.openURL) private var openURL
    var text: AttributedString
    var files: [String] = []
    var paths: [String] = []
    var note = ""
    var pending = false
    var cancelled = false
    var onCancel: (() -> Void)? = nil
    var onRetry: (() -> Void)? = nil

    private var shown: AttributedString {
        var t = text
        if cancelled { t[AttributeScopes.SwiftUIAttributes.StrikethroughStyleAttribute.self] = .single }
        return t
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 4) {
            VStack(alignment: .leading, spacing: 8) {
                if !files.isEmpty {
                    FlowChips(items: files) { i in
                        if i < paths.count, let u = Markdown.fileURL(paths[i]) { openURL(u) }
                    }
                }
                if !text.characters.isEmpty { BubbleText(text: shown) }
            }
            .padding(.horizontal, 16).padding(.vertical, 11)
            .background(Theme.bubble, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .opacity(pending || cancelled ? 0.6 : 1)
            if !note.isEmpty {
                HStack(spacing: 10) {
                    Text(note).foregroundStyle(Theme.faint).multilineTextAlignment(.trailing)
                    if let onRetry { Button("Ещё раз", action: onRetry).accessibilityIdentifier("sendAgain") }
                    if let onCancel { Button("Отменить", action: onCancel).accessibilityIdentifier("cancelSend") }
                }
                .font(.ui(12)).buttonStyle(.plain).foregroundStyle(Theme.dim)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .padding(.leading, 56)
    }
}

struct BubbleText: View {
    var text: AttributedString
    var body: some View {
        ViewThatFits(in: .horizontal) {
            Text(text).font(.ui(16.5)).foregroundStyle(Theme.text).lineSpacing(2).fixedSize().opacity(0)
                .overlay(alignment: .topLeading) { RichText(text: text, size: 16.5, color: Theme.text, lineSpacing: 2) }
            RichText(text: text, size: 16.5, color: Theme.text, lineSpacing: 2)
        }
    }
}

struct FlowChips: View {
    var items: [String]
    var tap: (Int) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ForEach(Array(items.enumerated()), id: \.offset) { i, n in
                Button { tap(i) } label: {
                    Label(n, systemImage: "paperclip").font(.ui(13.5)).lineLimit(1)
                        .padding(.horizontal, 10).padding(.vertical, 5)
                        .background(Theme.ink(0.1), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

struct ModelSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    var current: (model: String?, effort: String?, agent: String)
    var lockAgent: Bool
    var pc = ""
    var fast: Bool? = nil
    var onFast: ((Bool) -> Void)? = nil
    var pick: (FavModel) -> Void
    @State private var effort: String?
    @State private var fastOn: Bool?
    @State private var hover: String?
    @State private var all = false

    var body: some View {
        let list = model.models(pc: pc)

        let favs = uniqModels(lockAgent ? list.filter { $0.agent == current.agent } : list)

        let full = model.catalog(pc: pc).filter { !lockAgent || $0.agent == current.agent }
            .map { FavModel(["id": "all-" + $0.id, "model": $0.model, "agent": $0.agent]) }
        let extra = full.filter { c in !favs.contains { $0.model == c.model && $0.agent == c.agent } }
        let shown = all ? full : favs
        let info = pc.isEmpty ? model.catalogModel(current.model, current.agent) : nil
        let cur = effort ?? current.effort
        VStack(spacing: 0) {
            ZStack {
                if !all { Text("Select model").font(.ui(17, .semibold)).foregroundStyle(Theme.text) }
                HStack(spacing: 13) {
                    Button { if all { all = false } else { dismiss() } } label: {
                        Image(systemName: all ? "chevron.left" : "xmark").font(.system(size: 17, weight: .medium)).foregroundStyle(Theme.text).frame(width: 44, height: 44)
                    }
                    .glassEffect(.regular.interactive(), in: .circle)
                    .accessibilityLabel(all ? "Назад" : "Закрыть").accessibilityIdentifier("closeSheet")
                    if all { Text("All models").font(.ui(17, .semibold)).foregroundStyle(Theme.text) }
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
            .padding(.top, 16).padding(.bottom, 26)
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    if shown.isEmpty { Text(model.modelsError ?? "Загружаю модели…").font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.top, 20) }
                    let levels = info?.efforts ?? current.model.flatMap { model.efforts(pc: pc)[$0] } ?? uniq(list.filter { $0.model == current.model }.compactMap(\.level))
                    let canFast = fast != nil && (info?.fast ?? false)
                    if !all, levels.count > 1 || canFast, let m = current.model {
                        VStack(alignment: .leading, spacing: 0) {
                            if levels.count > 1 {
                                VStack(alignment: .leading, spacing: 14) {
                                    HStack { Text("Effort").font(.ui(17)).foregroundStyle(Theme.text); Spacer(); Text(Fmt.effortLong(hover ?? cur)).font(.ui(17)).foregroundStyle(Theme.dim) }
                                    EffortSlider(levels: levels, value: cur, onMove: { hover = $0 }) { lv in
                                        effort = lv
                                        pick(FavModel(["model": m, "thinkingLevel": lv, "agent": current.agent]))
                                    }
                                }
                                .padding(.horizontal, 19).padding(.top, 20).padding(.bottom, 20)
                            }
                            if canFast {
                                if levels.count > 1 { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16) }
                                Toggle(isOn: Binding(get: { fastOn ?? fast ?? false }, set: { fastOn = $0; onFast?($0) })) {
                                    HStack(spacing: 14) { Image(systemName: "bolt").font(.system(size: 17)); Text("Fast mode").font(.ui(17)) }.foregroundStyle(Theme.text)
                                }
                                .tint(Theme.green)
                                .padding(.horizontal, 19).frame(height: 56)
                                .accessibilityIdentifier("fastMode")
                            }
                        }
                        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
                    if !shown.isEmpty {
                        VStack(spacing: 0) {
                            ForEach(Array(shown.enumerated()), id: \.element.id) { i, m in
                                Button { pick(FavModel(["model": m.model, "thinkingLevel": (m.model == current.model ? cur : m.level ?? model.catalogModel(m.model, m.agent)?.efforts.first { $0 == "high" }) ?? "", "agent": m.agent])); dismiss() } label: {
                                    HStack(spacing: 14) {
                                        if m.agent == "claude" { ClaudeIcon(size: 20) }
                                        Text(model.modelName(m.model, m.agent)).font(.ui(17)).foregroundStyle(Theme.text)
                                        if m.agent != "claude" { Text(m.agent).font(.ui(13)).foregroundStyle(Theme.faint) }
                                        Spacer()
                                        if m.model == current.model { Image(systemName: "checkmark").font(.system(size: 15, weight: .semibold)).foregroundStyle(Theme.link) }
                                    }
                                    .padding(.horizontal, 16).frame(height: 56).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if i < shown.count - 1 || (!all && !extra.isEmpty) { Rectangle().fill(Theme.line).frame(height: 1).padding(.leading, 16) }
                            }
                            if !all && !extra.isEmpty {
                                Button { all = true } label: {
                                    HStack { Text("All").font(.ui(17)).foregroundStyle(Theme.text); Spacer(); Image(systemName: "chevron.right").font(.system(size: 15, weight: .medium)).foregroundStyle(Theme.dim) }
                                        .padding(.horizontal, 16).frame(height: 56).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityIdentifier("allModels")
                            }
                        }
                        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
                    }
                }
                .padding(.horizontal, 16).padding(.bottom, 16)
            }
        }
        .background(Theme.sheet)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Theme.sheet)
        .task { if let f = model.far(pc) { await f.loadLists() } else { await model.loadModels() } }
    }

    private func uniq(_ a: [String]) -> [String] { var s = Set<String>(); return a.filter { s.insert($0).inserted } }
    private func uniqModels(_ a: [FavModel]) -> [FavModel] { var s = Set<String>(); return a.filter { s.insert($0.agent + "/" + $0.model).inserted } }
}

struct EffortSlider: View {
    var levels: [String]
    var value: String?
    var onMove: (String?) -> Void = { _ in }
    var onPick: (String) -> Void
    @State private var drag: Int?

    static let fill: [Gradient.Stop] = [
        .init(color: Color(hex: 0xF9F7E1), location: 0), .init(color: Color(hex: 0xF5D05B), location: 0.17),
        .init(color: Color(hex: 0x69DC7C), location: 0.39), .init(color: Color(hex: 0x4592E5), location: 0.56),
        .init(color: Color(hex: 0x882CF1), location: 0.78), .init(color: Color(hex: 0x9A49DF), location: 1),
    ]
    static let thumbTint: [Color] = [Color(hex: 0xFEF6A6), Color(hex: 0xD8F58C), Color(hex: 0x9BFCDF), Color(hex: 0xA9C4FB), Color(hex: 0xF3B5FB), Color(hex: 0xF6C4EA)]

    var body: some View {
        GeometryReader { g in
            let n = max(levels.count, 2)
            let inset: CGFloat = 22, tw: CGFloat = 52
            let step = (g.size.width - inset * 2) / CGFloat(n - 1)
            let idx = drag ?? levels.firstIndex(of: value ?? "") ?? 0
            let cx = inset + CGFloat(idx) * step
            let tint = Self.thumbTint[min(Self.thumbTint.count - 1, idx * (Self.thumbTint.count - 1) / max(1, n - 1))]
            ZStack(alignment: .leading) {
                Capsule().fill(Theme.ink(0.1))
                LinearGradient(stops: Self.fill, startPoint: .leading, endPoint: .trailing)
                    .mask(alignment: .leading) { Rectangle().frame(width: cx) }
                    .clipShape(Capsule())
                ForEach(0..<levels.count, id: \.self) { i in
                    Circle().fill(i < idx ? Color.black.opacity(0.28) : Theme.ink(0.32)).frame(width: 5, height: 5)
                        .offset(x: inset + CGFloat(i) * step - 2.5)
                }
                Capsule().fill(tint.opacity(drag == nil ? 0.92 : 0.75))
                    .frame(width: tw, height: 38)
                    .glassEffect(.regular.tint(tint.opacity(0.5)).interactive(), in: .capsule)
                    .shadow(color: .black.opacity(0.35), radius: 8, y: 3)
                    .offset(x: cx - tw / 2)
            }
            .frame(height: 32)
            .contentShape(Rectangle().inset(by: -8))
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    let d = min(levels.count - 1, max(0, Int(((v.location.x - inset) / step).rounded())))
                    if d != drag { drag = d; onMove(levels[d]) }
                }
                .onEnded { _ in
                    if let d = drag, levels.indices.contains(d), levels[d] != value { onPick(levels[d]) }
                    drag = nil; onMove(nil)
                })
            .animation(.snappy(duration: 0.18), value: idx)
        }
        .frame(height: 32)
        .sensoryFeedback(.selection, trigger: drag)
        .accessibilityIdentifier("effortSlider")
    }
}

struct NewChatView: View {
    @Environment(AppModel.self) private var model
    var preset: String?

    private let from: String?
    @State private var repo: String?

    @State private var pc: String
    @State private var picked: (model: String?, effort: String?, agent: String)?
    @State private var showModels = false
    @State private var sent: (text: String, files: [String])?
    @State private var note = "отправляется…"
    @State private var token = UUID()

    init(preset: String? = nil, repo: String? = nil, pc: String? = nil) {
        self.preset = preset; from = repo
        _repo = State(initialValue: repo)
        _pc = State(initialValue: preset != nil ? "" : pc ?? UserDefaults.standard.string(forKey: "newComputer") ?? "")
    }

    private var here: Workspace? { preset.flatMap { model.workspace($0) } }
    private var mdl: (model: String?, effort: String?, agent: String) {
        if let picked { return picked }

        if model.uiTest, let m = UserDefaults.standard.string(forKey: "testModel") { return (m, UserDefaults.standard.string(forKey: "testEffort"), "claude") }
        if let here { return (here.model, here.effort, "claude") }
        if let f = model.models(pc: pc).first { return (f.model, f.level, f.agent) }
        return (nil, nil, "claude")
    }

    var body: some View {
        ScrollView {
            VStack {
                if let sent {
                    Bubble(text: AttributedString(sent.text), files: sent.files, note: note, pending: true).accessibilityIdentifier("newNote")
                } else {
                    Text(!pc.isEmpty ? "Первое сообщение запустит задачу: \(model.pcLabel(pc)), своя папка от свежего \(repo ?? "репо")" : here == nil ? "Первое сообщение заведёт новое рабочее место в выбранном репо" : "Первое сообщение создаст новую вкладку в этом рабочем месте")
                        .font(.ui(15)).foregroundStyle(Theme.faint)
                        .multilineTextAlignment(.center).frame(maxWidth: .infinity).padding(.top, 120)
                }
            }
            .padding(.horizontal, 20).padding(.top, 12)
        }
        .background(Theme.bg)
        .scrollDismissesKeyboard(.interactively)
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if sent == nil {
                Composer(draftKey: "new", wsId: preset, pc: pc, placeholder: "What do you want to work on?", modelLabel: model.modelLabel(mdl.model, mdl.effort, mdl.agent), modelIcon: mdl.agent == "claude",
                         canStop: false, focusOnAppear: true,
                         header: { AnyView(picker) },
                         onModel: { showModels = true }, onStop: {},
                         onSend: send)
                .padding(.horizontal, 12).padding(.bottom, 6)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .principal) {
                Text("Новый чат").font(.ui(16, .semibold))
                    .padding(.horizontal, 14).frame(height: 44).glassEffect(.regular, in: .capsule)
            }
        }
        .sheet(isPresented: $showModels) { ModelSheet(current: mdl, lockAgent: false, pc: pc) { m in picked = (m.model, m.level, m.agent) } }
        .task {
            if preset != nil { await model.loadWorkspaces(); return }
            if !pc.isEmpty, model.far(pc) == nil { pc = "" }
            pickRepo()
            await loadRepos()
        }
        .onChange(of: pc) { _, _ in
            picked = nil; pickRepo()
            Task { await loadRepos() }
        }
    }

    private func loadRepos() async {
        let at = pc
        if let f = model.far(at) { await f.loadLists() } else { await model.loadRepos() }
        guard at == pc else { return }
        pickRepo()
        if model.repos(pc: at).isEmpty, at.isEmpty || !model.isOff(at) { model.alert = "Не загрузился список репо" + (at.isEmpty ? " с Мака" : ": \(model.pcLabel(at))") }
    }

    private func pickRepo() {
        let names = model.repos(pc: pc).map(\.name)
        if names.isEmpty, from != nil { return }
        if let r = repo, names.contains(r) { return }
        let last = UserDefaults.standard.string(forKey: "newRepo")
        repo = [last, model.tabs.first?.repo].compactMap { $0 }.first { names.contains($0) } ?? names.first
    }

    @ViewBuilder private var picker: some View {
        if let here {
            HStack(spacing: 5) {
                Image(systemName: "folder").font(.system(size: 12, weight: .medium))
                Text(here.title).font(.ui(14.5)).lineLimit(1)
            }
            .foregroundStyle(Theme.dim)
        } else {
            HStack(spacing: 18) {
                repoMenu
                if model.computers.count > 1 { computerMenu }
            }
        }
    }

    private var computerMenu: some View {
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
        .accessibilityIdentifier("computerPicker")
    }

    private var repoMenu: some View {
            Menu {
                ForEach(model.repos(pc: pc)) { r in
                    Button { repo = r.name; UserDefaults.standard.set(r.name, forKey: "newRepo") } label: {
                        if r.name == repo { Label(r.name, systemImage: "checkmark") } else { Text(r.name) }
                    }
                }
            } label: {
                HStack(spacing: 5) {
                    Image(systemName: "folder").font(.system(size: 12, weight: .medium))
                    Text(repo ?? "Репо").font(.ui(14.5)).lineLimit(1)
                    Image(systemName: "chevron.down").font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(Theme.dim)
            }
            .accessibilityIdentifier("repoPicker")
    }

    private func send(_ p: Parcel) -> Bool {
        guard preset != nil || repo != nil else {
            model.alert = "Выбери репо: список ещё не загрузился"; return false
        }
        if !pc.isEmpty, model.isOff(pc) {
            model.alert = "\(model.pcLabel(pc)): \(model.offText(pc)). Подожди или выбери другой компьютер"; return false
        }
        sent = ([p.typed, p.voice == nil ? "" : "🎤 голосовое"].filter { !$0.isEmpty }.joined(separator: " "), p.up.map(\.name)); note = "отправляется…"
        let tok = token
        let m = mdl
        let ws = preset, rp = preset == nil ? repo : nil, at = pc
        Task {
            do {
                let id = try await model.sendNew(ws: ws, repo: rp, pc: at, p, model: m.model, effort: m.effort, agent: m.agent,
                                                 onNote: { n in Task { @MainActor in note = n } })
                note = "готово, открываю…"

                for _ in 0..<45 {
                    await model.loadTabs(at)
                    if model.tab(id) != nil {
                        if tok == token, case .new = model.path.last { model.path[model.path.count - 1] = .chat(id) }
                        return
                    }
                    try? await Task.sleep(for: .seconds(1))
                }
                if case .new = model.path.last {
                    model.alert = "Вкладка создана, но ещё не видна в списке; открой её из списка через минуту"
                    model.path.removeLast()
                }
            } catch {
                await model.loadTabs(at)
                if tok == token, case .new = model.path.last { model.path.removeLast() }
            }
        }
        return true
    }
}

struct TasksBar: View {
    var tasks: [BgTask]
    @State private var open = false

    var body: some View {
        TimelineView(.periodic(from: .now, by: 1)) { c in
            VStack(alignment: .leading, spacing: 0) {
                Button { open.toggle() } label: {
                    HStack(spacing: 8) {
                        WaitingDots()
                        Text(tasks.count == 1 ? "1 background task running" : "\(tasks.count) background tasks running").lineLimit(1)
                        Spacer(minLength: 8)
                        Text(Fmt.ran(tasks.compactMap(\.since).min(), now: c.date)).monospacedDigit()
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold)).rotationEffect(.degrees(open ? 90 : 0))
                    }
                    .frame(height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityIdentifier("tasksBar")
                if open {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 10) {
                            ForEach(Array(tasks.enumerated()), id: \.offset) { _, t in
                                HStack(alignment: .firstTextBaseline, spacing: 8) {
                                    Image(systemName: icon(t.type)).font(.system(size: 11)).frame(width: 14)
                                    Text(t.text).lineLimit(2).foregroundStyle(Theme.body)
                                    Spacer(minLength: 8)
                                    Text(Fmt.ran(t.since, now: c.date)).monospacedDigit()
                                }
                            }
                        }
                        .padding(.bottom, 12)
                    }
                    .frame(maxHeight: 190).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("tasksList")
                }
            }
        }
        .font(.ui(13)).foregroundStyle(Theme.dim).padding(.horizontal, 14)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .padding(.horizontal, 4)
        .animation(.snappy(duration: 0.2), value: open)
    }

    private func icon(_ type: String) -> String {
        switch type {
        case "subagent": "person"; case "local_bash", "shell": "terminal"; case "scheduled": "clock"; default: "play"
        }
    }
}
