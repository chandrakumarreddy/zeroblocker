import Foundation

struct UpdatedLists: Codable, Sendable {
    var failures: [String: String]
    var statuses: [String: SourceStatus]
}

extension FilterLibrary {
    func updated(_ sources: [FilterSource], force: Bool) async -> UpdatedLists {
        UpdatedLists(failures: await update(sources, force: force), statuses: await statuses())
    }
}

#if os(macOS)
enum RuleJob: Codable, Sendable {
    case build(RuleBuildRequest)
    case update(directory: URL, sources: [String], force: Bool)
    case check(Category, directory: URL, whitelist: [String])
    case verify([SafariRule])
}

struct RuleReply<Value: Codable>: Codable {
    var value: Value?
    var error: String?
}

@MainActor
enum RuleWorker {
    enum Failure: LocalizedError {
        case stopped
        case reported(String)

        var errorDescription: String? {
            switch self {
            case .stopped: "The rule builder stopped unexpectedly."
            case .reported(let reason): reason
            }
        }
    }

    nonisolated static let replyName = "reply.json"
    nonisolated static let executable = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RuleWorker")
    nonisolated static let isBundled = FileManager.default.isExecutableFile(atPath: executable.path)

    private static var last: Task<Void, Never>?

    static func run<Value: Codable & Sendable>(_ job: RuleJob) async throws -> Value {
        if case .verify = job { return try await launch(job) }
        let previous = last
        let task = Task<Value, any Error> {
            await previous?.value
            return try await launch(job)
        }
        last = Task { _ = await task.result }
        return try await task.value
    }

    private static func launch<Value: Codable & Sendable>(_ job: RuleJob) async throws -> Value {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("Job-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let input = folder.appendingPathComponent("request.json")
        try JSONEncoder().encode(job).write(to: input)
        let process = Process()
        process.executableURL = executable
        process.arguments = [input.path]
        let status = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Int32, any Error>) in
            process.terminationHandler = { continuation.resume(returning: $0.terminationStatus) }
            do {
                try process.run()
            } catch {
                process.terminationHandler = nil
                continuation.resume(throwing: error)
            }
        }
        guard status == 0 else { throw Failure.stopped }
        let output = folder.appendingPathComponent(replyName)
        let reply = try JSONDecoder().decode(RuleReply<Value>.self, from: Data(contentsOf: output))
        guard let value = reply.value else { throw Failure.reported(reply.error ?? "") }
        return value
    }
}
#endif
