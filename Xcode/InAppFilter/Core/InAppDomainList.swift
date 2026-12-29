import Foundation

enum InAppListFormat: String, Codable, Sendable {
    case duckDuckGo
    case adGuardDNS
    case hosts
}

enum InAppDomainList {
    static func parse(data: Data, format: InAppListFormat) -> (blocked: [String], allowed: [String]) {
        var blocked: Set<String> = []
        var allowed: Set<String> = []
        switch format {
        case .duckDuckGo:
            let list = try? JSONDecoder().decode(TrackerData.self, from: data)
            for (domain, tracker) in list?.trackers ?? [:] where tracker.default == "block" {
                if let domain = normalized(domain) { blocked.insert(domain) }
            }
        case .adGuardDNS:
            forEachLine(in: data) { line in
                if line.hasPrefix("@@") {
                    if let domain = domain(inRule: line.dropFirst(2)) { allowed.insert(domain) }
                } else if line.hasPrefix("||") {
                    if let domain = domain(inRule: line) { blocked.insert(domain) }
                } else {
                    blocked.formUnion(hosts(in: line))
                }
            }
        case .hosts:
            forEachLine(in: data) { blocked.formUnion(hosts(in: $0)) }
        }
        return (blocked.sorted(), allowed.sorted())
    }

    static func normalized(_ host: some StringProtocol) -> String? {
        let name = host.lowercased()
        guard name.utf8.count <= 253 else { return nil }
        let labels = name.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false)
        guard labels.count > 1, let last = labels.last,
              labels.allSatisfy({ (1...63).contains($0.count) && $0.allSatisfy(isHostByte) }),
              !last.allSatisfy({ (0x30...0x39).contains($0) }),
              name != "localhost.localdomain"
        else {
            return nil
        }
        return name
    }

    private struct TrackerData: Decodable {
        struct Tracker: Decodable {
            var `default`: String?
        }

        var trackers: [String: Tracker]
    }

    private static func forEachLine(in data: Data, _ body: (Substring) -> Void) {
        for line in data.split(whereSeparator: { $0 == 0x0A || $0 == 0x0D }) {
            let text = String(decoding: line, as: UTF8.self)
            let trimmed = text[...].trimmingSpaces()
            guard let first = trimmed.first, first != "!", first != "#" else { continue }
            body(trimmed)
        }
    }

    private static func domain(inRule rule: Substring) -> String? {
        let parts = rule.split(separator: "$", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 1 || parts[1] == "important" else { return nil }
        var host = parts[0]
        while host.first == "|" { host.removeFirst() }
        if host.last == "|" { host.removeLast() }
        guard host.last == "^" else { return nil }
        return normalized(host.dropLast())
    }

    private static func hosts(in line: Substring) -> [String] {
        let fields = line.split(whereSeparator: \.isWhitespace).prefix { !$0.hasPrefix("#") }
        guard let first = fields.first else { return [] }
        if fields.count == 1 { return [normalized(first)].compactMap { $0 } }
        guard ["0.0.0.0", "127.0.0.1", "::", "::1"].contains(first) else { return [] }
        return fields.dropFirst().compactMap { normalized($0) }
    }

    private static func isHostByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 0x30...0x39, 0x61...0x7A, UInt8(ascii: "-"), UInt8(ascii: "_"): true
        default: false
        }
    }
}

private extension Substring {
    func trimmingSpaces() -> Substring {
        var text = self
        while text.first?.isWhitespace == true { text.removeFirst() }
        while text.last?.isWhitespace == true { text.removeLast() }
        return text
    }
}
