#if !os(macOS)
import BackgroundTasks

@MainActor
enum BackgroundUpdate {
    private static let identifier = (Bundle.main.bundleIdentifier ?? "") + ".update"

    static func register(_ model: AppModel) {
        BGTaskScheduler.shared.register(forTaskWithIdentifier: identifier, using: .main) { task in
            nonisolated(unsafe) let task = task
            MainActor.assumeIsolated { run(task, model) }
        }
    }

    static func schedule(_ model: AppModel) {
        let request = BGProcessingTaskRequest(identifier: identifier)
        request.requiresNetworkConnectivity = true
        request.earliestBeginDate = model.nextCheck
        try? BGTaskScheduler.shared.submit(request)
    }

    private static func run(_ task: BGTask, _ model: AppModel) {
        var isFinished = false
        let finish = { (isComplete: Bool) in
            guard !isFinished else { return }
            isFinished = true
            schedule(model)
            task.setTaskCompleted(success: isComplete)
        }
        task.expirationHandler = {
            MainActor.assumeIsolated { finish(false) }
        }
        Task {
            await model.updateLists(force: false)
            finish(true)
        }
    }
}
#endif
