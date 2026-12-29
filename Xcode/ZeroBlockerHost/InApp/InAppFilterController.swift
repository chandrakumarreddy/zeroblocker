#if os(iOS)
import Foundation
@preconcurrency import NetworkExtension
import Observation

struct InAppListOption: Identifiable, Hashable, Sendable {
    var id: String
    var name: String
    var format: InAppListFormat
}

enum InAppFilterError: LocalizedError {
    case unavailable
    case emptyList

    var errorDescription: String? {
        switch self {
        case .unavailable: "The in-app filter isn't available in this build."
        case .emptyList: "The list has no domains that ZeroBlocker can use."
        }
    }
}

@MainActor
@Observable
final class InAppFilterController {
    static let shared = InAppFilterController()

    private(set) var state = InAppState()
    private(set) var activity: InAppActivity?
    private(set) var isOn = false
    private(set) var status = NEVPNStatus.invalid
    private(set) var isBusy = false
    var message: String?

    let isIncluded: Bool
    let isShared: Bool

    @ObservationIgnored private let store = InAppStore()
    @ObservationIgnored private var manager: NETunnelProviderManager?

    private init() {
        let plugIn = Bundle.main.builtInPlugInsURL?.appendingPathComponent("InAppFilter.appex")
        isIncluded = plugIn.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
        isShared = store != nil
        loadState()
    }

    var isAvailable: Bool { isIncluded && isShared }

    func refresh() async {
        guard isAvailable else { return }
        loadState()
        do {
            try await loadManager()
            await send(.saveActivity)
            activity = try store?.loadActivity()
        } catch {
            message = error.localizedDescription
        }
    }

    func updateStatus() {
        isOn = manager.map { $0.isEnabled && $0.isOnDemandEnabled } ?? false
        status = manager?.connection.status ?? .invalid
    }

    func setOn(_ isOn: Bool) async {
        await perform {
            guard self.isAvailable else { throw InAppFilterError.unavailable }
            try await self.loadManager()
            do {
                if isOn { try await self.turnOn() } else { try await self.turnOff() }
            } catch {
                try? await self.loadManager()
                throw error
            }
        }
    }

    func choose(_ option: InAppListOption, load: (InAppListOption) async throws -> Data) async {
        await perform { try await self.install(load(option), as: option) }
    }

    func install(_ data: Data, as option: InAppListOption) async throws {
        guard let store else { throw InAppFilterError.unavailable }
        let domains = await Task.detached {
            let list = InAppDomainList.parse(data: data, format: option.format)
            return DomainSet(blocked: list.blocked, allowed: list.allowed)
        }.value
        guard domains.count > 0 else { throw InAppFilterError.emptyList }
        try store.save(domains)
        try await update {
            $0.list = InAppState.List(id: option.id, name: option.name, count: domains.count, updated: .now)
        }
    }

    func pause(minutes: Int) async throws {
        try await update { $0.pausedUntil = .now.addingTimeInterval(Double(minutes) * 60) }
    }

    func resume() async throws {
        try await update { $0.pausedUntil = nil }
    }

    func clearActivity() async {
        await perform {
            await self.send(.clearActivity)
            try self.store?.clearActivity()
            self.activity = nil
        }
    }

    func perform(_ action: () async throws -> Void) async {
        isBusy = true
        defer { isBusy = false }
        do {
            try await action()
        } catch {
            message = error.localizedDescription
        }
        updateStatus()
    }

    private func turnOn() async throws {
        let manager = manager ?? NETunnelProviderManager()
        let configuration = NETunnelProviderProtocol()
        configuration.providerBundleIdentifier = "\(Bundle.main.bundleIdentifier ?? "").in-app-filter"
        configuration.serverAddress = "On this device"
        configuration.enforceRoutes = true
        manager.protocolConfiguration = configuration
        manager.localizedDescription = "ZeroBlocker In-App Filter"
        manager.isEnabled = true
        manager.onDemandRules = [NEOnDemandRuleConnect()]
        manager.isOnDemandEnabled = true
        try await manager.saveToPreferences()
        try await manager.loadFromPreferences()
        self.manager = manager
        try manager.connection.startVPNTunnel()
    }

    private func turnOff() async throws {
        guard let manager else { return }
        await send(.saveActivity)
        manager.isOnDemandEnabled = false
        try await manager.saveToPreferences()
        manager.connection.stopVPNTunnel()
    }

    private func loadManager() async throws {
        manager = try await NETunnelProviderManager.loadAllFromPreferences().first
        updateStatus()
    }

    private func loadState() {
        do {
            state = try store?.loadState() ?? InAppState()
        } catch {
            message = "The in-app settings could not be read. \(error.localizedDescription)"
        }
    }

    private func update(_ change: (inout InAppState) -> Void) async throws {
        guard isAvailable, let store else { throw InAppFilterError.unavailable }
        var state = try store.loadState()
        change(&state)
        try store.save(state)
        self.state = state
        if manager == nil { try await loadManager() }
        await send(.reload)
    }

    private func send(_ message: InAppMessage) async {
        guard let session = manager?.connection as? NETunnelProviderSession, session.status == .connected else {
            return
        }
        await withCheckedContinuation { continuation in
            do {
                try session.sendProviderMessage(Data([message.rawValue])) { _ in continuation.resume() }
            } catch {
                continuation.resume()
            }
        }
    }
}
#endif
