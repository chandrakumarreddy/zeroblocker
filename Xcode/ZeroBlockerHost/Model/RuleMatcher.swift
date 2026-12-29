import Foundation

struct RuleRequest: Sendable {
    var url: String
    var pageDomain: String
    var frameURL: String?
    var resourceType = "script"
    var loadType = "third-party"
    var method = "get"
}

enum RuleDecision: Equatable, Sendable {
    case none
    case block
    case ignore
}

struct RuleMatcher {
    private let rules: [(rule: SafariRule, url: NSRegularExpression, frames: [NSRegularExpression])]

    init(_ rules: [SafariRule]) throws {
        self.rules = try rules.map { rule in
            let trigger = rule.trigger
            return (
                rule,
                try NSRegularExpression(
                    pattern: trigger.urlFilter,
                    options: trigger.isCaseSensitive == true ? [] : .caseInsensitive
                ),
                try (trigger.ifFrameURL ?? trigger.unlessFrameURL ?? []).map {
                    try NSRegularExpression(pattern: $0, options: .caseInsensitive)
                }
            )
        }
    }

    func decision(for request: RuleRequest) -> RuleDecision {
        var decision = RuleDecision.none
        for item in rules where item.rule.action.type != "css-display-none" && matches(item, request) {
            decision = item.rule.action.type == "block" ? .block : .ignore
        }
        return decision
    }

    func hiddenSelectors(for request: RuleRequest) -> [String] {
        var selectors: [String] = []
        for item in rules where matches(item, request) {
            if item.rule.action.type == "ignore-previous-rules" {
                selectors = []
            } else if let selector = item.rule.action.selector {
                selectors.append(selector)
            }
        }
        return selectors
    }

    private func matches(
        _ item: (rule: SafariRule, url: NSRegularExpression, frames: [NSRegularExpression]), _ request: RuleRequest
    ) -> Bool {
        let trigger = item.rule.trigger
        if let types = trigger.resourceType, !types.contains(where: { covers($0, request.resourceType) }) {
            return false
        }
        if let loadType = trigger.loadType, !loadType.contains(request.loadType) { return false }
        if let method = trigger.requestMethod, method != request.method { return false }
        if let domains = trigger.ifDomain, !domains.contains(where: { includes($0, request.pageDomain) }) {
            return false
        }
        if let domains = trigger.unlessDomain, domains.contains(where: { includes($0, request.pageDomain) }) {
            return false
        }
        let frame = request.frameURL ?? "https://\(request.pageDomain)/"
        if trigger.ifFrameURL != nil, !item.frames.contains(where: { found($0, frame) }) { return false }
        if trigger.unlessFrameURL != nil, item.frames.contains(where: { found($0, frame) }) { return false }
        return found(item.url, request.url)
    }

    private func covers(_ name: String, _ type: String) -> Bool {
        switch name {
        case type: true
        case "raw": ["fetch", "websocket", "ping", "other"].contains(type)
        case "other": type == "ping"
        case "document": type == "top-document" || type == "child-document"
        default: false
        }
    }

    private func includes(_ pattern: String, _ domain: String) -> Bool {
        guard pattern.hasPrefix("*") else { return pattern == domain }
        let parent = pattern.dropFirst()
        return domain == parent || domain.hasSuffix(".\(parent)")
    }

    private func found(_ expression: NSRegularExpression, _ text: String) -> Bool {
        expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }
}
