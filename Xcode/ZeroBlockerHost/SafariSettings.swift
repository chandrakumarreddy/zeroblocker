import SafariServices
#if !os(macOS)
import UIKit
#endif

@MainActor
enum SafariSettings {
    #if os(macOS)
    static let path = "Safari > Settings > Extensions"
    #else
    static let path = "Settings > Apps > Safari > Extensions"
    #endif

    static func open() async throws {
        #if os(macOS)
        try await SFSafariApplication.showPreferencesForExtension(
            withIdentifier: ContentBlocker.ads.bundleIdentifier
        )
        #else
        if #available(iOS 26.2, visionOS 26.2, *) {
            try await SFSafariSettings.openExtensionsSettings(
                forIdentifiers: ContentBlocker.allCases.map(\.bundleIdentifier)
            )
        } else if let url = URL(string: UIApplication.openSettingsURLString) {
            await UIApplication.shared.open(url)
        }
        #endif
    }
}
