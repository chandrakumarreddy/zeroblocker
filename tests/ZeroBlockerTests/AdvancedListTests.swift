import XCTest

final class AdvancedListTests: XCTestCase {
    private let rule = "example.com##+js(set-constant, ads, false)"

    func testANewListRunsNothingUntilItIsTrusted() throws {
        var list = try AdvancedList(name: "Mine", text: rule)
        XCTAssertEqual(Preferences(advancedLists: [list]).trustedScriptlets, [])

        list.trust()
        XCTAssertEqual(Preferences(advancedLists: [list]).trustedScriptlets, [
            Scriptlet(
                name: "set-constant", arguments: ["ads", "false"], domains: ["example.com"], excludedDomains: [],
                sourceID: list.sourceID
            ),
        ])

        list.distrust()
        XCTAssertEqual(Preferences(advancedLists: [list]).trustedScriptlets, [])
    }

    func testOnlyTrustedListsRun() throws {
        var trusted = try AdvancedList(name: "One", text: rule)
        trusted.trust()
        let other = try AdvancedList(name: "Two", text: "other.example##+js(aopr, ads)")
        let scriptlets = Preferences(advancedLists: [other, trusted]).trustedScriptlets
        XCTAssertEqual(scriptlets.map(\.sourceID), [trusted.sourceID])
    }

    func testChangingTheTextResetsTrust() throws {
        var list = try AdvancedList(name: "Mine", text: rule)
        list.trust()
        list.name = "Renamed"
        try list.replaceText(with: rule)
        XCTAssertTrue(list.isTrusted)

        let id = list.id
        try list.replaceText(with: rule + "\n")
        XCTAssertFalse(list.isTrusted)
        XCTAssertEqual(list.id, id)
        XCTAssertEqual(list.name, "Renamed")
    }

    func testARejectedEditKeepsTheOldList() throws {
        var list = try AdvancedList(name: "Mine", text: rule)
        list.trust()
        let old = list
        XCTAssertThrowsError(try list.replaceText(with: "! nothing here"))
        XCTAssertEqual(list, old)
    }

    func testUnderstoodAndSkippedRulesAreCounted() throws {
        let list = try AdvancedList(name: "Mixed", text: """
        ! A note
        a.example##+js(set-constant, ads, false)
        a.example,b.example#%#//scriptlet('ubo-aopr.js', 'ads')
        b.example#@#+js(ubo-aopr.js, ads)
        a.example##+js(trusted-set-cookie, a, b)
        a.example#%#alert(1)
        a.example#?#.ad:has-text(Ad)
        a.example##.ad
        ||ads.example^
        """)
        XCTAssertEqual(list.understood, 3)
        XCTAssertEqual(list.skipped, 5)
        XCTAssertEqual(list.scriptlets.map(\.name), ["set-constant", "ubo-aopr.js"])
        XCTAssertEqual(list.scriptlets.map(\.domains), [["a.example"], ["a.example"]])
    }

    func testListsWithNothingToRunAreRejected() {
        for text in ["", "! note", "||ads.example^", "a.example##+js(unknown)", "a.example#%#alert(1)"] {
            XCTAssertThrowsError(try AdvancedList(name: "Empty", text: text), text) {
                XCTAssertEqual($0 as? AdvancedList.Problem, .noRules)
            }
        }
        let long = rule + String(repeating: "\n", count: AdvancedList.maximumSize)
        XCTAssertThrowsError(try AdvancedList(name: "Long", text: long)) {
            XCTAssertEqual($0 as? AdvancedList.Problem, .tooLong)
        }
    }

    func testRulesWithoutASiteAreReportedAsRunningEverywhere() throws {
        XCTAssertFalse(try AdvancedList(name: "One", text: rule).runsOnEverySite)
        XCTAssertTrue(try AdvancedList(name: "All", text: rule + "\n##+js(aopr, ads)").runsOnEverySite)
        XCTAssertTrue(try AdvancedList(name: "Most", text: "~a.example##+js(aopr, ads)").runsOnEverySite)
    }

    func testSupportedNamesMatchTheScriptRuntime() throws {
        let root = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        let script = try String(
            contentsOf: root.appending(path: "Xcode/WebExtension/Resources/scriptlets.js"), encoding: .utf8
        )
        let names = script.matches(of: /define\(\s*"([^"]+)"/).flatMap { $0.output.1.split(separator: " ") }
        XCTAssertEqual(Set(names.map(String.init)), ScriptletNames.supported)
    }

    func testTheLogNamesTheList() throws {
        let list = try AdvancedList(name: "Mine", text: rule)
        let source = try XCTUnwrap(FilterSource.catalogue.first)
        let preferences = Preferences(advancedLists: [list])
        XCTAssertEqual(preferences.sourceName(list.sourceID), "Mine")
        XCTAssertEqual(preferences.sourceName(source.id), source.name)
        XCTAssertNil(preferences.sourceName("removed"))
    }

    func testOldSettingsStillLoadAndListsAreSaved() throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let old: [String: Any] = [
            "isProtectionOn": false, "categories": [Category.ads.rawValue],
            "subcategories": [Subcategory.videoAds.rawValue], "customRules": [], "whitelist": ["a.example"],
        ]
        try JSONSerialization.data(withJSONObject: old).write(to: directory.appending(path: "preferences.json"))
        let store = SharedStore(directory: directory, isShared: false)
        var preferences = try store.loadPreferences()
        XCTAssertFalse(preferences.isProtectionOn)
        XCTAssertEqual(preferences.whitelist, ["a.example"])
        XCTAssertEqual(preferences.trustedScriptlets, [])

        var list = try AdvancedList(name: "Mine", text: rule)
        list.trust()
        preferences.advancedLists = [list]
        try store.save(preferences)
        XCTAssertEqual(try store.loadPreferences(), preferences)
    }

    func testEverythingIsBlockedOnAFirstLaunch() {
        let preferences = Preferences()
        XCTAssertEqual(preferences.activeSubcategories, Set(Subcategory.allCases))
        XCTAssertTrue(preferences.blocksYouTubeAds)
        XCTAssertTrue(preferences.blocksXAds)
    }

    func testAdultBlockingTurnsOnOnceForSettingsFromAnOlderVersion() throws {
        let folder = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SharedStore(directory: folder, isShared: true)
        var fields = try XCTUnwrap(
            JSONSerialization.jsonObject(with: JSONEncoder().encode(Preferences())) as? [String: Any]
        )
        fields["categories"] = ["ads"]
        fields["hasAdultDefault"] = nil
        try JSONSerialization.data(withJSONObject: fields).write(to: folder.appending(path: "preferences.json"))

        var preferences = try store.loadPreferences()
        XCTAssertEqual(preferences.categories, [.ads, .adult])

        preferences.categories.remove(.adult)
        try store.save(preferences)
        XCTAssertEqual(try store.loadPreferences().categories, [.ads])
    }

    func testRegionalListsFollowTheLanguagesAndCountryOfTheDevice() {
        XCTAssertEqual(FilterSource.regions(languages: ["en"], country: "IN"), ["India and South Asia"])
        XCTAssertEqual(FilterSource.regions(languages: ["en", "de"], country: "FR"), ["Germany", "France"])
        XCTAssertEqual(FilterSource.regions(languages: ["en"], country: "US"), [])
        XCTAssertEqual(FilterSource.regions(languages: ["ta"], country: nil), ["India and South Asia"])
    }

    func testMacBuildsWithoutATeamShareAFolderOutsideTheAppGroup() throws {
        let folder = try XCTUnwrap(SharedFolder.url(group: ".example.zeroblocker"))
        XCTAssertTrue(folder.path.hasSuffix("/Library/Application Support/example.zeroblocker"))
        XCTAssertFalse(folder.path.contains("/Containers/"))
    }

    func testSettingsAreSavedWhenTheSharedFolderIsNotWritable() throws {
        let parent = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: parent.path)
            try? FileManager.default.removeItem(at: parent)
        }
        let locked = parent.appending(path: "locked")
        try FileManager.default.createDirectory(at: locked, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: locked.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: locked.path) }
        for container in [locked, locked.appending(path: "group")] {
            let store = SharedStore(container: container, fallback: parent.appending(path: "own"))
            XCTAssertFalse(store.isShared)
            XCTAssertNoThrow(try store.save(Preferences()))
        }
        let shared = SharedStore(container: parent.appending(path: "group"), fallback: parent.appending(path: "own"))
        XCTAssertTrue(shared.isShared)
    }

    func testSyncNeverSendsOrChangesLists() throws {
        var list = try AdvancedList(name: "Private list", text: rule)
        list.trust()
        let now = Date(timeIntervalSinceReferenceDate: 1_000)
        let mine = Preferences(advancedLists: [list])
        let local = SyncDocument(mine, now: now)
        XCTAssertEqual(local, SyncDocument(Preferences(), now: now))
        let sent = try XCTUnwrap(String(data: local.encoded(), encoding: .utf8))
        XCTAssertFalse(sent.contains("Private list"))
        XCTAssertFalse(sent.contains("set-constant"))

        let theirs = Preferences(customRules: [CustomRule(value: "ads")], whitelist: ["a.example"])
        let remote = SyncDocument(theirs, now: now)
        let merged = PreferencesMerge.merge(base: local, local: local, remote: remote).applied(to: mine)
        XCTAssertEqual(merged.whitelist, ["a.example"])
        XCTAssertEqual(merged.advancedLists, [list])
    }
}
