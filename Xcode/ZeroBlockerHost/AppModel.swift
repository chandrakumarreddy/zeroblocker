import CryptoKit
import Observation
@preconcurrency import SafariServices

@MainActor
@Observable
final class AppModel {
    enum Activity: Equatable {
        case downloading
        case preparing
        case loading

        var text: String {
            switch self {
            case .downloading: "Downloading filter lists"
            case .preparing: "Preparing rules"
            case .loading: "Loading rules in Safari"
            }
        }
    }

    var preferences: Preferences {
        didSet {
            guard preferences != oldValue else { return }
            do {
                try store.save(preferences)
            } catch {
                message = "Your settings could not be saved. \(error.localizedDescription)"
            }
            sync.preferencesChanged()
            apply(downloads: sources(for: preferences).map(\.id) != sources(for: oldValue).map(\.id))
        }
    }

    private(set) var enabled: [ContentBlocker: Bool] = [:]
    private(set) var lastUpdate = UserDefaults.standard.object(forKey: "lastUpdate") as? Date
    private(set) var activity: Activity?
    private(set) var summary = FilterSummary()
    private(set) var hasCounts = false
    private(set) var statuses: [String: SourceStatus] = [:]
    private(set) var failures: [String: String] = [:]
    private(set) var blockerCounts: [ContentBlocker: Int] = [:]
    private(set) var omitted: [ContentBlocker: Int] = [:]
    var message: String?
    var panel = Panel.category(.ads)

    let builder: RuleBuilder
    let sync = CloudSync()
    let isShared: Bool

    @ObservationIgnored private let store = SharedStore()
    @ObservationIgnored private let library: FilterLibrary
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var lastCheck = Date.now

    init() {
        guard let url = Bundle.main.url(forResource: "starter", withExtension: "json"),
              let starter = try? Data(contentsOf: url),
              let builder = try? RuleBuilder(starter: starter)
        else {
            fatalError("starter.json is missing or invalid")
        }
        self.builder = builder
        isShared = store.isShared
        library = FilterLibrary(
            directory: store.directory,
            builder: builder,
            supportsFrameURL: ProcessInfo.processInfo.isOperatingSystemAtLeast(.init(
                majorVersion: 26, minorVersion: 0, patchVersion: 0
            )),
            session: FilterUpdater.makeSession()
        )
        var isIntact = true
        do {
            preferences = try store.loadPreferences()
        } catch {
            preferences = Preferences()
            isIntact = false
            message = "Your saved settings could not be read, so the defaults are in use."
        }
        sync.connect(
            preferencesAreIntact: isIntact,
            read: { [weak self] in self?.preferences ?? Preferences() },
            apply: { [weak self] in self?.preferences = $0 }
        )
        apply(downloads: true)
    }

    var disabledBlockers: [ContentBlocker] {
        ContentBlocker.allCases.filter {
            enabled[$0] == false && preferences.categories.contains($0.category)
        }
    }

    func count(_ subcategory: Subcategory) -> Int {
        builder.count(subcategory) + (summary.counts[subcategory] ?? 0)
    }

    func count(_ category: Category) -> Int {
        category.subcategories.filter(preferences.subcategories.contains).reduce(0) { $0 + count($1) }
    }

    var defaultRegions: Set<String> {
        let languages = Set(Locale.preferredLanguages.compactMap {
            Locale(identifier: $0).language.languageCode?.identifier
        })
        return FilterSource.regions(languages: languages, country: Locale.current.region?.identifier)
    }

    func sources(for preferences: Preferences) -> [FilterSource] {
        let regions = preferences.regions ?? defaultRegions
        return FilterSource.catalogue.filter {
            preferences.activeSubcategories.contains($0.subcategory) && ($0.region.map(regions.contains) ?? true)
        }
    }

    func setWhitelisted(_ isWhitelisted: Bool, host: String, keepsTrackers: Bool = false) {
        let old = preferences
        preferences.setWhitelisted(isWhitelisted, host: host, keepsTrackers: keepsTrackers)
        guard preferences != old, preferences.isProtectionOn else { return }
        let writer = WhitelistWriter(directory: store.directory)
        for blocker in ContentBlocker.allCases {
            let lists = (old: old.whitelist(for: blocker), new: preferences.whitelist(for: blocker))
            guard lists.old != lists.new, writer.update(blocker, from: lists.old, to: lists.new) == .changed,
                  let data = store.rules(for: blocker)
            else {
                continue
            }
            Task { await reloadSafari(blocker, with: data) }
        }
    }

    func reloadPreferences() {
        if let saved = try? store.loadPreferences(), saved != preferences { preferences = saved }
    }

    func refresh() async {
        reloadPreferences()
        for blocker in ContentBlocker.allCases {
            enabled[blocker] = await isEnabled(blocker)
        }
        if Date.now.timeIntervalSince(lastCheck) >= FilterUpdater.checkInterval { apply(downloads: true) }
        await sync.sync()
    }

    func updateLists(force: Bool) async {
        apply(downloads: true, force: force)
        await applying?.value
    }

    var nextCheck: Date { lastCheck.addingTimeInterval(FilterUpdater.checkInterval) }

    func files(for preferences: Preferences) async throws -> RuleFiles {
        try await library.files(for: preferences)
    }

    func data(for source: InAppSource) async throws -> Data {
        try await library.data(for: source)
    }

    func scriptletLog() -> [ScriptletLog.Entry] {
        ScriptletLog(directory: store.directory).load().reversed()
    }

    private func apply(downloads: Bool, force: Bool = false) {
        let previous = applying
        applying = Task {
            await previous?.value
            defer { activity = nil }
            summary = await library.summary()
            hasCounts = true
            statuses = await library.statuses()
            if summary.compiled == nil { await load() }
            let sources = sources(for: preferences)
            if downloads {
                activity = .downloading
                failures = await library.update(sources, force: force)
                lastCheck = .now
            }
            activity = .preparing
            do {
                try await library.compile(sources)
            } catch {
                message = "The filter lists could not be prepared. \(error.localizedDescription)"
            }
            summary = await library.summary()
            statuses = await library.statuses()
            await load()
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func load() async {
        activity = .loading
        let wanted = preferences
        do {
            let result = try await library.files(for: wanted)
            guard wanted == preferences else { return }
            blockerCounts = result.counts
            omitted = result.omitted
            try store.save(scriptlets: result.scriptlets)
            for blocker in ContentBlocker.allCases {
                guard let data = result.files[blocker] else { continue }
                await reload(blocker, with: data)
                guard wanted == preferences else { return }
            }
        } catch {
            message = "The rules could not be prepared. \(error.localizedDescription)"
        }
    }

    private func reload(_ blocker: ContentBlocker, with data: Data) async {
        let digest = SHA256.hash(data: data).description
        guard UserDefaults.standard.string(forKey: loadedKey(blocker)) != digest || store.rules(for: blocker) != data
        else { return }
        do {
            try store.save(data, for: blocker)
            await reloadSafari(blocker, with: data)
        } catch {
            message = "The \(blocker.name) rules could not be saved. \(error.localizedDescription)"
        }
    }

    private func loadedKey(_ blocker: ContentBlocker) -> String { "loaded.\(blocker.rawValue)" }

    private func reloadSafari(_ blocker: ContentBlocker, with data: Data) async {
        let key = loadedKey(blocker)
        UserDefaults.standard.removeObject(forKey: key)
        do {
            do {
                try await blocker.reloadInSafari()
            } catch {
                guard await isEnabled(blocker) else { return }
                throw error
            }
            UserDefaults.standard.set(SHA256.hash(data: data).description, forKey: key)
            lastUpdate = .now
            UserDefaults.standard.set(lastUpdate, forKey: "lastUpdate")
        } catch {
            UserDefaults.standard.removeObject(forKey: key)
            message = "Safari could not load the \(blocker.name) rules. \(error.localizedDescription)"
        }
    }

    private func isEnabled(_ blocker: ContentBlocker) async -> Bool {
        let state = try? await SFContentBlockerManager.stateOfContentBlocker(
            withIdentifier: blocker.bundleIdentifier
        )
        return state?.isEnabled ?? false
    }
}
