import Foundation

struct SafariRule: Codable, Hashable, Sendable {
    struct Trigger: Codable, Hashable, Sendable {
        var urlFilter: String
        var isCaseSensitive: Bool?
        var loadType: [String]?
        var resourceType: [String]?
        var ifDomain: [String]?
        var unlessDomain: [String]?
        var ifFrameURL: [String]?
        var unlessFrameURL: [String]?
        var requestMethod: String?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case isCaseSensitive = "url-filter-is-case-sensitive"
            case loadType = "load-type"
            case resourceType = "resource-type"
            case ifDomain = "if-domain"
            case unlessDomain = "unless-domain"
            case ifFrameURL = "if-frame-url"
            case unlessFrameURL = "unless-frame-url"
            case requestMethod = "request-method"
        }
    }

    struct Action: Codable, Hashable, Sendable {
        var type: String
        var selector: String?
    }

    var trigger: Trigger
    var action: Action
}
