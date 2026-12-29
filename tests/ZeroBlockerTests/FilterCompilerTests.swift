import XCTest

@MainActor
final class FilterCompilerTests: XCTestCase {
    private func input(
        _ text: String, _ format: FilterFormat = .adblock, _ subcategory: Subcategory = .genericAds, id: String = "list"
    ) -> FilterInput {
        FilterInput(sourceID: id, subcategory: subcategory, format: format, data: Data(text.utf8))
    }

    private func compile(_ inputs: FilterInput..., frames: Bool = true) -> FilterCompilation {
        FilterCompiler(options: FilterOptions(supportsFrameURL: frames)).compile(inputs)
    }

    private func rules(_ compilation: FilterCompilation, _ blocker: ContentBlocker = .ads) -> [SafariRule] {
        FilterCompiler.split(compilation, subcategories: Set(Subcategory.allCases), maximumRules: 50_000)
            .rules[blocker] ?? []
    }

    private func matcher(_ text: String, _ format: FilterFormat = .adblock, frames: Bool = true) throws -> RuleMatcher {
        try RuleMatcher(rules(compile(input(text, format), frames: frames)))
    }

    private func request(
        _ url: String, on page: String = "page.test", _ type: String = "script", load: String = "third-party",
        method: String = "get"
    ) -> RuleRequest {
        RuleRequest(url: url, pageDomain: page, resourceType: type, loadType: load, method: method)
    }

    func testStreamedJSONMatchesTheSystemEncoder() throws {
        let text = String(String.UnicodeScalarView((0..<128).compactMap(Unicode.Scalar.init))) + "é/\u{2028}😀"
        let full = SafariRule(
            trigger: .init(
                urlFilter: text, isCaseSensitive: true, loadType: ["third-party"], resourceType: ["script", text],
                ifDomain: ["*a.test", "b.test"], unlessDomain: [], ifFrameURL: [text], unlessFrameURL: ["x"],
                requestMethod: "get"
            ),
            action: .init(type: "css-display-none", selector: text)
        )
        for rule in [full, SafariRule(trigger: .init(urlFilter: "x"), action: .init(type: "block"))] {
            XCTAssertEqual(Data("[".utf8) + Array(json: rule) + Data("]".utf8), try RuleBuilder.encoded([rule]))
        }
    }

    func testPatternAnchorsAndSeparators() throws {
        let matcher = try matcher("||ads.test/x^\n|https://start.test/\n/end.gif|\n/a/*/banner^\n||bücher.test/x")
        let blocked = [
            "https://ads.test/x", "https://sub.ads.test/x?y", "https://start.test/q", "https://b.test/end.gif",
            "https://b.test/a/1/banner", "https://b.test/a/1/2/banner/3", "https://xn--bcher-kva.test/x",
        ]
        let allowed = [
            "https://badads.test/x", "https://ads.test/xy", "https://b.test/?u=https://start.test/",
            "https://b.test/end.gif?1", "https://b.test/a/1/banners",
        ]
        for url in blocked { XCTAssertEqual(matcher.decision(for: request(url)), .block, url) }
        for url in allowed { XCTAssertEqual(matcher.decision(for: request(url)), .none, url) }
    }

    func testResourceTypesAndPartyLimitBlocking() throws {
        let matcher = try matcher("||one.test^$image,3p\n||two.test^$~script,1p\n||three.test^$xhr\n||four.test^$popup")
        XCTAssertEqual(matcher.decision(for: request("https://one.test/a", "image")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://one.test/a", "script")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://one.test/a", "image", load: "first-party")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://two.test/a", "font", load: "first-party")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://two.test/a", "script", load: "first-party")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://three.test/a", "fetch")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://three.test/a", "websocket")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://four.test/a", "popup")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://four.test/a", "top-document")), .none)
    }

    func testPathRulesNeverBlockOpeningAPage() throws {
        for frames in [false, true] {
            let matcher = try matcher("||site.test/ads\n/banner/", frames: frames)
            let page = request("https://site.test/ads", on: "site.test", "top-document", load: "first-party")
            XCTAssertEqual(matcher.decision(for: page), .none)
            XCTAssertEqual(matcher.decision(for: request("https://site.test/ads", "child-document")), .block)
        }
    }

    func testDomainOptionCombinesInclusionAndExclusion() throws {
        for frames in [false, true] {
            let matcher = try matcher("/ad.js$domain=a.test|~shop.a.test\n/b.js$domain=~c.test", frames: frames)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/ad.js", on: "a.test")), .block)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/ad.js", on: "www.a.test")), .block)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/ad.js", on: "shop.a.test")), .none)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/ad.js", on: "b.test")), .none)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/b.js", on: "b.test")), .block)
            XCTAssertEqual(matcher.decision(for: request("https://x.test/b.js", on: "sub.c.test")), .none)
        }
    }

    func testMethodRulesAreDroppedWhereSafariWouldWidenThem() throws {
        let modern = try matcher("||a.test^$method=post")
        XCTAssertEqual(modern.decision(for: request("https://a.test/", method: "post")), .block)
        XCTAssertEqual(modern.decision(for: request("https://a.test/")), .none)
        let older = compile(input("||a.test^$method=post"), frames: false)
        XCTAssertTrue(rules(older).isEmpty)
        XCTAssertEqual(older.droppedCounts["list"], 1)
    }

    func testImportantRuleBeatsExceptionAndExceptionBeatsRule() throws {
        let matcher = try matcher("@@||a.test/ok\n||a.test^\n||a.test/ok/never$important\n@@||b.test^$document\n/ad.js")
        XCTAssertEqual(matcher.decision(for: request("https://a.test/x")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://a.test/ok")), .ignore)
        XCTAssertEqual(matcher.decision(for: request("https://a.test/ok/never")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://x.test/ad.js", on: "b.test")), .ignore)
    }

    func testHidingExceptions() throws {
        let matcher = try matcher("""
        ##.generic
        ##.shared
        plain.test##.own
        generic.test##.own
        all.test##.own
        one.test#@#.shared
        @@||generic.test^$generichide
        @@||all.test^$elemhide
        """)
        func hidden(_ host: String) -> Set<String> {
            let page = request("https://\(host)/", on: host, "top-document", load: "first-party")
            return Set(matcher.hiddenSelectors(for: page).flatMap { $0.components(separatedBy: ", ") })
        }
        XCTAssertEqual(hidden("plain.test"), [".generic", ".shared", ".own"])
        XCTAssertEqual(hidden("one.test"), [".generic"])
        XCTAssertEqual(hidden("generic.test"), [".own"])
        XCTAssertEqual(hidden("all.test"), [])
    }

    func testUnsupportedSyntaxIsDroppedAndCounted() {
        let lines = [
            "||a.test^$removeparam=x", "||a.test^$csp=script-src", "/a|(b)/", "/x{2}/", "/(?=a)b/",
            "a.test##.x:has-text(y)", "a.test#?#.x", "a.test#$#.x { color: red }", "##.x:foo(", "##div[",
        ]
        let compilation = compile(input(lines.joined(separator: "\n")))
        XCTAssertEqual(rules(compilation), [])
        XCTAssertEqual(compilation.droppedCounts["list"], lines.count)
    }

    func testBadfilterDisablesTheMatchingRuleAcrossLists() throws {
        let compilation = compile(
            input("||a.test^$script,3p\n||b.test^", id: "one"), input("||a.test^$3p,script,badfilter", id: "two")
        )
        XCTAssertEqual(rules(compilation).map(\.trigger.urlFilter), [RuleBuilder.hostFilter("b.test")])
    }

    func testPreprocessorKeepsOnlySafariContentBlockerLines() {
        let compilation = compile(input("""
        !#if env_chromium
        ||one.test^
        !#else
        ||two.test^
        !#endif
        !#if (adguard && !ext_ublock)
        ||three.test^
        !#endif
        !+ NOT_PLATFORM(ext_safari, ios)
        ||four.test^
        ||five.test^
        """))
        XCTAssertEqual(
            rules(compilation).map(\.trigger.urlFilter),
            ["two.test", "three.test", "five.test"].map(RuleBuilder.hostFilter)
        )
    }

    func testScriptletsKeepArgumentsAndRespectExceptions() {
        let compilation = compile(input("""
        a.test,~b.a.test##+js(set, x.y, true)
        c.test,d.test#%#//scriptlet('log', 'one, two')
        d.test#@#+js(log, one\\, two)
        """))
        XCTAssertEqual(rules(compilation), [])
        XCTAssertEqual(compilation.scriptlets, [
            Scriptlet(
                name: "set", arguments: ["x.y", "true"], domains: ["a.test"], excludedDomains: ["b.a.test"],
                sourceID: "list"
            ),
            Scriptlet(
                name: "log", arguments: ["one, two"], domains: ["c.test"], excludedDomains: ["d.test"], sourceID: "list"
            ),
        ])
    }

    func testHostsFormatsMatchAdblockHostRules() {
        let compilation = compile(
            input("# note\n0.0.0.0 One.test two.test # tail\n127.0.0.1 localhost\n::1 ip6-localhost\nthree.test\r\n", .hosts, id: "hosts"),
            input("||two.test^\n||four.test^\n||bücher.test^", id: "adblock")
        )
        XCTAssertEqual(
            rules(compilation).map(\.trigger.urlFilter),
            ["one.test", "two.test", "three.test", "four.test", "xn--bcher-kva.test"].map(RuleBuilder.hostFilter)
        )
        XCTAssertEqual(compilation.ruleCounts, ["hosts": 3, "adblock": 2])
    }

    func testDuplicateBelongsToFirstSubcategory() {
        let compilation = compile(
            input("||a.test^", .adblock, .trackers, id: "one"), input("||a.test^\n||b.test^", .adblock, .social, id: "two")
        )
        XCTAssertEqual(compilation.rules[.trackers]?.count, 1)
        XCTAssertEqual(compilation.rules[.social]?.map(\.trigger.urlFilter), [RuleBuilder.hostFilter("b.test")])
        XCTAssertEqual(compilation.ruleCounts, ["one": 1, "two": 1])
    }

    func testDuckDuckGoRules() throws {
        let matcher = try matcher(#"""
        {"trackers": {
          "track.test": {"owner": {"name": "Owner"}, "default": "block", "rules": [
            {"rule": "track\\.test\\/ok\\.js", "action": "ignore"},
            {"rule": "track\\.test\\/lib\\.js", "exceptions": {"domains": ["shop.test"], "types": ["script"]}}]},
          "quiet.test": {"owner": {"name": "Other"}, "default": "ignore", "rules": [
            {"rule": "quiet\\.test\\/pixel", "options": {"types": ["image"]}}]}},
         "entities": {"Owner": {"domains": ["owner.test", "track.test"]}}, "domains": {}}
        """#, .duckDuckGo)
        XCTAssertEqual(matcher.decision(for: request("https://a.track.test/x.js")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://track.test/x.js", on: "www.owner.test")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://track.test/ok.js")), .ignore)
        XCTAssertEqual(matcher.decision(for: request("https://track.test/lib.js")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://track.test/lib.js", on: "shop.test")), .ignore)
        XCTAssertEqual(matcher.decision(for: request("https://quiet.test/a.js")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://quiet.test/pixel", "image")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://quiet.test/pixel")), .none)
    }

    func testDisconnectSkipsContentAndOwnSites() throws {
        let matcher = try matcher(#"""
        {"categories": {
          "Advertising": [{"Firm": {"https://www.firm.test/": ["ads.test", "firm.test"], "performance": "true"}}],
          "Content": [{"Media": {"https://media.test/": ["media.test"]}}]}}
        """#, .disconnect)
        XCTAssertEqual(matcher.decision(for: request("https://x.ads.test/a.js")), .block)
        XCTAssertEqual(matcher.decision(for: request("https://ads.test/a.js", on: "firm.test")), .none)
        XCTAssertEqual(matcher.decision(for: request("https://media.test/a.js")), .none)
    }

    func testPrivacyOverflowSpillsWithItsExceptions() throws {
        func hosts(_ prefix: String, _ count: Int) -> String {
            (0..<count).map { "||\(prefix)\($0).test^" }.joined(separator: "\n")
        }
        let compilation = compile(
            input(hosts("a", 12), .adblock, .trackers, id: "a"),
            input(hosts("b", 11) + "\n@@||a11.test/ok", .adblock, .social, id: "b")
        )
        let all = Set(Subcategory.allCases)
        let split = FilterCompiler.split(compilation, subcategories: all, maximumRules: 10)
        XCTAssertEqual(split.rules[.privacyA]?.count, 10)
        XCTAssertEqual(split.rules[.privacyB]?.count, 10)
        XCTAssertEqual(split.rules[.privacyC]?.count, 6)
        XCTAssertEqual(split.omitted, [:])
        for blocker in [ContentBlocker.privacyA, .privacyB, .privacyC] {
            XCTAssertEqual(split.rules[blocker]?.last?.action.type, "ignore-previous-rules")
        }
        let tight = FilterCompiler.split(compilation, subcategories: all, maximumRules: 7)
        XCTAssertEqual(tight.rules.values.map(\.count).max(), 7)
        XCTAssertEqual(tight.omitted, [.privacyC: 5])
        let partial = FilterCompiler.split(compilation, subcategories: [.social], maximumRules: 50)
        XCTAssertEqual(partial.rules[.privacyA] ?? [], [])
        XCTAssertEqual(partial.rules[.privacyB]?.count, 12)
    }

    func testExceptionsReachPrivacyBlockerWithoutListRules() {
        let compilation = compile(input("||b.test^\n@@||tracker.test/ok", .adblock, .social))
        let split = FilterCompiler.split(compilation, subcategories: [.trackers, .social], maximumRules: 50)
        XCTAssertEqual(split.rules[.privacyA]?.map(\.action.type), ["ignore-previous-rules"])
        XCTAssertEqual(split.rules[.privacyC] ?? [], [])
    }

    func testAdsOverLimitAreTruncatedBeforeExceptions() {
        let text = (0..<9).map { "||a\($0).test^" }.joined(separator: "\n") + "\n@@||a0.test/ok"
        let split = FilterCompiler.split(compile(input(text)), subcategories: [.genericAds], maximumRules: 6)
        XCTAssertEqual(split.rules[.ads]?.count, 6)
        XCTAssertEqual(split.rules[.ads]?.last?.action.type, "ignore-previous-rules")
        XCTAssertEqual(split.omitted, [.ads: 4])
    }

    func testWebKitAcceptsEverySyntax() async throws {
        let text = #"""
        ||ads.test^
        ||cdn.test^$script,third-party
        ||pix.test/track^$image,domain=a.test|~b.a.test|c.*
        ||*.wild.test/x+y(z)[q]{w}$media,font
        |https://start.test/x|
        /ad[0-9a-f_-]+\.(?:js)\d\w?$/$script,match-case
        /^https?:\/\/[^/]+\/[a-z.]*ad/$xhr,websocket,ping,other
        /é/path^$~image
        ||m.test^$method=post|get
        ||pop.test^$popup,document
        ||all.test^$all
        ||imp.test/x$important,domain=~a.test
        @@||ads.test/ok$script,domain=a.test
        @@||page.test^$document
        @@||nohide.test^$elemhide
        @@||nogen.test^$generichide
        ##.generic
        ##div[id^="ad-"] > a:not(.x):nth-child(2n+1)
        a.test,~b.a.test##.spec:has(> .ad)
        bücher.test##.ünicode
        """#
        for frames in [false, true] {
            let compiled = rules(compile(input(text), frames: frames))
            XCTAssertGreaterThan(compiled.count, 15)
            try await RuleVerifier.verify(compiled)
        }
    }

    func testCompiledRulesAgreeWithNaiveMatcher() throws {
        for frames in [false, true] {
            var generator = SeededGenerator(state: 20_260_101)
            for _ in 0..<150 {
                let filters = (0..<8).map { _ in NaiveFilter.random(using: &generator) }
                let text = filters.map(\.text).joined(separator: "\n")
                let matcher = try matcher(text, frames: frames)
                for _ in 0..<60 {
                    let request = NaiveFilter.randomRequest(using: &generator)
                    if !frames, request.resourceType == "child-document" { continue }
                    let matching = filters.filter { $0.matches(request) }
                    let expected = matching.contains { !$0.isException } && !matching.contains { $0.isException }
                    XCTAssertEqual(
                        matcher.decision(for: request) == .block, expected, "\(request)\n\(text)\nframes \(frames)"
                    )
                }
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

private struct NaiveFilter {
    static let hosts = ["ads.test", "cdn.ads.test", "bads.test", "x.test"]
    static let pages = ["site.test", "www.site.test", "sub.site.test", "x.test", "mysite.test"]
    static let paths = ["/", "/ad", "/ad/", "/ads.js", "/x/ad?b=1", "/ad.gif", "/a/b/ad-1", "/AD_x"]
    static let bodies = ["/ad^", "/ad", "ad.gif", "/a/*/ad", "^ad^", "ads.js", "?b=", "ad*1"]
    static let types = [
        "script": "script", "image": "image", "font": "font", "xmlhttprequest": "fetch",
        "websocket": "websocket", "subdocument": "child-document",
    ]

    var isException = false
    var pattern = ""
    var names: [String] = []
    var isNegated = false
    var party: String?
    var included: [String] = []
    var excluded: [String] = []

    static func random(using generator: inout SeededGenerator) -> NaiveFilter {
        var filter = NaiveFilter()
        filter.isException = Int.random(in: 0..<4, using: &generator) == 0
        let body = bodies.randomElement(using: &generator)!
        switch Int.random(in: 0..<5, using: &generator) {
        case 0: filter.pattern = "||\(hosts.randomElement(using: &generator)!)^"
        case 1: filter.pattern = "||\(hosts.randomElement(using: &generator)!)/ad"
        case 2: filter.pattern = "|https://\(hosts.randomElement(using: &generator)!)/"
        case 3: filter.pattern = "\(body)|"
        default: filter.pattern = body
        }
        if Bool.random(using: &generator) {
            filter.names = Array(types.keys.sorted().shuffled(using: &generator).prefix(2))
            filter.isNegated = Bool.random(using: &generator)
        }
        filter.party = [nil, nil, "third-party", "first-party"].randomElement(using: &generator)!
        switch Int.random(in: 0..<5, using: &generator) {
        case 0: filter.included = ["site.test"]
        case 1: filter.excluded = ["site.test"]
        case 2:
            filter.included = ["site.test", "x.test"]
            filter.excluded = ["sub.site.test"]
        default: break
        }
        return filter
    }

    static func randomRequest(using generator: inout SeededGenerator) -> RuleRequest {
        let page = pages.randomElement(using: &generator)!
        let types = types.values.sorted() + ["top-document"]
        let type = types.randomElement(using: &generator)!
        return RuleRequest(
            url: "https://\(hosts.randomElement(using: &generator)!)\(paths.randomElement(using: &generator)!)",
            pageDomain: page, resourceType: type,
            loadType: type == "top-document" || Bool.random(using: &generator) ? "first-party" : "third-party"
        )
    }

    var text: String {
        var options = names.map { (isNegated ? "~" : "") + $0 }
        if let party { options.append(party) }
        let domains = included + excluded.map { "~\($0)" }
        if !domains.isEmpty { options.append("domain=\(domains.joined(separator: "|"))") }
        return (isException ? "@@" : "") + pattern + (options.isEmpty ? "" : "$\(options.joined(separator: ","))")
    }

    func matches(_ request: RuleRequest) -> Bool {
        let isWholeHost = pattern.hasPrefix("||") && pattern.hasSuffix("^") && !text.contains("$")
        if request.resourceType == "top-document", !isWholeHost { return false }
        if !names.isEmpty {
            let isListed = names.contains { Self.types[$0] == request.resourceType }
            if isListed == isNegated { return false }
        }
        if let party, party != request.loadType { return false }
        func isOn(_ domain: String) -> Bool {
            request.pageDomain == domain || request.pageDomain.hasSuffix(".\(domain)")
        }
        if !included.isEmpty, !included.contains(where: isOn) { return false }
        if excluded.contains(where: isOn) { return false }
        return matchesPattern(Array(request.url.lowercased()))
    }

    private func matchesPattern(_ url: [Character]) -> Bool {
        var body = Array(pattern)
        let isEnd = body.last == "|"
        if isEnd { body.removeLast() }
        var starts = Array(0...url.count)
        if body.starts(with: "||") {
            body.removeFirst(2)
            let host = 8..<url[8...].firstIndex(of: "/")!
            starts = host.filter { $0 == 8 || url[$0 - 1] == "." }
        } else if body.first == "|" {
            body.removeFirst()
            starts = [0]
        }
        return starts.contains { Self.match(body[...], url[$0...], isEnd: isEnd) }
    }

    private static func match(_ body: ArraySlice<Character>, _ url: ArraySlice<Character>, isEnd: Bool) -> Bool {
        guard let first = body.first else { return !isEnd || url.isEmpty }
        let rest = body.dropFirst()
        if first == "*" { return (url.startIndex...url.endIndex).contains { match(rest, url[$0...], isEnd: isEnd) } }
        guard let character = url.first else { return first == "^" && rest.isEmpty }
        if first == "^" {
            let isSeparator = !character.isLetter && !character.isNumber && !"_.%-".contains(character)
            return isSeparator && match(rest, url.dropFirst(), isEnd: isEnd)
        }
        return first == character && match(rest, url.dropFirst(), isEnd: isEnd)
    }
}

private func decoded(_ entries: [RuleEntry], in data: Data) -> [SafariRule] {
    data.withUnsafeBytes { bytes in
        entries.map { try! JSONDecoder().decode(SafariRule.self, from: Data(bytes[$0.range])) }
    }
}

extension FilterCompilation {
    var rules: [Subcategory: [SafariRule]] { lists.mapValues { decoded($0, in: data) } }
    var exceptions: [Subcategory: [SafariRule]] { exceptionLists.mapValues { decoded($0, in: data) } }
}

extension FilterSplit {
    var rules: [ContentBlocker: [SafariRule]] { lists.mapValues { decoded($0, in: data) } }
}

struct RuleFiles: Sendable {
    var files: [ContentBlocker: Data] = [:]
    var counts: [ContentBlocker: Int] = [:]
}

extension FilterLibrary {
    func files(for preferences: Preferences) throws -> RuleFiles {
        let split = FilterCompiler.split(
            try compilation(), subcategories: preferences.activeSubcategories,
            maximumRules: Self.maximumRules - RuleBuilder.reservedRules
        )
        var result = RuleFiles()
        for blocker in ContentBlocker.allCases {
            let rules = builder.rules(for: blocker, in: preferences, lists: split.rules[blocker] ?? [])
            result.files[blocker] = try RuleBuilder.encoded(rules)
            result.counts[blocker] = rules.count
        }
        return result
    }
}
