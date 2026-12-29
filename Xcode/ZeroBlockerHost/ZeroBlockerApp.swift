import SafariCore
import SafariServices
import SwiftUI

@main
struct ZeroBlockerApp: App {
    var body: some Scene {
        WindowGroup {
            ContentView()
        }
    }
}

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var statuses: [ContentBlocker: String] = [:]

    var body: some View {
        Form {
            Section("Safari extensions") {
                ForEach(ContentBlocker.allCases) { blocker in
                    LabeledContent(blocker.name, value: statuses[blocker] ?? "Checking")
                }
                Button("Reload rules") {
                    Task { await reload() }
                }
            }
            Section {
                LabeledContent("Rule engine", value: engineVersion)
            } footer: {
                Text("Turn the extensions on in Safari's extension settings.")
            }
        }
        .formStyle(.grouped)
        .task(id: scenePhase) { await refresh() }
    }

    private var engineVersion: String {
        let version = SafariCore.version()
        return "\(version >> 16).\(version >> 8 & 0xFF).\(version & 0xFF)"
    }

    private func refresh() async {
        for blocker in ContentBlocker.allCases {
            do {
                let state = try await SFContentBlockerManager.stateOfContentBlocker(
                    withIdentifier: blocker.bundleIdentifier
                )
                statuses[blocker] = state.isEnabled ? "On" : "Off"
            } catch {
                statuses[blocker] = "Not found"
            }
        }
    }

    private func reload() async {
        for blocker in ContentBlocker.allCases {
            do {
                try await SFContentBlockerManager.reloadContentBlocker(
                    withIdentifier: blocker.bundleIdentifier
                )
                statuses[blocker] = "Reloaded"
            } catch {
                statuses[blocker] = "Reload failed"
            }
        }
    }
}
