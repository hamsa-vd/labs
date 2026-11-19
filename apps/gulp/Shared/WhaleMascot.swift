import SwiftUI

/// Gulp — a little whale that fills with water as you drink.
///
/// Drawn from the redesign's 240×196 artwork. `size` is the width; the height follows the artwork.
struct WhaleMascot: View, Animatable {
    var progress: Double
    var size: CGFloat = 230
    var animated = true
    /// Mouth open with a "gulp!" — right after a drink is logged.
    var gulping = false
    /// Big smile, as when the goal is reached. Used for the tap-to-say-hi wiggle.
    var excited = false
    /// Had more than the healthy range: squeezed-shut eyes, green cheeks, a wobbly mouth
    /// and a bead of sweat.
    var overfull = false
    /// How far it has turned to face you, in degrees: 0 is side-on, 180 is facing front.
    /// Past 90 the front view is drawn, so the swap happens while it's edge-on.
    var turn: Double = 0

    static let aspect: CGFloat = 196.0 / 240.0

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, turn) }
        set { progress = newValue.first; turn = newValue.second }
    }

    enum Mood {
        case parched, thirsty, okay, happy, ecstatic, overfull

        var line: String {
            switch self {
            case .parched: "I'm drying out over here…"
            case .thirsty: "A few more sips, please!"
            case .okay: "Halfway there. Keep flowing!"
            case .happy: "So close! I can feel the splash."
            case .ecstatic: "Fully hydrated. You're amazing!"
            case .overfull: "Too much! I'm sloshing over here."
            }
        }
    }

    static func mood(for progress: Double, overLimit: Bool = false) -> Mood {
        if overLimit { return .overfull }
        return switch progress {
        case ..<0.15: .parched
        case ..<0.45: .thirsty
        case ..<0.75: .okay
        case ..<1: .happy
        default: .ecstatic
        }
    }

    var body: some View {
        let live = animated && !reduceMotion
        let front = turn > 90
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { ctx in
            let t = live ? ctx.date.timeIntervalSinceReferenceDate : 0
            Canvas { gc, sz in
                draw(in: &gc, size: sz, time: t, live: live, front: front)
            }
        }
        .frame(width: size, height: size * Self.aspect)
        .rotation3DEffect(.degrees(front ? turn - 180 : turn), axis: (x: 0, y: 1, z: 0), perspective: 0.4)
        .accessibilityElement()
        .accessibilityLabel(overfull ? "Gulp the whale, too full"
                            : "Gulp the whale, \(Int(min(max(progress, 0), 1) * 100)) percent full")
    }

    // MARK: Drawing (in the artwork's 240×196 units)

    private func draw(in gc: inout GraphicsContext, size sz: CGSize, time t: Double, live: Bool, front: Bool) {
        let pct = min(max(progress, 0), 1)
        let full = pct >= 1
        gc.scaleBy(x: sz.width / 240, y: sz.height / 196)
        // Slow bob: 0 → −6 → 0 every 4 s.
        if live { gc.translateBy(x: 0, y: -3 + 3 * cos(t * .pi / 2)) }

        if full {
            // The blowhole is on top of the head: off-centre side-on, in the middle from the front.
            let x: CGFloat = front ? 128 : 150
            let spout = StrokeStyle(lineWidth: 6, lineCap: .round)
            var jet = Path()
            jet.move(to: pt(x, 40)); jet.addCurve(to: pt(x - 24, 14), control1: pt(x, 26), control2: pt(x - 10, 16))
            jet.move(to: pt(x, 40)); jet.addCurve(to: pt(x + 24, 14), control1: pt(x, 26), control2: pt(x + 10, 16))
            jet.move(to: pt(x, 40)); jet.addLine(to: pt(x, 12))
            gc.stroke(jet, with: .color(Theme.waterTop), style: spout)
            for c in [pt(x - 28, 12), pt(x + 28, 12), pt(x, 5)] {
                gc.fill(Path(ellipseIn: CGRect(x: c.x - 5, y: c.y - 5, width: 10, height: 10)), with: .color(Theme.waterTop))
            }
        }

        let body = front ? Self.frontBody : Self.body
        gc.fill(front ? Self.frontFins : Self.tail, with: .color(Theme.whaleTail))
        gc.fill(body, with: .color(Theme.whaleEmpty))

        // Water: a wave that sways sideways, its level rising with progress.
        var water = gc
        water.clip(to: body)
        let level = 182 - 142 * pct
        let sway = live ? (t / 4).truncatingRemainder(dividingBy: 1) * 120 : 0
        var wave = Path()
        let x0 = -120 - sway
        wave.move(to: pt(x0, level))
        var x = x0
        var up = true
        while x < 360 {
            wave.addQuadCurve(to: pt(x + 60, level), control: pt(x + 30, level + (up ? -7 : 7)))
            x += 60
            up.toggle()
        }
        wave.addLine(to: pt(x, 220))
        wave.addLine(to: pt(x0, 220))
        wave.closeSubpath()
        water.fill(wave, with: .linearGradient(Gradient(colors: [Theme.waterTop, Theme.waterBottom]),
                                               startPoint: pt(0, min(level - 7, 140)), endPoint: pt(0, 182)))

        gc.stroke(body, with: .color(Theme.whaleStroke), lineWidth: 3)
        if !front { gc.fill(Self.fin, with: .color(Theme.whaleTail)) }

        var shine = Path()
        if front {
            shine.move(to: pt(72, 80))
            shine.addQuadCurve(to: pt(108, 54), control: pt(82, 60))
        } else {
            shine.move(to: pt(96, 62))
            shine.addQuadCurve(to: pt(144, 51), control: pt(118, 50))
        }
        gc.stroke(shine, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 6, lineCap: .round))

        // Face
        let blinking = live && t.truncatingRemainder(dividingBy: 4.2) < 0.12
        if front {
            drawFrontFace(in: &gc, blinking: blinking, full: full)
            return
        }
        if overfull {
            squint(in: &gc, x: 166, pointing: 1)
            sweat(in: &gc, at: pt(152, 74), time: t)
        } else if blinking {
            gc.fill(Path(roundedRect: CGRect(x: 164, y: 101, width: 16, height: 3), cornerRadius: 1.5), with: .color(Theme.deep))
        } else {
            gc.fill(Path(ellipseIn: CGRect(x: 164, y: 94, width: 16, height: 16)), with: .color(Theme.deep))
            gc.fill(Path(ellipseIn: CGRect(x: 171.9, y: 96.4, width: 5.2, height: 5.2)), with: .color(.white))
        }
        gc.fill(Path(ellipseIn: CGRect(x: 170, y: 118, width: 20, height: 12)), with: .color(cheek))

        if gulping {
            gc.fill(Path(ellipseIn: CGRect(x: 196, y: 123, width: 16, height: 20)), with: .color(Theme.deep))
            gc.draw(Text("gulp!").font(.display(20, .black)).foregroundStyle(Theme.primary),
                    at: pt(182, 74), anchor: .bottomLeading)
        } else {
            var mouth = Path()
            if overfull {
                mouth = wobble(from: 188, to: 214, y: 131)
            } else if full || excited {
                mouth.move(to: pt(188, 128)); mouth.addQuadCurve(to: pt(213, 126), control: pt(200, 144))
            } else {
                mouth.move(to: pt(190, 132)); mouth.addQuadCurve(to: pt(212, 129), control: pt(201, 139))
            }
            gc.stroke(mouth, with: .color(Theme.deep), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
    }

    /// Two eyes, a blush on each cheek and a smile in the middle.
    private func drawFrontFace(in gc: inout GraphicsContext, blinking: Bool, full: Bool) {
        for (x, pointing) in [(CGFloat(92), CGFloat(1)), (148, -1)] {
            if overfull {
                squint(in: &gc, x: pointing > 0 ? x + 2 : x, pointing: pointing)
            } else if blinking {
                gc.fill(Path(roundedRect: CGRect(x: x, y: 101, width: 16, height: 3), cornerRadius: 1.5), with: .color(Theme.deep))
            } else {
                gc.fill(Path(ellipseIn: CGRect(x: x, y: 94, width: 16, height: 16)), with: .color(Theme.deep))
                gc.fill(Path(ellipseIn: CGRect(x: x + 7.9, y: 96.4, width: 5.2, height: 5.2)), with: .color(.white))
            }
        }
        for x in [CGFloat(74), 162] {
            gc.fill(Path(ellipseIn: CGRect(x: x, y: 116, width: 20, height: 12)), with: .color(cheek))
        }
        if overfull { sweat(in: &gc, at: pt(176, 70), time: 0) }
        if gulping {
            gc.fill(Path(ellipseIn: CGRect(x: 120, y: 121, width: 16, height: 20)), with: .color(Theme.deep))
            gc.draw(Text("gulp!").font(.display(20, .black)).foregroundStyle(Theme.primary),
                    at: pt(150, 74), anchor: .bottomLeading)
        } else {
            var mouth = Path()
            if overfull {
                mouth = wobble(from: 114, to: 142, y: 130)
            } else if full || excited {
                mouth.move(to: pt(112, 124)); mouth.addQuadCurve(to: pt(144, 124), control: pt(128, 144))
            } else {
                mouth.move(to: pt(116, 128)); mouth.addQuadCurve(to: pt(140, 128), control: pt(128, 138))
            }
            gc.stroke(mouth, with: .color(Theme.deep), style: StrokeStyle(lineWidth: 5, lineCap: .round))
        }
    }

    private var cheek: Color { overfull ? Theme.queasy.opacity(0.75) : Theme.blush.opacity(0.55) }

    /// An eye squeezed shut, ">" (pointing 1) or "<" (pointing −1), 16 wide like an open eye.
    private func squint(in gc: inout GraphicsContext, x: CGFloat, pointing: CGFloat) {
        let tip = pointing > 0 ? x + 14 : x
        let back = pointing > 0 ? x : x + 14
        var eye = Path()
        eye.move(to: pt(back, 95)); eye.addLine(to: pt(tip, 102)); eye.addLine(to: pt(back, 109))
        gc.stroke(eye, with: .color(Theme.deep), style: StrokeStyle(lineWidth: 4.5, lineCap: .round, lineJoin: .round))
    }

    /// A queasy, wobbly mouth.
    private func wobble(from x0: CGFloat, to x1: CGFloat, y: CGFloat) -> Path {
        var p = Path()
        p.move(to: pt(x0, y))
        let step = (x1 - x0) / 4
        for i in 0..<4 {
            let x = x0 + step * CGFloat(i)
            p.addQuadCurve(to: pt(x + step, y), control: pt(x + step / 2, y + (i % 2 == 0 ? -6 : 6)))
        }
        return p
    }

    /// A bead of sweat on its head, sliding down a little now and then.
    private func sweat(in gc: inout GraphicsContext, at c: CGPoint, time t: Double) {
        let slide = 4 * (t / 2.4).truncatingRemainder(dividingBy: 1)
        let r = CGRect(x: c.x - 5, y: c.y - 8 + slide, width: 10, height: 15)
        let drop = DropShape().path(in: r)
        gc.fill(drop, with: .color(Color(hex: 0xD6EBFF)))
        gc.stroke(drop, with: .color(Theme.whaleStroke), lineWidth: 2)
    }

    private func pt(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: x, y: y) }

    /// The body seen from the front: rounder, centred, the same height as the side view
    /// (40–182), so the water sits at the same level either way.
    static let frontBody: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 128, y: 40))
        p.addCurve(to: CGPoint(x: 210, y: 116), control1: CGPoint(x: 180, y: 40), control2: CGPoint(x: 210, y: 72))
        p.addCurve(to: CGPoint(x: 128, y: 182), control1: CGPoint(x: 210, y: 160), control2: CGPoint(x: 176, y: 182))
        p.addCurve(to: CGPoint(x: 46, y: 116), control1: CGPoint(x: 80, y: 182), control2: CGPoint(x: 46, y: 160))
        p.addCurve(to: CGPoint(x: 128, y: 40), control1: CGPoint(x: 46, y: 72), control2: CGPoint(x: 76, y: 40))
        p.closeSubpath()
        return p
    }()

    /// A flipper poking out on each side, low down (drawn behind the body).
    static let frontFins: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 56, y: 138))
        p.addCurve(to: CGPoint(x: 22, y: 162), control1: CGPoint(x: 42, y: 144), control2: CGPoint(x: 28, y: 152))
        p.addCurve(to: CGPoint(x: 62, y: 160), control1: CGPoint(x: 34, y: 170), control2: CGPoint(x: 52, y: 168))
        p.closeSubpath()
        p.move(to: CGPoint(x: 200, y: 138))
        p.addCurve(to: CGPoint(x: 234, y: 162), control1: CGPoint(x: 214, y: 144), control2: CGPoint(x: 228, y: 152))
        p.addCurve(to: CGPoint(x: 194, y: 160), control1: CGPoint(x: 222, y: 170), control2: CGPoint(x: 204, y: 168))
        p.closeSubpath()
        return p
    }()

    static let body: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 40, y: 120))
        p.addCurve(to: CGPoint(x: 140, y: 40), control1: CGPoint(x: 40, y: 70), control2: CGPoint(x: 90, y: 40))
        p.addCurve(to: CGPoint(x: 216, y: 115), control1: CGPoint(x: 190, y: 40), control2: CGPoint(x: 216, y: 75))
        p.addCurve(to: CGPoint(x: 128, y: 182), control1: CGPoint(x: 216, y: 160), control2: CGPoint(x: 180, y: 182))
        p.addCurve(to: CGPoint(x: 40, y: 120), control1: CGPoint(x: 78, y: 182), control2: CGPoint(x: 40, y: 165))
        p.closeSubpath()
        return p
    }()

    static let tail: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 52, y: 126))
        p.addCurve(to: CGPoint(x: 30, y: 80), control1: CGPoint(x: 38, y: 112), control2: CGPoint(x: 30, y: 96))
        p.addCurve(to: CGPoint(x: 8, y: 58), control1: CGPoint(x: 20, y: 78), control2: CGPoint(x: 12, y: 70))
        p.addCurve(to: CGPoint(x: 34, y: 67), control1: CGPoint(x: 20, y: 56), control2: CGPoint(x: 30, y: 60))
        p.addCurve(to: CGPoint(x: 53, y: 48), control1: CGPoint(x: 36, y: 57), control2: CGPoint(x: 42, y: 51))
        p.addCurve(to: CGPoint(x: 41, y: 80), control1: CGPoint(x: 51, y: 61), control2: CGPoint(x: 45, y: 71))
        p.addCurve(to: CGPoint(x: 64, y: 118), control1: CGPoint(x: 43, y: 96), control2: CGPoint(x: 51, y: 108))
        p.closeSubpath()
        return p
    }()

    static let fin: Path = {
        var p = Path()
        p.move(to: CGPoint(x: 118, y: 150))
        p.addCurve(to: CGPoint(x: 88, y: 172), control1: CGPoint(x: 108, y: 166), control2: CGPoint(x: 98, y: 174))
        p.addCurve(to: CGPoint(x: 118, y: 150), control1: CGPoint(x: 94, y: 160), control2: CGPoint(x: 104, y: 152))
        p.closeSubpath()
        return p
    }()
}

#Preview("Levels") {
    ScrollView {
        VStack(spacing: 30) {
            ForEach([0.0, 0.3, 0.6, 1.0], id: \.self) { p in
                WhaleMascot(progress: p, size: 200)
            }
            WhaleMascot(progress: 0.5, size: 200, gulping: true)
            WhaleMascot(progress: 0.5, size: 200, turn: 180)
            WhaleMascot(progress: 1, size: 200, overfull: true)
            WhaleMascot(progress: 1, size: 200, overfull: true, turn: 180)
        }
        .padding()
    }
    .background(BubbleBackground())
}
