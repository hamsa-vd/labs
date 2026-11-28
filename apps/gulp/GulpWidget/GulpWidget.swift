import AppIntents
import SwiftUI
import WidgetKit

@main
struct GulpWidgetBundle: WidgetBundle {
    var body: some Widget {
        GulpProgressWidget()
        ReminderLiveActivityView()
    }
}

// MARK: - Interactive button

/// Runs inside the widget: logs straight into the shared App Group store.
struct AddWaterIntent: AppIntent {
    static var title: LocalizedStringResource = "Add Water"
    static var isDiscoverable = false

    @Parameter(title: "Amount (ml)")
    var amountML: Int

    init() { amountML = 250 }
    init(amountML: Int) { self.amountML = amountML }

    @MainActor
    func perform() async throws -> some IntentResult {
        WaterStore.shared.log(amountML, source: .widget)
        // Reminders are updated by the refresh that follows: taps are ignored until this returns.
        WidgetReminders.drinkLogged()
        await ReminderLiveActivity.endPresented()
        return .result()
    }
}

/// The widget gets to run even when the app doesn't, so it looks after reminders too.
@MainActor
enum WidgetReminders {
    private static let defaults = WaterStore.makeDefaults()
    /// Set by a tap and kept until reminders are up to date, so if iOS cuts an update short the
    /// next refresh finishes it. A new value per tap shows whether another came in meanwhile.
    private static let key = "widget.drinkLogged"

    static func drinkLogged() { defaults.set(UUID().uuidString, forKey: key) }

    /// Call once the widget has its timeline: the button ignores taps until then.
    static func updateInBackground() {
        let done = DispatchSemaphore(value: 0)
        // Asks iOS to keep the extension running until the update is done.
        ProcessInfo.processInfo.performExpiringActivity(withReason: "Update reminders") { expired in
            guard !expired else {
                done.signal()
                return
            }
            Task { @MainActor in
                await update()
                done.signal()
            }
            done.wait()
        }
    }

    private static func update() async {
        guard let drink = defaults.string(forKey: key) else {
            await ReminderTray.keepNewest()
            return
        }
        await ReminderTray.clearAfterDrink()
        // The app may not run for hours, so work out the next reminders from here.
        let store = WaterStore.shared
        store.reload()
        await ReminderScheduler.shared.rebuildNow(store: store)
        if defaults.string(forKey: key) == drink { defaults.removeObject(forKey: key) }
    }
}

// MARK: - Timeline

struct GulpEntry: TimelineEntry {
    let date: Date
    let total: Int
    let goal: Int
    let limit: Int
    let quick: [Int]
    let lastDrink: Date?

    var progress: Double { Double(total) / Double(max(goal, 1)) }
    var remaining: Int { max(goal - total, 0) }
    var overLimit: Bool { total > limit }

    static let sample = GulpEntry(date: .now, total: 1250, goal: 2600, limit: 3900, quick: [250, 500, 750], lastDrink: .now)
}

struct GulpProvider: TimelineProvider {
    func placeholder(in context: Context) -> GulpEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (GulpEntry) -> Void) {
        Task { @MainActor in completion(context.isPreview ? .sample : Self.current()) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<GulpEntry>) -> Void) {
        Task { @MainActor in
            let entry = Self.current()
            // Refresh at midnight (new day) or in 30 min, whichever is first.
            let midnight = Calendar.current.startOfDay(for: .now.addingTimeInterval(86_400))
            let next = min(midnight, Date.now.addingTimeInterval(30 * 60))
            completion(Timeline(entries: [entry], policy: .after(next)))
            WidgetReminders.updateInBackground()
        }
    }

    @MainActor
    static func current() -> GulpEntry {
        let store = WaterStore.shared
        store.reload()
        return GulpEntry(date: .now, total: store.todayTotal, goal: store.dailyGoalML, limit: store.dailyLimitML,
                         quick: Array(store.settings.quickAddOptions.prefix(3)),
                         lastDrink: store.lastDrinkToday?.date)
    }
}

// MARK: - Widget

struct GulpProgressWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "GulpProgress", provider: GulpProvider()) { entry in
            GulpWidgetView(entry: entry)
        }
        .configurationDisplayName("Gulp")
        .description("See today's water and add a glass with one tap.")
        .supportedFamilies([.systemSmall, .systemMedium, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

struct GulpWidgetView: View {
    let entry: GulpEntry
    @Environment(\.widgetFamily) private var family

    var body: some View {
        switch family {
        case .accessoryCircular: circular
        case .accessoryRectangular: rectangular
        case .accessoryInline: inline
        case .systemMedium: medium
        default: small
        }
    }

    private var small: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(alignment: .top, spacing: 4) {
                WhaleMascot(progress: entry.progress, size: 56, animated: false, overfull: entry.overLimit)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Volume.liters(entry.total))
                        .font(.display(28, .black))
                        .lineLimit(1)
                        .minimumScaleFactor(0.6)
                    Text("of \(Volume.liters(entry.goal)) L")
                        .font(.display(13, .heavy))
                        .foregroundStyle(Theme.muted)
                }
            }
            Spacer(minLength: 4)
            Text(remainingText)
                .font(.text(12, .medium))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            addButton(entry.quick.first ?? 250, height: 38)
                .padding(.top, 6)
        }
        .foregroundStyle(Theme.ink)
        .containerBackground(for: .widget) { Theme.bg }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            WhaleMascot(progress: entry.progress, size: 112, animated: false, overfull: entry.overLimit)
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(Volume.liters(entry.total))
                        .font(.display(32, .black))
                    Text(" / \(Volume.liters(entry.goal)) L")
                        .font(.display(15, .heavy))
                        .foregroundStyle(Theme.muted)
                }
                Text(remainingText)
                    .font(.text(12, .medium))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 2)
                Spacer(minLength: 8)
                HStack(spacing: 6) {
                    ForEach(entry.quick, id: \.self) { ml in
                        addButton(ml, height: 36, plain: ml != entry.quick.first)
                    }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .containerBackground(for: .widget) { Theme.bg }
    }

    private var remainingText: String {
        entry.remaining == 0 ? "Goal reached!" : "\(Volume.format(entry.remaining)) to go"
    }

    /// The app's primary button, shrunk: blue for the first amount, white for the others.
    private func addButton(_ ml: Int, height: CGFloat, plain: Bool = false) -> some View {
        Button(intent: AddWaterIntent(amountML: ml)) {
            Text("+\(Volume.format(ml))")
                .font(.display(14, .black))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .frame(maxWidth: .infinity)
                .frame(height: height)
                .foregroundStyle(plain ? Theme.ink : Theme.primaryInk)
                .background(plain ? Theme.surface : Theme.primary,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var circular: some View {
        Gauge(value: min(entry.progress, 1)) {
            Image(systemName: "drop.fill")
        } currentValueLabel: {
            Text(Volume.liters(entry.total))
                .font(.system(.body, design: .rounded, weight: .bold))
        }
        .gaugeStyle(.accessoryCircular)
        .containerBackground(for: .widget) { Color.clear }
    }

    private var rectangular: some View {
        VStack(alignment: .leading, spacing: 2) {
            Label("Gulp", systemImage: "drop.fill")
                .font(.system(.caption, design: .rounded, weight: .bold))
            Text("\(Volume.liters(entry.total)) of \(Volume.liters(entry.goal)) L")
                .font(.system(.headline, design: .rounded, weight: .heavy))
            ProgressView(value: min(entry.progress, 1))
        }
        .containerBackground(for: .widget) { Color.clear }
    }

    private var inline: some View {
        Label("\(Volume.liters(entry.total)) of \(Volume.liters(entry.goal)) L", systemImage: "drop.fill")
            .containerBackground(for: .widget) { Color.clear }
    }
}

#Preview(as: .systemMedium) {
    GulpProgressWidget()
} timeline: {
    GulpEntry.sample
}
