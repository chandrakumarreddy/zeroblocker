import WebKit
import XCTest

@MainActor
final class RuleBuilderTests: XCTestCase {
    func testBlockingAWebsiteAgainAlsoRemovesItsParentDomain() {
        var preferences = Preferences(whitelist: ["example.com", "other.example"])
        XCTAssertTrue(preferences.isWhitelisted("m.example.com"))
        XCTAssertFalse(preferences.isWhitelisted("notexample.com"))
        preferences.setWhitelisted(true, host: "m.example.com")
        XCTAssertEqual(preferences.whitelist, ["example.com", "other.example"])
        preferences.setWhitelisted(false, host: "m.example.com")
        XCTAssertEqual(preferences.whitelist, ["other.example"])
    }

    func testAllowingAdsKeepsTrackerRulesOnTheSite() {
        var preferences = Preferences()
        preferences.setWhitelisted(true, host: "example.com", keepsTrackers: true)
        XCTAssertTrue(preferences.allowsAds(on: "m.example.com"))
        XCTAssertFalse(preferences.isWhitelisted("example.com"))
        for blocker in ContentBlocker.allCases {
            XCTAssertEqual(preferences.whitelist(for: blocker), blocker == .ads ? ["example.com"] : [], blocker.name)
        }
        preferences.setWhitelisted(true, host: "example.com")
        XCTAssertEqual(preferences.whitelist(for: .privacyA), ["example.com"])
        XCTAssertNil(preferences.adsAllowed)
        preferences.setWhitelisted(true, host: "example.com", keepsTrackers: true)
        preferences.setWhitelisted(false, host: "example.com")
        XCTAssertFalse(preferences.allowsAds(on: "example.com"))
    }

    private var builder: RuleBuilder!
    private var everything = Preferences()

    override func setUp() async throws {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "starter", withExtension: "json"))
        builder = try RuleBuilder(starter: Data(contentsOf: url))
        everything.categories = Set(Category.allCases)
        everything.subcategories = Set(Subcategory.allCases)
    }

    func testTurningCustomRulesOffKeepsThemButLeavesThemOutOfTheRules() throws {
        var preferences = everything
        preferences.customRules = [CustomRule(value: "/custom-ad")]
        let on = builder.rules(for: .ads, in: preferences)
        preferences.usesCustomRules = false
        let off = builder.rules(for: .ads, in: preferences)
        XCTAssertEqual(on.count, off.count + 1)
        XCTAssertFalse(String(decoding: try RuleBuilder.encoded(off), as: UTF8.self).contains("custom-ad"))
        XCTAssertEqual(preferences.customRules.count, 1)
    }

    func testWebKitCompilesEveryBlocker() async throws {
        everything.customRules = [
            CustomRule(value: "example\\.com/ads", parameter: "id", resourceTypes: [.script, .popup]),
            CustomRule(kind: .hideElement, value: ".newsletter"),
            CustomRule(kind: .blockCookies, value: "example.com"),
        ]
        everything.whitelist = ["example.org"]
        for preferences in [everything, Preferences(isProtectionOn: false), Preferences(categories: [])] {
            for blocker in ContentBlocker.allCases {
                try await RuleVerifier.verify(builder.rules(for: blocker, in: preferences))
            }
        }
    }

    func testQuickWhitelistChangeMatchesAFullRebuild() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedStore(directory: directory, isShared: true)
        let writer = WhitelistWriter(directory: directory)
        for blocker in ContentBlocker.allCases {
            everything.whitelist = []
            try store.save(RuleBuilder.encoded(builder.rules(for: blocker, in: everything)), for: blocker)
            for whitelist in [["example.com"], ["example.com", "other.example"], ["other.example"], []] {
                XCTAssertEqual(writer.update(blocker, from: everything.whitelist, to: whitelist), .changed)
                everything.whitelist = whitelist
                XCTAssertEqual(
                    store.rules(for: blocker),
                    try RuleBuilder.encoded(builder.rules(for: blocker, in: everything))
                )
            }
        }
    }

    func testBlockingAWebsiteAgainRemovesRepeatedWhitelistRules() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = SharedStore(directory: directory, isShared: true)
        let writer = WhitelistWriter(directory: directory)
        everything.whitelist = ["example.com"]
        let rules = builder.rules(for: .ads, in: everything)
        try store.save(RuleBuilder.encoded(rules + [XCTUnwrap(rules.last)]), for: .ads)
        XCTAssertEqual(writer.update(.ads, from: ["example.com"], to: []), .changed)
        everything.whitelist = []
        XCTAssertEqual(
            store.rules(for: .ads),
            try RuleBuilder.encoded(builder.rules(for: .ads, in: everything))
        )
    }

    func testListsCannotBlockCaptchasOrCheckouts() throws {
        let needed = [
            "https://js.stripe.com/v3/", "https://m.stripe.network/inner.html", "https://m.stripe.com/6",
            "https://r.stripe.com/b", "https://checkout.stripe.com/c/pay/1", "https://js.hcaptcha.com/1/api.js",
            "https://newassets.hcaptcha.com/captcha/v1/1/static/hcaptcha.html",
            "https://www.recaptcha.net/recaptcha/api.js", "https://www.google.com/recaptcha/api2/anchor?k=1",
            "https://www.gstatic.com/recaptcha/releases/1/recaptcha__en.js",
            "https://challenges.cloudflare.com/turnstile/v0/api.js", "https://client-api.arkoselabs.com/v2/1/api.js",
            "https://static.geetest.com/v4/gt4.js", "https://geo.captcha-delivery.com/captcha/",
            "https://checkout.razorpay.com/v1/checkout.js", "https://www.paypal.com/sdk/js?client-id=1",
            "https://sdk.mercadopago.com/js/v2",
        ]
        let ordinary = [
            "https://ads.example/ad.js", "https://www.google.com/pagead/1p-user-list/1/",
            "https://www.gstatic.com/ads/a.js", "https://t.paypal.com/ts?v=1", "https://notstripe.com/a.js",
            "https://ads.example/?next=https://js.stripe.com/v3/",
        ]
        let list = [SafariRule(trigger: .init(urlFilter: ".*"), action: .init(type: "block"))]
        for blocker in ContentBlocker.allCases {
            let matcher = try RuleMatcher(builder.rules(for: blocker, in: everything, lists: list))
            for type in ["script", "document", "ping", "fetch"] {
                for url in needed {
                    XCTAssertEqual(matcher.decision(for: request(url, type)), .ignore, "\(blocker.name) \(type) \(url)")
                }
                for url in ordinary {
                    XCTAssertEqual(matcher.decision(for: request(url, type)), .block, "\(blocker.name) \(type) \(url)")
                }
            }
        }
    }

    func testACustomRuleCanStillBlockACheckout() throws {
        everything.customRules = [CustomRule(value: "js\\.stripe\\.com")]
        let matcher = try RuleMatcher(builder.rules(for: .ads, in: everything))
        XCTAssertEqual(matcher.decision(for: request("https://js.stripe.com/v3/", "script")), .block)
    }

    private func request(_ url: String, _ type: String) -> RuleRequest {
        RuleRequest(url: url, pageDomain: "shop.example", resourceType: type, loadType: "third-party")
    }

    func testVerifierRejectsAnInvalidPattern() async {
        do {
            try await RuleVerifier.verify([RuleBuilder.rule(for: CustomRule(value: "ads("))])
            XCTFail("Accepted an invalid pattern")
        } catch {}
    }

    func testPageLoadsFollowTheRules() async throws {
        let blocked = try await loaded(everything)
        XCTAssertEqual(blocked, ["other"])

        everything.subcategories.remove(.genericAds)
        let withoutGenericAds = try await loaded(everything)
        XCTAssertEqual(withoutGenericAds, ["ad", "other"])

        everything.subcategories.insert(.genericAds)
        everything.whitelist = ["example.com"]
        let whitelisted = try await loaded(everything)
        XCTAssertEqual(whitelisted, ["ad", "custom", "other"])

        everything.whitelist = []
        everything.categories = []
        let customOnly = try await loaded(everything)
        XCTAssertEqual(customOnly, ["ad", "other"])

        everything.isProtectionOn = false
        let off = try await loaded(everything)
        XCTAssertEqual(off, ["ad", "custom", "other"])
    }

    func testDomainNormalization() {
        XCTAssertEqual(Domain.normalized(" https://www.Example.com/path?q=1 "), "example.com")
        XCTAssertEqual(Domain.normalized("news.example.co.uk"), "news.example.co.uk")
        for input in ["", "example", "exa mple.com", "*.example.com", "-.com"] {
            XCTAssertNil(Domain.normalized(input), input)
        }
    }

    private func loaded(_ preferences: Preferences) async throws -> [String] {
        var preferences = preferences
        preferences.customRules = [CustomRule(value: "/custom-ad")]
        let json = String(
            decoding: try RuleBuilder.encoded(builder.rules(for: .ads, in: preferences)),
            as: UTF8.self
        )
        let list = try await WKContentRuleListStore.default()
            .compileContentRuleList(forIdentifier: "test", encodedContentRuleList: json)
        let configuration = WKWebViewConfiguration()
        configuration.userContentController.add(try XCTUnwrap(list))
        let images = ImageServer()
        for scheme in ["test"] { configuration.setURLSchemeHandler(images, forURLScheme: scheme) }
        let view = WKWebView(frame: .zero, configuration: configuration)
        let finished = expectation(description: "loaded")
        let delegate = LoadDelegate { finished.fulfill() }
        view.navigationDelegate = delegate
        view.loadHTMLString(
            """
            <img src="test://ad.doubleclick.net/ad"><img src="test://example.com/custom-ad">
            <img src="test://notdoubleclick.net/other">
            """,
            baseURL: URL(string: "test://shop.example.com/")
        )
        await fulfillment(of: [finished], timeout: 20)
        return images.names.sorted()
    }
}

private final class ImageServer: NSObject, WKURLSchemeHandler {
    var names: [String] = []

    func webView(_ webView: WKWebView, start task: any WKURLSchemeTask) {
        guard let url = task.request.url else { return }
        names.append(url.lastPathComponent == "custom-ad" ? "custom" : url.lastPathComponent)
        task.didReceive(URLResponse(url: url, mimeType: "image/png", expectedContentLength: 0, textEncodingName: nil))
        task.didFinish()
    }

    func webView(_ webView: WKWebView, stop task: any WKURLSchemeTask) {}
}

private final class LoadDelegate: NSObject, WKNavigationDelegate {
    private let finish: () -> Void

    init(finish: @escaping () -> Void) {
        self.finish = finish
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        finish()
    }
}
