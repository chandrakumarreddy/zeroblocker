import Foundation

struct BlockedRequestMatcher: Sendable {
    struct Match: Equatable, Sendable {
        var url: String
        var host: String
        var category: String
    }

    private struct Request {
        var url: String
        var host: String
    }

    private static let key = Array(#""url-filter":""#.utf8)
    private static let ruleStart = Data(#"{"action":"#.utf8)
    private static let ruleEnd = Data("}}".utf8)

    let directory: URL

    func matches(for urls: [String], topHost: String) -> [Match] {
        var pending = urls.compactMap { url -> Request? in
            guard let host = URL(string: url)?.host(percentEncoded: true)?.lowercased() else { return nil }
            return Request(url: url, host: host)
        }
        var matches: [Match] = []
        for blocker in ContentBlocker.allCases where !pending.isEmpty {
            let file = directory.appendingPathComponent(blocker.fileName)
            guard let data = try? Data(contentsOf: file, options: .mappedIfSafe) else { continue }
            let blocked = blockedIndices(of: pending, topHost: topHost, in: data)
            matches += blocked.sorted().map {
                Match(url: pending[$0].url, host: pending[$0].host, category: blocker.category.rawValue)
            }
            pending = pending.indices.filter { !blocked.contains($0) }.map { pending[$0] }
        }
        return matches
    }

    private func blockedIndices(of requests: [Request], topHost: String, in data: Data) -> Set<Int> {
        var requestsByHash: [UInt64: [Int]] = [:]
        for (index, request) in requests.enumerated() {
            for suffix in Self.suffixes(of: request.host) {
                requestsByHash[Self.hash(suffix.utf8), default: []].append(index)
            }
        }
        var blocked: Set<Int> = []
        for (range, hash) in Self.hostRules(in: data, matching: Set(requestsByHash.keys)) {
            guard let rule = Self.rule(around: range, in: data),
                  rule.action.type == "block" || rule.action.type == "ignore-previous-rules",
                  Self.applies(rule.trigger, topHost: topHost),
                  let regex = try? NSRegularExpression(
                      pattern: rule.trigger.urlFilter,
                      options: rule.trigger.isCaseSensitive == true ? [] : .caseInsensitive
                  )
            else {
                continue
            }
            for index in requestsByHash[hash] ?? [] {
                let request = requests[index]
                let isFirstParty = Self.site(request.host) == Self.site(topHost)
                if let types = rule.trigger.loadType, !types.contains(isFirstParty ? "first-party" : "third-party") {
                    continue
                }
                let range = NSRange(request.url.startIndex..., in: request.url)
                guard regex.firstMatch(in: request.url, range: range) != nil else { continue }
                if rule.action.type == "block" {
                    blocked.insert(index)
                } else {
                    blocked.remove(index)
                }
            }
        }
        return blocked
    }

    private static func hostRules(in data: Data, matching hashes: Set<UInt64>) -> [(Range<Int>, UInt64)] {
        data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return [] }
            var found: [(Range<Int>, UInt64)] = []
            var position = 0
            while let match = memmem(base + position, bytes.count - position, key, key.count) {
                let start = base.distance(to: UnsafeRawPointer(match)) + key.count
                guard let quote = memchr(base + start, Int32(UInt8(ascii: "\"")), bytes.count - start) else { break }
                let end = base.distance(to: UnsafeRawPointer(quote))
                if let hash = hostHash(in: bytes[start ..< end]), hashes.contains(hash) {
                    found.append((start ..< end, hash))
                }
                position = end
            }
            return found
        }
    }

    private static func hostHash(in filter: Slice<UnsafeRawBufferPointer>) -> UInt64? {
        let colon = UInt8(ascii: ":"), slash = UInt8(ascii: "/"), backslash = UInt8(ascii: "\\"), dot = UInt8(ascii: ".")
        let end = filter.endIndex
        guard var index = filter.indices.dropLast(3).first(where: {
            filter[$0] == colon && filter[$0 + 1] == slash && filter[$0 + 2] == slash
        }) else {
            return nil
        }
        index += 3
        if index < end, filter[index] == UInt8(ascii: "+") { index += 1 }
        if index < end, filter[index] == UInt8(ascii: "(") {
            guard let close = filter[index...].firstIndex(of: UInt8(ascii: ")")) else { return nil }
            index = close + 1
            if index < end, filter[index] == UInt8(ascii: "?") { index += 1 }
        }
        var hash = hashSeed
        var last: UInt8?
        while index < end {
            let byte = filter[index]
            if byte == backslash, index + 2 < end, filter[index + 1] == backslash, filter[index + 2] == dot {
                last = dot
                index += 3
            } else if isHostByte(byte) {
                last = byte
                index += 1
            } else {
                break
            }
            if let last { hash = combine(hash, last) }
        }
        guard let last, last != dot else { return nil }
        if index < end, [UInt8(ascii: "?"), UInt8(ascii: "*"), UInt8(ascii: "+"), dot].contains(filter[index]) {
            return nil
        }
        return hash
    }

    private static func rule(around range: Range<Int>, in data: Data) -> SafariRule? {
        guard let start = data.range(of: ruleStart, options: .backwards, in: 0 ..< range.lowerBound)?.lowerBound,
              let end = data.range(of: ruleEnd, in: range.upperBound ..< data.count)?.upperBound
        else {
            return nil
        }
        return try? JSONDecoder().decode(SafariRule.self, from: data[start ..< end])
    }

    private static func applies(_ trigger: SafariRule.Trigger, topHost: String) -> Bool {
        func matches(_ domains: [String]) -> Bool {
            domains.contains { domain in
                guard domain.hasPrefix("*") else { return domain == topHost || domain == "www.\(topHost)" }
                return HostMatch.host(topHost, isWithin: String(domain.dropFirst()))
            }
        }
        if let domains = trigger.ifDomain, !matches(domains) { return false }
        if let domains = trigger.unlessDomain, matches(domains) { return false }
        return trigger.ifFrameURL == nil && trigger.requestMethod.map { $0 == "get" } ?? true
    }

    private static func suffixes(of host: String) -> [String] {
        let labels = host.split(separator: ".")
        return labels.indices.map { labels[$0...].joined(separator: ".") }
    }

    private static func site(_ host: String) -> String {
        host.split(separator: ".").suffix(2).joined(separator: ".")
    }

    private static func isHostByte(_ byte: UInt8) -> Bool {
        (0x61 ... 0x7A).contains(byte) || (0x30 ... 0x39).contains(byte) || byte == 0x2D || byte == 0x5F
    }

    private static let hashSeed: UInt64 = 0xCBF2_9CE4_8422_2325

    private static func combine(_ hash: UInt64, _ byte: UInt8) -> UInt64 {
        (hash ^ UInt64(byte)) &* 0x100_0000_01B3
    }

    private static func hash(_ bytes: String.UTF8View) -> UInt64 {
        bytes.reduce(hashSeed, combine)
    }
}
