import SwiftUI

struct UpdatesView: View {
    private static let releases = URL(string: "https://github.com/chandrakumarreddy/zeroblocker/releases")!

    var body: some View {
        Form {
            Section {
                LabeledContent("Version", value: Self.value("CFBundleShortVersionString"))
                LabeledContent("Build", value: Self.value("CFBundleVersion"))
                LabeledContent("Commit", value: Self.value("GitCommit"))
            }
            #if os(macOS)
            MacUpdateSection()
            #endif
            Section {
                Link("GitHub Releases", destination: Self.releases)
            } footer: {
                Text(Self.instructions)
            }
        }
        .formStyle(.grouped)
        .navigationTitle("Updates")
    }

    #if os(macOS)
    private static let instructions = """
    To update by hand, download the new version, quit ZeroBlocker, and replace the app in your Applications \
    folder. Your settings are kept.
    """
    #else
    private static let instructions = """
    ZeroBlocker doesn't check for updates on this device. To update, open the releases page, then install the \
    new build the same way you installed this one. Install it over this version, without deleting the app \
    first, to keep your settings.
    """
    #endif

    private static func value(_ key: String) -> String {
        Bundle.main.object(forInfoDictionaryKey: key) as? String ?? "Unknown"
    }
}

#if os(macOS)
private struct MacUpdateSection: View {
    @State private var checksAutomatically = Updater.shared.checksAutomatically

    var body: some View {
        Section {
            if Updater.shared.isAvailable {
                Button("Check for Updates") { Updater.shared.checkForUpdates() }
                Toggle("Check automatically", isOn: $checksAutomatically)
                    .onChange(of: checksAutomatically) { _, isOn in
                        if Updater.shared.checksAutomatically != isOn { Updater.shared.checksAutomatically = isOn }
                    }
            }
        } footer: {
            if !Updater.shared.isAvailable {
                Text("This build has no update key, so it can't check for updates. Use GitHub Releases instead.")
            }
        }
        .onAppear { checksAutomatically = Updater.shared.checksAutomatically }
    }
}
#endif
