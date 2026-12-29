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
    var panel = Panel.home

    let builder: RuleBuilder
    let sync = CloudSync()
    let isShared: Bool

    @ObservationIgnored private let store = SharedStore()
    @ObservationIgnored private let library: FilterLibrary
    @ObservationIgnored private let starter: URL
    @ObservationIgnored private let supportsFrameURL = ProcessInfo.processInfo.isOperatingSystemAtLeast(
        .init(majorVersion: 26, minorVersion: 0, patchVersion: 0)
    )
    @ObservationIgnored private var applying: Task<Void, Never>?
    @ObservationIgnored private var requested: (downloads: Bool, force: Bool)?
    @ObservationIgnored private var changed: Set<ContentBlocker> = []
    @ObservationIgnored private var reloading: Set<ContentBlocker> = []
    @ObservationIgnored private var lastCheck = Date.now

    init() {
        guard let url = Bundle.main.url(forResource: "starter", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let builder = try? RuleBuilder(starter: data)
        else {
            fatalError("starter.json is missing or invalid")
        }
        self.builder = builder
        self.starter = url
        isShared = store.isShared
        library = FilterLibrary(
            directory: store.directory,
            builder: builder,
            supportsFrameURL: supportsFrameURL,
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
            guard lists.old != lists.new, writer.update(blocker, from: lists.old, to: lists.new) == .changed else {
                continue
            }
            changed.insert(blocker)
            guard reloading.insert(blocker).inserted else { continue }
            Task {
                while changed.remove(blocker) != nil {
                    guard let digest = store.rules(for: blocker)?.digest else { continue }
                    await reloadSafari(blocker, digest: digest)
                }
                reloading.remove(blocker)
            }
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

    func data(for source: InAppSource) async throws -> Data {
        try await library.data(for: source)
    }

    func scriptletLog() -> [ScriptletLog.Entry] {
        ScriptletLog(directory: store.directory).load().reversed()
    }

    private func apply(downloads: Bool, force: Bool = false) {
        requested = (downloads || requested?.downloads == true, force || requested?.force == true)
        guard applying == nil else { return }
        applying = Task {
            if !hasCounts {
                summary = await library.summary()
                hasCounts = true
                statuses = await library.statuses()
            }
            while let next = requested {
                requested = nil
                await perform(downloads: next.downloads, force: next.force)
            }
            activity = nil
            applying = nil
            malloc_zone_pressure_relief(nil, 0)
        }
    }

    private func perform(downloads: Bool, force: Bool) async {
        if summary.compiled == nil { await load(nil) }
        let sources = sources(for: preferences)
        if downloads {
            activity = .downloading
            do {
                let result = try await update(sources, force: force)
                failures = result.failures
                statuses = result.statuses
            } catch {
                message = "The filter lists could not be updated. \(error.localizedDescription)"
            }
            lastCheck = .now
        }
        guard requested == nil else { return }
        await load(sources)
    }

    private func update(_ sources: [FilterSource], force: Bool) async throws -> UpdatedLists {
        #if os(macOS)
        try await RuleWorker.run(.update(directory: store.directory, sources: sources.map(\.id), force: force))
        #else
        await library.updated(sources, force: force)
        #endif
    }

    private func load(_ sources: [FilterSource]?) async {
        activity = .preparing
        let wanted = preferences
        let output = FileManager.default.temporaryDirectory.appendingPathComponent("Rules-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: output) }
        do {
            try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
            let built = try await build(sources, for: wanted, into: output)
            summary = built.summary
            if let problem = built.problem {
                message = "The filter lists could not be prepared. \(problem)"
            }
            guard wanted == preferences else { return }
            activity = .loading
            blockerCounts = built.counts
            omitted = built.omitted
            let fresh = SharedStore(directory: output, isShared: false)
            try store.adoptScriptlets(from: fresh)
            for blocker in ContentBlocker.allCases {
                guard let digest = built.digests[blocker] else { continue }
                await reload(blocker, from: fresh, digest: digest)
                guard wanted == preferences else { return }
            }
        } catch {
            message = "The rules could not be prepared. \(error.localizedDescription)"
        }
    }

    private func build(
        _ sources: [FilterSource]?, for preferences: Preferences, into output: URL
    ) async throws -> BuiltRules {
        #if os(macOS)
        try await RuleWorker.run(.build(RuleBuildRequest(
            directory: store.directory,
            output: output,
            starter: starter,
            supportsFrameURL: supportsFrameURL,
            sources: sources?.map(\.id),
            preferences: preferences
        )))
        #else
        try await library.build(sources, for: preferences, into: output)
        #endif
    }

    private func reload(_ blocker: ContentBlocker, from fresh: SharedStore, digest: String) async {
        guard UserDefaults.standard.string(forKey: loadedKey(blocker)) != digest
            || store.rules(for: blocker)?.digest != digest
        else { return }
        do {
            try store.adopt(blocker, from: fresh)
            await reloadSafari(blocker, digest: digest)
        } catch {
            message = "The \(blocker.name) rules could not be saved. \(error.localizedDescription)"
        }
    }

    private func loadedKey(_ blocker: ContentBlocker) -> String { "loaded.\(blocker.rawValue)" }

    private func reloadSafari(_ blocker: ContentBlocker, digest: String) async {
        let key = loadedKey(blocker)
        UserDefaults.standard.removeObject(forKey: key)
        do {
            do {
                try await blocker.reloadInSafari()
            } catch {
                guard await isEnabled(blocker) else { return }
                throw error
            }
            UserDefaults.standard.set(digest, forKey: key)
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
