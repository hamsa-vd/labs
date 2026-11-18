import SwiftUI

/// A few slow bubbles that float up over the screen and magnify what's underneath.
///
/// - `bubbleField()` on the screen's root draws the bubbles and defines their coordinate space.
/// - `bubbleLens()` on a section magnifies that section's content where a bubble passes over it.
///   Apply it per section, not to the whole scroll view, so only small views are duplicated.
///
/// With Reduce Motion on there are no bubbles at all.
enum BubbleField {
    static let space = "bubbleField"
    static let count = 5

    struct Bubble {
        var center: CGPoint
        var radius: CGFloat
    }

    nonisolated static func bubbles(at t: TimeInterval, in size: CGSize) -> [Bubble] {
        guard size.width > 0, size.height > 0 else { return [] }
        return (0..<count).map { i in
            let seed = Double(i) * 7.31 + 1.7
            // Spread across the width in lanes, so they never bunch up.
            let lane = (Double(i) + 0.5) / Double(count)
            let x = lane * size.width + sin(seed * 2.3) * size.width * 0.06
            let speed = 7 + (cos(seed * 1.9) * 0.5 + 0.5) * 6          // 7–13 pt/s: slow
            let r = 15 + (sin(seed * 3.7) * 0.5 + 0.5) * 11            // 15–26 pt
            let travel = size.height + r * 4
            let y = size.height + r * 2 - (t * speed + seed * 173).truncatingRemainder(dividingBy: travel)
            let wobble = sin(t * 0.5 + seed) * 6
            return Bubble(center: CGPoint(x: x + wobble, y: y), radius: r)
        }
    }
}

extension View {
    func bubbleField() -> some View { modifier(BubbleFieldModifier()) }
    func bubbleLens() -> some View { modifier(BubbleLensModifier()) }
}

private struct BubbleFieldModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        Canvas { gc, size in
                            let t = ctx.date.timeIntervalSinceReferenceDate
                            for b in BubbleField.bubbles(at: t, in: size) {
                                draw(b, in: &gc)
                            }
                        }
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .coordinateSpace(.named(BubbleField.space))
    }

    private func draw(_ b: BubbleField.Bubble, in gc: inout GraphicsContext) {
        let r = b.radius
        let rect = CGRect(x: b.center.x - r, y: b.center.y - r, width: r * 2, height: r * 2)
        let circle = Path(ellipseIn: rect)
        // Barely-there tint, a thin rim and a small glint: reads as glass, not as a dot.
        gc.fill(circle, with: .radialGradient(
            Gradient(colors: [Theme.waterTop.opacity(0.02), Theme.waterTop.opacity(0.10)]),
            center: b.center, startRadius: 0, endRadius: r))
        gc.stroke(circle, with: .color(Theme.waterTop.opacity(0.28)), lineWidth: 1)
        let glint = CGRect(x: b.center.x - r * 0.55, y: b.center.y - r * 0.6, width: r * 0.32, height: r * 0.2)
        gc.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.35)))
    }
}

/// Inside each bubble that overlaps this view, draws a magnified copy of the view
/// clipped to the bubble — like looking through a drop of water.
private struct BubbleLensModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let zoom: CGFloat = 1.3

    func body(content: Content) -> some View {
        if reduceMotion {
            content
        } else {
            content
                // Cut the original out under each bubble so only the magnified copy shows there.
                .mask {
                    GeometryReader { proxy in
                        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                            let lenses = Self.lenses(at: ctx.date, proxy: proxy)
                            Canvas { gc, size in
                                gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                                gc.blendMode = .clear
                                for lens in lenses {
                                    gc.fill(Path(ellipseIn: CGRect(x: lens.center.x - lens.radius, y: lens.center.y - lens.radius,
                                                                   width: lens.radius * 2, height: lens.radius * 2)),
                                            with: .color(.black))
                                }
                            }
                        }
                    }
                }
                .overlay {
                GeometryReader { proxy in
                    TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                        let size = proxy.size
                        let lenses = Self.lenses(at: ctx.date, proxy: proxy)
                        ZStack {
                            ForEach(lenses) { lens in
                                content
                                    .frame(width: size.width, height: size.height)
                                    .scaleEffect(zoom, anchor: UnitPoint(x: lens.center.x / max(size.width, 1),
                                                                          y: lens.center.y / max(size.height, 1)))
                                    .mask {
                                        Circle()
                                            .frame(width: lens.radius * 2, height: lens.radius * 2)
                                            .position(lens.center)
                                    }
                            }
                        }
                        .frame(width: size.width, height: size.height)
                    }
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    /// Bubbles overlapping this view, in its local coordinates.
    private static func lenses(at date: Date, proxy: GeometryProxy) -> [Lens] {
        let frame = proxy.frame(in: .named(BubbleField.space))
        let field = proxy.bounds(of: .named(BubbleField.space))?.size ?? .zero
        return BubbleField.bubbles(at: date.timeIntervalSinceReferenceDate, in: field)
            .filter { frame.insetBy(dx: -$0.radius, dy: -$0.radius).contains($0.center) }
            .map { Lens(center: CGPoint(x: $0.center.x - frame.minX, y: $0.center.y - frame.minY), radius: $0.radius) }
    }

    private struct Lens: Identifiable {
        var center: CGPoint
        var radius: CGFloat
        // Bubbles keep their lane, so the radius is a stable identity.
        var id: CGFloat { radius }
    }
}
