import Foundation

enum HostMatch {
    static func host(_ host: String, isWithin domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }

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
    case page(isActive: Bool, revision: String, scriptlets: [Scriptlet])
    case settings(isProtectionOn: Bool, whitelist: [String], blocksVideoAds: Bool, revision: String)
    case site(host: String, isProtectionOn: Bool, isWhitelisted: Bool)
    case matches([BlockedRequestMatcher.Match])
    case done

    var message: [String: Any] {
        switch self {
        case let .page(isActive, revision, scriptlets):
            [
                "isActive": isActive,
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
        case let .settings(isProtectionOn, whitelist, blocksVideoAds, revision):
            [
                "isProtectionOn": isProtectionOn,
                "whitelist": whitelist,
                "blocksVideoAds": blocksVideoAds,
                "revision": revision,
            ]
        case let .site(host, isProtectionOn, isWhitelisted):
            ["host": host, "isProtectionOn": isProtectionOn, "isWhitelisted": isWhitelisted]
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
            return .page(
                isActive: isActive,
                revision: revision,
                scriptlets: isActive ? scriptlets(for: host) : []
            )
        case .settings:
            let preferences = try store.loadPreferences()
            return .settings(
                isProtectionOn: preferences.isProtectionOn,
                whitelist: preferences.whitelist,
                blocksVideoAds: preferences.categories.contains(.ads) && preferences.subcategories.contains(.videoAds),
                revision: revision
            )
        case let .site(host):
            let preferences = try store.loadPreferences()
            return .site(
                host: host,
                isProtectionOn: preferences.isProtectionOn,
                isWhitelisted: preferences.isWhitelisted(host)
            )
        case let .match(topHost, urls):
            let preferences = try store.loadPreferences()
            guard preferences.isProtectionOn, !preferences.isWhitelisted(topHost) else { return .matches([]) }
            return .matches(BlockedRequestMatcher(directory: store.directory).matches(for: urls, topHost: topHost))
        case let .log(items):
            try ScriptletLog(directory: store.directory).append(items)
            return .done
        case .version, .openApp, .setWhitelisted:
            return .done
        }
    }

    func setWhitelisted(_ isWhitelisted: Bool, host: String) throws -> WhitelistChange {
        var preferences = try store.loadPreferences()
        guard preferences.isWhitelisted(host) != isWhitelisted else {
            return WhitelistChange(changedBlockers: [], isComplete: true)
        }
        let old = preferences.whitelist
        if isWhitelisted {
            preferences.whitelist.append(host)
        } else {
            preferences.whitelist.removeAll { HostMatch.host(host, isWithin: $0) }
        }
        try store.save(preferences)
        guard preferences.isProtectionOn else {
            return WhitelistChange(changedBlockers: [], isComplete: true)
        }
        let writer = WhitelistWriter(directory: store.directory)
        let results = ContentBlocker.allCases.map {
            ($0, writer.update($0, from: old, to: preferences.whitelist))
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

    private func scriptlets(for host: String) -> [Scriptlet] {
        let current = "\(modificationDate("scriptlets.json"))"
        if current != scriptletsRevision {
            let data = (try? Data(contentsOf: scriptletsURL)) ?? Data("[]".utf8)
            scriptlets = (try? JSONDecoder().decode([Scriptlet].self, from: data)) ?? []
            scriptletsRevision = current
        }
        let patterns = HostMatch.patterns(for: host)
        return scriptlets.filter { $0.domains.isEmpty || $0.domains.contains(where: patterns.contains) }
    }
}

private extension Preferences {
    func isWhitelisted(_ host: String) -> Bool {
        whitelist.contains { HostMatch.host(host, isWithin: $0) }
    }
}
