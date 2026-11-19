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
        let quick = store.settings.quickAddOptions
        let first = quick.first ?? 250
        let over = store.isOverLimitToday
        ScrollView {
            VStack(spacing: 0) {
                ZStack {
                    WatchRing(total: store.todayTotal, goal: store.dailyGoalML, limit: store.dailyLimitML)
                    WatchWhale(overfull: over)
                        .frame(width: 58, height: 47)
                        .offset(y: 2)
                }
                .frame(width: 92, height: 92)
                .accessibilityElement()
                .accessibilityLabel(over ? "Over today's healthy limit"
                                    : "\(Int((store.todayProgress * 100).rounded())) percent of today's goal")

                HStack(alignment: .firstTextBaseline, spacing: 0) {
                    Text(Volume.liters(store.todayTotal))
                        .font(.display(26, .black))
                        .contentTransition(.numericText(value: Double(store.todayTotal)))
                    Text(" / \(Volume.liters(store.dailyGoalML)) L")
                        .font(.display(14, .heavy))
                        .foregroundStyle(Theme.muted)
                }
                .padding(.top, 6)

                Text(statusLine)
                    .font(.text(12, over ? .semibold : .regular))
                    .foregroundStyle(over ? Theme.over : Theme.muted)
                    .multilineTextAlignment(.center)
                    .padding(.top, 2)

                Button { log(first) } label: {
                    Text("+ \(Volume.format(first))")
                }
                .buttonStyle(WatchPillStyle(prominent: true))
                .padding(.top, 10)

                // Below the fold: the other amounts and the crown picker.
                ForEach(quick.dropFirst().prefix(1), id: \.self) { ml in
                    Button { log(ml) } label: { Text("+ \(Volume.format(ml))") }
                        .buttonStyle(WatchPillStyle(prominent: false))
                        .padding(.top, 8)
                }
                Button { showCustom = true } label: { Text("Other amount") }
                    .buttonStyle(WatchPillStyle(prominent: false))
                    .padding(.top, 8)
            }
            // Tuck up under the clock a little, so "+ 250 ml" fits on the first screen.
            .padding(.top, -10)
            .animation(.snappy, value: store.todayTotal)
        }
        .background(Color.black)
        .sheet(isPresented: $showCustom) {
            VStack(spacing: 8) {
                Text(Volume.format(Int(customML)))
                    .font(.display(30, .black))
                    .focusable()
                    .digitalCrownRotation($customML, from: 50, through: 1500, by: 50,
                                          sensitivity: .medium, isContinuous: false,
                                          isHapticFeedbackEnabled: store.settings.haptics)
                Text("Turn the crown")
                    .font(.text(12))
                    .foregroundStyle(Theme.muted)
                Button("Add") {
                    log(Int(customML))
                    showCustom = false
                }
                .buttonStyle(WatchPillStyle(prominent: true))
            }
        }
    }

    /// How much is left, or where today sits in the healthy range.
    private var statusLine: String {
        let limit = Volume.format(store.dailyLimitML)
        if store.isOverLimitToday { return "Over your \(limit) limit" }
        if store.remainingToday == 0 { return "Goal reached · up to \(limit) is fine" }
        return "\(Volume.format(store.remainingToday)) to go"
    }

    /// Logs a drink with a rising tap on the wrist, the bigger "success" one when it reaches the goal,
    /// or a warning when it goes past the healthy range. The iPhone's Settings › Haptics turns them off.
    private func log(_ ml: Int) {
        let before = store.todayTotal
        let wasOver = store.isOverLimitToday
        let entry = store.log(ml, source: .watch)
        WatchSync.shared.send(entry)
        guard store.settings.haptics else { return }
        let reached = before < store.dailyGoalML && store.todayTotal >= store.dailyGoalML
        let wentOver = !wasOver && store.isOverLimitToday
        WKInterfaceDevice.current().play(wentOver ? .failure : reached ? .success : .directionUp)
    }
}

/// Today's progress as a ring, filling clockwise from the top round to the top of the healthy
/// range. The stretch from the goal to there is shaded, with a gap at the goal, and the fill
/// turns red once you're past it.
private struct WatchRing: View {
    var total: Int
    var goal: Int
    var limit: Int

    var body: some View {
        let top = Double(max(limit, goal, 1))
        let goalAt = min(Double(goal) / top, 1)
        let fill = min(max(Double(total) / top, 0), 1)
        let over = total > limit
        ZStack {
            Circle().stroke(Color(hex: 0x14294A), lineWidth: 8)
            Circle()
                .trim(from: goalAt, to: 1)
                .stroke(Theme.primary.opacity(0.5), lineWidth: 8)
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0, to: fill)
                .stroke(over ? Theme.over : Theme.primary, style: StrokeStyle(lineWidth: 8, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .animation(.easeInOut(duration: 0.8), value: fill)
            // The goal: a small gap in the ring.
            Circle()
                .trim(from: goalAt - 0.006, to: goalAt + 0.006)
                .stroke(Color.black, lineWidth: 10)
                .rotationEffect(.degrees(-90))
        }
        .padding(4)
    }
}

/// The small, solid whale that sits inside the ring (a simpler cut of the phone's mascot).
/// Past the healthy range it squeezes its eye shut and its smile goes wobbly.
private struct WatchWhale: View {
    var overfull = false

    var body: some View {
        Canvas { gc, size in
            gc.scaleBy(x: size.width / 240, y: size.height / 196)
            var tail = Path()
            tail.move(to: CGPoint(x: 52, y: 126))
            tail.addCurve(to: CGPoint(x: 30, y: 80), control1: CGPoint(x: 38, y: 112), control2: CGPoint(x: 30, y: 96))
            tail.addCurve(to: CGPoint(x: 8, y: 58), control1: CGPoint(x: 20, y: 78), control2: CGPoint(x: 12, y: 70))
            tail.addCurve(to: CGPoint(x: 34, y: 67), control1: CGPoint(x: 20, y: 56), control2: CGPoint(x: 30, y: 60))
            tail.addCurve(to: CGPoint(x: 53, y: 48), control1: CGPoint(x: 36, y: 57), control2: CGPoint(x: 42, y: 51))
            tail.addCurve(to: CGPoint(x: 41, y: 80), control1: CGPoint(x: 51, y: 61), control2: CGPoint(x: 45, y: 71))
            tail.addCurve(to: CGPoint(x: 64, y: 118), control1: CGPoint(x: 43, y: 96), control2: CGPoint(x: 51, y: 108))
            tail.closeSubpath()
            gc.fill(tail, with: .color(Color(hex: 0x2F6FD0)))

            var body = Path()
            body.move(to: CGPoint(x: 40, y: 120))
            body.addCurve(to: CGPoint(x: 140, y: 40), control1: CGPoint(x: 40, y: 70), control2: CGPoint(x: 90, y: 40))
            body.addCurve(to: CGPoint(x: 216, y: 115), control1: CGPoint(x: 190, y: 40), control2: CGPoint(x: 216, y: 75))
            body.addCurve(to: CGPoint(x: 128, y: 182), control1: CGPoint(x: 216, y: 160), control2: CGPoint(x: 180, y: 182))
            body.addCurve(to: CGPoint(x: 40, y: 120), control1: CGPoint(x: 78, y: 182), control2: CGPoint(x: 40, y: 165))
            body.closeSubpath()
            gc.fill(body, with: .color(Theme.primary))

            let eyeInk = Color(hex: 0x0B3A8C)
            let line = StrokeStyle(lineWidth: 8, lineCap: .round, lineJoin: .round)
            if overfull {
                var eye = Path()
                eye.move(to: CGPoint(x: 163, y: 92)); eye.addLine(to: CGPoint(x: 182, y: 102))
                eye.addLine(to: CGPoint(x: 163, y: 112))
                gc.stroke(eye, with: .color(eyeInk), style: line)
                gc.fill(Path(ellipseIn: CGRect(x: 166, y: 118, width: 22, height: 13)), with: .color(Theme.queasy.opacity(0.85)))
                var mouth = Path()
                mouth.move(to: CGPoint(x: 186, y: 132))
                for i in 0..<3 {
                    let x = 186 + CGFloat(i) * 9
                    mouth.addQuadCurve(to: CGPoint(x: x + 9, y: 132), control: CGPoint(x: x + 4.5, y: i % 2 == 0 ? 124 : 140))
                }
                gc.stroke(mouth, with: .color(eyeInk), style: line)
            } else {
                gc.fill(Path(ellipseIn: CGRect(x: 161, y: 91, width: 22, height: 22)), with: .color(eyeInk))
                var smile = Path()
                smile.move(to: CGPoint(x: 188, y: 128))
                smile.addQuadCurve(to: CGPoint(x: 213, y: 126), control: CGPoint(x: 200, y: 144))
                gc.stroke(smile, with: .color(eyeInk), style: line)
            }
        }
        .accessibilityHidden(true)
    }
}

/// Full-width pill: the design's light-blue "+ 250 ml", or a quieter one for the rest.
private struct WatchPillStyle: ButtonStyle {
    let prominent: Bool

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.display(prominent ? 18 : 16, .black))
            .foregroundStyle(prominent ? Theme.primaryInk : Theme.ink)
            .frame(maxWidth: .infinity)
            .frame(height: prominent ? 44 : 40)
            .background(prominent ? Theme.primary : Color(hex: 0x14294A), in: Capsule())
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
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
        let limit = context["limit"] as? Int
        let quick = context["quick"] as? [Int]
        let haptics = context["haptics"] as? Bool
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
            // The phone's goal already has today's extras in it, so its limit is used as it is.
            if let limit { store.settings.manualLimitML = limit }
            if let quick, !quick.isEmpty { store.settings.quickAddOptions = quick }
            if let haptics { store.settings.haptics = haptics }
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
