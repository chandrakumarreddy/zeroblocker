import CloudKit
import Observation

enum SyncStatus: Equatable, Sendable {
    case off
    case needsSignedBuild
    case syncing
    case upToDate(Date)
    case offline
    case busy
    case noAccount
    case restricted
    case temporarilyUnavailable
    case accountChanged
    case storageFull
    case tooLarge
    case needsNewerApp
    case unreadable
    case deletedInCloud
    case failed(String)

    var text: String {
        switch self {
        case .off: "iCloud sync is off."
        case .needsSignedBuild: "iCloud sync needs a build signed with iCloud."
        case .syncing: "Syncing."
        case .upToDate(let date): "Last synced \(date.formatted(date: .abbreviated, time: .shortened))."
        case .offline: "You're offline. Sync will try again when you're connected."
        case .busy: "iCloud is busy. Sync will try again soon."
        case .noAccount: "Sign in to iCloud in system settings to sync."
        case .restricted: "iCloud is restricted on this device."
        case .temporarilyUnavailable: "iCloud isn't available right now. Check your account in system settings."
        case .accountChanged: "This device now uses a different iCloud account, so sync is paused."
        case .storageFull: "Your iCloud storage is full."
        case .tooLarge: "Your settings are too large to sync."
        case .needsNewerApp: "Another device uses a newer version. Update ZeroBlocker on this device to sync."
        case .unreadable: "The settings in iCloud can't be read. Nothing on this device was changed."
        case .deletedInCloud: "The settings in iCloud were deleted, so sync was turned off."
        case .failed(let reason): "Sync failed. \(reason)"
        }
    }
}

struct SyncState: Codable, Equatable, Sendable {
    var isOn = false
    var isPrepared = false
    var account: String?
    var base: SyncDocument?
    var local: SyncDocument?
    var held: Set<UUID> = []
}

@MainActor
@Observable
final class CloudSync {
    private(set) var status = SyncStatus.off
    private(set) var isOn = false
    let isAvailable: Bool

    @ObservationIgnored private let cloud: (any SettingsCloud)?
    @ObservationIgnored private let stateURL: URL
    @ObservationIgnored private let verify: @MainActor ([CustomRule]) async -> Bool
    @ObservationIgnored private let now: @MainActor () -> Date
    @ObservationIgnored private let delay: Duration
    @ObservationIgnored private var state: SyncState
    @ObservationIgnored private var read: (@MainActor () -> Preferences)?
    @ObservationIgnored private var apply: (@MainActor (Preferences) -> Void)?
    @ObservationIgnored private var isRunning = false
    @ObservationIgnored private var runsAgain = false
    @ObservationIgnored private var overwrites = false
    @ObservationIgnored private var pending: Task<Void, Never>?
    @ObservationIgnored private var accountChanges: Task<Void, Never>?

    convenience init() {
        self.init(
            cloud: CloudKitSettings(),
            stateURL: SharedStore().directory.appendingPathComponent("sync.json"),
            verify: { rules in
                (try? await RuleVerifier.verify(rules.map(RuleBuilder.rule))) != nil
            }
        )
    }

    init(
        cloud: (any SettingsCloud)?,
        stateURL: URL,
        delay: Duration = .seconds(2),
        now: @escaping @MainActor () -> Date = { .now },
        verify: @escaping @MainActor ([CustomRule]) async -> Bool
    ) {
        self.cloud = cloud
        self.stateURL = stateURL
        self.delay = delay
        self.now = now
        self.verify = verify
        isAvailable = cloud != nil
        state = (try? Data(contentsOf: stateURL)).flatMap { try? JSONDecoder().decode(SyncState.self, from: $0) }
            ?? SyncState()
        isOn = state.isOn && cloud != nil
        if cloud == nil { status = .needsSignedBuild }
    }

    func connect(
        preferencesAreIntact: Bool,
        read: @escaping @MainActor () -> Preferences,
        apply: @escaping @MainActor (Preferences) -> Void
    ) {
        self.read = read
        self.apply = apply
        if !preferencesAreIntact { forgetHistory() }
        guard cloud != nil, accountChanges == nil else { return }
        accountChanges = Task { [weak self] in
            for await _ in NotificationCenter.default.notifications(named: .CKAccountChanged).map({ _ in () }) {
                await self?.sync()
            }
        }
    }

    func turnOn() async {
        guard cloud != nil else { return }
        state.isOn = true
        state.isPrepared = false
        isOn = true
        try? persist()
        await sync()
    }

    func turnOff() {
        pending?.cancel()
        state.isOn = false
        isOn = false
        status = cloud == nil ? .needsSignedBuild : .off
        try? persist()
    }

    func useCurrentAccount() async {
        guard status == .accountChanged else { return }
        forgetHistory()
        await sync()
    }

    func replaceCloudCopy() async {
        guard status == .unreadable else { return }
        overwrites = true
        await sync()
    }

    func preferencesChanged() {
        guard isOn, recordLocal() else { return }
        try? persist()
        schedule(after: delay)
    }

    func sync() async {
        guard isOn, let cloud, read != nil else { return }
        guard !isRunning else {
            runsAgain = true
            return
        }
        pending?.cancel()
        isRunning = true
        status = .syncing
        var outcome: SyncStatus
        repeat {
            runsAgain = false
            outcome = await attempt(cloud)
        } while runsAgain && isOn
        overwrites = false
        isRunning = false
        if isOn || outcome == .deletedInCloud { status = outcome }
    }

    private func attempt(_ cloud: any SettingsCloud) async -> SyncStatus {
        do {
            return try await exchange(cloud)
        } catch let error as CloudError {
            return handled(error)
        } catch SyncValidation.Failure.newerVersion {
            return .needsNewerApp
        } catch SyncValidation.Failure.unreadable {
            return .unreadable
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private func exchange(_ cloud: any SettingsCloud) async throws -> SyncStatus {
        let account = try await cloud.account()
        guard state.account == nil || state.account == account else { return .accountChanged }
        if !state.isPrepared {
            try await cloud.prepare()
            state.isPrepared = true
        }
        for _ in 0..<5 {
            let copy = try await cloud.fetch()
            let remote = overwrites ? nil : try copy.map {
                try SyncValidation.document(from: $0.data, base: state.base, now: now())
            }
            let rejected = await rejectedRules(remote)
            guard try await cloud.account() == account else { return .accountChanged }
            guard isOn, let merged = try merge(remote, rejected: rejected, account: account) else { return .off }
            if merged != remote {
                let data = try merged.encoded()
                guard data.count <= SyncValidation.maximumSize else { return .tooLarge }
                do {
                    try await cloud.save(data, replacing: copy)
                } catch CloudError.conflict {
                    continue
                }
            }
            state.base = merged
            try persist()
            return .upToDate(now())
        }
        schedule(after: .seconds(60))
        return .busy
    }

    private func merge(
        _ remote: SyncDocument?, rejected: [CustomRule], account: String
    ) throws -> SyncDocument? {
        guard let current = read?() else { return nil }
        recordLocal()
        guard let local = state.local else { return nil }
        let merged = remote.map { PreferencesMerge.merge(base: state.base, local: local, remote: $0) } ?? local
        state.account = account
        state.local = merged
        state.held = Set(merged.rules.map(\.rule).filter(rejected.contains).map(\.id))
        try persist()
        let updated = merged.applied(to: current, holding: state.held)
        if updated != current { apply?(updated) }
        return merged
    }

    private func rejectedRules(_ remote: SyncDocument?) async -> [CustomRule] {
        let current = read?().customRules ?? []
        let held = (state.local?.rules ?? []).filter { state.held.contains($0.id) }
        let unknown = ((remote?.rules ?? []) + held).map(\.rule).filter { !current.contains($0) }
        guard !unknown.isEmpty else { return [] }
        if await verify(unknown) { return [] }
        var rejected: [CustomRule] = []
        for rule in unknown where await !verify([rule]) { rejected.append(rule) }
        return rejected
    }

    private func handled(_ error: CloudError) -> SyncStatus {
        switch error {
        case .offline:
            schedule(after: .seconds(60))
            return .offline
        case .busy(let seconds):
            schedule(after: .seconds(min(max(seconds, 1), 3_600)))
            return .busy
        case .conflict:
            schedule(after: .seconds(60))
            return .busy
        case .deletedByUser:
            forgetHistory()
            turnOff()
            return .deletedInCloud
        case .noAccount: return .noAccount
        case .restricted: return .restricted
        case .temporarilyUnavailable: return .temporarilyUnavailable
        case .storageFull: return .storageFull
        case .tooLarge: return .tooLarge
        case .notEntitled: return .needsSignedBuild
        case .other(let reason): return .failed(reason)
        }
    }

    @discardableResult
    private func recordLocal() -> Bool {
        guard let preferences = read?() else { return false }
        let document = SyncDocument(preferences, previous: state.local, held: state.held, now: now())
        guard document != state.local else { return false }
        state.local = document
        return true
    }

    private func forgetHistory() {
        state.account = nil
        state.base = nil
        state.local = nil
        state.held = []
        state.isPrepared = false
        try? persist()
    }

    private func schedule(after delay: Duration) {
        pending?.cancel()
        pending = Task { [weak self] in
            guard (try? await Task.sleep(for: delay)) != nil else { return }
            self?.pending = nil
            await self?.sync()
        }
    }

    private func persist() throws {
        try FileManager.default.createDirectory(
            at: stateURL.deletingLastPathComponent(), withIntermediateDirectories: true
        )
        try JSONEncoder().encode(state).write(to: stateURL, options: .atomic)
    }
}
