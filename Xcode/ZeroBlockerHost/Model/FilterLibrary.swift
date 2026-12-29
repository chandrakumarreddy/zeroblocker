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

    private struct SavedSummary: Decodable {
        var summary: FilterSummary
    }

    private static let version = 1
    private static let maximumRules = 50_000

    private let updater: FilterUpdater
    private let builder: RuleBuilder
    private let cacheURL: URL
    private let supportsFrameURL: Bool
    private var unsaved: FilterCompilation?
    private var loadedSummary: FilterSummary?

    init(directory: URL, builder: RuleBuilder, supportsFrameURL: Bool, session: URLSession) {
        updater = FilterUpdater(directory: directory.appendingPathComponent("Lists"), session: session)
        self.builder = builder
        self.supportsFrameURL = supportsFrameURL
        cacheURL = directory.appendingPathComponent("compiled.plist")
    }

    func summary() -> FilterSummary {
        if let loadedSummary { return loadedSummary }
        let summary = saved(SavedSummary.self)?.summary ?? FilterSummary()
        loadedSummary = summary
        return summary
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
        let statuses = await updater.statuses()
        let signature = signature(of: sources, statuses: statuses)
        guard summary().signature != signature else { return }
        let inputs = await updater.inputs(for: sources)
        let compilation = FilterCompiler(options: FilterOptions(supportsFrameURL: supportsFrameURL)).compile(inputs)
        let summary = FilterSummary(
            signature: signature,
            counts: compilation.rules.mapValues(\.count),
            sourceCounts: compilation.ruleCounts,
            droppedCounts: compilation.droppedCounts,
            compiled: .now
        )
        loadedSummary = summary
        unsaved = compilation
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(Cache(summary: summary, compilation: compilation)).write(to: cacheURL, options: .atomic)
        unsaved = nil
    }

    func files(for preferences: Preferences) throws -> RuleFiles {
        let compilation = try self.compilation()
        let included = preferences.activeSubcategories
        let split = FilterCompiler.split(
            compilation,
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
        let scriptlets = compilation.scriptlets.filter { sources.contains($0.sourceID) }
        result.scriptlets = try JSONEncoder().encode(scriptlets)
        return result
    }

    private func compilation() throws -> FilterCompilation {
        if let unsaved { return unsaved }
        guard summary().compiled != nil else { return FilterCompilation() }
        guard let cache = saved(Cache.self) else {
            loadedSummary = nil
            throw CocoaError(.fileReadCorruptFile)
        }
        return cache.compilation
    }

    private func saved<Value: Decodable>(_ type: Value.Type) -> Value? {
        (try? Data(contentsOf: cacheURL)).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    private func signature(of sources: [FilterSource], statuses: [String: SourceStatus]) -> String {
        let parts = sources.compactMap { source in
            statuses[source.id]?.lastChanged.map { "\(source.id):\($0.timeIntervalSince1970)" }
        }
        return (["\(Self.version)", "\(supportsFrameURL)"] + parts.sorted()).joined(separator: "|")
    }
}
