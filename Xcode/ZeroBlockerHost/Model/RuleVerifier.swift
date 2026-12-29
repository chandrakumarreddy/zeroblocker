import WebKit

@MainActor
enum RuleVerifier {
    static func verify(_ rules: [SafariRule]) async throws {
        #if os(macOS)
        if RuleWorker.isBundled {
            let _: Bool = try await RuleWorker.run(.verify(rules))
            return
        }
        #endif
        try await verify(RuleBuilder.encoded(rules))
    }

    static func verify(_ data: Data) async throws {
        try await verify(json: String(decoding: data, as: UTF8.self))
    }

    static func verify(json: String) async throws {
        guard let store = WKContentRuleListStore.default() else {
            throw CocoaError(.featureUnsupported)
        }
        let identifier = UUID().uuidString
        _ = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
        try await store.removeContentRuleList(forIdentifier: identifier)
    }

    static func accepts(json: String) async throws -> Bool {
        do {
            try await verify(json: json)
            return true
        } catch let error as WKError where error.code == .contentRuleListStoreCompileFailed {
            return false
        }
    }
}
