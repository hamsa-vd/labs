import Foundation
import Observation
#if canImport(WidgetKit)
import WidgetKit
#endif

/// Single source of truth for drinks and settings.
///
/// The app, Siri, notification actions and the widget can all write, sometimes
/// from different processes. Every mutation therefore re-reads storage first
/// (read-modify-write) so nobody overwrites anyone else's drinks.
@MainActor
@Observable
final class WaterStore {
    static let shared = WaterStore()

    enum Change {
        case logged(DrinkEntry), deleted(DrinkEntry), updated(DrinkEntry), settings, boost
    }

    private(set) var entries: [DrinkEntry] = []
    private(set) var boost: DailyBoost?
    var settings: AppSettings {
        didSet {
            guard settings != oldValue, !isLoading else { return }
            save()
            notify(.settings)
        }
    }
    /// Bumped on every log so views can play a celebration.
    private(set) var lastLogged: DrinkEntry?
    /// Start of the day the screens show. Every "today" query reads it, so when it moves on
    /// (at midnight, or when the app wakes up on a new day) every screen showing today redraws.
    private(set) var today = Calendar.current.startOfDay(for: .now)

    /// App-level side effects (reminders, Health, Watch sync). Set by each host.
    @ObservationIgnored var onChange: ((Change) -> Void)?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private var isLoading = false
    private let entriesKey = "entries.v1"
    private let settingsKey = "settings.v1"
    private let boostKey = "boost.v1"
    /// A little over a year, so History's Year view has twelve full months.
    private static let keepDays = 400

    nonisolated static func makeDefaults() -> UserDefaults {
        #if os(watchOS)
        return .standard
        #else
        return UserDefaults(suiteName: AppGroup.id) ?? .standard
        #endif
    }

    init(defaults: UserDefaults = WaterStore.makeDefaults()) {
        self.defaults = defaults
        settings = AppSettings()
        reload()
        // Posted at midnight while running, or on wake if the device slept through it.
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.refreshDay() }
        }
    }

    /// Moves `today` on if the date has changed.
    func refreshDay() {
        let day = Calendar.current.startOfDay(for: .now)
        if day != today { today = day }
    }

    /// Re-read everything from disk (another process may have written).
    func reload() {
        refreshDay()
        isLoading = true
        defer { isLoading = false }
        let decoder = JSONDecoder()
        if let data = defaults.data(forKey: settingsKey),
           let s = try? decoder.decode(AppSettings.self, from: data) {
            settings = s
        }
        if let data = defaults.data(forKey: entriesKey),
           let e = try? decoder.decode([DrinkEntry].self, from: data) {
            entries = e
        }
        if let data = defaults.data(forKey: boostKey),
           let b = try? decoder.decode(DailyBoost.self, from: data) {
            boost = b
        }
    }

    // MARK: Goal

    /// Goal from profile (or manual), before today's weather/workout extras.
    var baseGoalML: Int {
        if let manual = settings.manualGoalML { return manual }
        return baseGoalProfile.map(HydrationCalculator.dailyGoalML(for:)) ?? HydrationCalculator.defaultGoalML
    }

    private var baseGoalProfile: UserProfile? {
        guard var profile = settings.profile else { return nil }
        // Live weather replaces the static climate setting.
        if settings.weatherBoost { profile.climate = .temperate }
        return profile
    }

    func explainBaseGoal() -> [CalculationStep] {
        if let profile = baseGoalProfile {
            var steps = HydrationCalculator.explainGoal(for: profile, manualGoalML: settings.manualGoalML)
            if settings.weatherBoost, let climate = settings.profile?.climate, climate.extraML != 0 {
                steps.insert(.init("Hot days", "Live weather is on, so Gulp leaves the \(climate.label.lowercased()) climate adjustment out of your base goal."),
                             at: settings.manualGoalML == nil ? 0 : 1)
            }
            return steps
        }
        let fallback = Volume.format(HydrationCalculator.defaultGoalML)
        let startingGoal = CalculationStep("Starting goal", "Gulp starts at \(fallback) a day. Add your details for a personal suggestion.")
        if let manual = settings.manualGoalML {
            return [HydrationCalculator.manualGoalStep(manual), startingGoal]
        }
        return [startingGoal]
    }

    var calculatedGoalML: Int? {
        settings.profile.map(HydrationCalculator.dailyGoalML(for:))
    }

    /// Today's boost, or nil if it's from another day.
    var todayBoost: DailyBoost? {
        guard let boost, Calendar.current.isDate(boost.day, inSameDayAs: today) else { return nil }
        return boost
    }

    var dailyGoalML: Int { baseGoalML + (todayBoost?.totalML ?? 0) }

    /// The top of today's healthy range: the goal is the bottom.
    var dailyLimitML: Int { limitML(forGoal: dailyGoalML) }

    /// The top of the healthy range for a day with this goal: the max you set (plus that day's
    /// hot-day and workout extras and at least 250 ml above the goal), or the suggested one.
    func limitML(forGoal goal: Int) -> Int {
        guard let manual = settings.manualLimitML else { return HydrationCalculator.upperLimitML(forGoal: goal) }
        return HydrationCalculator.manualLimitML(manual, forGoal: goal, baseGoal: baseGoalML)
    }

    func isOverLimit(total: Int, goal: Int) -> Bool { goal > 0 && total > limitML(forGoal: goal) }

    func goal(on day: Date) -> Int {
        Calendar.current.isDate(day, inSameDayAs: today) ? dailyGoalML : baseGoalML
    }

    // MARK: Queries

    func entries(on day: Date) -> [DrinkEntry] {
        let cal = Calendar.current
        return entries
            .filter { cal.isDate($0.date, inSameDayAs: day) }
            .sorted { $0.date > $1.date }
    }

    func total(on day: Date) -> Int {
        entries(on: day).reduce(0) { $0 + $1.amountML }
    }

    var todayEntries: [DrinkEntry] { entries(on: today) }
    var todayTotal: Int { total(on: today) }
    var todayProgress: Double { Double(todayTotal) / Double(max(dailyGoalML, 1)) }
    var remainingToday: Int { max(dailyGoalML - todayTotal, 0) }
    var isOverLimitToday: Bool { todayTotal > dailyLimitML }
    var lastDrinkToday: DrinkEntry? { todayEntries.first }

    /// Consecutive days (ending today, or yesterday if today isn't done yet) the goal was met.
    var streak: Int {
        let cal = Calendar.current
        var day = today
        if total(on: day) < goal(on: day) {
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        var count = 0
        while total(on: day) >= goal(on: day), count < 365 {
            count += 1
            day = cal.date(byAdding: .day, value: -1, to: day)!
        }
        return count
    }

    func lastDays(_ n: Int) -> [(day: Date, ml: Int)] {
        let cal = Calendar.current
        let today = self.today
        return (0..<n).reversed().map { offset in
            let d = cal.date(byAdding: .day, value: -offset, to: today)!
            return (d, total(on: d))
        }
    }

    // MARK: Mutations

    @discardableResult
    func log(_ ml: Int, source: DrinkEntry.Source = .app, at date: Date = .now, id: UUID = UUID()) -> DrinkEntry {
        reload()
        let entry = DrinkEntry(id: id, date: date, amountML: max(ml, 1), source: source)
        if !entries.contains(where: { $0.id == id }) {
            entries.append(entry)
            lastLogged = entry
            persistEntries()
            notify(.logged(entry))
        }
        return entry
    }

    /// Insert an entry made elsewhere (e.g. on the Watch) unless we already have it.
    func insertIfMissing(_ entry: DrinkEntry) {
        reload()
        guard !entries.contains(where: { $0.id == entry.id }) else { return }
        entries.append(entry)
        lastLogged = entry
        persistEntries()
        notify(.logged(entry))
    }

    func delete(_ entry: DrinkEntry) {
        reload()
        entries.removeAll { $0.id == entry.id }
        persistEntries()
        notify(.deleted(entry))
    }

    func update(_ entry: DrinkEntry) {
        reload()
        guard let i = entries.firstIndex(where: { $0.id == entry.id }) else { return }
        entries[i] = entry
        persistEntries()
        notify(.updated(entry))
    }

    /// Replace one day's drinks wholesale (Watch mirror of the phone).
    func replaceEntries(on day: Date, with dayEntries: [DrinkEntry]) {
        let cal = Calendar.current
        entries.removeAll { cal.isDate($0.date, inSameDayAs: day) }
        entries.append(contentsOf: dayEntries)
        persistEntries()
    }

    func setBoost(_ newBoost: DailyBoost?) {
        guard newBoost != boost else { return }
        boost = newBoost
        if let newBoost, let data = try? JSONEncoder().encode(newBoost) {
            defaults.set(data, forKey: boostKey)
        } else {
            defaults.removeObject(forKey: boostKey)
        }
        reloadWidgets()
        notify(.boost)
    }

    private func persistEntries() {
        let cutoff = Calendar.current.date(byAdding: .day, value: -Self.keepDays, to: .now)!
        entries.removeAll { $0.date < cutoff }
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: entriesKey) }
        reloadWidgets()
    }

    private func save() {
        if let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: settingsKey) }
        reloadWidgets()
    }

    private func notify(_ change: Change) {
        onChange?(change)
    }

    private func reloadWidgets() {
        #if canImport(WidgetKit) && !os(watchOS)
        WidgetCenter.shared.reloadAllTimelines()
        #endif
    }
}
