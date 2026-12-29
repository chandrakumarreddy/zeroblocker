import SwiftUI

@main
struct ZeroBlockerApp: App {
    @State private var model: AppModel

    init() {
        let model = AppModel()
        _model = State(initialValue: model)
        #if !os(macOS)
        BackgroundUpdate.register(model)
        #endif
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .preferredColorScheme(.dark)
        }
        #if os(macOS)
        .defaultSize(width: 900, height: 680)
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
        #if os(macOS)
        .task { _ = Updater.shared }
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
