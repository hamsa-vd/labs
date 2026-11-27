import RealityKit
import SwiftUI
import UIKit

/// The dive on screen: RealityKit draws the reef and Gulp, a flat layer on top draws the rings,
/// the stick and the little effects, and a touch layer feeds the thumb into `DiveSim`.
struct DiveView: View {
    let sim: DiveSim
    /// Called once the reef and its creatures are in (see `DiveStage.onReady`).
    var onReady: () -> Void = {}
    /// How far loading has got, 0 to 1 (see `DiveStage.onProgress`).
    var onProgress: (Double) -> Void = { _ in }
    @State private var stage = DiveStage()
    @AppStorage(DiveView.soundKey) private var soundOn = true
    @Environment(\.scenePhase) private var phase

    static let soundKey = "deepglow.sound"

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RealityView { content in
                    content.camera = .virtual
                    stage.onReady = onReady
                    stage.onProgress = onProgress
                    await stage.load()
                    content.add(stage.root)
                    stage.subscription = content.subscribe(to: SceneEvents.Update.self) { event in
                        MainActor.assumeIsolated {
                            stage.frame(sim: sim, dt: sim.isPaused ? 0 : event.deltaTime)
                        }
                    }
                }
                DiveOverlay(sim: sim)
                    .allowsHitTesting(false)
                TouchSurface(sim: sim)
            }
            .onAppear {
                sim.resize(to: geo.size)
                stage.soundEnabled = soundOn
            }
            .onChange(of: geo.size) { _, size in sim.resize(to: size) }
            .onChange(of: soundOn) { _, on in stage.soundEnabled = on }
            .onChange(of: phase) { _, now in
                if now == .active { stage.resumeSound() } else { stage.pauseSound() }
            }
            .onDisappear {
                // Leaving the game: silence it, and drop the frame subscription, which holds on to the stage.
                stage.pauseSound()
                stage.subscription?.cancel()
                stage.subscription = nil
            }
        }
        .ignoresSafeArea()
    }
}

/// Rings, the stick and effects, drawn flat over the 3D scene in screen points.
private struct DiveOverlay: View {
    let sim: DiveSim
    private static let sparkle = Color(red: 1.00, green: 0.88, blue: 0.54)
    /// #FFC94D, the pitch's gold for seeds.
    private static let seed = Color(red: 1.00, green: 0.79, blue: 0.30)
    /// #ACF9E9, the pitch's seagrass mint.
    private static let seagrass = Color(red: 0.67, green: 0.98, blue: 0.91)
    /// The pufferfish's own light.
    private static let amber = Color(red: 1.00, green: 0.70, blue: 0.28)
    /// The moon jelly's own light.
    private static let jelly = Color(red: 0.66, green: 0.72, blue: 1.00)
    private static let bite = Color(red: 1.00, green: 0.42, blue: 0.36)
    private static let home = Color(red: 1.00, green: 0.90, blue: 0.66)

    /// An eight-pointed burst of light.
    private static func star(at p: CGPoint, size: CGFloat) -> Path {
        var star = Path()
        for i in 0..<4 {
            let a = CGFloat(i) * .pi / 4
            star.move(to: CGPoint(x: p.x + cos(a) * size, y: p.y + sin(a) * size))
            star.addLine(to: CGPoint(x: p.x - cos(a) * size, y: p.y - sin(a) * size))
        }
        return star
    }

    var body: some View {
        TimelineView(.animation) { timeline in
            Canvas { gc, _ in
                // Reading the frame's date ties the drawing to the timeline. Without it SwiftUI can keep the
                // old drawing, and the rings stay where Gulp was instead of following it.
                _ = timeline.date
                guard sim.unit > 0 else { return }
                let g = sim.viewPoint(fromWorld: sim.gulp)

                if sim.gripShown {
                    let z = CGFloat(sim.tuning.pushZone)
                    let disc = Path(ellipseIn: CGRect(x: g.x - z, y: g.y - z, width: z * 2, height: z * 2))
                    gc.fill(disc, with: .color(.white.opacity(0.07)))
                    gc.stroke(disc, with: .color(.white.opacity(0.22)), lineWidth: 1)
                }
                let r = sim.reachRadius
                gc.stroke(Path(ellipseIn: CGRect(x: g.x - r, y: g.y - r, width: r * 2, height: r * 2)),
                          with: .color(.white.opacity(0.16)), style: StrokeStyle(lineWidth: 1.5, dash: [6, 8]))

                // Creatures near Gulp breathe a soft ring in their own colour: something here reacts to you.
                let near = r * 1.6
                let clock = sim.clock
                func hint(_ p: CGPoint, size: CGFloat, color: Color, phase: Double) {
                    let distance = hypot(p.x - g.x, p.y - g.y)
                    guard distance < near else { return }
                    let closeness = min(1, (near - distance) / (near - r * 0.6))
                    let breath = 0.5 + 0.5 * sin(clock * 4 + phase)
                    let s = size * (1 + 0.12 * breath)
                    gc.stroke(Path(ellipseIn: CGRect(x: p.x - s, y: p.y - s, width: s * 2, height: s * 2)),
                              with: .color(color.opacity((0.18 + 0.3 * breath) * closeness)), lineWidth: 2)
                }
                for (i, p) in sim.puffers.enumerated() where p.puff < 0.3 {
                    hint(sim.viewPoint(fromWorld: p.position), size: sim.pufferRadius(0) * 1.7, color: Self.amber, phase: Double(i))
                }
                for (i, horse) in sim.seahorses.enumerated() where sim.clock >= horse.heldUntil && sim.clock >= horse.restUntil && sim.swing == nil {
                    hint(sim.viewPoint(fromWorld: horse.pole), size: sim.touchGrabRadius - sim.radius * 0.6,
                         color: Self.seagrass, phase: Double(i) + 2)
                }
                for (i, jelly) in sim.jellies.enumerated() where jelly.charge > 0.5 {
                    hint(sim.viewPoint(fromWorld: jelly.position), size: sim.jellyRadius * 1.4, color: Self.jelly, phase: Double(i) + 4)
                }

                // A seahorse holding tight shows where Gulp can grab on, fading as it tires.
                for horse in sim.seahorses where sim.clock < horse.heldUntil {
                    let left = min(1, (horse.heldUntil - sim.clock) / 1.5)
                    let p = sim.viewPoint(fromWorld: horse.pole)
                    let z = sim.grabRadius
                    gc.stroke(Path(ellipseIn: CGRect(x: p.x - z, y: p.y - z, width: z * 2, height: z * 2)),
                              with: .color(Self.seagrass.opacity(0.35 * left)),
                              style: StrokeStyle(lineWidth: 2, dash: [3, 9]))
                }
                // Swinging: a bright line of light from Gulp to the seahorse it's holding.
                if let swing = sim.swing {
                    let p = sim.viewPoint(fromWorld: sim.seahorses[swing.index].pole)
                    var tether = Path()
                    tether.move(to: p)
                    tether.addLine(to: g)
                    gc.stroke(tether, with: .color(Self.seagrass.opacity(0.25)), lineWidth: 7)
                    gc.stroke(tether, with: .color(Self.seagrass.opacity(0.8)), lineWidth: 2)
                }

                for effect in sim.effects {
                    let age = CGFloat((sim.clock - effect.start) / effect.duration)
                    switch effect.kind {
                    case .glow:
                        let size = sim.radius + (r - sim.radius) * min(1, age / 0.55)
                        let ring = Path(ellipseIn: CGRect(x: g.x - size, y: g.y - size, width: size * 2, height: size * 2))
                        gc.fill(ring, with: .color(.white.opacity(0.10 * (1 - age))))
                        gc.stroke(ring, with: .color(.white.opacity(0.5 * (1 - age))), lineWidth: 2)
                    case .dart:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let size = sim.radius * (1 - 0.4 * age)
                        gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                  with: .color(.white.opacity(0.35 * (1 - age))), lineWidth: 2)
                    case let .sparkle(chain, gain):
                        let p = sim.viewPoint(fromWorld: effect.position)
                        // The burst is quick; the light it gave floats up a little longer.
                        let burst = min(1, age / 0.4)
                        if burst < 1 {
                            let size = (10 + CGFloat(min(chain, 8)) * 2) * (0.3 + 0.7 * min(1, burst / 0.57))
                            gc.stroke(Self.star(at: p, size: size), with: .color(Self.sparkle.opacity(Double(1 - burst))),
                                      lineWidth: 2)
                        }
                        let fontSize = 13 + CGFloat(min(chain, 8)) * 1.5
                        let label = Text(String(format: "+%.0f%%", gain * 100))
                            .font(.system(size: fontSize, weight: .heavy, design: .rounded))
                            .foregroundStyle(Self.sparkle.opacity(Double(1 - age * age)))
                        gc.draw(label, at: CGPoint(x: p.x, y: p.y - 14 - 34 * age))
                    case .bounce:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let size = sim.pufferRadius(1) * (1 + 0.6 * age)
                        gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                  with: .color(.white.opacity(0.6 * (1 - age))), lineWidth: 3)
                    case .puff:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let size = sim.pufferRadius(age)
                        gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                  with: .color(Self.sparkle.opacity(0.5 * (1 - age))), lineWidth: 2)
                    case .grab, .release:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let size = 8 + 22 * age
                        gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                  with: .color(Self.seagrass.opacity(0.8 * (1 - age))), lineWidth: 2)
                    case .seed:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let burst = min(1, age / 0.5)
                        if burst < 1 {
                            gc.stroke(Self.star(at: p, size: 18 + 30 * burst), with: .color(Self.seed.opacity(1 - burst)),
                                      lineWidth: 3)
                        }
                        let label = Text("Glowseed")
                            .font(.system(size: 17, weight: .heavy, design: .rounded))
                            .foregroundStyle(Self.seed.opacity(Double(1 - age * age)))
                        gc.draw(label, at: CGPoint(x: p.x, y: p.y - 24 - 30 * age))
                    case let .jelly(gain):
                        let p = sim.viewPoint(fromWorld: effect.position)
                        let size = sim.jellyRadius * (1 + 0.8 * age)
                        gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                  with: .color(Self.jelly.opacity(0.7 * (1 - age))), lineWidth: 3)
                        if gain > 0.004 {
                            let label = Text(String(format: "+%.0f%%", gain * 100))
                                .font(.system(size: 17, weight: .heavy, design: .rounded))
                                .foregroundStyle(Self.jelly.opacity(Double(1 - age * age)))
                            gc.draw(label, at: CGPoint(x: p.x, y: p.y - 20 - 34 * age))
                        }
                    case .lamp:
                        let p = sim.viewPoint(fromWorld: effect.position)
                        for k in 0..<3 {
                            let a = max(0, min(1, age * 1.4 - CGFloat(k) * 0.2))
                            guard a > 0, a < 1 else { continue }
                            let size = sim.lampRadius * (1 + 3 * a)
                            gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                      with: .color(Self.sparkle.opacity(0.6 * (1 - a))), lineWidth: 3)
                        }
                    case let .bite(loss):
                        // Snapped jaws round Gulp, and the light it lost.
                        for k in 0..<2 {
                            let a = max(0, min(1, age * 1.6 - CGFloat(k) * 0.25))
                            guard a > 0, a < 1 else { continue }
                            let size = sim.radius * (2.2 - 1.2 * a)
                            gc.stroke(Path(ellipseIn: CGRect(x: g.x - size, y: g.y - size, width: size * 2, height: size * 2)),
                                      with: .color(Self.bite.opacity(0.8 * (1 - a))), lineWidth: 3)
                        }
                        let label = Text(String(format: "−%.0f%%", loss * 100))
                            .font(.system(size: 20, weight: .heavy, design: .rounded))
                            .foregroundStyle(Self.bite.opacity(Double(1 - age * age)))
                        gc.draw(label, at: CGPoint(x: g.x, y: g.y - sim.radius - 18 - 30 * age))
                    case let .home(_, banked):
                        // The glowseeds it brings home float up from the opening.
                        let p = sim.viewPoint(fromWorld: effect.position)
                        for k in 0..<3 {
                            let a = max(0, min(1, age * 1.6 - CGFloat(k) * 0.2))
                            guard a > 0, a < 1 else { continue }
                            let size = sim.homeRadius * (1 + 2.5 * a)
                            gc.stroke(Path(ellipseIn: CGRect(x: p.x - size, y: p.y - size, width: size * 2, height: size * 2)),
                                      with: .color(Self.home.opacity(0.7 * (1 - a))), lineWidth: 3)
                        }
                        if banked > 0 {
                            let label = Text("+\(banked) glowseeds")
                                .font(.system(size: 20, weight: .heavy, design: .rounded))
                                .foregroundStyle(Self.seed.opacity(Double(1 - age * age)))
                            gc.draw(label, at: CGPoint(x: p.x, y: p.y - 30 - 60 * age))
                        }
                    case .deeper, .ink, .swallow, .spit:
                        // Drawn in 3D: the ink cloud, and the eel's gulp and spit.
                        break
                    case .bump:
                        let size = sim.radius * (1 + 0.3 * age)
                        gc.stroke(Path(ellipseIn: CGRect(x: g.x - size, y: g.y - size, width: size * 2, height: size * 2)),
                                  with: .color(Color(red: 1, green: 0.55, blue: 0.4).opacity(Double(0.8 * (1 - age)))),
                                  lineWidth: 3)
                    }
                }

                // Over each open way home: "Home", and chevrons drifting up.
                for (i, home) in sim.course.homes.enumerated() where sim.homeIsOpen(i) {
                    let p = sim.viewPoint(fromWorld: home)
                    let label = Text("Home")
                        .font(.system(size: 15, weight: .heavy, design: .rounded))
                        .foregroundStyle(Self.home)
                    gc.draw(label, at: CGPoint(x: p.x, y: p.y + sim.homeRadius + 16))
                    for k in 0..<2 {
                        let t = CGFloat((sim.clock * 0.9 + Double(k) * 0.5).truncatingRemainder(dividingBy: 1))
                        let y = p.y - sim.homeRadius - 8 - 26 * t
                        var chevron = Path()
                        chevron.move(to: CGPoint(x: p.x - 9, y: y + 5))
                        chevron.addLine(to: CGPoint(x: p.x, y: y - 4))
                        chevron.addLine(to: CGPoint(x: p.x + 9, y: y + 5))
                        gc.stroke(chevron, with: .color(Self.home.opacity(Double(0.9 * (1 - t)))),
                                  style: StrokeStyle(lineWidth: 3, lineCap: .round, lineJoin: .round))
                    }
                }

                if let stick = sim.stick {
                    let s = TouchTrack.stickRadius
                    gc.stroke(Path(ellipseIn: CGRect(x: stick.anchor.x - s, y: stick.anchor.y - s, width: s * 2, height: s * 2)),
                              with: .color(.white.opacity(0.18)), lineWidth: 2)
                    let knob = Path(ellipseIn: CGRect(x: stick.thumb.x - 14, y: stick.thumb.y - 14, width: 28, height: 28))
                    gc.fill(knob, with: .color(.white.opacity(0.12)))
                    gc.stroke(knob, with: .color(.white.opacity(0.18)), lineWidth: 2)
                }
            }
        }
    }
}

/// Hands every finger on the glass to the sim, with UIKit's timestamps.
private struct TouchSurface: UIViewRepresentable {
    let sim: DiveSim

    func makeUIView(context: Context) -> TouchView {
        let view = TouchView()
        view.sim = sim
        view.isMultipleTouchEnabled = true
        view.backgroundColor = .clear
        return view
    }

    func updateUIView(_ view: TouchView, context: Context) {
        view.sim = sim
    }

    final class TouchView: UIView {
        var sim: DiveSim?
        override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) { sim?.touchesBegan(touches, in: self) }
        override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) { sim?.touchesMoved(touches, in: self) }
        override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { sim?.touchesEnded(touches, in: self) }
        override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { sim?.touchesCancelled(touches) }
    }
}
