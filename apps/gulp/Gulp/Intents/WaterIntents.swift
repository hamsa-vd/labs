import AppIntents
import SwiftUI

/// "Hey Siri, Record Water" — logs the default amount from Settings (1 L out of the box).
struct RecordWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Record Water"
    static var description = IntentDescription("Logs water you just drank. Uses your default amount unless you say one.")
    static var openAppWhenRun = false

    @Parameter(title: "Amount (ml)", description: "Leave empty to use your default amount.", inclusiveRange: (1, 5000))
    var amountML: Int?

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$amountML) ml of water")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let store = WaterStore.shared
        let amount = amountML ?? store.settings.siriDefaultML
        store.log(amount, source: .siri)
        await ReminderLiveActivity.endPresented()
        await ReminderScheduler.shared.flush()

        let dialog: IntentDialog
        if store.remainingToday == 0 {
            dialog = "Logged \(Volume.format(amount)). Goal reached — \(Volume.format(store.todayTotal)) today!"
        } else {
            dialog = "Logged \(Volume.format(amount)). \(Volume.format(store.remainingToday)) to go today."
        }
        return .result(dialog: dialog, view: WaterSnippetView(total: store.todayTotal, goal: store.dailyGoalML, limit: store.dailyLimitML))
    }
}

/// Common amounts Siri can hear inside the phrase itself: "Record 500 ml of water".
/// (App Shortcut phrases only take enum/entity parameters, not free numbers.)
enum WaterAmount: Int, AppEnum {
    case ml100 = 100, ml150 = 150, ml200 = 200, ml250 = 250, ml300 = 300, ml330 = 330
    case ml350 = 350, ml400 = 400, ml500 = 500, ml600 = 600, ml700 = 700, ml750 = 750
    case ml800 = 800, ml1000 = 1000, ml1250 = 1250, ml1500 = 1500, ml2000 = 2000

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "Amount"

    // Must be a literal: the App Intents metadata compiler reads it at build time.
    static var caseDisplayRepresentations: [WaterAmount: DisplayRepresentation] = [
        .ml100: DisplayRepresentation(title: "100 ml", synonyms: ["100 millilitres", "100 milliliters", "100 mls"]),
        .ml150: DisplayRepresentation(title: "150 ml", synonyms: ["150 millilitres", "150 milliliters", "150 mls"]),
        .ml200: DisplayRepresentation(title: "200 ml", synonyms: ["200 millilitres", "200 milliliters", "200 mls"]),
        .ml250: DisplayRepresentation(title: "250 ml", synonyms: ["250 millilitres", "250 milliliters", "250 mls", "a quarter litre", "a quarter liter", "a glass", "a cup"]),
        .ml300: DisplayRepresentation(title: "300 ml", synonyms: ["300 millilitres", "300 milliliters", "300 mls"]),
        .ml330: DisplayRepresentation(title: "330 ml", synonyms: ["330 millilitres", "330 milliliters", "330 mls", "a can"]),
        .ml350: DisplayRepresentation(title: "350 ml", synonyms: ["350 millilitres", "350 milliliters", "350 mls"]),
        .ml400: DisplayRepresentation(title: "400 ml", synonyms: ["400 millilitres", "400 milliliters", "400 mls"]),
        .ml500: DisplayRepresentation(title: "500 ml", synonyms: ["500 millilitres", "500 milliliters", "500 mls", "half a litre", "half a liter", "0.5 litres", "0.5 liters", "a bottle"]),
        .ml600: DisplayRepresentation(title: "600 ml", synonyms: ["600 millilitres", "600 milliliters", "600 mls"]),
        .ml700: DisplayRepresentation(title: "700 ml", synonyms: ["700 millilitres", "700 milliliters", "700 mls"]),
        .ml750: DisplayRepresentation(title: "750 ml", synonyms: ["750 millilitres", "750 milliliters", "750 mls", "three quarters of a litre", "three quarters of a liter"]),
        .ml800: DisplayRepresentation(title: "800 ml", synonyms: ["800 millilitres", "800 milliliters", "800 mls"]),
        .ml1000: DisplayRepresentation(title: "1 L", synonyms: ["1 litre", "1 liter", "a litre", "a liter", "one litre", "one liter", "1000 ml", "1000 millilitres"]),
        .ml1250: DisplayRepresentation(title: "1.25 L", synonyms: ["1.25 litres", "1.25 liters", "1250 ml", "a litre and a quarter", "a liter and a quarter"]),
        .ml1500: DisplayRepresentation(title: "1.5 L", synonyms: ["1.5 litres", "1.5 liters", "one and a half litres", "one and a half liters", "a litre and a half", "a liter and a half", "1500 ml"]),
        .ml2000: DisplayRepresentation(title: "2 L", synonyms: ["2 litres", "2 liters", "two litres", "two liters", "2000 ml"]),
    ]
}

/// "Hey Siri, Record 500 ml of water" — logs an amount named in the phrase.
struct RecordAmountIntent: AppIntent {
    static var title: LocalizedStringResource = "Record an Amount of Water"
    static var description = IntentDescription("Logs a specific amount of water, like 500 ml or 1.5 L.")
    static var openAppWhenRun = false

    @Parameter(title: "Amount")
    var amount: WaterAmount

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$amount) of water")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        try await logWater(amount.rawValue)
    }
}

/// "Hey Siri, Record a custom amount of water" — Siri asks how much, and understands
/// any volume: "330 ml", "1.5 litres", "a litre".
struct RecordCustomAmountIntent: AppIntent {
    static var title: LocalizedStringResource = "Record a Custom Amount"
    static var description = IntentDescription("Asks how much you drank, then logs it.")
    static var openAppWhenRun = false

    @Parameter(title: "Amount", defaultUnit: .milliliters, supportsNegativeNumbers: false,
               requestValueDialog: "How much did you drink?")
    var volume: Measurement<UnitVolume>

    static var parameterSummary: some ParameterSummary {
        Summary("Record \(\.$volume) of water")
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        var ml = Int(volume.converted(to: .milliliters).value.rounded())
        // "Two" with no unit arrives as 2 ml; nobody logs 2 ml, they meant litres.
        if ml > 0 && ml <= 5 { ml *= 1000 }
        guard (1...5000).contains(ml) else {
            throw $volume.needsValueError("That doesn't sound right. How much did you drink?")
        }
        return try await logWater(ml)
    }
}

@MainActor
private func logWater(_ ml: Int) async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
    let store = WaterStore.shared
    store.log(ml, source: .siri)
    await ReminderLiveActivity.endPresented()
    await ReminderScheduler.shared.flush()
    let dialog: IntentDialog = store.remainingToday == 0
        ? "Logged \(Volume.format(ml)). Goal reached — \(Volume.format(store.todayTotal)) today!"
        : "Logged \(Volume.format(ml)). \(Volume.format(store.remainingToday)) to go today."
    return .result(dialog: dialog, view: WaterSnippetView(total: store.todayTotal, goal: store.dailyGoalML, limit: store.dailyLimitML))
}

/// "Hey Siri, Check Water" — reads back today's progress.
struct WaterStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "Today's Water"
    static var description = IntentDescription("Tells you how much water you've had today.")
    static var openAppWhenRun = false

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog & ShowsSnippetView {
        let store = WaterStore.shared
        let dialog: IntentDialog = store.remainingToday == 0
            ? "You've had \(Volume.format(store.todayTotal)) today. Goal reached!"
            : "You've had \(Volume.format(store.todayTotal)) of \(Volume.format(store.dailyGoalML)). \(Volume.format(store.remainingToday)) to go."
        return .result(dialog: dialog, view: WaterSnippetView(total: store.todayTotal, goal: store.dailyGoalML, limit: store.dailyLimitML))
    }
}

struct WaterShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: RecordWaterIntent(),
            phrases: [
                // First phrase is what the in-app Siri tip shows.
                "Record water in \(.applicationName)",
                // "Water" is registered as an alternative app name (INAlternativeAppNames
                // in Config/Gulp-Info.plist), so this also matches "Record Water".
                "Record \(.applicationName)",
                "Log \(.applicationName)",
                "Record water with \(.applicationName)",
                "Log water in \(.applicationName)",
                "Log a drink in \(.applicationName)",
                "\(.applicationName) some water",
                // "Drank water" / "I drank water".
                "Drank \(.applicationName)",
                "I drank \(.applicationName)",
                "Drank water in \(.applicationName)",
                "I drank water in \(.applicationName)",
            ],
            shortTitle: "Record Water",
            systemImageName: "drop.fill"
        )
        AppShortcut(
            intent: RecordAmountIntent(),
            phrases: [
                // With "Water" as an alternative app name these match "Record 500 ml of water".
                "Record \(\.$amount) of \(.applicationName)",
                "Log \(\.$amount) of \(.applicationName)",
                "I drank \(\.$amount) of \(.applicationName)",
                "Drank \(\.$amount) of \(.applicationName)",
                "I drank \(\.$amount) in \(.applicationName)",
                "Drank \(\.$amount) in \(.applicationName)",
                "Record \(\.$amount) in \(.applicationName)",
                "Log \(\.$amount) in \(.applicationName)",
                "Add \(\.$amount) to \(.applicationName)",
            ],
            shortTitle: "Record an Amount",
            systemImageName: "drop.circle"
        )
        AppShortcut(
            intent: RecordCustomAmountIntent(),
            phrases: [
                "Record a custom amount of \(.applicationName)",
                "Record a custom amount in \(.applicationName)",
                "Log a custom amount in \(.applicationName)",
                "I drank some \(.applicationName)",
                "Drank a custom amount of \(.applicationName)",
                "I drank a custom amount of \(.applicationName)",
            ],
            shortTitle: "Custom Amount",
            systemImageName: "slider.horizontal.3"
        )
        AppShortcut(
            intent: WaterStatusIntent(),
            phrases: [
                "Check \(.applicationName)",
                "How much \(.applicationName) today",
                "How much water in \(.applicationName)",
                "How am I doing in \(.applicationName)",
            ],
            shortTitle: "Today's Water",
            systemImageName: "chart.bar.fill"
        )
    }

    static var shortcutTileColor: ShortcutTileColor = .blue
}

/// Small card Siri shows after logging.
///
/// Siri doesn't reliably pass its own light/dark appearance to snippet views, so the card
/// draws its own dark background and fixed colours instead of relying on the system ones.
struct WaterSnippetView: View {
    let total: Int
    let goal: Int
    let limit: Int

    var progress: Double { Double(total) / Double(max(goal, 1)) }
    var overLimit: Bool { total > limit }

    var body: some View {
        HStack(spacing: 16) {
            WhaleMascot(progress: progress, size: 80, overfull: overLimit)
            VStack(alignment: .leading, spacing: 6) {
                Text("\(Volume.format(total)) of \(Volume.format(goal))")
                    .font(.system(.headline, design: .rounded, weight: .bold))
                    .foregroundStyle(.white)
                ProgressView(value: min(progress, 1))
                    .tint(overLimit ? Color(hex: 0xFF6B76) : Theme.waterTop)
                Text(WhaleMascot.mood(for: progress, overLimit: overLimit).line)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.75))
            }
        }
        .padding()
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            LinearGradient(colors: [Color(red: 0.03, green: 0.09, blue: 0.20), Color(red: 0.02, green: 0.16, blue: 0.33)],
                           startPoint: .top, endPoint: .bottom),
            in: RoundedRectangle(cornerRadius: 20, style: .continuous)
        )
        .environment(\.colorScheme, .dark)
    }
}
