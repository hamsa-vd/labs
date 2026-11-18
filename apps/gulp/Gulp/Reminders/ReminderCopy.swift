import Foundation

/// Picks the words for each reminder: AI-written when available, otherwise a
/// hand-written line that fits the situation (behind, hot day, bedtime…).
enum ReminderCopy {
    struct Context {
        var isToday: Bool
        var status: ReminderScheduler.Status
        var isCatchUp: Bool
        var isWindDown: Bool
        var hour: Int
        var hot: Bool
        var workout: Bool
        var goalML: Int
    }

    static func message(index: Int, amountML: Int, leftML: Int, context c: Context,
                        ai: [GulpServer.Message]?) -> (title: String, body: String) {
        let amount = Volume.format(amountML)
        let left = Volume.format(leftML)
        let goal = Volume.format(c.goalML)

        // Catch-up nudges always use the built-in copy so they read as urgent.
        if let ai, !ai.isEmpty, !c.isCatchUp {
            let m = ai[index % ai.count]
            return (fill(m.title, amount, left, goal), fill(m.body, amount, left, goal))
        }

        let pool: [(String, String)]
        if c.isCatchUp {
            pool = catchUp
        } else if c.isWindDown {
            pool = windDown
        } else if c.isToday && c.hot {
            pool = hot
        } else if c.isToday && c.workout {
            pool = workout
        } else if c.isToday && c.status == .behind {
            pool = behind
        } else if c.isToday && c.status == .ahead {
            pool = ahead
        } else if c.hour < 11 {
            pool = morning
        } else {
            pool = general
        }
        let line = pool[index % pool.count]
        var body = fill(line.1, amount, left, goal)
        if c.isToday && !c.isCatchUp && !body.contains(left) {
            body += " \(left) to go today."
        }
        return (line.0, body)
    }

    private static func fill(_ s: String, _ amount: String, _ left: String, _ goal: String) -> String {
        s.replacingOccurrences(of: "{amount}", with: amount)
            .replacingOccurrences(of: "{left}", with: left)
            .replacingOccurrences(of: "{goal}", with: goal)
    }

    // MARK: Library

    private static let general: [(String, String)] = [
        ("Sip o'clock 💧", "Gulp says: {amount} now, please."),
        ("Your droplet is thirsty", "A quick {amount} keeps Gulp bouncing."),
        ("Hydration break!", "Stretch, breathe, drink {amount}."),
        ("Glug glug time 🥤", "Time for {amount} of the good stuff."),
        ("Refill reminder", "Top up with {amount} — your brain will thank you."),
        ("Psst… water?", "{amount} now and you're right on pace."),
        ("Gulp is waving 👋", "Grab a glass: {amount} this round."),
    ]

    private static let morning: [(String, String)] = [
        ("Good morning, splash! ☀️", "Start the day with {amount} — you woke up a bit dry."),
        ("Rise and hydrate", "{amount} before the coffee takes over."),
        ("Morning sip", "Kick things off with {amount}."),
    ]

    private static let behind: [(String, String)] = [
        ("Gulp's getting dry 🥲", "We're a little behind — {amount} now helps a lot."),
        ("Let's catch up", "{amount} now gets you back on track."),
        ("Little nudge", "You're behind pace. {amount} and we're good."),
    ]

    private static let ahead: [(String, String)] = [
        ("Look at you go 🌊", "Ahead of pace! An easy {amount} keeps it flowing."),
        ("Overachiever alert", "You're crushing it. Just {amount} this time."),
    ]

    private static let hot: [(String, String)] = [
        ("Hot one today 🔥", "Heat means extra sweat — drink {amount} now."),
        ("Stay cool, stay wet", "It's warm out. {amount} keeps Gulp from evaporating."),
    ]

    private static let workout: [(String, String)] = [
        ("Nice workout 💪", "Refill what you sweated out: {amount} now."),
        ("Post-workout splash", "Muscles love water. {amount}, please."),
    ]

    private static let windDown: [(String, String)] = [
        ("Evening sip 🌙", "A gentle {amount} — not too much before bed."),
        ("Last calls", "Small one: {amount}. Sleep well, stay hydrated."),
    ]

    private static let catchUp: [(String, String)] = [
        ("Catch-up time ⏰", "You're behind today — drink {amount} in the next few minutes. {left} to go."),
        ("Gulp needs you 🆘", "Quick catch-up: {amount} now. {left} still to go today."),
    ]
}
