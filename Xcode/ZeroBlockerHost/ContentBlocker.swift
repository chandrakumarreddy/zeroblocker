import Foundation

enum ContentBlocker: String, CaseIterable, Identifiable {
    case ads
    case privacyA = "privacy-a"
    case privacyB = "privacy-b"
    case annoyances
    case adult

    var id: String { rawValue }

    var name: String {
        switch self {
        case .ads: "Ads"
        case .privacyA: "Privacy A"
        case .privacyB: "Privacy B"
        case .annoyances: "Annoyances"
        case .adult: "Adult Content"
        }
    }

    var bundleIdentifier: String {
        "\(Bundle.main.bundleIdentifier ?? "").\(rawValue)"
    }
}
