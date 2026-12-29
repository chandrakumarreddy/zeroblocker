import Foundation

struct ScriptletLog: Sendable {
    struct Item: Equatable, Sendable {
        var host: String
        var name: String
        var sourceID: String
    }

    struct Entry: Codable, Equatable, Sendable {
        var date: Date
        var host: String
        var name: String
        var sourceID: String
    }

    static let capacity = 200

    let url: URL

    init(directory: URL) {
        url = directory.appendingPathComponent("scriptlet-log.json")
    }

    func load() -> [Entry] {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let data = try? Data(contentsOf: url) else { return [] }
        return (try? decoder.decode([Entry].self, from: data)) ?? []
    }

    func append(_ items: [Item], date: Date = .now) throws {
        let entries = load() + items.map {
            Entry(date: date, host: $0.host, name: $0.name, sourceID: $0.sourceID)
        }
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(entries.suffix(Self.capacity)).write(to: url, options: .atomic)
    }
}
