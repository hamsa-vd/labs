import SwiftUI

/// The way into Deepglow. The sea rises slowly up Today from the bottom and darkens into the dive's own deep
/// blue, with its light rays and specks. A little whale in the middle fills with water as the dive loads, the
/// way Gulp fills as you drink. Then the curtain clears and the little whale glides into Gulp's place.
struct DiveCurtain: View {
    /// When the sea started rising: Today's curtain and the dive's share it, so they run on as one.
    /// Nil draws it already full and dark.
    var start: Date?
    /// 0 while the curtain is up; 1 once it has cleared.
    var clearing: Double = 0
    /// Where Gulp is in the dive (global coordinates): the little whale glides there as the curtain clears.
    var target: CGRect?
    /// How much of the dive has loaded, 0 to 1: how full the little whale is.
    var loaded: Double = 0
    /// Called by the ✕ that sits where the game's own ✕ will be: leaves before the dive has loaded.
    var close: (() -> Void)?

    /// How long the sea takes to fill the screen.
    static let riseTime = 1.8
    /// The water darkens from halfway up until this long after it's full.
    private static let darkTime = riseTime + 1.6
    /// The little whale's width.
    private static let whaleSize: CGFloat = 150

    /// Today's water, the same as the whale's.
    private static let light = [Theme.waterTop, Theme.waterBottom, Theme.deep]
    /// The dive's sunlit sea: lighter under the rays at the top, deepest at the bottom.
    private static let dark = [Color(red: 0.11, green: 0.19, blue: 0.32),
                               Color(red: 0.05, green: 0.13, blue: 0.29),
                               Color(red: 0.02, green: 0.10, blue: 0.26)]
    private static let ray = Color(red: 0.20, green: 0.30, blue: 0.45)

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        // The outer reader keeps the safe area, for the ✕; the sea fills the whole screen.
        GeometryReader { outer in
            sea(safeTop: outer.safeAreaInsets.top)
        }
    }

    private func sea(safeTop: CGFloat) -> some View {
        GeometryReader { geo in
            let origin = geo.frame(in: .global).origin
            TimelineView(.animation(paused: reduceMotion)) { ctx in
                let now = ctx.date.timeIntervalSinceReferenceDate
                let t = start.map { ctx.date.timeIntervalSince($0) } ?? .infinity
                let rise = Self.ease(Self.clamp(t / Self.riseTime))
                let dark = Self.ease(Self.clamp((t - Self.riseTime * 0.5) / (Self.darkTime - Self.riseTime * 0.5)))
                // The little whale and its words come in once the sea is most of the way up.
                let shown = Self.clamp((rise - 0.55) / 0.35)
                ZStack {
                    Canvas { gc, size in
                        Self.drawSea(in: &gc, size: size, rise: rise, dark: dark, time: reduceMotion ? 0 : now)
                    }
                    .opacity(1 - clearing)
                    loader(in: geo.size, origin: origin)
                        .opacity(shown)
                        .accessibilityHidden(true)
                    if let close {
                        // The same size and place as the game's ✕ (16 pt in, 8 pt below the safe area).
                        Button(action: close) {
                            Image(systemName: "xmark")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 40, height: 40)
                                .background(.white.opacity(0.12), in: Circle())
                        }
                        .accessibilityLabel("Leave the dive")
                        .position(x: geo.size.width - 16 - 20, y: safeTop + 8 + 20)
                        .opacity(shown * (1 - min(1, clearing * 3)))
                        .disabled(shown < 0.5)
                    }
                }
            }
        }
        .ignoresSafeArea()
    }

    /// The little whale filling up, with "Diving in…" and the percentage under it. It bobs and sloshes in
    /// Core Animation (see `DiveLoader`), so it keeps moving while the models load. As the curtain clears it
    /// glides into Gulp's place and the words go.
    private func loader(in size: CGSize, origin: CGPoint) -> some View {
        // Between where the whale sits on Today and where Gulp starts in the dive, so it hardly moves either way.
        let home = CGPoint(x: size.width / 2, y: size.height * 0.31)
        let to = target.map { CGPoint(x: $0.midX - origin.x, y: $0.midY - origin.y) } ?? home
        let scale = 1 + ((target?.width ?? Self.whaleSize) / Self.whaleSize - 1) * clearing
        return ZStack {
            DiveLoader(loaded: loaded, size: Self.whaleSize)
                .frame(width: Self.whaleSize, height: Self.whaleSize * WhaleMascot.aspect)
                .scaleEffect(scale)
                .position(x: home.x + (to.x - home.x) * clearing, y: home.y + (to.y - home.y) * clearing)
                // Holds on most of the way, then gives way to the 3D Gulp.
                .opacity(1 - pow(clearing, 3))
            VStack(spacing: 6) {
                Text("Diving in…")
                    .font(.display(18, .heavy))
                Text("\(Int((loaded * 100).rounded()))%")
                    .font(.display(14, .bold))
                    .monospacedDigit()
                    .contentTransition(.numericText(value: loaded))
                    .opacity(0.75)
            }
            .foregroundStyle(.white)
            .position(x: home.x, y: home.y + Self.whaleSize * WhaleMascot.aspect / 2 + 44)
            .opacity(1 - min(1, clearing * 3))
        }
    }

    private static func clamp(_ x: Double) -> Double { min(1, max(0, x)) }

    private static func ease(_ t: Double) -> Double {
        t < 0.5 ? 2 * t * t : 1 - pow(-2 * t + 2, 2) / 2
    }

    /// Two waves, a pale one just ahead of a deep one, with bubbles rising through the water. As it darkens,
    /// light rays and specks of the dive come up and the bubbles fade.
    private static func drawSea(in gc: inout GraphicsContext, size: CGSize, rise: Double, dark: Double, time: Double) {
        let amplitude: CGFloat = 14
        // Starts just below the bottom edge and ends with the crests clear of the top.
        let travel = size.height + amplitude * 4
        let surface = size.height + amplitude * 2 - travel * rise

        func wave(lead: CGFloat, speed: Double, phase: Double) -> Path {
            var path = Path()
            let top = surface - lead
            path.move(to: CGPoint(x: 0, y: size.height + 1))
            for x in stride(from: CGFloat(0), through: size.width + 8, by: 8) {
                let a = Double(x / size.width) * 2 * .pi * 1.4 + time * speed + phase
                path.addLine(to: CGPoint(x: x, y: top + amplitude * CGFloat(sin(a))))
            }
            path.addLine(to: CGPoint(x: size.width, y: size.height + 1))
            path.closeSubpath()
            return path
        }

        let colors = zip(light, Self.dark).map { $0.mix(with: $1, by: dark) }
        let water = wave(lead: 0, speed: 2.8, phase: 0)
        gc.fill(wave(lead: 10, speed: -2.2, phase: 1.3), with: .color(colors[0].opacity(0.45)))
        let top = max(0, surface)
        gc.fill(water, with: .linearGradient(Gradient(colors: colors), startPoint: CGPoint(x: 0, y: top),
                                             endPoint: CGPoint(x: 0, y: top + size.height)))

        var sea = gc
        sea.clip(to: water)

        // Light rays: soft slanted bands from the top that sway slowly, as in the dive.
        if dark > 0 {
            var rays = sea
            rays.addFilter(.blur(radius: 18))
            for i in 0..<5 {
                let base = size.width * (CGFloat(i) + 0.3) / 4.6
                let sway = CGFloat(sin(time * 0.25 + Double(i) * 1.7)) * 14
                let w: CGFloat = 26 + CGFloat(i % 3) * 16
                var band = Path()
                band.move(to: CGPoint(x: base + sway - w / 2, y: -20))
                band.addLine(to: CGPoint(x: base + sway + w / 2, y: -20))
                band.addLine(to: CGPoint(x: base + sway * 2 + w * 0.9 + 40, y: size.height * 0.85))
                band.addLine(to: CGPoint(x: base + sway * 2 - w * 0.9 + 40, y: size.height * 0.85))
                band.closeSubpath()
                rays.fill(band, with: .linearGradient(
                    Gradient(colors: [ray.opacity(0.75 * dark), ray.opacity(0)]),
                    startPoint: .zero, endPoint: CGPoint(x: 0, y: size.height * 0.85)))
            }
        }

        // Bubbles: each rises on its own loop and only shows below the surface. They fade as the sea darkens.
        if dark < 1 {
            for i in 0..<14 {
                let seed = Double(i) * 12.9898
                let x = CGFloat((sin(seed) * 43758.5453).truncatingRemainder(dividingBy: 1)).magnitude * size.width
                let cycle = 2.2 + Double(i % 5) * 0.35
                let k = ((time + Double(i) * 0.37) / cycle).truncatingRemainder(dividingBy: 1)
                let y = size.height * (1.05 - 1.1 * CGFloat(k))
                guard y > surface + amplitude * 1.5 else { continue }
                let r: CGFloat = 3 + CGFloat(i % 4) * 2
                let wobble = CGFloat(sin(time * 3 + seed)) * 6
                let rect = CGRect(x: x + wobble - r, y: y - r, width: r * 2, height: r * 2)
                let fade = 1 - dark
                sea.fill(Path(ellipseIn: rect), with: .color(.white.opacity(0.16 * fade)))
                sea.stroke(Path(ellipseIn: rect), with: .color(.white.opacity(0.5 * fade)), lineWidth: 1.2)
            }
        }

        // Specks drifting in the dark water, like the dive's plankton.
        if dark > 0 {
            for i in 0..<60 {
                let a = Double(i) * 78.233, b = Double(i) * 39.425
                let fx = CGFloat((sin(a) * 43758.5453).truncatingRemainder(dividingBy: 1)).magnitude
                let fy = CGFloat((sin(b) * 24634.6345).truncatingRemainder(dividingBy: 1)).magnitude
                let x = fx * size.width + CGFloat(sin(time * 0.3 + a)) * 4
                let y = (fy * size.height - CGFloat(time * 6)).truncatingRemainder(dividingBy: size.height)
                let py = y < 0 ? y + size.height : y
                let r: CGFloat = i % 7 == 0 ? 1.8 : 1.1
                sea.fill(Path(ellipseIn: CGRect(x: x - r, y: py - r, width: r * 2, height: r * 2)),
                         with: .color(.white.opacity((i % 5 == 0 ? 0.45 : 0.25) * dark)))
            }
        }
    }
}
