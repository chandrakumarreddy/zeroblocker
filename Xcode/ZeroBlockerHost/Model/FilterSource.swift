import Foundation

protocol DownloadableList: Identifiable, Sendable where ID == String {
    var download: URL { get }
}

struct FilterSource: DownloadableList {
    let id: String
    let name: String
    let homepage: URL
    let download: URL
    let license: String
    let subcategory: Subcategory
    let format: FilterFormat
    var region: String?
    var languages: [String] = []
}

enum InAppFormat: String, Codable, Sendable {
    case duckDuckGo
    case adblockDomains
}

struct InAppSource: DownloadableList {
    let id: String
    let name: String
    let homepage: URL
    let download: URL
    let license: String
    let format: InAppFormat
}

extension FilterSource {
    static let catalogue: [FilterSource] = ads + regionalAds + privacy + annoyances + adult

    static func regions(languages: Set<String>, country: String?) -> Set<String> {
        var languages = languages
        if let country, let local = Locale(identifier: Locale(identifier: "und_\(country)").language.maximalIdentifier)
            .language.languageCode?.identifier {
            languages.insert(local)
        }
        return Set(catalogue.filter { !languages.isDisjoint(with: $0.languages) }.compactMap(\.region))
    }

    private static let easyListLicense = "GPL-3.0-or-later or CC BY-SA 3.0"
    private static let assets = "https://ublockorigin.github.io/uAssets"
    private static let spyware = "https://raw.githubusercontent.com/AdguardTeam/AdguardFilters/master/SpywareFilter/sections"

    private init(
        _ id: String,
        _ name: String,
        _ subcategory: Subcategory,
        homepage: String,
        download: String,
        license: String,
        format: FilterFormat = .adblock,
        region: String? = nil,
        languages: [String] = []
    ) {
        self.init(
            id: id,
            name: name,
            homepage: URL(string: homepage)!,
            download: URL(string: download)!,
            license: license,
            subcategory: subcategory,
            format: format,
            region: region,
            languages: languages
        )
    }

    private static func adGuard(
        _ number: Int,
        _ id: String,
        _ name: String,
        _ subcategory: Subcategory,
        region: String? = nil,
        languages: [String] = []
    ) -> FilterSource {
        FilterSource(
            id, name, subcategory,
            homepage: "https://github.com/AdguardTeam/AdguardFilters",
            download: "https://filters.adtidy.org/extension/safari/filters/\(number)_optimized.txt",
            license: "GPL-3.0", region: region, languages: languages
        )
    }

    private static func adGuardAnalytics(_ id: String, _ name: String, file: String) -> FilterSource {
        FilterSource(
            id, name, .analytics,
            homepage: "https://github.com/AdguardTeam/AdguardFilters",
            download: "\(spyware)/\(file)",
            license: "GPL-3.0"
        )
    }

    private static func uBlock(_ id: String, _ name: String, _ subcategory: Subcategory, file: String) -> FilterSource {
        FilterSource(
            id, name, subcategory,
            homepage: "https://github.com/uBlockOrigin/uAssets",
            download: "\(assets)/filters/\(file)",
            license: "GPL-3.0"
        )
    }

    private static func easyListAnnoyance(
        _ id: String,
        _ name: String,
        _ subcategory: Subcategory,
        file: String
    ) -> FilterSource {
        FilterSource(
            id, name, subcategory,
            homepage: "https://easylist.to/",
            download: "\(assets)/thirdparties/\(file)",
            license: easyListLicense
        )
    }

    private static let ads: [FilterSource] = [
        adGuard(2, "adguard-base", "AdGuard Base", .genericAds),
        uBlock("ublock-filters", "uBlock filters", .genericAds, file: "filters.min.txt"),
        uBlock("ublock-quick-fixes", "uBlock quick fixes", .videoAds, file: "quick-fixes.min.txt"),
    ]

    private static let regionalAds: [FilterSource] = [
        FilterSource(
            "indianlist", "IndianList", .regionalAds,
            homepage: "https://github.com/mediumkreation/IndianList",
            download: "https://easylist-downloads.adblockplus.org/indianlist.txt",
            license: easyListLicense, region: "India and South Asia",
            languages: ["bn", "gu", "hi", "kn", "ml", "mr", "ne", "pa", "sat", "si", "ta", "te"]
        ),
        adGuard(1, "adguard-russian", "AdGuard Russian", .regionalAds, region: "Russia", languages: ["ru"]),
        adGuard(6, "adguard-german", "AdGuard German", .regionalAds, region: "Germany", languages: ["de"]),
        adGuard(7, "adguard-japanese", "AdGuard Japanese", .regionalAds, region: "Japan", languages: ["ja"]),
        adGuard(8, "adguard-dutch", "AdGuard Dutch", .regionalAds, region: "Netherlands", languages: ["nl"]),
        adGuard(
            9, "adguard-spanish-portuguese", "AdGuard Spanish/Portuguese", .regionalAds,
            region: "Spain, Portugal and Latin America", languages: ["es", "pt"]
        ),
        adGuard(13, "adguard-turkish", "AdGuard Turkish", .regionalAds, region: "Turkey", languages: ["tr"]),
        adGuard(16, "adguard-french", "AdGuard French", .regionalAds, region: "France", languages: ["fr"]),
        adGuard(23, "adguard-ukrainian", "AdGuard Ukrainian", .regionalAds, region: "Ukraine", languages: ["uk"]),
        adGuard(26, "adguard-italian", "AdGuard Italian", .regionalAds, region: "Italy", languages: ["it"]),
        adGuard(27, "adguard-polish", "AdGuard Polish", .regionalAds, region: "Poland", languages: ["pl"]),
        adGuard(224, "adguard-chinese", "AdGuard Chinese", .regionalAds, region: "China", languages: ["zh"]),
        FilterSource(
            "liste-ar", "Liste AR", .regionalAds,
            homepage: "https://github.com/easylist/listear",
            download: "https://easylist-downloads.adblockplus.org/Liste_AR.txt",
            license: "CC BY-SA 3.0", region: "Arabic-speaking countries", languages: ["ar"]
        ),
        FilterSource(
            "easylist-hebrew", "EasyList Hebrew", .regionalAds,
            homepage: "https://github.com/easylist/EasyListHebrew",
            download: "https://raw.githubusercontent.com/easylist/EasyListHebrew/master/EasyListHebrew.txt",
            license: easyListLicense, region: "Israel", languages: ["he"]
        ),
        FilterSource(
            "easylist-czech-slovak", "EasyList Czech and Slovak", .regionalAds,
            homepage: "https://github.com/tomasko126/easylistczechandslovak",
            download: "https://raw.githubusercontent.com/tomasko126/easylistczechandslovak/master/filters.txt",
            license: "CC BY-SA 4.0", region: "Czechia and Slovakia", languages: ["cs", "sk"]
        ),
        FilterSource(
            "abpindo", "ABPindo", .regionalAds,
            homepage: "https://github.com/ABPindo/indonesianadblockrules",
            download: "https://raw.githubusercontent.com/ABPindo/indonesianadblockrules/master/subscriptions/abpindo.txt",
            license: "GPL-3.0 or CC BY-SA 3.0", region: "Indonesia and Malaysia", languages: ["id", "ms"]
        ),
        FilterSource(
            "easylist-thailand", "EasyList Thailand", .regionalAds,
            homepage: "https://github.com/easylist-thailand/easylist-thailand",
            download: "https://raw.githubusercontent.com/easylist-thailand/easylist-thailand/master/subscription/easylist-thailand.txt",
            license: "Apache-2.0", region: "Thailand", languages: ["th"]
        ),
        FilterSource(
            "abpvn", "ABPVN", .regionalAds,
            homepage: "https://github.com/abpvn/abpvn",
            download: "https://raw.githubusercontent.com/abpvn/abpvn/master/filter/abpvn_adguard.txt",
            license: "GPL-3.0", region: "Vietnam", languages: ["vi"]
        ),
        FilterSource(
            "persian-blocker", "PersianBlocker", .regionalAds,
            homepage: "https://github.com/PersianBlocker/PersianBlocker",
            download: "https://raw.githubusercontent.com/PersianBlocker/PersianBlocker/main/PersianBlocker.txt",
            license: "AGPL-3.0", region: "Iran, Afghanistan and Tajikistan", languages: ["fa", "ps", "tg"]
        ),
        FilterSource(
            "filterslists-ko", "filterslists-KO", .regionalAds,
            homepage: "https://github.com/FilteringDev/filterslists-KO",
            download: "https://cdn.jsdelivr.net/npm/@filteringdev/filterslists-ko@latest/dist/filterslist-AdGuard-classic.txt",
            license: "GPL-3.0", region: "South Korea", languages: ["ko"]
        ),
    ]

    private static let privacy: [FilterSource] = [
        FilterSource(
            "easyprivacy", "EasyPrivacy", .trackers,
            homepage: "https://easylist.to/",
            download: "https://easylist.to/easylist/easyprivacy.txt",
            license: easyListLicense
        ),
        FilterSource(
            "duckduckgo-trackers", "DuckDuckGo Tracker Radar", .trackers,
            homepage: "https://github.com/duckduckgo/tracker-blocklists",
            download: "https://staticcdn.duckduckgo.com/trackerblocking/v6/current/extension-tds.json",
            license: "CC BY-NC-SA 4.0", format: .duckDuckGo
        ),
        FilterSource(
            "disconnect", "Disconnect Tracking Protection", .trackers,
            homepage: "https://github.com/disconnectme/disconnect-tracking-protection",
            download: "https://raw.githubusercontent.com/disconnectme/disconnect-tracking-protection/master/services.json",
            license: "CC BY-NC-SA 4.0", format: .disconnect
        ),
        FilterSource(
            "adguard-cname-ads", "AdGuard CNAME-cloaked ads", .cname,
            homepage: "https://github.com/AdguardTeam/cname-trackers",
            download: "https://raw.githubusercontent.com/AdguardTeam/cname-trackers/master/data/combined_disguised_ads.txt",
            license: "MIT"
        ),
        adGuardAnalytics("adguard-tracking-servers", "AdGuard tracking servers", file: "tracking_servers.txt"),
        adGuardAnalytics(
            "adguard-tracking-first-party", "AdGuard first-party tracking servers",
            file: "tracking_servers_firstparty.txt"
        ),
        adGuardAnalytics("adguard-tracking-urls", "AdGuard tracking URLs", file: "general_url.txt"),
        adGuardAnalytics("adguard-tracking-specific", "AdGuard site-specific tracking", file: "specific.txt"),
        adGuardAnalytics("adguard-tracking-allowlist", "AdGuard tracking exceptions", file: "allowlist.txt"),
        adGuard(4, "adguard-social", "AdGuard Social Media", .social),
        uBlock("ublock-privacy", "uBlock privacy", .fingerprinting, file: "privacy.min.txt"),
        FilterSource(
            "nocoin", "NoCoin", .cryptominers,
            homepage: "https://github.com/hoshsadiq/adblock-nocoin-list",
            download: "https://raw.githubusercontent.com/hoshsadiq/adblock-nocoin-list/master/nocoin.txt",
            license: "MIT"
        ),
        FilterSource(
            "ru-adlist-counters", "RU AdList Counters", .regionalTrackers,
            homepage: "https://github.com/easylist/ruadlist",
            download: "https://raw.githubusercontent.com/easylist/ruadlist/master/cntblock.txt",
            license: "CC BY 3.0", region: "Russia", languages: ["ru"]
        ),
    ]

    private static let annoyances: [FilterSource] = [
        adGuard(18, "adguard-cookies", "AdGuard Cookie Notices", .cookieNotices),
        adGuard(19, "adguard-popups", "AdGuard Popups", .overlays),
        adGuard(20, "adguard-app-banners", "AdGuard Mobile App Banners", .appBanners),
        easyListAnnoyance("easylist-chat", "EasyList Chat Widgets", .chatWidgets, file: "easylist-chat.txt"),
        easyListAnnoyance(
            "easylist-newsletters", "EasyList Newsletter Notices", .newsletters, file: "easylist-newsletters.txt"
        ),
        easyListAnnoyance(
            "easylist-notifications", "EasyList Notifications", .notifications, file: "easylist-notifications.txt"
        ),
        adGuard(21, "adguard-other-annoyances", "AdGuard Other Annoyances", .annoyances),
    ]

    private static let adult: [FilterSource] = [
        FilterSource(
            "oisd-nsfw-small", "OISD NSFW Small", .adult,
            homepage: "https://oisd.nl/",
            download: "https://nsfw-small.oisd.nl/",
            license: "GPL-3.0"
        ),
        FilterSource(
            "tiuxo-porn", "tiuxo porn hosts", .adult,
            homepage: "https://github.com/tiuxo/hosts",
            download: "https://raw.githubusercontent.com/tiuxo/hosts/master/porn",
            license: "CC BY 4.0", format: .hosts
        ),
    ]
}

extension InAppSource {
    static let defaultSource = InAppSource(
        id: "in-app-duckduckgo",
        name: "DuckDuckGo Tracker Radar",
        homepage: URL(string: "https://github.com/duckduckgo/tracker-blocklists")!,
        download: URL(string: "https://staticcdn.duckduckgo.com/trackerblocking/v6/current/ios-tds.json")!,
        license: "CC BY-NC-SA 4.0",
        format: .duckDuckGo
    )

    static let catalogue: [InAppSource] = [
        defaultSource,
        InAppSource(
            id: "in-app-adguard-dns",
            name: "AdGuard DNS filter",
            homepage: URL(string: "https://github.com/AdguardTeam/AdGuardSDNSFilter")!,
            download: URL(string: "https://adguardteam.github.io/AdGuardSDNSFilter/Filters/filter.txt")!,
            license: "GPL-3.0",
            format: .adblockDomains
        ),
        InAppSource(
            id: "in-app-hagezi-pro-mini",
            name: "HaGeZi Multi PRO mini",
            homepage: URL(string: "https://github.com/hagezi/dns-blocklists")!,
            download: URL(string: "https://cdn.jsdelivr.net/gh/hagezi/dns-blocklists@latest/adblock/pro.mini.txt")!,
            license: "GPL-3.0",
            format: .adblockDomains
        ),
        InAppSource(
            id: "in-app-oisd-small",
            name: "OISD small",
            homepage: URL(string: "https://oisd.nl")!,
            download: URL(string: "https://small.oisd.nl/")!,
            license: "GPL-3.0",
            format: .adblockDomains
        ),
    ]
}
