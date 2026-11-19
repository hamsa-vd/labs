import SwiftUI

/// The History tab: the last 30 days at a glance, a chart that switches between
/// today, a week, a month and a year, and the drinks of whatever is picked on the chart.
/// Only today's drinks can be changed; any other day is view only.
struct HistoryView: View {
    @Environment(WaterStore.self) private var store
    @State private var range: HistoryRange = .week
    /// Months back from this one, for the Month chart.
    @State private var monthOffset = 0
    /// Start of the tapped hour, day or month. `nil` means the default (today, or this month).
    @State private var selected: Date?
    @State private var editing: DrinkEntry?
    /// The side a new month slides in from.
    @State private var monthEdge: Edge = .leading

    var body: some View {
        let data = HistoryData(store: store, range: range, monthOffset: monthOffset)
        let index = data.index(of: selected)
        List {
            Section {
                VStack(alignment: .leading, spacing: 0) {
                    Text("History")
                        .font(.display(34, .black))
                        .tracking(-0.5)
                        .padding(.top, 10)
                    summary
                        .padding(.top, 14)
                    chartCard(data, index: index)
                        .padding(.top, 12)
                }
                .foregroundStyle(Theme.ink)
                .listRowInsets(EdgeInsets())
                .listRowBackground(Color.clear)
                .listRowSeparator(.hidden)
            }

            if range == .year {
                monthSection(data.points[index ?? data.points.count - 1])
            } else {
                // Today's chart is all one day; the others show the tapped day.
                let day = range == .today ? store.today : data.points[index ?? data.points.count - 1].start
                daySection(day)
            }
        }
        .listStyle(.insetGrouped)
        .listSectionSpacing(12)
        .scrollContentBackground(.hidden)
        .scrollIndicators(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .background(BubbleBackground())
        .haptic(.selection, trigger: range)
        .haptic(.selection, trigger: monthOffset)
        .sheet(item: $editing) { entry in
            LogSheet(suggestedML: entry.amountML, editing: entry)
        }
    }

    private let rowInsets = EdgeInsets(top: 10, leading: 16, bottom: 10, trailing: 16)

    // MARK: Summary

    private var summary: some View {
        let s = HistorySummary(store: store)
        return HStack(spacing: 10) {
            tile(s.averageML.map(HistoryData.short) ?? "–", "30-day average")
            tile(s.counted > 0 ? "\(s.hit) of \(s.counted)" : "–", "Goals, 30 days")
            tile(store.streak == 1 ? "1 day" : "\(store.streak) days", "Streak", color: Theme.streakInk)
        }
    }

    private func tile(_ value: String, _ label: String, color: Color = Theme.ink) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value)
                .font(.display(22, .black))
                .foregroundStyle(color)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .contentTransition(.numericText())
            Text(label)
                .font(.text(12))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
                .minimumScaleFactor(0.85)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .accessibilityElement(children: .combine)
    }

    // MARK: Chart card

    private func chartCard(_ data: HistoryData, index: Int?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                rangeMenu
                Spacer()
                if range == .month { monthNav(data) }
            }
            HistoryChart(data: data, index: index,
                         select: { i in withAnimation(.snappy) { selected = data.points[i].start } },
                         swipe: range == .month ? { older in changeMonth(older: older, data: data) } : nil)
                .id(monthOffset)
                .transition(.push(from: monthEdge))
                .padding(.top, 14)
        }
        .padding(.horizontal, 16)
        .padding(.top, 14)
        .padding(.bottom, 12)
        .background(Theme.surface)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// "Week ⌄": picks what the chart shows.
    private var rangeMenu: some View {
        Menu {
            Picker("Show", selection: Binding(get: { range }, set: { pick($0) })) {
                ForEach(HistoryRange.allCases) { r in Text(r.title).tag(r) }
            }
        } label: {
            HStack(spacing: 6) {
                Text(range.title)
                    .font(.display(17, .heavy))
                Image(systemName: "chevron.down")
                    .font(.system(size: 12, weight: .bold))
            }
            .foregroundStyle(Theme.ink)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .background(Theme.chip, in: Capsule())
            .contentShape(Capsule())
        }
        .accessibilityLabel("Chart shows \(range.title)")
    }

    private func pick(_ r: HistoryRange) {
        guard r != range else { return }
        withAnimation(.snappy) {
            range = r
            monthOffset = 0
            selected = nil
        }
    }

    /// "‹ November 2026 ›"
    private func monthNav(_ data: HistoryData) -> some View {
        HStack(spacing: 0) {
            arrow("chevron.left", "Previous month", enabled: data.canGoOlder) { changeMonth(older: true, data: data) }
            Text(data.title)
                .font(.text(14, .semibold))
                .foregroundStyle(Theme.muted)
                .lineLimit(1)
            arrow("chevron.right", "Next month", enabled: data.canGoNewer) { changeMonth(older: false, data: data) }
        }
    }

    private func arrow(_ symbol: String, _ label: String, enabled: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .frame(width: 32, height: 36)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(enabled ? Theme.primary : Theme.track)
        .disabled(!enabled)
        .accessibilityLabel(label)
    }

    private func changeMonth(older: Bool, data: HistoryData) {
        guard older ? data.canGoOlder : data.canGoNewer else { return }
        monthEdge = older ? .leading : .trailing
        withAnimation(.snappy) {
            monthOffset += older ? -1 : 1
            selected = nil
        }
    }

    /// Opens a day (tapped in the Year list) on the Month chart.
    private func open(day: Date) {
        let cal = Calendar.current
        let thisMonth = cal.dateInterval(of: .month, for: store.today)!.start
        let month = cal.dateInterval(of: .month, for: day)!.start
        monthEdge = .trailing
        withAnimation(.snappy) {
            range = .month
            monthOffset = cal.dateComponents([.month], from: thisMonth, to: month).month ?? 0
            selected = day
        }
    }

    // MARK: Drinks

    /// One day's drinks. Today's can be edited and deleted; any other day's are view only.
    @ViewBuilder private func daySection(_ day: Date) -> some View {
        let isToday = Calendar.current.isDate(day, inSameDayAs: store.today)
        let entries = store.entries(on: day)
        Section {
            sectionHeader(isToday ? "Today’s drinks" : day.formatted(.dateTime.weekday(.wide).day().month(.wide)),
                          note: isToday ? (entries.isEmpty ? nil : "Swipe a row to edit or delete") : "View only",
                          locked: !isToday)
            if entries.isEmpty {
                emptyRow(isToday ? "Nothing yet today. Add a glass on Today, or say “Hey Siri, record water”."
                                 : "No drinks logged on this day.")
            } else {
                ForEach(entries) { entry in
                    if isToday {
                        DrinkRow(entry: entry)
                            .contentShape(Rectangle())
                            .onTapGesture { editing = entry }
                            .swipeActions(edge: .trailing, allowsFullSwipe: false) { actions(for: entry) }
                            .contextMenu { actions(for: entry) }
                            .accessibilityAction(named: "Edit") { editing = entry }
                            .modifier(RowStyle(insets: rowInsets))
                    } else {
                        DrinkRow(entry: entry)
                            .modifier(RowStyle(insets: rowInsets))
                    }
                }
            }
        }
    }

    /// For Year: each day of the tapped month with its total. Tapping one opens it on the Month chart.
    @ViewBuilder private func monthSection(_ month: HistoryBar) -> some View {
        let days = monthDays(month.start)
        Section {
            sectionHeader(month.start.formatted(.dateTime.month(.wide).year()),
                          note: days.isEmpty ? nil : "Tap a day to see its drinks", locked: false)
            if days.isEmpty {
                emptyRow("No drinks logged this month.")
            } else {
                ForEach(days, id: \.day) { d in
                    Button { open(day: d.day) } label: {
                        DayRow(day: d.day, ml: d.ml, goal: d.goal, limit: store.limitML(forGoal: d.goal),
                               isToday: d.day == store.today)
                    }
                    .buttonStyle(.plain)
                    .modifier(RowStyle(insets: rowInsets))
                }
            }
        }
    }

    /// Days in `month` (up to today) with drinks, latest first.
    private func monthDays(_ month: Date) -> [(day: Date, ml: Int, goal: Int)] {
        let cal = Calendar.current
        let end = min(cal.date(byAdding: .month, value: 1, to: month)!,
                      cal.date(byAdding: .day, value: 1, to: store.today)!)
        var day = month
        var out: [(day: Date, ml: Int, goal: Int)] = []
        while day < end {
            let ml = store.total(on: day)
            if ml > 0 { out.append((day, ml, store.goal(on: day))) }
            day = cal.date(byAdding: .day, value: 1, to: day)!
        }
        return out.reversed()
    }

    private func sectionHeader(_ title: String, note: String?, locked: Bool) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.text(15, .semibold))
                .foregroundStyle(Theme.ink)
            Spacer()
            if let note {
                HStack(spacing: 4) {
                    if locked {
                        Image(systemName: "lock.fill")
                            .font(.system(size: 10, weight: .bold))
                    }
                    Text(note)
                        .font(.text(12))
                }
                .foregroundStyle(Theme.muted)
            }
        }
        .listRowInsets(EdgeInsets(top: 14, leading: 16, bottom: 6, trailing: 16))
        .listRowBackground(Theme.surface)
        .listRowSeparatorTint(Theme.divider)
        .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }

    private func emptyRow(_ text: String) -> some View {
        Text(text)
            .font(.text(14))
            .foregroundStyle(Theme.muted)
            .padding(.vertical, 6)
            .listRowInsets(rowInsets)
            .listRowBackground(Theme.surface)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }

    @ViewBuilder private func actions(for entry: DrinkEntry) -> some View {
        Button(role: .destructive) {
            withAnimation { store.delete(entry) }
            Sound.ungulp.play()
        } label: {
            Label("Delete", systemImage: "trash")
        }
        Button { editing = entry } label: {
            Label("Edit", systemImage: "pencil")
        }
        .tint(Theme.primary)
    }
}

private struct RowStyle: ViewModifier {
    let insets: EdgeInsets

    func body(content: Content) -> some View {
        content
            .listRowInsets(insets)
            .listRowBackground(Theme.surface)
            .listRowSeparatorTint(Theme.divider)
            .alignmentGuide(.listRowSeparatorLeading) { _ in 0 }
    }
}

// MARK: - Data

enum HistoryRange: String, CaseIterable, Identifiable {
    case today, week, month, year
    var id: Self { self }
    var title: String { rawValue.capitalized }
}

/// One point on the chart: an hour of today, a day, or for Year a month's average day.
struct HistoryBar: Identifiable {
    var id: Date { start }
    let start: Date
    /// For an hour or a day its total; for a month the average over days with drinks.
    let ml: Int
    /// 0 when there's no goal to compare with (an hour of today).
    let goal: Int
    /// The top of the healthy range that day; 0 with no goal.
    var limit = 0
    /// This hour, today, or this month.
    let isCurrent: Bool
    /// Inside the time there are records for: not in the future, not before the first drink.
    let tracked: Bool
    let label: String?
    let longLabel: String
    var met: Bool { goal > 0 && ml >= goal }
    /// More than the healthy range for that day.
    var over: Bool { limit > 0 && ml > limit }
}

struct HistoryData {
    let range: HistoryRange
    let points: [HistoryBar]
    /// The dashed goal line; 0 for none.
    let goalML: Int
    /// The faint red line at the top of the healthy range.
    let limitML: Int
    /// The point shown when nothing is tapped. `nil` for Today, which then sums up the whole day.
    let defaultIndex: Int?
    /// Today's total so far, for Today's summary line.
    let dayTotal: Int
    /// "November 2026", for Month.
    let title: String
    let canGoOlder: Bool
    let canGoNewer: Bool

    func index(of start: Date?) -> Int? {
        guard let start, let i = points.firstIndex(where: { $0.start == start }), points[i].tracked else {
            return defaultIndex
        }
        return i
    }

    @MainActor
    init(store: WaterStore, range: HistoryRange, monthOffset: Int = 0) {
        let cal = Calendar.current
        // The store's day, so the chart moves on at midnight with everything else.
        let today = store.today
        // Group once: looking every day up with store.total(on:) would scan all entries each time.
        var totals: [Date: Int] = [:]
        for e in store.entries { totals[cal.startOfDay(for: e.date), default: 0] += e.amountML }
        let firstDay = totals.keys.min() ?? today
        let baseGoal = store.baseGoalML
        let baseLimit = store.limitML(forGoal: baseGoal)

        self.range = range
        dayTotal = store.todayTotal
        var title = ""
        var older = false
        var newer = false

        switch range {
        case .today:
            var hours: [Int: Int] = [:]
            for e in store.todayEntries { hours[cal.component(.hour, from: e.date), default: 0] += e.amountML }
            // From 6 in the morning, or earlier if there was an earlier drink.
            let first = min(6, hours.keys.min() ?? 6)
            let now = cal.component(.hour, from: .now)
            points = (first..<24).map { h in
                let start = cal.date(byAdding: .hour, value: h, to: today)!
                let end = cal.date(byAdding: .hour, value: 1, to: start)!
                let clock = Date.FormatStyle.dateTime.hour().minute()
                return HistoryBar(start: start, ml: hours[h] ?? 0, goal: 0, isCurrent: h == now, tracked: h <= now || hours[h] != nil,
                                  label: h % 3 == 0 ? start.formatted(.dateTime.hour(.defaultDigits(amPM: .omitted))) : nil,
                                  longLabel: "\(start.formatted(clock)) – \(end.formatted(clock))")
            }
            goalML = 0
            defaultIndex = nil

        case .week:
            points = (0..<7).reversed().map { offset in
                let d = cal.date(byAdding: .day, value: -offset, to: today)!
                let isToday = offset == 0
                return HistoryBar(start: d, ml: totals[d] ?? 0, goal: isToday ? store.dailyGoalML : baseGoal,
                                  limit: isToday ? store.dailyLimitML : baseLimit,
                                  isCurrent: isToday, tracked: d >= firstDay || isToday,
                                  label: isToday ? "Today" : d.formatted(.dateTime.weekday(.short)),
                                  longLabel: isToday ? "Today" : d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
            }
            goalML = store.dailyGoalML
            defaultIndex = points.count - 1

        case .month:
            let thisMonth = cal.dateInterval(of: .month, for: today)!.start
            let month = cal.date(byAdding: .month, value: monthOffset, to: thisMonth)!
            let days = cal.range(of: .day, in: .month, for: month)!.count
            points = (0..<days).map { i in
                let d = cal.date(byAdding: .day, value: i, to: month)!
                let isToday = d == today
                return HistoryBar(start: d, ml: totals[d] ?? 0, goal: isToday ? store.dailyGoalML : baseGoal,
                                  limit: isToday ? store.dailyLimitML : baseLimit,
                                  isCurrent: isToday, tracked: (d >= firstDay && d <= today) || isToday,
                                  // A label a week apart: 1, 8, 15, 22, 29.
                                  label: i % 7 == 0 ? "\(i + 1)" : nil,
                                  longLabel: isToday ? "Today" : d.formatted(.dateTime.weekday(.wide).day().month(.abbreviated)))
            }
            goalML = baseGoal
            defaultIndex = points.lastIndex(where: \.tracked) ?? points.count - 1
            title = month.formatted(.dateTime.month(.wide).year())
            older = month > cal.dateInterval(of: .month, for: firstDay)!.start
            newer = monthOffset < 0

        case .year:
            let thisMonth = cal.dateInterval(of: .month, for: today)!.start
            points = (0..<12).reversed().map { offset in
                let m = cal.date(byAdding: .month, value: -offset, to: thisMonth)!
                let end = cal.date(byAdding: .month, value: 1, to: m)!
                // Today is unfinished, so it only counts when it's the month's only day.
                let inMonth = totals.filter { $0.key >= m && $0.key < end && $0.value > 0 }
                let finishedDays = inMonth.filter { $0.key != today }
                let dayTotals = (finishedDays.isEmpty ? inMonth : finishedDays).map(\.value)
                let avg = dayTotals.isEmpty ? 0 : dayTotals.reduce(0, +) / dayTotals.count
                return HistoryBar(start: m, ml: avg, goal: baseGoal, limit: baseLimit, isCurrent: offset == 0,
                                  tracked: avg > 0 || offset == 0,
                                  label: m.formatted(.dateTime.month(.narrow)),
                                  longLabel: m.formatted(.dateTime.month(.wide).year()))
            }
            goalML = baseGoal
            defaultIndex = points.count - 1
        }

        limitML = goalML > 0 ? store.limitML(forGoal: goalML) : 0
        self.title = title
        canGoOlder = older
        canGoNewer = newer
    }

    /// "2.7 L" or "850 ml": one decimal is plenty for a summary.
    static func short(_ ml: Int) -> String {
        ml < 1000 ? "\(ml) ml" : String(format: "%.1f L", Double(ml) / 1000)
    }
}

/// The tiles at the top: always the last 30 days, whatever the chart shows.
struct HistorySummary {
    /// Average a day over finished days with drinks.
    let averageML: Int?
    let hit: Int
    let counted: Int

    @MainActor
    init(store: WaterStore) {
        let cal = Calendar.current
        let today = store.today
        var totals: [Date: Int] = [:]
        for e in store.entries { totals[cal.startOfDay(for: e.date), default: 0] += e.amountML }
        let firstDay = totals.keys.min() ?? today
        // Finished days only (not today), and only since the first drink ever logged.
        let finished = (1..<30).compactMap { cal.date(byAdding: .day, value: -$0, to: today) }.filter { $0 >= firstDay }
        let withDrinks = finished.compactMap { totals[$0] }.filter { $0 > 0 }
        averageML = withDrinks.isEmpty ? nil : withDrinks.reduce(0, +) / withDrinks.count
        counted = finished.count
        hit = finished.filter { (totals[$0] ?? 0) >= store.baseGoalML }.count
    }
}

// MARK: - Chart

/// The tapped point's value on top, then bars (Today, Week) or a line (Month with a soft fill, Year),
/// with the dashed goal line behind.
struct HistoryChart: View {
    let data: HistoryData
    let index: Int?
    let select: (Int) -> Void
    /// Month only: a sideways swipe; `true` for an older month.
    var swipe: ((Bool) -> Void)?

    static let plotHeight: CGFloat = 150
    /// Keeps the first and last dots of a line clear of the card's edge.
    private static let inset: CGFloat = 8

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            ZStack(alignment: .bottom) {
                goalLine
                switch data.range {
                case .today, .week: bars
                case .month: line(area: true)
                case .year: line(area: false)
                }
                goalLabel
            }
            .frame(height: Self.plotHeight)
            .padding(.top, 14)
            labels
                .padding(.top, 8)
        }
        .haptic(.selection, trigger: index)
    }

    // MARK: Header

    private var header: some View {
        let label: String, value: String, met: Bool, over: Bool
        if let index {
            let p = data.points[index]
            (label, value, met, over) = (p.longLabel, valueText(p), p.met, p.over)
        } else {
            (label, value, met, over) = ("Today", "\(Volume.format(data.dayTotal)) so far", false, false)
        }
        return HStack(alignment: .firstTextBaseline) {
            Text(label)
                .font(.text(15, .semibold))
            Spacer()
            Text(value)
                .font(.display(18, .black))
                .foregroundStyle(over ? Theme.over : met ? Theme.primary : Theme.ink)
                .contentTransition(.numericText())
        }
        .accessibilityElement(children: .combine)
    }

    private func valueText(_ p: HistoryBar) -> String {
        if data.range == .today { return Volume.format(p.ml) }
        if data.range == .year { return p.ml > 0 ? Volume.format(p.ml) + " a day" : "No drinks" }
        let amount = Volume.format(p.ml)
        if p.over { return amount + " · over the limit" }
        if p.met { return amount + " · goal met" }
        if p.isCurrent { return amount + " so far" }
        return amount
    }

    // MARK: Scale and goal

    private var top: Double {
        let most = Double(data.points.map(\.ml).max() ?? 0)
        if data.goalML > 0 { return max(Double(data.goalML) * 1.54, most * 1.05, 1) }
        return max(most * 1.25, 500)
    }

    private func y(_ ml: Int) -> CGFloat {
        Self.plotHeight * (1 - min(Double(ml) / top, 1))
    }

    /// The top of the healthy range, faint and red: above it a day turns red.
    private var limitML: Int { data.limitML }

    @ViewBuilder private var goalLine: some View {
        if data.goalML > 0 {
            let limitY = y(limitML)
            Path { p in
                p.move(to: CGPoint(x: 0, y: limitY))
                p.addLine(to: CGPoint(x: 10_000, y: limitY))
            }
            .stroke(Theme.over.opacity(0.45), style: StrokeStyle(lineWidth: 1.5, dash: [3, 4]))
            .frame(height: Self.plotHeight)
            .clipped()
        }
        if data.goalML > 0 {
            let goalY = y(data.goalML)
            Path { p in
                p.move(to: CGPoint(x: 0, y: goalY))
                p.addLine(to: CGPoint(x: 10_000, y: goalY))
            }
            .stroke(Theme.goalLine, style: StrokeStyle(lineWidth: 2, dash: [6, 4]))
            .frame(height: Self.plotHeight)
            .clipped()
        }
    }

    /// On top of the bars or line, with a backing, so nothing hides it.
    @ViewBuilder private var goalLabel: some View {
        if data.goalML > 0 {
            Text("Max \(Volume.format(limitML))")
                .font(.text(11, .semibold))
                .foregroundStyle(Theme.over)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Theme.surface.opacity(0.9), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .leading)
                .frame(height: Self.plotHeight, alignment: .top)
                // Just under its line, so it never rides up into the header when the line is near the top.
                .offset(y: y(limitML) + 3)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
        if data.goalML > 0 {
            Text("Goal \(Volume.format(data.goalML))")
                .font(.text(11, .semibold))
                .foregroundStyle(Theme.muted)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Theme.surface.opacity(0.9), in: Capsule())
                .frame(maxWidth: .infinity, alignment: .trailing)
                .frame(height: Self.plotHeight, alignment: .top)
                .offset(y: y(data.goalML) - 18)
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
    }

    // MARK: Bars

    private var barGap: CGFloat { data.range == .today ? 3 : 10 }
    private var barRadius: CGFloat { data.range == .today ? 4 : 10 }

    private var bars: some View {
        HStack(alignment: .bottom, spacing: barGap) {
            ForEach(Array(data.points.enumerated()), id: \.element.id) { i, p in
                Button { select(i) } label: { barView(p, on: i == index) }
                    .buttonStyle(.plain)
                    .disabled(!p.tracked)
                    .accessibilityLabel("\(p.longLabel), \(Volume.format(p.ml))")
                    .accessibilityAddTraits(i == index ? .isSelected : [])
            }
        }
    }

    private func barView(_ p: HistoryBar, on: Bool) -> some View {
        let height = p.ml > 0 ? max(Self.plotHeight - y(p.ml), 6) : 4
        let color = p.ml == 0 ? Theme.track
            : p.over ? Theme.over
            : (p.goal == 0 || p.met) ? Theme.barMet : (p.isCurrent ? Theme.barToday : Theme.barMissed)
        let radius = min(barRadius, height / 2)
        return RoundedRectangle(cornerRadius: radius, style: .continuous)
            .fill(color)
            .frame(height: height)
            .overlay {
                if on {
                    RoundedRectangle(cornerRadius: radius + 3, style: .continuous)
                        .stroke(Theme.ink, lineWidth: 2)
                        .padding(-3)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
            .contentShape(Rectangle())
    }

    // MARK: Line

    private func x(_ i: Int, width: CGFloat) -> CGFloat {
        let n = data.points.count
        guard n > 1 else { return width / 2 }
        return Self.inset + CGFloat(i) / CGFloat(n - 1) * (width - Self.inset * 2)
    }

    /// Runs of neighbouring points that have records; the line breaks where there are none.
    private var runs: [[Int]] {
        var out: [[Int]] = []
        var run: [Int] = []
        for (i, p) in data.points.enumerated() {
            // Year skips months without drinks rather than dipping to zero.
            let counts = p.tracked && (data.range != .year || p.ml > 0)
            if counts { run.append(i) } else if !run.isEmpty { out.append(run); run = [] }
        }
        if !run.isEmpty { out.append(run) }
        return out
    }

    /// A smooth line through the points that never overshoots above or below them.
    private func curve(_ run: [Int], width: CGFloat) -> Path {
        var path = Path()
        guard let first = run.first else { return path }
        path.move(to: CGPoint(x: x(first, width: width), y: y(data.points[first].ml)))
        for (a, b) in zip(run, run.dropFirst()) {
            let p0 = CGPoint(x: x(a, width: width), y: y(data.points[a].ml))
            let p1 = CGPoint(x: x(b, width: width), y: y(data.points[b].ml))
            let mid = (p0.x + p1.x) / 2
            path.addCurve(to: p1, control1: CGPoint(x: mid, y: p0.y), control2: CGPoint(x: mid, y: p1.y))
        }
        return path
    }

    private func line(area: Bool) -> some View {
        GeometryReader { geo in
            let w = geo.size.width
            let h = Self.plotHeight
            let runs = self.runs
            ZStack(alignment: .topLeading) {
                if area {
                    ForEach(runs.indices, id: \.self) { r in
                        let run = runs[r]
                        if run.count > 1 {
                            var fill = curve(run, width: w)
                            let _ = fill.addLine(to: CGPoint(x: x(run.last!, width: w), y: h))
                            let _ = fill.addLine(to: CGPoint(x: x(run.first!, width: w), y: h))
                            let _ = fill.closeSubpath()
                            fill.fill(LinearGradient(colors: [Theme.primary.opacity(0.28), Theme.primary.opacity(0.02)],
                                                     startPoint: .top, endPoint: .bottom))
                        }
                    }
                }
                ForEach(runs.indices, id: \.self) { r in
                    curve(runs[r], width: w)
                        .stroke(Theme.primary, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                }
                // Red wherever the line climbs above the healthy range.
                if data.goalML > 0 {
                    ForEach(runs.indices, id: \.self) { r in
                        curve(runs[r], width: w)
                            .stroke(Theme.over, style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                    .mask(alignment: .top) { Rectangle().frame(height: max(y(limitML), 0)) }
                }
                // Dots: every month on Year; on Month where a day stands alone, and always
                // in red where a day (or a month's average) went over the healthy range.
                ForEach(runs.indices, id: \.self) { r in
                    let run = runs[r]
                    ForEach(run, id: \.self) { i in
                        let over = data.points[i].over
                        if !area || run.count == 1 || over {
                            Circle()
                                .fill(over ? Theme.over : Theme.primary)
                                .frame(width: over ? 9 : 8, height: over ? 9 : 8)
                                .position(x: x(i, width: w), y: y(data.points[i].ml))
                        }
                    }
                }
                if let index {
                    let sx = x(index, width: w)
                    let sy = y(data.points[index].ml)
                    Path { p in
                        p.move(to: CGPoint(x: sx, y: sy))
                        p.addLine(to: CGPoint(x: sx, y: h))
                    }
                    .stroke(Theme.ink.opacity(0.3), style: StrokeStyle(lineWidth: 1.5, dash: [3, 3]))
                    Circle()
                        .fill(Theme.surface)
                        .frame(width: 14, height: 14)
                        .overlay { Circle().stroke(Theme.ink, lineWidth: 3) }
                        .position(x: sx, y: sy)
                }
            }
            .frame(width: w, height: h)
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { loc in
                if let i = nearest(to: loc.x, width: w) { select(i) }
            }
            .simultaneousGesture(
                DragGesture(minimumDistance: 20)
                    .onEnded { v in
                        let dx = v.translation.width
                        // Clearly sideways, so scrolling the page up and down never changes month.
                        guard abs(dx) > 50, abs(dx) > abs(v.translation.height) * 1.5 else { return }
                        swipe?(dx > 0)
                    },
                including: swipe == nil ? .none : .all
            )
        }
        .accessibilityElement()
        .accessibilityLabel(data.range == .month ? "Each day of \(data.title)" : "Average day, month by month")
        .accessibilityValue(index.map { "\(data.points[$0].longLabel), \(valueText(data.points[$0]))" } ?? "")
        .accessibilityAdjustableAction { direction in
            let tracked = data.points.indices.filter { data.points[$0].tracked }
            guard let at = index.flatMap({ tracked.firstIndex(of: $0) }) else { return }
            let next = direction == .increment ? at + 1 : at - 1
            if tracked.indices.contains(next) { select(tracked[next]) }
        }
    }

    /// The point with records closest to `x`.
    private func nearest(to px: CGFloat, width: CGFloat) -> Int? {
        data.points.indices
            .filter { data.points[$0].tracked }
            .min { abs(x($0, width: width) - px) < abs(x($1, width: width) - px) }
    }

    // MARK: Labels

    @ViewBuilder private var labels: some View {
        switch data.range {
        case .today, .week:
            HStack(spacing: barGap) {
                ForEach(Array(data.points.enumerated()), id: \.element.id) { i, p in
                    labelText(p.label ?? " ", on: i == index)
                        .frame(maxWidth: .infinity)
                }
            }
            .accessibilityHidden(true)
        case .month, .year:
            GeometryReader { geo in
                ForEach(Array(data.points.enumerated()), id: \.element.id) { i, p in
                    if let label = p.label {
                        labelText(label, on: i == index)
                            .position(x: x(i, width: geo.size.width), y: 8)
                    }
                }
            }
            .frame(height: 16)
            .accessibilityHidden(true)
        }
    }

    private func labelText(_ text: String, on: Bool) -> some View {
        Text(text)
            .font(.text(12, on ? .bold : .medium))
            .foregroundStyle(on ? Theme.ink : Theme.muted)
            .lineLimit(1)
            .fixedSize()
    }
}

// MARK: - Rows

private struct DrinkRow: View {
    let entry: DrinkEntry

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "drop.fill")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(Theme.primary)
                .frame(width: 36, height: 36)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(Volume.format(entry.amountML))
                    .font(.display(17, .heavy))
                    .foregroundStyle(Theme.ink)
                Text(source)
                    .font(.text(13))
                    .foregroundStyle(Theme.muted)
            }
            Spacer()
            Text(entry.date, format: .dateTime.hour().minute())
                .font(.text(15))
                .monospacedDigit()
                .foregroundStyle(Theme.muted)
        }
        .accessibilityElement(children: .combine)
    }

    private var source: String {
        switch entry.source {
        case .app: "Added in Gulp"
        case .siri: "Siri"
        case .reminder: "From a reminder"
        case .widget: "Home Screen widget"
        case .watch: "Apple Watch"
        }
    }
}

/// A day in the Year list: its date, total, and whether the goal was met.
private struct DayRow: View {
    let day: Date
    let ml: Int
    let goal: Int
    let limit: Int
    let isToday: Bool

    private var over: Bool { ml > limit }

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: over ? "exclamationmark" : ml >= goal ? "checkmark" : "drop.fill")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(over ? Theme.over : Theme.primary)
                .frame(width: 36, height: 36)
                .background(Theme.chip, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 0) {
                Text(isToday ? "Today" : day.formatted(.dateTime.weekday(.abbreviated).day()))
                    .font(.display(17, .heavy))
                    .foregroundStyle(Theme.ink)
                Text(over ? "\(Volume.format(ml - limit)) over the limit"
                     : ml >= goal ? "Goal met" : "\(Volume.format(max(goal - ml, 0))) short of the goal")
                    .font(.text(13, over ? .semibold : .regular))
                    .foregroundStyle(over ? Theme.over : Theme.muted)
            }
            Spacer()
            Text(Volume.format(ml))
                .font(.text(15, .semibold))
                .foregroundStyle(over ? Theme.over : Theme.ink)
            Image(systemName: "chevron.right")
                .font(.system(size: 12, weight: .bold))
                .foregroundStyle(Theme.muted)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Shows this day's drinks")
    }
}
