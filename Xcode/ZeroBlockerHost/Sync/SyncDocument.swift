import Foundation

struct SyncedRule: Codable, Equatable, Sendable {
    var rule: CustomRule
    var changed: Date

    var id: UUID { rule.id }
}

struct SyncDocument: Codable, Equatable, Sendable {
    static let currentVersion = 1
    private static let youTubeKey = "site-youtube"
    private static let xKey = "site-x"
    private static let customKey = "custom-rules"

    var version = Self.currentVersion
    var categories: [String: Bool] = [:]
    var subcategories: [String: Bool] = [:]
    var rules: [SyncedRule] = []
    var whitelist: [String] = []
    var adsAllowed: [String]?

    init(_ preferences: Preferences, previous: SyncDocument? = nil, held: Set<UUID> = [], now: Date) {
        categories = previous?.categories ?? [:]
        for category in Category.allCases {
            categories[category.rawValue] = preferences.categories.contains(category)
        }
        subcategories = previous?.subcategories ?? [:]
        for subcategory in Subcategory.allCases {
            subcategories[subcategory.rawValue] = preferences.subcategories.contains(subcategory)
        }
        if let isOn = preferences.youTubeAds { subcategories[Self.youTubeKey] = isOn }
        if let isOn = preferences.xAds { subcategories[Self.xKey] = isOn }
        if let isOn = preferences.customRulesOn { subcategories[Self.customKey] = isOn }
        let known = Dictionary((previous?.rules ?? []).map { ($0.id, $0) }) { first, _ in first }
        rules = preferences.customRules.filter(SyncValidation.accepts).map { rule in
            if let entry = known[rule.id], entry.rule == rule { return entry }
            return SyncedRule(rule: rule, changed: now)
        }
        let present = Set(rules.map(\.id))
        for (index, entry) in (previous?.rules ?? []).enumerated()
        where held.contains(entry.id) && !present.contains(entry.id) {
            rules.insert(entry, at: min(index, rules.count))
        }
        whitelist = preferences.whitelist.filter(SyncValidation.accepts)
        adsAllowed = (preferences.adsAllowed ?? []).filter(SyncValidation.accepts)
    }

    func applied(to preferences: Preferences, holding held: Set<UUID> = []) -> Preferences {
        var result = preferences
        for category in Category.allCases {
            guard let isOn = categories[category.rawValue] else { continue }
            if isOn { result.categories.insert(category) } else { result.categories.remove(category) }
        }
        for subcategory in Subcategory.allCases {
            guard let isOn = subcategories[subcategory.rawValue] else { continue }
            if isOn { result.subcategories.insert(subcategory) } else { result.subcategories.remove(subcategory) }
        }
        if let isOn = subcategories[Self.youTubeKey] { result.youTubeAds = isOn }
        if let isOn = subcategories[Self.xKey] { result.xAds = isOn }
        if let isOn = subcategories[Self.customKey] { result.customRulesOn = isOn }
        let synced = Set(rules.map(\.id))
        result.customRules = rules.filter { !held.contains($0.id) }.map(\.rule)
            + preferences.customRules.filter { !SyncValidation.accepts($0) && !synced.contains($0.id) }
        result.whitelist = whitelist + preferences.whitelist.filter { !SyncValidation.accepts($0) }
        if let adsAllowed { result.adsAllowed = adsAllowed.isEmpty ? nil : adsAllowed }
        return result
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        return try encoder.encode(self)
    }
}

enum SyncValidation {
    enum Failure: Error, Equatable {
        case newerVersion
        case unreadable
    }

    static let maximumSize = 900_000
    private static let maximumItems = 20_000
    private static let maximumSwitches = 500

    static func accepts(_ rule: CustomRule) -> Bool {
        guard !rule.value.trimmingCharacters(in: .whitespaces).isEmpty,
              isPlain(rule.value, limit: 4_096),
              isPlain(rule.parameter, limit: 256)
        else {
            return false
        }
        return rule.kind != .blockCookies || accepts(rule.value)
    }

    static func accepts(_ domain: String) -> Bool {
        normalized(domain) == domain
    }

    static func document(from data: Data, base: SyncDocument?, now: Date) throws -> SyncDocument {
        guard data.count <= maximumSize else { throw Failure.unreadable }
        let decoder = JSONDecoder()
        guard let header = try? decoder.decode(Header.self, from: data), header.version > 0 else {
            throw Failure.unreadable
        }
        guard header.version <= SyncDocument.currentVersion else { throw Failure.newerVersion }
        guard let remote = try? decoder.decode(RemoteDocument.self, from: data),
              remote.rules.count <= maximumItems, remote.whitelist.count <= maximumItems,
              remote.adsAllowed?.count ?? 0 <= maximumItems,
              remote.categories.count <= maximumSwitches, remote.subcategories.count <= maximumSwitches
        else {
            throw Failure.unreadable
        }
        var document = SyncDocument(Preferences(), now: now)
        document.categories = remote.categories.filter { isIdentifier($0.key) }
        document.subcategories = remote.subcategories.filter { isIdentifier($0.key) }
        document.rules = rules(from: remote.rules, base: base, now: now)
        document.whitelist = unique(remote.whitelist.compactMap(normalized))
        document.adsAllowed = remote.adsAllowed.map { unique($0.compactMap(normalized)) }
        return document
    }

    private static func rules(from remote: [RemoteRule], base: SyncDocument?, now: Date) -> [SyncedRule] {
        let known = Dictionary((base?.rules ?? []).map { ($0.id, $0) }) { first, _ in first }
        var seen: Set<UUID> = []
        return remote.compactMap { entry in
            guard let id = UUID(uuidString: entry.rule.id), seen.insert(id).inserted else { return nil }
            guard let rule = entry.rule.validated(id: id) else { return known[id] }
            return SyncedRule(rule: rule, changed: min(entry.changed, now))
        }
    }

    fileprivate static func normalized(_ domain: String) -> String? {
        guard domain.utf8.count <= 253 else { return nil }
        return Domain.normalized(domain)
    }

    private static func isPlain(_ text: String, limit: Int) -> Bool {
        text.utf8.count <= limit && !text.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    private static func isIdentifier(_ text: String) -> Bool {
        text.utf8.count <= 64 && text.wholeMatch(of: /[a-z0-9-]+/) != nil
    }

    private static func unique(_ items: [String]) -> [String] {
        var seen: Set<String> = []
        return items.filter { seen.insert($0).inserted }
    }
}

private struct Header: Decodable {
    var version: Int
}

private struct RemoteDocument: Decodable {
    var categories: [String: Bool]
    var subcategories: [String: Bool]
    var rules: [RemoteRule]
    var whitelist: [String]
    var adsAllowed: [String]?
}

private struct RemoteRule: Decodable {
    struct Content: Decodable {
        var id: String
        var kind: String
        var value: String
        var parameter: String
        var resourceTypes: [String]

        func validated(id: UUID) -> CustomRule? {
            guard let kind = CustomRule.Kind(rawValue: kind) else { return nil }
            let types = resourceTypes.compactMap(ResourceType.init)
            guard types.count == resourceTypes.count else { return nil }
            var rule = CustomRule(id: id, kind: kind, value: value, parameter: parameter, resourceTypes: Set(types))
            if kind == .blockCookies {
                guard let domain = SyncValidation.normalized(value) else { return nil }
                rule.value = domain
            }
            return SyncValidation.accepts(rule) ? rule : nil
        }
    }

    var rule: Content
    var changed: Date
}
