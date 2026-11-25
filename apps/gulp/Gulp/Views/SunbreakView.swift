import SwiftUI

struct SunbreakView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("sunbreakBest") private var best = 0
    @State private var run: SunbreakRun?
    @State private var paused = false
    @State private var edgeExit = SunbreakExit()
    @State private var catchFeedback = 0
    @State private var bumpFeedback = 0
    private let clock = ContinuousClock()

    let isObscured: Bool

    private let hud = Color(hex: 0x081C37, opacity: 0.76)
    private let mint = Color(hex: 0xACF9E9)
    private var running: Bool {
        run?.finished == false && !paused && !isObscured && scenePhase == .active
    }

    var body: some View {
        let state = run ?? SunbreakRun(startsAtNight: colorScheme == .dark)
        ZStack {
            GeometryReader { geometry in
                SunbreakStage(run: state, size: geometry.size)
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 18, coordinateSpace: .global).onEnded(handle))
            }
            .ignoresSafeArea()

            VStack {
                status(state)
                Spacer()
                if edgeExit.armedAt != nil {
                    Text("Swipe from the left edge again to exit")
                        .font(.text(15, .bold))
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                        .background(hud, in: Capsule())
                        .accessibilityAddTraits(.updatesFrequently)
                } else if voiceOver && !state.finished && !paused {
                    accessibleControls
                } else if !paused && state.elapsed < 2.8 {
                    Label("Swipe to steer, jump or dive", systemImage: "hand.draw")
                        .font(.text(14, .bold))
                        .padding(.horizontal, 15)
                        .padding(.vertical, 10)
                        .background(hud, in: Capsule())
                        .allowsHitTesting(false)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 8)
            .padding(.bottom, 19)
            .allowsHitTesting(!paused && !state.finished)

            if paused || state.finished {
                endPanel(state)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(hex: 0x102847).ignoresSafeArea())
        .foregroundStyle(.white)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .leading)
        .task { if run == nil { start() } }
        .task(id: running) { if running { await play() } }
        .task(id: edgeExit.armedAt) {
            guard let time = edgeExit.armedAt else { return }
            do { try await clock.sleep(until: time.advanced(by: SunbreakExit.interval)) } catch { return }
            if edgeExit.armedAt == time { edgeExit.clear() }
        }
        .onChange(of: run?.collected ?? 0) { previous, count in
            if count > previous {
                catchFeedback += 1
                Sound.bubblePop.play()
            }
        }
        .onChange(of: run?.bumps ?? 0) { previous, count in
            if count > previous {
                bumpFeedback += 1
                if voiceOver { AccessibilityNotification.Announcement("Bumped an obstacle").post() }
            }
        }
        .onChange(of: run?.nextHazard?.id) { _, _ in
            if voiceOver, let next = run?.nextHazard {
                AccessibilityNotification.Announcement(next.kind.instruction).post()
            }
        }
        .haptic(.impact(flexibility: .soft), trigger: catchFeedback)
        .haptic(.impact(flexibility: .rigid), trigger: bumpFeedback)
        .accessibilityAction(.escape) { dismiss() }
        .accessibilityIdentifier("sunbreak.run")
    }

    private func status(_ state: SunbreakRun) -> some View {
        let remaining = Int(ceil(SunbreakRun.duration - state.elapsed))
        let timer = "0:\(remaining.formatted(.number.precision(.integerLength(2))))"
        return ZStack {
            Text(timer)
                .font(.display(19, .heavy))
                .monospacedDigit()
                .padding(.horizontal, 13)
                .frame(height: 40)
                .background(hud, in: Capsule())
                .accessibilityLabel("\(remaining) seconds left")

            HStack {
                HStack(spacing: 5) {
                    Image("sunbreak-krill")
                        .resizable()
                        .scaledToFit()
                        .frame(width: 30, height: 24)
                        .accessibilityHidden(true)
                    Text("\(state.collected)")
                        .font(.display(21, .black))
                        .monospacedDigit()
                }
                .padding(.leading, 8)
                .padding(.trailing, 14)
                .frame(height: 42)
                .background(hud, in: Capsule())
                .accessibilityLabel("\(state.collected) krill collected")

                Spacer()

                Button {
                    edgeExit.clear()
                    paused = true
                } label: {
                    Image(systemName: "pause.fill")
                        .font(.system(size: 16, weight: .bold))
                        .frame(width: 46, height: 46)
                        .background(hud, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Pause Sunbreak Run")
            }
        }
        .accessibilityHidden(paused || state.finished)
    }

    private var accessibleControls: some View {
        HStack(spacing: 8) {
            control("Left", icon: "chevron.left") { run?.steer(-1) }
            control("Jump", icon: "arrow.up") { run?.perform(.jump) }
            control("Dive", icon: "arrow.down") { run?.perform(.dive) }
            control("Right", icon: "chevron.right") { run?.steer(1) }
        }
        .disabled(!running)
    }

    private func control(_ name: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .heavy))
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(hud, in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
    }

    private func endPanel(_ state: SunbreakRun) -> some View {
        VStack(spacing: 12) {
            Text(state.finished ? "Run complete" : "Paused")
                .font(.display(32, .black))
                .accessibilityAddTraits(.isHeader)
            if state.finished {
                Text("\(state.collected) krill  ·  Best \(best)")
                    .font(.text(16, .semibold))
                if state.bumps > 0 {
                    Text("\(state.bumps) \(state.bumps == 1 ? "bump" : "bumps")")
                        .font(.text(14, .medium))
                        .foregroundStyle(mint)
                }
            }
            Button(state.finished ? "Run again" : "Resume") {
                if state.finished { start() } else { paused = false }
            }
            .font(.display(17, .black))
            .foregroundStyle(hud)
            .frame(maxWidth: .infinity, minHeight: 48)
            .background(mint, in: Capsule())
            .buttonStyle(.plain)
            Button("Back to Today") { dismiss() }
                .font(.text(15, .bold))
                .frame(minHeight: 44)
                .buttonStyle(.plain)
        }
        .multilineTextAlignment(.center)
        .padding(22)
        .frame(maxWidth: 304)
        .background(hud, in: RoundedRectangle(cornerRadius: 25))
        .overlay { RoundedRectangle(cornerRadius: 25).strokeBorder(.white.opacity(0.15)) }
        .padding(20)
        .accessibilityElement(children: .contain)
    }

    private func handle(_ drag: DragGesture.Value) {
        guard let swipe = SunbreakSwipe(startX: drag.startLocation.x, dx: drag.translation.width,
                                       dy: drag.translation.height) else { return }
        if swipe == .edgeExit {
            if edgeExit.swipe(at: clock.now) { dismiss() }
            return
        }
        edgeExit.clear()
        guard running else { return }
        switch swipe {
        case .steer(let direction): run?.steer(direction)
        case .move(let move): run?.perform(move)
        case .edgeExit: break
        }
    }

    private func start() {
        paused = false
        edgeExit.clear()
        run = SunbreakRun(startsAtNight: colorScheme == .dark)
    }

    private func play() async {
        var previous = clock.now
        while running && !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(25)) } catch { return }
            guard running, !Task.isCancelled else { return }
            let now = clock.now
            let delta = previous.duration(to: now).components
            previous = now
            run?.advance(by: Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
            if let run, run.finished { best = max(best, run.collected) }
        }
    }
}
