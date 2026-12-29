import Foundation

enum HostMatch {
    static func patterns(for host: String) -> Set<String> {
        let labels = host.split(separator: ".")
        return labels.indices.reduce(into: []) { patterns, start in
            patterns.insert(labels[start...].joined(separator: "."))
            for count in 1 ... 2 where start < labels.count - count {
                patterns.insert(labels[start ..< labels.count - count].joined(separator: ".") + ".*")
            }
        }
    }
}

enum ExtensionReply: Sendable {
    case page(isActive: Bool, allowsAds: Bool, revision: String, scriptlets: [Scriptlet])
    case settings(
        isProtectionOn: Bool, whitelist: [String], adsAllowed: [String],
        blocksYouTubeAds: Bool, blocksXAds: Bool, revision: String
    )
    case site(host: String, isProtectionOn: Bool, isWhitelisted: Bool, keepsTrackers: Bool)
    case matches([BlockedRequestMatcher.Match])
    case done

    var message: [String: Any] {
        switch self {
        case let .page(isActive, allowsAds, revision, scriptlets):
            [
                "isActive": isActive,
                "allowsAds": allowsAds,
                "revision": revision,
                "scriptlets": scriptlets.map {
                    [
                        "name": $0.name,
                        "arguments": $0.arguments,
                        "domains": $0.domains,
                        "excludedDomains": $0.excludedDomains,
                        "sourceID": $0.sourceID,
                    ] as [String: Any]
                },
            ]
        case let .settings(isProtectionOn, whitelist, adsAllowed, blocksYouTubeAds, blocksXAds, revision):
            [
                "isProtectionOn": isProtectionOn,
                "whitelist": whitelist,
                "adsAllowed": adsAllowed,
                "blocksYouTubeAds": blocksYouTubeAds,
                "blocksXAds": blocksXAds,
                "revision": revision,
            ]
        case let .site(host, isProtectionOn, isWhitelisted, keepsTrackers):
            [
                "host": host,
                "isProtectionOn": isProtectionOn,
                "isWhitelisted": isWhitelisted,
                "keepsTrackers": keepsTrackers,
            ]
        case let .matches(matches):
            ["matches": matches.map { ["url": $0.url, "host": $0.host, "category": $0.category] }]
        case .done:
            [:]
        }
    }
}

actor ExtensionService {
    struct WhitelistChange: Equatable, Sendable {
        var changedBlockers: [ContentBlocker]
        var isComplete: Bool
    }

    static let shared = ExtensionService(store: SharedStore())

    private static let adSourceIDs = Set(
        FilterSource.catalogue.filter { $0.subcategory.blocker.category == .ads }.map(\.id)
    )

    private let store: SharedStore
    private var scriptlets: [Scriptlet] = []
    private var scriptletsRevision = ""

    init(store: SharedStore) {
        self.store = store
    }

    func reply(to request: ExtensionRequest) throws -> ExtensionReply {
        switch request {
        case let .page(host, topHost):
            let preferences = try store.loadPreferences()
            let isActive = preferences.isProtectionOn && !preferences.isWhitelisted(topHost)
            let allowsAds = preferences.allowsAds(on: topHost)
            var scriptlets = isActive ? scriptlets(for: host, adding: preferences.trustedScriptlets) : []
            if allowsAds { scriptlets.removeAll { Self.adSourceIDs.contains($0.sourceID) } }
            return .page(
                isActive: isActive,
                allowsAds: allowsAds,
                revision: revision,
                scriptlets: scriptlets
            )
        case .settings:
            let preferences = try store.loadPreferences()
            return .settings(
                isProtectionOn: preferences.isProtectionOn,
                whitelist: preferences.whitelist,
                adsAllowed: preferences.adsAllowed ?? [],
                blocksYouTubeAds: preferences.categories.contains(.ads) && preferences.blocksYouTubeAds,
                blocksXAds: preferences.categories.contains(.ads) && preferences.blocksXAds,
                revision: revision
            )
        case let .site(host):
            let preferences = try store.loadPreferences()
            return .site(
                host: host,
                isProtectionOn: preferences.isProtectionOn,
                isWhitelisted: preferences.allowsAds(on: host),
                keepsTrackers: preferences.allowsAds(on: host) && !preferences.isWhitelisted(host)
            )
        case let .match(topHost, urls):
            let preferences = try store.loadPreferences()
            guard preferences.isProtectionOn, !preferences.isWhitelisted(topHost) else { return .matches([]) }
            let matches = BlockedRequestMatcher(directory: store.directory).matches(for: urls, topHost: topHost)
            let allowsAds = preferences.allowsAds(on: topHost)
            return .matches(matches.filter { !allowsAds || $0.category != Category.ads.rawValue })
        case let .log(items):
            try ScriptletLog(directory: store.directory).append(items)
            return .done
        case .version, .openApp, .setWhitelisted:
            return .done
        }
    }

    func setWhitelisted(_ isWhitelisted: Bool, host: String, keepsTrackers: Bool) throws -> WhitelistChange {
        var preferences = try store.loadPreferences()
        let old = preferences
        preferences.setWhitelisted(isWhitelisted, host: host, keepsTrackers: keepsTrackers)
        guard preferences != old else { return WhitelistChange(changedBlockers: [], isComplete: true) }
        try store.save(preferences)
        guard preferences.isProtectionOn else {
            return WhitelistChange(changedBlockers: [], isComplete: true)
        }
        let writer = WhitelistWriter(directory: store.directory)
        let results = ContentBlocker.allCases.compactMap { blocker -> (ContentBlocker, WhitelistWriter.Result)? in
            let lists = (old: old.whitelist(for: blocker), new: preferences.whitelist(for: blocker))
            return lists.old == lists.new ? nil : (blocker, writer.update(blocker, from: lists.old, to: lists.new))
        }
        return WhitelistChange(
            changedBlockers: results.filter { $0.1 == .changed }.map(\.0),
            isComplete: !results.contains { $0.1 == .failed }
        )
    }

    private var scriptletsURL: URL { store.directory.appendingPathComponent("scriptlets.json") }

    private var revision: String {
        "\(modificationDate("preferences.json"))-\(modificationDate("scriptlets.json"))"
    }

    private func modificationDate(_ name: String) -> TimeInterval {
        let path = store.directory.appendingPathComponent(name).path
        let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        return date?.timeIntervalSince1970 ?? 0
    }

    private func scriptlets(for host: String, adding trusted: [Scriptlet]) -> [Scriptlet] {
        let current = "\(modificationDate("scriptlets.json"))"
        if current != scriptletsRevision {
            let data = (try? Data(contentsOf: scriptletsURL)) ?? Data("[]".utf8)
            scriptlets = (try? JSONDecoder().decode([Scriptlet].self, from: data)) ?? []
            scriptletsRevision = current
        }
        let patterns = HostMatch.patterns(for: host)
        return (scriptlets + trusted).filter { $0.domains.isEmpty || $0.domains.contains(where: patterns.contains) }
    }
}
