import Foundation

struct VideoWish: Equatable, Sendable {
    private(set) var wanted: [String] = []
    private(set) var unwanted: [String] = []

    init(_ text: String) {
        for sentence in text.split(separator: /[;!?\n]+|\.(?=\s|$)/) {
            var isRefusing = false
            for clause in sentence.split(separator: ",") {
                if clause.firstMatch(of: /^\s*(?:but\s+)?(?:only|just|i want|show|give)\b/.ignoresCase()) != nil {
                    isRefusing = false
                }
                let parts = clause.split(separator: Self.refusal, maxSplits: 1, omittingEmptySubsequences: false)
                if isRefusing {
                    refuse(clause)
                } else {
                    want(parts[0])
                }
                if parts.count > 1 {
                    if !isRefusing { refuse(parts[1]) }
                    isRefusing = true
                }
            }
        }
        wanted = Array(wanted.prefix(4))
        unwanted = Array(unwanted.prefix(4))
    }

    private static var refusal: Regex<Substring> {
        /\b(?:but\s+)?(?:not|no|without|avoid|except|excluding|hide|skip|don['’]t\s+(?:want|show))\b/.ignoresCase()
    }

    private mutating func want(_ text: Substring) {
        let filler = /^\s*(?:(?:please|only|just|and|but|or|i|want|need|to|see|watch|show|give|find|me|us)\b\s*)+/.ignoresCase()
        let phrase = text.trimmingPrefix(filler)
        for part in phrase.split(separator: /\s+(?=(?:for|about|on|in|from|with|by)(?:\s|$))/.ignoresCase()) {
            if part.wholeMatch(of: /\s*(?:for|about|on|in|from|with|by)?\s*/.ignoresCase()) == nil { add(part, to: \.wanted) }
        }
    }

    private mutating func refuse(_ text: Substring) {
        for part in text.split(separator: /\s+(?:or|and|nor)\s+|^\s*(?:or|and|nor|no|not)\s+/.ignoresCase()) {
            add(part, to: \.unwanted)
        }
    }

    private mutating func add(_ text: Substring, to list: WritableKeyPath<VideoWish, [String]>) {
        let item = text.trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        if !item.isEmpty { self[keyPath: list].append(String(item.prefix(80))) }
    }
}
