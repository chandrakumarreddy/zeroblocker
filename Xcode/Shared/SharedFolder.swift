import Foundation

enum SharedFolder {
    static var url: URL? {
        (Bundle.main.object(forInfoDictionaryKey: "AppGroupIdentifier") as? String).flatMap(url(group:))
    }

    static func url(group: String) -> URL? {
        #if os(macOS)
        if group.hasPrefix(".") {
            guard let home = getpwuid(getuid())?.pointee.pw_dir else { return nil }
            return URL(fileURLWithPath: String(cString: home), isDirectory: true)
                .appendingPathComponent("Library/Application Support")
                .appendingPathComponent(String(group.dropFirst()), isDirectory: true)
        }
        #endif
        return FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }
}
