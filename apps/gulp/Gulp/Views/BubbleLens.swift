import SwiftUI

/// A couple of slow bubbles that float up over the page and magnify what's underneath.
///
/// - `bubbleField()` on the scrolling content draws the bubbles and defines their coordinate space,
///   so they scroll with the page instead of staying fixed on screen.
/// - `bubbleLens()` on a section magnifies that section's content where a bubble passes over it.
///   Apply it per section, not to the whole scroll view, so only small views are duplicated.
///
/// The bubbles can be played with: a tap wobbles one, three taps within 3 seconds pop it,
/// and a swipe straight through its middle splits it into two smaller bubbles.
/// Popped and split bubbles come back whole on their next trip up from the bottom.
///
/// With Reduce Motion on there are no bubbles at all.
///
/// The bubbles run on `BubbleClock`, which stops while the page is off screen (another tab,
/// or the app in the background), so they carry on from where they were when you come back.
@MainActor
enum BubbleClock {
    /// Total time spent paused, taken off the wall clock.
    private static var pausedTotal: TimeInterval = 0
    private static var pausedAt: Date?

    static func time(at date: Date) -> TimeInterval {
        (pausedAt ?? date).timeIntervalSinceReferenceDate - pausedTotal
    }

    static var now: TimeInterval { time(at: .now) }

    static func pause() {
        if pausedAt == nil { pausedAt = .now }
    }

    static func resume() {
        guard let pausedAt else { return }
        pausedTotal += Date.now.timeIntervalSince(pausedAt)
        self.pausedAt = nil
    }
}

/// Where the bubbles are, and what's been done to them. Times are `BubbleClock` times.
@MainActor
enum BubbleField {
    static let space = "bubbleField"
    /// Kept low on purpose: one or two on screen at a time.
    static let count = 2

    static let tapsToPop = 3
    static let tapWindow: TimeInterval = 3
    static let popDuration: TimeInterval = 0.45

    /// One drawn bubble: a whole one, or one of the two halves after a split.
    struct Piece: Identifiable {
        /// `lane * 3`: whole bubble; `+ 1` / `+ 2`: left / right half.
        var id: Int
        var center: CGPoint
        var radius: CGFloat
        /// Width and height multipliers while it wobbles.
        var squash: CGSize
        /// Which trip up the screen this is. Pops and splits last until the next one.
        var trip: Int

        var isWhole: Bool { id % 3 == 0 }
        var lane: Int { id / 3 }
        var rect: CGRect {
            let w = radius * squash.width, h = radius * squash.height
            return CGRect(x: center.x - w, y: center.y - h, width: w * 2, height: h * 2)
        }
    }

    /// A bubble that just popped: a ring and a few droplets flying out.
    struct Pop {
        var center: CGPoint
        var radius: CGFloat
        var start: TimeInterval
    }

    private static var wiggles: [Int: TimeInterval] = [:]
    private static var taps: [Int: [TimeInterval]] = [:]
    private static var popped: [Int: Int] = [:]
    private static var splits: [Int: (trip: Int, start: TimeInterval)] = [:]
    private(set) static var pops: [Pop] = []
    /// The field's size the last time it was drawn, for working out swipes.
    private static var lastSize: CGSize = .zero

    // MARK: Positions

    /// Lane `i`'s bubble before anything's been done to it.
    private static func base(_ i: Int, at t: TimeInterval, in size: CGSize) -> (center: CGPoint, radius: CGFloat, trip: Int) {
        let seed = Double(i) * 7.31 + 1.7
        // Spread across the width in lanes, so they never bunch up.
        let lane = (Double(i) + 0.5) / Double(count)
        let x = lane * size.width + sin(seed * 2.3) * size.width * 0.06
        let speed = 7 + (cos(seed * 1.9) * 0.5 + 0.5) * 6          // 7–13 pt/s: slow
        let r = 15 + (sin(seed * 3.7) * 0.5 + 0.5) * 11            // 15–26 pt
        let travel = size.height + r * 4
        let distance = t * speed + seed * 173
        let trip = Int((distance / travel).rounded(.down))
        let y = size.height + r * 2 - (distance - Double(trip) * travel)
        let wobble = sin(t * 0.5 + seed) * 6
        return (CGPoint(x: x + wobble, y: y), r, trip)
    }

    /// Every bubble on show at time `t`.
    static func pieces(at t: TimeInterval, in size: CGSize) -> [Piece] {
        guard size.width > 0, size.height > 0 else { return [] }
        lastSize = size
        var out: [Piece] = []
        for i in 0..<count {
            let (center, r, trip) = base(i, at: t, in: size)
            if let split = splits[i], split.trip == trip {
                // Two smaller bubbles (half the air each) easing apart from where it was cut.
                let age = t - split.start
                let ease = 1 - pow(max(0, 1 - age / 0.7), 3)
                for (part, side) in [(1, -1.0), (2, 1.0)] {
                    let id = i * 3 + part
                    guard popped[id] != trip else { continue }
                    let drift = CGPoint(x: center.x + side * r * 0.85 * ease,
                                        y: center.y + side * sin(age * 0.8 + Double(part)) * 4 * ease)
                    out.append(piece(id, drift, r * 0.71, trip, t))
                }
            } else {
                let id = i * 3
                guard popped[id] != trip else { continue }
                out.append(piece(id, center, r, trip, t))
            }
        }
        return out
    }

    private static func piece(_ id: Int, _ center: CGPoint, _ r: CGFloat, _ trip: Int, _ t: TimeInterval) -> Piece {
        var center = center
        var squash = CGSize(width: 1, height: 1)
        if let start = wiggles[id], t - start < 1 {
            // A jelly wobble that dies away, with a little side-to-side shake.
            let age = t - start
            let fade = exp(-age * 5)
            let k = sin(age * 26) * fade * 0.17
            squash = CGSize(width: 1 + k, height: 1 - k)
            center.x += sin(age * 20) * fade * 4
        }
        return Piece(id: id, center: center, radius: r, squash: squash, trip: trip)
    }

    /// Pops still playing at time `t`.
    static func activePops(at t: TimeInterval) -> [Pop] {
        pops.removeAll { t - $0.start > popDuration }
        return pops
    }

    // MARK: Play

    enum Reaction { case wobbled, popped, split }

    /// A tap on `piece`: it wobbles, or pops if this is the fifth tap within 3 seconds.
    static func tap(_ piece: Piece, at t: TimeInterval) -> Reaction {
        let recent = (taps[piece.id] ?? []).filter { t - $0 < tapWindow } + [t]
        if recent.count >= tapsToPop {
            taps[piece.id] = nil
            wiggles[piece.id] = nil
            popped[piece.id] = piece.trip
            pops.append(Pop(center: piece.center, radius: piece.radius, start: t))
            return .popped
        }
        taps[piece.id] = recent
        wiggles[piece.id] = t
        return .wobbled
    }

    /// A swipe from `a` to `b`. Splits a whole bubble if it went right through the middle.
    static func swipe(from a: CGPoint, to b: CGPoint, at t: TimeInterval) -> Reaction? {
        for p in pieces(at: t, in: lastSize) where p.isWhole {
            let r = p.radius
            // Started and ended outside the bubble, and passed close to its centre.
            guard distance(a, p.center) > r, distance(b, p.center) > r,
                  distance(from: p.center, toSegment: a, b) < r * 0.4 else { continue }
            splits[p.lane] = (p.trip, t)
            taps[p.id] = nil
            wiggles[p.id] = nil
            return .split
        }
        return nil
    }

    private static func distance(_ a: CGPoint, _ b: CGPoint) -> CGFloat {
        hypot(a.x - b.x, a.y - b.y)
    }

    private static func distance(from p: CGPoint, toSegment a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x, dy = b.y - a.y
        let lengthSquared = dx * dx + dy * dy
        guard lengthSquared > 0 else { return distance(p, a) }
        let u = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lengthSquared))
        return distance(p, CGPoint(x: a.x + u * dx, y: a.y + u * dy))
    }
}

extension View {
    func bubbleField() -> some View { modifier(BubbleFieldModifier()) }
    func bubbleLens() -> some View { modifier(BubbleLensModifier()) }
}

private struct BubbleFieldModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.scenePhase) private var scenePhase
    @State private var onScreen = false
    @State private var wobbles = 0
    @State private var pops = 0
    @State private var splits = 0

    func body(content: Content) -> some View {
        content
            .overlay {
                if !reduceMotion {
                    GeometryReader { proxy in
                        TimelineView(.animation(minimumInterval: 1 / 30)) { ctx in
                            let t = BubbleClock.time(at: ctx.date)
                            let pieces = BubbleField.pieces(at: t, in: proxy.size)
                            let popping = BubbleField.activePops(at: t)
                            ZStack {
                                Canvas { gc, _ in
                                    for p in pieces { draw(p, in: &gc) }
                                    for pop in popping { draw(pop, at: t, in: &gc) }
                                }
                                .allowsHitTesting(false)

                                // An invisible target over each bubble, so a tap on a bubble
                                // plays with it instead of pressing the button underneath.
                                ForEach(pieces) { p in
                                    Color.clear
                                        .frame(width: p.radius * 2 + 12, height: p.radius * 2 + 12)
                                        .contentShape(Circle())
                                        .position(p.center)
                                        .onTapGesture { react(BubbleField.tap(p, at: BubbleClock.now)) }
                                }
                            }
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
            // Swipes can start anywhere, gaps between views included (buttons still get their taps).
            .contentShape(Rectangle())
            .simultaneousGesture(
                DragGesture(minimumDistance: 24, coordinateSpace: .local)
                    .onEnded { v in
                        guard !reduceMotion,
                              let reaction = BubbleField.swipe(from: v.startLocation, to: v.location, at: BubbleClock.now)
                        else { return }
                        react(reaction)
                    }
            )
            .coordinateSpace(.named(BubbleField.space))
            .haptic(.impact(weight: .light, intensity: 0.5), trigger: wobbles)
            .haptic(.impact(weight: .medium), trigger: pops)
            .haptic(.impact(flexibility: .soft), trigger: splits)
            .onAppear {
                onScreen = true
                BubbleClock.resume()
            }
            .onDisappear {
                onScreen = false
                BubbleClock.pause()
            }
            .onChange(of: scenePhase) { _, phase in
                if phase == .active, onScreen { BubbleClock.resume() } else { BubbleClock.pause() }
            }
    }

    private func react(_ reaction: BubbleField.Reaction) {
        switch reaction {
        case .wobbled: wobbles += 1; Sound.bubbleWobble.play()
        case .popped: pops += 1; Sound.bubblePop.play()
        case .split: splits += 1; Sound.bubbleSplit.play()
        }
    }

    private func draw(_ p: BubbleField.Piece, in gc: inout GraphicsContext) {
        let rect = p.rect
        let shape = Path(ellipseIn: rect)
        // Barely-there tint, a thin rim and a small glint: reads as glass, not as a dot.
        gc.fill(shape, with: .radialGradient(
            Gradient(colors: [Theme.waterTop.opacity(0.02), Theme.waterTop.opacity(0.10)]),
            center: p.center, startRadius: 0, endRadius: p.radius))
        gc.stroke(shape, with: .color(Theme.waterTop.opacity(0.28)), lineWidth: 1)
        let w = rect.width / 2, h = rect.height / 2
        let glint = CGRect(x: p.center.x - w * 0.55, y: p.center.y - h * 0.6, width: w * 0.32, height: h * 0.2)
        gc.fill(Path(ellipseIn: glint), with: .color(.white.opacity(0.35)))
    }

    /// A ring that flashes outwards and eight droplets that fly off and shrink.
    private func draw(_ pop: BubbleField.Pop, at t: TimeInterval, in gc: inout GraphicsContext) {
        let k = min(max((t - pop.start) / BubbleField.popDuration, 0), 1)
        let out = 1 - pow(1 - k, 3)
        let fade = 1 - k
        let ringR = pop.radius * (1 + 0.5 * out)
        gc.stroke(Path(ellipseIn: CGRect(x: pop.center.x - ringR, y: pop.center.y - ringR,
                                         width: ringR * 2, height: ringR * 2)),
                  with: .color(Theme.waterTop.opacity(0.45 * fade)), lineWidth: 1.5 * fade + 0.5)
        for i in 0..<8 {
            let angle = Double(i) / 8 * 2 * .pi + 0.4
            let d = pop.radius * (0.8 + 1.1 * out)
            let dropR = max(pop.radius * 0.12 * fade, 0.5)
            let c = CGPoint(x: pop.center.x + cos(angle) * d, y: pop.center.y + sin(angle) * d)
            gc.fill(Path(ellipseIn: CGRect(x: c.x - dropR, y: c.y - dropR, width: dropR * 2, height: dropR * 2)),
                    with: .color(Theme.waterTop.opacity(0.6 * fade)))
        }
    }
}

/// Inside each bubble that overlaps this view, draws a magnified copy of the view
/// clipped to the bubble — like looking through a drop of water.
private struct BubbleLensModifier: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let zoom: CGFloat = 1.3
    private static let bleed: CGFloat = 40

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
                            // Reaches past the view's edges so shadows drawn outside it aren't cut off.
                            let bleed = Self.bleed
                            Canvas { gc, size in
                                gc.fill(Path(CGRect(origin: .zero, size: size)), with: .color(.black))
                                gc.blendMode = .clear
                                for lens in lenses {
                                    gc.fill(Path(ellipseIn: lens.rect.offsetBy(dx: bleed, dy: bleed)), with: .color(.black))
                                }
                            }
                            .padding(-bleed)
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
                                    .scaleEffect(zoom, anchor: UnitPoint(x: lens.rect.midX / max(size.width, 1),
                                                                          y: lens.rect.midY / max(size.height, 1)))
                                    .mask {
                                        Ellipse()
                                            .frame(width: lens.rect.width, height: lens.rect.height)
                                            .position(x: lens.rect.midX, y: lens.rect.midY)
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
        return BubbleField.pieces(at: BubbleClock.time(at: date), in: field)
            .filter { frame.intersects($0.rect) }
            .map { Lens(id: $0.id, rect: $0.rect.offsetBy(dx: -frame.minX, dy: -frame.minY)) }
    }

    private struct Lens: Identifiable {
        var id: Int
        var rect: CGRect
    }
}
