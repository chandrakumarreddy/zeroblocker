import Foundation

struct DomainSet: Sendable {
    let data: Data
    let count: Int
    private let allowedCount: Int

    private static let magic: UInt64 = 0x3130_5445_5344_425A
    private static let headerSize = 24

    init(blocked: [String], allowed: [String] = []) {
        let blocked = Set(blocked.map(Self.hash)).sorted()
        let allowed = Set(allowed.map(Self.hash)).sorted()
        var data = Data(capacity: Self.headerSize + (blocked.count + allowed.count) * 8)
        for value in [Self.magic, UInt64(blocked.count), UInt64(allowed.count)] + blocked + allowed {
            withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) }
        }
        self.data = data
        count = blocked.count
        allowedCount = allowed.count
    }

    init?(data: Data) {
        guard data.count >= Self.headerSize, data.count.isMultiple(of: 8) else { return nil }
        let header = data.withUnsafeBytes { bytes in (0..<3).map { Self.value(at: $0, in: bytes) } }
        let total = UInt64(data.count - Self.headerSize) / 8
        guard header[0] == Self.magic, header[1] <= total, header[2] == total - header[1] else { return nil }
        self.data = data
        count = Int(header[1])
        allowedCount = Int(header[2])
    }

    func blockedDomain(for host: String) -> String? {
        let name = Array(host.utf8)
        return data.withUnsafeBytes { bytes in
            var hash = Self.seed
            var match: Int?
            for index in name.indices.reversed() {
                hash = Self.combine(hash, name[index])
                guard index == 0 || name[index - 1] == UInt8(ascii: ".") else { continue }
                if Self.contains(hash, in: bytes, from: count, count: allowedCount) { return nil }
                if match == nil, Self.contains(hash, in: bytes, from: 0, count: count) { match = index }
            }
            return match.map { String(decoding: name[$0...], as: UTF8.self) }
        }
    }

    private static let seed: UInt64 = 0xCBF2_9CE4_8422_2325

    private static func combine(_ hash: UInt64, _ byte: UInt8) -> UInt64 {
        (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01B3
    }

    private static func hash(_ domain: String) -> UInt64 {
        domain.utf8.reversed().reduce(seed, combine)
    }

    private static func value(at index: Int, in bytes: UnsafeRawBufferPointer) -> UInt64 {
        UInt64(littleEndian: bytes.loadUnaligned(fromByteOffset: index * 8, as: UInt64.self))
    }

    private static func contains(
        _ hash: UInt64, in bytes: UnsafeRawBufferPointer, from start: Int, count: Int
    ) -> Bool {
        var low = start + headerSize / 8
        var high = low + count
        while low < high {
            let middle = (low + high) / 2
            let candidate = value(at: middle, in: bytes)
            if candidate == hash { return true }
            if candidate < hash { low = middle + 1 } else { high = middle }
        }
        return false
    }
}
