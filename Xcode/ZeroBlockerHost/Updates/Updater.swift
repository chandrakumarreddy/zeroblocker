#if os(macOS)
import Foundation
#if canImport(Sparkle)
import Sparkle
#endif

@MainActor
final class Updater {
    static let shared = Updater()

    #if canImport(Sparkle)
    private let controller: SPUStandardUpdaterController?

    private init() {
        guard Self.hasPublicKey(Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String) else {
            controller = nil
            return
        }
        let controller = SPUStandardUpdaterController(
            startingUpdater: false, updaterDelegate: nil, userDriverDelegate: nil
        )
        controller.updater.sendsSystemProfile = false
        controller.startUpdater()
        self.controller = controller
    }

    var isAvailable: Bool { controller != nil }

    var checksAutomatically: Bool {
        get { controller?.updater.automaticallyChecksForUpdates ?? false }
        set { controller?.updater.automaticallyChecksForUpdates = newValue }
    }

    func checkForUpdates() {
        controller?.updater.checkForUpdates()
    }
    #else
    private init() {}

    let isAvailable = false
    var checksAutomatically = false

    func checkForUpdates() {}
    #endif

    static func hasPublicKey(_ key: String?) -> Bool {
        key.flatMap { Data(base64Encoded: $0) }?.count == 32
    }
}
#endif
