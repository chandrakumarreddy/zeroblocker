import SafariCore
import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        CardForm {
            #if os(macOS)
            Section {
                LoginItemToggle()
            } footer: {
                Text("ZeroBlocker runs in the menu bar, with no Dock icon.")
            }
            #endif
            Section {
                NavigationLink("Safari Extensions") { SafariExtensionsView() }
                NavigationLink("Whitelist") { WhitelistView() }
                NavigationLink("iCloud Sync") { SyncView().environment(model.sync) }
            }
            Section {
                #if os(iOS)
                if InAppFilterController.shared.isIncluded {
                    NavigationLink("In-App Tracking") {
                        InAppTrackingView(lists: InAppSource.catalogue.map(\.option)) { option in
                            guard let source = InAppSource.catalogue.first(where: { $0.id == option.id }) else {
                                throw InAppFilterError.unavailable
                            }
                            return try await model.data(for: source)
                        }
                    }
                }
                #endif
                NavigationLink("Page Scripts") { PageScriptsView() }
                NavigationLink("Filter Updates") { FilterUpdatesView() }
                NavigationLink("Tracker Coverage") { TrackerCoverageView() }
                NavigationLink("Updates") { UpdatesView() }
                NavigationLink("About") { AboutView() }
            }
        }
        .navigationTitle("Settings")
    }
}

private struct SafariExtensionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        CardForm {
            Section {
                ForEach(ContentBlocker.allCases) { blocker in
                    LabeledContent(blocker.name, value: status(of: blocker))
                }
            }
            Section {
                OpenSafariSettingsButton()
            } footer: {
                Text("Turn extensions on or off in \(SafariSettings.path).")
            }
        }
        .navigationTitle("Safari Extensions")
    }

    private func status(of blocker: ContentBlocker) -> String {
        guard let isOn = model.enabled[blocker] else { return "Checking" }
        return isOn ? "On" : "Off"
    }
}

#if os(iOS)
private extension InAppSource {
    var option: InAppListOption {
        InAppListOption(id: id, name: name, format: format == .duckDuckGo ? .duckDuckGo : .adGuardDNS)
    }
}
#endif

private struct PageScriptsView: View {
    @Environment(AppModel.self) private var model
    @State private var entries: [ScriptletLog.Entry] = []

    var body: some View {
        CardForm {
            Section {
                ForEach(entries.indices, id: \.self) { index in
                    let entry = entries[index]
                    LabeledContent {
                        Text(entry.date, format: .dateTime.month().day().hour().minute())
                    } label: {
                        Text(entry.host)
                        Text(entry.name)
                        Text(model.preferences.sourceName(entry.sourceID) ?? "Removed list")
                    }
                }
            } footer: {
                Text(entries.isEmpty ? "No scripts have run yet." : "This log stays on your device.")
            }
        }
        .navigationTitle("Page Scripts")
        .onAppear { entries = model.scriptletLog() }
    }
}

private struct AboutView: View {
    var body: some View {
        CardForm {
            Section {
                LabeledContent("Rule engine", value: engineVersion)
                LabeledContent("License", value: "MIT")
                Link("Source code", destination: URL(string: "https://github.com/chandrakumarreddy/zeroblocker")!)
            } footer: {
                Text("ZeroBlocker is free. It has no ads, accounts, or tracking.")
            }
        }
        .navigationTitle("About")
    }

    private var engineVersion: String {
        let version = SafariCore.version()
        return "\(version >> 16).\(version >> 8 & 0xFF).\(version & 0xFF)"
    }
}
