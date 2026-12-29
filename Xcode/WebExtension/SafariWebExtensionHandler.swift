import SafariCore
import SafariServices
#if os(macOS)
import AppKit
#endif

final class SafariWebExtensionHandler: NSObject, NSExtensionRequestHandling {
    func beginRequest(with context: NSExtensionContext) {
        let item = context.inputItems.first as? NSExtensionItem
        let request = (item?.userInfo?[SFExtensionMessageKey]).flatMap(ExtensionRequest.init(message:))
        nonisolated(unsafe) let context = context
        Task {
            nonisolated(unsafe) let message = await Self.reply(to: request)
            let response = NSExtensionItem()
            response.userInfo = [SFExtensionMessageKey: message]
            context.completeRequest(returningItems: [response])
        }
    }

    private static func reply(to request: ExtensionRequest?) async -> [String: Any] {
        switch request {
        case nil:
            return ["error": "invalid-message"]
        case .version:
            return ["coreVersion": Int(SafariCore.version())]
        case .openApp:
            return ["opened": await openApp()]
        case let .setWhitelisted(host, isWhitelisted):
            do {
                let change = try await ExtensionService.shared.setWhitelisted(isWhitelisted, host: host)
                let isComplete = await reload(change.changedBlockers) && change.isComplete
                return ["host": host, "isWhitelisted": isWhitelisted, "needsApp": !isComplete]
            } catch {
                return ["error": "write-failed"]
            }
        case let .some(request):
            do {
                return try await ExtensionService.shared.reply(to: request).message
            } catch {
                return ["error": "read-failed"]
            }
        }
    }

    private static func reload(_ blockers: [ContentBlocker]) async -> Bool {
        let hostIdentifier = (Bundle.main.bundleIdentifier ?? "").replacing(/\.web-extension$/, with: "")
        return await withTaskGroup(of: Bool.self) { group in
            for blocker in blockers {
                group.addTask {
                    do {
                        try await SFContentBlockerManager.reloadContentBlocker(
                            withIdentifier: "\(hostIdentifier).\(blocker.rawValue)"
                        )
                        return true
                    } catch {
                        return false
                    }
                }
            }
            return await group.reduce(true) { $0 && $1 }
        }
    }

    @MainActor
    private static func openApp() -> Bool {
        #if os(macOS)
        guard let url = URL(string: "zeroblocker://open") else { return false }
        return NSWorkspace.shared.open(url)
        #else
        return false
        #endif
    }
}
