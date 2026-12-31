import XCTest

final class FilterUpdaterTests: XCTestCase {
    private static let list = "! Invented list\n" + (1...20).map { "||ads\($0).example.com^\n" }.joined()

    private let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    private let source = FilterUpdaterTests.source("https://lists.example.com/list.txt")

    override func setUp() {
        StubProtocol.reset()
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
    }

    func testDownloadIsCachedForTheCompiler() async throws {
        StubProtocol.reply(body: Self.list)
        let updater = makeUpdater()
        let results = await updater.update([source])
        XCTAssertEqual(results, [source.id: .success(.updated)])

        let inputs = await updater.inputs(for: [source])
        XCTAssertEqual(inputs.map(\.sourceID), [source.id])
        XCTAssertEqual(inputs.first?.subcategory, .trackers)
        XCTAssertEqual(inputs.first?.data, Data(Self.list.utf8))

        let status = await updater.status(for: source)
        XCTAssertEqual(status?.byteSize, Self.list.utf8.count)
        XCTAssertNotNil(status?.lastChanged)
        XCTAssertNil(status?.lastError)

        let request = try XCTUnwrap(StubProtocol.requests.first)
        XCTAssertNil(request.value(forHTTPHeaderField: "Cookie"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "ZeroBlocker")
    }

    func testNotModifiedKeepsTheCopyAndUpdatesTheCheckedDate() async throws {
        let updater = await updaterWithCopy()
        let before = await updater.status(for: source)
        StubProtocol.reply(status: 304)
        let results = await updater.update([source], force: true)
        XCTAssertEqual(results, [source.id: .success(.unchanged)])
        XCTAssertEqual(StubProtocol.requests.last?.value(forHTTPHeaderField: "If-None-Match"), "\"one\"")

        let after = await updater.status(for: source)
        XCTAssertGreaterThan(try XCTUnwrap(after?.lastChecked), try XCTUnwrap(before?.lastChecked))
        XCTAssertEqual(after?.lastChanged, before?.lastChanged)
        await assertCopyIsKept(by: updater)
    }

    func testRecentlyCheckedSourceIsSkippedUnlessForced() async {
        let updater = await updaterWithCopy()
        let results = await updater.update([source], force: false)
        XCTAssertEqual(results, [source.id: .success(.unchanged)])
        XCTAssertEqual(StubProtocol.requests.count, 1)
        _ = await updater.update([source], force: true)
        XCTAssertEqual(StubProtocol.requests.count, 2)
    }

    func testBadAnswersKeepTheLastGoodCopy() async {
        let updater = await updaterWithCopy()
        let page = "<!DOCTYPE html><html>" + String(repeating: "<p>Sign in</p>", count: 50) + "</html>"
        let cases: [(Int, String, FilterUpdateError)] = [
            (200, page, .notAFilterList),
            (500, Self.list, .badStatus(500)),
            (200, String(repeating: "a", count: 5_000), .tooLarge),
            (200, "", .tooSmall),
            (200, "! Title", .tooSmall),
        ]
        for (code, body, error) in cases {
            StubProtocol.reply(status: code, body: body)
            let results = await updater.update([source], force: true)
            XCTAssertEqual(results, [source.id: .failure(error)])
            let status = await updater.status(for: source)
            XCTAssertEqual(status?.lastError, error.localizedDescription)
            await assertCopyIsKept(by: updater)
        }
    }

    func testInsecureURLIsRefused() async {
        StubProtocol.reply(body: Self.list)
        let insecure = Self.source("http://lists.example.com/list.txt")
        let results = await makeUpdater().update([insecure])
        XCTAssertEqual(results, [insecure.id: .failure(.insecureURL)])
        XCTAssertTrue(StubProtocol.requests.isEmpty)
    }

    func testRedirectToInsecureURLIsRefused() async {
        StubProtocol.reply(status: 302, headers: ["Location": "http://lists.example.com/list.txt"])
        let results = await makeUpdater().update([source])
        XCTAssertEqual(results, [source.id: .failure(.insecureURL)])
        XCTAssertEqual(StubProtocol.requests.count, 1)
    }

    func testMetadataSurvivesANewInstance() async {
        let first = await updaterWithCopy()
        let saved = await first.status(for: source)
        let second = makeUpdater()
        let loaded = await second.status(for: source)
        XCTAssertNotNil(loaded)
        XCTAssertEqual(loaded, saved)
        let isStale = await second.isStale(source, after: 3_600)
        XCTAssertFalse(isStale)
        let isStaleNow = await second.isStale(source, after: 0)
        XCTAssertTrue(isStaleNow)
    }

    func testEverySourceInALongListIsDownloaded() async {
        StubProtocol.reply(body: Self.list)
        let results = await makeUpdater().update(FilterSource.catalogue)
        XCTAssertEqual(Set(results.keys), Set(FilterSource.catalogue.map(\.id)))
        XCTAssertTrue(results.values.allSatisfy { $0 == .success(.updated) })
    }

    func testCataloguesShareACacheWithoutCollisions() {
        let lists = FilterSource.catalogue.map { ($0.id, $0.download) }
            + InAppSource.catalogue.map { ($0.id, $0.download) }
        XCTAssertEqual(Set(lists.map(\.0)).count, lists.count)
        XCTAssertEqual(Set(lists.map(\.1)).count, lists.count)
        XCTAssertTrue(lists.allSatisfy { $0.1.scheme == "https" })
    }

    private static func source(_ url: String) -> FilterSource {
        FilterSource(
            id: "invented",
            name: "Invented",
            homepage: URL(string: "https://lists.example.com")!,
            download: URL(string: url)!,
            license: "MIT",
            subcategory: .trackers,
            format: .adblock
        )
    }

    private func makeUpdater() -> FilterUpdater {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return FilterUpdater(
            directory: directory,
            session: URLSession(configuration: configuration),
            maximumBytes: 4_000
        )
    }

    private func updaterWithCopy() async -> FilterUpdater {
        StubProtocol.reply(body: Self.list, headers: ["ETag": "\"one\""])
        let updater = makeUpdater()
        _ = await updater.update([source])
        return updater
    }

    func testRulesAreReadAgainAfterTheyAreReleased() async throws {
        StubProtocol.reply(body: Self.list)
        let library = try makeLibrary()
        _ = await library.update([source], force: true)
        try await library.compile([source])
        let first = try await library.files(for: Preferences())
        let second = try await library.files(for: Preferences())
        let relaunched = try await makeLibrary().files(for: Preferences())
        XCTAssertGreaterThan(first.counts.values.reduce(0, +), 20)
        XCTAssertEqual(second.files, first.files)
        XCTAssertEqual(relaunched.files, first.files)
    }

    func testLostRulesAreReportedAndThenRebuilt() async throws {
        StubProtocol.reply(body: Self.list)
        let library = try makeLibrary()
        _ = await library.update([source], force: true)
        try await library.compile([source])
        let first = try await library.files(for: Preferences())
        try FileManager.default.removeItem(at: directory.appendingPathComponent("compiled.rules"))
        do {
            _ = try await library.files(for: Preferences())
            XCTFail("Lost rules were not reported")
        } catch {}
        try await library.compile([source])
        let rebuilt = try await library.files(for: Preferences())
        XCTAssertEqual(rebuilt.files, first.files)
    }

    func testBuiltRulesAreWrittenAsTheFilesSafariLoads() async throws {
        StubProtocol.reply(body: Self.list)
        let library = try makeLibrary()
        _ = await library.update([source], force: true)
        let output = directory.appendingPathComponent("output")
        let built = try await library.build([source], for: Preferences(), into: output)
        let expected = try await library.files(for: Preferences())
        let store = SharedStore(directory: directory.appendingPathComponent("shared"), isShared: true)
        let fresh = SharedStore(directory: output, isShared: false)
        XCTAssertNil(built.problem)
        XCTAssertNotNil(built.summary.compiled)
        for blocker in ContentBlocker.allCases {
            try store.adopt(blocker, from: fresh)
            XCTAssertEqual(store.rules(for: blocker), expected.files[blocker])
            XCTAssertEqual(built.digests[blocker], expected.files[blocker]?.digest)
        }
    }

    func testRulesAreBuiltWhenProtectionIsOff() async throws {
        var preferences = Preferences()
        preferences.isProtectionOn = false
        let output = directory.appendingPathComponent("output")
        let built = try await makeLibrary().build([], for: preferences, into: output)
        XCTAssertNil(built.problem)
        let rebuilt = try await makeLibrary().build(nil, for: preferences, into: output)
        XCTAssertNil(rebuilt.problem)
        XCTAssertEqual(rebuilt.digests, built.digests)
        let rules = try XCTUnwrap(SharedStore(directory: output, isShared: false).rules(for: .ads))
        XCTAssertEqual(try JSONDecoder().decode([SafariRule].self, from: rules).count, 1)
    }

    private func makeLibrary() throws -> FilterLibrary {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        return FilterLibrary(
            directory: directory,
            builder: try RuleBuilder(starter: Data("{}".utf8)),
            supportsFrameURL: false,
            session: URLSession(configuration: configuration)
        )
    }

    private func assertCopyIsKept(by updater: FilterUpdater, line: UInt = #line) async {
        let data = await updater.cachedData(for: source)
        XCTAssertEqual(data, Data(Self.list.utf8), line: line)
    }
}

private final class StubProtocol: URLProtocol, @unchecked Sendable {
    private struct State {
        var status = 200
        var body = Data()
        var headers: [String: String] = [:]
        var requests: [URLRequest] = []
    }

    private static let lock = NSLock()
    nonisolated(unsafe) private static var state = State()

    static var requests: [URLRequest] { lock.withLock { state.requests } }

    static func reset() {
        lock.withLock { state = State() }
    }

    static func reply(status: Int = 200, body: String = "", headers: [String: String] = [:]) {
        lock.withLock {
            state.status = status
            state.body = Data(body.utf8)
            state.headers = headers
        }
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        let state = Self.lock.withLock {
            Self.state.requests.append(request)
            return Self.state
        }
        let response = HTTPURLResponse(
            url: request.url!, statusCode: state.status, httpVersion: "HTTP/1.1", headerFields: state.headers
        )!
        if let location = state.headers["Location"].flatMap({ URL(string: $0) }) {
            client?.urlProtocol(self, wasRedirectedTo: URLRequest(url: location), redirectResponse: response)
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: state.body)
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}
