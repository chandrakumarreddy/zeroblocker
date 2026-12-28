import Foundation
import OSLog
import SafariCore

final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    private let logger = Logger(subsystem: "BloodBlocker", category: "ContentBlocker")

    func beginRequest(with context: NSExtensionContext) {
        guard let url = rulesURL(), let attachment = NSItemProvider(contentsOf: url) else {
            context.cancelRequest(withError: CocoaError(.fileReadNoSuchFile))
            return
        }
        let item = NSExtensionItem()
        item.attachments = [attachment]
        context.completeRequest(returningItems: [item])
    }

    private func rulesURL() -> URL? {
        do {
            return try compiledRulesURL()
        } catch {
            logger.error("Using bundled rules: \(String(describing: error), privacy: .public)")
            return Bundle.main.url(forResource: "blockerList", withExtension: "json")
        }
    }

    private func compiledRulesURL() throws -> URL {
        guard let filters = Bundle.main.url(forResource: "filters", withExtension: "txt"),
              let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
              let container = FileManager.default.containerURL(
                  forSecurityApplicationGroupIdentifier: group
              )
        else {
            throw CocoaError(.fileNoSuchFile)
        }
        let json = try compileRules(Data(contentsOf: filters))
        let url = container.appendingPathComponent("blockerList.json")
        try json.write(to: url, options: .atomic)
        return url
    }
}
