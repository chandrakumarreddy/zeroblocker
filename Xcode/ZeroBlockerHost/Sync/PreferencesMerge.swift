import Foundation

enum PreferencesMerge {
    static func merge(base: SyncDocument?, local: SyncDocument, remote: SyncDocument) -> SyncDocument {
        let defaults = SyncDocument(Preferences(), now: .distantPast)
        let base = base ?? defaults
        var result = local
        result.version = max(local.version, remote.version)
        result.categories = switches(
            base: defaults.categories.merging(base.categories) { $1 },
            local: local.categories,
            remote: remote.categories
        )
        result.subcategories = switches(
            base: defaults.subcategories.merging(base.subcategories) { $1 },
            local: local.subcategories,
            remote: remote.subcategories
        )
        result.rules = rules(base: base.rules, local: local.rules, remote: remote.rules)
        result.whitelist = domains(base: base.whitelist, local: local.whitelist, remote: remote.whitelist)
        if let mine = local.adsAllowed, let theirs = remote.adsAllowed {
            result.adsAllowed = domains(base: base.adsAllowed ?? [], local: mine, remote: theirs)
        } else {
            result.adsAllowed = local.adsAllowed ?? remote.adsAllowed
        }
        return result
    }

    private static func switches(
        base: [String: Bool], local: [String: Bool], remote: [String: Bool]
    ) -> [String: Bool] {
        local.merging(remote) { local, _ in local }.reduce(into: [:]) { result, item in
            guard let mine = local[item.key], let theirs = remote[item.key], mine != theirs else {
                result[item.key] = item.value
                return
            }
            result[item.key] = base[item.key].map { !$0 } ?? true
        }
    }

    private static func rules(base: [SyncedRule], local: [SyncedRule], remote: [SyncedRule]) -> [SyncedRule] {
        if local == remote || remote == base { return local }
        if local == base { return remote }
        let old = byID(base), mine = byID(local), theirs = byID(remote)
        let kept = base.compactMap { resolved(base: $0, local: mine[$0.id], remote: theirs[$0.id]) }
        let added = Set(mine.keys).union(theirs.keys).subtracting(old.keys)
            .compactMap { resolved(base: nil, local: mine[$0], remote: theirs[$0]) }
            .sorted { ($0.changed, $0.id.uuidString) < ($1.changed, $1.id.uuidString) }
        return kept + added
    }

    private static func resolved(base: SyncedRule?, local: SyncedRule?, remote: SyncedRule?) -> SyncedRule? {
        guard let local, let remote else {
            guard let remaining = local ?? remote else { return nil }
            return remaining.rule == base?.rule ? nil : remaining
        }
        if local.rule == remote.rule { return local.changed > remote.changed ? local : remote }
        if local.rule == base?.rule { return remote }
        if remote.rule == base?.rule { return local }
        return (local.changed, key(local)) > (remote.changed, key(remote)) ? local : remote
    }

    private static func domains(base: [String], local: [String], remote: [String]) -> [String] {
        if local == remote || remote == base { return local }
        if local == base { return remote }
        let old = Set(base), mine = Set(local), theirs = Set(remote)
        return base.filter { mine.contains($0) && theirs.contains($0) }
            + mine.union(theirs).subtracting(old).sorted()
    }

    private static func byID(_ rules: [SyncedRule]) -> [UUID: SyncedRule] {
        Dictionary(rules.map { ($0.id, $0) }) { first, _ in first }
    }

    private static func key(_ entry: SyncedRule) -> String {
        let types = entry.rule.resourceTypes.map(\.rawValue).sorted().joined(separator: ",")
        return [entry.rule.kind.rawValue, entry.rule.value, entry.rule.parameter, types].joined(separator: "\n")
    }
}
