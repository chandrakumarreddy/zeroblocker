#if os(iOS)
import AppIntents

struct PauseInAppTrackingIntent: AppIntent {
    static let title: LocalizedStringResource = "Pause In-App Tracking"
    static let description = IntentDescription("Stops blocking trackers in apps for a while.")

    @Parameter(title: "Minutes", default: 60, inclusiveRange: (1, 1440))
    var minutes: Int

    static var parameterSummary: some ParameterSummary {
        Summary("Pause In-App Tracking for \(\.$minutes) minutes")
    }

    func perform() async throws -> some IntentResult {
        try await InAppFilterController.shared.pause(minutes: minutes)
        return .result()
    }
}

struct ResumeInAppTrackingIntent: AppIntent {
    static let title: LocalizedStringResource = "Resume In-App Tracking"
    static let description = IntentDescription("Starts blocking trackers in apps again.")

    func perform() async throws -> some IntentResult {
        try await InAppFilterController.shared.resume()
        return .result()
    }
}
#endif
