import Foundation

enum UpdateOutcome: Equatable, Sendable {
    case updated
    case unchanged
}

enum FilterUpdateError: LocalizedError, Equatable, Sendable {
    case insecureURL
    case badStatus(Int)
    case notAFilterList
    case tooSmall
    case tooLarge
    case network(String)
    case storage(String)

    var errorDescription: String? {
        switch self {
        case .insecureURL: "The list is not served over HTTPS."
        case .badStatus(let code): "The server answered with status \(code)."
        case .notAFilterList: "The server sent a web page instead of a list."
        case .tooSmall: "The list is empty or too small."
        case .tooLarge: "The list is too large."
        case .network(let reason), .storage(let reason): reason
        }
    }
}

struct SourceStatus: Codable, Equatable, Sendable {
    var url: URL?
    var lastChecked: Date?
    var lastChanged: Date?
    var byteSize = 0
    var etag: String?
    var lastModified: String?
    var lastError: String?
}

actor FilterUpdater {
    private static let maximumDownloads = 2
    private static let minimumBytes = 128
    static let checkInterval: TimeInterval = 24 * 60 * 60

    private let directory: URL
    private let session: URLSession
    private let maximumBytes: Int
    private var records: [String: SourceStatus]

    private var metadataURL: URL { directory.appendingPathComponent("metadata.json") }

    init(directory: URL, session: URLSession = FilterUpdater.makeSession(), maximumBytes: Int = 16_000_000) {
        self.directory = directory
        self.session = session
        self.maximumBytes = maximumBytes
        let metadata = try? Data(contentsOf: directory.appendingPathComponent("metadata.json"))
        records = metadata.flatMap { try? JSONDecoder().decode([String: SourceStatus].self, from: $0) } ?? [:]
    }

    static func makeSession() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpShouldSetCookies = false
        configuration.urlCache = nil
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 30
        configuration.timeoutIntervalForResource = 300
        return URLSession(configuration: configuration)
    }

    func update<Source: DownloadableList>(
        _ sources: [Source],
        force: Bool = false
    ) async -> [String: Result<UpdateOutcome, FilterUpdateError>] {
        var results: [String: Result<UpdateOutcome, FilterUpdateError>] = [:]
        var due: [Source] = []
        var seen: Set<String> = []
        for source in sources where seen.insert(source.id).inserted {
            if force || isStale(source, after: Self.checkInterval) {
                due.append(source)
            } else {
                results[source.id] = .success(.unchanged)
            }
        }
        await withTaskGroup(of: (String, Result<UpdateOutcome, FilterUpdateError>).self) { group in
            var pending = due.makeIterator()
            for source in due.prefix(Self.maximumDownloads) {
                _ = pending.next()
                group.addTask { (source.id, await self.refresh(source.id, from: source.download)) }
            }
            for await (id, result) in group {
                results[id] = result
                if let source = pending.next() {
                    group.addTask { (source.id, await self.refresh(source.id, from: source.download)) }
                }
            }
        }
        return results
    }

    func statuses() -> [String: SourceStatus] {
        records
    }

    func status(for source: some DownloadableList) -> SourceStatus? {
        records[source.id]
    }

    func isStale(_ source: some DownloadableList, after interval: TimeInterval) -> Bool {
        guard let status = records[source.id], status.url == source.download, let lastChecked = status.lastChecked,
              hasCopy(of: source.id)
        else { return true }
        let age = Date.now.timeIntervalSince(lastChecked)
        return age < 0 || age >= interval
    }

    func cachedData(for source: some DownloadableList) -> Data? {
        try? Data(contentsOf: cachedURL(for: source), options: .mappedIfSafe)
    }

    func cachedURL(for source: some DownloadableList) -> URL {
        fileURL(for: source.id)
    }

    func inputs(for sources: [FilterSource]) -> [FilterInput] {
        sources.compactMap { source in
            cachedData(for: source).map {
                FilterInput(sourceID: source.id, subcategory: source.subcategory, format: source.format, data: $0)
            }
        }
    }

    private func fileURL(for id: String) -> URL {
        directory.appendingPathComponent(id).appendingPathExtension("list")
    }

    private func hasCopy(of id: String) -> Bool {
        FileManager.default.fileExists(atPath: fileURL(for: id).path)
    }

    private func refresh(_ id: String, from url: URL) async -> Result<UpdateOutcome, FilterUpdateError> {
        do {
            let request = try request(for: id, url: url)
            let download = ListDownload(limit: maximumBytes)
            defer { try? FileManager.default.removeItem(at: download.file) }
            let (body, response) = try await download.run(request, in: session)
            return .success(try store(body, response: response, id: id, request: request))
        } catch {
            let failure = error as? FilterUpdateError ?? .network(error.localizedDescription)
            records[id, default: SourceStatus()].lastError = failure.localizedDescription
            try? saveMetadata()
            return .failure(failure)
        }
    }

    private func request(for id: String, url: URL) throws -> URLRequest {
        guard url.scheme?.lowercased() == "https" else { throw FilterUpdateError.insecureURL }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData)
        request.httpShouldHandleCookies = false
        request.setValue("ZeroBlocker", forHTTPHeaderField: "User-Agent")
        request.setValue("en", forHTTPHeaderField: "Accept-Language")
        if let status = records[id], status.url == url, hasCopy(of: id) {
            request.setValue(status.etag, forHTTPHeaderField: "If-None-Match")
            request.setValue(status.lastModified, forHTTPHeaderField: "If-Modified-Since")
        }
        return request
    }

    private func store(
        _ body: DownloadedList,
        response: HTTPURLResponse,
        id: String,
        request: URLRequest
    ) throws -> UpdateOutcome {
        let isConditional = request.value(forHTTPHeaderField: "If-None-Match") != nil
            || request.value(forHTTPHeaderField: "If-Modified-Since") != nil
        var status = records[id] ?? SourceStatus()
        var outcome = UpdateOutcome.unchanged
        if response.statusCode != 304 || !isConditional {
            guard response.statusCode == 200 else { throw FilterUpdateError.badStatus(response.statusCode) }
            try validate(body)
            if !FileManager.default.contentsEqual(atPath: body.file.path, andPath: fileURL(for: id).path) {
                try adopt(body.file, as: fileURL(for: id))
                status.lastChanged = .now
                outcome = .updated
            }
            status.url = request.url
            status.etag = response.value(forHTTPHeaderField: "ETag")
            status.lastModified = response.value(forHTTPHeaderField: "Last-Modified")
            status.byteSize = body.size
        }
        status.lastChecked = .now
        status.lastError = nil
        records[id] = status
        try saveMetadata()
        return outcome
    }

    private func validate(_ body: DownloadedList) throws {
        let start = String(decoding: body.start, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
        guard !start.hasPrefix("<") else { throw FilterUpdateError.notAFilterList }
        guard body.size >= Self.minimumBytes, !start.isEmpty else { throw FilterUpdateError.tooSmall }
    }

    private func saveMetadata() throws {
        try persist(JSONEncoder().encode(records), to: metadataURL)
    }

    private func adopt(_ file: URL, as url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            guard rename(file.path, url.path) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        } catch {
            throw FilterUpdateError.storage(error.localizedDescription)
        }
    }

    private func persist(_ data: Data, to url: URL) throws {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
        } catch {
            throw FilterUpdateError.storage(error.localizedDescription)
        }
    }
}

private struct DownloadedList: Sendable {
    let file: URL
    var start = Data()
    var size = 0
}

private final class ListDownload: NSObject, URLSessionDataDelegate, @unchecked Sendable {
    private static let startSize = 1024

    let file = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).download")
    private let limit: Int
    private let lock = NSLock()
    private var body: DownloadedList
    private var handle: FileHandle?
    private var failure: FilterUpdateError?
    private var continuation: CheckedContinuation<(DownloadedList, HTTPURLResponse), any Error>?

    init(limit: Int) {
        self.limit = limit
        body = DownloadedList(file: file)
    }

    func run(_ request: URLRequest, in session: URLSession) async throws -> (DownloadedList, HTTPURLResponse) {
        let task = session.dataTask(with: request)
        task.delegate = self
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { continuation in
                lock.withLock { self.continuation = continuation }
                task.resume()
            }
        } onCancel: {
            task.cancel()
        }
    }

    func urlSession(
        _ session: URLSession,
        task: URLSessionTask,
        willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest,
        completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        guard request.url?.scheme?.lowercased() == "https" else {
            lock.withLock { failure = .insecureURL }
            completionHandler(nil)
            task.cancel()
            return
        }
        completionHandler(request)
    }

    func urlSession(
        _ session: URLSession,
        dataTask: URLSessionDataTask,
        didReceive response: URLResponse,
        completionHandler: @escaping @Sendable (URLSession.ResponseDisposition) -> Void
    ) {
        let isTooLarge = response.expectedContentLength > Int64(limit)
        if isTooLarge { lock.withLock { failure = .tooLarge } }
        completionHandler(isTooLarge ? .cancel : .allow)
    }

    func urlSession(_ session: URLSession, dataTask: URLSessionDataTask, didReceive data: Data) {
        let hasFailed = lock.withLock {
            guard failure == nil else { return true }
            guard body.size + data.count <= limit else {
                failure = .tooLarge
                return true
            }
            do {
                try append(data)
            } catch {
                failure = .storage(error.localizedDescription)
            }
            return failure != nil
        }
        if hasFailed { dataTask.cancel() }
    }

    private func append(_ data: Data) throws {
        if handle == nil {
            try Data().write(to: file)
            handle = try FileHandle(forWritingTo: file)
        }
        try handle?.write(contentsOf: data)
        body.start.append(data.prefix(Self.startSize - body.start.count))
        body.size += data.count
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: (any Error)?) {
        let (body, failure, continuation) = lock.withLock {
            defer { self.continuation = nil }
            try? handle?.close()
            handle = nil
            return (self.body, self.failure, self.continuation)
        }
        if let error = failure ?? error {
            continuation?.resume(throwing: error)
        } else if let response = task.response as? HTTPURLResponse {
            continuation?.resume(returning: (body, response))
        } else {
            continuation?.resume(throwing: URLError(.badServerResponse))
        }
    }
}
