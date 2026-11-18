import SwiftUI
import WatchConnectivity

@main
struct GulpWatchApp: App {
    init() {
        WatchSync.shared.start()
    }

    var body: some Scene {
        WindowGroup {
            WatchHomeView()
                .environment(WaterStore.shared)
        }
    }
}

struct WatchHomeView: View {
    @Environment(WaterStore.self) private var store
    @State private var showCustom = false
    @State private var customML = 300.0

    var body: some View {
        ScrollView {
            VStack(spacing: 8) {
                DropletMascot(progress: store.todayProgress, size: 64)
                    .animation(.easeInOut(duration: 0.8), value: store.todayProgress)

                HStack(alignment: .firstTextBaseline, spacing: 2) {
                    Text(Volume.liters(store.todayTotal))
                        .font(.system(size: 30, weight: .heavy, design: .rounded))
                        .contentTransition(.numericText(value: Double(store.todayTotal)))
                    Text("/ \(Volume.liters(store.dailyGoalML)) L")
                        .font(.system(.footnote, design: .rounded, weight: .bold))
                        .foregroundStyle(.secondary)
                }

                Text(store.remainingToday == 0 ? "Goal reached 🎉" : "\(Volume.format(store.remainingToday)) to go")
                    .font(.system(.caption, design: .rounded, weight: .semibold))
                    .foregroundStyle(.secondary)

                ForEach(store.settings.quickAddOptions.prefix(2), id: \.self) { ml in
                    Button {
                        log(ml)
                    } label: {
                        Label("+\(Volume.format(ml))", systemImage: "drop.fill")
                            .font(.system(.body, design: .rounded, weight: .bold))
                    }
                    .tint(Theme.waterBottom)
                }
                Button("Other amount", systemImage: "plus") { showCustom = true }
            }
            .padding(.horizontal, 4)
        }
        .sheet(isPresented: $showCustom) {
            VStack(spacing: 8) {
                Text(Volume.format(Int(customML)))
                    .font(.system(size: 30, weight: .heavy, design: .rounded))
                    .focusable()
                    .digitalCrownRotation($customML, from: 50, through: 1500, by: 50,
                                          sensitivity: .medium, isContinuous: false, isHapticFeedbackEnabled: true)
                Text("Turn the crown")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Button("Log") {
                    log(Int(customML))
                    showCustom = false
                }
                .tint(Theme.waterBottom)
            }
        }
    }

    private func log(_ ml: Int) {
        let entry = store.log(ml, source: .watch)
        WatchSync.shared.send(entry)
        WKInterfaceDevice.current().play(.success)
    }
}

/// Watch side of the link. The phone is the source of truth; drinks logged here
/// stay "pending" until the phone's next update includes them.
final class WatchSync: NSObject, WCSessionDelegate {
    static let shared = WatchSync()
    private let pendingKey = "pending.v1"

    func start() {
        guard WCSession.isSupported() else { return }
        WCSession.default.delegate = self
        WCSession.default.activate()
    }

    @MainActor
    func send(_ entry: DrinkEntry) {
        var pending = loadPending()
        pending.append(entry)
        savePending(pending)
        guard let data = try? JSONEncoder().encode(entry) else { return }
        // Queued and delivered even if the phone app isn't running.
        WCSession.default.transferUserInfo(["entry": data])
    }

    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        let context = session.receivedApplicationContext
        if !context.isEmpty { apply(context) }
    }

    func session(_ session: WCSession, didReceiveApplicationContext context: [String: Any]) {
        apply(context)
    }

    private func apply(_ context: [String: Any]) {
        guard let data = context["today"] as? Data,
              let phoneEntries = try? JSONDecoder().decode([DrinkEntry].self, from: data) else { return }
        let goal = context["goal"] as? Int
        let quick = context["quick"] as? [Int]
        Task { @MainActor in
            let store = WaterStore.shared
            let phoneIDs = Set(phoneEntries.map(\.id))
            // Drop pending drinks the phone now knows about (or from earlier days).
            let pending = self.loadPending().filter {
                !phoneIDs.contains($0.id) && Calendar.current.isDateInToday($0.date)
            }
            self.savePending(pending)
            store.replaceEntries(on: .now, with: phoneEntries + pending)
            if let goal { store.settings.manualGoalML = goal }
            if let quick, !quick.isEmpty { store.settings.quickAddOptions = quick }
        }
    }

    @MainActor private func loadPending() -> [DrinkEntry] {
        guard let data = UserDefaults.standard.data(forKey: pendingKey) else { return [] }
        return (try? JSONDecoder().decode([DrinkEntry].self, from: data)) ?? []
    }

    @MainActor private func savePending(_ entries: [DrinkEntry]) {
        UserDefaults.standard.set(try? JSONEncoder().encode(entries), forKey: pendingKey)
    }
}
