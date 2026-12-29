import Foundation

struct RuleCheck: Codable, Identifiable, Equatable, Sendable {
    enum Kind: String, Codable, Sendable {
        case safari
        case limit
        case whitelist
        case hosts
        case exceptions

        var title: String {
            switch self {
            case .safari: "Safari accepts every rule"
            case .limit: "Every blocker is within Safari's limit"
            case .whitelist: "The whitelist comes last"
            case .hosts: "Every website rule can match its own address"
            case .exceptions: "Privacy blockers agree on exceptions"
            }
        }

        var scope: String {
            switch self {
            case .safari: "Tested with Safari's rule compiler."
            case .limit: "Safari allows 150,000 rules for each blocker."
            case .whitelist: "Nothing after it can block a whitelisted website."
            case .hosts: "Covers rules for a whole website, including CNAME rules. Other address patterns are not checked."
            case .exceptions:
                "No Privacy blocker blocks a request that another one allows. "
                    + "Exceptions for hiding rules and the app's own test rules are not compared."
            }
        }
    }

    enum Outcome: Codable, Equatable, Sendable {
        case proved
        case violated(String)
        case unproved(String)
    }

    var kind: Kind
    var outcome: Outcome

    var id: Kind { kind }

    var detail: String {
        switch outcome {
        case .proved: kind.scope
        case let .violated(witness): witness
        case let .unproved(reason): reason
        }
    }
}

struct RuleReport: Codable, Equatable, Sendable {
    enum Verdict: String, Sendable {
        case proved = "Proved"
        case violated = "Violated"
        case unproved = "Not proved"
    }

    var ruleCount = 0
    var checks: [RuleCheck] = []

    var verdict: Verdict {
        var verdict = checks.isEmpty ? Verdict.unproved : .proved
        for check in checks {
            switch check.outcome {
            case .proved: break
            case .violated: return .violated
            case .unproved: verdict = .unproved
            }
        }
        return verdict
    }
}

enum RuleChecker {
    typealias Rules = [(blocker: ContentBlocker, rules: [SafariRule])]

    static let maximumRules = 150_000

    static func check(_ category: Category, in store: SharedStore, whitelist: [String]) async -> RuleReport {
        #if os(macOS)
        if RuleWorker.isBundled {
            do {
                return try await RuleWorker.run(
                    .check(category, directory: store.directory, whitelist: whitelist)
                )
            } catch {
                return RuleReport(checks: [.init(
                    kind: .safari, outcome: .unproved("The test could not finish. \(error.localizedDescription)")
                )])
            }
        }
        #endif
        return await checkInProcess(category, in: store, whitelist: whitelist)
    }

    static func checkInProcess(
        _ category: Category, in store: SharedStore, whitelist: [String]
    ) async -> RuleReport {
        var files: Rules = []
        for blocker in category.blockers {
            guard let data = store.rules(for: blocker) else {
                return RuleReport(checks: [.init(
                    kind: .safari, outcome: .unproved("The \(blocker.name) rules are not saved yet.")
                )])
            }
            guard let rules = try? JSONDecoder().decode([SafariRule].self, from: data) else {
                return RuleReport(checks: [.init(
                    kind: .safari, outcome: .violated("The \(blocker.name) rule file cannot be read.")
                )])
            }
            files.append((blocker, rules))
        }
        return await check(category, files, whitelist: whitelist)
    }

    static func check(_ category: Category, _ files: Rules, whitelist: [String]) async -> RuleReport {
        let limit = limit(files)
        var compiled = RuleCheck.Outcome.unproved("Not tested because a blocker is too large.")
        if limit == .proved { compiled = await safari(files) }
        var checks = [
            RuleCheck(kind: .safari, outcome: compiled),
            RuleCheck(kind: .limit, outcome: limit),
            RuleCheck(kind: .hosts, outcome: hosts(files)),
        ]
        if !whitelist.isEmpty {
            checks.append(RuleCheck(kind: .whitelist, outcome: self.whitelist(whitelist, files)))
        }
        if category == .privacy {
            checks.append(RuleCheck(kind: .exceptions, outcome: ExceptionCheck.outcome(files)))
        }
        return RuleReport(ruleCount: files.reduce(0) { $0 + $1.rules.count }, checks: checks)
    }

    static func limit(_ files: Rules) -> RuleCheck.Outcome {
        for (blocker, rules) in files where rules.count > maximumRules {
            return .violated("\(blocker.name) has \(rules.count.formatted()) rules.")
        }
        return .proved
    }

    static func whitelist(_ whitelist: [String], _ files: Rules) -> RuleCheck.Outcome {
        for (blocker, rules) in files where !isInactive(rules) {
            guard let last = rules.last, let domains = last.trigger.ifDomain,
                last.action.type == "ignore-previous-rules",
                last.trigger == .init(urlFilter: ".*", ifDomain: domains)
            else {
                return .violated("In \(blocker.name), the last rule is not the whitelist: \(describe(rules.last))")
            }
            let listed = Set(domains)
            if let host = whitelist.first(where: { !listed.contains("*\($0)") }) {
                return .violated("The last rule in \(blocker.name) does not include \(host).")
            }
        }
        return .proved
    }

    static func hosts(_ files: Rules) -> RuleCheck.Outcome {
        for (blocker, rules) in files {
            for rule in rules {
                guard let address = RuleAddress(rule.trigger.urlFilter), address.isWholeHost else { continue }
                let isUsable = !address.host.isEmpty && !address.host.hasPrefix(".") && !address.host.contains("..")
                    && address.host.utf8.allSatisfy {
                        HostSyntax.isHostByte($0) || (rule.trigger.isCaseSensitive != true && HostSyntax.isLetter($0))
                    }
                guard isUsable else {
                    return .violated("A rule in \(blocker.name) can never match its website: \(address.host)")
                }
            }
        }
        return .proved
    }

    static func safari(_ files: Rules) async -> RuleCheck.Outcome {
        do {
            for (blocker, rules) in files {
                if try await accepts(rules[...]) { continue }
                var range = rules[...]
                while range.count > 1 {
                    let middle = range.startIndex + range.count / 2
                    range = try await accepts(range[..<middle]) ? range[middle...] : range[..<middle]
                }
                if try await accepts(range) {
                    return .unproved("Safari rejected \(blocker.name), but no single rule explains it.")
                }
                return .violated("Safari rejects this rule in \(blocker.name): \(describe(range.first))")
            }
            return .proved
        } catch {
            return .unproved("The test could not finish. \(error.localizedDescription)")
        }
    }

    static func describe(_ rule: SafariRule?) -> String {
        guard let rule else { return "no rules" }
        let text = [rule.trigger.urlFilter, rule.action.selector].compactMap { $0 }.joined(separator: " ")
        return text.count > 200 ? "\(text.prefix(200))…" : text
    }

    private static func accepts(_ rules: ArraySlice<SafariRule>) async throws -> Bool {
        let json = String(decoding: try RuleBuilder.encoded(Array(rules)), as: UTF8.self)
        return try await RuleVerifier.accepts(json: json)
    }

    private static func isInactive(_ rules: [SafariRule]) -> Bool {
        rules.count == 1 && rules[0].trigger.urlFilter == "^zeroblocker-off://"
    }
}

struct RuleAddress {
    let host: String
    let url: String
    let isWholeHost: Bool

    init?(_ urlFilter: String) {
        guard urlFilter.hasPrefix(HostSyntax.anchor) else { return nil }
        var body = urlFilter.dropFirst(HostSyntax.anchor.count)
        let hasEnd = body.hasSuffix("[:/]")
        if hasEnd { body = body.dropLast(4) }
        var text = ""
        var isEscaped = false
        for character in body {
            if isEscaped {
                text.append(character)
                isEscaped = false
            } else if character == "\\" {
                isEscaped = true
            } else if "^$.|?*+()[]{}".contains(character) {
                return nil
            } else {
                text.append(character)
            }
        }
        guard !isEscaped else { return nil }
        let end = text.firstIndex { $0 == "/" || $0 == ":" || $0 == "?" }
        guard hasEnd || end.map({ text[$0] == "/" }) == true else { return nil }
        isWholeHost = end == nil
        host = String(text[..<(end ?? text.endIndex)])
        url = "https://\(text)\(hasEnd ? "/" : "")"
    }
}

struct ExceptionCheck {
    private struct Side {
        let blocker: ContentBlocker
        let rules: [SafariRule]
        var last: [SafariRule: Int] = [:]
        var hiding: Set<Int> = []

        init(_ blocker: ContentBlocker, _ rules: [SafariRule]) {
            self.blocker = blocker
            self.rules = rules
            var index = 0
            while index < rules.count {
                let rule = rules[index]
                index += 1
                guard rule.action.type == "css-display-none" else {
                    last[rule] = index - 1
                    continue
                }
                guard rule.trigger.ifDomain == nil else { continue }
                var end = index
                while end < rules.count, isIgnore(rules[end]), isPageOnly(rules[end]) { end += 1 }
                if end < rules.count, !isIgnore(rules[end]) { hiding.formUnion(index..<end) }
            }
        }
    }

    private static let maximumAttempts = 8
    private static let maximumRulesPerHost = 4

    static func outcome(_ files: RuleChecker.Rules) -> RuleCheck.Outcome {
        let sides = files.map { Side($0.blocker, $0.rules) }
        var open: Set<SafariRule> = []
        var first: SafariRule?
        var attempts = 0
        for allowing in sides {
            let exceptions = allowing.last.filter { isIgnore($0.key) && !allowing.hiding.contains($0.value) }
                .sorted { $0.value < $1.value }
            guard !exceptions.isEmpty else { continue }
            for blocking in sides where blocking.blocker != allowing.blocker {
                let earliest = earliestMatches(of: blocking, in: allowing)
                let failing = exceptions.filter { earliest[(blocking.last[$0.key] ?? -1) + 1] <= $0.value }.map { $0.key }
                guard !failing.isEmpty else { continue }
                if let witness = witness(failing, allowing, blocking, &attempts) { return .violated(witness) }
                first = first ?? failing.first
                open.formUnion(failing)
            }
        }
        guard let first else { return .proved }
        return .unproved(
            "Exceptions that could not be compared: \(open.count.formatted()). First: \(RuleChecker.describe(first))"
        )
    }

    private static func earliestMatches(of blocking: Side, in allowing: Side) -> [Int] {
        var earliest = Array(repeating: Int.max, count: blocking.rules.count + 1)
        for index in blocking.rules.indices.reversed() {
            let rule = blocking.rules[index]
            earliest[index] = isBlock(rule)
                ? min(earliest[index + 1], allowing.last[rule] ?? -1)
                : earliest[index + 1]
        }
        return earliest
    }

    private static func witness(
        _ exceptions: [SafariRule], _ allowing: Side, _ blocking: Side, _ attempts: inout Int
    ) -> String? {
        var blocks: [String: [(rule: SafariRule, url: String)]] = [:]
        var order: [String] = []
        for rule in blocking.rules where isBlock(rule) {
            guard let address = RuleAddress(rule.trigger.urlFilter) else { continue }
            if blocks[address.host] == nil { order.append(address.host) }
            if blocks[address.host, default: []].count < maximumRulesPerHost {
                blocks[address.host, default: []].append((rule, address.url))
            }
        }
        var allowed: [String: [(rule: SafariRule, url: String)]] = [:]
        func confirm(_ exception: SafariRule, _ block: SafariRule, _ urls: [String]) -> String? {
            for url in urls {
                for request in requests(url, exception, block) {
                    guard attempts < maximumAttempts else { return nil }
                    guard decision([exception], request) == .ignore, decision([block], request) == .block else { continue }
                    attempts += 1
                    if decision(allowing.rules, request) == .ignore, decision(blocking.rules, request) == .block {
                        return "\(allowing.blocker.name) allows \(url) on \(request.pageDomain), "
                            + "but \(blocking.blocker.name) blocks it."
                    }
                }
            }
            return nil
        }
        for exception in exceptions where !isPageOnly(exception) {
            if let address = RuleAddress(exception.trigger.urlFilter) {
                allowed[address.host, default: []].append((exception, address.url))
                for host in parents(address.host) {
                    for block in blocks[host] ?? [] {
                        if let found = confirm(exception, block.rule, [address.url, block.url]) { return found }
                    }
                }
            } else if exception.trigger.urlFilter == ".*" {
                for block in order.prefix(maximumRulesPerHost).flatMap({ blocks[$0] ?? [] }) {
                    if let found = confirm(exception, block.rule, [block.url]) { return found }
                }
            }
            if attempts >= maximumAttempts { return nil }
        }
        guard !allowed.isEmpty else { return nil }
        for host in order {
            for parent in parents(host).dropFirst() {
                for exception in (allowed[parent] ?? []).prefix(maximumRulesPerHost) {
                    for block in blocks[host] ?? [] {
                        if let found = confirm(exception.rule, block.rule, [block.url]) { return found }
                    }
                }
            }
            if attempts >= maximumAttempts { return nil }
        }
        return nil
    }

    private static func requests(_ url: String, _ exception: SafariRule, _ block: SafariRule) -> [RuleRequest] {
        guard let host = URL(string: url)?.host() else { return [] }
        let triggers = [exception.trigger, block.trigger]
        let domains = triggers.flatMap { ($0.ifDomain ?? []).prefix(2) }
        let pages = domains.map { $0.hasPrefix("*") ? String($0.dropFirst()) : $0 } + ["example.com"]
        let names = Set(triggers.flatMap { $0.resourceType ?? [] }).sorted()
        let types = names.isEmpty ? ["script"] : names.compactMap(requestType)
        let method = triggers.compactMap(\.requestMethod).first ?? "get"
        return pages.flatMap { page -> [RuleRequest] in
            guard let load = loadType(host, page) else { return [] }
            return types.map {
                RuleRequest(url: url, pageDomain: page, resourceType: $0, loadType: load, method: method)
            }
        }
    }

    private static func requestType(_ name: String) -> String? {
        switch name {
        case "top-document": nil
        case "document": "child-document"
        case "raw": "fetch"
        case "other": "ping"
        default: name
        }
    }

    private static func loadType(_ host: String, _ page: String) -> String? {
        if HostSyntax.covers(host, page) || HostSyntax.covers(page, host) { return "first-party" }
        let isUnclear = host.split(separator: ".").suffix(2) == page.split(separator: ".").suffix(2)
        return isUnclear ? nil : "third-party"
    }

    private static func decision(_ rules: [SafariRule], _ request: RuleRequest) -> RuleDecision? {
        guard let host = URL(string: request.url)?.host() else { return nil }
        for rule in rules.reversed() where rule.action.type != "css-display-none" {
            if let address = RuleAddress(rule.trigger.urlFilter), !HostSyntax.covers(address.host.lowercased(), host) {
                continue
            }
            let decision = autoreleasepool { try? RuleMatcher([rule]).decision(for: request) }
            guard let decision else { return nil }
            if decision != .none { return decision }
        }
        return RuleDecision.none
    }

    private static func parents(_ host: String) -> [String] {
        var result = [host]
        var rest = host[...]
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            result.append(String(rest))
        }
        return result
    }

    private static func isIgnore(_ rule: SafariRule) -> Bool { rule.action.type == "ignore-previous-rules" }

    private static func isPageOnly(_ rule: SafariRule) -> Bool { rule.trigger.resourceType == ["document"] }

    private static func isBlock(_ rule: SafariRule) -> Bool {
        rule.action.type == "block" && !rule.trigger.urlFilter.hasPrefix("/zeroblocker-test/")
    }
}
