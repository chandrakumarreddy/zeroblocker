import SafariServices
import SwiftUI

@main
struct BloodBlockerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @State private var status = "Enable Blood Content Blocker in Safari's extension settings."

    var body: some View {
        VStack(spacing: 16) {
            Text("Blood Blocker").font(.title)
            Text(status).multilineTextAlignment(.center)
            Button("Reload rules") {
                Task { await reload() }
            }
        }
        .padding(32)
    }

    private func reload() async {
        let identifier = "\(Bundle.main.bundleIdentifier ?? "").content-blocker"
        do {
            try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: identifier)
            status = "Rules reloaded."
        } catch {
            status = "Reload failed: \(error.localizedDescription)"
        }
    }
}
