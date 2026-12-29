import Foundation

enum FilterFormat: String, Codable, Sendable {
    case adblock
    case hosts
    case duckDuckGo
    case disconnect
}

struct FilterInput: Sendable {
    var sourceID: String
    var subcategory: Subcategory
    var format: FilterFormat
    var data: Data
}

struct FilterOptions: Sendable {
    var supportsFrameURL = false
    var maximumRules = 50_000
}

struct Scriptlet: Codable, Hashable, Sendable {
    var name: String
    var arguments: [String]
    var domains: [String]
    var excludedDomains: [String]
    var sourceID: String
}

struct FilterCompilation: Codable, Sendable {
    var rules: [Subcategory: [SafariRule]] = [:]
    var exceptions: [Subcategory: [SafariRule]] = [:]
    var scriptlets: [Scriptlet] = []
    var ruleCounts: [String: Int] = [:]
    var droppedCounts: [String: Int] = [:]
}
