import Foundation

struct ResourceMask: OptionSet, Sendable {
    let rawValue: UInt16

    static let script = Self(rawValue: 1)
    static let image = Self(rawValue: 2)
    static let styleSheet = Self(rawValue: 4)
    static let font = Self(rawValue: 8)
    static let media = Self(rawValue: 16)
    static let fetch = Self(rawValue: 32)
    static let webSocket = Self(rawValue: 64)
    static let ping = Self(rawValue: 128)
    static let other = Self(rawValue: 256)
    static let childDocument = Self(rawValue: 512)
    static let topDocument = Self(rawValue: 1024)
    static let popup = Self(rawValue: 2048)

    static let raw: Self = [.fetch, .webSocket, .ping, .other]
    static let documents: Self = [.childDocument, .topDocument]
    static let standard: Self = [.script, .image, .styleSheet, .font, .media, .raw, .childDocument]
    static let all: Self = [.standard, .topDocument, .popup]

    init(rawValue: UInt16) {
        self.rawValue = rawValue
    }

    init?(name: String) {
        switch name {
        case "script": self = .script
        case "image", "imageset": self = .image
        case "stylesheet", "css": self = .styleSheet
        case "font": self = .font
        case "media": self = .media
        case "xmlhttprequest", "xhr": self = .fetch
        case "websocket": self = .webSocket
        case "ping", "beacon": self = .ping
        case "other": self = .other
        case "subdocument", "sub_frame", "frame": self = .childDocument
        case "document", "doc", "main_frame": self = .topDocument
        case "popup", "popunder": self = .popup
        case "all": self = .all
        default: return nil
        }
    }
}

struct NetworkFilter: Sendable {
    var urlFilter = ".*"
    var host: String?
    var isException = false
    var isImportant = false
    var isHostAnchored = false
    var isCaseSensitive = false
    var hasTypes = false
    var types = ResourceMask.standard
    var loadType: String?
    var methods: [String] = []
    var included: [String] = []
    var excluded: [String] = []
    var hidesNothing = false
    var hidesNothingGeneric = false
    var allowsPage = false

    var isWholeHost: Bool {
        host != nil && !hasTypes && loadType == nil && methods.isEmpty && included.isEmpty && excluded.isEmpty
            && !hidesNothing && !hidesNothingGeneric && !allowsPage
    }
}

struct CosmeticFilter: Sendable {
    var selector: String
    var included: [String]
    var excluded: [String]
    var isException: Bool
}

struct ScriptletFilter: Sendable {
    var name: String
    var arguments: [String]
    var included: [String]
    var excluded: [String]
    var isException: Bool
}

enum AdblockLine: Sendable {
    case ignored
    case dropped
    case disabling(String)
    case network(NetworkFilter)
    case cosmetic(CosmeticFilter)
    case scriptlet(ScriptletFilter)
}

enum AdblockParser {
    private enum Marker {
        case hide(isException: Bool)
        case script(isException: Bool)
        case unsupported
    }

    static func lines(_ bytes: Bytes) -> [Bytes] {
        var lines: [Bytes] = []
        lines.reserveCapacity(bytes.count / 30)
        var conditions: [Bool] = []
        var start = bytes.startIndex
        var skipsNext = false
        while start < bytes.endIndex {
            let end = bytes[start...].firstIndex(of: 10) ?? bytes.endIndex
            let line = bytes[start..<end].trimmed
            start = end + 1
            if line.starts(with: "!#if") {
                conditions.append(Preprocessor.evaluate(line.dropFirst(4).text))
            } else if line.starts(with: "!#else") {
                if let last = conditions.popLast() { conditions.append(!last) }
            } else if line.starts(with: "!#endif") {
                _ = conditions.popLast()
            } else if line.starts(with: "!+") {
                skipsNext = skipsNext || !Preprocessor.allowsSafari(hint: line.text)
            } else if !line.isEmpty, line.first != 33 {
                if !skipsNext, !conditions.contains(false) { lines.append(line) }
                skipsNext = false
            }
        }
        return lines
    }

    static func parse(_ line: Bytes) -> AdblockLine {
        if line.first == 91 {
            return line.starts(with: "[$") ? .dropped : .ignored
        }
        if let (index, length, marker) = marker(in: line) {
            return cosmetic(line, domains: line[..<index], body: line[(index + length)...].trimmed, marker: marker)
        }
        return line.first == 35 ? .ignored : network(line)
    }

    static func selector(in line: Bytes) -> Bytes {
        guard let (index, length, _) = marker(in: line) else { return line }
        return line[(index + length)...].trimmed
    }

    static func signature(_ line: Bytes, removing: String? = nil) -> String {
        guard let (pattern, options) = optionSplit(line) else { return line.text }
        let names = split(options, on: 44).map { $0.trimmed.text }.filter { $0 != removing }.sorted()
        return names.isEmpty ? pattern.text : "\(pattern.text)$\(names.joined(separator: ","))"
    }

    private static func marker(in line: Bytes) -> (Int, Int, Marker)? {
        var index = line.startIndex
        while index < line.endIndex {
            let byte = line[index]
            if byte == 35 {
                let rest = line[index...]
                if rest.starts(with: "##") { return (index, 2, .hide(isException: false)) }
                if rest.starts(with: "#@#") { return (index, 3, .hide(isException: true)) }
                if rest.starts(with: "#%#") { return (index, 3, .script(isException: false)) }
                if rest.starts(with: "#@%#") { return (index, 4, .script(isException: true)) }
                if rest.starts(with: "#?#") || rest.starts(with: "#$#") { return (index, 3, .unsupported) }
                if rest.starts(with: "#@?#") || rest.starts(with: "#@$#") || rest.starts(with: "#$?#") {
                    return (index, 4, .unsupported)
                }
                if rest.starts(with: "#@$?#") { return (index, 5, .unsupported) }
                return nil
            }
            if byte == 36 {
                let rest = line[index...]
                let isMarkup = index > line.startIndex && (rest.starts(with: "$$") || rest.starts(with: "$@$"))
                return isMarkup && !line.starts(with: "|") && !line.starts(with: "@@") ? (index, 2, .unsupported) : nil
            }
            guard byte >= 128 || HostSyntax.isHostByte(byte | 32) || HostSyntax.isHostByte(byte)
                || byte == 44 || byte == 126 || byte == 42 || byte == 32
            else { return nil }
            index += 1
        }
        return nil
    }

    private static func cosmetic(_ line: Bytes, domains: Bytes, body: Bytes, marker: Marker) -> AdblockLine {
        guard !body.isEmpty else { return .ignored }
        guard let (included, excluded) = domainList(domains, on: 44) else { return .dropped }
        switch marker {
        case .unsupported:
            return .dropped
        case .hide(let isException):
            if body.starts(with: "+js(") {
                guard body.last == 41 else { return .dropped }
                return scriptlet(body.dropFirst(4).dropLast(), included, excluded, isException)
            }
            guard SelectorSyntax.isValid(body) else { return .dropped }
            return .cosmetic(.init(
                selector: body.text, included: included, excluded: excluded, isException: isException
            ))
        case .script(let isException):
            guard body.starts(with: "//scriptlet("), let end = body.lastIndex(of: 41) else { return .dropped }
            return scriptlet(body[(body.startIndex + 12)..<end], included, excluded, isException)
        }
    }

    private static func scriptlet(
        _ body: Bytes, _ included: [String], _ excluded: [String], _ isException: Bool
    ) -> AdblockLine {
        var values: [String] = []
        var value: [UInt8] = []
        var quote: UInt8?
        var isQuoted = false
        var index = body.startIndex
        func finish() {
            let text = String(decoding: value, as: UTF8.self)
            values.append(isQuoted ? text : text.trimmingCharacters(in: .whitespaces))
            value = []
            isQuoted = false
        }
        while index < body.endIndex {
            let byte = body[index]
            let next = index + 1 < body.endIndex ? body[index + 1] : 0
            if byte == 92, next == 44 || (quote != nil && next == quote) {
                value.append(next)
                index += 1
            } else if let open = quote {
                if byte == open {
                    quote = nil
                } else {
                    value.append(byte)
                }
            } else if byte == 44 {
                finish()
            } else if [34, 39, 96].contains(byte), value.allSatisfy({ $0 == 32 }),
                closes(byte, in: body[(index + 1)...])
            {
                quote = byte
                isQuoted = true
                value = []
            } else if !(isQuoted && byte == 32) {
                value.append(byte)
            }
            index += 1
        }
        finish()
        let name = values.removeFirst()
        guard !name.isEmpty || isException else { return .dropped }
        return .scriptlet(.init(
            name: name, arguments: values, included: included, excluded: excluded, isException: isException
        ))
    }

    private static func closes(_ quote: UInt8, in bytes: Bytes) -> Bool {
        var index = bytes.startIndex
        while index < bytes.endIndex {
            if bytes[index] == 92 {
                index += 2
                continue
            }
            if bytes[index] == quote {
                let next = bytes[(index + 1)...].first { $0 != 32 }
                return next == nil || next == 44
            }
            index += 1
        }
        return false
    }

    private static func domainList(_ bytes: Bytes, on separator: UInt8) -> ([String], [String])? {
        var included: [String] = []
        var excluded: [String] = []
        var hasUnusable = false
        guard !bytes.isEmpty else { return ([], []) }
        for part in bytes.split(separator: separator) {
            let item = part.trimmed
            if item.isEmpty || (item.count == 1 && item.first == 42) { continue }
            if item.first == 126 {
                guard let domain = HostSyntax.domain(item.dropFirst()) else { return nil }
                excluded.append(domain)
            } else if let domain = HostSyntax.domain(item) {
                included.append(domain)
            } else {
                hasUnusable = true
            }
        }
        return hasUnusable && included.isEmpty ? nil : (included, excluded)
    }

    private static func split(_ bytes: Bytes, on separator: UInt8) -> [Bytes] {
        var parts: [Bytes] = []
        var start = bytes.startIndex
        var index = start
        while index < bytes.endIndex {
            if bytes[index] == 92 {
                index += 2
                continue
            }
            if bytes[index] == separator {
                parts.append(bytes[start..<index])
                start = index + 1
            }
            index += 1
        }
        parts.append(bytes[min(start, bytes.endIndex)...])
        return parts
    }

    private static func optionSplit(_ line: Bytes) -> (Bytes, Bytes)? {
        let body = line.starts(with: "@@") ? line.dropFirst(2) : line
        var index = body.startIndex
        if body.first == 47 {
            var end = body.endIndex - 1
            while end > body.startIndex {
                if body[end] == 47, end + 1 == body.endIndex || body[end + 1] == 36 { break }
                end -= 1
            }
            if end > body.startIndex { index = end }
        }
        while index < body.endIndex {
            guard let dollar = body[index...].firstIndex(of: 36) else { return nil }
            let tail = body[(dollar + 1)...]
            let name = tail.prefix { $0 != 44 && $0 != 61 }
            let isName = !name.isEmpty && name.allSatisfy {
                HostSyntax.isLetter($0) || (48...57).contains($0) || $0 == 45 || $0 == 95 || $0 == 126
            }
            if isName, tail[(name.endIndex)...].first != nil || !tail.contains(46) {
                return (line[..<dollar], tail)
            }
            index = dollar + 1
        }
        return nil
    }

    private static func network(_ line: Bytes) -> AdblockLine {
        var filter = NetworkFilter()
        var pattern = line
        if let (head, options) = optionSplit(line) {
            pattern = head
            switch apply(options, to: &filter, isException: line.starts(with: "@@")) {
            case .usable: break
            case .unusable: return .dropped
            case .disables: return .disabling(signature(line, removing: "badfilter"))
            }
        }
        if pattern.starts(with: "@@") {
            filter.isException = true
            pattern = pattern.dropFirst(2)
        }
        pattern = pattern.trimmed
        if pattern.count > 2, pattern.first == 47, pattern.last == 47 {
            guard let regex = PatternSyntax.regex(pattern.dropFirst().dropLast(), matchCase: filter.isCaseSensitive)
            else { return .dropped }
            filter.urlFilter = regex
            return .network(filter)
        }
        if pattern.allSatisfy({ $0 == 42 || $0 == 124 || $0 == 94 }) {
            return filter.included.isEmpty ? .dropped : .network(filter)
        }
        filter.isHostAnchored = pattern.starts(with: "||")
        if filter.isHostAnchored, pattern.last == 94, let host = HostSyntax.host(pattern.dropFirst(2).dropLast()) {
            filter.host = host
            filter.isCaseSensitive = false
            filter.urlFilter = RuleBuilder.hostFilter(host)
            return .network(filter)
        }
        guard let text = PatternSyntax.filter(pattern, matchCase: filter.isCaseSensitive) else { return .dropped }
        filter.urlFilter = text
        return .network(filter)
    }

    private enum OptionResult {
        case usable
        case unusable
        case disables
    }

    private static func apply(_ options: Bytes, to filter: inout NetworkFilter, isException: Bool) -> OptionResult {
        var wanted: ResourceMask = []
        var unwanted: ResourceMask = []
        var hasExtra = false
        var isUnusable = false
        for part in split(options, on: 44) {
            let option = part.trimmed
            if option.isEmpty { continue }
            let equals = option.firstIndex(of: 61)
            let value = equals.map { option[($0 + 1)...] }
            var nameBytes = option[..<(equals ?? option.endIndex)]
            let isNegated = nameBytes.first == 126
            if isNegated { nameBytes = nameBytes.dropFirst() }
            let name = nameBytes.text.lowercased()
            if value == nil, let mask = ResourceMask(name: name) {
                if isNegated { unwanted.formUnion(mask) } else { wanted.formUnion(mask) }
                continue
            }
            switch name {
            case "badfilter":
                return .disables
            case "third-party", "3p", "strict3p":
                filter.loadType = isNegated ? "first-party" : "third-party"
            case "first-party", "1p", "strict1p":
                filter.loadType = isNegated ? "third-party" : "first-party"
            case "match-case":
                filter.isCaseSensitive = !isNegated
            case "important":
                filter.isImportant = true
            case "domain", "from":
                guard let value, !isNegated, let (included, excluded) = domainList(value, on: 124),
                    !(included.isEmpty && excluded.isEmpty)
                else {
                    isUnusable = true
                    continue
                }
                filter.included = included
                filter.excluded = excluded
            case "method":
                let names = value.map { $0.split(separator: 124).map { $0.text.lowercased() } } ?? []
                let known = ["get", "head", "options", "trace", "put", "delete", "post", "patch", "connect"]
                let removed = names.filter { $0.hasPrefix("~") }.map { String($0.dropFirst()) }
                filter.methods = known.filter { removed.isEmpty ? names.contains($0) : !removed.contains($0) }
                if filter.methods.isEmpty || removed.count % max(names.count, 1) != 0 { isUnusable = true }
            case "generichide", "ghide":
                if isException, !isNegated { filter.hidesNothingGeneric = true } else { isUnusable = true }
            case "elemhide", "ehide":
                if isException, !isNegated { filter.hidesNothing = true } else { isUnusable = true }
            case "urlblock":
                if isException { filter.allowsPage = true } else { isUnusable = true }
            case "content", "jsinject", "extension", "stealth":
                if isException { hasExtra = true } else { isUnusable = true }
            case "object", "object-subrequest":
                if !isNegated { hasExtra = true }
            default:
                if !name.allSatisfy({ $0 == "_" }) { isUnusable = true }
            }
        }
        if isUnusable { return .unusable }
        if isException, wanted.contains(.topDocument) {
            filter.allowsPage = true
            wanted.remove(.topDocument)
        }
        let isPageLevel = filter.allowsPage || filter.hidesNothing || filter.hidesNothingGeneric
        filter.hasTypes = !wanted.isEmpty || !unwanted.isEmpty
        filter.types = (wanted.isEmpty ? (isPageLevel ? [] : .standard) : wanted).subtracting(unwanted)
        return filter.types.isEmpty && !isPageLevel || hasExtra && wanted.isEmpty && !isPageLevel ? .unusable : .usable
    }
}

enum Preprocessor {
    private static let enabled: Set<String> = [
        "true", "adguard", "adguard_ext_safari", "env_safari", "cap_user_stylesheet",
    ]

    static func allowsSafari(hint: String) -> Bool {
        for part in hint.split(separator: ")") {
            guard let open = part.firstIndex(of: "(") else { continue }
            let platforms = part[part.index(after: open)...].split(separator: ",").map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            let hasSafari = platforms.contains("ext_safari")
            if part[..<open].hasSuffix("NOT_PLATFORM") {
                if hasSafari { return false }
            } else if part[..<open].hasSuffix("PLATFORM"), !hasSafari {
                return false
            }
        }
        return true
    }

    static func evaluate(_ text: String) -> Bool {
        var tokens: [String] = []
        var word = ""
        for character in text {
            if character.isLetter || character.isNumber || character == "_" {
                word.append(character)
                continue
            }
            if !word.isEmpty { tokens.append(word) }
            word = ""
            if "!()&|".contains(character) { tokens.append(String(character)) }
        }
        if !word.isEmpty { tokens.append(word) }
        var rest = tokens[...]
        return any(&rest)
    }

    private static func any(_ tokens: inout ArraySlice<String>) -> Bool {
        var result = all(&tokens)
        while tokens.first == "|" {
            tokens = tokens.drop { $0 == "|" }
            let next = all(&tokens)
            result = result || next
        }
        return result
    }

    private static func all(_ tokens: inout ArraySlice<String>) -> Bool {
        var result = term(&tokens)
        while tokens.first == "&" {
            tokens = tokens.drop { $0 == "&" }
            let next = term(&tokens)
            result = result && next
        }
        return result
    }

    private static func term(_ tokens: inout ArraySlice<String>) -> Bool {
        guard let token = tokens.popFirst() else { return false }
        if token == "!" { return !term(&tokens) }
        guard token == "(" else { return enabled.contains(token) }
        let result = any(&tokens)
        if tokens.first == ")" { tokens.removeFirst() }
        return result
    }
}
