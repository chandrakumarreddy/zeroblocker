import Foundation
import SafariServices

enum ContentBlocker: String, CaseIterable, Identifiable, Sendable {
    case ads
    case privacyA = "privacy-a"
    case privacyB = "privacy-b"
    case privacyC = "privacy-c"
    case annoyances
    case adult

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ads: "Ads"
        case .privacyA: "Trackers"
        case .privacyB: "Analytics and Social"
        case .privacyC: "Extra Trackers"
        case .annoyances: "Cookie Notices and Annoyances"
        case .adult: "Adult Sites"
        }
    }

    var category: Category {
        switch self {
        case .ads: .ads
        case .privacyA, .privacyB, .privacyC: .privacy
        case .annoyances: .annoyances
        case .adult: .adult
        }
    }

    var fileName: String { "\(rawValue).json" }

    var bundleIdentifier: String {
        "\((Bundle.main.bundleIdentifier ?? "").replacing(/\.web-extension$/, with: "")).\(rawValue)"
    }

    @MainActor
    func reloadInSafari() async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            SFContentBlockerManager.reloadContentBlocker(withIdentifier: bundleIdentifier) { @Sendable error in
                if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume()
                }
            }
        }
    }
}

enum Category: String, CaseIterable, Identifiable, Codable, Sendable {
    case ads
    case privacy
    case annoyances
    case adult

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ads: "Ads"
        case .privacy: "Privacy"
        case .annoyances: "Annoyances"
        case .adult: "Adult Content"
        }
    }

    var toggleTitle: String {
        self == .privacy ? "Block Trackers" : "Block \(name)"
    }

    var symbol: String {
        switch self {
        case .ads: "rectangle.slash"
        case .privacy: "eye.slash"
        case .annoyances: "bell.slash"
        case .adult: "hand.raised"
        }
    }

    var blockers: [ContentBlocker] { ContentBlocker.allCases.filter { $0.category == self } }
    var subcategories: [Subcategory] { Subcategory.allCases.filter { $0.blocker.category == self } }
}

enum Subcategory: String, CaseIterable, Identifiable, Codable, Sendable {
    case genericAds = "ads-generic"
    case videoAds = "ads-video"
    case popups = "ads-popups"
    case regionalAds = "ads-regional"
    case trackers
    case cname = "cname-cloaked"
    case analytics
    case social = "social-widgets"
    case fingerprinting
    case cryptominers
    case regionalTrackers = "regional-trackers"
    case firstParty = "first-party"
    case cookieNotices = "annoyances-cookies"
    case overlays = "annoyances-overlays"
    case appBanners = "annoyances-app-banners"
    case chatWidgets = "annoyances-chat"
    case newsletters = "annoyances-newsletters"
    case notifications = "annoyances-notifications"
    case annoyances
    case adult

    var id: String { rawValue }

    var name: String {
        switch self {
        case .genericAds: "Generic ads"
        case .videoAds: "Video ads"
        case .popups: "Pop-ups"
        case .regionalAds: "Regional ads"
        case .trackers: "Trackers"
        case .cname: "CNAME-cloaked"
        case .analytics: "Analytics"
        case .social: "Social widgets"
        case .fingerprinting: "Fingerprinting"
        case .cryptominers: "Cryptominers"
        case .regionalTrackers: "Regional"
        case .firstParty: "First-party"
        case .cookieNotices: "Cookie notices"
        case .overlays: "Page pop-ups"
        case .appBanners: "App banners"
        case .chatWidgets: "Chat widgets"
        case .newsletters: "Newsletter prompts"
        case .notifications: "Notification prompts"
        case .annoyances: "Other annoyances"
        case .adult: "Adult Content"
        }
    }

    var blocker: ContentBlocker {
        switch self {
        case .genericAds, .videoAds, .popups, .regionalAds: .ads
        case .trackers, .cryptominers, .regionalTrackers: .privacyA
        case .cname, .analytics, .social, .fingerprinting, .firstParty: .privacyB
        case .cookieNotices, .overlays, .appBanners, .chatWidgets, .newsletters, .notifications, .annoyances: .annoyances
        case .adult: .adult
        }
    }
}
