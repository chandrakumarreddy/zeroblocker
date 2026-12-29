import Foundation

struct SafariRule: Codable, Equatable, Sendable {
    struct Trigger: Codable, Equatable, Sendable {
        var urlFilter: String
        var loadType: [String]?
        var resourceType: [String]?
        var ifDomain: [String]?

        enum CodingKeys: String, CodingKey {
            case urlFilter = "url-filter"
            case loadType = "load-type"
            case resourceType = "resource-type"
            case ifDomain = "if-domain"
        }
    }

    struct Action: Codable, Equatable, Sendable {
        var type: String
        var selector: String?
    }

    var trigger: Trigger
    var action: Action
}

struct FilterGroup: Decodable, Sendable {
    var loadType: String?
    var hosts: [String]?
    var paths: [String]?
    var selectors: [String]?

    var rules: [SafariRule] {
        let filters = (hosts ?? []).map(RuleBuilder.hostFilter)
            + (paths ?? []).map { "^[^:]+://+[^/]+\(RuleBuilder.escaped($0))" }
        return filters.map {
            SafariRule(
                trigger: .init(urlFilter: $0, loadType: loadType.map { [$0] }),
                action: .init(type: "block")
            )
        } + (selectors ?? []).map {
            SafariRule(trigger: .init(urlFilter: ".*"), action: .init(type: "css-display-none", selector: $0))
        }
    }
}

struct RuleBuilder: Sendable {
    private let builtIn: [Subcategory: [SafariRule]]

    init(starter: Data) throws {
        let groups = try JSONDecoder().decode([String: FilterGroup].self, from: starter)
        builtIn = Dictionary(uniqueKeysWithValues: Subcategory.allCases.map {
            ($0, groups[$0.rawValue]?.rules ?? [])
        })
    }

    func count(_ subcategory: Subcategory) -> Int {
        builtIn[subcategory]?.count ?? 0
    }

    func count(_ category: Category, in preferences: Preferences) -> Int {
        category.subcategories
            .filter(preferences.subcategories.contains)
            .reduce(0) { $0 + count($1) }
    }

    func rules(for blocker: ContentBlocker, in preferences: Preferences) -> [SafariRule] {
        guard preferences.isProtectionOn else { return [Self.placeholder] }
        var rules: [SafariRule] = []
        if preferences.categories.contains(blocker.category) {
            rules.append(Self.testRule(for: blocker))
            for subcategory in blocker.category.subcategories
            where subcategory.blocker == blocker && preferences.subcategories.contains(subcategory) {
                rules += builtIn[subcategory] ?? []
            }
        }
        if blocker == .ads {
            rules += preferences.customRules.map(Self.rule)
        }
        guard !rules.isEmpty else { return [Self.placeholder] }
        if !preferences.whitelist.isEmpty {
            rules.append(SafariRule(
                trigger: .init(urlFilter: ".*", ifDomain: preferences.whitelist.map { "*\($0)" }),
                action: .init(type: "ignore-previous-rules")
            ))
        }
        return rules
    }

    static func rule(for custom: CustomRule) -> SafariRule {
        switch custom.kind {
        case .blockURL:
            let types = custom.resourceTypes.map(\.rawValue).sorted()
            let suffix = custom.parameter.isEmpty ? "" : ".*[?&]\(escaped(custom.parameter))="
            return SafariRule(
                trigger: .init(urlFilter: custom.value + suffix, resourceType: types.isEmpty ? nil : types),
                action: .init(type: "block")
            )
        case .hideElement:
            return SafariRule(
                trigger: .init(urlFilter: ".*"),
                action: .init(type: "css-display-none", selector: custom.value)
            )
        case .blockCookies:
            return SafariRule(
                trigger: .init(urlFilter: hostFilter(custom.value)),
                action: .init(type: "block-cookies")
            )
        }
    }

    static func hostFilter(_ host: String) -> String {
        "^[^:]+://+([^:/]+\\.)?\(escaped(host))[:/]"
    }

    static func escaped(_ text: String) -> String {
        text.reduce(into: "") { result, character in
            if "\\^$.|?*+()[]{}".contains(character) { result.append("\\") }
            result.append(character)
        }
    }

    static func encoded(_ rules: [SafariRule]) throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return try encoder.encode(rules)
    }

    private static let placeholder = SafariRule(
        trigger: .init(urlFilter: "^zeroblocker-off://"),
        action: .init(type: "block")
    )

    private static func testRule(for blocker: ContentBlocker) -> SafariRule {
        SafariRule(
            trigger: .init(urlFilter: "/zeroblocker-test/\(blocker.rawValue)\\.js"),
            action: .init(type: "block")
        )
    }
}
