import SwiftUI

@main
struct ConductorPhoneApp: App {
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var phase

    init() { Fonts.register() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .tint(Theme.text)
                .onOpenURL { model.openExternal($0) }
                .onChange(of: phase, initial: true) { _, p in
                    if p == .active { model.start() } else if p == .background { model.stop() }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            WorkspacesView()
                .navigationDestination(for: Route.self) { r in
                    switch r {
                    case .chat(let sid): ChatView(sid: sid)
                    case .new(let ws, let repo): NewChatView(preset: ws, repo: repo)
                    case .history: HistoryView()
                    case .doc(let ref): DocView(ref: ref)
                    }
                }
        }
        .sheet(isPresented: $model.showLimits) { LimitsSheet() }
        .sheet(isPresented: $model.showSettings) { SettingsSheet() }
        .fullScreenCover(item: $model.image) { ImageViewer(ref: $0) }
        .alert("Кондуктор", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.alert ?? "") }
    }
}
