import Foundation
import Network

final class DNSExchange: @unchecked Sendable {
    private static let timeout = DispatchTimeInterval.seconds(2)

    private let query: DNSMessage
    private let queue: DispatchQueue
    private let completion: ([UInt8]?) -> Void
    private var servers: ArraySlice<String>
    private var connection: NWConnection?
    private var truncated: [UInt8]?
    private var attempt = 0

    init(query: DNSMessage, servers: [String], queue: DispatchQueue, completion: @escaping ([UInt8]?) -> Void) {
        self.query = query
        self.servers = (servers + servers)[...]
        self.queue = queue
        self.completion = completion
    }

    func start() {
        guard let server = servers.popFirst() else { return finish(nil) }
        connect(to: server, over: .udp) { exchange, connection in
            connection.send(content: Data(exchange.query.bytes), completion: .contentProcessed { _ in })
            exchange.receiveDatagram(from: server, on: connection, attempt: exchange.attempt)
        }
    }

    func cancel() {
        attempt += 1
        connection?.cancel()
        connection = nil
    }

    private func connect(
        to server: String, over parameters: NWParameters,
        ready: @escaping @Sendable (DNSExchange, NWConnection) -> Void
    ) {
        cancel()
        let current = attempt
        let connection = NWConnection(host: NWEndpoint.Host(server), port: 53, using: parameters)
        self.connection = connection
        connection.stateUpdateHandler = { state in
            guard self.attempt == current else { return }
            switch state {
            case .ready: ready(self, connection)
            case .failed: self.fail(current)
            default: break
            }
        }
        connection.start(queue: queue)
        queue.asyncAfter(deadline: .now() + Self.timeout) { self.fail(current) }
    }

    private func fail(_ failed: Int) {
        guard attempt == failed else { return }
        if let truncated { finish(truncated) } else { start() }
    }

    private func finish(_ response: [UInt8]?) {
        cancel()
        completion(response)
    }

    private func receiveDatagram(from server: String, on connection: NWConnection, attempt current: Int) {
        connection.receiveMessage { data, _, _, error in
            guard self.attempt == current else { return }
            guard error == nil else { return self.fail(current) }
            guard let answer = data.flatMap({ DNSMessage(Array($0)) }), answer.isAnswer(to: self.query) else {
                return self.receiveDatagram(from: server, on: connection, attempt: current)
            }
            guard answer.isTruncated else { return self.finish(answer.bytes) }
            self.truncated = answer.bytes
            self.retryOverTCP(server)
        }
    }

    private func retryOverTCP(_ server: String) {
        connect(to: server, over: .tcp) { exchange, connection in
            let current = exchange.attempt
            var request: [UInt8] = []
            request.appendWord(UInt16(exchange.query.bytes.count))
            request += exchange.query.bytes
            connection.send(content: Data(request), completion: .contentProcessed { _ in })
            connection.receive(minimumIncompleteLength: 2, maximumLength: 2) { data, _, _, _ in
                guard exchange.attempt == current else { return }
                guard let data, data.count == 2, case let length = Int(Array(data).uint16(at: 0)), length > 0 else {
                    return exchange.fail(current)
                }
                connection.receive(minimumIncompleteLength: length, maximumLength: length) { data, _, _, _ in
                    guard exchange.attempt == current else { return }
                    guard let answer = data.flatMap({ DNSMessage(Array($0)) }), answer.isAnswer(to: exchange.query)
                    else {
                        return exchange.fail(current)
                    }
                    exchange.finish(answer.bytes)
                }
            }
        }
    }
}
