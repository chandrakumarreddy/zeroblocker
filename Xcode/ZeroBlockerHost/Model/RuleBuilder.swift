import Foundation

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
    static let reservedRules = 1_000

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

    func rules(for blocker: ContentBlocker, in preferences: Preferences, lists: [SafariRule] = []) -> [SafariRule] {
        guard preferences.isProtectionOn else { return [Self.placeholder] }
        let ends = ends(for: blocker, in: preferences)
        return ends.head + (preferences.categories.contains(blocker.category) ? lists : []) + ends.tail
    }

    func ends(for blocker: ContentBlocker, in preferences: Preferences) -> (head: [SafariRule], tail: [SafariRule]) {
        guard preferences.isProtectionOn else { return ([Self.placeholder], []) }
        var head: [SafariRule] = []
        var tail: [SafariRule] = []
        if preferences.categories.contains(blocker.category) {
            head.append(Self.testRule(for: blocker))
            for subcategory in blocker.category.subcategories
            where subcategory.blocker == blocker && preferences.subcategories.contains(subcategory) {
                head += builtIn[subcategory] ?? []
            }
            tail = TrustedService.rules
        }
        if blocker == .ads, preferences.usesCustomRules { tail += preferences.customRules.map(Self.rule) }
        guard !head.isEmpty || !tail.isEmpty else { return ([Self.placeholder], []) }
        let whitelist = preferences.whitelist(for: blocker)
        if !whitelist.isEmpty {
            tail.append(SafariRule(
                trigger: .init(urlFilter: ".*", ifDomain: whitelist.map { "*\($0)" }),
                action: .init(type: "ignore-previous-rules")
            ))
        }
        return (head, tail)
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
