#if os(iOS)
import ActivityKit
import AppIntents

/// LiveActivityIntent runs in Gulp so logging also triggers the app's Health and Watch updates.
struct ReminderDoneIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "Log Reminder Water"
    static var isDiscoverable = false

    @Parameter(title: "Reminder Activity")
    var activityID: String

    init() {}

    init(activityID: String) {
        self.activityID = activityID
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        // Log before tidying up: a quiet (stale) activity still shows Done and should still count.
        if let activity = ReminderLiveActivity.ReminderActivity.activities.first(where: { $0.id == activityID }),
           activity.activityState == .active || activity.activityState == .stale {
            await ReminderScheduler.shared.logReminder(activity.content.state.amountML, id: activity.attributes.logID)
        }
        await ReminderLiveActivity.endExpired()
        return .result()
    }
}
#endif
