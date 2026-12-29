import Foundation

struct DNSQuestion: Equatable, Sendable {
    static let a: UInt16 = 1
    static let aaaa: UInt16 = 28
    static let https: UInt16 = 65
    static let internet: UInt16 = 1

    var name: String
    var type: UInt16
    var recordClass: UInt16 = DNSQuestion.internet
}

enum DNSResponseCode: UInt8, Sendable {
    case success = 0
    case formatError = 1
    case serverFailure = 2
    case nameError = 3
}

struct DNSMessage: Sendable {
    static let headerSize = 12

    let bytes: [UInt8]
    let questions: [DNSQuestion]
    private let questionsEnd: Int

    var id: UInt16 { bytes.uint16(at: 0) }
    var isResponse: Bool { bytes[2] & 0x80 != 0 }
    var isTruncated: Bool { bytes[2] & 0x02 != 0 }
    var responseCode: UInt8 { bytes[3] & 0x0F }
    var answerCount: Int { Int(bytes.uint16(at: 6)) }

    init?(_ bytes: [UInt8]) {
        guard bytes.count >= Self.headerSize, bytes.count <= Int(UInt16.max) else { return nil }
        let count = Int(bytes.uint16(at: 4))
        guard count * 5 <= bytes.count - Self.headerSize else { return nil }
        var questions: [DNSQuestion] = []
        var offset = Self.headerSize
        for _ in 0..<count {
            guard let (name, end) = Self.name(in: bytes, at: offset), end + 4 <= bytes.count else { return nil }
            questions.append(DNSQuestion(
                name: name,
                type: bytes.uint16(at: end),
                recordClass: bytes.uint16(at: end + 2)
            ))
            offset = end + 4
        }
        self.bytes = bytes
        self.questions = questions
        questionsEnd = offset
    }

    static func query(id: UInt16, question: DNSQuestion) -> DNSMessage? {
        var bytes: [UInt8] = []
        bytes.appendWord(id)
        bytes += [0x01, 0x00, 0, 1, 0, 0, 0, 0, 0, 0]
        for label in question.name.utf8.split(separator: UInt8(ascii: "."), omittingEmptySubsequences: false) {
            guard (1...63).contains(label.count) else { return nil }
            bytes.append(UInt8(label.count))
            bytes += label
        }
        bytes.append(0)
        bytes.appendWord(question.type)
        bytes.appendWord(question.recordClass)
        return DNSMessage(bytes)
    }

    func isAnswer(to query: DNSMessage) -> Bool {
        isResponse && id == query.id && questions == query.questions
    }

    func response(_ code: DNSResponseCode, isTruncated: Bool = false) -> [UInt8] {
        header(code, answers: 0, isTruncated: isTruncated) + bytes[Self.headerSize..<questionsEnd]
    }

    func blockedResponse(timeToLive: UInt32) -> [UInt8] {
        guard questions.count == 1, let question = questions.first,
              question.recordClass == DNSQuestion.internet,
              let size = [DNSQuestion.a: 4, DNSQuestion.aaaa: 16][question.type]
        else {
            return response(.success)
        }
        var response = header(.success, answers: 1, isTruncated: false)
        response += bytes[Self.headerSize..<questionsEnd]
        response.appendWord(0xC000 | UInt16(Self.headerSize))
        response.appendWord(question.type)
        response.appendWord(question.recordClass)
        response.appendWord(UInt16(truncatingIfNeeded: timeToLive >> 16))
        response.appendWord(UInt16(truncatingIfNeeded: timeToLive))
        response.appendWord(UInt16(size))
        response += [UInt8](repeating: 0, count: size)
        return response
    }

    private func header(_ code: DNSResponseCode, answers: UInt16, isTruncated: Bool) -> [UInt8] {
        var header = Array(bytes[0..<2])
        header.append(0x80 | bytes[2] & 0x79 | (isTruncated ? 0x02 : 0))
        header.append(0x80 | code.rawValue)
        header += bytes[4..<6]
        header.appendWord(answers)
        header += [0, 0, 0, 0]
        return header
    }

    private static func name(in bytes: [UInt8], at start: Int) -> (name: String, end: Int)? {
        var name: [UInt8] = []
        var offset = start
        var limit = start
        var end: Int?
        while offset < bytes.count {
            let length = Int(bytes[offset])
            switch length {
            case 0:
                return (String(decoding: name, as: UTF8.self), end ?? offset + 1)
            case 1...63:
                let next = offset + 1 + length
                guard next < bytes.count, name.count + length + 1 <= 254 else { return nil }
                if !name.isEmpty { name.append(UInt8(ascii: ".")) }
                for byte in bytes[offset + 1..<next] {
                    name.append((0x41...0x5A).contains(byte) ? byte | 0x20 : byte)
                }
                offset = next
            case 0xC0...:
                guard offset + 1 < bytes.count else { return nil }
                let target = Int(bytes.uint16(at: offset) & 0x3FFF)
                guard target >= headerSize, target < limit else { return nil }
                end = end ?? offset + 2
                offset = target
                limit = target
            default:
                return nil
            }
        }
        return nil
    }
}

extension [UInt8] {
    func uint16(at index: Int) -> UInt16 {
        UInt16(self[index]) << 8 | UInt16(self[index + 1])
    }

    mutating func appendWord(_ value: UInt16) {
        append(UInt8(value >> 8))
        append(UInt8(value & 0xFF))
    }

    mutating func set(_ value: UInt16, at index: Int) {
        self[index] = UInt8(value >> 8)
        self[index + 1] = UInt8(value & 0xFF)
    }
}
