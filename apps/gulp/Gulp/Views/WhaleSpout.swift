import SwiftUI

/// The whale blowing its water out when the goal is reached, like a real whale's blow:
/// a plume that widens as it rises, a puff of mist at the top, a fountain of small
/// droplets that arc out and fall back past the whale, and sparkles twinkling round it. About 2.6 seconds, drawn in the
/// coordinates of whatever it overlays.
struct WhaleSpout: View {
    /// When the water leaves the blowhole. Before that nothing is drawn.
    let start: Date
    /// The blowhole, in this view's coordinates.
    let origin: CGPoint
    /// The whale itself, so sparkles can twinkle round it.
    let whale: CGRect

    static let duration: Double = 2.6
    /// How long water keeps coming out before the plume breaks up.
    private static let hold: Double = 0.75
    private static let gravity: Double = 1000
    private static let dropCount = 140
    private static let mistCount = 30
    private static let sparkleCount = 22

    var body: some View {
        TimelineView(.animation) { ctx in
            let e = ctx.date.timeIntervalSince(start)
            Canvas { gc, _ in
                guard e > 0, e < Self.duration else { return }
                drawSparkles(in: &gc, at: e)
                drawPlume(in: &gc, at: e)
                drawDrops(in: &gc, at: e)
                drawMist(in: &gc, at: e)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    // MARK: The plume

    /// How tall the plume stands: shoots up fast, then holds.
    private static func height(_ e: Double) -> Double {
        let x = min(1, e / 0.2)
        return 125 * (1 - pow(1 - x, 3))
    }

    /// Half the plume's width at `along` (0 at the blowhole, 1 at the top): narrow, then fanning out.
    private static func halfWidth(_ along: Double) -> Double {
        5 + 26 * pow(max(0, along), 1.3)
    }

    private func drawPlume(in gc: inout GraphicsContext, at e: Double) {
        let end = Self.hold + 0.4
        guard e < end else { return }
        let h = Self.height(e)
        // When the water stops, the bottom of the plume lifts away and it thins into the air.
        let lift = e > Self.hold ? min(1, (e - Self.hold) / 0.4) * h * 0.8 : 0
        let top = origin.y - h
        let bottom = origin.y - lift
        guard bottom - top > 2 else { return }

        let steps = 18
        func edge(_ y: Double, _ side: Double) -> CGPoint {
            let along = (origin.y - y) / max(h, 1)
            let ripple = sin(y * 0.11 + e * 30 + side * 1.7) * (1 + 2.5 * along)
            return CGPoint(x: origin.x + side * (Self.halfWidth(along) + ripple), y: y)
        }
        var path = Path()
        for i in 0...steps {
            let y = bottom - (bottom - top) * Double(i) / Double(steps)
            i == 0 ? path.move(to: edge(y, -1)) : path.addLine(to: edge(y, -1))
        }
        // A rounded, billowing top rather than a flat cut.
        path.addQuadCurve(to: edge(top, 1), control: CGPoint(x: origin.x, y: top - 18))
        for i in (0...steps).reversed() {
            let y = bottom - (bottom - top) * Double(i) / Double(steps)
            path.addLine(to: edge(y, 1))
        }
        path.closeSubpath()

        var plume = gc
        plume.opacity = e < Self.hold ? 1 : max(0, 1 - (e - Self.hold) / 0.4)
        plume.fill(path, with: .linearGradient(
            Gradient(stops: [
                .init(color: Theme.waterBottom, location: 0),
                .init(color: Theme.waterTop, location: 0.35),
                .init(color: Color(hex: 0xBFDDFF).opacity(0.85), location: 0.75),
                .init(color: .white.opacity(0.6), location: 1),
            ]),
            startPoint: CGPoint(x: origin.x, y: origin.y), endPoint: CGPoint(x: origin.x, y: top - 18)))
        // A bright core up the middle, so it reads as a rushing jet of water.
        var core = Path()
        core.move(to: CGPoint(x: origin.x - 1, y: bottom - 2))
        core.addLine(to: CGPoint(x: origin.x + 2, y: top + 14))
        plume.stroke(core, with: .color(.white.opacity(0.6)), style: StrokeStyle(lineWidth: 3, lineCap: .round))
    }

    // MARK: Drops

    private func drawDrops(in gc: inout GraphicsContext, at e: Double) {
        let colors: [Color] = [Theme.waterTop, Color(hex: 0x8EC2FF), Color(hex: 0xD6EBFF), Theme.waterBottom]
        for i in 0..<Self.dropCount {
            // Thrown out steadily from the top of the plume for as long as the water flows.
            let launch = 0.08 + rand(i, 1) * (Self.hold - 0.05)
            let t = e - launch
            guard t > 0 else { continue }
            let h = Self.height(launch)
            let side = rand(i, 2) - 0.5
            let fromX = origin.x + side * 2 * Self.halfWidth(1) * 0.9
            let fromY = origin.y - h * (0.82 + 0.18 * rand(i, 3))
            let vx = side * 2 * (60 + 230 * rand(i, 4))
            let vy = -(110 + 330 * rand(i, 5))
            let x = fromX + vx * t
            let y = fromY + vy * t + 0.5 * Self.gravity * t * t
            // Gone by the time it has fallen well past the whale, so the screen stays readable.
            let below = y - origin.y
            guard below < 300 else { continue }

            let r = 1.4 + 2.6 * rand(i, 6)
            let fall = vy + Self.gravity * t
            let speed = (vx * vx + fall * fall).squareRoot()
            let length = r * (1 + min(speed / 700, 1.2))
            var drop = gc
            drop.opacity = min(1, t / 0.06) * (below > 220 ? (300 - below) / 80 : 1) * 0.9
            drop.translateBy(x: x, y: y)
            drop.rotate(by: .radians(atan2(fall, vx)))
            drop.fill(Path(ellipseIn: CGRect(x: -length, y: -r, width: length * 2, height: r * 2)),
                      with: .color(colors[i % colors.count]))
        }
    }

    // MARK: Mist

    /// The cloud a whale's blow leaves hanging in the air above it.
    private func drawMist(in gc: inout GraphicsContext, at e: Double) {
        for i in 0..<Self.mistCount {
            let launch = 0.12 + rand(i, 11) * 0.8
            let t = e - launch
            guard t > 0, t < 1.3 else { continue }
            let top = origin.y - Self.height(launch)
            let x = origin.x + (rand(i, 12) - 0.5) * 2 * (14 + 70 * t)
            let y = top - (20 + 60 * rand(i, 13)) * t
            let r = 6 + 22 * t * (0.6 + rand(i, 14))
            var puff = gc
            puff.opacity = 0.4 * (t < 0.15 ? t / 0.15 : 1) * (1 - t / 1.3)
            // Pale blue, so it shows on the light background as well as the dark one.
            puff.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: r * 2, height: r * 2)),
                      with: .color(Color(hex: 0xB9D7F5)))
        }
    }

    // MARK: Sparkles

    /// Little stars twinkling either side of the whale while it shows off.
    private func drawSparkles(in gc: inout GraphicsContext, at e: Double) {
        let colors: [Color] = [Color(hex: 0xFFC94D), Theme.waterTop, Color(hex: 0xFFE08A), Theme.blush]
        let life = 0.7
        for i in 0..<Self.sparkleCount {
            // Staggered, so they pop one after another rather than all at once.
            let born = 0.2 + Double(i) / Double(Self.sparkleCount) * 1.5 + rand(i, 21) * 0.15
            let p = (e - born) / life
            guard p > 0, p < 1 else { continue }
            // Alternating sides, hugging the whale's outline, a few up by its head.
            let left = i % 2 == 0
            let out = 10 + 30 * rand(i, 22)
            let x = left ? whale.minX - out + whale.width * 0.12 : whale.maxX + out - whale.width * 0.12
            let y = whale.minY + whale.height * (0.05 + 0.8 * rand(i, 23)) - 14 * p
            let glow = sin(.pi * p)
            let size = (8 + 9 * rand(i, 24)) * glow
            var star = gc
            star.opacity = glow
            star.translateBy(x: x, y: y)
            star.rotate(by: .degrees(60 * p * (left ? -1 : 1)))
            let color = colors[i % colors.count]
            star.addFilter(.shadow(color: color.opacity(0.7), radius: 4))
            star.fill(Self.sparkle(size), with: .color(color))
            star.fill(Self.sparkle(size * 0.45), with: .color(.white.opacity(0.9)))
        }
    }

    /// A four-pointed twinkle with curved-in sides.
    private static func sparkle(_ r: Double) -> Path {
        var path = Path()
        let k = r * 0.18
        path.move(to: CGPoint(x: 0, y: -r))
        path.addQuadCurve(to: CGPoint(x: r, y: 0), control: CGPoint(x: k, y: -k))
        path.addQuadCurve(to: CGPoint(x: 0, y: r), control: CGPoint(x: k, y: k))
        path.addQuadCurve(to: CGPoint(x: -r, y: 0), control: CGPoint(x: -k, y: k))
        path.addQuadCurve(to: CGPoint(x: 0, y: -r), control: CGPoint(x: -k, y: -k))
        path.closeSubpath()
        return path
    }

    /// The same "random" number every frame for drop `i`, so the fountain doesn't flicker.
    private func rand(_ i: Int, _ k: Int) -> Double {
        let v = sin(Double(i) * 12.9898 + Double(k) * 78.233) * 43758.5453
        return v - v.rounded(.down)
    }
}

/// Where the whale's blowhole is, so the spout can start from it.
struct BlowholeKey: PreferenceKey {
    static let defaultValue: Anchor<CGRect>? = nil
    static func reduce(value: inout Anchor<CGRect>?, nextValue: () -> Anchor<CGRect>?) {
        value = value ?? nextValue()
    }
}
