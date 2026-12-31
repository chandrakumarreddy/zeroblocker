import CryptoKit
import Foundation

struct RuleEntry: Sendable {
    enum Kind: UInt64 {
        case ignore
        case generic
        case block
        case other
    }

    let value: UInt64

    init(value: UInt64) {
        self.value = value
    }

    init(offset: Int, count: Int, kind: Kind) {
        value = UInt64(offset) << 28 | UInt64(count) << 2 | kind.rawValue
    }

    var kind: Kind { Kind(rawValue: value & 3)! }

    var range: Range<Int> {
        let offset = Int(value >> 28)
        return offset..<offset + Int(value >> 2 & (1 << 26 - 1))
    }
}

struct FilterCompilation: Sendable {
    private struct Index: Codable {
        var size: Int
        var lists: [Int]
        var exceptions: [Int]
        var sources: [String]
        var scriptlets: [Int]
    }

    var data = Data()
    var lists: [Subcategory: [RuleEntry]] = [:]
    var exceptionLists: [Subcategory: [RuleEntry]] = [:]
    var scriptletLists: [(sourceID: String, lines: [RuleEntry])] = []
    var ruleCounts: [String: Int] = [:]
    var droppedCounts: [String: Int] = [:]

    var scriptlets: [Scriptlet] {
        data.withUnsafeBytes { bytes in
            scriptletLists.flatMap(\.lines).compactMap { line in
                let json = bytes[line.range].drop { $0 != 9 }.dropFirst()
                return try? JSONDecoder().decode(Scriptlet.self, from: Data(json))
            }
        }
    }

    init() {}

    init?(contentsOf url: URL) {
        guard let file = try? Data(contentsOf: url, options: .alwaysMapped), file.count > 8 else { return nil }
        let length = file.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: file.count - 8, as: Int.self) }
        guard length > 0, length <= file.count - 8,
            let index = try? PropertyListDecoder().decode(Index.self, from: file.dropLast(8).suffix(length)),
            index.lists.count == Subcategory.allCases.count, index.exceptions.count == index.lists.count,
            index.sources.count == index.scriptlets.count,
            index.size + 8 * (index.lists + index.exceptions + index.scriptlets).reduce(0, +) + length + 8 == file.count
        else { return nil }
        data = file
        var offset = index.size
        func entries(_ count: Int) -> [RuleEntry] {
            defer { offset += 8 * count }
            return file.withUnsafeBytes { bytes in
                (0..<count).map {
                    RuleEntry(value: bytes.loadUnaligned(fromByteOffset: offset + 8 * $0, as: UInt64.self))
                }
            }
        }
        for (subcategory, count) in zip(Subcategory.allCases, index.lists) where count > 0 {
            lists[subcategory] = entries(count)
        }
        for (subcategory, count) in zip(Subcategory.allCases, index.exceptions) where count > 0 {
            exceptionLists[subcategory] = entries(count)
        }
        scriptletLists = zip(index.sources, index.scriptlets).map { ($0, entries($1)) }
    }

    fileprivate func writeIndex(to writer: ByteWriter) throws {
        let lists = Subcategory.allCases.map { self.lists[$0] ?? [] }
        let exceptions = Subcategory.allCases.map { exceptionLists[$0] ?? [] }
        let index = try PropertyListEncoder().encode(Index(
            size: writer.count, lists: lists.map(\.count), exceptions: exceptions.map(\.count),
            sources: scriptletLists.map(\.sourceID), scriptlets: scriptletLists.map(\.lines.count)
        ))
        for entries in lists + exceptions + scriptletLists.map(\.lines) {
            try entries.withUnsafeBytes { try writer.append($0) }
        }
        try index.withUnsafeBytes { try writer.append($0) }
        try withUnsafeBytes(of: index.count) { try writer.append($0) }
    }
}

struct FilterSplit: Sendable {
    var data: Data
    var lists: [ContentBlocker: [RuleEntry]]
    var omitted: [ContentBlocker: Int]
}

final class ByteWriter {
    private static let limit = 1 << 18

    private let file: FileHandle?
    private var buffer: [UInt8] = []
    private var hash = SHA256()
    private(set) var count = 0

    init() {
        file = nil
    }

    init(_ url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try Data().write(to: url)
        file = try FileHandle(forWritingTo: url)
        buffer.reserveCapacity(Self.limit * 2)
    }

    func append(_ bytes: UnsafeRawBufferPointer) throws {
        buffer.append(contentsOf: bytes)
        count += bytes.count
        if file != nil, buffer.count >= Self.limit { try flush() }
    }

    func append(_ bytes: [UInt8]) throws {
        try bytes.withUnsafeBytes { try append($0) }
    }

    func finish() throws -> String {
        try flush()
        return hash.finalize().map { String(format: "%02x", $0) }.joined()
    }

    var data: Data { Data(buffer) }

    private func flush() throws {
        guard let file, !buffer.isEmpty else { return }
        try buffer.withUnsafeMutableBytes { bytes in
            hash.update(bufferPointer: UnsafeRawBufferPointer(bytes))
            try file.write(contentsOf: Data(bytesNoCopy: bytes.baseAddress!, count: bytes.count, deallocator: .none))
        }
        buffer.removeAll(keepingCapacity: true)
    }
}

extension [UInt8] {
    init(json rule: SafariRule) {
        self.init()
        reserveCapacity(192)
        append(rule)
    }

    fileprivate mutating func append(_ rule: SafariRule) {
        append(contentsOf: "{\"action\":{".utf8)
        if let selector = rule.action.selector {
            append(contentsOf: "\"selector\":".utf8)
            append(json: selector)
            append(44)
        }
        append(contentsOf: "\"type\":".utf8)
        append(json: rule.action.type)
        append(contentsOf: "},\"trigger\":{".utf8)
        let trigger = rule.trigger
        append("if-domain", trigger.ifDomain)
        append("if-frame-url", trigger.ifFrameURL)
        append("load-type", trigger.loadType)
        if let method = trigger.requestMethod {
            append(contentsOf: "\"request-method\":".utf8)
            append(json: method)
            append(44)
        }
        append("resource-type", trigger.resourceType)
        append("unless-domain", trigger.unlessDomain)
        append("unless-frame-url", trigger.unlessFrameURL)
        append(contentsOf: "\"url-filter\":".utf8)
        append(json: trigger.urlFilter)
        if let isCaseSensitive = trigger.isCaseSensitive {
            append(contentsOf: ",\"url-filter-is-case-sensitive\":\(isCaseSensitive)".utf8)
        }
        append(contentsOf: "}}".utf8)
    }

    private mutating func append(_ name: StaticString, _ values: [String]?) {
        guard let values else { return }
        append(34)
        append(contentsOf: UnsafeBufferPointer(start: name.utf8Start, count: name.utf8CodeUnitCount))
        append(contentsOf: "\":".utf8)
        append(json: values)
        append(44)
    }

    fileprivate mutating func append(json values: [String]) {
        append(91)
        for (index, value) in values.enumerated() {
            if index > 0 { append(44) }
            append(json: value)
        }
        append(93)
    }

    fileprivate mutating func append(json text: String) {
        append(34)
        for byte in text.utf8 {
            switch byte {
            case 34, 92: append(contentsOf: [92, byte])
            case 8: append(contentsOf: [92, 98])
            case 9: append(contentsOf: [92, 116])
            case 10: append(contentsOf: [92, 110])
            case 12: append(contentsOf: [92, 102])
            case 13: append(contentsOf: [92, 114])
            case 0..<32: append(contentsOf: String(format: "\\u%04x", byte).utf8)
            default: append(byte)
            }
        }
        append(34)
    }
}

private struct Fingerprint: Hashable, Sendable {
    let high: UInt64
    let low: UInt64

    init(_ bytes: UnsafeRawBufferPointer, seed: UInt64 = 0) {
        var high = 0x9E37_79B9_7F4A_7C15 ^ seed
        var low = 0xC2B2_AE3D_27D4_EB4F &+ UInt64(bytes.count)
        func mix(_ value: UInt64, _ factor: UInt64) -> UInt64 {
            let product = value.multipliedFullWidth(by: factor)
            return product.high ^ product.low
        }
        func add(_ word: UInt64) {
            high = mix(high ^ word, 0xA076_1D64_78BD_642F) &+ low
            low = mix(low &+ word, 0xE703_7ED1_A0B4_28DB) ^ word
        }
        var offset = 0
        while offset + 8 <= bytes.count {
            add(bytes.loadUnaligned(fromByteOffset: offset, as: UInt64.self))
            offset += 8
        }
        var word: UInt64 = 0
        while offset < bytes.count {
            word = word << 8 | UInt64(bytes[offset])
            offset += 1
        }
        add(word)
        self.high = mix(high, 0x8EBC_6AF0_9C88_C6E3)
        self.low = mix(low ^ high, 0x5899_65CC_7537_4CC3)
    }

    init(_ text: String, seed: UInt64 = 0) {
        var text = text
        self = text.withUTF8 { Fingerprint(UnsafeRawBufferPointer($0), seed: seed) }
    }

    func hash(into hasher: inout Hasher) { hasher.combine(low) }
}

private struct SeenSet {
    private var shards = [Set<UInt64>](repeating: [], count: 64)

    func contains(_ item: Fingerprint) -> Bool {
        shards[Int(item.high & 63)].contains(item.low)
    }

    mutating func insert(_ item: Fingerprint) -> Bool {
        shards[Int(item.high & 63)].insert(item.low).inserted
    }
}

struct FilterCompiler: Sendable {
    fileprivate enum Placement: Sendable {
        case rule
        case exception
        case genericHideException
        case importantRule
        case importantException
    }

    fileprivate struct Lowered: Sendable {
        var rule: SafariRule
        var placement: Placement
        var host: String?
    }

    fileprivate struct Piece: Sendable {
        var start: Int
        var end: Int
        var identity: Fingerprint
        var placement = Placement.rule
        var kind = RuleEntry.Kind.other
    }

    fileprivate struct HiddenLine: Sendable {
        var scope: Fingerprint
        var identity: Fingerprint
        var line: Int
        var isSpecific: Bool
    }

    fileprivate struct Chunk: Sendable {
        var lowered: [Lowered] = []
        var bytes: [UInt8] = []
        var rules: [Piece] = []
        var hidden: [HiddenLine] = []
        var scriptlets: [Piece] = []
        var hosts: [Fingerprint] = []
        var dropped = 0

        mutating func seal() {
            for item in lowered {
                let start = bytes.count
                bytes.append(item.rule)
                rules.append(Piece(
                    start: start, end: bytes.count, identity: fingerprint(from: start),
                    placement: item.placement, kind: item.rule.kind
                ))
            }
            lowered.removeAll(keepingCapacity: true)
        }

        func fingerprint(from start: Int, seed: UInt64 = 0) -> Fingerprint {
            bytes.withUnsafeBytes { Fingerprint(UnsafeRawBufferPointer(rebasing: $0[start...]), seed: seed) }
        }
    }

    private struct Assembly {
        let writer: ByteWriter
        var result = FilterCompilation()
        var important: [Subcategory: [RuleEntry]] = [:]
        var importantExceptions: [Subcategory: [RuleEntry]] = [:]
        var seen = SeenSet()
        var seenExceptions: [Subcategory: Set<Fingerprint>] = [:]

        func store(_ piece: Piece, of chunk: Chunk) throws -> RuleEntry {
            let offset = writer.count
            try chunk.bytes.withUnsafeBytes {
                try writer.append(UnsafeRawBufferPointer(rebasing: $0[piece.start..<piece.end]))
            }
            return RuleEntry(offset: offset, count: piece.end - piece.start, kind: piece.kind)
        }

        mutating func add(_ chunk: Chunk, from input: FilterInput) throws {
            let subcategory = input.subcategory
            var count = 0
            for piece in chunk.rules {
                let isNew = seen.insert(piece.identity)
                if isNew { count += 1 }
                switch piece.placement {
                case .rule:
                    if isNew { result.lists[subcategory, default: []].append(try store(piece, of: chunk)) }
                case .importantRule:
                    if isNew { important[subcategory, default: []].append(try store(piece, of: chunk)) }
                case .exception, .genericHideException, .importantException:
                    guard seenExceptions[subcategory, default: []].insert(piece.identity).inserted else { continue }
                    let entry = try store(piece, of: chunk)
                    switch piece.placement {
                    case .genericHideException: result.lists[subcategory, default: []].append(entry)
                    case .importantException: importantExceptions[subcategory, default: []].append(entry)
                    default: result.exceptionLists[subcategory, default: []].append(entry)
                    }
                }
            }
            result.ruleCounts[input.sourceID, default: 0] += count
            if chunk.dropped > 0 { result.droppedCounts[input.sourceID, default: 0] += chunk.dropped }
            for piece in chunk.scriptlets where seen.insert(piece.identity) {
                let entry = try store(piece, of: chunk)
                result.scriptletLists[result.scriptletLists.count - 1].lines.append(entry)
            }
        }

        mutating func finish() {
            for (subcategory, rules) in important { result.exceptionLists[subcategory, default: []] += rules }
            for (subcategory, rules) in importantExceptions {
                result.exceptionLists[subcategory, default: []] += rules
            }
        }
    }

    let options: FilterOptions

    init(options: FilterOptions = FilterOptions()) {
        self.options = options
    }

    func compile(_ inputs: [FilterInput]) -> FilterCompilation {
        let writer = ByteWriter()
        var result = (try? compile(inputs, to: writer)) ?? FilterCompilation()
        result.data = writer.data
        return result
    }

    func compile(_ inputs: [FilterInput], to url: URL) throws -> FilterCompilation {
        let writer = try ByteWriter(url)
        var result = try compile(inputs, to: writer)
        try result.writeIndex(to: writer)
        _ = try writer.finish()
        result.data = try Data(contentsOf: url, options: .alwaysMapped)
        return result
    }

    private func compile(_ inputs: [FilterInput], to writer: ByteWriter) throws -> FilterCompilation {
        let shared = SharedFilters(inputs)
        var assembly = Assembly(writer: writer)
        for input in inputs {
            assembly.result.ruleCounts[input.sourceID, default: 0] += 0
            assembly.result.scriptletLists.append((input.sourceID, []))
            try input.data.withUnsafeBytes { raw in
                let bytes = raw.bindMemory(to: UInt8.self)[...]
                switch input.format {
                case .duckDuckGo: try add(TrackerList(duckDuckGo: bytes), from: input, to: &assembly)
                case .disconnect: try add(TrackerList(disconnect: bytes), from: input, to: &assembly)
                case .hosts:
                    let lines = PackedLines(bytes.split { $0 == 10 || $0 == 13 }, of: bytes)
                    try add(SourceLines(input: input, values: lines, shared: shared), to: &assembly)
                case .adblock:
                    let lines = PackedLines(AdblockParser.lines(bytes), of: bytes)
                    try add(SourceLines(input: input, values: lines, shared: shared), to: &assembly)
                }
            }
        }
        assembly.finish()
        return assembly.result
    }

    private func add(_ list: TrackerList, from input: FilterInput, to assembly: inout Assembly) throws {
        try stream(list.count, by: 10, { list.chunk($0) }) { try assembly.add($0, from: input) }
    }

    private func add(_ source: SourceLines, to assembly: inout Assembly) throws {
        var source = source
        let isAdblock = source.input.format == .adblock
        let lowering = NetworkLowering(supportsFrameURL: options.supportsFrameURL)
        if source.shared.disabled.isEmpty {
            var listed = SeenSet()
            let scan = source
            stream(scan.values.count, by: 200, { range in
                isAdblock ? scan.adblockHosts(range, lowering) : scan.hosts(range, listsOnly: true)
            }) { chunk in
                for host in chunk.hosts { _ = listed.insert(host) }
            }
            source.listed = listed
        }
        var hidden = HiddenGroups()
        let work = source
        try stream(work.values.count, by: 200, { range in
            isAdblock ? work.adblock(range, lowering) : work.hosts(range, listsOnly: false)
        }) { chunk in
            try assembly.add(chunk, from: work.input)
            for line in chunk.hidden where assembly.seen.insert(line.identity) { hidden.add(line) }
        }
        let rules = hidden.rules(in: work)
        try stream(rules.items.count, by: 100, { work.hiding(rules, $0) }) { chunk in
            try assembly.add(chunk, from: work.input)
        }
    }
}

private extension SafariRule {
    var kind: RuleEntry.Kind {
        switch action.type {
        case "ignore-previous-rules": .ignore
        case "block": .block
        case "css-display-none" where trigger.ifDomain == nil: .generic
        default: .other
        }
    }
}

private struct SharedFilters {
    var disabled: Set<String> = []
    var hidden: [String: (isAlways: Bool, domains: [String])] = [:]
    var scriptlets: [ScriptletFilter] = []

    init(_ inputs: [FilterInput]) {
        for input in inputs where input.format == .adblock {
            input.data.withUnsafeBytes { raw in
                guard Self.isShared(raw) else { return }
                for line in AdblockParser.lines(raw.bindMemory(to: UInt8.self)[...])
                where Self.isShared(UnsafeRawBufferPointer(UnsafeBufferPointer(rebasing: line))) {
                    switch AdblockParser.parse(line) {
                    case .disabling(let signature):
                        disabled.insert(signature)
                    case .cosmetic(let filter) where filter.isException:
                        let isAlways = filter.included.isEmpty && filter.excluded.isEmpty
                        let old = hidden[filter.selector] ?? (false, [])
                        hidden[filter.selector] = (old.isAlways || isAlways, old.domains + filter.included)
                    case .scriptlet(let filter) where filter.isException:
                        scriptlets.append(filter)
                    default: break
                    }
                }
            }
        }
    }

    private static func isShared(_ bytes: UnsafeRawBufferPointer) -> Bool {
        memmem(bytes.baseAddress, bytes.count, "#@", 2) != nil
            || memmem(bytes.baseAddress, bytes.count, "badfilter", 9) != nil
    }
}

private struct HiddenRules: Sendable {
    struct Item: Sendable {
        var line: Int
        var selectors: Range<Int>
    }

    var lines: [UInt32] = []
    var items: [Item] = []
    var merged: [Int: [Int]] = [:]
}

private struct HiddenGroups {
    private var groups: [Fingerprint: UInt64] = [:]
    private var isSpecific: [Bool] = []
    private var lines: [UInt64] = []

    mutating func add(_ line: FilterCompiler.HiddenLine) {
        let group = groups[line.scope] ?? UInt64(groups.count)
        if group == groups.count {
            groups[line.scope] = group
            isSpecific.append(line.isSpecific)
        }
        lines.append(group << 32 | UInt64(line.line))
    }

    func rules(in source: SourceLines) -> HiddenRules {
        let sorted = lines.sorted()
        var rules = HiddenRules(lines: sorted.map { UInt32(truncatingIfNeeded: $0) })
        var positions: [Fingerprint: Int] = [:]
        var start = 0
        while start < sorted.count {
            let group = sorted[start] >> 32
            let end = sorted[start...].firstIndex { $0 >> 32 != group } ?? sorted.count
            for from in stride(from: start, to: end, by: 25) {
                let selectors = from..<min(from + 25, end)
                if isSpecific[Int(group)] {
                    let selector = Fingerprint(source.selector(rules.lines[selectors]))
                    if let position = positions[selector] {
                        rules.merged[position, default: []].append(Int(rules.lines[start]))
                        continue
                    }
                    positions[selector] = rules.items.count
                }
                rules.items.append(.init(line: Int(rules.lines[start]), selectors: selectors))
            }
            start = end
        }
        return rules
    }
}

private struct PackedLines: @unchecked Sendable {
    private let bytes: Bytes
    private let ranges: [UInt64]

    init(_ lines: [Bytes], of bytes: Bytes) {
        self.bytes = bytes
        ranges = lines.map { UInt64($0.startIndex) << 32 | UInt64($0.endIndex) }
    }

    var count: Int { ranges.count }

    subscript(index: Int) -> Bytes {
        bytes[Int(ranges[index] >> 32)..<Int(ranges[index] & 0xFFFF_FFFF)]
    }
}

private struct SourceLines: @unchecked Sendable {
    let input: FilterInput
    let values: PackedLines
    let shared: SharedFilters
    var listed: SeenSet?

    func adblock(_ range: Range<Int>, _ lowering: NetworkLowering) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        for index in range {
            let line = values[index]
            switch AdblockParser.parse(line) {
            case .ignored, .disabling: break
            case .dropped: chunk.dropped += 1
            case .cosmetic(let filter):
                guard !filter.isException, let scope = scope(of: filter) else { continue }
                let key = scope.key
                chunk.hidden.append(.init(
                    scope: Fingerprint(key), identity: Fingerprint("\(key)\n\(filter.selector)", seed: 1),
                    line: index, isSpecific: scope.ifDomain != nil
                ))
            case .scriptlet(let filter):
                if !filter.isException { add(filter, to: &chunk) }
            case .network(let filter):
                lowering.lower(filter, into: &chunk.lowered)
                if chunk.lowered.isEmpty {
                    chunk.dropped += 1
                } else if !shared.disabled.isEmpty, shared.disabled.contains(AdblockParser.signature(line)) {
                    chunk.lowered = []
                } else {
                    chunk.lowered.removeAll(where: hasListedParent)
                    chunk.seal()
                }
            }
        }
        return chunk
    }

    func adblockHosts(_ range: Range<Int>, _ lowering: NetworkLowering) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        for line in range.lazy.map({ values[$0] }) where line.starts(with: "||") {
            guard case .network(let filter) = AdblockParser.parse(line) else { continue }
            lowering.lower(filter, into: &chunk.lowered)
            for item in chunk.lowered where item.placement == .rule {
                if let host = item.host { chunk.hosts.append(Fingerprint(host)) }
            }
            chunk.lowered.removeAll(keepingCapacity: true)
        }
        return chunk
    }

    private func hasListedParent(_ item: FilterCompiler.Lowered) -> Bool {
        guard let listed, item.placement == .rule, let host = item.host else { return false }
        return HostSyntax.hasListedParent(host) { listed.contains(Fingerprint($0)) }
    }

    func hosts(_ range: Range<Int>, listsOnly: Bool) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        for index in range {
            let line = values[index].prefix { $0 != 35 && $0 != 33 }
            let words = line.split { $0 <= 32 }
            guard let first = words.first else { continue }
            let isAddress = first.contains(58) || first.allSatisfy { $0 == 46 || (48...57).contains($0) }
            for word in isAddress ? words.dropFirst() : words.prefix(1) {
                guard let host = HostSyntax.domain(word), !host.hasSuffix(".*") else {
                    chunk.dropped += 1
                    continue
                }
                guard host.contains("."), host.utf8.contains(where: HostSyntax.isLetter),
                    host != "localhost.localdomain"
                else { continue }
                if listsOnly {
                    chunk.hosts.append(Fingerprint(host))
                    continue
                }
                chunk.lowered.append(.init(
                    rule: SafariRule(
                        trigger: .init(urlFilter: RuleBuilder.hostFilter(host)),
                        action: .init(type: "block")
                    ),
                    placement: .rule,
                    host: host
                ))
            }
            chunk.lowered.removeAll(where: hasListedParent)
            chunk.seal()
        }
        return chunk
    }

    private func add(_ filter: ScriptletFilter, to chunk: inout FilterCompiler.Chunk) {
        let matching = shared.scriptlets.filter {
            $0.name.isEmpty || ($0.name == filter.name && ($0.arguments.isEmpty || $0.arguments == filter.arguments))
        }
        if matching.contains(where: { $0.included.isEmpty }) { return }
        let excluded = Set(filter.excluded + matching.flatMap(\.included))
        let included = filter.included.filter { domain in
            !excluded.contains { HostSyntax.covers($0, domain) }
        }
        if included.isEmpty, !filter.included.isEmpty { return }
        let start = chunk.bytes.count
        chunk.bytes.append(contentsOf: "\(included.joined(separator: ","))\t{\"arguments\":".utf8)
        chunk.bytes.append(json: filter.arguments)
        chunk.bytes.append(contentsOf: ",\"domains\":".utf8)
        chunk.bytes.append(json: included)
        chunk.bytes.append(contentsOf: ",\"excludedDomains\":".utf8)
        chunk.bytes.append(json: excluded.sorted())
        chunk.bytes.append(contentsOf: ",\"name\":".utf8)
        chunk.bytes.append(json: filter.name)
        let identity = chunk.fingerprint(from: start, seed: 2)
        chunk.bytes.append(contentsOf: ",\"sourceID\":".utf8)
        chunk.bytes.append(json: input.sourceID)
        chunk.bytes.append(contentsOf: "}\n".utf8)
        chunk.scriptlets.append(.init(start: start, end: chunk.bytes.count, identity: identity))
    }

    private func scope(of filter: CosmeticFilter) -> DomainScope? {
        let exception = shared.hidden[filter.selector]
        if exception?.isAlways == true { return nil }
        return DomainScope(included: filter.included, excluded: filter.excluded + (exception?.domains ?? []))
    }

    private func scope(at line: Int) -> DomainScope {
        guard case .cosmetic(let filter) = AdblockParser.parse(values[line]) else { return DomainScope() }
        return scope(of: filter) ?? DomainScope()
    }

    func selector(_ lines: ArraySlice<UInt32>) -> String {
        lines.map { AdblockParser.selector(in: values[Int($0)]).text }.joined(separator: ", ")
    }

    func hiding(_ rules: HiddenRules, _ range: Range<Int>) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        for index in range {
            let item = rules.items[index]
            var scope = scope(at: item.line)
            for line in rules.merged[index] ?? [] {
                let other = self.scope(at: line)
                scope.included += other.included
                scope.exact += other.exact
            }
            var domains = scope.ifDomain
            if let list = domains, list.count > 1 { domains = Set(list).sorted() }
            chunk.lowered.append(.init(
                rule: SafariRule(
                    trigger: .init(
                        urlFilter: ".*", resourceType: ["document"], ifDomain: domains, unlessDomain: scope.unlessDomain
                    ),
                    action: .init(type: "css-display-none", selector: selector(rules.lines[item.selectors]))
                ),
                placement: .rule, host: nil
            ))
            chunk.seal()
        }
        return chunk
    }
}

private struct SharedSlots<Value>: @unchecked Sendable {
    let slots: UnsafeMutableBufferPointer<Value?>
}

private func stream(
    _ count: Int, by size: Int, _ transform: @Sendable (Range<Int>) -> FilterCompiler.Chunk,
    _ consume: (FilterCompiler.Chunk) throws -> Void
) rethrows {
    let width = ProcessInfo.processInfo.activeProcessorCount
    let slots = UnsafeMutableBufferPointer<FilterCompiler.Chunk?>.allocate(capacity: width)
    slots.initialize(repeating: nil)
    defer {
        slots.deinitialize()
        slots.deallocate()
    }
    let shared = SharedSlots(slots: slots)
    for start in stride(from: 0, to: count, by: size * width) {
        let used = min(width, (count - start + size - 1) / size)
        DispatchQueue.concurrentPerform(iterations: used) { index in
            let from = start + index * size
            shared.slots[index] = autoreleasepool { transform(from..<min(from + size, count)) }
        }
        for index in 0..<used {
            try consume(slots[index]!)
            slots[index] = nil
        }
    }
}

private struct NetworkLowering: Sendable {
    let supportsFrameURL: Bool

    func lower(_ filter: NetworkFilter, into output: inout [FilterCompiler.Lowered]) {
        if !filter.methods.isEmpty, !supportsFrameURL { return }
        let action = SafariRule.Action(type: filter.isException ? "ignore-previous-rules" : "block")
        let placement: FilterCompiler.Placement = filter.isException
            ? (filter.isImportant ? .importantException : .exception)
            : (filter.isImportant ? .importantRule : .rule)
        if filter.isWholeHost {
            output.append(.init(
                rule: SafariRule(trigger: .init(urlFilter: filter.urlFilter), action: action),
                placement: placement, host: filter.host
            ))
            return
        }
        guard let scope = DomainScope(included: filter.included, excluded: filter.excluded) else { return }
        let trigger = SafariRule.Trigger(
            urlFilter: filter.urlFilter, isCaseSensitive: filter.isCaseSensitive ? true : nil
        )
        func append(_ trigger: SafariRule.Trigger, _ placement: FilterCompiler.Placement) {
            output.append(.init(
                rule: SafariRule(trigger: trigger, action: action), placement: placement, host: nil
            ))
        }
        if filter.allowsPage || filter.hidesNothing || filter.hidesNothingGeneric {
            var page = trigger
            if filter.allowsPage, let host = filter.host {
                page.urlFilter = ".*"
                page.ifDomain = ["*\(host)"]
            } else {
                page.ifDomain = scope.ifDomain
                page.unlessDomain = scope.unlessDomain
                if !filter.allowsPage || filter.urlFilter != ".*" { page.resourceType = ["document"] }
            }
            let isGeneric = !filter.allowsPage && !filter.hidesNothing
            append(page, isGeneric ? .genericHideException : placement)
        }
        guard !filter.types.isEmpty else { return }
        for method in filter.methods.isEmpty ? [nil] : filter.methods.map(Optional.some) {
            var trigger = trigger
            trigger.requestMethod = method
            trigger.loadType = filter.loadType.map { [$0] }
            lowerTypes(filter, scope, trigger) { append($0, placement) }
        }
    }

    private func lowerTypes(
        _ filter: NetworkFilter, _ scope: DomainScope, _ base: SafariRule.Trigger,
        _ append: (SafariRule.Trigger) -> Void
    ) {
        var trigger = base
        if filter.types == .all {
            trigger.ifDomain = scope.ifDomain
            trigger.unlessDomain = scope.unlessDomain
            append(trigger)
            return
        }
        var documents: [String] = []
        if filter.types.isSuperset(of: .documents) {
            documents = ["document"]
        } else if filter.types.contains(.topDocument) {
            documents = [supportsFrameURL ? "top-document" : "document"]
        } else if filter.types.contains(.childDocument) {
            if supportsFrameURL {
                documents = ["child-document"]
            } else if filter.loadType == "third-party" {
                documents = ["document"]
            } else if !filter.hasTypes, filter.isHostAnchored, filter.loadType == nil {
                var framed = trigger
                framed.loadType = ["third-party"]
                framed.resourceType = ["document"]
                framed.ifDomain = scope.ifDomain
                framed.unlessDomain = scope.unlessDomain
                append(framed)
            } else if filter.types == .childDocument, filter.loadType == nil {
                documents = ["document"]
                trigger.loadType = ["third-party"]
            }
        }
        let others = names(filter.types)
        let isScoped = scope.ifDomain != nil || scope.unlessDomain != nil
        if supportsFrameURL, isScoped, let frames = DomainScope(
            included: filter.included, excluded: filter.excluded, keepsEntities: true
        ) {
            if !others.isEmpty {
                var framed = trigger
                framed.resourceType = others
                if frames.ifDomain != nil {
                    framed.ifFrameURL = frames.included.map(HostSyntax.frameFilter)
                        + frames.exact.map { "^[^:]+://+\(RuleBuilder.escaped($0))[:/]" }
                } else {
                    framed.unlessFrameURL = frames.excluded.map(HostSyntax.frameFilter)
                }
                append(framed)
            }
            guard !documents.isEmpty else { return }
            trigger.resourceType = documents
        } else {
            guard !documents.isEmpty || !others.isEmpty else { return }
            trigger.resourceType = documents + others
        }
        trigger.ifDomain = scope.ifDomain
        trigger.unlessDomain = scope.unlessDomain
        append(trigger)
    }

    private func names(_ types: ResourceMask) -> [String] {
        var names: [String] = []
        if types.contains(.script) { names.append("script") }
        if types.contains(.image) { names.append("image") }
        if types.contains(.styleSheet) { names.append("style-sheet") }
        if types.contains(.font) { names.append("font") }
        if types.contains(.media) { names.append("media") }
        if types.isSuperset(of: .raw) {
            names.append("raw")
        } else {
            if types.contains(.fetch) { names.append("fetch") }
            if types.contains(.webSocket) { names.append("websocket") }
            if types.contains(.other) { names.append("other") }
            if types.contains(.ping), !types.contains(.other) { names.append("ping") }
        }
        if types.isSuperset(of: .standard) { names.append("svg-document") }
        if types.contains(.popup) { names.append("popup") }
        return names
    }
}

private struct TrackerList: @unchecked Sendable {
    private let lowering = NetworkLowering(supportsFrameURL: false)
    private var trackers: [(name: String, value: Bytes)] = []
    private var services: [Bytes] = []
    private var entities: [String: Bytes] = [:]
    private var owners: [String: Bytes] = [:]
    private var isBroken = false

    var count: Int { max(trackers.count, services.count, isBroken ? 1 : 0) }

    init(duckDuckGo bytes: Bytes) {
        guard let root = JSONScan.object(bytes), let list = root["trackers"].flatMap({ JSONScan.object($0) }) else {
            isBroken = true
            return
        }
        trackers = list.sorted { $0.key < $1.key }.map { ($0.key, $0.value) }
        entities = root["entities"].flatMap { JSONScan.object($0) } ?? [:]
        owners = root["domains"].flatMap { JSONScan.object($0) { list[$0] != nil } } ?? [:]
    }

    init(disconnect bytes: Bytes) {
        guard let root = JSONScan.object(bytes), let categories = root["categories"].flatMap({ JSONScan.object($0) })
        else {
            isBroken = true
            return
        }
        entities = root["entities"].flatMap { JSONScan.object($0) } ?? [:]
        for category in categories.keys.sorted() where category != "Content" {
            JSONScan.parts(categories[category]!) { services.append($1) }
        }
    }

    func chunk(_ range: Range<Int>) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        if isBroken { chunk.dropped = 1 }
        for index in range {
            autoreleasepool {
                if index < trackers.count { add(tracker: trackers[index], to: &chunk) }
                if index < services.count { add(service: services[index], to: &chunk) }
            }
            chunk.seal()
        }
        return chunk
    }

    private func entity(_ name: String, _ key: String) -> [String] {
        (entities[name].flatMap(JSONScan.value) as? [String: Any])?[key] as? [String] ?? []
    }

    private func add(tracker item: (name: String, value: Bytes), to chunk: inout FilterCompiler.Chunk) {
        guard let tracker = JSONScan.value(item.value) as? [String: Any], let host = host(item.name) else {
            chunk.dropped += 1
            return
        }
        let owner = (tracker["owner"] as? [String: Any])?["name"] as? String
            ?? owners[item.name].flatMap(JSONScan.value) as? String
        let owned = owner.map { entity($0, "domains") } ?? []
        var base = NetworkFilter()
        base.loadType = "third-party"
        base.excluded = Set(owned.compactMap(self.host) + [host]).sorted()
        let blocks = tracker["default"] as? String == "block"
        if blocks {
            var filter = base
            filter.host = host
            filter.isHostAnchored = true
            filter.urlFilter = RuleBuilder.hostFilter(host)
            lowering.lower(filter, into: &chunk.lowered)
        }
        for rule in tracker["rules"] as? [[String: Any]] ?? [] {
            add(rule, base: base, trackerBlocks: blocks, to: &chunk)
        }
    }

    private func add(
        _ rule: [String: Any], base: NetworkFilter, trackerBlocks: Bool, to chunk: inout FilterCompiler.Chunk
    ) {
        let action = rule["action"] as? String
        guard let pattern = rule["rule"] as? String, action == nil || action == "ignore" || action == "block",
            let urlFilter = PatternSyntax.regex(pattern)
        else {
            chunk.dropped += 1
            return
        }
        let options = rule["options"] as? [String: Any] ?? [:]
        var exception = base
        exception.urlFilter = urlFilter
        exception.isException = true
        exception.excluded = []
        if action == "ignore" {
            if trackerBlocks, limit(&exception, options) { lowering.lower(exception, into: &chunk.lowered) }
            return
        }
        if !trackerBlocks {
            var filter = base
            filter.urlFilter = urlFilter
            filter.isHostAnchored = true
            guard limit(&filter, options) else { return }
            lowering.lower(filter, into: &chunk.lowered)
        }
        if let exceptions = rule["exceptions"] as? [String: Any], limit(&exception, exceptions) {
            lowering.lower(exception, into: &chunk.lowered)
        }
    }

    private func limit(_ filter: inout NetworkFilter, _ options: [String: Any]) -> Bool {
        if let domains = options["domains"] as? [String] {
            filter.included = domains.compactMap(host)
            if filter.included.isEmpty { return false }
        }
        if let types = options["types"] as? [String] {
            filter.types = types.compactMap(ResourceMask.init(name:)).reduce([]) { $0.union($1) }
            filter.hasTypes = true
            if filter.types.isEmpty { return false }
        }
        return true
    }

    private func add(service bytes: Bytes, to chunk: inout FilterCompiler.Chunk) {
        guard let service = JSONScan.value(bytes) as? [String: Any] else { return }
        for company in service.keys.sorted() {
            guard let sites = service[company] as? [String: Any] else { continue }
            var blocked: Set<String> = []
            var owned = Set(entity(company, "properties").compactMap(host))
            for (site, value) in sites {
                guard let domains = value as? [String] else { continue }
                if let home = URL(string: site)?.host(percentEncoded: false).flatMap(host) {
                    owned.insert(home.hasPrefix("www.") ? String(home.dropFirst(4)) : home)
                }
                for domain in domains {
                    if let domain = host(domain) { blocked.insert(domain) } else { chunk.dropped += 1 }
                }
            }
            owned.formUnion(blocked)
            var filter = NetworkFilter()
            filter.isHostAnchored = true
            filter.loadType = "third-party"
            filter.excluded = owned.sorted()
            for domain in blocked.sorted() {
                filter.host = domain
                filter.urlFilter = RuleBuilder.hostFilter(domain)
                lowering.lower(filter, into: &chunk.lowered)
                chunk.seal()
            }
        }
    }

    private func host(_ text: String) -> String? {
        ContiguousArray(text.utf8).withUnsafeBufferPointer { HostSyntax.host($0[...]) }
    }
}

private enum JSONScan {
    static func value(_ bytes: Bytes) -> Any? {
        try? JSONSerialization.jsonObject(with: Data(bytes), options: .fragmentsAllowed)
    }

    static func object(_ bytes: Bytes, where isWanted: (String) -> Bool = { _ in true }) -> [String: Bytes]? {
        guard bytes.trimmed.first == 123 else { return nil }
        var result: [String: Bytes] = [:]
        let isComplete = parts(bytes) { key, value in
            let name = key.contains(92) ? Self.value(key) as? String : key.dropFirst().dropLast().text
            if let name, isWanted(name) { result[name] = value }
        }
        return isComplete ? result : nil
    }

    @discardableResult
    static func parts(_ bytes: Bytes, _ body: (_ key: Bytes, _ value: Bytes) -> Void) -> Bool {
        var depth = 0
        var isQuoted = false
        var index = bytes.startIndex
        var start = index
        var key = bytes[index..<index]
        while index < bytes.endIndex {
            let byte = bytes[index]
            if isQuoted {
                if byte == 92 { index += 1 } else if byte == 34 { isQuoted = false }
            } else if byte == 34 {
                isQuoted = true
            } else if byte == 91 || byte == 123 {
                depth += 1
                if depth == 1 { start = index + 1 }
            } else if byte == 58, depth == 1 {
                key = bytes[start..<index].trimmed
                start = index + 1
            } else if byte == 93 || byte == 125 || byte == 44 {
                if depth == 1 {
                    let value = bytes[start..<index].trimmed
                    if !value.isEmpty { body(key, value) }
                    start = index + 1
                    key = bytes[start..<start]
                }
                if byte != 44 { depth -= 1 }
            }
            index += 1
        }
        return depth == 0 && !isQuoted
    }
}

private extension PatternSyntax {
    static func regex(_ text: String) -> String? {
        ContiguousArray(text.utf8).withUnsafeBufferPointer { regex($0[...], matchCase: false) }
    }
}

extension FilterCompiler {
    static func split(
        _ compilation: FilterCompilation, subcategories: Set<Subcategory>, maximumRules: Int
    ) -> FilterSplit {
        var result = FilterSplit(data: compilation.data, lists: [:], omitted: [:])
        var rules: [ContentBlocker: [RuleEntry]] = [:]
        var exceptions: [ContentBlocker: [RuleEntry]] = [:]
        var overrides: [ContentBlocker: [RuleEntry]] = [:]
        for subcategory in Subcategory.allCases where subcategories.contains(subcategory) {
            let blocker = subcategory.blocker
            rules[blocker, default: []] += compilation.lists[subcategory] ?? []
            let list = compilation.exceptionLists[subcategory] ?? []
            let end = list.firstIndex { $0.kind == .block } ?? list.count
            let scope = privacyBlockers.contains(blocker) ? .privacyA : blocker
            exceptions[scope, default: []] += list[..<end]
            overrides[scope, default: []] += list[end...]
        }
        func ending(_ blocker: ContentBlocker) -> [RuleEntry] {
            unique((exceptions[blocker] ?? []) + (overrides[blocker] ?? []), in: compilation.data)
        }
        func isSelected(_ blocker: ContentBlocker) -> Bool {
            subcategories.contains { $0.blocker == blocker }
        }
        for blocker in ContentBlocker.allCases where !privacyBlockers.contains(blocker) {
            let part = Part(
                rules[blocker] ?? [], ending: ending(blocker), maximumRules: maximumRules, isSelected: isSelected(blocker)
            )
            result.lists[blocker] = part.rules
            if part.rest.count > 0 { result.omitted[blocker] = part.rest.count }
        }
        let shared = ending(.privacyA)
        let hides = privacyBlockers.flatMap { rules[$0] ?? [] }.filter { $0.kind == .ignore }
        func privacyRules(_ blocker: ContentBlocker) -> [RuleEntry] {
            (rules[blocker] ?? []).filter { $0.kind != .ignore } + hides
        }
        let first = Part(
            privacyRules(.privacyA), ending: shared, maximumRules: maximumRules, isSelected: isSelected(.privacyA)
        )
        let second = Part(
            privacyRules(.privacyB), ending: shared, maximumRules: maximumRules, isSelected: isSelected(.privacyB)
        )
        let third = Part(first.rest + second.rest + hides, ending: shared, maximumRules: maximumRules, isSelected: false)
        result.lists[.privacyA] = first.rules
        result.lists[.privacyB] = second.rules
        result.lists[.privacyC] = third.rules
        if third.rest.count > 0 { result.omitted[.privacyC] = third.rest.count }
        return result
    }

    private static let privacyBlockers: [ContentBlocker] = [.privacyA, .privacyB, .privacyC]

    private static func unique(_ rules: [RuleEntry], in data: Data) -> [RuleEntry] {
        var seen: Set<Fingerprint> = []
        return data.withUnsafeBytes { bytes in
            rules.filter { seen.insert(Fingerprint(UnsafeRawBufferPointer(rebasing: bytes[$0.range]))).inserted }
        }
    }

    private struct Part {
        var rules: [RuleEntry] = []
        var rest: [RuleEntry] = []

        init(_ all: [RuleEntry], ending: [RuleEntry], maximumRules: Int, isSelected: Bool) {
            var generic: [RuleEntry] = []
            var hides: [RuleEntry] = []
            var others: [RuleEntry] = []
            for rule in all {
                switch rule.kind {
                case .ignore: hides.append(rule)
                case .generic: generic.append(rule)
                case .block, .other: others.append(rule)
                }
            }
            if generic.isEmpty { hides = [] }
            let hasBlocks = ending.contains { $0.kind != .ignore }
            if generic.isEmpty, others.isEmpty, !hasBlocks, !isSelected { return }
            let capacity = maximumRules - hides.count - ending.count
            guard capacity >= 0 else {
                rest = generic + others
                return
            }
            let kept = min(others.count, capacity)
            let genericCount = min(generic.count, capacity - kept)
            rest = Array(generic[genericCount...] + others[kept...])
            rules = generic[..<genericCount] + hides + others[..<kept] + ending
        }
    }
}
