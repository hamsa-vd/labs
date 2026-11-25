import Foundation
import UserNotifications

/// The reminders sitting in Notification Center.
///
/// iOS runs no app code when a local notification fires, so an old reminder can't be swapped
/// for the new one at that moment. Instead, whenever Gulp gets to run it tidies up what's there.
enum ReminderTray {
    /// Every reminder's identifier starts with this.
    static let requestPrefix = "hydrate-"
    static let snoozeID = requestPrefix + "snooze"

    /// After a drink, the reminders showing (and any snoozed one) have done their job.
    static func clearAfterDrink() async {
        UNUserNotificationCenter.current().removePendingNotificationRequests(withIdentifiers: [snoozeID])
        await clear()
    }

    /// Removes every delivered reminder: the user has seen them.
    static func clear() async {
        remove(await delivered())
    }

    /// Removes all but the latest delivered reminder, so a new one replaces the ones before it.
    static func keepNewest() async {
        remove(await delivered().sorted { $0.date > $1.date }.dropFirst())
    }

    private static func delivered() async -> [UNNotification] {
        await UNUserNotificationCenter.current().deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(requestPrefix) }
    }

    private static func remove(_ notifications: some Sequence<UNNotification>) {
        let ids = notifications.map(\.request.identifier)
        guard !ids.isEmpty else { return }
        UNUserNotificationCenter.current().removeDeliveredNotifications(withIdentifiers: ids)
    }
}
