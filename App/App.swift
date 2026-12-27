import SwiftUI
import QuickLook

@main
struct ConductorPhoneApp: App {
    @UIApplicationDelegateAdaptor(Push.self) private var push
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
                    Push.attach(model)
                    if p == .active { model.start(); Courier.shared.stop() } else if p == .background { model.stop(); model.handOff() }
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @State private var keyboard = false
    private var showUpdate: Bool { model.update != nil && !model.updateLater && !model.recording && !keyboard }

    var body: some View {
        @Bindable var model = model
        NavigationStack(path: $model.path) {
            WorkspacesView()
                .navigationDestination(for: Route.self) { r in
                    switch r {
                    case .chat(let sid): ChatView(opened: sid)
                    case .new(let ws, let repo, let pc): NewChatView(preset: ws, repo: repo, pc: pc)
                    case .history: HistoryView()
                    case .doc(let ref): DocView(ref: ref)
                    }
                }
        }
        .overlay(alignment: .bottom) {
            if showUpdate, let u = model.update { UpdatePopup(build: u.build).transition(.move(edge: .bottom).combined(with: .opacity)) }
        }
        .animation(.snappy(duration: 0.35), value: showUpdate)
        .overlay { if let f = model.file { FileCard(file: f) } }
        .quickLookPreview($model.preview)
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in keyboard = true }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in keyboard = false }
        .sheet(isPresented: $model.showLimits) { LimitsSheet() }
        .sheet(isPresented: $model.showSettings) { SettingsSheet() }
        .fullScreenCover(item: $model.image) { ImageViewer(ref: $0) }
        .alert("Кондуктор", isPresented: Binding(get: { model.alert != nil }, set: { if !$0 { model.alert = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(model.alert ?? "") }
    }
}

struct UpdatePopup: View {
    @Environment(AppModel.self) private var model
    var build: Int

    var body: some View {
        VStack(spacing: 16) {
            HStack(spacing: 14) {
                icon.frame(width: 56, height: 56).clipShape(RoundedRectangle(cornerRadius: 13, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Вышло обновление").font(.ui(18, .semibold)).foregroundStyle(Theme.text)
                    Text(model.updating ? "Нажми «Установить» и сверни приложение" : "Сборка \(String(build))")
                        .font(.ui(14)).foregroundStyle(Theme.dim).fixedSize(horizontal: false, vertical: true)
                        .accessibilityIdentifier("appUpdateText")
                }
                Spacer(minLength: 0)
                Button { model.updateLater = true } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(Theme.dim)
                        .frame(width: 36, height: 36).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel("Позже").accessibilityIdentifier("appUpdateLater")
            }
            Button { model.install() } label: {
                Text("Обновить").font(.ui(17, .semibold)).foregroundStyle(Theme.onSolid)
                    .frame(maxWidth: .infinity).frame(height: 50).background(Theme.solid, in: .capsule).contentShape(.capsule)
            }
            .buttonStyle(.plain).accessibilityIdentifier("appUpdate")
        }
        .padding(18)
        .background(Theme.sheetCard, in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .shadow(color: .black.opacity(0.22), radius: 24, y: 8)
        .padding(.horizontal, 12).padding(.bottom, 6)
    }

    @ViewBuilder private var icon: some View {
        if let i = UIImage(named: "AppIcon60x60") { Image(uiImage: i).resizable() }
        else { ZStack { Theme.solid; Image(systemName: "arrow.down").font(.system(size: 24, weight: .semibold)).foregroundStyle(Theme.onSolid) } }
    }
}
