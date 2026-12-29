import Foundation

final class ContentBlockerRequestHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        guard let url = sharedRulesURL() ?? bundledRulesURL(),
              let attachment = NSItemProvider(contentsOf: url)
        else {
            context.cancelRequest(withError: CocoaError(.fileReadNoSuchFile))
            return
        }
        let item = NSExtensionItem()
        item.attachments = [attachment]
        context.completeRequest(returningItems: [item])
    }

    private func sharedRulesURL() -> URL? {
        guard let name = Bundle.main.object(forInfoDictionaryKey: "RulesFileName") as? String,
              let url = SharedFolder.url?.appendingPathComponent(name),
              FileManager.default.isReadableFile(atPath: url.path)
        else {
            return nil
        }
        return url
    }

    private func bundledRulesURL() -> URL? {
        Bundle.main.url(forResource: "blockerList", withExtension: "json")
    }
}
