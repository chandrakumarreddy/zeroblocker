import Foundation

typealias Bytes = Slice<UnsafeBufferPointer<UInt8>>

extension Slice<UnsafeBufferPointer<UInt8>> {
    var text: String { String(decoding: self, as: UTF8.self) }

    var isASCII: Bool { allSatisfy { $0 < 128 } }

    var trimmed: Bytes {
        var slice = self
        while let first = slice.first, first <= 32 { slice.removeFirst() }
        while let last = slice.last, last <= 32 { slice.removeLast() }
        return slice
    }

    func starts(with text: StaticString) -> Bool {
        guard count >= text.utf8CodeUnitCount else { return false }
        for offset in 0..<text.utf8CodeUnitCount where self[startIndex + offset] != text.utf8Start[offset] {
            return false
        }
        return true
    }

    func ends(with text: StaticString) -> Bool {
        count >= text.utf8CodeUnitCount && suffix(text.utf8CodeUnitCount).starts(with: text)
    }
}

enum HostSyntax {
    static let anchor = "^[^:]+://+([^:/]+\\.)?"

    private static let suffixes = [
        "com", "net", "org", "info", "io", "tv", "me", "cc", "to", "co", "app", "eu", "us", "ca", "de", "fr", "it",
        "es", "pt", "nl", "be", "ch", "at", "pl", "cz", "se", "no", "dk", "fi", "ie", "ru", "ua", "gr", "hu", "ro",
        "in", "jp", "cn", "kr", "id", "co.uk", "co.jp", "co.kr", "co.in", "com.au", "com.br", "com.mx", "com.tr",
        "com.ar", "co.nz", "co.za", "com.tw", "com.hk", "com.sg",
    ]

    static func isHostByte(_ byte: UInt8) -> Bool {
        switch byte {
        case 97...122, 48...57, 45, 46, 95: true
        default: false
        }
    }

    static func isLetter(_ byte: UInt8) -> Bool { (97...122).contains(byte | 32) }

    static func host(_ bytes: Bytes) -> String? {
        guard let first = bytes.first, let last = bytes.last, first != 46, last != 46 else { return nil }
        if bytes.isASCII {
            guard bytes.allSatisfy({ isHostByte($0) || (65...90).contains($0) }) else { return nil }
            let text = bytes.contains { (65...90).contains($0) } ? bytes.text.lowercased() : bytes.text
            return text.contains("..") ? nil : text
        }
        guard bytes.allSatisfy({ $0 >= 128 || isHostByte($0 | 32) || isHostByte($0) }),
            let host = URL(string: "https://\(bytes.text)")?.host(percentEncoded: false)?.lowercased(),
            host.utf8.allSatisfy(isHostByte)
        else { return nil }
        return host
    }

    static func domain(_ bytes: Bytes) -> String? {
        if bytes.ends(with: ".*") {
            return host(bytes.dropLast(2)).map { "\($0).*" }
        }
        return host(bytes.starts(with: "*.") ? bytes.dropFirst(2) : bytes)
    }

    static func expanded(_ domains: [String]) -> [String] {
        guard domains.contains(where: { $0.hasSuffix(".*") }) else { return domains }
        return domains.flatMap { domain in
            domain.hasSuffix(".*") ? suffixes.map { domain.dropLast() + $0 } : [domain]
        }
    }

    static func covers(_ parent: String, _ domain: String) -> Bool {
        domain == parent || (domain.utf8.count > parent.utf8.count && domain.hasSuffix(".\(parent)"))
    }

    static func hasListedParent(_ host: String, where isListed: (String) -> Bool) -> Bool {
        var rest = host[...]
        while let dot = rest.firstIndex(of: ".") {
            rest = rest[rest.index(after: dot)...]
            if isListed(String(rest)) { return true }
        }
        return false
    }

    static func frameFilter(_ domain: String) -> String {
        guard domain.hasSuffix(".*") else { return RuleBuilder.hostFilter(domain) }
        return "\(anchor)\(RuleBuilder.escaped(String(domain.dropLast(2))))\\.[^./:]+(\\.[^./:]+)?[:/]"
    }
}

struct DomainScope: Hashable, Sendable {
    var included: [String] = []
    var exact: [String] = []
    var excluded: [String] = []

    var ifDomain: [String]? {
        included.isEmpty && exact.isEmpty ? nil : included.map { "*\($0)" } + exact
    }

    var unlessDomain: [String]? {
        excluded.isEmpty ? nil : excluded.map { "*\($0)" }
    }

    var key: String {
        "\(included.joined(separator: ","))|\(exact.joined(separator: ","))|\(excluded.joined(separator: ","))"
    }

    init() {}

    init?(included: [String], excluded: [String], keepsEntities: Bool = false) {
        guard !included.isEmpty else {
            let domains = keepsEntities ? excluded : HostSyntax.expanded(excluded)
            self.excluded = domains.count > 1 ? Set(domains).sorted() : domains
            return
        }
        guard !excluded.isEmpty else {
            let domains = keepsEntities ? included : HostSyntax.expanded(included)
            self.included = domains.count > 1 ? Set(domains).sorted() : domains
            return
        }
        let removed = HostSyntax.expanded(excluded)
        for domain in Set(HostSyntax.expanded(included)).sorted() {
            if removed.contains(where: { HostSyntax.covers($0, domain) }) { continue }
            if removed.contains(where: { HostSyntax.covers(domain, $0) }) {
                exact.append(domain)
                let www = "www.\(domain)"
                if !removed.contains(where: { HostSyntax.covers($0, www) }) { exact.append(www) }
            } else {
                self.included.append(domain)
            }
        }
        if self.included.isEmpty && exact.isEmpty { return nil }
    }
}

enum PatternSyntax {
    private static func isSpecial(_ byte: UInt8) -> Bool {
        switch byte {
        case 92, 94, 36, 46, 124, 63, 42, 43, 40, 41, 91, 93, 123, 125: true
        default: false
        }
    }

    static func filter(_ pattern: Bytes, matchCase: Bool) -> String? {
        var body = pattern
        var output: [UInt8] = []
        output.reserveCapacity(pattern.count + 48)
        var inHost = false
        if body.starts(with: "||") {
            body = body.dropFirst(2)
            if body.first == 42 || body.first == 46 {
                body = body.first == 42 ? body.dropFirst() : body
                output.append(contentsOf: "^[^:]+://+[^/]*".utf8)
            } else {
                output.append(contentsOf: HostSyntax.anchor.utf8)
            }
            inHost = true
        } else if body.first == 124 {
            body = body.dropFirst()
            output.append(94)
        } else {
            while body.first == 42 { body = body.dropFirst() }
        }
        var isEndAnchored = false
        if body.last == 124 {
            body = body.dropLast()
            isEndAnchored = true
        } else {
            while body.last == 42 { body = body.dropLast() }
        }
        guard !body.isEmpty else { return nil }
        let separator = matchCase ? "[^a-zA-Z0-9_.%-]" : "[^a-z0-9_.%-]"
        var index = body.startIndex
        while index < body.endIndex {
            let byte = body[index]
            let isLast = index + 1 == body.endIndex
            switch byte {
            case 42:
                if output.suffix(2) != [46, 42] { output.append(contentsOf: [46, 42]) }
                inHost = false
            case 94:
                if inHost {
                    output.append(contentsOf: "[:/]".utf8)
                    inHost = false
                } else if isLast {
                    output.append(contentsOf: (isEndAnchored ? "\(separator)?" : "(\(separator).*)?$").utf8)
                } else {
                    output.append(contentsOf: separator.utf8)
                }
            case 65...90:
                output.append(matchCase && !inHost ? byte : byte | 32)
            case 128...:
                if inHost {
                    let end = body[index...].firstIndex { $0 < 128 && !HostSyntax.isHostByte($0 | 32) } ?? body.endIndex
                    var start = index
                    while start > body.startIndex, body[start - 1] != 47 { start -= 1 }
                    guard let host = HostSyntax.host(body[start..<end]) else { return nil }
                    output = Array((HostSyntax.anchor + RuleBuilder.escaped(host)).utf8)
                    index = end
                    continue
                }
                output.append(contentsOf: String(format: "%%%02x", byte).utf8)
            case 0...32:
                return nil
            default:
                if byte == 47 || byte == 58 || byte == 63 { inHost = false }
                if isSpecial(byte) { output.append(92) }
                output.append(byte)
            }
            index += 1
        }
        if isEndAnchored { output.append(36) }
        return String(decoding: output, as: UTF8.self)
    }

    static func regex(_ bytes: Bytes, matchCase: Bool) -> String? {
        var output: [UInt8] = []
        var depth = 0
        var canRepeat = false
        var index = bytes.startIndex
        let word = matchCase ? "a-zA-Z0-9_" : "a-z0-9_"
        func byte(_ offset: Int) -> UInt8? {
            index + offset < bytes.endIndex ? bytes[index + offset] : nil
        }
        while let current = byte(0) {
            switch current {
            case 128..., 0..<32, 124, 123, 125, 93:
                return nil
            case 92:
                guard let next = byte(1), next < 128 else { return nil }
                switch next {
                case 100: output.append(contentsOf: "[0-9]".utf8)
                case 68: output.append(contentsOf: "[^0-9]".utf8)
                case 119: output.append(contentsOf: "[\(word)]".utf8)
                case 87: output.append(contentsOf: "[^\(word)]".utf8)
                case 48...57, 65...90, 97...122: return nil
                default:
                    if isSpecial(next) { output.append(92) }
                    output.append(next)
                }
                index += 1
                canRepeat = true
            case 94:
                guard output.isEmpty else { return nil }
                output.append(current)
                canRepeat = false
            case 36:
                guard index + 1 == bytes.endIndex, depth == 0 else { return nil }
                output.append(current)
            case 40:
                if byte(1) == 63 {
                    guard byte(2) == 58 else { return nil }
                    index += 2
                }
                guard byte(1) != 41 else { return nil }
                output.append(current)
                depth += 1
                canRepeat = false
            case 41:
                guard depth > 0 else { return nil }
                output.append(current)
                depth -= 1
                canRepeat = true
            case 42, 43, 63:
                guard canRepeat else { return nil }
                output.append(current)
                if byte(1) == 63 { index += 1 }
                canRepeat = false
            case 91:
                guard let end = characterClass(bytes[index...], word: word, into: &output) else { return nil }
                index = end
                canRepeat = true
            default:
                output.append(current)
                canRepeat = true
            }
            index += 1
        }
        guard depth == 0, output.contains(where: { HostSyntax.isLetter($0) || (48...57).contains($0) }) else {
            return nil
        }
        return String(decoding: output, as: UTF8.self)
    }

    private static func characterClass(_ bytes: Bytes, word: String, into output: inout [UInt8]) -> Int? {
        var index = bytes.startIndex + 1
        output.append(91)
        if index < bytes.endIndex, bytes[index] == 94 {
            output.append(94)
            index += 1
        }
        var isEmpty = true
        var previous: UInt8?
        var isRange = false
        while index < bytes.endIndex {
            var current = bytes[index]
            guard current >= 32, current < 128 else { return nil }
            if current == 93 {
                if isRange { output.append(contentsOf: [92, 45]) }
                output.append(93)
                return isEmpty ? nil : index
            }
            isEmpty = false
            if current == 45, previous != nil, !isRange {
                isRange = true
                index += 1
                continue
            }
            if current == 92 {
                index += 1
                guard index < bytes.endIndex else { return nil }
                current = bytes[index]
                if current == 100 || current == 119 {
                    guard !isRange else { return nil }
                    output.append(contentsOf: current == 100 ? "0-9".utf8 : word.utf8)
                    previous = nil
                    index += 1
                    continue
                }
                guard !HostSyntax.isLetter(current), !(48...57).contains(current), current < 128 else { return nil }
            }
            if isRange {
                guard let start = previous, start <= current else { return nil }
                output.append(45)
            }
            if current == 91 || current == 92 || current == 94 || current == 45 { output.append(92) }
            output.append(current)
            previous = isRange ? nil : current
            isRange = false
            index += 1
        }
        return nil
    }
}

struct SelectorSyntax {
    private static let plain: Set<String> = [
        "first-child", "last-child", "only-child", "first-of-type", "last-of-type", "only-of-type", "empty", "root",
        "hover", "active", "focus", "focus-within", "focus-visible", "checked", "disabled", "enabled", "link",
        "visited", "any-link", "target", "before", "after", "first-line", "first-letter", "placeholder-shown",
        "required", "optional", "read-only", "read-write", "defined", "fullscreen",
    ]
    private static let nested: Set<String> = ["not", "is", "where", "has"]
    private static let counted: Set<String> = ["nth-child", "nth-last-child", "nth-of-type", "nth-last-of-type"]

    private let bytes: Bytes
    private var index: Int

    static func isValid(_ bytes: Bytes) -> Bool {
        var parser = SelectorSyntax(bytes: bytes, index: bytes.startIndex)
        return parser.list(isNested: false, isRelative: false, insideHas: false) && parser.index == bytes.endIndex
    }

    private var current: UInt8? { index < bytes.endIndex ? bytes[index] : nil }

    private mutating func skipSpaces() -> Bool {
        let start = index
        while let byte = current, byte == 32 || byte == 9 { index += 1 }
        return index > start
    }

    private mutating func identifier() -> Bool {
        let start = index
        if current == 45 { index += 1 }
        guard let first = current,
            HostSyntax.isLetter(first) || first == 95 || first >= 128 || first == 92 || (first == 45 && index > start)
        else { return false }
        while let byte = current {
            if byte == 92 {
                guard index + 1 < bytes.endIndex, bytes[index + 1] >= 32 else { return false }
                index += 2
            } else if HostSyntax.isLetter(byte) || (48...57).contains(byte) || byte == 95 || byte == 45 || byte >= 128 {
                index += 1
            } else {
                break
            }
        }
        return true
    }

    private mutating func list(isNested: Bool, isRelative: Bool, insideHas: Bool) -> Bool {
        while true {
            _ = skipSpaces()
            if isRelative, let byte = current, byte == 62 || byte == 43 || byte == 126 {
                index += 1
                _ = skipSpaces()
            }
            guard complex(insideHas: insideHas) else { return false }
            if current == 44 {
                index += 1
            } else {
                return isNested ? current == 41 : current == nil
            }
        }
    }

    private mutating func complex(insideHas: Bool) -> Bool {
        while true {
            guard compound(insideHas: insideHas) else { return false }
            let hasSpace = skipSpaces()
            guard let byte = current, byte != 44, byte != 41 else { return true }
            if byte == 62 || byte == 43 || byte == 126 {
                index += 1
                _ = skipSpaces()
            } else if !hasSpace {
                return false
            }
        }
    }

    private mutating func compound(insideHas: Bool) -> Bool {
        let start = index
        if current == 42 {
            index += 1
        } else if let byte = current, byte != 46, byte != 35, byte != 91, byte != 58 {
            guard identifier() else { return false }
        }
        while let byte = current {
            switch byte {
            case 46, 35:
                index += 1
                guard identifier() else { return false }
            case 91:
                guard attribute() else { return false }
            case 58:
                guard pseudo(insideHas: insideHas) else { return false }
            default:
                return index > start
            }
        }
        return index > start
    }

    private mutating func attribute() -> Bool {
        index += 1
        _ = skipSpaces()
        guard identifier() else { return false }
        _ = skipSpaces()
        if current == 93 {
            index += 1
            return true
        }
        if let byte = current, [42, 94, 36, 126, 124].contains(byte) { index += 1 }
        guard current == 61 else { return false }
        index += 1
        _ = skipSpaces()
        if let quote = current, quote == 34 || quote == 39 {
            index += 1
            while let byte = current, byte != quote {
                guard byte >= 32 else { return false }
                index += byte == 92 ? 2 : 1
            }
            guard current == quote else { return false }
            index += 1
        } else if !identifier() {
            return false
        }
        if skipSpaces() || current != 93, let flag = current, flag | 32 == 105 || flag | 32 == 115 {
            index += 1
            _ = skipSpaces()
        }
        guard current == 93 else { return false }
        index += 1
        return true
    }

    private mutating func pseudo(insideHas: Bool) -> Bool {
        index += 1
        if current == 58 { index += 1 }
        let start = index
        guard identifier() else { return false }
        let name = bytes[start..<index].text.lowercased()
        guard current == 40 else { return Self.plain.contains(name) }
        index += 1
        if Self.nested.contains(name) {
            if name == "has", insideHas { return false }
            guard list(isNested: true, isRelative: name == "has", insideHas: insideHas || name == "has") else {
                return false
            }
        } else if Self.counted.contains(name) {
            let start = index
            while let byte = current, byte != 41 { index += 1 }
            guard Self.isCount(bytes[start..<index].text) else { return false }
        } else {
            return false
        }
        guard current == 41 else { return false }
        index += 1
        return true
    }

    private static func isCount(_ text: String) -> Bool {
        let value = text.lowercased().filter { $0 != " " }
        if value == "odd" || value == "even" { return true }
        let parts = value.split(separator: "n", maxSplits: 1, omittingEmptySubsequences: false)
        func isInteger(_ text: Substring) -> Bool { Int(text) != nil }
        if parts.count == 1 { return isInteger(parts[0]) }
        return (["", "-", "+"].contains(parts[0]) || isInteger(parts[0]))
            && (parts[1].isEmpty || (parts[1].first == "+" || parts[1].first == "-") && isInteger(parts[1]))
    }
}
