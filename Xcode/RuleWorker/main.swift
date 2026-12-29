import Foundation

guard CommandLine.arguments.count == 2,
      let data = try? Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[1])),
      let request = try? JSONDecoder().decode(RuleBuildRequest.self, from: data)
else {
    exit(2)
}

var reply = RuleBuildReply()
do {
    let library = FilterLibrary(
        directory: request.directory,
        builder: try RuleBuilder(starter: Data(contentsOf: request.starter)),
        supportsFrameURL: request.supportsFrameURL,
        session: FilterUpdater.makeSession()
    )
    let sources = request.sources.map { ids in FilterSource.catalogue.filter { ids.contains($0.id) } }
    reply.rules = try await library.build(sources, for: request.preferences, into: request.output)
} catch {
    reply.error = error.localizedDescription
}
try JSONEncoder().encode(reply).write(to: request.output.appendingPathComponent(RuleBuildReply.fileName))
