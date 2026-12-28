import SafariCore
import SafariServices

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let response = NSExtensionItem()
        response.userInfo = [SFExtensionMessageKey: ["coreVersion": Int(SafariCore.version())]]
        context.completeRequest(returningItems: [response])
    }
}
