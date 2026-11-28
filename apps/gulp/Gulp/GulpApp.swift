import BackgroundTasks
import SwiftUI

@main
struct GulpApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @Environment(\.scenePhase) private var scenePhase

    init() {
        AppServices.start()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .modifier(AppearanceModifier())
                .environment(WaterStore.shared)
                .environment(AppRouter.shared)
                .onOpenURL { url in
                    if let ml = ReminderActivityAttributes.amount(fromLogURL: url) {
                        AppRouter.shared.logRequest = .init(suggestedML: ml)
                    }
                }
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active: AppServices.becameActive()
            case .background: AppServices.enteredBackground()
            default: break
            }
        }
        .backgroundTask(.appRefresh(AppServices.refreshTaskID)) {
            await AppServices.backgroundRefresh()
        }
    }
}

struct RootView: View {
    @Environment(WaterStore.self) private var store

    var body: some View {
        if store.settings.hasOnboarded {
            MainTabs()
        } else {
            OnboardingView()
        }
    }
}

/// Wires the store's changes to the side effects that live in the app:
/// reminders, Apple Health, the Watch and live goal boosts.
@MainActor
enum AppServices {
    static let refreshTaskID = "com.hamsa.gulp.refresh"

    static func start() {
        let store = WaterStore.shared
        #if DEBUG
        if ProcessInfo.processInfo.arguments.contains("-seedDemoData") { seedDemoData(store) }
        #endif
        store.onChange = { change in handle(change) }
        ReminderScheduler.shared.scheduleLiveActivity = { attributes, state in
            ReminderLiveActivity.schedule(for: state.fireDate, amount: state.amountML,
                                          consumedML: state.consumedML, goalML: state.goalML,
                                          attributes: attributes)
        }
        Task { await ReminderLiveActivity.endExpired() }
        PhoneSync.shared.start()
        #if DEBUG
        // Once per launch, after the launch-time reschedule has settled. (Waiting for
        // `becameActive` missed some cold launches, where the scene phase never changed.)
        if ProcessInfo.processInfo.arguments.contains("-liveActivityTestIn60") {
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                await ReminderScheduler.shared.scheduleLiveActivityTest()
            }
        }
        #endif
    }

    #if DEBUG
    /// A believable week for App Store screenshots: `-seedDemoData` launch argument, Debug only.
    private static func seedDemoData(_ store: WaterStore) {
        let cal = Calendar.current
        let today = cal.startOfDay(for: .now)
        for entry in store.entries { store.delete(entry) }
        store.settings.profile = UserProfile()
        store.settings.manualGoalML = 2600
        store.settings.hasOnboarded = true
        // Past six days: goal hit on most of them, so there's a streak.
        let pastTotals = [2300, 2700, 2900, 2650, 3100, 2800]
        for (i, total) in pastTotals.enumerated() {
            guard let day = cal.date(byAdding: .day, value: -(6 - i), to: today) else { continue }
            var left = total
            for (hour, ml) in [(8, 500), (11, 750), (14, 500), (17, 750), (20, 500), (21, 500)] where left > 0 {
                let amount = min(ml, left)
                store.log(amount, source: .app, at: cal.date(bySettingHour: hour, minute: 10, second: 0, of: day)!)
                left -= amount
            }
        }
        // With `-seedDemoYear` too: about ten months more, for History's Month and Year charts.
        if ProcessInfo.processInfo.arguments.contains("-seedDemoYear") {
            for offset in 7...300 {
                guard let day = cal.date(byAdding: .day, value: -offset, to: today) else { continue }
                // Changes from day to day, and a little month to month, without being random.
                let total = 1700 + (offset * 37 % 13) * 100 + (offset % 60 < 30 ? 300 : 0)
                let drinks = [(8, 0.25), (12, 0.3), (16, 0.25), (20, 0.2)].map { hour, share in
                    DrinkEntry(id: UUID(), date: cal.date(bySettingHour: hour, minute: 15, second: 0, of: day)!,
                               amountML: Int(Double(total) * share), source: .app)
                }
                store.replaceEntries(on: day, with: drinks)
            }
        }
        // Today: on the way, mascot happy but not full.
        for (hour, ml, source) in [(8, 500, DrinkEntry.Source.siri), (10, 250, .widget), (12, 750, .reminder)] {
            store.log(ml, source: source, at: cal.date(bySettingHour: hour, minute: 5, second: 0, of: today)!)
        }
    }
    #endif

    static func handle(_ change: WaterStore.Change) {
        let store = WaterStore.shared
        if store.settings.healthSync {
            switch change {
            case .logged(let e), .updated(let e): Task { await HealthService.shared.save(e) }
            case .deleted(let e): Task { await HealthService.shared.delete(e) }
            case .settings, .boost: break
            }
        }
        ReminderScheduler.shared.reschedule(store: store)
        PhoneSync.shared.push(store: store)
        if case .logged = change {
            Task { await ReminderLiveActivity.endPresented() }
            Task { await ReminderTray.clearAfterDrink() }
            Task { await AIReminderCopy.refreshIfNeeded(store: store) }
        }
    }

    /// Whether the user has had the app open, as opposed to iOS running it in the background.
    private static var wasOpened = false

    static func becameActive() {
        wasOpened = true
        let store = WaterStore.shared
        store.reload() // the widget may have logged drinks
        Task { await ReminderLiveActivity.endExpired() }
        Task { await ReminderTray.clear() }
        ReminderScheduler.shared.reschedule(store: store)
        PhoneSync.shared.push(store: store)
        Task {
            if store.settings.healthSync { await HealthService.shared.syncPending(store.todayEntries) }
            await BoostService.refresh(store: store, allowPrompts: true)
            await AIReminderCopy.refreshIfNeeded(store: store)
        }
        Task { await UpdateCheck.shared.check() }
    }

    static func enteredBackground() {
        // Reminders that arrived while the app was open were seen as banners.
        if wasOpened { Task { await ReminderTray.clear() } }
        wasOpened = false
        scheduleBackgroundRefresh()
    }

    static func backgroundRefresh() async {
        // First, while there's time: network work below can use up the whole refresh.
        await ReminderTray.keepNewest()
        let store = WaterStore.shared
        store.reload()
        if store.settings.healthSync { await HealthService.shared.syncPending(store.todayEntries) }
        await BoostService.refresh(store: store, allowPrompts: false)
        await AIReminderCopy.refreshIfNeeded(store: store)
        await ReminderScheduler.shared.rebuildNow(store: store)
        scheduleBackgroundRefresh()
    }

    static func scheduleBackgroundRefresh() {
        let latest = Date.now.addingTimeInterval(2 * 3600)
        submitRefresh(at: latest)
        // Better: right after the next reminder, so it replaces the one before it. iOS still
        // picks the real time. Finding that reminder is async, hence the safe date first.
        Task {
            guard let next = await ReminderScheduler.shared.nextPendingDate() else { return }
            submitRefresh(at: min(next.addingTimeInterval(60), latest))
        }
    }

    /// Submitting again replaces the request already queued.
    private static func submitRefresh(at date: Date) {
        let request = BGAppRefreshTaskRequest(identifier: refreshTaskID)
        request.earliestBeginDate = date
        try? BGTaskScheduler.shared.submit(request)
    }
}

/// Settings › Appearance: follows the iPhone, or always light or dark.
private struct AppearanceModifier: ViewModifier {
    @Environment(WaterStore.self) private var store

    func body(content: Content) -> some View {
        content.preferredColorScheme(scheme)
    }

    private var scheme: ColorScheme? {
        switch store.settings.appearance {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
}
