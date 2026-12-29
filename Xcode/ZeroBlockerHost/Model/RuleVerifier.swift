import WebKit

@MainActor
enum RuleVerifier {
    static func verify(_ rules: [SafariRule]) async throws {
        let json = String(decoding: try RuleBuilder.encoded(rules), as: UTF8.self)
        guard let store = WKContentRuleListStore.default() else {
            throw CocoaError(.featureUnsupported)
        }
        let identifier = UUID().uuidString
        _ = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
        try await store.removeContentRuleList(forIdentifier: identifier)
    }
}
