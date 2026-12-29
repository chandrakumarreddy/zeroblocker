import Foundation

struct FilterSummary: Codable, Equatable, Sendable {
    var signature = ""
    var counts: [Subcategory: Int] = [:]
    var sourceCounts: [String: Int] = [:]
    var droppedCounts: [String: Int] = [:]
    var compiled: Date?
}

actor FilterLibrary {
    private struct Compiled {
        var summary: FilterSummary
        var compilation: FilterCompilation
    }

    private static let version = 3
    static let maximumRules = 50_000

    private let updater: FilterUpdater
    let builder: RuleBuilder
    private let rulesURL: URL
    private let oldRulesURL: URL
    private let summaryURL: URL
    private let supportsFrameURL: Bool
    private var unsaved: Compiled?

    init(directory: URL, builder: RuleBuilder, supportsFrameURL: Bool, session: URLSession) {
        updater = FilterUpdater(directory: directory.appendingPathComponent("Lists"), session: session)
        self.builder = builder
        self.supportsFrameURL = supportsFrameURL
        rulesURL = directory.appendingPathComponent("compiled.rules")
        oldRulesURL = directory.appendingPathComponent("compiled.plist")
        summaryURL = directory.appendingPathComponent("summary.plist")
    }

    func summary() -> FilterSummary {
        unsaved?.summary ?? saved(FilterSummary.self, at: summaryURL) ?? FilterSummary()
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
        guard summary().signature != signature || (try? compilation()) == nil else { return }
        var inputs: [FilterInput] = []
        for source in sources {
            let url = await updater.cachedURL(for: source)
            guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { continue }
            inputs.append(FilterInput(
                sourceID: source.id, subcategory: source.subcategory, format: source.format, data: data
            ))
        }
        let fresh = FileManager.default.temporaryDirectory.appendingPathComponent("Compiled-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: fresh) }
        let compilation = try FilterCompiler(options: FilterOptions(supportsFrameURL: supportsFrameURL))
            .compile(inputs, to: fresh)
        let summary = FilterSummary(
            signature: signature,
            counts: compilation.lists.mapValues(\.count),
            sourceCounts: compilation.ruleCounts,
            droppedCounts: compilation.droppedCounts,
            compiled: .now
        )
        unsaved = Compiled(summary: summary, compilation: compilation)
        try? FileManager.default.removeItem(at: rulesURL)
        try? FileManager.default.removeItem(at: oldRulesURL)
        try FileManager.default.createDirectory(
            at: rulesURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try FileManager.default.moveItem(at: fresh, to: rulesURL)
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        try encoder.encode(summary).write(to: summaryURL, options: .atomic)
        unsaved = nil
    }

    func build(
        _ sources: [FilterSource]?, for preferences: Preferences, into output: URL
    ) async throws -> BuiltRules {
        var problem: String?
        if let sources = sources ?? lostSources() {
            do {
                try await compile(sources)
            } catch {
                problem = error.localizedDescription
            }
        }
        var built = try write(preferences, into: SharedStore(directory: output, isShared: false))
        built.problem = problem
        return built
    }

    func write(_ preferences: Preferences, into store: SharedStore) throws -> BuiltRules {
        let compilation = try self.compilation()
        let included = preferences.activeSubcategories
        let split = FilterCompiler.split(
            compilation,
            subcategories: included,
            maximumRules: Self.maximumRules - RuleBuilder.reservedRules
        )
        var built = BuiltRules(summary: summary(), counts: [:], omitted: split.omitted, digests: [:])
        try split.data.withUnsafeBytes { bytes in
            for blocker in ContentBlocker.allCases {
                let ends = builder.ends(for: blocker, in: preferences)
                let list = split.lists[blocker] ?? []
                let writer = try ByteWriter(store.url(for: blocker))
                var separator = Array("[".utf8)
                func append(_ rules: [SafariRule]) throws {
                    for rule in rules {
                        try writer.append(separator + Array(json: rule))
                        separator = [44]
                    }
                }
                try append(ends.head)
                for entry in list {
                    try writer.append(separator)
                    try writer.append(UnsafeRawBufferPointer(rebasing: bytes[entry.range]))
                    separator = [44]
                }
                try append(ends.tail)
                try writer.append([93])
                built.digests[blocker] = try writer.finish()
                built.counts[blocker] = ends.head.count + list.count + ends.tail.count
            }
            let sources = Set(FilterSource.catalogue.filter { included.contains($0.subcategory) }.map(\.id))
            let writer = try ByteWriter(store.scriptletsURL)
            for (id, lines) in compilation.scriptletLists where sources.contains(id) {
                for line in lines { try writer.append(UnsafeRawBufferPointer(rebasing: bytes[line.range])) }
            }
            _ = try writer.finish()
        }
        return built
    }

    func compilation() throws -> FilterCompilation {
        if let unsaved { return unsaved.compilation }
        let summary = summary()
        guard summary.compiled != nil else { return FilterCompilation() }
        guard summary.signature.hasPrefix("\(Self.version)|"), let compilation = FilterCompilation(contentsOf: rulesURL)
        else { throw CocoaError(.fileReadCorruptFile) }
        return compilation
    }

    private func lostSources() -> [FilterSource]? {
        guard (try? compilation()) == nil else { return nil }
        let ids = Set(summary().signature.split(separator: "|").compactMap { $0.split(separator: ":").first.map(String.init) })
        return FilterSource.catalogue.filter { ids.contains($0.id) }
    }

    private func saved<Value: Decodable>(_ type: Value.Type, at url: URL) -> Value? {
        (try? Data(contentsOf: url)).flatMap { try? PropertyListDecoder().decode(type, from: $0) }
    }

    private func signature(of sources: [FilterSource], statuses: [String: SourceStatus]) -> String {
        let parts = sources.compactMap { source in
            statuses[source.id]?.lastChanged.map { "\(source.id):\($0.timeIntervalSince1970)" }
        }
        return (["\(Self.version)", "\(supportsFrameURL)"] + parts.sorted()).joined(separator: "|")
    }
}
