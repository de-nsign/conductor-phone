import SwiftUI

struct RepoGroup: Identifiable { var id: String; var tabs: [Tab] }

struct WorkspacesView: View {
    @Environment(AppModel.self) private var model
    @State private var search = ""
    @State private var renaming: Tab?
    @State private var name = ""
    @State private var stopping: Tab?

    static func isOrch(_ t: Tab) -> Bool { t.title.range(of: "оркестратор", options: .caseInsensitive) != nil }

    private var repos: [RepoGroup] {
        let needle = search.trimmingCharacters(in: .whitespaces).lowercased()
        var order: [String] = []
        var byRepo: [String: [Tab]] = [:]
        for t in model.listed where !model.closing.contains(t.id) {
            if !needle.isEmpty, !t.title.lowercased().contains(needle), !t.repo.lowercased().contains(needle) { continue }
            if byRepo[t.repo] == nil { order.append(t.repo) }
            byRepo[t.repo, default: []].append(t)
        }
        order.sort { a, b in a.isEmpty != b.isEmpty ? b.isEmpty : a.localizedCompare(b) == .orderedAscending }
        return order.map { r in
            let list = byRepo[r] ?? []
            return RepoGroup(id: r, tabs: list.filter(Self.isOrch) + list.filter { !Self.isOrch($0) })
        }
    }

    var body: some View {
        let repos = repos, shown = model.shownPc
        List {
            if model.computers.count > 1 {
                ComputerMenu(pc: Binding(get: { shown }, set: { model.listPc = $0 }))
                    .accessibilityIdentifier("listComputer").padding(.vertical, 4).plainRow()
            }
            if !model.uiWarn.isEmpty {
                Text("Сообщения ждут на Маке, до Кондуктора не дойти: \(model.uiWarn)")
                    .font(.ui(13)).foregroundStyle(Theme.yellow).plainRow()
            }
            if let err = model.linkError, shown.isEmpty, model.listed.isEmpty {
                ContentUnavailableView {
                    Label("Нет связи с Маком", systemImage: "wifi.slash")
                } description: { Text(err) } actions: {
                    Button("Повторить") { model.reconnect() }.buttonStyle(.glass)
                    Button("Адрес Мака") { model.showSettings = true }.buttonStyle(.glass)
                }
                .plainRow()
            } else if model.loaded && repos.isEmpty {
                Text(search.isEmpty ? "Открытых вкладок нет" : "Ничего не нашлось")
                    .font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.top, 60).plainRow()
            }
            ForEach(model.strays) { UnsentRow(item: $0).plainRow() }
            ForEach(model.computers.filter { $0.id == shown && $0.connected && model.isOff($0.id) }) { c in
                if !model.pcLabel(c.id).isEmpty {
                    Text("\(c.label): \(model.offText(c.id))").font(.ui(13)).foregroundStyle(Theme.dim).padding(.vertical, 4)
                        .accessibilityIdentifier("off-\(c.label)").plainRow()
                }
            }
            ForEach(repos) { repo in

                Text(repo.id.isEmpty ? "без репо" : repo.id)
                    .font(.ui(15, .medium)).foregroundStyle(Theme.dim)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 18).padding(.bottom, 4)
                    .accessibilityIdentifier("repo-\(repo.id)")
                    .plainRow()
                ForEach(repo.tabs) { t in
                    TabRow(tab: t, context: model.pcLabel(t.pc))
                        .contextMenu { menu(t) }
                        .plainRow()
                        .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                            Button { model.close(t) } label: { Image(systemName: "archivebox.fill").accessibilityLabel("Архив") }
                                .tint(Theme.purple)
                            if model.canNotify(t) { Button { model.setNotify(t, !t.notify) } label: {
                                Image(systemName: t.notify ? "bell.slash.fill" : "bell.fill")
                                    .accessibilityLabel(t.notify ? "Выключить уведомления" : "Включить уведомления")
                            }
                            .tint(Theme.orange) }
                        }
                }
            }
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 1)
        .scrollContentBackground(.hidden)
        .background(Theme.bg)
        .contentMargins(.bottom, 12, for: .scrollContent)
        .refreshable { await model.loadTabs(); await model.loadWorkspaces() }
        .alert("Переименовать", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } }), presenting: renaming) { t in
            TextField("Имя вкладки", text: $name).accessibilityIdentifier("renameField")
            Button("Отмена", role: .cancel) {}
            Button("Сохранить") { model.rename(t, name) }
        }
        .confirmationDialog("Остановить агента в этой вкладке?", isPresented: Binding(get: { stopping != nil }, set: { if !$0 { stopping = nil } }),
                            titleVisibility: .visible, presenting: stopping) { t in
            Button("Остановить", role: .destructive) { model.stopAgent(t) }
        }
        .navigationTitle("Workspaces")
        .navigationBarTitleDisplayMode(.large)
        .searchable(text: $search, prompt: "Search")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { model.showSettings = true } label: { Image(systemName: "gearshape") }
                    .accessibilityLabel("Настройки")
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.path.append(.history) } label: { Image(systemName: "clock.arrow.circlepath") }
                    .accessibilityLabel("История").accessibilityIdentifier("history")
            }
            ToolbarSpacer(.fixed, placement: .topBarTrailing)
            ToolbarItem(placement: .topBarTrailing) {
                Button { model.showLimits = true } label: { LimitsBadge(limits: model.limits) }
                    .accessibilityIdentifier("limits")
            }
            DefaultToolbarItem(kind: .search, placement: .bottomBar)
            ToolbarSpacer(.fixed, placement: .bottomBar)
            ToolbarItem(placement: .bottomBar) {
                Button { model.path.append(.new()) } label: { Image(systemName: "plus") }
                    .accessibilityLabel("Новый чат").accessibilityIdentifier("newChat")
            }
        }
    }

    @ViewBuilder private func menu(_ t: Tab) -> some View {
        if model.canNotify(t) {
            Button { model.setNotify(t, !t.notify) } label: {
                Label(t.notify ? "Выключить уведомления" : "Включить уведомления", systemImage: t.notify ? "bell.slash" : "bell")
            }
        }
        Button { name = t.title; renaming = t } label: { Label("Переименовать", systemImage: "pencil") }
        let unread = model.isUnread(t)
        Button { model.setUnread(t, !unread) } label: {
            Label(unread ? "Отметить прочитанной" : "Отметить непрочитанной", systemImage: unread ? "envelope.open" : "envelope.badge")
        }
        if t.canStop { Button { stopping = t } label: { Label("Остановить агента", systemImage: "stop.circle") } }
        Divider()
        Button(role: .destructive) { model.close(t) } label: { Label("Архивировать", systemImage: "archivebox") }
    }
}

private extension View {
    func plainRow() -> some View {
        self.listRowBackground(Color.clear).listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 0, leading: 20, bottom: 0, trailing: 20))
    }
}

struct TabRow: View {
    @Environment(AppModel.self) private var model
    var tab: Tab
    var context: String

    var body: some View {
        let st = tab.state, unread = model.isUnread(tab)
        let meta = [model.isOff(tab.pc) && !context.isEmpty ? model.offText(tab.pc) : st.text, tab.queued > 0 ? "\(tab.queued) queued" : "", context].filter { !$0.isEmpty }.joined(separator: " · ")
        Button { model.path.append(.chat(tab.id)) } label: {
            HStack(alignment: .top, spacing: 16) {
                MatrixIcon(state: st, unread: unread).padding(.top, 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(tab.title).font(.ui(17, unread ? .medium : .regular)).foregroundStyle(unread ? Theme.rowNew : Theme.row).lineLimit(1)
                        .accessibilityLabel(unread ? "\(tab.title), непрочитано" : tab.title)
                    Text(meta.isEmpty ? (tab.branch ?? "") : meta).font(.ui(15)).foregroundStyle(Theme.dim).lineLimit(1)
                }
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    if tab.notify {
                        Image(systemName: "bell.fill").font(.system(size: 12)).foregroundStyle(Theme.orange).accessibilityLabel("уведомления включены")
                    }
                    TimelineView(.periodic(from: .now, by: 30)) { c in
                        Text(Fmt.ago(tab.lastAt, now: c.date)).font(.ui(15)).foregroundStyle(Theme.dim)
                    }
                }
                .padding(.top, 2)
            }
            .padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("tab-\(tab.title)")
    }
}

struct LimitsBadge: View {
    var limits: Limits?
    var body: some View {
        HStack(spacing: 8) {
            if let a = limits?.main {

                if let f = a.five.used { ring(f); Text("\(f)%").foregroundStyle(Theme.tone(f)) }
                if let w = a.week.used {
                    if a.five.used == nil { ring(w) } else { Text("·").foregroundStyle(Theme.faint) }
                    Text("\(w)%").foregroundStyle(Theme.tone(w))
                }
            } else {
                Image(systemName: "gauge.with.dots.needle.33percent")
                Text("лимиты").foregroundStyle(Theme.dim)
            }
        }
        .font(.ui(14, .semibold)).monospacedDigit()
        .padding(.horizontal, 4)
    }
    private func ring(_ v: Int) -> some View {
        ZStack {
            Circle().stroke(Theme.ink(0.18), lineWidth: 2.5)
            Circle().trim(from: 0, to: CGFloat(min(100, max(0, v))) / 100)
                .stroke(Theme.tone(v), style: StrokeStyle(lineWidth: 2.5, lineCap: .round)).rotationEffect(.degrees(-90))
        }
        .frame(width: 16, height: 16)
    }
}

struct LimitsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    let list = model.limits?.accounts ?? []
                    if list.isEmpty { Text("Нет данных о лимитах").font(.ui(15)).foregroundStyle(Theme.dim).padding(.top, 40).frame(maxWidth: .infinity) }
                    ForEach(Array(list.enumerated()), id: \.offset) { i, acc in
                        if !acc.group.isEmpty, i == 0 || list[i - 1].group != acc.group {
                            Text(acc.group).font(.ui(20, .bold)).padding(.top, i == 0 ? 0 : 14)
                        }
                        if list.count > 1, !acc.name.isEmpty { Text(acc.name).font(.ui(15, .semibold)).foregroundStyle(Theme.body).padding(.top, 6) }
                        if acc.kind == "api" {
                            card("Месяц", acc.note.isEmpty ? "API-кредиты" : acc.note, acc.week, five: false)
                        } else {
                            if acc.five.used != nil { card("Окно 5 часов", "Текущая сессия", acc.five, five: true) }
                            card("Неделя", "Все модели", acc.week, five: false)
                        }
                    }
                }
                .padding(20)
            }
            .background(Theme.sheet)
            .navigationTitle("Лимиты").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть").accessibilityIdentifier("closeSheet") } }
        }
        .presentationDetents([.medium, .large])
        .presentationBackground(Theme.sheet)
    }

    private func card(_ label: String, _ sub: String, _ w: Window, five: Bool) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(label).font(.ui(13)).foregroundStyle(Theme.dim)
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(sub).font(.ui(15, .medium))
                    Spacer()
                    Text(w.used.map { "\($0)% использовано" } ?? "нет данных").font(.ui(15)).foregroundStyle(Theme.tone(w.used)).monospacedDigit()
                }
                GeometryReader { g in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Theme.ink(0.12))
                        Capsule().fill(Theme.tone(w.used)).frame(width: max(0, g.size.width * CGFloat(w.used ?? 0) / 100))
                    }
                }
                .frame(height: 8)
                let r = Fmt.reset(w.reset, five: five)
                if !r.isEmpty { Text(r).font(.ui(13)).foregroundStyle(Theme.dim) }
            }
            .padding(16)
            .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
    }
}

struct HistoryView: View {
    @Environment(AppModel.self) private var model
    @State private var chats: [Tab] = []
    @State private var more = false
    @State private var state = "Загружаю…"
    @State private var loadingMore = false

    var body: some View {
        List {
            if chats.isEmpty { Text(state).font(.ui(15)).foregroundStyle(Theme.dim).frame(maxWidth: .infinity).padding(.top, 60).listRowBackground(Color.clear).listRowSeparator(.hidden) }
            ForEach(chats) { t in
                Button {
                    if model.tab(t.id) == nil { model.archived[t.id] = t }
                    model.path.append(.chat(t.id))
                } label: {
                    HStack(alignment: .top) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(t.title).font(.ui(17)).foregroundStyle(Theme.text).lineLimit(1)
                            Text([t.repo, model.pcLabel(t.pc).isEmpty ? t.branch ?? "" : model.pcLabel(t.pc)].filter { !$0.isEmpty }.joined(separator: " · ")).font(.ui(15)).foregroundStyle(Theme.dim).lineLimit(1)
                        }
                        Spacer()
                        Text(Fmt.ago(t.lastAt)).font(.ui(15)).foregroundStyle(Theme.dim)
                    }
                    .padding(.vertical, 8).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
            if more {
                Button(loadingMore ? "…" : "Показать ещё") { Task { await load(more: true) } }
                    .font(.ui(15, .medium)).frame(maxWidth: .infinity).listRowBackground(Color.clear).listRowSeparator(.hidden)
            }
        }
        .listStyle(.plain).scrollContentBackground(.hidden).background(Theme.bg)
        .navigationTitle("История").navigationBarTitleDisplayMode(.inline)
        .refreshable { await load(more: false) }
        .task { if chats.isEmpty { await load(more: false) } }
    }

    private func load(more m: Bool) async {
        loadingMore = m
        defer { loadingMore = false }
        do {
            let pc = model.shownPc
            let r = try await model.api(pc: pc).get("/api/archive?offset=\(m ? chats.count : 0)")
            let got = r.a("chats").map { var t = Tab($0); t.pc = pc; model.setHome(t.id, pc); return t }
            chats = ((m ? chats : []) + got).sorted { ($0.lastAt ?? "") > ($1.lastAt ?? "") }
            more = r.b("more")
            if chats.isEmpty { state = "Закрытых чатов нет" }
        } catch { if m { model.alert = "Не загрузилось: \(error.localizedDescription)" } else { state = "Не загрузилось: \(error.localizedDescription)" } }
    }
}

struct SettingsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var address = UserDefaults.standard.string(forKey: "serverURL") ?? ""
    @State private var browser = ""
    @State private var browserWanted = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("имя-мака.ts.net или 100.x.x.x:8790", text: $address)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    Button("Сохранить и переподключиться") {
                        UserDefaults.standard.set(address.trimmingCharacters(in: .whitespaces), forKey: "serverURL")
                        model.reconnect(); dismiss()
                    }
                } header: { Text("Адрес Мака") } footer: {
                    Text("Сейчас: \(model.api.base?.absoluteString ?? "нет связи"). Пусто — адрес, зашитый при сборке. Нужен Tailscale на iPhone.")
                }
                Section {
                    HStack(spacing: 8) {
                        if model.voice.model == .ready { Image(systemName: "checkmark.circle.fill").foregroundStyle(.green) }
                        Text(model.voice.modelText).font(.ui(14)).foregroundStyle(Theme.body).accessibilityIdentifier("voiceModel")
                    }
                    if case .loading(let p) = model.voice.model { ProgressView(value: p).tint(Theme.link) }
                    switch model.voice.model {
                    case .failed: Button("Скачать ещё раз") { model.voice.prepare() }
                    case .none: Button("Скачать") { model.voice.prepare() }
                    default: EmptyView()
                    }
                } header: { Text("Голос") }
                Section {
                    Text(browser.isEmpty ? "…" : browser).font(.ui(14)).foregroundStyle(Theme.body)
                    Button(browserWanted ? "Спрятать окно" : "Показать окно на Маке") { Task { await agentBrowser(browserWanted ? "hide" : "show") } }
                } header: { Text("Браузер агентов") }
            }
            .scrollContentBackground(.hidden).background(Theme.sheet)
            .navigationTitle("Настройки").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .topBarLeading) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("Закрыть").accessibilityIdentifier("closeSheet") } }
            .task { await agentBrowser("state") }
        }
        .presentationBackground(Theme.sheet)
    }

    private func agentBrowser(_ cmd: String) async {
        do {
            let r = try await model.api.post("/api/agent-browser", ["cmd": cmd])
            browser = r.s("text") ?? ""; browserWanted = r.b("wanted")
        } catch { browser = "Не ответил: \(error.localizedDescription)" }
    }
}
