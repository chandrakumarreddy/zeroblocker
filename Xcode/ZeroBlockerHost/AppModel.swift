import Observation
import SafariServices

@MainActor
@Observable
final class AppModel {
    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            do {
                try store.save(preferences)
            } catch {
                message = "Your settings could not be saved. \(error.localizedDescription)"
            }
            apply()
        }
    }

    private(set) var enabled: [ContentBlocker: Bool] = [:]
    private(set) var lastUpdate = UserDefaults.standard.object(forKey: "lastUpdate") as? Date
    var message: String?

    let builder: RuleBuilder
    let isShared: Bool

    @ObservationIgnored private let store = SharedStore()
    @ObservationIgnored private var loaded: [ContentBlocker: Data] = [:]
    @ObservationIgnored private var applying: Task<Void, Never>?

    init() {
        guard let url = Bundle.main.url(forResource: "starter", withExtension: "json"),
              let starter = try? Data(contentsOf: url),
              let builder = try? RuleBuilder(starter: starter)
        else {
            fatalError("starter.json is missing or invalid")
        }
        self.builder = builder
        isShared = store.isShared
        do {
            preferences = try store.loadPreferences()
        } catch {
            preferences = Preferences()
            message = "Your saved settings could not be read, so the defaults are in use."
        }
        apply()
    }

    var disabledBlockers: [ContentBlocker] {
        ContentBlocker.allCases.filter {
            enabled[$0] == false && preferences.categories.contains($0.category)
        }
    }

    func refresh() async {
        for blocker in ContentBlocker.allCases {
            enabled[blocker] = await isEnabled(blocker)
        }
    }

    func apply() {
        let previous = applying
        applying = Task {
            await previous?.value
            await load()
        }
    }

    private func load() async {
        for blocker in ContentBlocker.allCases {
            do {
                let data = try RuleBuilder.encoded(builder.rules(for: blocker, in: preferences))
                guard loaded[blocker] != data else { continue }
                try store.save(data, for: blocker)
                do {
                    try await SFContentBlockerManager.reloadContentBlocker(withIdentifier: blocker.bundleIdentifier)
                } catch {
                    guard await isEnabled(blocker) else { continue }
                    throw error
                }
                loaded[blocker] = data
                lastUpdate = .now
                UserDefaults.standard.set(lastUpdate, forKey: "lastUpdate")
            } catch {
                message = "Safari could not load the \(blocker.name) rules. \(error.localizedDescription)"
            }
        }
    }

    private func isEnabled(_ blocker: ContentBlocker) async -> Bool {
        let state = try? await SFContentBlockerManager.stateOfContentBlocker(
            withIdentifier: blocker.bundleIdentifier
        )
        return state?.isEnabled ?? false
    }
}
