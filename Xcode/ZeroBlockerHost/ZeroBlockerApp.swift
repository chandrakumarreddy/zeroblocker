import SwiftUI

@main
struct ZeroBlockerApp: App {
    @State private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
        }
        #if os(macOS)
        .defaultSize(width: 480, height: 640)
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
                NavigationStack { HomeView() }
            } else {
                OnboardingView { hasOnboarded = true }
            }
        }
        .task(id: scenePhase) { await model.refresh() }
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
