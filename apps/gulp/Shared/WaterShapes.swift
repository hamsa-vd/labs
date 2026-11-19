import SwiftUI

// Shared water shapes: the glass, waves and the goal-reached drop shower.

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

/// Drops raining down the screen — plays when the goal is reached.
/// 14 drops in three blues, each falling with a slight spin, staggered over about a second.
struct DropShower: View {
    let start: Date
    var duration: Double = 3.2

    var body: some View {
        TimelineView(.animation) { ctx in
            let elapsed = ctx.date.timeIntervalSince(start)
            Canvas { gc, size in
                guard elapsed < duration else { return }
                let colors: [Color] = [Theme.waterTop, Theme.waterBottom, Color(hex: 0x8EC2FF)]
                for i in 0..<14 {
                    let delay = (Double(i) * 0.37).truncatingRemainder(dividingBy: 1)
                    let fall = 1.6 + Double(i % 3) * 0.3
                    let p = (elapsed - delay) / fall
                    guard p > 0, p < 1 else { continue }
                    let eased = p * p // ease-in
                    let w = 10 + CGFloat(i % 4) * 3
                    let h = w * 28 / 24
                    let x = (10 + CGFloat(i) * 26 + CGFloat(i % 3) * 5) / 390 * size.width
                    let y = -40 + eased * (size.height + 60)
                    var ctx = gc
                    ctx.opacity = p < 0.1 ? p / 0.1 : 1 - (p - 0.1) / 0.9 * 0.1
                    ctx.translateBy(x: x + w / 2, y: y + h / 2)
                    ctx.rotate(by: .degrees(25 * eased))
                    ctx.fill(DropShape().path(in: CGRect(x: -w / 2, y: -h / 2, width: w, height: h)),
                             with: .color(colors[i % 3]))
                }
            }
        }
        .allowsHitTesting(false)
        .ignoresSafeArea()
        .accessibilityHidden(true)
    }
}
