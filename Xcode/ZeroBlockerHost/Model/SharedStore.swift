import Foundation

struct SharedStore: Sendable {
    private static let scriptletsName = "scriptlets.txt"

    let directory: URL
    let isShared: Bool

    var scriptletsURL: URL { directory.appendingPathComponent(Self.scriptletsName) }

    private var preferencesURL: URL { directory.appendingPathComponent("preferences.json") }

    init() {
        self.init(
            container: SharedFolder.url,
            fallback: URL.applicationSupportDirectory.appendingPathComponent("ZeroBlocker")
        )
    }

    init(container: URL?, fallback: URL) {
        let usable = container.flatMap { Self.isWritable($0) ? $0 : nil }
        self.init(directory: usable ?? fallback, isShared: usable != nil)
    }

    init(directory: URL, isShared: Bool) {
        self.directory = directory
        self.isShared = isShared
    }

    private static func isWritable(_ directory: URL) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let probe = directory.appendingPathComponent(".write-check-\(UUID().uuidString)")
            try Data().write(to: probe)
            try FileManager.default.removeItem(at: probe)
            return true
        } catch {
            return false
        }
    }

    func loadPreferences() throws -> Preferences {
        guard FileManager.default.fileExists(atPath: preferencesURL.path) else { return Preferences() }
        var preferences = try JSONDecoder().decode(Preferences.self, from: Data(contentsOf: preferencesURL))
        preferences.turnOnAdultBlockingOnce()
        return preferences
    }

    func save(_ preferences: Preferences) throws {
        try write(JSONEncoder().encode(preferences), to: preferencesURL)
    }

    func save(_ rules: Data, for blocker: ContentBlocker) throws {
        try write(rules, to: url(for: blocker))
    }

    func adopt(_ blocker: ContentBlocker, from other: SharedStore) throws {
        try adopt(blocker.fileName, from: other)
    }

    func adoptScriptlets(from other: SharedStore) throws {
        try adopt(Self.scriptletsName, from: other)
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("scriptlets.json"))
    }

    func url(for blocker: ContentBlocker) -> URL {
        directory.appendingPathComponent(blocker.fileName)
    }

    func rules(for blocker: ContentBlocker) -> Data? {
        try? Data(contentsOf: url(for: blocker), options: .mappedIfSafe)
    }

    private func adopt(_ fileName: String, from other: SharedStore) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let source = other.directory.appendingPathComponent(fileName)
        guard rename(source.path, directory.appendingPathComponent(fileName).path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private func write(_ data: Data, to url: URL) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }
}
