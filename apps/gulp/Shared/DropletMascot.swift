import SwiftUI

/// Gulp — a water-drop character that fills up and gets happier as you drink.
struct DropletMascot: View {
    var progress: Double
    var size: CGFloat = 240
    var animated = true

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    enum Mood {
        case parched, thirsty, okay, happy, ecstatic

        var line: String {
            switch self {
            case .parched: "I'm drying out over here…"
            case .thirsty: "A few more sips, please!"
            case .okay: "Halfway there. Keep flowing!"
            case .happy: "So close! I can feel the splash."
            case .ecstatic: "Fully hydrated. You're amazing!"
            }
        }

        /// -1 frown … 1 big smile
        var smile: CGFloat {
            switch self {
            case .parched: -0.6
            case .thirsty: -0.1
            case .okay: 0.45
            case .happy: 0.8
            case .ecstatic: 1
            }
        }
    }

    static func mood(for progress: Double) -> Mood {
        switch progress {
        case ..<0.15: .parched
        case ..<0.45: .thirsty
        case ..<0.75: .okay
        case ..<1: .happy
        default: .ecstatic
        }
    }

    var mood: Mood { Self.mood(for: progress) }

    var body: some View {
        let live = animated && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 60, paused: !live)) { ctx in
            let t = live ? ctx.date.timeIntervalSinceReferenceDate : 0
            body(time: t)
        }
        .frame(width: size, height: size * 1.25)
        .accessibilityElement()
        .accessibilityLabel("Water droplet, \(Int(min(progress, 1) * 100)) percent full. \(mood.line)")
    }

    private func body(time t: Double) -> some View {
        let level = min(max(progress, 0), 1) * 0.86 + 0.04
        let bob = sin(t * 1.6) * size * 0.012

        return ZStack {
            // Glassy empty body
            DropShape()
                .fill(Theme.glass)
                .shadow(color: Theme.waterBottom.opacity(0.25), radius: size * 0.08, y: size * 0.05)

            // Water with two layered waves
            ZStack {
                WaveShape(level: level, phase: t * 1.4 + .pi, amplitude: size * 0.018, frequency: 1.3)
                    .fill(Theme.waterTop.opacity(0.55))
                WaveShape(level: level - 0.015, phase: t * 2.1, amplitude: size * 0.025, frequency: 1.0)
                    .fill(Theme.water)
                Bubbles(time: t, level: level)
            }
            .clipShape(DropShape())

            DropShape()
                .stroke(Theme.waterBottom.opacity(0.55), lineWidth: max(size * 0.018, 1.5))

            // Shine
            Capsule()
                .fill(.white.opacity(0.75))
                .frame(width: size * 0.07, height: size * 0.2)
                .rotationEffect(.degrees(28))
                .offset(x: -size * 0.24, y: size * 0.08)

            Face(mood: mood, time: t, size: size)
                .offset(y: size * 0.22)

            if mood == .parched {
                // Nervous sweat drop that slides down
                let slide = (t * 0.6).truncatingRemainder(dividingBy: 1)
                DropShape()
                    .fill(Theme.waterTop)
                    .frame(width: size * 0.07, height: size * 0.1)
                    .offset(x: size * 0.24, y: size * 0.02 + slide * size * 0.08)
                    .opacity(1 - slide * 0.8)
            }

            if mood == .ecstatic {
                Sparkles(time: t, size: size)
            }
        }
        .offset(y: bob)
    }
}

// MARK: - Shapes

struct DropShape: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        let radius = r.width / 2
        let center = CGPoint(x: r.midX, y: r.maxY - radius)
        p.move(to: CGPoint(x: r.midX, y: r.minY))
        p.addCurve(
            to: CGPoint(x: r.maxX, y: center.y),
            control1: CGPoint(x: r.midX + r.width * 0.08, y: r.minY + r.height * 0.15),
            control2: CGPoint(x: r.maxX, y: center.y - r.height * 0.22)
        )
        p.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(180), clockwise: false)
        p.addCurve(
            to: CGPoint(x: r.midX, y: r.minY),
            control1: CGPoint(x: r.minX, y: center.y - r.height * 0.22),
            control2: CGPoint(x: r.midX - r.width * 0.08, y: r.minY + r.height * 0.15)
        )
        p.closeSubpath()
        return p
    }
}

/// Fills from the bottom up to `level` (0…1) with a sine-wave surface.
struct WaveShape: Shape {
    var level: Double
    var phase: Double
    var amplitude: CGFloat
    var frequency: Double = 1

    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in r: CGRect) -> Path {
        var p = Path()
        let surface = r.maxY - r.height * level
        let amp = level <= 0.001 || level >= 0.999 ? 0 : amplitude
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        for x in stride(from: r.minX, through: r.maxX, by: 2) {
            let rel = (x - r.minX) / r.width
            let y = surface + sin(rel * .pi * 2 * frequency + phase) * amp
            p.addLine(to: CGPoint(x: x, y: y))
        }
        p.addLine(to: CGPoint(x: r.maxX, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

private struct Bubbles: View {
    let time: Double
    let level: Double

    var body: some View {
        Canvas { gc, size in
            let waterTop = size.height * (1 - level)
            let depth = size.height - waterTop
            guard depth > 10 else { return }
            for i in 0..<7 {
                let seed = Double(i) * 7.31
                let x = size.width * (0.25 + 0.5 * (sin(seed) * 0.5 + 0.5)) + sin(time * 2 + seed) * 4
                let rise = (time * (18 + Double(i) * 5) + seed * 30).truncatingRemainder(dividingBy: depth)
                let y = size.height - rise
                let r = 2 + (cos(seed) * 0.5 + 0.5) * size.width * 0.02
                gc.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                        with: .color(.white.opacity(0.45)))
            }
        }
    }
}

private struct Face: View {
    let mood: DropletMascot.Mood
    let time: Double
    let size: CGFloat

    var body: some View {
        let eyeGap = size * 0.2
        let blinking = (time.truncatingRemainder(dividingBy: 4.2)) < 0.12

        VStack(spacing: size * 0.04) {
            HStack(spacing: eyeGap) {
                eye(blinking: blinking)
                eye(blinking: blinking)
            }
            ZStack {
                HStack(spacing: size * 0.34) {
                    Ellipse().fill(Theme.blush.opacity(mood == .parched ? 0.2 : 0.55))
                        .frame(width: size * 0.1, height: size * 0.055)
                    Ellipse().fill(Theme.blush.opacity(mood == .parched ? 0.2 : 0.55))
                        .frame(width: size * 0.1, height: size * 0.055)
                }
                .offset(y: -size * 0.02)
                Mouth(smile: mood.smile, open: mood == .ecstatic || mood == .parched)
                    .fill(Theme.deep)
                    .frame(width: size * (mood == .ecstatic ? 0.2 : 0.14), height: size * 0.08)
            }
        }
    }

    @ViewBuilder
    private func eye(blinking: Bool) -> some View {
        if mood == .ecstatic {
            // Happy "^" eyes
            HappyEye()
                .stroke(Theme.deep, style: StrokeStyle(lineWidth: size * 0.022, lineCap: .round))
                .frame(width: size * 0.08, height: size * 0.04)
                .frame(height: size * 0.09)
        } else {
            ZStack(alignment: .topTrailing) {
                Ellipse().fill(Theme.deep)
                Circle().fill(.white).frame(width: size * 0.025).offset(x: -size * 0.012, y: size * 0.015)
            }
            // Parched = sleepy half-closed eyes
            .frame(width: size * 0.065,
                   height: blinking ? size * 0.008 : size * (mood == .parched ? 0.045 : 0.09))
            .frame(height: size * 0.09, alignment: .bottom)
        }
    }
}

private struct HappyEye: Shape {
    func path(in r: CGRect) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: r.maxY), control: CGPoint(x: r.midX, y: r.minY - r.height))
        return p
    }
}

/// A smile (or frown). When `open`, it's a filled mouth; otherwise a thick line.
private struct Mouth: Shape {
    var smile: CGFloat
    var open: Bool

    func path(in r: CGRect) -> Path {
        let curve = r.height * smile
        let midY = r.midY - curve * 0.4
        if open {
            var p = Path()
            p.move(to: CGPoint(x: r.minX, y: midY))
            p.addQuadCurve(to: CGPoint(x: r.maxX, y: midY), control: CGPoint(x: r.midX, y: midY + curve * 1.6))
            p.addQuadCurve(to: CGPoint(x: r.minX, y: midY), control: CGPoint(x: r.midX, y: midY + curve * 0.2))
            if smile < 0 {
                return Path(ellipseIn: CGRect(x: r.midX - r.width * 0.25, y: r.minY, width: r.width * 0.5, height: r.height * 0.8))
            }
            return p
        }
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: midY))
        p.addQuadCurve(to: CGPoint(x: r.maxX, y: midY), control: CGPoint(x: r.midX, y: midY + curve * 1.4))
        return p.strokedPath(StrokeStyle(lineWidth: max(r.height * 0.32, 1.5), lineCap: .round))
    }
}

private struct Sparkles: View {
    let time: Double
    let size: CGFloat

    var body: some View {
        ZStack {
            ForEach(0..<5, id: \.self) { i in
                let angle = Double(i) / 5 * .pi * 2 + time * 0.4
                let pulse = 0.6 + 0.4 * sin(time * 3 + Double(i))
                Image(systemName: "sparkle")
                    .font(.system(size: size * 0.09 * pulse))
                    .foregroundStyle(.yellow)
                    .offset(x: cos(angle) * size * 0.62, y: sin(angle) * size * 0.62 + size * 0.1)
            }
        }
    }
}

/// A tumbler glass that fills to `fraction`. Used for quick-add and the log sheet.
struct GlassIllustration: View {
    var fraction: Double
    var animated = false

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !animated)) { ctx in
            let t = animated ? ctx.date.timeIntervalSinceReferenceDate : 0
            GeometryReader { geo in
                let w = geo.size.width
                ZStack {
                    GlassShape().fill(Theme.glass)
                    WaveShape(level: min(max(fraction, 0), 1) * 0.9, phase: t * 2.5, amplitude: w * 0.03, frequency: 1)
                        .fill(Theme.water)
                        .clipShape(GlassShape())
                    GlassShape().stroke(Theme.waterBottom.opacity(0.6), lineWidth: max(w * 0.04, 1.5))
                    Capsule().fill(.white.opacity(0.7))
                        .frame(width: w * 0.07, height: geo.size.height * 0.4)
                        .offset(x: -w * 0.25, y: -geo.size.height * 0.05)
                }
            }
        }
        .aspectRatio(0.78, contentMode: .fit)
    }
}

struct GlassShape: Shape {
    func path(in r: CGRect) -> Path {
        let inset = r.width * 0.12
        var p = Path()
        p.move(to: CGPoint(x: r.minX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX, y: r.minY))
        p.addLine(to: CGPoint(x: r.maxX - inset, y: r.maxY - r.height * 0.06))
        p.addQuadCurve(to: CGPoint(x: r.maxX - inset - r.width * 0.06, y: r.maxY),
                       control: CGPoint(x: r.maxX - inset, y: r.maxY))
        p.addLine(to: CGPoint(x: r.minX + inset + r.width * 0.06, y: r.maxY))
        p.addQuadCurve(to: CGPoint(x: r.minX + inset, y: r.maxY - r.height * 0.06),
                       control: CGPoint(x: r.minX + inset, y: r.maxY))
        p.closeSubpath()
        return p
    }
}

/// Short burst of falling drops and stars — plays when the goal is reached.
struct Confetti: View {
    let start: Date
    var duration: Double = 2.8

    var body: some View {
        TimelineView(.animation) { ctx in
            let elapsed = ctx.date.timeIntervalSince(start)
            Canvas { gc, size in
                guard elapsed < duration else { return }
                let fade = max(0, 1 - elapsed / duration)
                let colors: [Color] = [Theme.waterTop, Theme.waterBottom, .yellow, Theme.blush, .mint]
                for i in 0..<60 {
                    let seed = Double(i) * 3.77
                    let x0 = (sin(seed) * 0.5 + 0.5) * size.width
                    let vx = cos(seed * 2.3) * 60
                    let vy = 180 + (sin(seed * 1.3) * 0.5 + 0.5) * 220
                    let x = x0 + vx * elapsed
                    let y = -20 + vy * elapsed + 120 * elapsed * elapsed - (sin(seed * 5) * 0.5 + 0.5) * 120
                    let rot = Angle.radians(elapsed * (2 + sin(seed)) * 3)
                    var ctx = gc
                    ctx.opacity = fade
                    ctx.translateBy(x: x, y: y)
                    ctx.rotate(by: rot)
                    let rect = CGRect(x: -5, y: -7, width: 10, height: 14)
                    let path = i % 3 == 0 ? DropShape().path(in: rect) : Path(roundedRect: rect.insetBy(dx: 1, dy: 3), cornerRadius: 2)
                    ctx.fill(path, with: .color(colors[i % colors.count]))
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
    }
}

#Preview("Moods") {
    ScrollView {
        VStack(spacing: 30) {
            ForEach([0.05, 0.3, 0.6, 0.9, 1.0], id: \.self) { p in
                DropletMascot(progress: p, size: 160)
            }
        }
        .padding()
    }
    .background(BubbleBackground())
}
