import UIKit
import UserNotifications

/// Where a tapped reminder wants to take the user.
@MainActor
@Observable
final class AppRouter {
    static let shared = AppRouter()
    /// When set, the home screen presents the "how much did you drink?" sheet.
    var logRequest: LogRequest?

    struct LogRequest: Identifiable, Equatable {
        let id = UUID()
        let suggestedML: Int
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate, UNUserNotificationCenterDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        // Must be set before launch finishes so background action taps are delivered.
        UNUserNotificationCenter.current().delegate = self
        Task { @MainActor in ReminderScheduler.shared.registerCategories() }
        return true
    }

    /// Show reminders as banners even while the app is open. They can still end up in
    /// Notification Center without `.list`, so leaving the app clears them there.
    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        willPresent notification: UNNotification
    ) async -> UNNotificationPresentationOptions {
        await ReminderLiveActivity.endExpired()
        await ReminderLiveActivity.presentInForeground(notification, store: WaterStore.shared)
        return [.banner, .sound]
    }

    func userNotificationCenter(
        _ center: UNUserNotificationCenter,
        didReceive response: UNNotificationResponse
    ) async {
        let request = response.notification.request
        let info = request.content.userInfo
        let suggested = (info[ReminderScheduler.amountKey] as? Int) ?? 250
        let action = response.actionIdentifier
        let typed = (response as? UNTextInputNotificationResponse)?.userText
        let logID = ReminderScheduler.logID(in: request)

        await ReminderLiveActivity.endExpired()
        await ReminderLiveActivity.endPresented(through: response.notification.date, logID: logID)

        switch action {
        case ReminderScheduler.markDoneAction:
            await ReminderScheduler.shared.logReminder(suggested, id: logID)
            return

        case ReminderScheduler.typeAmountAction:
            if let ml = Self.parseAmount(typed ?? "") {
                await ReminderScheduler.shared.logReminder(ml, id: logID)
                return
            }
            // Couldn't read it — make sure they still get to log something.
            await ReminderScheduler.shared.snooze(minutes: 5, suggestedML: suggested)

        case ReminderScheduler.snoozeAction:
            await ReminderScheduler.shared.snooze(suggestedML: suggested)

        case UNNotificationDismissActionIdentifier:
            break

        default:
            // Tapped the banner itself, or "Open app".
            await MainActor.run {
                AppRouter.shared.logRequest = .init(suggestedML: suggested)
            }
        }

        // They answered one reminder, so older ones have nothing left to ask. Then let the next
        // reminder be worked out: iOS may suspend the app as soon as this returns.
        await ReminderTray.clear()
        await ReminderScheduler.shared.flush()
    }

    /// Accepts "350", "350ml", "0.5l", "1.5 L", "1 litre".
    nonisolated static func parseAmount(_ text: String) -> Int? {
        let lower = text.lowercased().replacingOccurrences(of: ",", with: ".")
        let digits = lower.filter { $0.isNumber || $0 == "." }
        guard let value = Double(digits), value > 0 else { return nil }
        let isLiters = lower.contains("l") && !lower.contains("ml")
        let ml = isLiters || value < 10 ? value * 1000 : value
        return ml <= 5000 ? Int(ml.rounded()) : nil
    }
}
