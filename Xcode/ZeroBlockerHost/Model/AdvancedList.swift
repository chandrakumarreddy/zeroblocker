import Foundation

struct AdvancedList: Codable, Equatable, Identifiable, Sendable {
    enum Problem: Error, Equatable {
        case noRules
        case tooLong
    }

    static let maximumSize = 256_000

    let id: UUID
    var name: String
    var text: String
    var scriptlets: [Scriptlet]
    var understood: Int
    var skipped: Int
    var isTrusted = false

    var sourceID: String { Self.sourceID(id) }
    var runsOnEverySite: Bool { scriptlets.contains { $0.domains.isEmpty } }

    mutating func trust() {
        isTrusted = true
    }

    mutating func distrust() {
        isTrusted = false
    }

    static func sourceID(_ id: UUID) -> String { "advanced-\(id.uuidString)" }
}

extension Preferences {
    var trustedScriptlets: [Scriptlet] {
        (advancedLists ?? []).filter(\.isTrusted).flatMap(\.scriptlets)
    }

    func sourceName(_ sourceID: String) -> String? {
        advancedLists?.first { $0.sourceID == sourceID }?.name
            ?? FilterSource.catalogue.first { $0.id == sourceID }?.name
    }
}
