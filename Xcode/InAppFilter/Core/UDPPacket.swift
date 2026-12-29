import Foundation

struct UDPPacket: Equatable, Sendable {
    var source: [UInt8]
    var destination: [UInt8]
    var sourcePort: UInt16
    var destinationPort: UInt16
    var payload: [UInt8]

    var isIPv6: Bool { source.count == 16 }

    init?(source: [UInt8], destination: [UInt8], sourcePort: UInt16, destinationPort: UInt16, payload: [UInt8]) {
        guard source.count == destination.count, source.count == 4 || source.count == 16 else { return nil }
        self.source = source
        self.destination = destination
        self.sourcePort = sourcePort
        self.destinationPort = destinationPort
        self.payload = payload
    }

    init?(_ bytes: [UInt8]) {
        let headerSize: Int
        let end: Int
        switch bytes.first.map({ $0 >> 4 }) {
        case 4:
            guard bytes.count >= 20 else { return nil }
            headerSize = Int(bytes[0] & 0x0F) * 4
            end = Int(bytes.uint16(at: 2))
            guard headerSize >= 20, bytes[9] == 17, bytes.uint16(at: 6) & 0x3FFF == 0 else { return nil }
            source = Array(bytes[12..<16])
            destination = Array(bytes[16..<20])
        case 6:
            guard bytes.count >= 40, bytes[6] == 17 else { return nil }
            headerSize = 40
            end = 40 + Int(bytes.uint16(at: 4))
            source = Array(bytes[8..<24])
            destination = Array(bytes[24..<40])
        default:
            return nil
        }
        guard end <= bytes.count, headerSize + 8 <= end else { return nil }
        let length = Int(bytes.uint16(at: headerSize + 4))
        guard length >= 8, headerSize + length <= end else { return nil }
        sourcePort = bytes.uint16(at: headerSize)
        destinationPort = bytes.uint16(at: headerSize + 2)
        payload = Array(bytes[headerSize + 8..<headerSize + length])
    }

    func reply(_ payload: [UInt8]) -> UDPPacket {
        var reply = self
        reply.source = destination
        reply.destination = source
        reply.sourcePort = destinationPort
        reply.destinationPort = sourcePort
        reply.payload = payload
        return reply
    }

    func serialized() -> [UInt8]? {
        let length = payload.count + 8
        guard length + (isIPv6 ? 0 : 20) <= Int(UInt16.max) else { return nil }
        var datagram: [UInt8] = []
        datagram.appendWord(sourcePort)
        datagram.appendWord(destinationPort)
        datagram.appendWord(UInt16(length))
        datagram.appendWord(0)
        datagram += payload
        let checksum = Self.checksum(source + destination + [0, 17] + datagram[4..<6] + datagram)
        datagram.set(checksum == 0 ? 0xFFFF : checksum, at: 6)
        return header(length: length) + datagram
    }

    static func checksum(_ bytes: [UInt8]) -> UInt16 {
        var sum: UInt32 = 0
        for index in stride(from: 0, to: bytes.count - 1, by: 2) {
            sum += UInt32(bytes.uint16(at: index))
        }
        if !bytes.count.isMultiple(of: 2) { sum += UInt32(bytes[bytes.count - 1]) << 8 }
        while sum > 0xFFFF { sum = sum & 0xFFFF + sum >> 16 }
        return ~UInt16(sum)
    }

    private func header(length: Int) -> [UInt8] {
        var header: [UInt8]
        if isIPv6 {
            header = [0x60, 0, 0, 0]
            header.appendWord(UInt16(length))
            header += [17, 64]
            return header + source + destination
        }
        header = [0x45, 0]
        header.appendWord(UInt16(length + 20))
        header += [0, 0, 0x40, 0, 64, 17, 0, 0]
        header += source + destination
        header.set(Self.checksum(header), at: 10)
        return header
    }
}
