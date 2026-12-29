import WebKit

@MainActor
enum RuleVerifier {
    static func verify(_ rules: [SafariRule]) async throws {
        try await verify(RuleBuilder.encoded(rules))
    }

    static func verify(_ data: Data) async throws {
        let json = String(decoding: data, as: UTF8.self)
        guard let store = WKContentRuleListStore.default() else {
            throw CocoaError(.featureUnsupported)
        }
        let identifier = UUID().uuidString
        _ = try await store.compileContentRuleList(forIdentifier: identifier, encodedContentRuleList: json)
        try await store.removeContentRuleList(forIdentifier: identifier)
    }
}
