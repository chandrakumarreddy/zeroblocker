import Foundation
#if os(macOS)
import Security
#endif

enum CloudAccess {
    static func containerIdentifier(in bundle: Bundle = .main) -> String? {
        guard let identifier = bundle.object(forInfoDictionaryKey: "CloudContainerIdentifier") as? String,
              identifier.hasPrefix("iCloud."),
              let entitlements = entitlements(of: bundle),
              allows(identifier, in: entitlements)
        else {
            return nil
        }
        return identifier
    }

    static func allows(_ container: String, in entitlements: [String: Any]) -> Bool {
        let containers = entitlements["com.apple.developer.icloud-container-identifiers"] as? [String] ?? []
        let services = entitlements["com.apple.developer.icloud-services"]
        let names = services as? [String] ?? (services as? String).map { [$0] } ?? []
        return containers.contains(container) && (names.contains("CloudKit") || names.contains("*"))
    }

    static func embeddedEntitlements(in executable: Data) -> [String: Any]? {
        let opening = Data("<plist".utf8), closing = Data("</plist>".utf8)
        var end = executable.endIndex
        while let last = executable.range(of: closing, options: .backwards, in: executable.startIndex..<end) {
            if let first = executable.range(
                of: opening, options: .backwards, in: executable.startIndex..<last.lowerBound
            ),
                let plist = try? PropertyListSerialization.propertyList(
                    from: Data(executable[first.lowerBound..<last.upperBound]), format: nil
                ) as? [String: Any],
                plist["com.apple.developer.icloud-services"] != nil {
                return plist
            }
            end = last.lowerBound
        }
        return nil
    }

    private static func entitlements(of bundle: Bundle) -> [String: Any]? {
        #if os(macOS)
        guard let task = SecTaskCreateFromSelf(nil) else { return nil }
        let keys = ["com.apple.developer.icloud-container-identifiers", "com.apple.developer.icloud-services"]
        return keys.reduce(into: [:]) { result, key in
            result[key] = SecTaskCopyValueForEntitlement(task, key as CFString, nil)
        }
        #else
        guard let url = bundle.executableURL,
              let executable = try? Data(contentsOf: url, options: .alwaysMapped)
        else {
            return nil
        }
        return embeddedEntitlements(in: executable)
        #endif
    }
}
