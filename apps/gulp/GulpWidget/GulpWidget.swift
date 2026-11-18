import AppIntents
import SwiftUI
import WidgetKit

@main
struct GulpWidgetBundle: WidgetBundle {
    var body: some Widget {
        GulpProgressWidget()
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
        return .result()
    }
}

// MARK: - Timeline

struct GulpEntry: TimelineEntry {
    let date: Date
    let total: Int
    let goal: Int
    let quick: [Int]
    let lastDrink: Date?

    var progress: Double { Double(total) / Double(max(goal, 1)) }
    var remaining: Int { max(goal - total, 0) }

    static let sample = GulpEntry(date: .now, total: 1250, goal: 2600, quick: [250, 500, 750], lastDrink: .now)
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
        }
    }

    @MainActor
    static func current() -> GulpEntry {
        let store = WaterStore.shared
        store.reload()
        return GulpEntry(date: .now, total: store.todayTotal, goal: store.dailyGoalML,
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
        VStack(spacing: 4) {
            HStack(alignment: .top) {
                DropletMascot(progress: entry.progress, size: 52, animated: false)
                Spacer()
                VStack(alignment: .trailing, spacing: 0) {
                    Text(Volume.liters(entry.total))
                        .font(.system(size: 28, weight: .heavy, design: .rounded))
                    Text("of \(Volume.liters(entry.goal)) L")
                        .font(.system(.caption2, design: .rounded, weight: .semibold))
                        .foregroundStyle(Theme.ink.opacity(0.6))
                }
            }
            Spacer(minLength: 0)
            Button(intent: AddWaterIntent(amountML: entry.quick.first ?? 250)) {
                Label("+\(Volume.format(entry.quick.first ?? 250))", systemImage: "drop.fill")
                    .font(.system(.caption, design: .rounded, weight: .bold))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .tint(Theme.waterBottom)
        }
        .foregroundStyle(Theme.ink)
        .containerBackground(for: .widget) { Theme.sky }
    }

    private var medium: some View {
        HStack(spacing: 14) {
            DropletMascot(progress: entry.progress, size: 78, animated: false)
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline, spacing: 3) {
                    Text(Volume.liters(entry.total))
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                    Text("/ \(Volume.liters(entry.goal)) L")
                        .font(.system(.subheadline, design: .rounded, weight: .bold))
                        .foregroundStyle(Theme.ink.opacity(0.55))
                }
                Text(entry.remaining == 0 ? "Goal reached 🎉" : "\(Volume.format(entry.remaining)) to go")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(Theme.ink.opacity(0.7))
                HStack(spacing: 6) {
                    ForEach(entry.quick, id: \.self) { ml in
                        Button(intent: AddWaterIntent(amountML: ml)) {
                            Text("+\(Volume.format(ml))")
                                .font(.system(.caption2, design: .rounded, weight: .bold))
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(Theme.waterBottom)
                    }
                }
            }
        }
        .foregroundStyle(Theme.ink)
        .containerBackground(for: .widget) { Theme.sky }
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
