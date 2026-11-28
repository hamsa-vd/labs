#if os(iOS)
import ActivityKit
import Foundation

struct ReminderActivityAttributes: ActivityAttributes, Equatable {
    struct ContentState: Codable, Hashable {
        let amountML: Int
        let consumedML: Int
        let goalML: Int
        let fireDate: Date

        var progress: Double { min(Double(consumedML) / Double(max(goalML, 1)), 1) }
    }

    let logID: UUID
    let title: String
    let body: String

    /// Tapping the Live Activity opens Gulp's "how much did you drink?" sheet, like tapping the reminder.
    static func logURL(ml: Int) -> URL {
        URL(string: "gulp://log?ml=\(ml)")!
    }

    /// The amount from a `logURL`, or nil if the URL isn't one.
    static func amount(fromLogURL url: URL) -> Int? {
        guard url.scheme == "gulp", url.host() == "log",
              let item = URLComponents(url: url, resolvingAgainstBaseURL: false)?
                  .queryItems?.first(where: { $0.name == "ml" }),
              let ml = item.value.flatMap(Int.init), (1...5000).contains(ml) else { return nil }
        return ml
    }
}

@MainActor
enum ReminderLiveActivity {
    typealias ReminderActivity = Activity<ReminderActivityAttributes>
    static let duration: TimeInterval = 120

    static func endExpired() async {
        let now = Date.now
        let activities = ReminderActivity.activities
        let latest = activities.filter { !isPending($0) }.map { $0.content.state.fireDate }.max()
        for activity in activities {
            let fireDate = activity.content.state.fireDate
            if (activity.content.staleDate ?? fireDate.addingTimeInterval(duration)) <= now
                || latest.map({ fireDate < $0 }) == true {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
    }

    static func endPresented(through date: Date = .now, logID: UUID? = nil) async {
        for activity in ReminderActivity.activities
        where activity.attributes.logID == logID || activity.content.state.fireDate <= date {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    /// Cancel pending activities for reminders that have changed or been removed.
    static func keepPending(
        matching attributes: ReminderActivityAttributes?, state: ReminderActivityAttributes.ContentState?
    ) async -> Bool {
        var kept = false
        for activity in ReminderActivity.activities where isPending(activity) {
            if !kept, activity.attributes == attributes, activity.content.state == state {
                kept = true
            } else {
                await activity.end(nil, dismissalPolicy: .immediate)
            }
        }
        return kept
    }

    static func endAll() async {
        for activity in ReminderActivity.activities {
            await activity.end(nil, dismissalPolicy: .immediate)
        }
    }

    private static func isPending(_ activity: ReminderActivity) -> Bool {
        if #available(iOS 26.0, *) { return activity.activityState == .pending }
        return false
    }
}
#endif
