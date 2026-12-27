import SwiftUI

struct AskState {
    var key: String
    var picked: [Int: [String]] = [:]
    var custom: [Int: String] = [:]
    var cur = 0
    var sending = false
    var sent = false

    func filled(_ i: Int) -> Bool {
        !(picked[i] ?? []).isEmpty || !(custom[i] ?? "").trimmingCharacters(in: .whitespaces).isEmpty
    }

    func answer(_ i: Int, _ q: Question) -> Any {
        let c = (custom[i] ?? "").trimmingCharacters(in: .whitespaces)
        if q.multi {
            let list = q.options.map(\.label).filter { (picked[i] ?? []).contains($0) } + (c.isEmpty ? [] : [c])
            return list.isEmpty ? "" : list
        }
        return c.isEmpty ? (picked[i]?.first ?? "") : c
    }
}

struct AskCard: View {
    @Environment(AppModel.self) private var model
    var tab: Tab
    @State private var confirmCancel = false

    private var qs: [Question] { tab.question ?? [] }
    private var key: String { qs.map(\.id).joined(separator: "\n") }
    private var st: AskState {
        if let a = model.asks[tab.id], a.key == key { return a }
        return AskState(key: key)
    }
    private func edit(_ f: (inout AskState) -> Void) { var a = st; f(&a); model.asks[tab.id] = a }

    var body: some View {
        let a = st
        let cur = min(a.cur, max(0, qs.count - 1))
        if let q = qs.indices.contains(cur) ? qs[cur] : nil {
            VStack(alignment: .leading, spacing: 8) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        HStack(alignment: .top) {
                            VStack(alignment: .leading, spacing: 6) {
                                if let h = q.header, !h.isEmpty { Text(h).font(.ui(12, .semibold)).foregroundStyle(Theme.dim) }
                                MarkdownView(blocks: Markdown.parse(q.question), size: 14.5, color: Theme.text)
                            }
                            Spacer(minLength: 8)
                            Button { confirmCancel = true } label: {
                                Image(systemName: "xmark").font(.system(size: 12, weight: .semibold)).foregroundStyle(Theme.dim).frame(width: 28, height: 28)
                            }
                            .buttonStyle(.plain).accessibilityLabel("Отменить агента")
                        }
                        .padding(.bottom, 6)
                        ForEach(Array(q.options.enumerated()), id: \.offset) { i, o in
                            let on = (a.picked[cur] ?? []).contains(o.label)
                            Button { pick(cur, q, o.label) } label: {
                                HStack(alignment: .firstTextBaseline, spacing: 10) {
                                    Text("\(i + 1)").font(.mono(12)).foregroundStyle(Theme.dim).frame(width: 14)
                                    VStack(alignment: .leading, spacing: 1) {
                                        Text(o.label).font(.ui(14.5, .medium)).foregroundStyle(Theme.text)
                                        if let d = o.description, !d.isEmpty { Text(d).font(.ui(12.5)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true) }
                                    }
                                    Spacer(minLength: 0)
                                    if q.multi { Image(systemName: on ? "checkmark.square.fill" : "square").foregroundStyle(on ? Theme.text : Theme.faint) }
                                }
                                .padding(.horizontal, 10).padding(.vertical, 7)
                                .background(on ? Theme.ink(0.14) : Color.clear, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("askOption-\(i + 1)")
                        }
                        if q.other {
                            HStack(alignment: .top, spacing: 10) {
                                Text("0").font(.mono(12)).foregroundStyle(Theme.dim).frame(width: 14).padding(.top, 2)
                                Group {
                                    let b = Binding(get: { a.custom[cur] ?? "" }, set: { v in edit { s in
                                        s.custom[cur] = v
                                        if !q.multi, !v.trimmingCharacters(in: .whitespaces).isEmpty { s.picked[cur] = nil }
                                    } })
                                    if q.secret { SecureField("Свой ответ…", text: b) } else { TextField("Свой ответ…", text: b, axis: .vertical).lineLimit(1...5) }
                                }
                                .font(.ui(14.5))
                            }
                            .padding(.horizontal, 10).padding(.vertical, 7)
                            .background(Theme.ink((a.custom[cur] ?? "").isEmpty ? 0.05 : 0.14), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                    }
                }
                .scrollBounceBehavior(.basedOnSize)
                .frame(maxHeight: UIScreen.main.bounds.height * 0.42)
                HStack(spacing: 10) {
                    if qs.count > 1 {
                        Button { edit { $0.cur = max(0, cur - 1) } } label: { Image(systemName: "chevron.left") }.disabled(cur == 0)
                        ForEach(qs.indices, id: \.self) { i in
                            Button { edit { $0.cur = i } } label: {
                                Circle().fill(i == cur ? Theme.text : a.filled(i) ? Theme.green : Theme.ink(0.25)).frame(width: 8, height: 8)
                                    .frame(width: 16, height: 24)
                            }
                            .accessibilityLabel("Вопрос \(i + 1)")
                        }
                        Button { edit { $0.cur = min(qs.count - 1, cur + 1) } } label: { Image(systemName: "chevron.right") }.disabled(cur == qs.count - 1)
                    }
                    Spacer()
                    let ready = qs.indices.contains { a.filled($0) } && !a.sending
                    Button { submit() } label: {
                        Group { if a.sending { ProgressView().tint(Theme.onSolid) } else { Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)) } }
                            .foregroundStyle(ready || a.sending ? Theme.onSolid : Theme.onSolidOff).frame(width: 32, height: 32)
                            .background(ready || a.sending ? Theme.solid : Theme.solidOff, in: Circle())
                    }
                    .disabled(!ready).accessibilityLabel("Ответить").accessibilityIdentifier("askSend")
                }
                .buttonStyle(.plain).foregroundStyle(Theme.text).font(.system(size: 14, weight: .semibold))
            }
            .padding(.horizontal, 14).padding(.vertical, 12)
            .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .confirmationDialog("Отменить вопрос и остановить агента?", isPresented: $confirmCancel, titleVisibility: .visible) {
                Button("Отменить агента", role: .destructive) { post(["cancelled": true]) }
            }
        }
    }

    private func pick(_ i: Int, _ q: Question, _ label: String) {
        edit { s in
            if q.multi {
                var set = s.picked[i] ?? []
                if let k = set.firstIndex(of: label) { set.remove(at: k) } else { set.append(label) }
                s.picked[i] = set
            } else {
                s.picked[i] = [label]; s.custom[i] = nil
                s.cur = min(i + 1, qs.count - 1)
            }
        }
    }

    private func submit() {
        let a = st
        guard !a.sending, qs.indices.contains(where: { a.filled($0) }) else { return }
        post(["answers": qs.enumerated().map { a.answer($0.offset, $0.element) }])
    }

    private func post(_ extra: JSON) {
        guard !st.sending else { return }
        edit { $0.sending = true }
        var body: JSON = ["ids": qs.map(\.id)]
        body.merge(extra) { _, b in b }
        let sid = tab.id
        Task {
            do {
                _ = try await model.api(sid: sid).act("/api/tabs/\(sid)/answer", body)
                edit { $0.sending = false; $0.sent = true }
            } catch {
                edit { $0.sending = false }
                model.alert = "Ответ не ушёл: \(error.localizedDescription)"
            }
            await model.loadTabs()
            await model.chat(sid).poll()
        }
    }
}
