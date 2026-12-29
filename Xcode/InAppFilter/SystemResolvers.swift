import Foundation

enum SystemResolvers {
    static func current() -> [String] {
        let state = UnsafeMutablePointer<__res_9_state>.allocate(capacity: 1)
        state.initialize(to: __res_9_state())
        defer { state.deallocate() }
        guard res_9_ninit(state) == 0 else { return [] }
        defer { res_9_ndestroy(state) }
        var servers = [res_9_sockaddr_union](repeating: res_9_sockaddr_union(), count: Int(MAXNS))
        let count = res_9_getservers(state, &servers, MAXNS)
        return servers.prefix(max(0, Int(count))).compactMap(address)
    }

    private static func address(of server: res_9_sockaddr_union) -> String? {
        var server = server
        let length = socklen_t(server.sin.sin_len)
        var host = [CChar](repeating: 0, count: Int(NI_MAXHOST))
        let status = withUnsafePointer(to: &server) {
            $0.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                getnameinfo($0, length, &host, socklen_t(host.count), nil, 0, NI_NUMERICHOST)
            }
        }
        guard status == 0 else { return nil }
        let name = String(decoding: host.prefix { $0 != 0 }.map(UInt8.init(bitPattern:)), as: UTF8.self)
        return ["", "0.0.0.0", "::"].contains(name) ? nil : name
    }
}
