import SwiftUI

struct PearlTideLaunch {
    let frame: CGRect
    let hydration: PearlTideHydration
}

struct PearlTidePresentation: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @State private var showsWater = false
    @State private var diveFinished = false
    @State private var stageReady = false
    @State private var heroFrame: CGRect = .zero

    let launch: PearlTideLaunch
    let isObscured: Bool
    let takeOver: () -> Void
    let close: () -> Void

    private var skipsFilm: Bool { reduceMotion || voiceOver || launch.frame.isEmpty }

    private var isReady: Bool { showsWater && (skipsFilm || (diveFinished && stageReady)) }

    var body: some View {
        ZStack {
            PearlTideView(hydration: launch.hydration, isReady: isReady, loadsScene: showsWater,
                          isObscured: isObscured, onHeroFrame: { heroFrame = $0 },
                          onStageReady: { stageReady = true }, close: close)
                .opacity(showsWater ? 1 : 0)
                .allowsHitTesting(isReady)
                .accessibilityHidden(!isReady)

            if !isReady && !skipsFilm {
                PearlTideDive(launch: launch, heroFrame: heroFrame, takeOver: takeOver) {
                    withAnimation(.easeInOut(duration: 0.18)) { showsWater = true }
                } finish: {
                    diveFinished = true
                }
                .ignoresSafeArea()
                .accessibilityHidden(true)
            }
        }
        .task(id: skipsFilm) {
            if skipsFilm {
                takeOver()
                withAnimation(.easeOut(duration: 0.18)) { showsWater = true }
            }
        }
    }
}

private struct PearlTideDive: View {
    private static let approachEnd = 0.71
    private static let turnEnd = 1.53
    private static let passEnd = 2.10
    private static let duration = 3.30

    @Environment(\.colorScheme) private var colorScheme
    @State private var elapsed = 0.0

    let launch: PearlTideLaunch
    let heroFrame: CGRect
    let takeOver: () -> Void
    let reveal: () -> Void
    let finish: () -> Void

    private struct Shot {
        let pose: GulpWhalePose
        let waterOpacity: Double
        let motion: Double
    }

    var body: some View {
        GeometryReader { geometry in
            let viewport = geometry.frame(in: .global)
            let shot = shot(at: elapsed, in: viewport)
            let sample = modelFrame(at: elapsed, in: viewport)
            ZStack {
                Canvas { context, size in
                    drawWater(in: context, size: size, shot: shot)
                }
                GulpWhaleScene(projection: sample.projection, pose: sample.pose, look: sample.look,
                               onModelReady: {
                    takeOver()
                    Sound.bubbleSplit.play()
                }, playback: .init(duration: Self.duration, sample: { time in
                    modelFrame(at: time, in: viewport)
                }, didDraw: didDraw))
                .frame(width: geometry.size.width, height: geometry.size.height)
                Canvas { context, size in
                    drawWake(in: context, size: size, shot: shot, elapsed: elapsed)
                }
            }
            .allowsHitTesting(false)
        }
    }

    private func modelFrame(at time: TimeInterval, in viewport: CGRect) -> GulpWhaleFrame {
        let pose = shot(at: time, in: viewport).pose
        // Adjust the lens as Gulp goes past so the camera stays outside his body.
        let focal = max(720, Float(pose.width) * 0.62)
        let look = GulpWhaleLook(fill: launch.hydration.fill, overfull: launch.hydration.overfull,
                                 gulping: false, colorScheme: colorScheme)
        return GulpWhaleFrame(projection: GulpWhaleProjection(size: viewport.size, focalLength: focal),
                             pose: pose, look: look)
    }

    private func didDraw(_ time: TimeInterval) {
        guard time > elapsed else { return }
        let revealAt = Self.passEnd - 0.12
        if elapsed < revealAt, time >= revealAt { reveal() }
        elapsed = time
        if time >= Self.duration { finish() }
    }

    private func shot(at time: Double, in viewport: CGRect) -> Shot {
        let width = viewport.width
        let height = viewport.height
        let start = CGPoint(x: launch.frame.midX - viewport.minX, y: launch.frame.midY - viewport.minY)
        let middle = CGPoint(x: width / 2, y: height / 2)
        let nearWidth = max(launch.frame.width, width * 0.85)
        let profileWidth = width * 1.20
        let closeWidth = max(width * 3.3, height * 2.50)
        let approach = CGPoint(x: start.x, y: start.y + height * 0.027)
        let profile = CGPoint(x: width * 0.455, y: height * 0.53)
        let phase = time * 8
        let side = Double.pi / 2

        if time < Self.approachEnd {
            let t = smooth(time / Self.approachEnd)
            return Shot(pose: GulpWhalePose(center: between(start, approach, t),
                                           width: mix(launch.frame.width, nearWidth, t),
                                           pitch: -0.07 * t, stroke: phase, effort: t),
                        waterOpacity: smooth(min(1, t * 1.25)), motion: t * 0.75)
        }

        if time < Self.turnEnd {
            let t = smooth((time - Self.approachEnd) / (Self.turnEnd - Self.approachEnd))
            return Shot(pose: GulpWhalePose(center: between(approach, profile, t),
                                           width: mix(nearWidth, profileWidth, t),
                                           yaw: side * t, pitch: mix(-0.07, 0, t),
                                           roll: -0.19 * sin(t * .pi), stroke: phase, effort: 1),
                        waterOpacity: 1, motion: mix(0.75, 1, t))
        }

        if time < Self.passEnd {
            let t = smooth((time - Self.turnEnd) / (Self.passEnd - Self.turnEnd))
            return Shot(pose: GulpWhalePose(center: between(profile, middle, t),
                                           width: mix(profileWidth, closeWidth, t), yaw: side,
                                           stroke: phase, effort: 1),
                        waterOpacity: 1, motion: 1)
        }

        let t = (time - Self.passEnd) / (Self.duration - Self.passEnd)
        let settle = smooth(t)
        let turn = smooth(max(0, min(1, (t - 0.18) / 0.68)))
        let destination = heroFrame.isEmpty
            ? CGPoint(x: middle.x, y: height * 0.67)
            : CGPoint(x: heroFrame.midX - viewport.minX, y: heroFrame.midY - viewport.minY)
        let targetWidth = heroFrame.isEmpty ? width * 0.37 : heroFrame.width
        let returnWidth = t < 0.37
            ? mix(closeWidth, nearWidth, smooth(t / 0.37))
            : mix(nearWidth, targetWidth, smooth((t - 0.37) / 0.63))
        return Shot(pose: GulpWhalePose(center: between(middle, destination, settle),
                                       width: returnWidth, yaw: side * (1 - turn),
                                       roll: 0.15 * sin(turn * .pi), stroke: phase, effort: 1 - settle),
                    waterOpacity: 1 - smooth(min(1, t / 0.40)), motion: 1 - settle)
    }

    private func drawWater(in context: GraphicsContext, size: CGSize, shot: Shot) {
        var water = context
        water.opacity = shot.waterOpacity
        let rect = Path(CGRect(origin: .zero, size: size))
        water.fill(rect, with: .linearGradient(
            Gradient(colors: [Color(hex: 0x176681), Color(hex: 0x082F4D), Color(hex: 0x041B35)]),
            startPoint: .zero, endPoint: CGPoint(x: size.width * 0.55, y: size.height)))
        water.fill(rect, with: .radialGradient(
            Gradient(colors: [Color(hex: 0x8EF1FC, opacity: 0.24), .clear]),
            center: CGPoint(x: size.width * 0.38, y: size.height * 0.13),
            startRadius: 0, endRadius: size.height * 0.53))
    }

    private func drawWake(in context: GraphicsContext, size: CGSize, shot: Shot, elapsed: TimeInterval) {
        guard shot.motion > 0.02 else { return }
        let tint = Color(hex: 0xC4F9FF)
        let span = max(size.width, size.height)
        for index in 0..<26 {
            let seed = Double(index)
            let speed = 0.45 + Double(index % 5) * 0.14
            let phase = (seed * 0.369 + elapsed * speed).truncatingRemainder(dividingBy: 1)
            let alpha = sin(phase * .pi) * shot.motion * (index.isMultiple(of: 4) ? 0.43 : 0.19)
            let angle = seed * 2.39996
            let radius = span * (0.11 + phase * phase * 0.68)
            let forward = CGPoint(x: shot.pose.center.x + cos(angle) * radius,
                                  y: shot.pose.center.y + sin(angle) * radius)
            let y = size.height * Double((index * 53 + 5) % 103) / 103
            let across = CGPoint(x: size.width * (1.25 - phase * 1.5), y: y)
            let sideFlow = abs(sin(shot.pose.yaw))
            let start = between(forward, across, sideFlow)
            let end = CGPoint(x: start.x + mix(cos(angle) * phase * 42, 26 + 65 * phase, sideFlow),
                              y: start.y + mix(sin(angle) * phase * 42, -11 - seed / 3, sideFlow))
            if index.isMultiple(of: 4) {
                let radius = 3 + phase * 10
                let bubble = Path(ellipseIn: CGRect(x: start.x, y: start.y, width: radius * 2, height: radius * 2))
                context.fill(bubble, with: .color(tint.opacity(alpha * 0.3)))
                context.stroke(bubble, with: .color(tint.opacity(alpha)), lineWidth: 1.2)
            } else {
                var streak = Path()
                streak.move(to: start)
                streak.addLine(to: end)
                context.stroke(streak, with: .linearGradient(Gradient(colors: [tint.opacity(alpha), .clear]),
                                                              startPoint: start, endPoint: end),
                               style: StrokeStyle(lineWidth: 1 + phase, lineCap: .round))
            }
        }
    }

    private func smooth(_ t: Double) -> Double { t * t * (3 - 2 * t) }

    private func mix(_ from: Double, _ to: Double, _ t: Double) -> Double {
        from + (to - from) * t
    }

    private func between(_ from: CGPoint, _ to: CGPoint, _ t: Double) -> CGPoint {
        CGPoint(x: mix(from.x, to.x, t), y: mix(from.y, to.y, t))
    }
}
