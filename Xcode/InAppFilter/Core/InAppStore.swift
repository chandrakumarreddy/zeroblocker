import Foundation

struct InAppState: Codable, Equatable, Sendable {
    struct List: Codable, Equatable, Sendable {
        var id: String
        var name: String
        var count: Int
        var updated: Date
    }

    var list: List?
    var pausedUntil: Date?

    func isPaused(at date: Date) -> Bool {
        pausedUntil.map { date < $0 } ?? false
    }
}

struct InAppActivity: Codable, Equatable, Sendable {
    static let maximumDomains = 200

    var since = Date.now
    var total = 0
    var domains: [String: Int] = [:]

    mutating func record(_ domain: String, count: Int = 1) {
        total += count
        if domains[domain] == nil, domains.count >= Self.maximumDomains,
           let rarest = domains.min(by: { ($0.value, $0.key) < ($1.value, $1.key) }) {
            domains[rarest.key] = nil
        }
        domains[domain, default: 0] += count
    }

    mutating func merge(_ other: InAppActivity) {
        since = min(since, other.since)
        let uncounted = other.total - other.domains.values.reduce(0, +)
        for (domain, count) in other.domains.sorted(by: { ($0.value, $0.key) < ($1.value, $1.key) }) {
            record(domain, count: count)
        }
        total += uncounted
    }
}

enum InAppMessage: UInt8, Sendable {
    case reload
    case saveActivity
    case clearActivity
}

struct InAppStore: Sendable {
    let directory: URL

    private var stateURL: URL { directory.appendingPathComponent("in-app-state.json") }
    private var domainsURL: URL { directory.appendingPathComponent("in-app-domains.bin") }
    private var activityURL: URL { directory.appendingPathComponent("in-app-activity.json") }

    init?() {
        guard let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String,
              let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
        else {
            return nil
        }
        self.init(directory: directory)
    }

    init(directory: URL) {
        self.directory = directory
    }

    func loadState() throws -> InAppState {
        try load(InAppState.self, from: stateURL) ?? InAppState()
    }

    func save(_ state: InAppState) throws {
        try JSONEncoder().encode(state).write(to: stateURL, options: [.atomic, .noFileProtection])
    }

    func loadDomains() throws -> DomainSet {
        guard let domains = DomainSet(data: try Data(contentsOf: domainsURL, options: .mappedIfSafe)) else {
            throw CocoaError(.fileReadCorruptFile)
        }
        return domains
    }

    func save(_ domains: DomainSet) throws {
        try domains.data.write(to: domainsURL, options: [.atomic, .noFileProtection])
    }

    func loadActivity() throws -> InAppActivity? {
        try load(InAppActivity.self, from: activityURL)
    }

    func save(_ activity: InAppActivity) throws {
        try JSONEncoder().encode(activity).write(to: activityURL, options: .atomic)
    }

    func clearActivity() throws {
        guard FileManager.default.fileExists(atPath: activityURL.path) else { return }
        try FileManager.default.removeItem(at: activityURL)
    }

    private func load<Value: Decodable>(_ type: Value.Type, from url: URL) throws -> Value? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        return try JSONDecoder().decode(type, from: Data(contentsOf: url))
    }
}
