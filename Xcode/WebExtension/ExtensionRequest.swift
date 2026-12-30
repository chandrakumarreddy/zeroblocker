import Foundation

enum ExtensionRequest: Equatable, Sendable {
    case version
    case openApp
    case settings
    case page(host: String, topHost: String)
    case site(host: String)
    case setWhitelisted(host: String, isWhitelisted: Bool, keepsTrackers: Bool)
    case match(topHost: String, urls: [String])
    case log([ScriptletLog.Item])
    case judgeVideo(VideoCheck)

    init?(message: Any) {
        guard let message = message as? [String: Any], let name = message["name"] as? String else { return nil }

        func normalizedHost(_ key: String) -> String? {
            (message[key] as? String).flatMap(Domain.normalized)
        }

        switch name {
        case "version":
            self = .version
        case "openApp":
            self = .openApp
        case "settings":
            self = .settings
        case "page":
            guard let host = normalizedHost("host"), let topHost = normalizedHost("topHost") else { return nil }
            self = .page(host: host, topHost: topHost)
        case "site":
            guard let host = normalizedHost("host") else { return nil }
            self = .site(host: host)
        case "setWhitelisted":
            guard let host = normalizedHost("host"), let isWhitelisted = message["isWhitelisted"] as? Bool else { return nil }
            let keepsTrackers = message["keepsTrackers"] as? Bool ?? false
            self = .setWhitelisted(host: host, isWhitelisted: isWhitelisted, keepsTrackers: keepsTrackers)
        case "match":
            guard let topHost = normalizedHost("topHost"), let urls = message["urls"] as? [String],
                  urls.count <= 200, urls.allSatisfy({ $0.utf8.count <= 4096 })
            else {
                return nil
            }
            self = .match(topHost: topHost, urls: urls)
        case "log":
            guard let entries = message["entries"] as? [[String: Any]], entries.count <= ScriptletLog.capacity else {
                return nil
            }
            let items = entries.compactMap { entry -> ScriptletLog.Item? in
                guard let host = (entry["host"] as? String).flatMap(Domain.normalized),
                      let name = entry["name"] as? String, name.wholeMatch(of: /[A-Za-z.-]{1,64}/) != nil,
                      let sourceID = entry["sourceID"] as? String, sourceID.count <= 128
                else {
                    return nil
                }
                return ScriptletLog.Item(host: host, name: name, sourceID: sourceID)
            }
            guard items.count == entries.count else { return nil }
            self = .log(items)
        case "judgeVideo":
            func text(_ key: String, limit: Int) -> String? {
                (message[key] as? String).flatMap { $0.count <= limit ? $0 : nil }
            }
            guard let wish = text("wish", limit: 300), let title = text("title", limit: 300),
                  let channel = text("channel", limit: 100), let length = text("length", limit: 20),
                  let excerpts = message["excerpts"] as? [String],
                  excerpts.count <= 5, excerpts.allSatisfy({ $0.count <= 600 })
            else {
                return nil
            }
            self = .judgeVideo(VideoCheck(
                wish: wish, title: title, channel: channel, length: length,
                excerpts: excerpts, summary: text("summary", limit: 2000)
            ))
        default:
            return nil
        }
    }
}
