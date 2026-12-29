import SafariCore
import SwiftUI

struct SettingsView: View {
    var body: some View {
        Form {
            Section {
                NavigationLink("Safari Extensions") { SafariExtensionsView() }
                NavigationLink("Whitelist") { WhitelistView() }
            }
            Section {
                NavigationLink("Tracker Coverage") { TrackerCoverageView() }
                NavigationLink("Updates") { UpdatesView() }
                NavigationLink("About") { AboutView() }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Settings")
    }
}

private struct SafariExtensionsView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Form {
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
        .formStyle(.grouped)
        .navigationTitle("Safari Extensions")
    }

    private func status(of blocker: ContentBlocker) -> String {
        guard let isOn = model.enabled[blocker] else { return "Checking" }
        return isOn ? "On" : "Off"
    }
}

private struct TrackerCoverageView: View {
    @Environment(AppModel.self) private var model
    private let target = 50_000
    private let sources = [
        "EasyPrivacy", "AdGuard Tracking Protection", "CNAME trackers", "DuckDuckGo Tracker Radar",
        "Disconnect", "NoCoin", "Regional lists",
    ]

    var body: some View {
        let count = model.builder.count(.privacy, in: model.preferences)
        Form {
            Section {
                LabeledContent("Tracker rules", value: count, format: .number)
                ProgressView(value: Double(min(count, target)), total: Double(target))
                    .accessibilityLabel("Progress to target")
            } footer: {
                Text("Target: \(target, format: .number) or more. Only the built-in list is in use so far.")
            }
            Section("Sources") {
                LabeledContent("ZeroBlocker built-in", value: "Included in this version")
                ForEach(sources, id: \.self) { LabeledContent($0, value: "Not downloaded") }
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Tracker Coverage")
    }
}

private struct UpdatesView: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Bundle.main.string("CFBundleShortVersionString"))
                LabeledContent("Build", value: Bundle.main.string("GitCommit"))
                Link(
                    "GitHub Releases",
                    destination: URL(string: "https://github.com/chandrakumarreddy/zeroblocker/releases")!
                )
            } footer: {
                Text("To update, install the new version over this one. Your settings are kept.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Updates")
    }
}

private struct AboutView: View {
    var body: some View {
        Form {
            Section {
                LabeledContent("Rule engine", value: engineVersion)
                LabeledContent("License", value: "MIT")
                Link("Source code", destination: URL(string: "https://github.com/chandrakumarreddy/zeroblocker")!)
            } footer: {
                Text("ZeroBlocker is free. It has no ads, accounts, or tracking.")
            }
        }
        .formStyle(.grouped)
        .navigationTitle("About")
    }

    private var engineVersion: String {
        let version = SafariCore.version()
        return "\(version >> 16).\(version >> 8 & 0xFF).\(version & 0xFF)"
    }
}

private extension Bundle {
    func string(_ key: String) -> String {
        object(forInfoDictionaryKey: key) as? String ?? "Unknown"
    }
}
