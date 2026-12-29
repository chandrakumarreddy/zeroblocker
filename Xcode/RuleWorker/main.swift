import Foundation

guard CommandLine.arguments.count == 2,
      let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
      let job = try? JSONDecoder().decode(RuleJob.self, from: data)
else {
    exit(2)
}

func reply<Value: Codable>(_ work: () async throws -> Value) async throws {
    var reply = RuleReply<Value>()
    do {
        reply.value = try await work()
    } catch {
        reply.error = error.localizedDescription
    }
    let output = URL(fileURLWithPath: CommandLine.arguments[1]).deletingLastPathComponent()
    try JSONEncoder().encode(reply).write(to: output.appendingPathComponent(RuleWorker.replyName))
}

func library(in directory: URL, starter: Data = Data("{}".utf8), supportsFrameURL: Bool = false) throws -> FilterLibrary {
    FilterLibrary(
        directory: directory,
        builder: try RuleBuilder(starter: starter),
        supportsFrameURL: supportsFrameURL,
        session: FilterUpdater.makeSession()
    )
}

func sources(_ ids: [String]) -> [FilterSource] {
    FilterSource.catalogue.filter { ids.contains($0.id) }
}

switch job {
case let .build(request):
    try await reply {
        try await library(
            in: request.directory,
            starter: Data(contentsOf: request.starter),
            supportsFrameURL: request.supportsFrameURL
        ).build(request.sources.map(sources), for: request.preferences, into: request.output)
    }
case let .update(directory, ids, force):
    try await reply { try await library(in: directory).updated(sources(ids), force: force) }
case let .check(category, directory, whitelist):
    try await reply {
        await RuleChecker.checkInProcess(
            category, in: SharedStore(directory: directory, isShared: false), whitelist: whitelist
        )
    }
case let .verify(rules):
    try await reply {
        try await RuleVerifier.verify(RuleBuilder.encoded(rules))
        return true
    }
}
