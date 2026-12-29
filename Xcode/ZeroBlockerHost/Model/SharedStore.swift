import Foundation

struct SharedStore: Sendable {
    let directory: URL
    let isShared: Bool

    private var preferencesURL: URL { directory.appendingPathComponent("preferences.json") }

    init() {
        let group = Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String
        let container = group.flatMap {
            FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: $0)
        }
        self.init(
            directory: container ?? URL.applicationSupportDirectory.appendingPathComponent("ZeroBlocker"),
            isShared: container != nil
        )
    }

    init(directory: URL, isShared: Bool) {
        self.directory = directory
        self.isShared = isShared
    }

    func loadPreferences() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: preferencesURL.path) else { return Preferences() }
        return try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: preferencesURL))
    }

    func save(_ preferences: Preferences) throws {
        try write(JSONEncoder().encode(preferences), to: preferencesURL)
    }

    func save(_ rules: Data, for blocker: ContentBlocker) throws {
        try write(rules, to: directory.appendingPathComponent(blocker.fileName))
    }

    func save(scriptlets: Data) throws {
        try write(scriptlets, to: directory.appendingPathComponent("scriptlets.json"))
    }

    func rules(for blocker: ContentBlocker) -> Data? {
        try? Data(contentsOf: directory.appendingPathComponent(blocker.fileName), options: .mappedIfSafe)
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
