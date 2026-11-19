import SwiftUI

/// The Today tab: the whale, today's total, pace, and one-tap logging.
struct HomeView: View {
    @Environment(WaterStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @Environment(\.scenePhase) private var scenePhase
    @Binding var pearlTideLaunch: PearlTideLaunch?
    let isActive: Bool
    let whaleHidden: Bool

    @State private var customLog: AppRouter.LogRequest?
    /// Mouth open with "gulp!" right after a drink.
    @State private var gulping = false
    /// Bumped on every drink: plays the bubble burst.
    @State private var burst = 0
    /// Bumped on every tap of the whale: plays the wiggle and ripples.
    @State private var poke = 0
    /// Counts wiggles (not turns), to tap the phone with each one.
    @State private var wiggles = 0
    /// Counts drinks taken back, to tap the phone for each.
    @State private var ungulps = 0
    /// Bumped when the goal is reached: the whale breathes in and blows.
    @State private var blows = 0
    /// Recent taps on the whale: three in quick succession turn it round to face you.
    @State private var whaleTaps: [Date] = []
    /// 0 side-on, 180 facing you (see `WhaleMascot.turn`).
    @State private var whaleTurn: Double = 0
    @State private var whalePose: WhalePose = .side
    @State private var whaleFrame: CGRect = .zero
    /// While it faces you, rings of water flow out from behind it; they stop starting at `wavesStop`.
    @State private var wavesStart: Date?
    @State private var wavesStop: Date?

    private enum WhalePose { case side, turningToFace, facing, turningBack }
    /// When the spout of water leaves the blowhole, while it's showing.
    @State private var blowStart: Date?
    /// How much of its water the whale has blown out (0–0.4), shown as a dip in its water level.
    @State private var blown = 0.0
    /// The "Added 250 ml · Undo" or "Ungulped 250 ml · Undo" bar.
    @State private var toast: Toast?

    private struct Toast: Equatable {
        var entry: DrinkEntry
        var removed = false
    }

    var body: some View {
        GeometryReader { geo in
            ScrollView {
                VStack(spacing: 0) {
                    header.bubbleLens()
                    hero
                        .padding(.top, 6)
                    pace.bubbleLens()
                        .padding(.top, 20)
                    Spacer(minLength: 16)
                    actions.bubbleLens()
                        .overlay(alignment: .top) { toastBar }
                        .padding(.bottom, 18)
                }
                .padding(.horizontal, 20)
                .frame(minHeight: geo.size.height)
                .bubbleField()
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background(BubbleBackground())
        .foregroundStyle(Theme.ink)
        .overlayPreferenceValue(BlowholeKey.self) { whale in
            if let blowStart, let whale {
                GeometryReader { g in
                    let r = g[whale]
                    // The blowhole, in the whale artwork's 240×196 units: on top of the head.
                    WhaleSpout(start: blowStart, origin: CGPoint(x: r.minX + r.width * (whaleTurn > 90 ? 128 : 150) / 240,
                                                                 y: r.minY + r.height * 40 / 196),
                               whale: r)
                }
                .id(blowStart)
            }
        }
        .sheet(item: $customLog) { req in LogSheet(suggestedML: req.suggestedML) }
        .task { Sound.preload() }
        .task(id: whalePose) { await settleWhalePose(whalePose) }
        .onChange(of: isActive) { _, active in
            if !active { resetWhale() }
        }
        .onChange(of: whaleHidden) { _, hidden in
            if hidden { resetWhale() }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { resetWhale() }
        }
        .onChange(of: store.lastLogged) { _, entry in
            guard let entry else { return }
            celebrate(entry)
        }
        .haptic(.impact(weight: .light), trigger: store.lastLogged)
        .haptic(.impact(weight: .light, intensity: 0.7), trigger: wiggles)
        .haptic(.impact(weight: .light, intensity: 0.6), trigger: ungulps)
        // A warning buzz the moment today goes past the healthy range (not when it drops back).
        .sensoryFeedback(trigger: store.isOverLimitToday) { _, over in
            over && store.settings.haptics ? .warning : nil
        }
    }

    // MARK: Header

    private var header: some View {
        HStack(alignment: .bottom) {
            VStack(alignment: .leading, spacing: 2) {
                Text(store.today, format: .dateTime.weekday(.wide).day().month(.wide))
                    .font(.text(14, .medium))
                    .foregroundStyle(Theme.muted)
                Text("Today")
                    .font(.display(34, .black))
                    .tracking(-0.5)
                    .accessibilityAddTraits(.isHeader)
            }
            Spacer()
            if store.streak > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "flame")
                        .font(.system(size: 14, weight: .bold))
                    Text(store.streak == 1 ? "1 day" : "\(store.streak) days")
                        .font(.display(15, .heavy))
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
                .background(Theme.streakBg, in: Capsule())
                .foregroundStyle(Theme.streakInk)
                .padding(.bottom, 4)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("\(store.streak) day streak")
            }
        }
        .padding(.horizontal, 4)
        .padding(.top, 10)
    }

    // MARK: Whale and total

    private var hero: some View {
        VStack(spacing: 0) {
            Button(action: sayHi) {
                ZStack {
                    Ripple(trigger: poke, delay: 0, lineWidth: 3)
                    Ripple(trigger: poke, delay: 0.18, lineWidth: 2)
                    if let wavesStart { FlowingRings(start: wavesStart, stop: wavesStop) }
                    // The flat whale lives on Today; the 3D one only swims in once a game starts
                    // (PearlTideDive takes over from this frame and hides this one).
                    WhaleMascot(progress: min(store.todayProgress, 1) - blown, size: 230, gulping: gulping,
                                excited: whalePose != .side, overfull: store.isOverLimitToday,
                                turn: whaleTurn)
                        .animation(reduceMotion ? nil : .timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9),
                                   value: store.todayProgress)
                        .anchorPreference(key: BlowholeKey.self, value: .bounds) { $0 }
                        // Goal reached: squashes down to breathe in, then stretches up as it blows.
                        .keyframeAnimator(initialValue: Jiggle(), trigger: blows) { content, j in
                            content.scaleEffect(x: j.width, y: j.height, anchor: .bottom)
                        } keyframes: { _ in
                            KeyframeTrack(\.width) {
                                CubicKeyframe(1.12, duration: Self.breathIn)
                                CubicKeyframe(0.9, duration: 0.1)
                                CubicKeyframe(1.06, duration: 0.16)
                                CubicKeyframe(0.97, duration: 0.16)
                                CubicKeyframe(1, duration: 0.2)
                            }
                            KeyframeTrack(\.height) {
                                CubicKeyframe(0.86, duration: Self.breathIn)
                                CubicKeyframe(1.16, duration: 0.1)
                                CubicKeyframe(0.94, duration: 0.16)
                                CubicKeyframe(1.03, duration: 0.16)
                                CubicKeyframe(1, duration: 0.2)
                            }
                        }
                        // A jelly wiggle: squashes wide, springs up tall, wobbles side to side and settles.
                        .keyframeAnimator(initialValue: Jiggle(), trigger: poke) { content, j in
                            content
                                .scaleEffect(x: j.width, y: j.height, anchor: .bottom)
                                .rotationEffect(.degrees(j.angle), anchor: UnitPoint(x: 0.5, y: 0.8))
                        } keyframes: { _ in
                            KeyframeTrack(\.width) {
                                CubicKeyframe(1.16, duration: 0.10)
                                CubicKeyframe(0.88, duration: 0.14)
                                CubicKeyframe(1.08, duration: 0.14)
                                CubicKeyframe(0.95, duration: 0.14)
                                CubicKeyframe(1.02, duration: 0.14)
                                CubicKeyframe(1, duration: 0.16)
                            }
                            KeyframeTrack(\.height) {
                                CubicKeyframe(0.84, duration: 0.10)
                                CubicKeyframe(1.14, duration: 0.14)
                                CubicKeyframe(0.93, duration: 0.14)
                                CubicKeyframe(1.05, duration: 0.14)
                                CubicKeyframe(0.98, duration: 0.14)
                                CubicKeyframe(1, duration: 0.16)
                            }
                            KeyframeTrack(\.angle) {
                                CubicKeyframe(0, duration: 0.10)
                                CubicKeyframe(-8, duration: 0.12)
                                CubicKeyframe(7, duration: 0.12)
                                CubicKeyframe(-5, duration: 0.12)
                                CubicKeyframe(3, duration: 0.12)
                                CubicKeyframe(0, duration: 0.24)
                            }
                        }
                    BubbleBurst(trigger: burst)
                }
                .frame(width: 230, height: 188)
                .contentShape(Rectangle())
            }
            .buttonStyle(WhaleTapStyle())
            .accessibilityLabel("Gulp the whale, \(Int(min(store.todayProgress, 1) * 100)) percent full")
            .accessibilityHint(whalePose == .facing ? "Turns Gulp back around" : "Activate three times to invite Gulp to play.")
            .accessibilityAction { sayHi() }
            .onGeometryChange(for: CGRect.self) { geometry in
                geometry.frame(in: .global)
            } action: { frame in
                whaleFrame = frame
            }
            .opacity(whaleHidden ? 0 : 1)
            .frame(maxWidth: .infinity)
            .overlay(alignment: .leading) {
                if whalePose == .facing && pearlTideLaunch == nil && isActive { playInvite }
            }

            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(Volume.liters(store.todayTotal))
                    .font(.display(64, .black))
                    .tracking(-1.5)
                    .monospacedDigit()
                    .contentTransition(.numericText(value: Double(store.todayTotal)))
                    .animation(.snappy, value: store.todayTotal)
                Text("/ \(Volume.liters(store.dailyGoalML)) L")
                    .font(.display(22, .heavy))
                    .foregroundStyle(Theme.muted)
            }
            .padding(.top, 16)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("\(Volume.format(store.todayTotal)) of \(Volume.format(store.dailyGoalML))")

            Text(statusLine)
                .font(.text(16, store.isOverLimitToday ? .semibold : .medium))
                .foregroundStyle(store.isOverLimitToday ? Theme.over : Theme.muted)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            // With nothing to ungulp the space stays, empty, so the Pace card never jumps up.
            ZStack {
                if let last = store.lastDrinkToday { ungulpChip(last) }
            }
            .frame(height: 32)
            .padding(.top, 8)

            if let boost = store.todayBoost, boost.totalML > 0 {
                HStack(spacing: 8) {
                    if boost.weatherML > 0, let t = boost.feelsLikeC {
                        boostChip("sun.max.fill", Theme.behind, "Feels \(Int(t.rounded()))° · +\(Volume.format(boost.weatherML))")
                    }
                    if boost.exerciseML > 0 {
                        boostChip("figure.run", Theme.ahead, "\(boost.exerciseMinutes) min · +\(Volume.format(boost.exerciseML))")
                    }
                }
                .padding(.top, 10)
                if boost.weatherML > 0, boost.feelsLikeC != nil {
                    WeatherAttributionView()
                        .foregroundStyle(Theme.muted)
                        .padding(.top, 4)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var playInvite: some View {
        Button {
            guard whalePose == .facing, pearlTideLaunch == nil else { return }
            let hydration = PearlTideHydration(totalML: store.todayTotal, goalML: store.dailyGoalML,
                                              limitML: store.dailyLimitML, fill: min(store.todayProgress, 1) - blown)
            pearlTideLaunch = PearlTideLaunch(frame: whaleFrame, hydration: hydration)
            stopRings()
        } label: {
            VStack(spacing: 4) {
                Image(systemName: "gamecontroller.fill")
                    .font(.system(size: 17, weight: .semibold))
                    .accessibilityHidden(true)
                Text("Play a\ngame?")
                    .font(.display(13, .black))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 9)
            .frame(minWidth: 58, minHeight: 44)
            .foregroundStyle(Theme.primary)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 16))
            .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.whaleStroke.opacity(0.5)))
            .shadow(color: Theme.primaryShadow.opacity(0.5), radius: 8, y: 4)
        }
        .buttonStyle(SquishStyle())
        .accessibilityLabel("Play a game?")
        .transition(.opacity)
    }

    /// Under the total: how much is left, or where you are in the healthy range.
    private var statusLine: String {
        let limit = Volume.format(store.dailyLimitML)
        if store.isOverLimitToday { return "Over your \(limit) limit. Give the whale a break!" }
        if store.remainingToday == 0 { return "Goal reached. Up to \(limit) is fine today." }
        return "\(Volume.format(store.remainingToday)) to go"
    }

    /// "Ungulp 250 ml · 12:05": takes back the latest drink.
    private func ungulpChip(_ last: DrinkEntry) -> some View {
        let time = last.date.formatted(date: .omitted, time: .shortened)
        return Button { remove(last) } label: {
            HStack(spacing: 6) {
                Image(systemName: "arrow.uturn.backward.circle.fill")
                    .font(.system(size: 14, weight: .bold))
                Text("Ungulp \(Volume.format(last.amountML)) · \(time)")
                    .font(.text(13, .semibold))
            }
            .padding(.horizontal, 14)
            .frame(height: 32)
            .background(Theme.surface, in: Capsule())
            .foregroundStyle(Theme.muted)
        }
        .buttonStyle(SquishStyle())
        .accessibilityLabel("Remove last drink, \(Volume.format(last.amountML)) at \(time)")
    }

    private func boostChip(_ symbol: String, _ color: Color, _ text: String) -> some View {
        Label(text, systemImage: symbol)
            .font(.text(12, .semibold))
            .padding(.horizontal, 10).padding(.vertical, 5)
            .background(Theme.surface, in: Capsule())
            .foregroundStyle(color)
    }

    // MARK: Pace

    private var pace: some View {
        TimelineView(.everyMinute) { ctx in
            let now = ctx.date
            let goal = max(store.dailyGoalML, 1)
            let limit = max(store.dailyLimitML, goal)
            let total = store.todayTotal
            let over = store.isOverLimitToday
            let expected = ReminderScheduler.expectedByNow(store: store, now: now)
            let diff = Double(total) - expected
            let rounded = Int((abs(diff) / 10).rounded()) * 10
            let (paceText, paceColor): (String, Color) =
                over ? ("\(Volume.format(total - limit)) over the limit", Theme.over)
                : total >= goal ? ("In your healthy range", Theme.ahead)
                : diff >= 50 ? ("\(Volume.format(rounded)) ahead", Theme.ahead)
                : diff <= -50 ? ("\(Volume.format(rounded)) behind", Theme.behind)
                : ("On pace", Theme.ahead)

            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    Text("Pace for \(now.formatted(date: .omitted, time: .shortened))")
                        .font(.text(13, .semibold))
                        .foregroundStyle(Theme.muted)
                    Spacer()
                    Text(paceText)
                        .font(.text(14, .semibold))
                        .foregroundStyle(paceColor)
                }
                // The bar runs to the top of the healthy range; the stretch from the goal to
                // there is shaded, and the whole fill turns red once you're past it.
                GeometryReader { bar in
                    let w = bar.size.width
                    let x = { (ml: Double) in w * min(ml / Double(limit), 1) }
                    ZStack(alignment: .leading) {
                        ZStack(alignment: .leading) {
                            Theme.track
                            Theme.primary.opacity(0.16)
                                .frame(width: w - x(Double(goal)))
                                .offset(x: x(Double(goal)))
                            Capsule().fill(over ? Theme.over : Theme.primary)
                                .frame(width: x(Double(total)))
                                .animation(.timingCurve(0.2, 0.8, 0.2, 1, duration: 0.9), value: total)
                            // The goal: where the range starts.
                            Theme.surface
                                .frame(width: 2)
                                .offset(x: x(Double(goal)) - 1)
                        }
                        .clipShape(Capsule())
                        RoundedRectangle(cornerRadius: 2)
                            .fill(Theme.ink)
                            .frame(width: 3, height: 20)
                            .offset(x: x(expected) - 1.5)
                    }
                }
                .frame(height: 10)
                .padding(.top, 12)
                .accessibilityHidden(true)

                // "2.6 L goal" under the goal mark, "3.9 L max" at the end of the bar.
                GeometryReader { row in
                    let w = row.size.width
                    let goalX = w * min(Double(goal) / Double(limit), 1)
                    Text("\(Volume.format(goal)) goal")
                        .fixedSize()
                        .alignmentGuide(.leading) { d in d.width / 2 - goalX }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Text("\(Volume.format(limit)) max")
                        .foregroundStyle(over ? Theme.over : Theme.muted)
                        .frame(maxWidth: .infinity, alignment: .trailing)
                }
                .font(.text(12, .semibold))
                .foregroundStyle(Theme.muted)
                .frame(height: 16)
                .padding(.top, 12)

                Text(nextReminderText(now: now))
                    .font(.text(14))
                    .foregroundStyle(Theme.muted)
                    .padding(.top, 12)
            }
            .padding(.horizontal, 18).padding(.vertical, 16)
            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .accessibilityElement(children: .combine)
        }
    }

    private func nextReminderText(now: Date) -> String {
        if store.isOverLimitToday { return "That's plenty for today. Ease off for now." }
        if store.remainingToday == 0 { return "No more reminders today" }
        guard store.settings.reminders.enabled else { return "Reminders are off" }
        guard let next = ReminderScheduler.nextToday(store: store, now: now) else { return "No more reminders today" }
        return "Next reminder at \(next.date.formatted(date: .omitted, time: .shortened)) · about \(Volume.format(next.amountML))"
    }

    // MARK: Logging

    private static let toastHeight: CGFloat = 56

    /// The middle quick-add amount is the big "usual glass" button; the others sit above it.
    private var usualML: Int {
        let o = store.settings.quickAddOptions
        return o.count >= 2 ? o[1] : (o.first ?? 500)
    }

    private var actions: some View {
        let others = store.settings.quickAddOptions.filter { $0 != usualML }
        return VStack(spacing: 10) {
            buttons(others: others)
        }
    }

    /// "Added 250 ml · Undo". Floats just above the buttons, so they never move under your finger,
    /// and sits outside the bubble lens so nothing clips it.
    private var toastBar: some View {
        ZStack {
            if let toast {
                HStack {
                    Text("\(toast.removed ? "Ungulped" : "Added") \(Volume.format(toast.entry.amountML))")
                        .font(.text(15, .semibold))
                    Spacer()
                    Button("Undo") { undo(toast) }
                        .font(.text(15, .bold))
                        .foregroundStyle(Theme.toastLink)
                        .padding(.horizontal, 12)
                        .frame(minHeight: 44)
                }
                .padding(.leading, 18).padding(.trailing, 10)
                .frame(height: Self.toastHeight)
                .background(Theme.toastBg, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                .foregroundStyle(Theme.toastInk)
                .offset(y: -(Self.toastHeight + 10))
                .transition(.offset(y: 8).combined(with: .opacity))
            }
        }
        .animation(.easeOut(duration: 0.25), value: toast)
    }

    @ViewBuilder private func buttons(others: [Int]) -> some View {
            HStack(spacing: 10) {
                ForEach(others, id: \.self) { ml in
                    Button { store.log(ml) } label: {
                        Text(Volume.format(ml))
                            .font(.display(18, .heavy))
                            .frame(maxWidth: .infinity, minHeight: 54)
                            .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                    }
                    .buttonStyle(SquishStyle())
                    .accessibilityLabel("Add \(Volume.format(ml))")
                }
                Button { customLog = .init(suggestedML: 330) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "text.badge.plus")
                            .font(.system(size: 15, weight: .bold))
                        Text("Other")
                    }
                    .font(.display(18, .heavy))
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .background(Theme.surface, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
                .buttonStyle(SquishStyle())
                .accessibilityLabel("Add a different amount")
            }
            .foregroundStyle(Theme.ink)

            Button { store.log(usualML) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "plus")
                        .font(.system(size: 20, weight: .heavy))
                    Text(Volume.format(usualML))
                        .font(.display(22, .black))
                    Text("your usual glass")
                        .font(.text(14, .medium))
                        .opacity(0.85)
                }
                .frame(maxWidth: .infinity, minHeight: 68)
                .foregroundStyle(Theme.primaryInk)
                .background(Theme.primary, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: Theme.primaryShadow, radius: 12, y: 10)
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("Add \(Volume.format(usualML)), your usual glass")
    }

    // MARK: Moments

    /// Three quick activations open a fresh invitation.
    private func sayHi() {
        guard isActive, pearlTideLaunch == nil else { return }
        if whalePose == .facing {
            turnBack()
            return
        }
        guard whalePose == .side else { return }
        let now = Date.now
        let window = voiceOver ? 5.0 : 2.4
        whaleTaps = whaleTaps.filter { now.timeIntervalSince($0) < window } + [now]
        if whaleTaps.count >= 3 {
            whaleTaps = []
            turnToFace()
        } else if !reduceMotion {
            wiggle()
        }
    }

    private func wiggle() {
        poke += 1
        wiggles += 1
        Sound.whaleWiggle.play()
    }

    private static let spin = Animation.spring(response: 0.55, dampingFraction: 0.8)
    /// About how long `spin` takes to look settled.
    private static let spinTime: Duration = .milliseconds(500)

    /// Spins round to face you, with rings of water flowing out behind it.
    private func turnToFace() {
        guard whalePose == .side else { return }
        whaleTaps = []
        Sound.whaleTurn.play()
        HapticPattern.whaleTurn.play()
        if reduceMotion {
            whaleTurn = 180
            whalePose = .facing
            return
        }
        whalePose = .turningToFace
        withAnimation(Self.spin) { whaleTurn = 180 }
        wavesStart = .now
        wavesStop = nil
    }

    private func settleWhalePose(_ pose: WhalePose) async {
        do {
            switch pose {
            case .side:
                break
            case .turningToFace:
                try await Task.sleep(for: Self.spinTime)
                guard whalePose == pose, !Task.isCancelled else { return }
                withAnimation(.easeOut(duration: 0.2)) { whalePose = .facing }
            case .facing:
                try await Task.sleep(for: .seconds(1.5))
                guard whalePose == pose, !Task.isCancelled else { return }
                stopRings()
                try await Task.sleep(for: .seconds(voiceOver ? 13.5 : 6.5))
                guard whalePose == pose, !Task.isCancelled else { return }
                if pearlTideLaunch == nil { turnBack() }
            case .turningBack:
                try await Task.sleep(for: Self.spinTime)
                guard whalePose == pose, !Task.isCancelled else { return }
                whalePose = .side
            }
        } catch {
            // Changing pose cancels the old pose's wait.
        }
    }

    private func turnBack() {
        whaleTaps = []
        stopRings()
        if reduceMotion {
            whaleTurn = 0
            whalePose = .side
            return
        }
        whalePose = .turningBack
        withAnimation(Self.spin) { whaleTurn = 0 }
    }

    private func resetWhale() {
        whaleTaps = []
        whalePose = .side
        whaleTurn = 0
        stopRings()
    }

    private func stopRings() {
        guard wavesStart != nil, wavesStop == nil else { return }
        let stop = Date.now
        wavesStop = stop
        Task {
            // Let the last rings finish spreading before taking them away.
            try? await Task.sleep(for: .seconds(FlowingRings.ringLife))
            if wavesStop == stop {
                wavesStart = nil
                wavesStop = nil
            }
        }
    }

    private func celebrate(_ entry: DrinkEntry) {
        show(Toast(entry: entry))
        let before = store.todayTotal - entry.amountML
        let reached = before < store.dailyGoalML && store.todayTotal >= store.dailyGoalML
        Sound.gulp.play()
        if reached { blowWater() }
        guard !reduceMotion else { return }
        gulping = true
        burst += 1
        let drink = burst
        Task {
            try? await Task.sleep(for: .milliseconds(900))
            if burst == drink { gulping = false }
        }
    }

    /// How long the whale breathes in before it blows (the sound starts with the same breath).
    private static let breathIn = 0.25

    /// Goal reached: after the gulp, the whale breathes in and blows its water out of the blowhole.
    /// The sound and the rumble play with Reduce Motion on too; the animation doesn't.
    private func blowWater() {
        Task {
            try? await Task.sleep(for: .milliseconds(400))
            Sound.goal.play()
            HapticPattern.whaleBlow.play()
            guard !reduceMotion else { return }
            blows += 1
            let start = Date.now.addingTimeInterval(Self.breathIn)
            blowStart = start
            try? await Task.sleep(for: .seconds(Self.breathIn))
            // The water inside drops as it's blown out, then the whale fills back up.
            withAnimation(.easeOut(duration: 0.7)) { blown = 0.4 }
            try? await Task.sleep(for: .seconds(1.1))
            withAnimation(.easeInOut(duration: 1.2)) { blown = 0 }
            try? await Task.sleep(for: .seconds(WhaleSpout.duration - 1.1))
            if blowStart == start { blowStart = nil }
        }
    }

    /// Shows the bar for 4 seconds, unless another one replaces it first.
    private func show(_ new: Toast) {
        toast = new
        Task {
            try? await Task.sleep(for: .seconds(4))
            if toast == new { toast = nil }
        }
    }

    private func remove(_ entry: DrinkEntry) {
        withAnimation { store.delete(entry) }
        tookBack()
        show(Toast(entry: entry, removed: true))
    }

    private func tookBack() {
        ungulps += 1
        Sound.ungulp.play()
    }

    private func undo(_ toast: Toast) {
        self.toast = nil
        withAnimation {
            if toast.removed {
                // Puts the same drink back, with the same id and time.
                store.insertIfMissing(toast.entry)
            } else {
                store.delete(toast.entry)
                tookBack()
            }
        }
    }
}

/// A ring that grows and fades from the whale when it's tapped.
private struct Ripple: View {
    let trigger: Int
    let delay: Double
    let lineWidth: CGFloat

    private struct Value { var scale = 0.55; var opacity = 0.0 }

    var body: some View {
        Circle()
            .strokeBorder(Theme.bubbleEdge, lineWidth: lineWidth)
            .frame(width: 160, height: 160)
            .keyframeAnimator(initialValue: Value(), trigger: trigger) { content, v in
                content.scaleEffect(v.scale).opacity(v.opacity)
            } keyframes: { _ in
                KeyframeTrack(\.scale) {
                    MoveKeyframe(0.55)
                    LinearKeyframe(0.55, duration: delay)
                    CubicKeyframe(1.35, duration: 0.9)
                }
                KeyframeTrack(\.opacity) {
                    MoveKeyframe(0)
                    LinearKeyframe(0, duration: delay)
                    MoveKeyframe(0.8)
                    CubicKeyframe(0, duration: 0.9)
                }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// The whale's tap wiggle: width and height multipliers plus a rock, in degrees.
private struct Jiggle {
    var width: CGFloat = 1
    var height: CGFloat = 1
    var angle: Double = 0
}

/// Rings of water that keep flowing out from behind the whale while it faces you:
/// a new one every 0.45 s from `start` until `stop`, each spreading and fading over `ringLife`.
private struct FlowingRings: View {
    let start: Date
    /// When new rings stop appearing; `nil` while the whale still faces you.
    var stop: Date?

    static let ringLife: TimeInterval = 1.4
    private static let every: TimeInterval = 0.45
    private static let side: CGFloat = 320

    var body: some View {
        TimelineView(.animation) { ctx in
            let age = ctx.date.timeIntervalSince(start)
            let lastStart = min(age, stop.map { $0.timeIntervalSince(start) } ?? age)
            Canvas { gc, size in
                // The middle of the whale's body, which sits a little right of and below the frame's centre.
                let c = CGPoint(x: size.width / 2 + 8, y: size.height / 2 + 12)
                // Only rings young enough to still show.
                var k = max(0, ((age - Self.ringLife) / Self.every).rounded(.down))
                while k * Self.every <= lastStart {
                    let a = (age - k * Self.every) / Self.ringLife
                    if a >= 0, a < 1 {
                        let r = 64 + 86 * (1 - (1 - a) * (1 - a))
                        gc.stroke(Path(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: r * 2, height: r * 2)),
                                  with: .color(Theme.bubbleEdge.opacity(0.9 * (1 - a))),
                                  lineWidth: 3 * (1 - a) + 0.5)
                    }
                    k += 1
                }
            }
        }
        .frame(width: Self.side, height: Self.side)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// Seven little bubbles that rise out of the whale when a drink is logged.
private struct BubbleBurst: View {
    let trigger: Int

    /// x, y, diameter and delay, in the whale artwork's 240×196 space.
    private static let bubbles: [(CGFloat, CGFloat, CGFloat, Double)] = [
        (108, 128, 12, 0), (132, 142, 8, 0.08), (150, 122, 14, 0.16), (122, 150, 7, 0.22),
        (160, 140, 9, 0.3), (98, 144, 10, 0.36), (140, 116, 6, 0.44),
    ]

    private struct Value { var rise = 0.0; var scale = 0.5; var opacity = 0.0 }

    var body: some View {
        GeometryReader { geo in
            let k = geo.size.width / 240
            ForEach(Self.bubbles.indices, id: \.self) { i in
                let (x, y, d, delay) = Self.bubbles[i]
                Circle()
                    .fill(Theme.bubbleFill)
                    .strokeBorder(Theme.bubbleEdge, lineWidth: 2)
                    .frame(width: d * k, height: d * k)
                    .keyframeAnimator(initialValue: Value(), trigger: trigger) { content, v in
                        content.scaleEffect(v.scale).opacity(v.opacity).offset(y: -v.rise)
                    } keyframes: { _ in
                        KeyframeTrack(\.rise) {
                            MoveKeyframe(0)
                            LinearKeyframe(0, duration: delay)
                            CubicKeyframe(150, duration: 1.3)
                        }
                        KeyframeTrack(\.scale) {
                            MoveKeyframe(0.5)
                            LinearKeyframe(0.5, duration: delay)
                            CubicKeyframe(1.1, duration: 1.3)
                        }
                        KeyframeTrack(\.opacity) {
                            MoveKeyframe(0)
                            LinearKeyframe(0, duration: delay)
                            LinearKeyframe(0.95, duration: 0.2)
                            LinearKeyframe(0, duration: 1.1)
                        }
                    }
                    .position(x: (x + d / 2) * k, y: (y + d / 2) * k)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// No pressed dimming: the whale answers a tap with its own wiggle instead.
private struct WhaleTapStyle: PrimitiveButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.onTapGesture { configuration.trigger() }
    }
}

struct SquishStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Rounded white card used on History.
struct Card<Content: View>: View {
    let title: String
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(title)
                .font(.text(15, .semibold))
                .foregroundStyle(Theme.ink)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.surface, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

#Preview {
    MainTabs()
        .environment(WaterStore.shared)
        .environment(AppRouter.shared)
}
