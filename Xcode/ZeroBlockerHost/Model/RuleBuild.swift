import CryptoKit
import Foundation

struct RuleBuildRequest: Codable, Sendable {
    var directory: URL
    var output: URL
    var starter: URL
    var supportsFrameURL: Bool
    var sources: [String]?
    var preferences: Preferences
}

struct BuiltRules: Codable, Sendable {
    var summary: FilterSummary
    var counts: [ContentBlocker: Int]
    var omitted: [ContentBlocker: Int]
    var digests: [ContentBlocker: String]
    var problem: String?
}

struct RuleBuildReply: Codable {
    var rules: BuiltRules?
    var error: String?

    static let fileName = "reply.json"
}

extension Data {
    var digest: String { SHA256.hash(data: self).map { String(format: "%02x", $0) }.joined() }
}
