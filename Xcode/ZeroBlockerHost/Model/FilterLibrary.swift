import Foundation

struct FilterSummary: Codable, Equatable, Sendable {
    var signature = ""
    var counts: [Subcategory: Int] = [:]
    var sourceCounts: [String: Int] = [:]
    var droppedCounts: [String: Int] = [:]
    var compiled: Date?
}

struct RuleFiles: Sendable {
    var files: [ContentBlocker: Data]
    var counts: [ContentBlocker: Int]
    var omitted: [ContentBlocker: Int]
    var scriptlets: Data
}

actor FilterLibrary {
    private struct Cache: Codable {
        var summary: FilterSummary
        var compilation: FilterCompilation
    }

    private static let version = 1
    private static let maximumRules = 50_000

    private let updater: FilterUpdater
    private let builder: RuleBuilder
    private let cacheURL: URL
    private let supportsFrameURL: Bool
    private var cache: Cache?
    private var isLoaded = false

    init(directory: URL, builder: RuleBuilder, supportsFrameURL: Bool, session: URLSession) {
        updater = FilterUpdater(directory: directory.appendingPathComponent("Lists"), session: session)
        self.builder = builder
        self.supportsFrameURL = supportsFrameURL
        cacheURL = directory.appendingPathComponent("compiled.plist")
    }

    func summary() -> FilterSummary {
        load()
        return cache?.summary ?? FilterSummary()
    }

    func statuses() async -> [String: SourceStatus] {
        await updater.statuses()
    }

    func update(_ sources: [FilterSource], force: Bool) async -> [String: String] {
        let results = await updater.update(sources, force: force)
        return results.compactMapValues {
            if case let .failure(error) = $0 { error.localizedDescription } else { nil }
        }
    }

    func data(for source: InAppSource) async throws -> Data {
        if case let .failure(error) = await updater.update([source], force: false)[source.id],
           await updater.cachedData(for: source) == nil {
            throw error
        }
        guard let data = await updater.cachedData(for: source) else { throw CocoaError(.fileNoSuchFile) }
        return data
    }

    func compile(_ sources: [FilterSource]) async throws {
        load()
        let statuses = await updater.statuses()
        let signature = signature(of: sources, statuses: statuses)
        guard cache?.summary.signature != signature else { return }
        let inputs = await updater.inputs(for: sources)
        let compilation = FilterCompiler(options: FilterOptions(supportsFrameURL: supportsFrameURL)).compile(inputs)
        let summary = FilterSummary(
            signature: signature,
            counts: compilation.rules.mapValues(\.count),
            sourceCounts: compilation.ruleCounts,
            droppedCounts: compilation.droppedCounts,
            compiled: .now
        )
        cache = Cache(summary: summary, compilation: compilation)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(cache).write(to: cacheURL, options: .atomic)
    }

    func files(for preferences: Preferences) throws -> RuleFiles {
        load()
        let included = preferences.activeSubcategories
        let split = FilterCompiler.split(
            cache?.compilation ?? FilterCompilation(),
            subcategories: included,
            maximumRules: Self.maximumRules - RuleBuilder.reservedRules
        )
        var result = RuleFiles(files: [:], counts: [:], omitted: split.omitted, scriptlets: Data())
        for blocker in ContentBlocker.allCases {
            let rules = builder.rules(for: blocker, in: preferences, lists: split.rules[blocker] ?? [])
            result.files[blocker] = try RuleBuilder.encoded(rules)
            result.counts[blocker] = rules.count
        }
        let sources = Set(FilterSource.catalogue.filter { included.contains($0.subcategory) }.map(\.id))
        let scriptlets = (cache?.compilation.scriptlets ?? []).filter { sources.contains($0.sourceID) }
        result.scriptlets = try JSONEncoder().encode(scriptlets)
        return result
    }

    private func load() {
        guard !isLoaded else { return }
        isLoaded = true
        cache = (try? Data(contentsOf: cacheURL)).flatMap { try? PropertyListDecoder().decode(Cache.self, from: $0) }
    }

    private func signature(of sources: [FilterSource], statuses: [String: SourceStatus]) -> String {
        let parts = sources.compactMap { source in
            statuses[source.id]?.lastChanged.map { "\(source.id):\($0.timeIntervalSince1970)" }
        }
        return (["\(Self.version)", "\(supportsFrameURL)"] + parts.sorted()).joined(separator: "|")
    }
}
