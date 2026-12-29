import Network
@preconcurrency import NetworkExtension

final class PacketTunnelProvider: NEPacketTunnelProvider, @unchecked Sendable {
    private enum Address {
        static let tunnel4 = "198.18.53.1"
        static let server4 = "198.18.53.53"
        static let tunnel6 = "fd5a:4242:5353::1"
        static let server6 = "fd5a:4242:5353::53"
    }

    private static let maximumPacketSize = 1500
    private static let maximumExchanges = 128
    private static let timeToLive: UInt32 = 5

    private let queue = DispatchQueue(label: "in-app-filter")
    private let store = InAppStore()
    private let monitor = NWPathMonitor()
    private var domains = DomainSet(blocked: [])
    private var state = InAppState()
    private var activity = InAppActivity()
    private var resolvers: [String] = []
    private var exchanges: [UUID: DNSExchange] = [:]
    private var timer: DispatchSourceTimer?
    private var network: String?
    private var hasSeenNetwork = false
    private var failures = 0
    private var lastRefresh = ContinuousClock.now
    private var isRefreshing = false
    private var needsRefresh = false

    override func startTunnel(
        options: [String: NSObject]?, completionHandler: @escaping @Sendable (Error?) -> Void
    ) {
        queue.async { [self] in
            do {
                try reload()
            } catch {
                return completionHandler(error)
            }
            resolvers = systemResolvers()
            setTunnelNetworkSettings(settings) { [self] error in
                queue.async { [self] in
                    if error == nil {
                        readPackets()
                        watchNetwork()
                        startTimer()
                    }
                    completionHandler(error)
                }
            }
        }
    }

    override func stopTunnel(with reason: NEProviderStopReason, completionHandler: @escaping @Sendable () -> Void) {
        queue.async { [self] in
            monitor.cancel()
            timer?.cancel()
            exchanges.values.forEach { $0.cancel() }
            exchanges = [:]
            saveActivity()
            completionHandler()
        }
    }

    override func handleAppMessage(_ messageData: Data, completionHandler: (@Sendable (Data?) -> Void)? = nil) {
        queue.async { [self] in
            switch messageData.first.flatMap(InAppMessage.init) {
            case .reload:
                try? reload()
            case .saveActivity:
                saveActivity()
            case .clearActivity:
                activity = InAppActivity()
                try? store?.clearActivity()
            case nil:
                break
            }
            completionHandler?(messageData)
        }
    }

    private var settings: NEPacketTunnelNetworkSettings {
        let settings = NEPacketTunnelNetworkSettings(tunnelRemoteAddress: "127.0.0.1")
        let ipv4 = NEIPv4Settings(addresses: [Address.tunnel4], subnetMasks: ["255.255.255.255"])
        ipv4.includedRoutes = [NEIPv4Route(destinationAddress: Address.server4, subnetMask: "255.255.255.255")]
        settings.ipv4Settings = ipv4
        let ipv6 = NEIPv6Settings(addresses: [Address.tunnel6], networkPrefixLengths: [128])
        ipv6.includedRoutes = [NEIPv6Route(destinationAddress: Address.server6, networkPrefixLength: 128)]
        settings.ipv6Settings = ipv6
        let dns = NEDNSSettings(servers: [Address.server4, Address.server6])
        dns.matchDomains = [""]
        dns.matchDomainsNoSearch = true
        if #available(iOS 26, *) { dns.allowFailover = false }
        settings.dnsSettings = dns
        settings.mtu = NSNumber(value: Self.maximumPacketSize)
        return settings
    }

    private func reload() throws {
        guard let store else { throw CocoaError(.fileReadNoPermission) }
        state = try store.loadState()
        domains = try store.loadDomains()
    }

    private func systemResolvers() -> [String] {
        SystemResolvers.current().filter { ![Address.server4, Address.server6].contains($0) }
    }

    private func readPackets() {
        packetFlow.readPackets { [weak self] packets, _ in
            guard let self else { return }
            queue.async {
                packets.forEach(self.handle)
                self.readPackets()
            }
        }
    }

    private func handle(_ data: Data) {
        guard let packet = UDPPacket(Array(data)), packet.destinationPort == 53,
              let query = DNSMessage(packet.payload), !query.isResponse
        else {
            return
        }
        guard query.questions.count == 1, let name = query.questions.first?.name else {
            return send(query.response(.formatError), to: packet, for: query)
        }
        if name == "resolver.arpa" || name.hasSuffix(".resolver.arpa") {
            return send(query.response(.success), to: packet, for: query)
        }
        if !state.isPaused(at: .now), let domain = domains.blockedDomain(for: name) {
            activity.record(domain)
            return send(query.blockedResponse(timeToLive: Self.timeToLive), to: packet, for: query)
        }
        forward(query, from: packet)
    }

    private func forward(_ query: DNSMessage, from packet: UDPPacket) {
        guard !resolvers.isEmpty, exchanges.count < Self.maximumExchanges else {
            return send(query.response(.serverFailure), to: packet, for: query)
        }
        let id = UUID()
        let exchange = DNSExchange(query: query, servers: resolvers, queue: queue) { [weak self] response in
            guard let self else { return }
            exchanges[id] = nil
            failures = response == nil ? failures + 1 : 0
            send(response ?? query.response(.serverFailure), to: packet, for: query)
            if failures >= 3, lastRefresh.duration(to: .now) > .seconds(30) { refreshResolvers() }
        }
        exchanges[id] = exchange
        exchange.start()
    }

    private func send(_ response: [UInt8], to packet: UDPPacket, for query: DNSMessage) {
        let limit = Self.maximumPacketSize - (packet.isIPv6 ? 48 : 28)
        let payload = response.count > limit ? query.response(.success, isTruncated: true) : response
        guard let bytes = packet.reply(payload).serialized() else { return }
        packetFlow.writePackets([Data(bytes)], withProtocols: [NSNumber(value: packet.isIPv6 ? AF_INET6 : AF_INET)])
    }

    private func watchNetwork() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            let interface = path.availableInterfaces.first { ![.other, .loopback].contains($0.type) }
            guard path.status == .satisfied, let interface else {
                network = nil
                return
            }
            let current = "\(interface.name) \(path.gateways.map(\.debugDescription).sorted())"
            guard current != network else { return }
            let isCurrent = !hasSeenNetwork && !resolvers.isEmpty
            network = current
            hasSeenNetwork = true
            if !isCurrent { refreshResolvers() }
        }
        monitor.start(queue: queue)
    }

    private func refreshResolvers() {
        guard !isRefreshing else {
            needsRefresh = true
            return
        }
        isRefreshing = true
        reasserting = true
        lastRefresh = .now
        failures = 0
        setTunnelNetworkSettings(nil) { [weak self] _ in
            guard let self else { return }
            queue.async { self.captureResolvers(attemptsLeft: 10) }
        }
    }

    private func captureResolvers(attemptsLeft: Int) {
        resolvers = systemResolvers()
        if resolvers.isEmpty, attemptsLeft > 0 {
            queue.asyncAfter(deadline: .now() + .milliseconds(200)) { [weak self] in
                self?.captureResolvers(attemptsLeft: attemptsLeft - 1)
            }
            return
        }
        setTunnelNetworkSettings(settings) { [weak self] error in
            guard let self else { return }
            queue.async {
                if let error { return self.cancelTunnelWithError(error) }
                self.reasserting = false
                self.isRefreshing = false
                guard self.needsRefresh else { return }
                self.needsRefresh = false
                self.refreshResolvers()
            }
        }
    }

    private func startTimer() {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + 60, repeating: 60, leeway: .seconds(10))
        timer.setEventHandler { [weak self] in self?.saveActivity() }
        timer.resume()
        self.timer = timer
    }

    private func saveActivity() {
        guard activity.total > 0, let store else { return }
        do {
            var saved = try store.loadActivity() ?? InAppActivity(since: activity.since)
            saved.merge(activity)
            try store.save(saved)
            activity = InAppActivity()
        } catch {
            return
        }
    }
}
