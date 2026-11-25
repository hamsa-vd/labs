import Foundation
import UserNotifications

/// Schedules "time to drink" reminders every N hours inside the waking window.
///
/// Each reminder carries a suggested amount: what's left of today's goal split
/// across today's remaining reminders. With smart timing on, it also:
/// - skips a reminder that would fire within 45 min of your last drink,
/// - adds a catch-up nudge when you're well behind and the next reminder is far off,
/// - asks for less in the last two hours before bed (and more earlier).
/// Reminders are rebuilt whenever a drink is logged or settings change. So a queued reminder
/// only fires as written if nothing was logged since, and its amount assumes exactly that:
/// the reminders before it went undrunk.
@MainActor
final class ReminderScheduler {
    static let shared = ReminderScheduler()

    static let requestPrefix = ReminderTray.requestPrefix
    static let snoozeID = ReminderTray.snoozeID
    static let markDoneAction = "MARK_DONE"
    static let typeAmountAction = "TYPE_AMOUNT"
    static let openLogAction = "OPEN_LOG"
    static let snoozeAction = "SNOOZE"
    static let amountKey = "suggestedML"

    /// More than ~1 L in one go isn't great for you, so suggestions are capped.
    static let maxSuggestionML = 1000

    private static let quietAfterDrink: TimeInterval = 45 * 60
    private static let windDownHours = 2
    private static let windDownWeight = 0.6

    /// iOS keeps at most 64 pending local notifications per app.
    private let maxPending = 60
    private let daysAhead = 7
    private let center = UNUserNotificationCenter.current()
    private var pendingTask: Task<Void, Never>?
    private var rebuildTask: Task<Void, Never>?

    enum Status: String {
        case behind, onTrack = "on_track", ahead, done
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    /// Debounced so rapid settings edits (sliders, steppers) don't thrash the queue.
    func reschedule(store: WaterStore) {
        pendingTask?.cancel()
        pendingTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled, let self else { return }
            await self.rebuildNow(store: store)
        }
    }

    /// Waits for a queued `reschedule` to finish.
    func flush() async {
        await pendingTask?.value
    }

    /// When the next queued reminder is due.
    func nextPendingDate() async -> Date? {
        await center.pendingNotificationRequests()
            .filter { $0.identifier.hasPrefix(Self.requestPrefix) }
            .compactMap { request in
                switch request.trigger {
                case let t as UNCalendarNotificationTrigger: t.nextTriggerDate()
                case let t as UNTimeIntervalNotificationTrigger: t.nextTriggerDate()
                default: nil
                }
            }
            .min()
    }

    // MARK: Progress status

    /// How today compares with an even pace across the waking window.
    static func status(store: WaterStore, now: Date = .now) -> Status {
        if store.remainingToday == 0 { return .done }
        let expected = expectedByNow(store: store, now: now)
        guard expected > 0 else { return .onTrack }
        let ratio = Double(store.todayTotal) / expected
        switch ratio {
        case ..<0.75: return .behind
        case 1.15...: return .ahead
        default: return .onTrack
        }
    }

    static func expectedByNow(store: WaterStore, now: Date = .now) -> Double {
        let r = store.settings.reminders
        let cal = Calendar.current
        guard let start = cal.date(bySettingHour: r.startHour, minute: 0, second: 0, of: now),
              let end = cal.date(bySettingHour: r.endHour, minute: 0, second: 0, of: now),
              end > start else { return 0 }
        let fraction = min(max(now.timeIntervalSince(start) / end.timeIntervalSince(start), 0), 1)
        return Double(store.dailyGoalML) * fraction
    }

    /// The next reminder today and roughly how much it will suggest, for the Today screen.
    /// Nil when reminders are off, the goal is met, or no reminder is left today.
    static func nextToday(store: WaterStore, now: Date = .now) -> (date: Date, amountML: Int)? {
        let r = store.settings.reminders
        guard r.enabled, store.remainingToday > 0 else { return nil }
        let cal = Calendar.current
        let upcoming = slots(for: r, on: cal.startOfDay(for: now), calendar: cal)
            .filter { $0 > now.addingTimeInterval(60) }
        guard let first = upcoming.first else { return nil }
        return (first, roundUp(Double(store.remainingToday) / Double(upcoming.count)))
    }

    // MARK: Build

    private struct Slot {
        var date: Date
        var isCatchUp = false
        var isWindDown = false
    }

    /// One at a time, so a rebuild that started before the latest drink can't finish after the
    /// one that knows about it and put old reminders back.
    func rebuildNow(store: WaterStore) async {
        let previous = rebuildTask
        let task = Task {
            await previous?.value
            await rebuild(store: store)
        }
        rebuildTask = task
        await task.value
    }

    private func rebuild(store: WaterStore) async {
        let pending = await center.pendingNotificationRequests()
        let ours = pending.map(\.identifier).filter { $0.hasPrefix(Self.requestPrefix) && $0 != Self.snoozeID }
        center.removePendingNotificationRequests(withIdentifiers: ours)

        let r = store.settings.reminders
        let auth = await authorizationStatus()
        guard r.enabled, auth == .authorized || auth == .provisional || auth == .ephemeral else { return }

        let cal = Calendar.current
        let now = Date.now
        let status = Self.status(store: store, now: now)
        var requests: [UNNotificationRequest] = []
        var messageIndex = 0

        for dayOffset in 0..<daysAhead {
            guard let day = cal.date(byAdding: .day, value: dayOffset, to: cal.startOfDay(for: now)) else { continue }
            let isToday = dayOffset == 0
            let remaining = isToday ? store.remainingToday : store.baseGoalML
            if remaining == 0 { continue } // goal hit today — let them be.

            var slots = Self.slots(for: r, on: day, calendar: cal).map { date in
                Slot(date: date, isWindDown: r.smart && cal.component(.hour, from: date) >= r.endHour - Self.windDownHours)
            }
            if isToday {
                slots = slots.filter { $0.date > now.addingTimeInterval(60) }
                if r.smart {
                    applySmartRules(to: &slots, store: store, status: status, now: now, calendar: cal)
                }
            }
            guard !slots.isEmpty else { continue }

            let weights = slots.map { $0.isWindDown ? Self.windDownWeight : 1.0 }
            let totalWeight = weights.reduce(0, +)

            for (i, slot) in slots.enumerated() {
                // Nothing drunk since the last rebuild: what's left of the day's goal is shared
                // out again from here on. Before bed the share stays small all the same.
                let sharedBy = slot.isWindDown ? totalWeight : weights[i...].reduce(0, +)
                let amount = Self.roundUp(Double(remaining) * weights[i] / sharedBy)
                let copy = ReminderCopy.message(
                    index: messageIndex,
                    amountML: amount,
                    leftML: max(remaining, amount),
                    context: .init(
                        isToday: isToday,
                        status: isToday ? status : .onTrack,
                        isCatchUp: slot.isCatchUp,
                        isWindDown: slot.isWindDown,
                        hour: cal.component(.hour, from: slot.date),
                        hot: isToday && (store.todayBoost?.weatherML ?? 0) > 0,
                        workout: isToday && (store.todayBoost?.exerciseML ?? 0) > 0,
                        goalML: isToday ? store.dailyGoalML : store.baseGoalML
                    ),
                    ai: isToday && r.aiMessages ? AIReminderCopy.message(for: slot.date) : nil
                )
                messageIndex += 1

                let content = UNMutableNotificationContent()
                content.title = copy.title
                content.body = copy.body
                content.sound = Sound.reminder
                content.categoryIdentifier = Self.categoryID(for: amount)
                content.userInfo = [Self.amountKey: amount]
                content.threadIdentifier = "hydrate"

                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: slot.date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let id = Self.requestPrefix + ISO8601DateFormatter().string(from: slot.date)
                requests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                if requests.count >= maxPending { break }
            }
            if requests.count >= maxPending { break }
        }

        registerCategories()
        for request in requests {
            try? await center.add(request)
        }
    }

    private func applySmartRules(to slots: inout [Slot], store: WaterStore, status: Status, now: Date, calendar cal: Calendar) {
        let r = store.settings.reminders
        let lastDrink = store.lastDrinkToday?.date

        // 1. You just drank — skip a reminder that would land right after.
        if let lastDrink {
            slots.removeAll { $0.date > lastDrink && $0.date.timeIntervalSince(lastDrink) < Self.quietAfterDrink }
        }

        // 2. Well behind and the next reminder is far away — add a catch-up nudge.
        guard status == .behind,
              let end = cal.date(bySettingHour: r.endHour, minute: 0, second: 0, of: now),
              let start = cal.date(bySettingHour: r.startHour, minute: 0, second: 0, of: now),
              now >= start else { return }
        let deficit = Self.expectedByNow(store: store, now: now) - Double(store.todayTotal)
        guard deficit >= max(Double(store.dailyGoalML) * 0.2, 400) else { return }
        if let lastDrink, now.timeIntervalSince(lastDrink) < 30 * 60 { return }

        // 40 minutes out, rounded up to the next 5 minutes.
        let raw = now.addingTimeInterval(40 * 60)
        let minute = cal.component(.minute, from: raw)
        let catchUp = cal.date(byAdding: .minute, value: (5 - minute % 5) % 5, to: raw) ?? raw
        guard catchUp < end else { return }
        let nextGap = slots.first.map { $0.date.timeIntervalSince(now) } ?? .infinity
        guard nextGap > 90 * 60 else { return }
        slots.insert(Slot(date: catchUp, isCatchUp: true), at: 0)
    }

    func snooze(minutes: Int = 30, suggestedML: Int) {
        let content = UNMutableNotificationContent()
        content.title = "Snooze's over 💧"
        content.body = "Drink \(Volume.format(suggestedML)) now."
        content.sound = Sound.reminder
        content.categoryIdentifier = Self.categoryID(for: suggestedML)
        content.userInfo = [Self.amountKey: suggestedML]
        content.threadIdentifier = "hydrate"
        let trigger = UNTimeIntervalNotificationTrigger(timeInterval: TimeInterval(minutes * 60), repeats: false)
        center.add(UNNotificationRequest(identifier: Self.snoozeID, content: content, trigger: trigger))
    }

    /// Fire times for one day, e.g. 08:00, 11:00, 14:00, 17:00, 20:00.
    static func slots(for r: ReminderSettings, on day: Date, calendar cal: Calendar) -> [Date] {
        let step = max(r.intervalHours, 1)
        guard r.endHour >= r.startHour else { return [] }
        return stride(from: r.startHour, through: r.endHour, by: step).compactMap {
            cal.date(bySettingHour: $0, minute: 0, second: 0, of: day)
        }
    }

    /// Action buttons have fixed titles, so each distinct amount gets its own
    /// category — that's how the button can say "I drank 500 ml". Covers every
    /// amount a reminder can suggest, so delivered/snoozed reminders keep working.
    func registerCategories() {
        let amounts = stride(from: 50, through: Self.maxSuggestionML, by: 50)
        let categories = amounts.map { ml -> UNNotificationCategory in
            let done = UNNotificationAction(
                identifier: Self.markDoneAction,
                title: "Done — I drank \(Volume.format(ml))",
                options: [],
                icon: UNNotificationActionIcon(systemImageName: "checkmark.circle.fill")
            )
            let type = UNTextInputNotificationAction(
                identifier: Self.typeAmountAction,
                title: "I drank a different amount…",
                options: [],
                icon: UNNotificationActionIcon(systemImageName: "pencil"),
                textInputButtonTitle: "Log",
                textInputPlaceholder: "Amount in ml, e.g. 350"
            )
            let open = UNNotificationAction(
                identifier: Self.openLogAction,
                title: "Open Gulp",
                options: [.foreground],
                icon: UNNotificationActionIcon(systemImageName: "drop")
            )
            let snooze = UNNotificationAction(
                identifier: Self.snoozeAction,
                title: "Remind me in 30 min",
                options: [],
                icon: UNNotificationActionIcon(systemImageName: "clock")
            )
            return UNNotificationCategory(
                identifier: Self.categoryID(for: ml),
                actions: [done, type, open, snooze],
                intentIdentifiers: [],
                options: []
            )
        }
        center.setNotificationCategories(Set(categories))
    }

    static func categoryID(for ml: Int) -> String { "hydrate.\(ml)" }

    /// Round up to the nearest 50 ml — nicer numbers, never zero, never above the cap.
    static func roundUp(_ ml: Double) -> Int {
        min(max(Int((ml / 50).rounded(.up)) * 50, 50), maxSuggestionML)
    }
}
