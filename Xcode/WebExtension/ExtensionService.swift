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

struct ScriptletFile: Sendable {
    let url: URL

    func scriptlets(for patterns: Set<String>) -> [Scriptlet] {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return [] }
        let hashes = patterns.map { $0.utf8.reduce(Self.seed, Self.combine) }
        let mask = hashes.reduce(0) { $0 | Self.bit($1) }
        let decoder = JSONDecoder()
        return data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return [] }
            var found: [Scriptlet] = []
            var start = 0
            while start < bytes.count {
                let newline = memchr(base + start, 0x0A, bytes.count - start)
                let end = newline.map { base.distance(to: UnsafeRawPointer($0)) } ?? bytes.count
                if let json = Self.match(in: bytes, from: start, to: end, hashes: hashes, mask: mask) {
                    let line = Data(bytes: base + json, count: end - json)
                    if let scriptlet = try? decoder.decode(Scriptlet.self, from: line) { found.append(scriptlet) }
                }
                start = end + 1
            }
            return found
        }
    }

    private static func match(
        in bytes: UnsafeRawBufferPointer, from start: Int, to end: Int, hashes: [UInt64], mask: UInt64
    ) -> Int? {
        var isMatch = start < end && bytes[start] == 0x09
        var hash = seed
        for index in start ..< end {
            let byte = bytes[index]
            guard byte == 0x09 || byte == 0x2C else {
                hash = combine(hash, byte)
                continue
            }
            isMatch = isMatch || (mask & bit(hash) != 0 && hashes.contains(hash))
            if byte == 0x09 { return isMatch ? index + 1 : nil }
            hash = seed
        }
        return nil
    }

    private static let seed: UInt64 = 0xCBF2_9CE4_8422_2325

    private static func bit(_ hash: UInt64) -> UInt64 { 1 << (hash & 63) }

    private static func combine(_ hash: UInt64, _ byte: UInt8) -> UInt64 {
        (hash ^ UInt64(byte)) &* 0x100_0000_01B3
    }
}

enum ExtensionReply: Sendable {
    case page(isActive: Bool, allowsAds: Bool, revision: String, scriptlets: [Scriptlet])
    case settings(
        isProtectionOn: Bool, whitelist: [String], adsAllowed: [String],
        serviceHosts: [String], blocksYouTubeAds: Bool, blocksXAds: Bool, revision: String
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
        case let .settings(isProtectionOn, whitelist, adsAllowed, serviceHosts, blocksYouTubeAds, blocksXAds, revision):
            [
                "isProtectionOn": isProtectionOn,
                "whitelist": whitelist,
                "adsAllowed": adsAllowed,
                "serviceHosts": serviceHosts,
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
    private var preferences = Preferences()
    private var preferencesDate: TimeInterval?

    init(store: SharedStore) {
        self.store = store
    }

    func reply(to request: ExtensionRequest) throws -> ExtensionReply {
        try autoreleasepool { try makeReply(to: request) }
    }

    private func makeReply(to request: ExtensionRequest) throws -> ExtensionReply {
        switch request {
        case let .page(host, topHost):
            let preferences = try currentPreferences()
            let isActive = preferences.isProtectionOn && !preferences.isWhitelisted(topHost)
                && !TrustedService.includes(host) && !TrustedService.includes(topHost)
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
            let preferences = try currentPreferences()
            return .settings(
                isProtectionOn: preferences.isProtectionOn,
                whitelist: preferences.whitelist,
                adsAllowed: preferences.adsAllowed ?? [],
                serviceHosts: TrustedService.hosts,
                blocksYouTubeAds: preferences.categories.contains(.ads) && preferences.blocksYouTubeAds,
                blocksXAds: preferences.categories.contains(.ads) && preferences.blocksXAds,
                revision: revision
            )
        case let .site(host):
            let preferences = try currentPreferences()
            return .site(
                host: host,
                isProtectionOn: preferences.isProtectionOn,
                isWhitelisted: preferences.allowsAds(on: host),
                keepsTrackers: preferences.allowsAds(on: host) && !preferences.isWhitelisted(host)
            )
        case let .match(topHost, urls):
            let preferences = try currentPreferences()
            guard preferences.isProtectionOn, !preferences.isWhitelisted(topHost) else { return .matches([]) }
            let matches = BlockedRequestMatcher(directory: store.directory).matches(for: urls, topHost: topHost)
            let allowsAds = preferences.allowsAds(on: topHost)
            return .matches(matches.filter { !allowsAds || $0.category != Category.ads.rawValue })
        case let .log(items):
            try ScriptletLog(directory: store.directory).append(items)
            return .done
        case .version, .openApp, .setWhitelisted, .judgeVideo:
            return .done
        }
    }

    func setWhitelisted(_ isWhitelisted: Bool, host: String, keepsTrackers: Bool) throws -> WhitelistChange {
        try autoreleasepool { try changeWhitelist(isWhitelisted, host: host, keepsTrackers: keepsTrackers) }
    }

    private func changeWhitelist(_ isWhitelisted: Bool, host: String, keepsTrackers: Bool) throws -> WhitelistChange {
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

    private var revision: String {
        "\(modificationDate("preferences.json"))-\(modificationDate("scriptlets.txt"))-\(TrustedService.hosts.joined().utf8.count)"
    }

    private func modificationDate(_ name: String) -> TimeInterval {
        let path = store.directory.appendingPathComponent(name).path
        let date = try? FileManager.default.attributesOfItem(atPath: path)[.modificationDate] as? Date
        return date?.timeIntervalSince1970 ?? 0
    }

    private func currentPreferences() throws -> Preferences {
        let date = modificationDate("preferences.json")
        if date != preferencesDate {
            preferences = try store.loadPreferences()
            preferences.customRules = []
            preferences.advancedLists = preferences.advancedLists?.filter(\.isTrusted).map {
                var list = $0
                list.text = ""
                return list
            }
            preferencesDate = date
        }
        return preferences
    }

    private func scriptlets(for host: String, adding trusted: [Scriptlet]) -> [Scriptlet] {
        let patterns = HostMatch.patterns(for: host)
        let file = ScriptletFile(url: store.directory.appendingPathComponent("scriptlets.txt"))
        return (file.scriptlets(for: patterns) + trusted).compactMap { scriptlet in
            var match = scriptlet
            match.domains.removeAll { !patterns.contains($0) }
            match.excludedDomains.removeAll { !patterns.contains($0) }
            return match.domains.isEmpty && !scriptlet.domains.isEmpty ? nil : match
        }
    }
}
