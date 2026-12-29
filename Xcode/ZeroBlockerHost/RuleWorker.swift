#if os(macOS)
import Foundation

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

    static func run(_ request: RuleBuildRequest) async throws -> BuiltRules {
        let input = request.output.appendingPathComponent("request.json")
        try JSONEncoder().encode(request).write(to: input)
        let process = Process()
        process.executableURL = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/RuleWorker")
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
        let output = request.output.appendingPathComponent(RuleBuildReply.fileName)
        let reply = try JSONDecoder().decode(RuleBuildReply.self, from: Data(contentsOf: output))
        guard let rules = reply.rules else { throw Failure.reported(reply.error ?? "") }
        return rules
    }
}
#endif
