import XCTest

final class InAppFilterTests: XCTestCase {
    private let device: [UInt8] = [198, 18, 53, 1]
    private let server: [UInt8] = [198, 18, 53, 53]

    func testReadsAQuery() throws {
        let query = try query("Ads.Example.COM", type: DNSQuestion.aaaa)
        XCTAssertEqual(query.questions, [DNSQuestion(name: "ads.example.com", type: 28)])
        XCTAssertEqual(query.id, 0x1234)
        XCTAssertFalse(query.isResponse)
    }

    func testFollowsACompressedName() throws {
        let first = try query("example.com").bytes
        var bytes = first
        bytes[5] = 2
        bytes += [3] + Array("ads".utf8) + [0xC0, 12, 0, 65, 0, 1]
        XCTAssertEqual(DNSMessage(bytes)?.questions.map(\.name), ["example.com", "ads.example.com"])
    }

    func testRejectsHostileNames() {
        let header: [UInt8] = [0, 1, 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        let end: [UInt8] = [0, 1, 0, 1]
        let label = [63] + [UInt8](repeating: 0x61, count: 63)
        let names: [[UInt8]] = [
            [0xC0, 12],
            [0xC0, 14, 0xC0, 12],
            [0xC0, 0],
            [0xFF, 0xFF],
            [0xC0],
            [1, 0x61, 0xC0, 12],
            [0x40, 0x61, 0],
            [0x80, 0x61, 0],
            [63, 0x61],
            label + label + label + label + [0],
        ]
        for name in names {
            XCTAssertNil(DNSMessage(header + name + end), "\(name.prefix(4))")
        }
        XCTAssertNil(DNSMessage([0, 1, 1, 0, 0xFF, 0xFF, 0, 0, 0, 0, 0, 0, 0, 0, 1, 0, 1]))
        XCTAssertNil(DNSMessage([]))
    }

    func testDamagedPacketsNeverCrash() throws {
        let query = try query("a.tracker.example").bytes
        let packets = [
            try packet(query, isIPv6: false),
            try packet(query, isIPv6: true),
            query,
        ]
        var random = SeededGenerator()
        for packet in packets {
            for length in 0...packet.count { read(Array(packet.prefix(length))) }
            for _ in 0..<20_000 {
                var damaged = packet
                for _ in 0..<Int.random(in: 1...6, using: &random) {
                    damaged[Int.random(in: 0..<damaged.count, using: &random)] = .random(in: 0...255, using: &random)
                }
                read(damaged)
            }
        }
    }

    func testBlockedAnswers() throws {
        for (type, size) in [(DNSQuestion.a, 4), (DNSQuestion.aaaa, 16)] {
            let query = try query("ads.example.com", type: type)
            let response = try XCTUnwrap(DNSMessage(query.blockedResponse(timeToLive: 5)))
            XCTAssertTrue(response.isAnswer(to: query))
            XCTAssertEqual(response.responseCode, 0)
            XCTAssertEqual(response.answerCount, 1)
            var record: [UInt8] = [0xC0, 12, 0, UInt8(type), 0, 1, 0, 0, 0, 5, 0, UInt8(size)]
            record += [UInt8](repeating: 0, count: size)
            XCTAssertEqual(Array(response.bytes.dropFirst(query.bytes.count)), record)
        }
        let https = try query("ads.example.com", type: DNSQuestion.https)
        XCTAssertEqual(DNSMessage(https.blockedResponse(timeToLive: 5))?.answerCount, 0)
        let missing = try XCTUnwrap(DNSMessage(https.response(.nameError)))
        XCTAssertEqual(missing.responseCode, 3)
        XCTAssertTrue(missing.isAnswer(to: https))
    }

    func testAnswersMustMatchTheQuery() throws {
        let query = try query("example.com")
        var response = query.response(.success)
        XCTAssertEqual(DNSMessage(response)?.isAnswer(to: query), true)
        response[0] ^= 1
        XCTAssertEqual(DNSMessage(response)?.isAnswer(to: query), false)
        let other = try self.query("example.org").response(.success)
        XCTAssertEqual(DNSMessage(other)?.isAnswer(to: query), false)
    }

    func testPacketsRoundTripWithValidChecksums() throws {
        for isIPv6 in [false, true] {
            for payload in [[], [1], [1, 2, 3, 4], [UInt8](repeating: 0xFF, count: 1201)] as [[UInt8]] {
                let bytes = try packet(payload, isIPv6: isIPv6)
                let packet = try XCTUnwrap(UDPPacket(bytes))
                XCTAssertEqual(packet.payload, payload)
                XCTAssertEqual(packet.serialized(), bytes)
                let datagram = Array(bytes.dropFirst(isIPv6 ? 40 : 20))
                var covered = Array(isIPv6 ? bytes[8..<40] : bytes[12..<20])
                covered += [0, 17, UInt8(datagram.count >> 8), UInt8(datagram.count & 0xFF)]
                covered += datagram
                XCTAssertEqual(UDPPacket.checksum(covered), 0)
                if !isIPv6 { XCTAssertEqual(UDPPacket.checksum(Array(bytes.prefix(20))), 0) }

                let reply = packet.reply([9])
                XCTAssertEqual(reply.source, packet.destination)
                XCTAssertEqual(reply.destination, packet.source)
                XCTAssertEqual(reply.sourcePort, 53)
                XCTAssertEqual(reply.destinationPort, packet.sourcePort)
            }
        }
    }

    func testChecksumMatchesAKnownHeader() {
        let header: [UInt8] = [
            0x45, 0, 0, 0x73, 0, 0, 0x40, 0, 0x40, 0x11, 0, 0, 0xC0, 0xA8, 0, 1, 0xC0, 0xA8, 0, 0xC7,
        ]
        XCTAssertEqual(UDPPacket.checksum(header), 0xB861)
    }

    func testRejectsFragmentsAndOtherProtocols() throws {
        let bytes = try packet([1, 2], isIPv6: false)
        for (index, value) in [(6, 0x20), (7, 0x01), (9, 6), (0, 0x44), (0, 0x4F), (3, 0xFF), (25, 0xFF), (25, 7)] {
            var damaged = bytes
            damaged[index] = UInt8(value)
            XCTAssertNil(UDPPacket(damaged), "Byte \(index)")
        }
    }

    func testMatchesDomainsAndTheirSubdomains() throws {
        let set = DomainSet(blocked: ["tracker.example", "ads.shop.example"], allowed: ["ok.tracker.example"])
        XCTAssertEqual(set.blockedDomain(for: "tracker.example"), "tracker.example")
        XCTAssertEqual(set.blockedDomain(for: "a.b.tracker.example"), "tracker.example")
        XCTAssertEqual(set.blockedDomain(for: "ads.shop.example"), "ads.shop.example")
        for host in ["nottracker.example", "example", "shop.example", "ok.tracker.example", "a.ok.tracker.example", ""] {
            XCTAssertNil(set.blockedDomain(for: host), host)
        }
        let loaded = try XCTUnwrap(DomainSet(data: set.data))
        XCTAssertEqual(loaded.count, 2)
        XCTAssertEqual(loaded.blockedDomain(for: "x.tracker.example"), "tracker.example")
        XCTAssertNil(loaded.blockedDomain(for: "ok.tracker.example"))
    }

    func testRejectsDamagedDomainFiles() {
        let data = DomainSet(blocked: ["tracker.example"]).data
        XCTAssertNil(DomainSet(data: Data()))
        XCTAssertNil(DomainSet(data: data.dropLast(8)))
        XCTAssertNil(DomainSet(data: data + Data(count: 8)))
        for index in 0..<24 {
            var damaged = data
            damaged[index] = 0xFF
            XCTAssertNil(DomainSet(data: damaged), "Byte \(index)")
        }
    }

    func testAHundredThousandDomainsStaySmall() {
        let domains = (0..<100_000).map { "host\($0).tracker\($0 % 977).example" }
        let set = DomainSet(blocked: domains)
        XCTAssertEqual(set.count, 100_000)
        XCTAssertLessThan(set.data.count, 1_000_000)
        XCTAssertTrue(domains.allSatisfy { set.blockedDomain(for: "a.\($0)") == $0 })
        XCTAssertFalse((0..<100_000).contains { set.blockedDomain(for: "other\($0).example") != nil })
    }

    func testParsesDuckDuckGo() {
        let json = """
        {"trackers": {
          "One.example": {"domain": "one.example", "default": "block", "rules": [{"rule": "x"}]},
          "two.example": {"default": "ignore"},
          "bad domain": {"default": "block"},
          "three.example": {}
        }, "entities": {}}
        """
        let list = InAppDomainList.parse(data: Data(json.utf8), format: .duckDuckGo)
        XCTAssertEqual(list.blocked, ["one.example"])
        XCTAssertEqual(list.allowed, [])
        XCTAssertEqual(InAppDomainList.parse(data: Data("[".utf8), format: .duckDuckGo).blocked, [])
    }

    func testParsesAdGuardDNS() {
        let list = parse("""
        ! Title: invented
        # comment
        ||one.example^
        ||two.example^$important
        ||skip.example^$client=1.2.3.4
        ||wild*.example^
        ||path.example/ads^
        ||partial.
        /regex[0-9]/
        page.example##.banner
        0.0.0.0 three.example
        four.example
        @@||ok.one.example^
        @@||also.one.example^|
        @@||skip.one.example^$dnstype=A
        """, .adGuardDNS)
        XCTAssertEqual(list.blocked, ["four.example", "one.example", "three.example", "two.example"])
        XCTAssertEqual(list.allowed, ["also.one.example", "ok.one.example"])
    }

    func testParsesHosts() {
        let list = parse("""
        127.0.0.1 localhost
        ::1 localhost
        0.0.0.0 0.0.0.0
        0.0.0.0\tone.example two.example # note three.example\r
        10.0.0.5 printer.example
        Plain.example
        -
        """, .hosts)
        XCTAssertEqual(list.blocked, ["one.example", "plain.example", "two.example"])
    }

    func testActivityIsCappedAndMerges() {
        var activity = InAppActivity(since: .distantPast)
        for _ in 0..<3 { activity.record("common.example") }
        for index in 0..<1_000 { activity.record("host\(index).example") }
        XCTAssertEqual(activity.total, 1_003)
        XCTAssertEqual(activity.domains.count, InAppActivity.maximumDomains)
        var other = InAppActivity()
        other.record("common.example")
        other.merge(activity)
        XCTAssertEqual(other.total, 1_004)
        XCTAssertEqual(other.domains["common.example"], 4)
        XCTAssertEqual(other.domains.count, InAppActivity.maximumDomains)
        XCTAssertEqual(other.since, .distantPast)
    }

    func testPauseEnds() {
        let now = Date.now
        let state = InAppState(pausedUntil: now.addingTimeInterval(60))
        XCTAssertTrue(state.isPaused(at: now))
        XCTAssertFalse(state.isPaused(at: now.addingTimeInterval(61)))
        XCTAssertFalse(InAppState().isPaused(at: now))
    }

    private func query(_ name: String, type: UInt16 = DNSQuestion.a) throws -> DNSMessage {
        try XCTUnwrap(DNSMessage.query(id: 0x1234, question: DNSQuestion(name: name, type: type)))
    }

    private func packet(_ payload: [UInt8], isIPv6: Bool) throws -> [UInt8] {
        let prefix = [UInt8](repeating: 0xFD, count: isIPv6 ? 12 : 0)
        return try XCTUnwrap(UDPPacket(
            source: prefix + device,
            destination: prefix + server,
            sourcePort: 50_000,
            destinationPort: 53,
            payload: payload
        )?.serialized())
    }

    private func read(_ bytes: [UInt8]) {
        for message in [DNSMessage(bytes), UDPPacket(bytes).flatMap { DNSMessage($0.payload) }].compactMap({ $0 }) {
            _ = message.blockedResponse(timeToLive: 5)
            _ = message.response(.serverFailure)
        }
    }

    private func parse(_ text: String, _ format: InAppListFormat) -> (blocked: [String], allowed: [String]) {
        InAppDomainList.parse(data: Data(text.utf8), format: format)
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    private var state: UInt64 = 0x2545_F491_4F6C_DD1D

    mutating func next() -> UInt64 {
        state ^= state << 13
        state ^= state >> 7
        state ^= state << 17
        return state
    }
}
