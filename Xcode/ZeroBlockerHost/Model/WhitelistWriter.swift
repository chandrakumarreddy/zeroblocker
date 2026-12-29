import Foundation

struct WhitelistWriter: Sendable {
    enum Result: Equatable, Sendable {
        case changed
        case notNeeded
        case failed
    }

    private static let prefix = Data(#"{"action":{"type":"ignore-previous-rules"}"#.utf8)
    private static let inactiveMarker = Data("^zeroblocker-off://".utf8)

    let directory: URL

    func update(_ blocker: ContentBlocker, from old: [String], to new: [String]) -> Result {
        let url = directory.appendingPathComponent(blocker.fileName)
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.last == UInt8(ascii: "]") else {
            return .failed
        }
        if data.count < 512, data.range(of: Self.inactiveMarker) != nil { return .notNeeded }
        do {
            let end = endOfRules(in: data, whitelist: Set((old + new).map { "*\($0)" }))
            try replaceTail(of: url, from: end, with: tail(for: new, isFirst: end <= 1))
            return .changed
        } catch {
            return .failed
        }
    }

    private func endOfRules(in data: Data, whitelist: Set<String>) -> Int {
        var end = data.count - 1
        while let start = data.range(of: Self.prefix, options: .backwards, in: 0 ..< end)?.lowerBound,
              let rule = try? JSONDecoder().decode(SafariRule.self, from: data[start ..< end]),
              let domains = rule.trigger.ifDomain, whitelist.isSuperset(of: domains),
              rule.trigger == .init(urlFilter: ".*", ifDomain: domains) {
            end = start > 1 ? start - 1 : start
        }
        return end
    }

    private func tail(for whitelist: [String], isFirst: Bool) throws -> Data {
        guard !whitelist.isEmpty else { return Data("]".utf8) }
        let rule = SafariRule(
            trigger: .init(urlFilter: ".*", ifDomain: whitelist.map { "*\($0)" }),
            action: .init(type: "ignore-previous-rules")
        )
        return try Data((isFirst ? "" : ",").utf8) + RuleBuilder.encoded([rule]).dropFirst()
    }

    private func replaceTail(of url: URL, from offset: Int, with tail: Data) throws {
        let copy = directory.appendingPathComponent(".\(url.lastPathComponent).\(UUID().uuidString)")
        try FileManager.default.copyItem(at: url, to: copy)
        do {
            let file = try FileHandle(forWritingTo: copy)
            defer { try? file.close() }
            try file.truncate(atOffset: UInt64(offset))
            try file.seekToEnd()
            try file.write(contentsOf: tail)
            _ = try FileManager.default.replaceItemAt(url, withItemAt: copy)
        } catch {
            try? FileManager.default.removeItem(at: copy)
            throw error
        }
    }
}
