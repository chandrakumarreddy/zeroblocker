import Foundation

struct FilterSplit: Sendable {
    var rules: [ContentBlocker: [SafariRule]]
    var omitted: [ContentBlocker: Int]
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
        var line: Int32
    }

    fileprivate struct Chunk: Sendable {
        var rules: [Lowered] = []
        var cosmetics: [CosmeticFilter] = []
        var scriptlets: [ScriptletFilter] = []
        var disabled: [String] = []
        var disabledLines: [Int32: String] = [:]
        var dropped = 0
    }

    let options: FilterOptions

    init(options: FilterOptions = FilterOptions()) {
        self.options = options
    }

    func compile(_ inputs: [FilterInput]) -> FilterCompilation {
        let marksLines = inputs.contains { $0.format == .adblock && $0.data.range(of: Data("badfilter".utf8)) != nil }
        let parsed = inputs.map { parse($0, marksLines: marksLines) }
        let disabled = Set(parsed.flatMap { $0.flatMap(\.disabled) })
        var compilation = FilterCompilation()
        var seen: Set<SafariRule> = []
        var important: [Subcategory: [SafariRule]] = [:]
        var importantExceptions: [Subcategory: [SafariRule]] = [:]
        var seenExceptions: [Subcategory: Set<SafariRule>] = [:]
        seen.reserveCapacity(parsed.reduce(0) { $0 + $1.reduce(0) { $0 + $1.rules.count } })
        let hiding = CosmeticLowering(chunks: parsed)

        for (index, input) in inputs.enumerated() {
            let chunks = parsed[index]
            var rules = compilation.rules[input.subcategory] ?? []
            compilation.rules[input.subcategory] = nil
            var exceptions = compilation.exceptions[input.subcategory] ?? []
            var count = 0
            var hosts: Set<String> = []
            for chunk in chunks {
                for item in chunk.rules where item.host != nil && item.placement == .rule {
                    hosts.insert(item.host!)
                }
            }
            for chunk in chunks {
                for item in chunk.rules {
                    if !disabled.isEmpty, let signature = chunk.disabledLines[item.line], disabled.contains(signature) {
                        continue
                    }
                    if let host = item.host, item.placement == .rule, disabled.isEmpty,
                        HostSyntax.hasListedParent(host, in: hosts)
                    {
                        continue
                    }
                    let isNew = seen.insert(item.rule).inserted
                    if isNew { count += 1 }
                    switch item.placement {
                    case .rule:
                        if isNew { rules.append(item.rule) }
                    case .importantRule:
                        if isNew { important[input.subcategory, default: []].append(item.rule) }
                    case .exception, .genericHideException, .importantException:
                        guard seenExceptions[input.subcategory, default: []].insert(item.rule).inserted else { continue }
                        switch item.placement {
                        case .genericHideException: rules.append(item.rule)
                        case .importantException:
                            importantExceptions[input.subcategory, default: []].append(item.rule)
                        default: exceptions.append(item.rule)
                        }
                    }
                }
            }
            for rule in hiding.rules[index] where seen.insert(rule).inserted {
                rules.append(rule)
                count += 1
            }
            if !rules.isEmpty { compilation.rules[input.subcategory] = rules }
            if !exceptions.isEmpty { compilation.exceptions[input.subcategory] = exceptions }
            compilation.ruleCounts[input.sourceID, default: 0] += count
            let dropped = chunks.reduce(0) { $0 + $1.dropped }
            if dropped > 0 { compilation.droppedCounts[input.sourceID, default: 0] += dropped }
        }
        for (subcategory, rules) in important {
            compilation.exceptions[subcategory, default: []] += rules
        }
        for (subcategory, rules) in importantExceptions {
            compilation.exceptions[subcategory, default: []] += rules
        }
        compilation.scriptlets = scriptlets(parsed, inputs)
        return compilation
    }

    private func parse(_ input: FilterInput, marksLines: Bool) -> [Chunk] {
        switch input.format {
        case .duckDuckGo: return [TrackerListParser().duckDuckGo(input.data)]
        case .disconnect: return [TrackerListParser().disconnect(input.data)]
        case .hosts, .adblock: break
        }
        return input.data.withUnsafeBytes { raw in
            let lines = SharedLines(
                values: input.format == .adblock
                    ? AdblockParser.lines(raw.bindMemory(to: UInt8.self)[...])
                    : raw.bindMemory(to: UInt8.self)[...].split { $0 == 10 || $0 == 13 }
            )
            let size = 2_000
            let isAdblock = input.format == .adblock
            return concurrentMap((lines.values.count + size - 1) / size) { index in
                let range = index * size..<min((index + 1) * size, lines.values.count)
                return isAdblock ? adblock(lines, range, marksLines: marksLines) : hosts(lines, range)
            }
        }
    }

    private var lowering: NetworkLowering { NetworkLowering(supportsFrameURL: options.supportsFrameURL) }

    private func adblock(_ lines: SharedLines, _ range: Range<Int>, marksLines: Bool) -> Chunk {
        let lowering = lowering
        var chunk = Chunk()
        chunk.rules.reserveCapacity(range.count)
        for index in range {
            let line = lines.values[index]
            switch AdblockParser.parse(line) {
            case .ignored: break
            case .dropped: chunk.dropped += 1
            case .disabling(let signature): chunk.disabled.append(signature)
            case .cosmetic(let filter): chunk.cosmetics.append(filter)
            case .scriptlet(let filter): chunk.scriptlets.append(filter)
            case .network(let filter):
                let count = chunk.rules.count
                lowering.lower(filter, line: Int32(index), into: &chunk.rules)
                if chunk.rules.count == count {
                    chunk.dropped += 1
                } else if marksLines {
                    chunk.disabledLines[Int32(index)] = AdblockParser.signature(line)
                }
            }
        }
        return chunk
    }

    private func hosts(_ lines: SharedLines, _ range: Range<Int>) -> Chunk {
        var chunk = Chunk()
        chunk.rules.reserveCapacity(range.count)
        for index in range {
            let line = lines.values[index].prefix { $0 != 35 && $0 != 33 }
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
                chunk.rules.append(Lowered(
                    rule: SafariRule(
                        trigger: .init(urlFilter: RuleBuilder.hostFilter(host)),
                        action: .init(type: "block")
                    ),
                    placement: .rule,
                    host: host,
                    line: Int32(index)
                ))
            }
        }
        return chunk
    }

    private func scriptlets(_ parsed: [[Chunk]], _ inputs: [FilterInput]) -> [Scriptlet] {
        let exceptions = parsed.flatMap { $0.flatMap { $0.scriptlets.filter(\.isException) } }
        var seen: Set<Scriptlet> = []
        var result: [Scriptlet] = []
        for (index, input) in inputs.enumerated() {
            for filter in parsed[index].lazy.flatMap(\.scriptlets) where !filter.isException {
                let matching = exceptions.filter {
                    $0.name.isEmpty || ($0.name == filter.name && ($0.arguments.isEmpty || $0.arguments == filter.arguments))
                }
                if matching.contains(where: { $0.included.isEmpty }) { continue }
                let excluded = Set(filter.excluded + matching.flatMap(\.included))
                let included = filter.included.filter { domain in
                    !excluded.contains { HostSyntax.covers($0, domain) }
                }
                if included.isEmpty, !filter.included.isEmpty { continue }
                var scriptlet = Scriptlet(
                    name: filter.name, arguments: filter.arguments, domains: included,
                    excludedDomains: excluded.sorted(), sourceID: ""
                )
                guard seen.insert(scriptlet).inserted else { continue }
                scriptlet.sourceID = input.sourceID
                result.append(scriptlet)
            }
        }
        return result
    }
}

private struct SharedLines: @unchecked Sendable {
    let values: [Bytes]
}

private struct SharedSlots<Value>: @unchecked Sendable {
    let slots: UnsafeMutableBufferPointer<Value?>
}

private func concurrentMap<Value: Sendable>(_ count: Int, _ transform: @Sendable (Int) -> Value) -> [Value] {
    guard count > 1 else { return (0..<count).map(transform) }
    let slots = UnsafeMutableBufferPointer<Value?>.allocate(capacity: count)
    slots.initialize(repeating: nil)
    defer {
        slots.deinitialize()
        slots.deallocate()
    }
    let shared = SharedSlots(slots: slots)
    DispatchQueue.concurrentPerform(iterations: count) { shared.slots[$0] = transform($0) }
    return slots.map { $0! }
}

private struct NetworkLowering: Sendable {
    let supportsFrameURL: Bool

    func lower(_ filter: NetworkFilter, line: Int32, into output: inout [FilterCompiler.Lowered]) {
        if !filter.methods.isEmpty, !supportsFrameURL { return }
        let action = SafariRule.Action(type: filter.isException ? "ignore-previous-rules" : "block")
        let placement: FilterCompiler.Placement = filter.isException
            ? (filter.isImportant ? .importantException : .exception)
            : (filter.isImportant ? .importantRule : .rule)
        if filter.isWholeHost {
            output.append(.init(
                rule: SafariRule(trigger: .init(urlFilter: filter.urlFilter), action: action),
                placement: placement, host: filter.host, line: line
            ))
            return
        }
        guard let scope = DomainScope(included: filter.included, excluded: filter.excluded) else { return }
        let trigger = SafariRule.Trigger(
            urlFilter: filter.urlFilter, isCaseSensitive: filter.isCaseSensitive ? true : nil
        )
        func append(_ trigger: SafariRule.Trigger, _ placement: FilterCompiler.Placement) {
            output.append(.init(
                rule: SafariRule(trigger: trigger, action: action), placement: placement, host: nil, line: line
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

private struct CosmeticLowering {
    var rules: [[SafariRule]] = []

    init(chunks: [[FilterCompiler.Chunk]]) {
        var exceptions: [String: [CosmeticFilter]] = [:]
        for filter in chunks.lazy.joined().flatMap(\.cosmetics) where filter.isException {
            exceptions[filter.selector, default: []].append(filter)
        }
        var seen: Set<String> = []
        for input in chunks {
            var order: [String] = []
            var groups: [String: (scope: DomainScope, selectors: [String])] = [:]
            for filter in input.lazy.flatMap(\.cosmetics) where !filter.isException {
                var excluded = filter.excluded
                if let matching = exceptions[filter.selector] {
                    if matching.contains(where: { $0.included.isEmpty && $0.excluded.isEmpty }) { continue }
                    excluded += matching.flatMap(\.included)
                }
                guard let scope = DomainScope(included: filter.included, excluded: excluded) else { continue }
                let key = scope.key
                guard seen.insert("\(key)\n\(filter.selector)").inserted else { continue }
                if groups[key] == nil {
                    order.append(key)
                    groups[key] = (scope, [])
                }
                groups[key]!.selectors.append(filter.selector)
            }
            rules.append(Self.rules(order.map { groups[$0]! }))
        }
    }

    private static func rules(_ groups: [(scope: DomainScope, selectors: [String])]) -> [SafariRule] {
        var order: [(scope: DomainScope, selector: String)] = []
        var positions: [String: Int] = [:]
        for group in groups {
            for start in stride(from: 0, to: group.selectors.count, by: 25) {
                let selector = group.selectors[start..<min(start + 25, group.selectors.count)].joined(separator: ", ")
                let isSpecific = group.scope.ifDomain != nil
                if isSpecific, let position = positions[selector] {
                    order[position].scope.included += group.scope.included
                    order[position].scope.exact += group.scope.exact
                    continue
                }
                if isSpecific { positions[selector] = order.count }
                order.append((group.scope, selector))
            }
        }
        return order.map { item in
            var domains = item.scope.ifDomain
            if let list = domains, list.count > 1 { domains = Set(list).sorted() }
            return SafariRule(
                trigger: .init(
                    urlFilter: ".*", resourceType: ["document"], ifDomain: domains,
                    unlessDomain: item.scope.unlessDomain
                ),
                action: .init(type: "css-display-none", selector: item.selector)
            )
        }
    }
}

private struct TrackerListParser {
    private let lowering = NetworkLowering(supportsFrameURL: false)

    func duckDuckGo(_ data: Data) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let trackers = root["trackers"] as? [String: [String: Any]]
        else {
            chunk.dropped = 1
            return chunk
        }
        let entities = root["entities"] as? [String: [String: Any]] ?? [:]
        let owners = root["domains"] as? [String: String] ?? [:]
        for name in trackers.keys.sorted() {
            guard let tracker = trackers[name], let host = host(name) else {
                chunk.dropped += 1
                continue
            }
            let owner = (tracker["owner"] as? [String: Any])?["name"] as? String ?? owners[name]
            let owned = owner.flatMap { entities[$0]?["domains"] as? [String] } ?? []
            var base = NetworkFilter()
            base.loadType = "third-party"
            base.excluded = Set(owned.compactMap(self.host) + [host]).sorted()
            let blocks = tracker["default"] as? String == "block"
            if blocks {
                var filter = base
                filter.host = host
                filter.isHostAnchored = true
                filter.urlFilter = RuleBuilder.hostFilter(host)
                lowering.lower(filter, line: 0, into: &chunk.rules)
            }
            for rule in tracker["rules"] as? [[String: Any]] ?? [] {
                add(rule, base: base, trackerBlocks: blocks, to: &chunk)
            }
        }
        return chunk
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
            if trackerBlocks, limit(&exception, options) { lowering.lower(exception, line: 0, into: &chunk.rules) }
            return
        }
        if !trackerBlocks {
            var filter = base
            filter.urlFilter = urlFilter
            filter.isHostAnchored = true
            guard limit(&filter, options) else { return }
            lowering.lower(filter, line: 0, into: &chunk.rules)
        }
        if let exceptions = rule["exceptions"] as? [String: Any], limit(&exception, exceptions) {
            lowering.lower(exception, line: 0, into: &chunk.rules)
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

    func disconnect(_ data: Data) -> FilterCompiler.Chunk {
        var chunk = FilterCompiler.Chunk()
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let categories = root["categories"] as? [String: [[String: Any]]]
        else {
            chunk.dropped = 1
            return chunk
        }
        let entities = root["entities"] as? [String: [String: Any]] ?? [:]
        for category in categories.keys.sorted() where category != "Content" {
            for service in categories[category] ?? [] {
                for company in service.keys.sorted() {
                    guard let sites = service[company] as? [String: Any] else { continue }
                    var blocked: Set<String> = []
                    var owned = Set((entities[company]?["properties"] as? [String] ?? []).compactMap(host))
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
                    for domain in blocked.sorted() {
                        var filter = NetworkFilter()
                        filter.host = domain
                        filter.isHostAnchored = true
                        filter.urlFilter = RuleBuilder.hostFilter(domain)
                        filter.loadType = "third-party"
                        filter.excluded = owned.sorted()
                        lowering.lower(filter, line: 0, into: &chunk.rules)
                    }
                }
            }
        }
        return chunk
    }

    private func host(_ text: String) -> String? {
        ContiguousArray(text.utf8).withUnsafeBufferPointer { HostSyntax.host($0[...]) }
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
        var result = FilterSplit(rules: [:], omitted: [:])
        var rules: [ContentBlocker: [SafariRule]] = [:]
        var exceptions: [ContentBlocker: [SafariRule]] = [:]
        var overrides: [ContentBlocker: [SafariRule]] = [:]
        for subcategory in Subcategory.allCases where subcategories.contains(subcategory) {
            let blocker = subcategory.blocker
            rules[blocker, default: []] += compilation.rules[subcategory] ?? []
            let list = compilation.exceptions[subcategory] ?? []
            let end = list.firstIndex { $0.action.type == "block" } ?? list.count
            let scope = privacyBlockers.contains(blocker) ? .privacyA : blocker
            exceptions[scope, default: []] += list[..<end]
            overrides[scope, default: []] += list[end...]
        }
        func ending(_ blocker: ContentBlocker) -> [SafariRule] {
            unique((exceptions[blocker] ?? []) + (overrides[blocker] ?? []))
        }
        func isSelected(_ blocker: ContentBlocker) -> Bool {
            subcategories.contains { $0.blocker == blocker }
        }
        for blocker in ContentBlocker.allCases where !privacyBlockers.contains(blocker) {
            let part = Part(
                rules[blocker] ?? [], ending: ending(blocker), maximumRules: maximumRules, isSelected: isSelected(blocker)
            )
            result.rules[blocker] = part.rules
            if part.rest.count > 0 { result.omitted[blocker] = part.rest.count }
        }
        let shared = ending(.privacyA)
        let hides = privacyBlockers.flatMap { rules[$0] ?? [] }.filter { $0.action.type == ignore }
        func privacyRules(_ blocker: ContentBlocker) -> [SafariRule] {
            (rules[blocker] ?? []).filter { $0.action.type != ignore } + hides
        }
        let first = Part(
            privacyRules(.privacyA), ending: shared, maximumRules: maximumRules, isSelected: isSelected(.privacyA)
        )
        let second = Part(
            privacyRules(.privacyB), ending: shared, maximumRules: maximumRules, isSelected: isSelected(.privacyB)
        )
        let third = Part(first.rest + second.rest + hides, ending: shared, maximumRules: maximumRules, isSelected: false)
        result.rules[.privacyA] = first.rules
        result.rules[.privacyB] = second.rules
        result.rules[.privacyC] = third.rules
        if third.rest.count > 0 { result.omitted[.privacyC] = third.rest.count }
        return result
    }

    private static let privacyBlockers: [ContentBlocker] = [.privacyA, .privacyB, .privacyC]
    private static let ignore = "ignore-previous-rules"

    private static func unique(_ rules: [SafariRule]) -> [SafariRule] {
        var seen: Set<SafariRule> = []
        return rules.filter { seen.insert($0).inserted }
    }

    private struct Part {
        var rules: [SafariRule] = []
        var rest: [SafariRule] = []

        init(_ all: [SafariRule], ending: [SafariRule], maximumRules: Int, isSelected: Bool) {
            var generic: [SafariRule] = []
            var hides: [SafariRule] = []
            var others: [SafariRule] = []
            for rule in all {
                if rule.action.type == FilterCompiler.ignore {
                    hides.append(rule)
                } else if rule.action.type == "css-display-none", rule.trigger.ifDomain == nil {
                    generic.append(rule)
                } else {
                    others.append(rule)
                }
            }
            if generic.isEmpty { hides = [] }
            let hasBlocks = ending.contains { $0.action.type != FilterCompiler.ignore }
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
