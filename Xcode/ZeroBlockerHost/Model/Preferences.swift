import Foundation

struct Preferences: Codable, Equatable, Sendable {
    var isProtectionOn = true
    var categories: Set<Category> = [.ads, .privacy, .annoyances]
    var subcategories = Set(Subcategory.allCases).subtracting([.regionalAds, .regionalTrackers])
    var customRules: [CustomRule] = []
    var whitelist: [String] = []
    var regions: Set<String>?
    var advancedLists: [AdvancedList]?

    var activeSubcategories: Set<Subcategory> {
        guard isProtectionOn else { return [] }
        return subcategories.filter { categories.contains($0.blocker.category) }
    }

    func isWhitelisted(_ host: String) -> Bool {
        whitelist.contains { Domain.host(host, isWithin: $0) }
    }

    mutating func setWhitelisted(_ isWhitelisted: Bool, host: String) {
        guard self.isWhitelisted(host) != isWhitelisted else { return }
        if isWhitelisted {
            whitelist.append(host)
        } else {
            whitelist.removeAll { Domain.host(host, isWithin: $0) }
        }
    }
}

struct CustomRule: Codable, Equatable, Identifiable, Sendable {
    enum Kind: String, CaseIterable, Codable, Identifiable, Sendable {
        case blockURL
        case hideElement
        case blockCookies

        var id: String { rawValue }

        var name: String {
            switch self {
            case .blockURL: "Block URL"
            case .hideElement: "Hide Element"
            case .blockCookies: "Block Cookies"
            }
        }
    }

    var id = UUID()
    var kind = Kind.blockURL
    var value = ""
    var parameter = ""
    var resourceTypes: Set<ResourceType> = []

    var summary: String {
        switch kind {
        case .blockURL: "Block \(value)"
        case .hideElement: "Hide \(value)"
        case .blockCookies: "Block cookies from \(value)"
        }
    }
}

enum ResourceType: String, CaseIterable, Codable, Identifiable, Sendable {
    case document
    case script
    case image
    case styleSheet = "style-sheet"
    case font
    case media
    case raw
    case popup

    var id: String { rawValue }

    var name: String {
        switch self {
        case .document: "Pages"
        case .script: "Scripts"
        case .image: "Images"
        case .styleSheet: "Style sheets"
        case .font: "Fonts"
        case .media: "Media"
        case .raw: "Data requests"
        case .popup: "Pop-ups"
        }
    }
}

enum Domain {
    static func host(_ host: String, isWithin domain: String) -> Bool {
        host == domain || host.hasSuffix(".\(domain)")
    }

    static func normalized(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let host = URL(string: text.contains("://") ? text : "https://\(text)")?
            .host(percentEncoded: true)?.lowercased()
        else {
            return nil
        }
        let domain = host.hasPrefix("www.") ? String(host.dropFirst(4)) : host
        return domain.wholeMatch(of: /([a-z0-9]([a-z0-9-]*[a-z0-9])?\.)+[a-z0-9-]*[a-z0-9]/) == nil ? nil : domain
    }
}
