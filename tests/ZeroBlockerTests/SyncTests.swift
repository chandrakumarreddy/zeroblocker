import XCTest

final class PreferencesMergeTests: XCTestCase {
    private let early = Date(timeIntervalSinceReferenceDate: 1_000)
    private let late = Date(timeIntervalSinceReferenceDate: 2_000)

    func testAdsOnlySitesAndSiteSwitchesMergeAndSurviveOlderDevices() throws {
        let now = Date(timeIntervalSince1970: 1)
        let base = SyncDocument(Preferences(), now: now)
        var phone = Preferences(), mac = Preferences()
        phone.setWhitelisted(true, host: "phone.example", keepsTrackers: true)
        phone.blocksXAds = false
        phone.usesCustomRules = false
        mac.setWhitelisted(true, host: "mac.example", keepsTrackers: true)
        let merged = PreferencesMerge.merge(
            base: base, local: SyncDocument(phone, now: now), remote: SyncDocument(mac, now: now)
        )
        let result = merged.applied(to: mac)
        XCTAssertEqual(result.adsAllowed, ["mac.example", "phone.example"])
        XCTAssertFalse(result.blocksXAds)
        XCTAssertFalse(result.usesCustomRules)

        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: base.encoded()) as? [String: Any])
        fields["adsAllowed"] = nil
        let older = try SyncValidation.document(
            from: JSONSerialization.data(withJSONObject: fields), base: nil, now: now
        )
        let kept = PreferencesMerge.merge(base: base, local: SyncDocument(phone, now: now), remote: older)
        XCTAssertEqual(kept.applied(to: phone).adsAllowed, ["phone.example"])
    }

    func testFirstSyncKeepsEverythingFromBothDevices() {
        var phone = Preferences(), mac = Preferences()
        phone.customRules = [CustomRule(value: "phone")]
        phone.whitelist = ["phone.example", "both.example"]
        phone.categories.remove(.ads)
        mac.customRules = [CustomRule(value: "mac")]
        mac.whitelist = ["both.example", "mac.example"]
        mac.categories.insert(.adult)
        mac.subcategories.insert(.regionalAds)

        let result = merged(nil, phone, mac)
        XCTAssertEqual(Set(result.customRules.map(\.value)), ["phone", "mac"])
        XCTAssertEqual(result.whitelist, ["both.example", "mac.example", "phone.example"])
        XCTAssertEqual(result.categories, [.privacy, .annoyances, .adult])
        XCTAssertTrue(result.subcategories.contains(.regionalAds))
    }

    func testDeletionsWinOverUnchangedItems() {
        let first = CustomRule(value: "first"), second = CustomRule(value: "second")
        let base = Preferences(customRules: [first, second], whitelist: ["a.example", "b.example"])
        let phone = Preferences(customRules: [second], whitelist: ["a.example", "b.example", "c.example"])
        let mac = Preferences(customRules: [first, second], whitelist: ["b.example"])

        let result = merged(base, phone, mac)
        XCTAssertEqual(result.customRules, [second])
        XCTAssertEqual(result.whitelist, ["b.example", "c.example"])
    }

    func testAnEditWinsOverADeletion() {
        let rule = CustomRule(value: "old")
        var edited = rule
        edited.value = "new"
        let base = Preferences(customRules: [rule])
        XCTAssertEqual(merged(base, Preferences(), Preferences(customRules: [edited])).customRules, [edited])
        XCTAssertEqual(merged(base, Preferences(customRules: [edited]), Preferences()).customRules, [edited])
    }

    func testTheLatestEditOfARuleWins() {
        let rule = CustomRule(value: "old")
        var older = rule, newer = rule
        older.value = "older"
        newer.value = "newer"
        let base = SyncDocument(Preferences(customRules: [rule]), now: early)
        let first = SyncDocument(Preferences(customRules: [older]), now: early)
        let second = SyncDocument(Preferences(customRules: [newer]), now: late)
        for result in [
            PreferencesMerge.merge(base: base, local: first, remote: second),
            PreferencesMerge.merge(base: base, local: second, remote: first),
        ] {
            XCTAssertEqual(result.rules.map(\.rule), [newer])
        }
    }

    func testProtectionSwitchStaysOnTheDevice() {
        let remote = SyncDocument(Preferences(isProtectionOn: true), now: early)
        XCTAssertFalse(remote.applied(to: Preferences(isProtectionOn: false)).isProtectionOn)
    }

    func testCategoriesFromANewerVersionSurvive() {
        var remote = SyncDocument(Preferences(), now: early)
        remote.subcategories["future-kind"] = false
        let local = SyncDocument(Preferences(categories: []), now: early)
        let result = PreferencesMerge.merge(base: nil, local: local, remote: remote)
        XCTAssertEqual(result.subcategories["future-kind"], false)
        let next = SyncDocument(result.applied(to: Preferences()), previous: result, now: late)
        XCTAssertEqual(next, result)
    }

    func testRandomIndependentEditsMergeTheSameWayOnBothDevices() {
        var random = SeededGenerator(state: 42)
        for _ in 0..<500 {
            let base = randomPreferences(using: &random)
            var expected = base, phone = base, mac = base
            for rule in base.customRules {
                var edited = rule
                edited.value += "-edited"
                switch Int.random(in: 0..<5, using: &random) {
                case 0: Self.replace(rule, with: edited, of: &phone, and: &expected)
                case 1: Self.replace(rule, with: edited, of: &mac, and: &expected)
                case 2: Self.replace(rule, with: nil, of: &phone, and: &expected)
                case 3: Self.replace(rule, with: nil, of: &mac, and: &expected)
                default: break
                }
            }
            for domain in base.whitelist where Bool.random(using: &random) {
                if Bool.random(using: &random) {
                    phone.whitelist.removeAll { $0 == domain }
                } else {
                    mac.whitelist.removeAll { $0 == domain }
                }
                expected.whitelist.removeAll { $0 == domain }
            }
            for index in 0..<Int.random(in: 0..<4, using: &random) {
                let rule = CustomRule(id: Self.identifier(using: &random), value: "added-\(index)")
                let domain = "added-\(index).example"
                if Bool.random(using: &random) {
                    phone.customRules.append(rule)
                    mac.whitelist.append(domain)
                } else {
                    mac.customRules.append(rule)
                    phone.whitelist.append(domain)
                }
                expected.customRules.append(rule)
                expected.whitelist.append(domain)
            }
            for subcategory in Subcategory.allCases where Bool.random(using: &random) {
                if Bool.random(using: &random) {
                    phone.subcategories.formSymmetricDifference([subcategory])
                } else {
                    mac.subcategories.formSymmetricDifference([subcategory])
                }
                expected.subcategories.formSymmetricDifference([subcategory])
            }

            let old = SyncDocument(base, now: early)
            let local = SyncDocument(phone, previous: old, now: late)
            let remote = SyncDocument(mac, previous: old, now: late)
            let result = PreferencesMerge.merge(base: old, local: local, remote: remote)
            XCTAssertEqual(result, PreferencesMerge.merge(base: old, local: remote, remote: local))
            XCTAssertEqual(result.applied(to: Preferences()).subcategories, expected.subcategories)
            XCTAssertEqual(Set(result.whitelist), Set(expected.whitelist))
            XCTAssertEqual(
                result.rules.map(\.rule).sorted { $0.id.uuidString < $1.id.uuidString },
                expected.customRules.sorted { $0.id.uuidString < $1.id.uuidString }
            )
        }
    }

    func testRandomMergesAreIdempotent() {
        var random = SeededGenerator(state: 7)
        for _ in 0..<500 {
            let base = SyncDocument(randomPreferences(using: &random), now: early)
            let local = SyncDocument(randomPreferences(using: &random), previous: base, now: late)
            let remote = SyncDocument(randomPreferences(using: &random), previous: base, now: early)
            let result = PreferencesMerge.merge(base: base, local: local, remote: remote)
            XCTAssertEqual(result, PreferencesMerge.merge(base: base, local: remote, remote: local))
            XCTAssertEqual(result, PreferencesMerge.merge(base: base, local: result, remote: remote))
            XCTAssertEqual(result, PreferencesMerge.merge(base: base, local: result, remote: result))
            XCTAssertEqual(result, PreferencesMerge.merge(base: result, local: result, remote: result))
        }
    }

    private func merged(_ base: Preferences?, _ local: Preferences, _ remote: Preferences) -> Preferences {
        PreferencesMerge.merge(
            base: base.map { SyncDocument($0, now: early) },
            local: SyncDocument(local, now: late),
            remote: SyncDocument(remote, now: late)
        ).applied(to: local)
    }

    private func randomPreferences(using random: inout SeededGenerator) -> Preferences {
        var preferences = Preferences()
        preferences.categories = Set(Category.allCases.filter { _ in Bool.random(using: &random) })
        preferences.subcategories = Set(Subcategory.allCases.filter { _ in Bool.random(using: &random) })
        preferences.customRules = (0..<8).filter { _ in Bool.random(using: &random) }.map { index in
            CustomRule(
                id: UUID(uuidString: "00000000-0000-0000-0000-00000000000\(index)")!,
                value: "rule-\(Int.random(in: 0..<3, using: &random))"
            )
        }
        preferences.whitelist = (0..<8).filter { _ in Bool.random(using: &random) }.map { "site-\($0).example" }
        return preferences
    }

    private static func replace(
        _ rule: CustomRule, with other: CustomRule?, of first: inout Preferences, and second: inout Preferences
    ) {
        replace(rule, with: other, in: &first)
        replace(rule, with: other, in: &second)
    }

    private static func replace(_ rule: CustomRule, with other: CustomRule?, in preferences: inout Preferences) {
        guard let index = preferences.customRules.firstIndex(of: rule) else { return }
        if let other {
            preferences.customRules[index] = other
        } else {
            preferences.customRules.remove(at: index)
        }
    }

    private static func identifier(using random: inout SeededGenerator) -> UUID {
        let tail = String(random.next() & 0xFFFF_FFFF_FFFF, radix: 16)
        return UUID(uuidString: "10000000-0000-0000-0000-" + String(repeating: "0", count: 12 - tail.count) + tail)!
    }
}

final class SyncValidationTests: XCTestCase {
    private let now = Date(timeIntervalSinceReferenceDate: 5_000)
    private let id = "00000000-0000-0000-0000-000000000001"

    func testInvalidRulesAndDomainsAreDropped() throws {
        let data = payload(
            rules: [
                rule(id: id, kind: "blockURL", value: "ads"),
                rule(id: "not-an-id", kind: "blockURL", value: "ads"),
                rule(id: id, kind: "blockURL", value: "duplicate"),
                rule(id: UUID().uuidString, kind: "runScript", value: "ads"),
                rule(id: UUID().uuidString, kind: "blockURL", value: "  "),
                rule(id: UUID().uuidString, kind: "blockURL", value: "a\\u0000b"),
                rule(id: UUID().uuidString, kind: "blockURL", value: String(repeating: "a", count: 5_000)),
                rule(id: UUID().uuidString, kind: "blockCookies", value: "not a domain"),
                rule(id: UUID().uuidString, kind: "blockURL", value: "ads", types: ["everything"]),
            ],
            whitelist: ["Example.com", "example.com", "*", "", "bad domain", "https://www.example.org/page"]
        )
        let document = try SyncValidation.document(from: data, base: nil, now: now)
        XCTAssertEqual(document.rules.map(\.rule.value), ["ads"])
        XCTAssertEqual(document.whitelist, ["example.com", "example.org"])
    }

    func testAnInvalidEditDoesNotDeleteTheRule() throws {
        let known = CustomRule(id: UUID(uuidString: id)!, value: "ads")
        let base = SyncDocument(Preferences(customRules: [known]), now: now)
        let data = payload(rules: [rule(id: id, kind: "blockURL", value: "")], whitelist: [])
        XCTAssertEqual(try SyncValidation.document(from: data, base: base, now: now).rules, base.rules)
    }

    func testAFutureDateCannotWinForever() throws {
        let data = payload(rules: [rule(id: id, kind: "blockURL", value: "ads", changed: 9e12)], whitelist: [])
        XCTAssertEqual(try SyncValidation.document(from: data, base: nil, now: now).rules.first?.changed, now)
    }

    func testUnreadableAndNewerDataIsRefused() {
        for text in ["", "[]", "{}", #"{"version":0}"#, #"{"version":1,"rules":"none"}"#] {
            XCTAssertThrowsError(try SyncValidation.document(from: Data(text.utf8), base: nil, now: now)) {
                XCTAssertEqual($0 as? SyncValidation.Failure, .unreadable)
            }
        }
        let large = Data(repeating: 0x20, count: SyncValidation.maximumSize + 1)
        XCTAssertThrowsError(try SyncValidation.document(from: large, base: nil, now: now))
        XCTAssertThrowsError(try SyncValidation.document(from: Data(#"{"version":2}"#.utf8), base: nil, now: now)) {
            XCTAssertEqual($0 as? SyncValidation.Failure, .newerVersion)
        }
    }

    func testAccessNeedsTheContainerAndCloudKit() throws {
        let container = "iCloud.org.example.app"
        let signed: [String: Any] = [
            "com.apple.developer.icloud-container-identifiers": [container],
            "com.apple.developer.icloud-services": ["CloudKit"],
        ]
        let plist = try PropertyListSerialization.data(fromPropertyList: signed, format: .xml, options: 0)
        let executable = Data("binary <plist other </plist> data".utf8) + plist + Data("</plist> tail".utf8)
        let found = try XCTUnwrap(CloudAccess.embeddedEntitlements(in: executable))
        XCTAssertTrue(CloudAccess.allows(container, in: found))
        XCTAssertFalse(CloudAccess.allows("iCloud.org.example.other", in: found))
        XCTAssertFalse(CloudAccess.allows(container, in: [:]))
        XCTAssertNil(CloudAccess.embeddedEntitlements(in: Data("<plist></plist>".utf8)))
        XCTAssertNil(CloudAccess.containerIdentifier(in: Bundle(for: Self.self)))
    }

    private func payload(rules: [String], whitelist: [String]) -> Data {
        let domains = whitelist.map { "\"\($0)\"" }.joined(separator: ",")
        return Data("""
        {"version":1,"categories":{},"subcategories":{},"rules":[\(rules.joined(separator: ","))],\
        "whitelist":[\(domains)]}
        """.utf8)
    }

    private func rule(
        id: String, kind: String, value: String, types: [String] = [], changed: Double = 1
    ) -> String {
        let names = types.map { "\"\($0)\"" }.joined(separator: ",")
        return """
        {"changed":\(changed),"rule":{"id":"\(id)","kind":"\(kind)","value":"\(value)","parameter":"",\
        "resourceTypes":[\(names)]}}
        """
    }
}

@MainActor
final class CloudSyncTests: XCTestCase {
    func testTwoDevicesReachTheSameSettings() async {
        let cloud = FakeCloud()
        let phone = Device(cloud), mac = Device(cloud)
        phone.preferences.customRules = [CustomRule(value: "phone")]
        mac.preferences.customRules = [CustomRule(value: "mac")]
        mac.preferences.isProtectionOn = false
        await phone.sync.turnOn()
        await mac.sync.turnOn()
        await phone.sync.sync()
        XCTAssertEqual(Set(phone.preferences.customRules.map(\.value)), ["phone", "mac"])
        XCTAssertEqual(phone.preferences.customRules, mac.preferences.customRules)
        XCTAssertTrue(phone.preferences.isProtectionOn)
        XCTAssertFalse(mac.preferences.isProtectionOn)

        mac.preferences.customRules.removeAll { $0.value == "phone" }
        await mac.sync.sync()
        await phone.sync.sync()
        XCTAssertEqual(phone.preferences.customRules.map(\.value), ["mac"])
    }

    func testNothingIsSentUntilSyncIsTurnedOn() async {
        let cloud = FakeCloud()
        let device = Device(cloud)
        device.preferences.whitelist = ["example.com"]
        device.sync.preferencesChanged()
        await device.sync.sync()
        let calls = await cloud.calls
        XCTAssertEqual(calls, 0)
        XCTAssertEqual(device.sync.status, .off)
    }

    func testAConflictIsMergedAndSavedAgain() async throws {
        let cloud = FakeCloud()
        let phone = Device(cloud)
        await phone.sync.turnOn()
        phone.preferences.whitelist = ["phone.example"]
        let other = SyncDocument(Preferences(whitelist: ["mac.example"]), now: .now)
        await cloud.interrupt(with: try other.encoded())
        await phone.sync.sync()
        XCTAssertEqual(phone.preferences.whitelist, ["mac.example", "phone.example"])
        let stored = try await cloud.document()
        XCTAssertEqual(stored?.whitelist, ["mac.example", "phone.example"])
    }

    func testANewAccountGetsNothingUntilTheUserAgrees() async throws {
        let cloud = FakeCloud()
        let device = Device(cloud)
        device.preferences.whitelist = ["private.example"]
        await device.sync.turnOn()
        await cloud.signIn("second")
        await device.sync.sync()
        XCTAssertEqual(device.sync.status, .accountChanged)
        let before = try await cloud.document()
        XCTAssertNil(before)
        await device.sync.useCurrentAccount()
        let after = try await cloud.document()
        XCTAssertEqual(after?.whitelist, ["private.example"])
    }

    func testAnAccountChangeDuringASyncStopsTheUpload() async throws {
        let cloud = FakeCloud()
        let device = Device(cloud)
        await device.sync.turnOn()
        device.preferences.whitelist = ["private.example"]
        await cloud.signInAfterFetch("second")
        await device.sync.sync()
        XCTAssertEqual(device.sync.status, .accountChanged)
        let stored = try await cloud.document()
        XCTAssertNil(stored)
    }

    func testARuleSafariCannotUseIsHeldBackButNotDeleted() async throws {
        let cloud = FakeCloud()
        let phone = Device(cloud), mac = Device(cloud) { !$0.contains { $0.value == "ads(" } }
        phone.preferences.customRules = [CustomRule(value: "ads("), CustomRule(value: "good")]
        await phone.sync.turnOn()
        await mac.sync.turnOn()
        XCTAssertEqual(mac.preferences.customRules.map(\.value), ["good"])
        mac.preferences.whitelist = ["example.com"]
        await mac.sync.sync()
        await phone.sync.sync()
        XCTAssertEqual(phone.preferences.customRules.map(\.value), ["ads(", "good"])
        XCTAssertEqual(phone.preferences.whitelist, ["example.com"])
    }

    func testUnreadableDataChangesNothingUntilReplaced() async throws {
        let cloud = FakeCloud()
        let device = Device(cloud)
        device.preferences.whitelist = ["example.com"]
        await cloud.store(Data("damaged".utf8))
        await device.sync.turnOn()
        XCTAssertEqual(device.sync.status, .unreadable)
        XCTAssertEqual(device.preferences.whitelist, ["example.com"])
        await device.sync.replaceCloudCopy()
        let stored = try await cloud.document()
        XCTAssertEqual(stored?.whitelist, ["example.com"])
    }

    func testLostLocalSettingsDoNotDeleteTheCloudCopy() async {
        let cloud = FakeCloud()
        let device = Device(cloud)
        device.preferences.whitelist = ["example.com"]
        await device.sync.turnOn()
        device.preferences = Preferences()
        device.restart(preferencesAreIntact: false)
        await device.sync.sync()
        XCTAssertEqual(device.preferences.whitelist, ["example.com"])
    }

    func testFailuresKeepSettingsAndAreReported() async {
        let failures: [(CloudError, SyncStatus)] = [
            (.noAccount, .noAccount), (.restricted, .restricted), (.offline, .offline),
            (.storageFull, .storageFull), (.busy(60), .busy), (.notEntitled, .needsSignedBuild),
        ]
        for (error, status) in failures {
            let cloud = FakeCloud()
            let device = Device(cloud)
            device.preferences.whitelist = ["example.com"]
            await cloud.fail(with: error)
            await device.sync.turnOn()
            XCTAssertEqual(device.sync.status, status)
            XCTAssertEqual(device.preferences.whitelist, ["example.com"])
            await cloud.fail(with: nil)
            await device.sync.sync()
            guard case .upToDate = device.sync.status else {
                XCTFail("Did not recover from \(error)")
                continue
            }
        }
    }

    func testDeletingTheCloudDataTurnsSyncOff() async {
        let cloud = FakeCloud()
        let device = Device(cloud)
        device.preferences.whitelist = ["example.com"]
        await device.sync.turnOn()
        await cloud.fail(with: .deletedByUser)
        await device.sync.sync()
        XCTAssertEqual(device.sync.status, .deletedInCloud)
        XCTAssertFalse(device.sync.isOn)
        XCTAssertEqual(device.preferences.whitelist, ["example.com"])
    }

    func testAnUnsignedBuildReportsItInsteadOfSyncing() async {
        XCTAssertNil(CloudKitSettings())
        let device = Device(nil)
        await device.sync.turnOn()
        XCTAssertFalse(device.sync.isOn)
        XCTAssertEqual(device.sync.status, .needsSignedBuild)
    }
}

@MainActor
private final class Device {
    var preferences = Preferences()
    private(set) var sync: CloudSync
    private let make: () -> CloudSync

    init(_ cloud: FakeCloud?, verify: @escaping @MainActor ([CustomRule]) async -> Bool = { _ in true }) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString)/sync.json")
        make = { CloudSync(cloud: cloud, stateURL: url, delay: .seconds(600), verify: verify) }
        sync = make()
        connect(preferencesAreIntact: true)
    }

    func restart(preferencesAreIntact: Bool) {
        sync = make()
        connect(preferencesAreIntact: preferencesAreIntact)
    }

    private func connect(preferencesAreIntact: Bool) {
        sync.connect(preferencesAreIntact: preferencesAreIntact) { [unowned self] in
            preferences
        } apply: { [unowned self] in
            preferences = $0
        }
    }
}

private actor FakeCloud: SettingsCloud {
    private(set) var calls = 0
    private var user = "first"
    private var copies: [String: CloudCopy] = [:]
    private var revision = 0
    private var failure: CloudError?
    private var interruption: Data?
    private var nextUser: String?

    func account() throws -> String {
        try check()
        return user
    }

    func prepare() throws { try check() }

    func fetch() throws -> CloudCopy? {
        try check()
        let copy = copies[user]
        if let nextUser { user = nextUser }
        nextUser = nil
        return copy
    }

    func save(_ data: Data, replacing copy: CloudCopy?) throws {
        try check()
        if let interruption {
            store(interruption)
            self.interruption = nil
        }
        guard copies[user]?.tag == copy?.tag else { throw CloudError.conflict }
        store(data)
    }

    func store(_ data: Data) {
        revision += 1
        copies[user] = CloudCopy(data: data, tag: Data("\(revision)".utf8))
    }

    func document() throws -> SyncDocument? {
        try copies[user].map { try JSONDecoder().decode(SyncDocument.self, from: $0.data) }
    }

    func signIn(_ name: String) { user = name }
    func signInAfterFetch(_ name: String) { nextUser = name }
    func fail(with error: CloudError?) { failure = error }
    func interrupt(with data: Data) { interruption = data }

    private func check() throws {
        calls += 1
        if let failure { throw failure }
    }
}

private struct SeededGenerator: RandomNumberGenerator {
    var state: UInt64

    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var value = state
        value = (value ^ (value >> 30)) &* 0xBF58_476D_1CE4_E5B9
        value = (value ^ (value >> 27)) &* 0x94D0_49BB_1331_11EB
        return value ^ (value >> 31)
    }
}
