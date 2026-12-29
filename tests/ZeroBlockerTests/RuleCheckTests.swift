import XCTest

final class RuleCheckTests: XCTestCase {
    private func block(_ host: String) -> SafariRule {
        SafariRule(trigger: .init(urlFilter: RuleBuilder.hostFilter(host)), action: .init(type: "block"))
    }

    private func ignore(_ urlFilter: String, on domains: [String]? = nil) -> SafariRule {
        SafariRule(
            trigger: .init(urlFilter: urlFilter, ifDomain: domains), action: .init(type: "ignore-previous-rules")
        )
    }

    private func allow(_ host: String) -> SafariRule { ignore(RuleBuilder.hostFilter(host)) }

    private func exceptions(_ first: [SafariRule], _ second: [SafariRule]) -> RuleCheck.Outcome {
        ExceptionCheck.outcome([(.privacyA, first), (.privacyB, second)])
    }

    private func assertViolated(
        _ outcome: RuleCheck.Outcome, naming text: String, file: StaticString = #filePath, line: UInt = #line
    ) {
        guard case let .violated(witness) = outcome else {
            return XCTFail("\(outcome)", file: file, line: line)
        }
        XCTAssertTrue(witness.contains(text), witness, file: file, line: line)
    }

    func testCompiledPrivacyListsAreProved() async throws {
        let lists = [
            FilterInput(
                sourceID: "a", subcategory: .trackers, format: .adblock,
                data: Data("||one.test^\n@@||two.test/ok.js\n@@/safe[0-9]/$script\n##.generic\n@@||page.test^$generichide".utf8)
            ),
            FilterInput(
                sourceID: "b", subcategory: .cname, format: .adblock,
                data: Data("||two.test^\n||three.test^$important\n@@||three.test^\n@@||four.test^$document".utf8)
            ),
        ]
        let split = FilterCompiler.split(
            FilterCompiler().compile(lists), subcategories: Set(Subcategory.allCases), maximumRules: 1_000
        )
        let builder = try RuleBuilder(starter: Data("{}".utf8))
        let preferences = Preferences(whitelist: ["example.org"])
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedStore(directory: directory, isShared: true)
        for blocker in Category.privacy.blockers {
            let rules = builder.rules(for: blocker, in: preferences, lists: split.rules[blocker] ?? [])
            try store.save(RuleBuilder.encoded(rules), for: blocker)
        }
        let report = await RuleChecker.check(.privacy, in: store, whitelist: preferences.whitelist)
        XCTAssertEqual(report.verdict, .proved, "\(report.checks)")
        XCTAssertEqual(report.checks.count, 5)
    }

    func testMissingFilesAreNotProved() async {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let store = SharedStore(directory: directory, isShared: true)
        let report = await RuleChecker.check(.ads, in: store, whitelist: [])
        XCTAssertEqual(report.verdict, .unproved)
    }

    func testExceptionMissingFromAnotherBlockerIsViolated() {
        assertViolated(exceptions([allow("ads.test")], [block("ads.test")]), naming: "https://ads.test/")
        assertViolated(exceptions([allow("ads.test")], [block("cdn.ads.test")]), naming: "https://cdn.ads.test/")
        assertViolated(exceptions([allow("cdn.ads.test")], [block("ads.test")]), naming: "https://cdn.ads.test/")
        assertViolated(exceptions([ignore(".*", on: ["*page.test"])], [block("ads.test")]), naming: "page.test")
        assertViolated(
            exceptions([ignore("\(HostSyntax.anchor)ads\\.test/ok\\.js")], [block("ads.test")]),
            naming: "https://ads.test/ok.js"
        )
    }

    func testExceptionPlacedBeforeTheBlockIsViolated() {
        assertViolated(
            exceptions([block("ads.test"), allow("ads.test")], [allow("ads.test"), block("ads.test")]),
            naming: "Analytics and Social blocks it"
        )
    }

    func testSharedExceptionsAndLaterSharedBlocksAreProved() {
        let ending = [allow("ads.test"), ignore("/safe[0-9]/"), block("ads.test")]
        XCTAssertEqual(exceptions([block("one.test")] + ending, [block("ads.test")] + ending), .proved)
    }

    func testExceptionsWithoutAWitnessAreNotCalledProvedOrViolated() {
        for outcome in [
            exceptions([ignore("/safe[0-9]/")], [block("ads.test")]),
            exceptions([allow("other.test")], [block("ads.test")]),
        ] {
            guard case .unproved = outcome else { return XCTFail("\(outcome)") }
        }
    }

    func testWhitelistMustBeLastAndComplete() {
        let whitelist = ignore(".*", on: ["*a.test", "*b.test"])
        let hosts = ["a.test", "b.test"]
        XCTAssertEqual(RuleChecker.whitelist(hosts, [(.ads, [block("ads.test"), whitelist])]), .proved)
        assertViolated(RuleChecker.whitelist(hosts, [(.ads, [whitelist, block("ads.test")])]), naming: "ads\\.test")
        assertViolated(RuleChecker.whitelist(hosts + ["c.test"], [(.ads, [whitelist])]), naming: "c.test")
    }

    func testRuleLimit() {
        let rules = Array(repeating: block("ads.test"), count: 150_001)
        XCTAssertEqual(RuleChecker.limit([(.ads, Array(rules.dropLast()))]), .proved)
        assertViolated(RuleChecker.limit([(.ads, rules)]), naming: "Ads")
    }

    func testHostRulesThatCannotMatchTheirHostAreViolated() {
        XCTAssertEqual(RuleChecker.hosts([(.privacyB, [block("a_b.xn--bcher-kva.test")])]), .proved)
        for host in ["two..dots.test", "bad host.test", "bücher.test"] {
            assertViolated(RuleChecker.hosts([(.privacyB, [block("good.test"), block(host)])]), naming: host)
        }
    }

    func testRuleRejectedByWebKitIsNamed() async {
        let bad = SafariRule(trigger: .init(urlFilter: "broken("), action: .init(type: "block"))
        let rules = (0..<20).map { block("host\($0).test") }
        assertViolated(await RuleChecker.safari([(.ads, rules + [bad] + rules)]), naming: "broken(")
        let accepted = await RuleChecker.safari([(.ads, rules)])
        XCTAssertEqual(accepted, .proved)
    }

    func testLargeRuleSetsAreCompared() {
        let ending = (0..<5_000).map { allow("ok\($0).test") }
        let first = (0..<50_000).map { block("a\($0).test") } + ending
        let second = (0..<50_000).map { block("b\($0).test") } + ending
        XCTAssertEqual(exceptions(first, second), .proved)
        assertViolated(exceptions(first + [allow("b49999.test")], second), naming: "https://b49999.test/")
    }

    func testMatcherAgreesWithAReferenceOnRandomRules() throws {
        var random = SeededGenerator(state: 20_261_229)
        for round in 0..<400 {
            let samples = (0..<Int.random(in: 1...8, using: &random)).map { _ in SampleRule(using: &random) }
            let matcher = try RuleMatcher(samples.map(\.safariRule))
            for _ in 0..<25 {
                let request = SampleRequest(using: &random)
                var expected = RuleDecision.none
                for sample in samples where sample.matches(request) { expected = sample.isException ? .ignore : .block }
                XCTAssertEqual(
                    matcher.decision(for: request.ruleRequest), expected, "round \(round) \(samples) \(request)"
                )
            }
        }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}

private let sampleHosts = ["a.test", "b.a.test", "c.b.a.test", "ba.test", "a.test.example", "d.test"]
private let samplePaths = ["/", "/x.js", "/xAjs", "/X.js", "/ads/x.js", "/q?u=https://a.test/x.js"]
private let sampleTypes = ["script", "image", "font"]

private struct SampleRequest {
    var host: String
    var port: String
    var path: String
    var page: String
    var type: String
    var isThirdParty: Bool

    init(using random: inout SeededGenerator) {
        host = sampleHosts.randomElement(using: &random)!
        port = ["", ":8080"].randomElement(using: &random)!
        path = samplePaths.randomElement(using: &random)!
        page = sampleHosts.randomElement(using: &random)!
        type = sampleTypes.randomElement(using: &random)!
        isThirdParty = Bool.random(using: &random)
    }

    var url: String { "https://\(host)\(port)\(path)" }

    var ruleRequest: RuleRequest {
        RuleRequest(
            url: url, pageDomain: page, resourceType: type, loadType: isThirdParty ? "third-party" : "first-party"
        )
    }
}

private struct SampleRule {
    enum Target {
        case host(String)
        case text(String, isCaseSensitive: Bool)
    }

    enum Pages {
        case all
        case only([String])
        case except([String])
    }

    var target: Target
    var pages: Pages
    var types: Set<String>
    var isThirdParty: Bool?
    var isException: Bool

    init(using random: inout SeededGenerator) {
        target = Bool.random(using: &random)
            ? .host(sampleHosts.randomElement(using: &random)!)
            : .text(["/x.js", "/ads/", ".js", "?u="].randomElement(using: &random)!, isCaseSensitive: .random(using: &random))
        let domains = (0..<2).map { _ in sampleHosts.randomElement(using: &random)! }
        pages = [Pages.all, .only(domains), .except(domains)].randomElement(using: &random)!
        types = Set(sampleTypes.filter { _ in Int.random(in: 0..<3, using: &random) == 0 })
        isThirdParty = Bool.random(using: &random) ? nil : Bool.random(using: &random)
        isException = Int.random(in: 0..<3, using: &random) == 0
    }

    var safariRule: SafariRule {
        var trigger: SafariRule.Trigger
        switch target {
        case let .host(host):
            trigger = .init(urlFilter: RuleBuilder.hostFilter(host))
        case let .text(text, isCaseSensitive):
            trigger = .init(urlFilter: RuleBuilder.escaped(text), isCaseSensitive: isCaseSensitive ? true : nil)
        }
        switch pages {
        case .all: break
        case let .only(domains): trigger.ifDomain = domains.map { "*\($0)" }
        case let .except(domains): trigger.unlessDomain = domains.map { "*\($0)" }
        }
        trigger.resourceType = types.isEmpty ? nil : types.sorted()
        trigger.loadType = isThirdParty.map { [$0 ? "third-party" : "first-party"] }
        return SafariRule(trigger: trigger, action: .init(type: isException ? "ignore-previous-rules" : "block"))
    }

    func matches(_ request: SampleRequest) -> Bool {
        if !types.isEmpty, !types.contains(request.type) { return false }
        if let isThirdParty, isThirdParty != request.isThirdParty { return false }
        switch pages {
        case .all: break
        case let .only(domains): if !domains.contains(where: { within(request.page, $0) }) { return false }
        case let .except(domains): if domains.contains(where: { within(request.page, $0) }) { return false }
        }
        switch target {
        case let .host(host): return within(request.host, host)
        case let .text(text, isCaseSensitive):
            return isCaseSensitive
                ? request.url.contains(text)
                : request.url.lowercased().contains(text.lowercased())
        }
    }

    private func within(_ host: String, _ parent: String) -> Bool {
        host.split(separator: ".").reversed().starts(with: parent.split(separator: ".").reversed())
    }
}
