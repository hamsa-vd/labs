import ActivityKit
import Foundation
import OSLog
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
    private static let logger = Logger(subsystem: "com.hamsa.gulp", category: "ReminderScheduler")
    private static let logIDKey = "reminderLogID"
    #if DEBUG
    private static let debugID = requestPrefix + "live-activity-test"
    #endif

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

    /// Only the app installs this. The widget can still reconcile pending activities when it rebuilds.
    var scheduleLiveActivity: (@MainActor (ReminderActivityAttributes, ReminderActivityAttributes.ContentState) -> Void)?

    enum Status: String {
        case behind, onTrack = "on_track", ahead, done
    }

    func requestAuthorization() async -> Bool {
        (try? await center.requestAuthorization(options: [.alert, .sound, .badge])) ?? false
    }

    func authorizationStatus() async -> UNAuthorizationStatus {
        await center.notificationSettings().authorizationStatus
    }

    static func isAuthorized(_ status: UNAuthorizationStatus) -> Bool {
        status == .authorized || status == .provisional || status == .ephemeral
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

    static func nextReminderEstimate(store: WaterStore, now: Date = .now) -> (amountML: Int, steps: [CalculationStep])? {
        let r = store.settings.reminders
        let remaining = store.remainingToday
        guard r.enabled, remaining > 0 else { return nil }
        let cal = Calendar.current
        var slots = upcomingSlots(for: r, now: now, calendar: cal)
        let regularCount = slots.count
        applySmartRules(to: &slots, store: store, status: status(store: store, now: now), now: now, calendar: cal)
        guard let next = slots.first else { return nil }

        let weights = slotWeights(slots)
        let totalWeight = weights.reduce(0, +)
        let raw = shareML(remaining: remaining, weight: weights[0], sharedBy: totalWeight)
        let amount = roundUp(raw)
        let time = next.date.formatted(date: .omitted, time: .shortened)
        var steps = [CalculationStep("Left today", "\(Volume.format(store.dailyGoalML)) goal − \(Volume.format(store.todayTotal)) logged = \(Volume.format(remaining)) left")]
        let catchUps = slots.filter(\.isCatchUp).count
        let skipped = regularCount + catchUps - slots.count
        if skipped > 0 {
            steps.append(.init("Recent drink", "Smart timing skips \(skipped) of your upcoming reminders."))
        }
        if catchUps > 0 {
            steps.append(.init("Catch-up", "Smart timing adds a nudge at \(time)."))
        }
        let windDownCount = slots.filter(\.isWindDown).count
        if windDownCount > 0 {
            steps.append(.init("Before bed", "Of your \(slots.count) remaining reminders, \(windDownCount) count as \(HydrationCalculator.number(windDownWeight)) of a share each."))
            steps.append(.init("Next share", "\(Volume.format(remaining)) × \(HydrationCalculator.number(weights[0])) ÷ \(HydrationCalculator.number(totalWeight)) shares = about \(HydrationCalculator.number(raw)) ml"))
        } else {
            steps.append(.init("Next share", "\(Volume.format(remaining)) split across \(slots.count) remaining reminders = about \(HydrationCalculator.number(raw)) ml each"))
        }
        steps.append(.init("Rounding", "Gulp rounds up to the next 50 ml when needed."))
        if raw > Double(maxSuggestionML) {
            steps.append(.init("Reminder cap", "Gulp caps each reminder at \(Volume.format(maxSuggestionML))."))
        }
        steps.append(.init("Gulp suggests", "\(Volume.format(amount)) at \(time)"))
        return (amount, steps)
    }

    private static func scheduledSlots(for r: ReminderSettings, on day: Date, calendar cal: Calendar) -> [Slot] {
        slots(for: r, on: day, calendar: cal).map { date in
            Slot(date: date, isWindDown: r.smart && cal.component(.hour, from: date) >= r.endHour - windDownHours)
        }
    }

    private static func upcomingSlots(for r: ReminderSettings, now: Date, calendar cal: Calendar) -> [Slot] {
        scheduledSlots(for: r, on: cal.startOfDay(for: now), calendar: cal)
            .filter { $0.date > now.addingTimeInterval(60) }
    }

    private static func slotWeights(_ slots: [Slot]) -> [Double] {
        slots.map { $0.isWindDown ? windDownWeight : 1.0 }
    }

    private static func shareML(remaining: Int, weight: Double, sharedBy: Double) -> Double {
        Double(remaining) * weight / sharedBy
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
        await ReminderLiveActivity.endExpired()
        let pending = await center.pendingNotificationRequests()
        let regular = pending.filter { $0.identifier.hasPrefix(Self.requestPrefix) && !Self.isOneOff($0) }
        center.removePendingNotificationRequests(withIdentifiers: regular.map(\.identifier))
        let logIDs = Dictionary(uniqueKeysWithValues: regular.compactMap { request in
            Self.logID(in: request).map { (request.identifier, $0) }
        })

        let r = store.settings.reminders
        let auth = await authorizationStatus()
        guard r.enabled, Self.isAuthorized(auth) else {
            await ReminderLiveActivity.endAll()
            return
        }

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

            var slots = isToday ? Self.upcomingSlots(for: r, now: now, calendar: cal)
                                : Self.scheduledSlots(for: r, on: day, calendar: cal)
            if isToday {
                Self.applySmartRules(to: &slots, store: store, status: status, now: now, calendar: cal)
            }
            guard !slots.isEmpty else { continue }

            let weights = Self.slotWeights(slots)
            let totalWeight = weights.reduce(0, +)

            for (i, slot) in slots.enumerated() {
                // Nothing drunk since the last rebuild: what's left of the day's goal is shared
                // out again from here on. Before bed the share stays small all the same.
                let sharedBy = slot.isWindDown ? totalWeight : weights[i...].reduce(0, +)
                let amount = Self.roundUp(Self.shareML(remaining: remaining, weight: weights[i], sharedBy: sharedBy))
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
                content.threadIdentifier = "hydrate"

                let comps = cal.dateComponents([.year, .month, .day, .hour, .minute], from: slot.date)
                let trigger = UNCalendarNotificationTrigger(dateMatching: comps, repeats: false)
                let id = Self.requestPrefix + ISO8601DateFormatter().string(from: slot.date)
                content.userInfo = [Self.amountKey: amount, Self.logIDKey: (logIDs[id] ?? UUID()).uuidString]
                requests.append(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                if requests.count >= maxPending { break }
            }
            if requests.count >= maxPending { break }
        }

        registerCategories()
        var scheduled = pending.filter(Self.isOneOff)
        for request in requests {
            if (try? await center.add(request)) != nil { scheduled.append(request) }
        }
        await reconcileLiveActivity(with: scheduled, store: store)
    }

    private func reconcileLiveActivity(with requests: [UNNotificationRequest], store: WaterStore) async {
        guard #available(iOS 26.0, *) else { return }
        let r = store.settings.reminders
        guard r.enabled, r.showLiveActivity, ActivityAuthorizationInfo().areActivitiesEnabled else {
            await ReminderLiveActivity.endAll()
            return
        }
        let now = Date.now
        let cal = Calendar.current
        let candidates = requests.compactMap { request in
            liveActivityCandidate(for: request, after: now, store: store)
        }
        let earliest = candidates.min { $0.date < $1.date }
        #if DEBUG
        let next = candidates.first { Self.isDebugRequest($0.request) } ?? earliest
        #else
        let next = earliest
        #endif

        guard let next else {
            _ = await ReminderLiveActivity.keepPending(matching: nil, state: nil)
            return
        }
        // The widget can't request activities, so it leaves an upcoming one for the app to refresh.
        guard let scheduleLiveActivity else { return }
        let attributes = ReminderActivityAttributes(
            logID: next.logID, title: next.request.content.title, body: next.request.content.body
        )
        let isToday = cal.isDateInToday(next.date)
        let state = ReminderActivityAttributes.ContentState(
            amountML: next.amountML, consumedML: isToday ? store.todayTotal : 0,
            goalML: isToday ? store.dailyGoalML : store.baseGoalML, fireDate: next.date
        )
        if !(await ReminderLiveActivity.keepPending(matching: attributes, state: state)) {
            scheduleLiveActivity(attributes, state)
        }
    }

    private func liveActivityCandidate(
        for request: UNNotificationRequest, after now: Date, store: WaterStore
    ) -> (request: UNNotificationRequest, date: Date, logID: UUID, amountML: Int)? {
        guard request.identifier.hasPrefix(Self.requestPrefix),
              let date = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(), date > now,
              let logID = Self.logID(in: request),
              let amount = request.content.userInfo[Self.amountKey] as? Int,
              Self.shouldPresent(request, at: date, store: store) else { return nil }
        return (request, date, logID, amount)
    }

    private static func applySmartRules(to slots: inout [Slot], store: WaterStore, status: Status, now: Date, calendar cal: Calendar) {
        let r = store.settings.reminders
        guard r.smart else { return }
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

    func snooze(minutes: Int = 30, suggestedML: Int) async {
        await addOneOff(
            id: Self.snoozeID, after: TimeInterval(minutes * 60), amountML: suggestedML,
            title: "Snooze's over 💧", body: "Drink \(Volume.format(suggestedML)) now."
        )
    }

    #if DEBUG
    func scheduleLiveActivityTest() async {
        guard WaterStore.shared.settings.reminders.enabled else { return }
        if await authorizationStatus() == .notDetermined { _ = await requestAuthorization() }
        guard Self.isAuthorized(await authorizationStatus()) else { return }
        await addOneOff(id: Self.debugID, after: 60, amountML: 250,
                        title: "Sip o'clock 💧", body: "Gulp says: \(Volume.format(250)) now, please.")
    }
    #endif

    private func addOneOff(id: String, after seconds: TimeInterval, amountML: Int, title: String, body: String) async {
        let logID = UUID().uuidString
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = Sound.reminder
        content.categoryIdentifier = Self.categoryID(for: amountML)
        content.userInfo = [Self.amountKey: amountML, Self.logIDKey: logID]
        content.threadIdentifier = "hydrate"

        let previous = rebuildTask
        let task = Task {
            await previous?.value
            registerCategories()
            // The delay starts when the request is submitted and survives time zone changes.
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = .gmt
            let date = Date(timeIntervalSinceReferenceDate: (Date.now.timeIntervalSinceReferenceDate + seconds).rounded(.up))
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            components.calendar = calendar
            components.timeZone = .gmt
            let trigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            // Tray cleanup can still be removing the previous delivered notification.
            let request = UNNotificationRequest(identifier: id + "-" + logID, content: content, trigger: trigger)
            do {
                try await center.add(request)
            } catch {
                Self.logger.error("Could not schedule \(id, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
            guard Self.isAuthorized(await authorizationStatus()) else {
                await ReminderLiveActivity.endAll()
                return
            }
            var pending = await center.pendingNotificationRequests()
            if pending.contains(where: { $0.identifier == request.identifier }) {
                let replaced = Set(pending.map(\.identifier).filter {
                    $0 != request.identifier && ReminderTray.matchesOneOff($0, kind: id)
                })
                if !replaced.isEmpty { center.removePendingNotificationRequests(withIdentifiers: Array(replaced)) }
                pending.removeAll { replaced.contains($0.identifier) }
            }
            await reconcileLiveActivity(with: pending, store: WaterStore.shared)
        }
        rebuildTask = task
        await task.value
    }

    private static func isOneOff(_ request: UNNotificationRequest) -> Bool {
        #if DEBUG
        if isDebugRequest(request) { return true }
        #endif
        return ReminderTray.matchesOneOff(request.identifier, kind: snoozeID)
    }

    #if DEBUG
    private static func isDebugRequest(_ request: UNNotificationRequest) -> Bool {
        ReminderTray.matchesOneOff(request.identifier, kind: debugID)
    }
    #endif

    static func shouldPresent(_ request: UNNotificationRequest, at date: Date, store: WaterStore) -> Bool {
        #if DEBUG
        if isDebugRequest(request) { return true }
        #endif
        let r = store.settings.reminders
        let cal = Calendar.current
        let time = cal.dateComponents([.hour, .minute], from: date)
        guard let hour = time.hour, hour >= r.startHour else { return false }
        let withinHours = hour < r.endHour || (hour == r.endHour && time.minute == 0)
        return withinHours && (!cal.isDateInToday(date) || store.remainingToday > 0)
    }

    static func logID(in request: UNNotificationRequest) -> UUID? {
        (request.content.userInfo[logIDKey] as? String).flatMap { UUID(uuidString: $0) }
    }

    /// Shared by the notification and Live Activity actions. They use the same ID so a retry logs once.
    func logReminder(_ amountML: Int, id: UUID?) async {
        WaterStore.shared.log(amountML, source: .reminder, id: id ?? UUID())
        await ReminderLiveActivity.endPresented(logID: id)
        await ReminderTray.clearAfterDrink()
        await flush()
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
