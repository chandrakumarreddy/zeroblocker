import Foundation

extension AdvancedList {
    init(id: UUID = UUID(), name: String, text: String) throws {
        let content = try Content(text, sourceID: Self.sourceID(id))
        self.id = id
        self.name = name
        self.text = text
        scriptlets = content.scriptlets
        understood = content.understood
        skipped = content.skipped
    }

    mutating func replaceText(with text: String) throws {
        guard text != self.text else { return }
        self = try AdvancedList(id: id, name: name, text: text)
    }
}

enum ScriptletNames {
    static let supported: Set<String> = [
        "set-constant", "set",
        "abort-on-property-read", "aopr",
        "abort-on-property-write", "aopw",
        "abort-current-inline-script", "acis", "abort-current-script", "acs",
        "prevent-setTimeout", "no-setTimeout-if", "nostif", "setTimeout-defuser",
        "prevent-setInterval", "no-setInterval-if", "nosiif", "setInterval-defuser",
        "prevent-fetch", "no-fetch-if",
        "prevent-xhr", "no-xhr-if",
        "prevent-addEventListener", "addEventListener-defuser", "aeld",
        "json-prune",
        "no-window-open-if", "nowoif", "prevent-window-open", "window.open-defuser",
        "remove-attr", "ra",
        "remove-class", "rc",
        "prevent-eval-if", "noeval-if",
    ]

    static func isSupported(_ name: String) -> Bool {
        var name = name[...]
        if name.hasPrefix("ubo-") { name = name.dropFirst(4) }
        if name.hasSuffix(".js") { name = name.dropLast(3) }
        return supported.contains(String(name))
    }
}

private struct Content {
    var scriptlets: [Scriptlet]
    var understood = 0
    var skipped = 0

    init(_ text: String, sourceID: String) throws {
        let data = Data(text.utf8)
        guard data.count <= AdvancedList.maximumSize else { throw AdvancedList.Problem.tooLong }
        scriptlets = FilterCompiler()
            .compile([FilterInput(sourceID: sourceID, subcategory: .genericAds, format: .adblock, data: data)])
            .scriptlets
            .filter { ScriptletNames.isSupported($0.name) }
        guard !scriptlets.isEmpty else { throw AdvancedList.Problem.noRules }
        data.withUnsafeBytes { raw in
            for line in AdblockParser.lines(raw.bindMemory(to: UInt8.self)[...]) {
                switch AdblockParser.parse(line) {
                case .ignored:
                    break
                case .scriptlet(let filter)
                    where ScriptletNames.isSupported(filter.name) || (filter.isException && filter.name.isEmpty):
                    understood += 1
                case .scriptlet, .dropped, .disabling, .network, .cosmetic:
                    skipped += 1
                }
            }
        }
    }
}
