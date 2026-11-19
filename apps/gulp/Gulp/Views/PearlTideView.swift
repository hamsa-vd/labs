import SwiftUI

struct PearlTideView: View {
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("pearlTideBest") private var best = 0
    @State private var round: PearlTideRound?
    @State private var newBest = false
    @State private var catchFeedback = 0
    @AccessibilityFocusState private var resultsFocused: Bool

    let hydration: PearlTideHydration
    let isReady: Bool
    let loadsScene: Bool
    let isObscured: Bool
    let onHeroFrame: (CGRect) -> Void
    let onStageReady: () -> Void
    let close: () -> Void

    private let ink = Color(hex: 0xE8FAFF)
    private let muted = Color(hex: 0xACD6E1)
    private let mint = Color(hex: 0xA3F2F6)
    private let gold = Color(hex: 0xFFD68D)
    private let dark = Color(hex: 0x082537)
    private var mode: PearlTideRound.Mode { round?.mode ?? (voiceOver ? .practice : .timed) }
    private var playing: Bool { round?.finished == false }
    private var isPaused: Bool { !isReady || isObscured || scenePhase != .active }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                VStack(spacing: 0) {
                    toolbar
                    scoreBoard
                        .padding(.top, 14)
                    currentBanner
                        .padding(.top, 9)

                    PearlTideStage(hydration: hydration, round: round, heroHidden: !isReady, loadsScene: loadsScene,
                                   canSteer: playing && !isPaused, steer: steer, onHeroFrame: onHeroFrame,
                                   onStageReady: onStageReady)
                        .frame(height: min(450, max(220, geometry.size.height * 0.52)))

                    if let round, round.finished {
                        results(round)
                    } else {
                        controls
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 12)
                .padding(.horizontal, 24)
                .frame(maxWidth: 510)
                .frame(maxWidth: .infinity, minHeight: geometry.size.height)
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize)
        }
        .background { backdrop.ignoresSafeArea() }
        .foregroundStyle(ink)
        .task { if round == nil { start(mode) } }
        .task(id: playing && !isPaused) {
            if playing && !isPaused { await runClock() }
        }
        .onChange(of: round?.caught ?? 0) { previous, caught in
            if caught > previous {
                catchFeedback += 1
                Sound.bubblePop.play()
            }
        }
        .haptic(.impact(flexibility: .soft), trigger: catchFeedback)
        .accessibilityAction(.escape) { close() }
    }

    private var toolbar: some View {
        HStack(spacing: 8) {
            Button(action: close) {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .frame(width: 46, height: 46)
                    .background(.white.opacity(0.085), in: Circle())
                    .overlay(Circle().strokeBorder(.white.opacity(0.17)))
            }
            .buttonStyle(SquishStyle())
            .accessibilityLabel("Close Pearl Tide")

            Text("Pearl Tide")
                .font(.display(30, .black))
                .tracking(-0.8)
                .lineLimit(1)
                .minimumScaleFactor(0.68)
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            Button(mode == .timed ? "Untimed" : "Timed") {
                start(mode == .timed ? .practice : .timed)
            }
            .buttonStyle(SquishStyle())
            .font(.display(14, .heavy))
            .foregroundStyle(mint)
            .padding(.horizontal, 10)
            .frame(minWidth: 70, minHeight: 44)
            .background(.white.opacity(0.075), in: Capsule())
            .overlay(Capsule().strokeBorder(.white.opacity(0.15)))
            .accessibilityHint("Starts a new dive")
        }
    }

    private var currentBanner: some View {
        let practicing = mode == .practice
        let tint = practicing || hydration.range == .within ? mint : gold
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 7) {
                Label(practicing ? "Untimed swim" : hydration.range.current, systemImage: "water.waves")
                    .foregroundStyle(tint)
                Text("·").accessibilityHidden(true)
                Text(hydration.range.status).foregroundStyle(muted)
            }
            .fixedSize()
            VStack(spacing: 3) {
                Label(practicing ? "Untimed swim" : hydration.range.current, systemImage: "water.waves")
                    .foregroundStyle(tint)
                Text(hydration.range.status).foregroundStyle(muted)
            }
        }
        .font(.text(13, .semibold))
        .accessibilityElement(children: .combine)
    }

    private var scoreBoard: some View {
        let caught = round?.caught ?? 0
        let remaining = max(0, PearlTideRound.duration - (round?.elapsed ?? 0))
        let seconds = Int(remaining.rounded(.up))
        let timed = mode == .timed
        return VStack(spacing: 11) {
            HStack(alignment: .top) {
                stat("Score", value: "\(round?.score ?? 0)", color: ink)
                Spacer()
                stat("In a row", value: "\(round?.streak ?? 0)", color: mint)
                Spacer()
                if timed {
                    stat("Seconds", value: "\(seconds)", color: seconds <= 5 ? gold : ink)
                } else {
                    stat("Caught", value: "\(caught)/\(PearlTideRound.practiceCount)", color: ink)
                }
            }
            ProgressView(value: timed ? remaining / PearlTideRound.duration
                                     : Double(caught) / Double(PearlTideRound.practiceCount))
                .tint(timed && seconds <= 5 ? gold : mint)
                .accessibilityHidden(true)
        }
        .padding(15)
        .background(.white.opacity(0.065), in: RoundedRectangle(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(.white.opacity(0.14)))
    }

    private func stat(_ label: String, value: String, color: Color) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(value)
                .font(.display(30, .black))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.65)
                .foregroundStyle(color)
            Text(label)
                .font(.text(12, .semibold))
                .foregroundStyle(muted)
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("\(label), \(value)")
    }

    private var controls: some View {
        VStack(spacing: 9) {
            HStack(spacing: 8) {
                ForEach(PearlTideRound.Lane.allCases, id: \.self) { lane in
                    laneButton(lane)
                }
            }
            Text("Tap a lane to swim Gulp into pearls.")
                .font(.text(14, .semibold))
            Text("Gold +3  ·  Three in a row +2")
                .font(.text(12, .medium))
                .foregroundStyle(gold)
        }
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .disabled(!playing || isPaused)
    }

    private func laneButton(_ lane: PearlTideRound.Lane) -> some View {
        let active = lane == (round?.selectedLane ?? .center)
        let pearlAhead = round?.pearls.contains(where: { $0.lane == lane }) == true
        let symbol = switch lane {
        case .left: "chevron.left"
        case .center: "circle.circle"
        case .right: "chevron.right"
        }
        return Button { steer(lane) } label: {
            Label(lane.title, systemImage: symbol)
                .font(.display(15, .black))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, minHeight: 48)
                .foregroundStyle(active ? dark : mint)
                .background(active ? mint : mint.opacity(0.085), in: RoundedRectangle(cornerRadius: 14))
                .overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(mint.opacity(0.26)))
        }
        .buttonStyle(SquishStyle())
        .accessibilityLabel("Swim \(lane.title.lowercased())")
        .accessibilityValue(pearlAhead ? "Pearl ahead" : "")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func results(_ round: PearlTideRound) -> some View {
        let points = round.score == 1 ? "1 point" : "\(round.score) points"
        let pearls = round.caught == 1 ? "1 pearl" : "\(round.caught) pearls"
        return VStack(spacing: 9) {
            Text(newBest ? "New personal best!" : "Nice dive!")
                .font(.display(27, .black))
                .foregroundStyle(newBest ? gold : ink)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($resultsFocused)
            Text("\(points) · \(pearls)")
                .font(.text(15, .semibold))
                .foregroundStyle(muted)
            if round.mode == .timed {
                Label("Best \(best)", systemImage: "trophy")
                    .font(.display(14, .heavy))
                    .foregroundStyle(gold)
            }
            primaryButton("Dive again", icon: "arrow.clockwise") { start(round.mode) }
                .padding(.top, 4)
            Button("Back to Today", action: close)
                .buttonStyle(.plain)
                .font(.display(16, .bold))
                .foregroundStyle(mint)
                .frame(minHeight: 44)
        }
        .multilineTextAlignment(.center)
        .onAppear { resultsFocused = true }
    }

    private func primaryButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon)
                .font(.display(18, .black))
                .multilineTextAlignment(.center)
                .padding(.horizontal, 18)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, minHeight: 54)
                .foregroundStyle(dark)
                .background(mint, in: RoundedRectangle(cornerRadius: 17))
        }
        .buttonStyle(SquishStyle())
    }

    private var backdrop: some View {
        ZStack {
            LinearGradient(colors: [Color(hex: 0x124C62), Color(hex: 0x0B314B), Color(hex: 0x07192F)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(hex: 0x5CD5DC, opacity: 0.38), .clear],
                           center: .init(x: 0.48, y: 0), startRadius: 12, endRadius: 390)
            Canvas { context, size in
                for index in 0..<6 {
                    let start = size.width * (0.18 + Double(index) * 0.115)
                    let end = size.width * (-0.31 + Double(index) * 0.30)
                    let height = size.height * (0.38 + Double(index % 3) * 0.12)
                    var ray = Path()
                    ray.move(to: CGPoint(x: start, y: 0))
                    ray.addLine(to: CGPoint(x: start + size.width * 0.032, y: 0))
                    ray.addLine(to: CGPoint(x: end + size.width * 0.19, y: height))
                    ray.addLine(to: CGPoint(x: end, y: height))
                    ray.closeSubpath()
                    context.fill(ray, with: .linearGradient(
                        Gradient(colors: [mint.opacity(0.12), .clear]), startPoint: .zero,
                        endPoint: CGPoint(x: 0, y: height)))
                }
            }
        }
        .accessibilityHidden(true)
    }

    private func start(_ mode: PearlTideRound.Mode) {
        newBest = false
        round = PearlTideRound(mode: mode, hydration: hydration)
    }

    private func steer(_ lane: PearlTideRound.Lane) {
        guard !isPaused, playing else { return }
        round?.steer(to: lane)
    }

    private func runClock() async {
        let clock = ContinuousClock()
        var previous = clock.now
        while playing && !isPaused && !Task.isCancelled {
            do { try await Task.sleep(for: .milliseconds(33)) } catch { return }
            guard !Task.isCancelled, !isPaused else { return }
            let now = clock.now
            let delta = previous.duration(to: now).components
            previous = now
            round?.advance(by: Double(delta.seconds) + Double(delta.attoseconds) / 1e18)
            if let round, round.finished { finish(round) }
        }
    }

    private func finish(_ round: PearlTideRound) {
        if round.mode == .timed && round.score > best {
            best = round.score
            newBest = true
        }
    }
}
