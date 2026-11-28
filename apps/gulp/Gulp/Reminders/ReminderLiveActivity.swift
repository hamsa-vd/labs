import ActivityKit
import Foundation
import OSLog
import UserNotifications

extension ReminderLiveActivity {
    private static let logger = Logger(subsystem: "com.hamsa.gulp", category: "ReminderLiveActivity")

    static func schedule(
        for fireDate: Date, amount: Int, consumedML: Int, goalML: Int,
        attributes: ReminderActivityAttributes
    ) {
        guard #available(iOS 26.0, *), fireDate > .now,
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }
        let alert = AlertConfiguration(
            title: LocalizedStringResource(stringLiteral: attributes.title),
            body: LocalizedStringResource(stringLiteral: attributes.body),
            sound: .named("ReminderSilence.caf")
        )
        let state = ReminderActivityAttributes.ContentState(
            amountML: amount, consumedML: consumedML, goalML: goalML, fireDate: fireDate
        )
        do {
            _ = try ReminderActivity.request(
                attributes: attributes, content: content(for: state),
                pushType: nil, style: .standard, alertConfiguration: alert, start: fireDate
            )
        } catch {
            logger.debug("Could not schedule the \(amount) ml reminder activity: \(error.localizedDescription)")
        }
    }

    static func presentInForeground(_ notification: UNNotification, store: WaterStore) async {
        if #available(iOS 26.0, *) { return }
        let request = notification.request
        guard request.identifier.hasPrefix(ReminderTray.requestPrefix),
              let amount = request.content.userInfo[ReminderScheduler.amountKey] as? Int else { return }
        store.reload()
        let now = Date.now
        let r = store.settings.reminders
        guard r.enabled, ReminderScheduler.shouldPresent(request, at: now, store: store),
              ActivityAuthorizationInfo().areActivitiesEnabled else { return }

        await endPresented(through: now)
        let attributes = ReminderActivityAttributes(
            logID: ReminderScheduler.logID(in: request) ?? UUID(),
            title: request.content.title, body: request.content.body
        )
        let state = ReminderActivityAttributes.ContentState(
            amountML: amount, consumedML: store.todayTotal, goalML: store.dailyGoalML, fireDate: now
        )
        do {
            let activity = try ReminderActivity.request(
                attributes: attributes, content: content(for: state), pushType: nil, style: .standard
            )
            let expiry = now.addingTimeInterval(duration)
            Task {
                try? await Task.sleep(for: .seconds(max(expiry.timeIntervalSinceNow, 0)))
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        } catch {
            logger.debug("Could not start the reminder activity: \(error.localizedDescription)")
        }
    }

    private static func content(
        for state: ReminderActivityAttributes.ContentState
    ) -> ActivityContent<ReminderActivityAttributes.ContentState> {
        ActivityContent(state: state, staleDate: state.fireDate.addingTimeInterval(duration), relevanceScore: 25)
    }
}
