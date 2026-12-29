import SwiftUI

@main
struct ZeroBlockerApp: App {
    @State private var model: AppModel
    #if os(macOS)
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate
    #endif

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        #if os(macOS)
        delegate.model = model
        #else
        BackgroundUpdate.register(model)
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        Window("ZeroBlocker", id: AppDelegate.windowID) {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
        .defaultSize(width: 900, height: 680)
        .defaultLaunchBehavior(.suppressed)
        .restorationBehavior(.disabled)
        MenuBarExtra {
            MenuBarMenu(model: model, delegate: delegate)
        } label: {
            MenuBarIcon(model: model, delegate: delegate)
        }
        #else
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
        #endif
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    var body: some View {
        @Bindable var model = model
        Group {
            if hasOnboarded {
                HomeView()
            } else {
                OnboardingView { hasOnboarded = true }
            }
        }
        .task(id: scenePhase) { await model.refresh() }
        #if !os(macOS)
        .onChange(of: scenePhase) {
            if scenePhase == .background { BackgroundUpdate.schedule(model) }
        }
        #endif
        .alert("ZeroBlocker", isPresented: Binding(
            get: { model.message != nil },
            set: { if !$0 { model.message = nil } }
        )) {
        } message: {
            Text(model.message ?? "")
        }
    }
}
