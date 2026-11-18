import Charts
import SwiftUI

struct WeekChart: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        let days = store.lastDays(7)
        let goal = store.dailyGoalML
        Card(title: "This week") {
            Chart {
                ForEach(days, id: \.day) { d in
                    BarMark(
                        x: .value("Day", d.day, unit: .day),
                        y: .value("Litres", Double(d.ml) / 1000)
                    )
                    .foregroundStyle(d.ml >= goal ? AnyShapeStyle(Theme.water) : AnyShapeStyle(Theme.waterTop.opacity(0.45)))
                    .cornerRadius(8)
                    .annotation(position: .top, spacing: 2) {
                        if d.ml >= goal {
                            Image(systemName: "drop.fill").font(.caption2).foregroundStyle(Theme.waterBottom)
                        }
                    }
                }
                RuleMark(y: .value("Goal", Double(goal) / 1000))
                    .lineStyle(StrokeStyle(lineWidth: 1.5, dash: [5, 4]))
                    .foregroundStyle(Theme.ink.opacity(0.4))
                    .annotation(position: .top, alignment: .leading) {
                        Text("Goal").font(.caption2.weight(.semibold)).foregroundStyle(Theme.ink.opacity(0.6))
                    }
            }
            .chartXAxis {
                AxisMarks(values: .stride(by: .day)) { _ in
                    AxisValueLabel(format: .dateTime.weekday(.narrow))
                }
            }
            .chartYAxis {
                AxisMarks(position: .leading) { v in
                    AxisGridLine().foregroundStyle(Theme.ink.opacity(0.08))
                    AxisValueLabel { if let l = v.as(Double.self) { Text("\(l, specifier: "%.0f")L") } }
                }
            }
            .frame(height: 150)
        }
    }
}

struct TodayLog: View {
    @Environment(WaterStore.self) private var store
    @State private var editing: DrinkEntry?

    var body: some View {
        Card(title: "Today") {
            if store.todayEntries.isEmpty {
                HStack(spacing: 12) {
                    GlassIllustration(fraction: 0).frame(height: 36)
                    Text("Nothing yet. Tap a glass above or say “Hey Siri, Record Water”.")
                        .font(.subheadline)
                        .foregroundStyle(Theme.ink.opacity(0.65))
                }
            } else {
                VStack(spacing: 0) {
                    ForEach(store.todayEntries) { entry in
                        row(entry)
                        if entry != store.todayEntries.last { Divider().opacity(0.4) }
                    }
                }
            }
        }
        .sheet(item: $editing) { entry in
            LogSheet(suggestedML: entry.amountML, editing: entry)
        }
    }

    private func row(_ e: DrinkEntry) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon(for: e.source))
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 32, height: 32)
                .background(Theme.water, in: Circle())
            VStack(alignment: .leading, spacing: 1) {
                Text(Volume.format(e.amountML))
                    .font(.system(.body, design: .rounded, weight: .bold))
                Text(label(for: e.source))
                    .font(.caption)
                    .foregroundStyle(Theme.ink.opacity(0.55))
            }
            Spacer()
            Text(e.date, format: .dateTime.hour().minute())
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(Theme.ink.opacity(0.6))
            Menu {
                Button("Edit", systemImage: "pencil") { editing = e }
                Button("Delete", systemImage: "trash", role: .destructive) {
                    withAnimation { store.delete(e) }
                }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .accessibilityLabel("Options for \(Volume.format(e.amountML)) entry")
        }
        .foregroundStyle(Theme.ink)
        .padding(.vertical, 8)
    }

    private func icon(for s: DrinkEntry.Source) -> String {
        switch s {
        case .app: "drop.fill"
        case .siri: "waveform"
        case .reminder: "bell.fill"
        case .widget: "square.grid.2x2.fill"
        case .watch: "applewatch"
        }
    }

    private func label(for s: DrinkEntry.Source) -> String {
        switch s {
        case .app: "Added in app"
        case .siri: "Via Siri"
        case .reminder: "From a reminder"
        case .widget: "From the widget"
        case .watch: "From Apple Watch"
        }
    }
}
