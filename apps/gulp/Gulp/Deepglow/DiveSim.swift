import CoreGraphics
import Foundation
import UIKit

/// The rules of one dive, with no drawing: drag to swim, flick to dart, tap to glow.
/// Light drains; sea sparkle refills it, more when collected in a chain of darts.
///
/// World units are points with y going negative as you dive, the same as `Course`.
/// The renderer reads this every frame; nothing here knows about SpriteKit or RealityKit.
@MainActor
final class DiveSim {
    /// A short-lived effect for the renderer to show, in world points.
    struct Effect {
        enum Kind {
            case glow, dart, bump
            /// `gain` is the light it gave, as a fraction of a full belly.
            case sparkle(chain: Int, gain: Double)
            /// Gulp bounced off a puffed pufferfish (at `position`, the puffer).
            case bounce
            /// A pufferfish puffed up (at `position`).
            case puff
            /// Gulp grabbed a seahorse (at `position`, the pole), or let go of it.
            case grab, release
            case seed
            /// Gulp bounced off a moon jelly (at `position`, the jelly), taking `gain` of its light.
            case jelly(gain: Double)
            /// Gulp woke a zone lamp (at `position`) and its light is full again.
            case lamp
            /// Gulp swam into a lamp's way home (at `position`, the opening) carrying `seeds` glowseeds,
            /// which bank as `banked` once multiplied by the lamps passed. The dive ends.
            case home(seeds: Int, banked: Int)
            /// Gulp swam on down past a lamp, so its way home closed (at `position`, the opening).
            case deeper
            /// An anglerfish bit Gulp (at `position`, Gulp), taking `loss` of its light.
            case bite(loss: Double)
            /// An octopus squirted ink and let go of its boulder (at `position`, the octopus).
            case ink
            /// A gulper eel swallowed Gulp (at `position`, its mouth), or spat it out.
            case swallow, spit
        }
        let kind: Kind
        let position: CGPoint
        let start: TimeInterval
        let duration: TimeInterval
    }

    /// A pufferfish: it hovers near home, and puffs up into a bumper when lit.
    struct Puffer {
        let home: CGPoint
        var position: CGPoint
        /// Puffed until this time on the sim clock.
        var puffedUntil: TimeInterval = -1
        /// 0 calm to 1 fully puffed, quick to puff and slow to go down.
        var puff: CGFloat = 0
        /// So neighbours don't drift in step.
        let phase: Double
    }

    /// A seahorse on its seagrass: it holds tight when lit, and Gulp can swing round it.
    struct Seahorse {
        let pole: CGPoint
        let base: CGPoint
        /// Holding tight until this time on the sim clock.
        var heldUntil: TimeInterval = -1
        /// After a swing it rests until this time, so it can't catch Gulp again straight away.
        var restUntil: TimeInterval = -1
    }

    /// A moon jelly: it drifts, drifts toward a glow, and is a trampoline that gives light when it's glowing.
    struct Jelly {
        let home: CGPoint
        var position: CGPoint
        /// How much light it has to give, 0 to 1. It glows again slowly after giving it.
        var charge: CGFloat = 1
        /// Drifting toward Gulp's glow until this time on the sim clock.
        var drawnUntil: TimeInterval = -1
        /// How far it has drifted from home, so it drifts back from there.
        var offset: CGVector = .zero
        let phase: Double
    }

    /// A deep-sea anglerfish. It doesn't move; its lure looks just like a sparkle, and if Gulp swims into the
    /// lure it bites, takes some light, and goes dark for a while.
    struct Angler {
        let body: CGPoint
        /// +1 facing right, -1 left.
        let facing: CGFloat
        let lure: CGPoint
        let mouth: CGPoint
        /// The lure is dark (and harmless) until this time on the sim clock, after a bite.
        var darkUntil: TimeInterval = -1
        /// Lit up by Gulp's glow until this time, so the fish behind the lure shows.
        var revealedUntil: TimeInterval = -1
        var bitAt: TimeInterval = -100
    }

    /// An octopus on a shelf, holding the boulder that plugs a gap. Touch it or glow near it and it squirts
    /// ink, lets go and hides: the boulder rolls down through the gap and the short way down opens.
    struct Octopus {
        /// Where it sits on its shelf, and its middle, which Gulp touches.
        let body: CGPoint
        let centre: CGPoint
        let facing: CGFloat
        let boulderHome: CGPoint
        let via: CGPoint
        let rest: CGPoint
        /// Where the boulder is now.
        var boulder: CGPoint
        /// When it let go, on the sim clock. Nil while it holds on.
        var releasedAt: TimeInterval?
    }

    /// A gulper eel hanging with its huge mouth open. Swim in and it swallows Gulp, then spits it out like a
    /// cannon along `shot`. Then it rests a while with its mouth shut.
    struct Gulper {
        let mouth: CGPoint
        let facing: CGFloat
        let shot: CGVector
        var swallowedAt: TimeInterval = -100
        var spatAt: TimeInterval = -100
        var restUntil: TimeInterval = -1
    }

    /// Gulp swinging round a seahorse.
    struct Swing {
        let index: Int
        let radius: CGFloat
        /// Where Gulp is round the pole, in radians (world y up).
        var angle: CGFloat
        /// +1 anticlockwise, -1 clockwise.
        let spin: CGFloat
        let speed: CGFloat
        /// How far it has swung so far, in radians.
        var turned: CGFloat = 0

        /// The direction Gulp is moving.
        var tangent: CGVector { CGVector(dx: -sin(angle) * spin, dy: cos(angle) * spin) }
    }

    let model: DeepglowModel
    let tuningStore: TuningStore
    var tuning: Tuning { tuningStore.value }

    // Layout, from the screen width
    private(set) var viewSize: CGSize = .zero
    var unit: CGFloat { viewSize.width }
    var radius: CGFloat { unit * 0.1 }
    var reachRadius: CGFloat { unit * 0.3 }
    var lampRadius: CGFloat { unit * 0.16 }
    /// The way home's opening. Gulp goes home when its middle is inside.
    var homeRadius: CGFloat { unit * 0.12 }

    /// Whether lamp `i`'s way home is open: the lamp is awake and Gulp hasn't swum on past it.
    func homeIsOpen(_ i: Int) -> Bool {
        i < homesClosed.count && !homesClosed[i] && lampsWoken[i]
    }
    /// A pufferfish's size: small and calm, or a big spiky ball.
    func pufferRadius(_ puff: CGFloat) -> CGFloat { unit * (0.06 + 0.05 * puff) }
    /// How near a lit seahorse Gulp must pass to grab on.
    var grabRadius: CGFloat { unit * 0.36 }
    /// How near an unlit seahorse Gulp must pass to grab on: touching it.
    var touchGrabRadius: CGFloat { radius + unit * 0.1 }
    /// A moon jelly's bell, as a circle.
    var jellyRadius: CGFloat { unit * 0.085 }
    /// An anglerfish's body, as a circle round its middle.
    var anglerRadius: CGFloat { unit * 0.12 }
    /// How near the lure Gulp's middle must come for the anglerfish to bite.
    var biteRadius: CGFloat { radius + unit * 0.04 }
    /// Where the lure and the mouth sit from the body's middle, in screen widths, facing right.
    static let lureOffset = CGVector(dx: 0.27, dy: 0.32)
    static let mouthOffset = CGVector(dx: 0.16, dy: 0.01)
    /// The fish's shape, as circles from the body's middle in screen widths, facing right: head, middle and
    /// tail, measured from the model so Gulp can't pass through any part you can see.
    static let anglerShape: [(offset: CGVector, radius: CGFloat)] = [
        (CGVector(dx: 0.07, dy: 0.03), 0.105), (CGVector(dx: -0.07, dy: 0.04), 0.085), (CGVector(dx: -0.2, dy: 0.04), 0.06)]
    /// How near the open mouth Gulp's middle must come for the jaws to snap, as well as at the lure.
    var mouthBiteRadius: CGFloat { radius + unit * 0.03 }
    /// An octopus's boulder, as a circle.
    var boulderRadius: CGFloat { unit * Course.boulderRadius }
    /// How near an octopus's middle Gulp must come to startle it.
    var octopusTouch: CGFloat { radius + unit * 0.08 }
    /// Seconds a let-go boulder takes to roll down through the gap and settle.
    static let boulderRoll: TimeInterval = 1.2
    /// How near a gulper's open mouth Gulp's middle must come to be swallowed.
    var gulpRadius: CGFloat { radius + unit * 0.1 }
    /// Seconds Gulp spends in the pouch, and how long the eel rests with its mouth shut after spitting.
    static let swallowTime: TimeInterval = 0.6
    static let gulperRest: TimeInterval = 4
    /// How hard a gulper spits Gulp out, and how long it flies before the water slows it: a strong dart.
    static let spitSpeed: CGFloat = 1000
    static let spitTime: Double = 0.4
    /// Where a swallowed Gulp sits in the pouch, from the mouth, in screen widths, facing right.
    static let pouchOffset = CGVector(dx: -0.058, dy: -0.044)

    /// How far a gulper has turned round its mouth to aim its spit, in radians: it turns as it swallows and
    /// back after it spits. The renderer turns the eel by the same angle, so Gulp stays in its pouch.
    static func turn(of g: Gulper, at clock: TimeInterval) -> CGFloat {
        let aim = atan2(g.shot.dy, g.shot.dx * g.facing)
        func ease(_ x: Double) -> CGFloat { let k = CGFloat(min(1, max(0, x))); return k * k * (3 - 2 * k) }
        let sinceSwallow = clock - g.swallowedAt, sinceSpit = clock - g.spatAt
        if g.swallowedAt > g.spatAt { return aim * ease(sinceSwallow / swallowTime * 1.3) }
        return sinceSpit < 1.6 ? aim * (1 - ease((sinceSpit - 0.2) / 1.4)) : 0
    }

    // What the renderer draws
    private(set) var course = Course()
    /// Goes up by one for every new dive, so the renderer knows to rebuild the reef.
    private(set) var diveID = 0
    /// Goes up by one for every new reef, but not when a level is retried on the same reef, so the rocks
    /// and fungi are drawn the same.
    private(set) var reefID = 0
    private(set) var gulp = CGPoint.zero
    private(set) var velocity = CGVector.zero
    private(set) var light: Double = 1
    private(set) var collected: [Bool] = []
    private(set) var puffers: [Puffer] = []
    private(set) var seahorses: [Seahorse] = []
    private(set) var seedsTaken: [Bool] = []
    private(set) var jellies: [Jelly] = []
    private(set) var anglers: [Angler] = []
    private(set) var octopi: [Octopus] = []
    private(set) var gulpers: [Gulper] = []
    /// The gulper eel Gulp is inside, if any. It's spat out after `swallowTime`.
    private(set) var swallowed: Int?
    /// Whether this dive has shown the hint to glow at an octopus, the first time Gulp bumps its boulder.
    private var octopusHinted = false
    /// How hard Gulp is stirring plankton right now, 0 (none, or still) to 1 (darting through a thick cloud).
    /// Smoothed, so it glows up and dies away.
    private(set) var stir: CGFloat = 0
    /// Which zone lamps Gulp has woken this dive.
    private(set) var lampsWoken: [Bool] = []
    /// Which ways home have closed behind Gulp, because it swam on down. One per lamp but the last.
    private(set) var homesClosed: [Bool] = []
    /// The way home Gulp swam into, if it did; it then rides up and out.
    private(set) var homeTaken: Int?
    private(set) var swing: Swing?
    private(set) var cameraY: CGFloat = 0
    private(set) var lampReached = false
    private(set) var effects: [Effect] = []
    /// The floating stick, in view points, while the thumb is swimming.
    private(set) var stick: (anchor: CGPoint, thumb: CGPoint)?
    private(set) var gripShown = false
    /// Where Gulp is trying to go: the thumb, or a dart. Nil while it glides or gets knocked about.
    var steer: CGVector? { swing?.tangent ?? (dartTimer > 0 ? dartDirection : swim) }
    private(set) var clock: TimeInterval = 0
    /// Set while the tuning sheet is open: time stands still.
    var isPaused = false

    // Dive state
    private var playing = false
    /// The clock and the light drain wait for the first touch, so reading the screen costs nothing.
    private var started = false
    private var collides = true
    private var chain = 0
    /// Light the current chain has given so far.
    private var chainLight: Double = 0
    private var slowTime: Double = 0
    /// Seconds before Gulp can grab a seahorse again, after letting go.
    private var grabCooldown: Double = 0
    private var bounceCooldown: Double = 0
    /// The pufferfish Gulp bounced off during this frame's move, if any.
    private var bouncedOff: Int?
    /// The jelly Gulp bounced off during this frame's move, if any.
    private var bouncedJelly: Int?
    private var dartTimer: Double = 0
    /// Seconds Gulp has been inside a way home. It goes home at `homeHold`.
    private var homeTime: Double = 0
    private static let homeHold: Double = 0.25
    private var dartDirection = CGVector.zero
    private var bumpCooldown: Double = 0
    private var swim: CGVector?
    private var elapsed: Double = 0
    private var stats = RunStats()
    private var track: (touch: UITouch, state: TouchTrack)?
    /// From where the thumb landed to Gulp, when it landed.
    private var pushOffset: CGVector?
    /// The hardest hit this frame, as the speed Gulp was moving into the rock.
    private var hardestHit: CGFloat = 0

    private static let restitution: CGFloat = 0.35
    /// Seconds a seahorse rests after a swing before it can catch Gulp again.
    private static let seahorseRest: TimeInterval = 2.5

    private let softTap = UIImpactFeedbackGenerator(style: .soft)
    private let lightTap = UIImpactFeedbackGenerator(style: .light)
    private let hardTap = UIImpactFeedbackGenerator(style: .rigid)

    init(model: DeepglowModel, tuning: TuningStore) {
        self.model = model
        self.tuningStore = tuning
    }

    // MARK: Camera

    /// The world point at the centre of the screen.
    var cameraCenter: CGPoint { CGPoint(x: unit / 2, y: cameraY) }

    func worldPoint(fromView p: CGPoint) -> CGPoint {
        CGPoint(x: cameraCenter.x + p.x - viewSize.width / 2, y: cameraCenter.y - (p.y - viewSize.height / 2))
    }

    func viewPoint(fromWorld p: CGPoint) -> CGPoint {
        CGPoint(x: p.x - cameraCenter.x + viewSize.width / 2, y: viewSize.height / 2 - (p.y - cameraCenter.y))
    }

    /// Progress from the surface to the last lamp, 0 to 1.
    var progress: CGFloat { min(1, max(0, -gulp.y / max(1, -course.lamp.y))) }
    /// Daylight left where the camera is: 1 at the surface, 0 from the midnight zone down.
    var daylight: Double { course.sections.isEmpty ? 1 : course.daylight(at: cameraY) }
    var zone: Zone { course.section(at: gulp.y).zone }

    // MARK: Dive

    /// Call whenever the view's size is known or changes; a new width starts a new dive.
    func resize(to size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let widthChanged = abs(size.width - viewSize.width) > 1
        viewSize = size
        if widthChanged { newDive() }
    }

    /// Builds a freshly shuffled zone and puts Gulp at the top with a full belly.
    /// A new dive on a new reef, from the surface (or the tuning sheet's start zone).
    func newDive() { newDive(from: nil, sameReef: false) }

    /// Tries a level again: the same reef, starting just under the lamp before it, with full light.
    func retry(level: Int) { newDive(from: level, sameReef: true) }

    /// A new reef, starting at a lamp woken before (0 is the surface).
    func start(at level: Int) { newDive(from: level, sameReef: false) }

    private func newDive(from level: Int?, sameReef: Bool) {
        guard unit > 0 else { return }
        if !sameReef || course.lamps.isEmpty {
            course = Course.make(twilight: Int(tuning.twilightChunks.rounded()), midnight: Int(tuning.midnightChunks.rounded()),
                                 width: unit, sparkleKept: tuning.deepSparkle)
            reefID += 1
        }
        collected = Array(repeating: false, count: course.sparkles.count)
        puffers = course.puffers.enumerated().map { Puffer(home: $1, position: $1, phase: Double($0) * 2.1) }
        seahorses = course.seahorses.map { Seahorse(pole: $0.pole, base: $0.base) }
        seedsTaken = Array(repeating: false, count: course.seeds.count)
        jellies = course.jellies.enumerated().map { Jelly(home: $1, position: $1, phase: Double($0) * 1.3) }
        anglers = course.anglers.map { a in
            Angler(body: a.body, facing: a.facing,
                   lure: CGPoint(x: a.body.x + a.facing * unit * Self.lureOffset.dx, y: a.body.y + unit * Self.lureOffset.dy),
                   mouth: CGPoint(x: a.body.x + a.facing * unit * Self.mouthOffset.dx, y: a.body.y + unit * Self.mouthOffset.dy))
        }
        octopi = course.octopi.map { o in
            Octopus(body: o.body, centre: CGPoint(x: o.body.x, y: o.body.y + unit * 0.07), facing: o.facing,
                    boulderHome: o.boulder, via: o.via, rest: o.rest, boulder: o.boulder)
        }
        gulpers = course.gulpers.map { Gulper(mouth: $0.mouth, facing: $0.facing, shot: $0.shot) }
        swallowed = nil
        octopusHinted = false
        lampsWoken = Array(repeating: false, count: course.lamps.count)
        homesClosed = Array(repeating: false, count: course.homes.count)
        homeTaken = nil
        homeTime = 0
        stir = 0
        swing = nil
        grabCooldown = 0
        bounceCooldown = 0
        gulp = CGPoint(x: unit / 2, y: -unit * 0.5)
        // Starting deeper: just under that zone's lamp, the lamps above already woken.
        let start = min(level ?? tuning.startZone, course.lamps.count - 1)
        if start > 0 {
            gulp = CGPoint(x: unit / 2, y: course.lamps[start - 1].y - lampRadius - radius * 1.5)
            // The lamps above are already awake, and their ways home shut: this dive starts here.
            for i in 0..<start { lampsWoken[i] = true }
            for i in 0..<min(start, homesClosed.count) { homesClosed[i] = true }
        }
        velocity = .zero
        light = 1
        chain = 0
        chainLight = 0
        slowTime = 0
        dartTimer = 0
        bumpCooldown = 0
        swim = nil
        track = nil
        pushOffset = nil
        stick = nil
        gripShown = false
        effects = []
        elapsed = 0
        stats = RunStats()
        stats.startLevel = start
        stats.levelsDone = start
        playing = true
        started = false
        collides = true
        lampReached = false
        cameraY = gulp.y - viewSize.height * tuning.cameraLead
        diveID += 1
        model.reset()
        model.levelsDone = start
    }

    // MARK: Frame

    func step(_ rawDt: Double) {
        guard unit > 0 else { return }
        let dt = min(1.0 / 30, max(0, rawDt))
        clock += dt
        if playing {
            play(dt)
        } else {
            move(dt)
        }
        let target = gulp.y - viewSize.height * tuning.cameraLead
        cameraY += (target - cameraY) * min(1, 6 * dt)
        effects.removeAll { clock - $0.start > $0.duration }
        stirPlankton(dt)
    }

    /// How thick the plankton is at `point`, 0 outside every cloud to 1 at a cloud's middle.
    func planktonDensity(at point: CGPoint) -> CGFloat {
        var density: CGFloat = 0
        for cloud in course.plankton {
            let d = point.distance(to: cloud.centre)
            guard d < cloud.radius else { continue }
            let t = 1 - d / cloud.radius
            density = max(density, t * t * (3 - 2 * t))
        }
        return density
    }

    /// Swimming through plankton stirs it into light. Plankton flashes when something moves through it, so
    /// stirring it near an anglerfish shows the fish, the same as a glow but free.
    private func stirPlankton(_ dt: Double) {
        let target = planktonDensity(at: gulp) * min(1, velocity.length / 520)
        let rate: CGFloat = target > stir ? 10 : 2.5
        stir += (target - stir) * min(1, rate * CGFloat(dt))
        guard stir > 0.3 else { return }
        for i in anglers.indices where anglers[i].body.distance(to: gulp) <= reachRadius + anglerRadius * 2 {
            anglers[i].revealedUntil = max(anglers[i].revealedUntil, clock + 0.8)
        }
    }

    private func play(_ dt: Double) {
        if started { elapsed += dt }
        updateCreatures(dt)
        // Inside a gulper eel: held in the pouch, then spat out.
        if let i = swallowed {
            let g = gulpers[i]
            if clock - g.swallowedAt >= Self.swallowTime {
                spit(i)
            } else {
                // In the pouch, which swings round the mouth as the eel turns to aim.
                let a = Self.turn(of: g, at: clock), p = Self.pouchOffset
                gulp = CGPoint(x: g.mouth.x + g.facing * (p.dx * cos(a) - p.dy * sin(a)) * unit,
                               y: g.mouth.y + (p.dx * sin(a) + p.dy * cos(a)) * unit)
                velocity = .zero
                if started { spend(tuning.drainPerSecond * drainScale * dt) }
                return
            }
        }
        // Where a swing wants Gulp to be at the end of this frame.
        var swingTarget: CGPoint?
        if var s = swing {
            let pole = seahorses[s.index].pole
            let step = s.speed / s.radius * CGFloat(dt)
            s.angle += step * s.spin
            s.turned += step
            swing = s
            let target = CGPoint(x: pole.x + cos(s.angle) * s.radius, y: pole.y + sin(s.angle) * s.radius)
            velocity = CGVector(dx: (target.x - gulp.x) / CGFloat(dt), dy: (target.y - gulp.y) / CGFloat(dt))
            swingTarget = target
        } else {
            var v = velocity
            if dartTimer > 0 {
                dartTimer -= dt
                v = v * CGFloat(exp(-tuning.waterDrag * 0.25 * dt))
            } else if let swim {
                let k = CGFloat(min(1, tuning.swimResponse * dt))
                v.dx += (swim.dx * tuning.swimSpeed - v.dx) * k
                v.dy += (swim.dy * tuning.swimSpeed - v.dy) * k
            } else {
                v = v * CGFloat(exp(-tuning.waterDrag * dt))
            }
            velocity = v
        }
        hardestHit = 0
        bouncedOff = nil
        bouncedJelly = nil
        move(dt)
        if let s = swing, let swingTarget {
            if gulp.distance(to: swingTarget) > radius * 0.4 {
                // Something got in the way: drop off and let the rock or puffer have its say.
                swing = nil
                grabCooldown = 0.5
                seahorses[s.index].restUntil = clock + Self.seahorseRest
            } else if Double(s.turned) >= tuning.swingTurns * 2 * .pi {
                letGo(of: s, boost: 1.15)
            } else {
                velocity = s.tangent * s.speed
            }
        }
        if let i = bouncedOff { bounced(off: i) }
        if let i = bouncedJelly { bounced(offJelly: i) }
        if hardestHit > 0 { bumped(at: hardestHit) }
        if swing == nil { grabSeahorse() }
        collectSeeds()
        meetCreatures()
        checkAnglers()
        touchOctopi()
        checkGulpers()

        let speed = Double(velocity.length)
        if started { spend(tuning.drainPerSecond * drainScale * dt) }
        bumpCooldown -= dt
        bounceCooldown -= dt
        grabCooldown -= dt

        if chain > 0 {
            if speed < tuning.chainSpeed {
                slowTime += dt
                if slowTime > tuning.chainGrace { endChain() }
            } else {
                slowTime = 0
            }
        }
        collectSparkles(speed: speed)

        // A lamp wakes when Gulp comes into its glow or passes below it, so swimming past at the side still counts.
        for (i, lamp) in course.lamps.enumerated() where playing && !lampsWoken[i]
            && (gulp.distance(to: lamp) < lampRadius * 2.5 || gulp.y < lamp.y) {
            wakeLamp(i)
        }
        checkHomes(dt)
        if playing, light <= 0 {
            finish(.outOfLight)
        }
        guard playing else { return }

        let depth = Int(course.metres(at: gulp.y).rounded())
        if model.zone != zone.name { model.zone = zone.name }
        if model.depth != depth { model.depth = depth }
        if model.chain != chain { model.chain = chain }
        if model.chainLight != chainLight { model.chainLight = chainLight }
        if abs(model.light - light) > 0.005 { model.light = light }
    }

    /// The way home beside each lamp: swim in and Gulp goes home with its glowseeds, multiplied by the lamps
    /// woken this dive. Swim on down into the next zone and it closes behind you.
    private func checkHomes(_ dt: Double) {
        guard playing else { return }
        var open = false
        var inside = false
        for (i, home) in course.homes.enumerated() where !homesClosed[i] {
            // Gulp goes home by swimming into the heart of the opening and staying a moment, not mid-dart.
            // Brushing the edge, or darting or swimming straight through, doesn't end the dive by accident.
            if gulp.distance(to: home) < homeRadius * 0.6, dartTimer <= 0 {
                if !lampsWoken[i] { wakeLamp(i) }
                inside = true
                homeTime += dt
                if homeTime >= Self.homeHold {
                    goHome(at: i)
                    return
                }
            }
            guard lampsWoken[i] else { continue }
            // Well into the next zone: the choice is made. A dart past the lamp still has time to turn back.
            if gulp.y < course.lamps[i].y - unit * 1.2 {
                homesClosed[i] = true
                effects.append(Effect(kind: .deeper, position: home, start: clock, duration: 1))
                print("[Deepglow] Deeper past lamp \(i + 1), carrying \(stats.seeds) seeds")
            } else {
                open = true
            }
        }
        if !inside { homeTime = 0 }
        if model.homeOpen != open { model.homeOpen = open }
    }

    private func goHome(at i: Int) {
        let home = course.homes[i]
        homesClosed[i] = true
        homeTaken = i
        let banked = stats.seeds * stats.lamps
        effects.append(Effect(kind: .home(seeds: stats.seeds, banked: banked), position: home, start: clock, duration: 2.5))
        if tuning.haptics { hardTap.impactOccurred(intensity: 1) }
        finish(.home)
        // Up the current and out: through the rocks, quick.
        gulp = home
        velocity = CGVector(dx: 0, dy: 900)
    }

    private func endChain() {
        chain = 0
        chainLight = 0
    }

    /// Light drains faster the deeper the zone: the twilight half way to the midnight rate.
    private var drainScale: Double {
        switch zone {
        case .sunlit: 1
        case .twilight: (1 + tuning.deepDrain) / 2
        case .midnight: tuning.deepDrain
        }
    }

    /// A zone lamp: it wakes and fills Gulp's light. The last one ends the dive.
    private func wakeLamp(_ i: Int) {
        lampsWoken[i] = true
        stats.lamps += 1
        stats.levelsDone = max(stats.levelsDone, i + 1)
        model.levelsDone = stats.levelsDone
        model.multiplier = stats.lamps
        model.lampsReached = max(model.lampsReached, i + 1)
        if i == course.lamps.count - 1 {
            finish(.bottom)
            return
        }
        light = 1
        effects.append(Effect(kind: .lamp, position: course.lamps[i], start: clock, duration: 1.2))
        model.completeLevel(i + 1)
        print("[Deepglow] Level \(i + 1) complete at \(String(format: "%.0f", elapsed)) s")
        model.live = stats
        if tuning.haptics { hardTap.impactOccurred(intensity: 0.8) }
    }

    // MARK: Creatures

    private func updateCreatures(_ dt: Double) {
        for i in puffers.indices {
            var p = puffers[i]
            let target: CGFloat = clock < p.puffedUntil ? 1 : 0
            // Puffing is a gulp of water, quick; letting it out is slow.
            let rate = target > p.puff ? 14.0 : 2.5
            p.puff += (target - p.puff) * CGFloat(min(1, rate * dt))
            // A lazy drift round home, which stops while puffed.
            let t = clock * 0.6 + p.phase
            let drift = 1 - p.puff
            p.position = CGPoint(x: p.home.x + CGFloat(sin(t)) * unit * 0.05 * drift,
                                 y: p.home.y + CGFloat(sin(t * 1.7)) * unit * 0.015 * drift)
            puffers[i] = p
        }
        for i in jellies.indices {
            var j = jellies[i]
            j.charge = min(1, j.charge + CGFloat(dt / max(1, tuning.jellyRecharge)))
            if clock < j.drawnUntil {
                // Drawn toward the glow, slowly, as a jelly can.
                let toward = CGVector(dx: gulp.x - j.position.x, dy: gulp.y - j.position.y)
                if toward.length > radius + jellyRadius {
                    let step = toward.normalized * (unit * 0.16 * CGFloat(dt))
                    j.offset = CGVector(dx: j.offset.dx + step.dx, dy: j.offset.dy + step.dy)
                }
            } else {
                j.offset = j.offset * CGFloat(exp(-0.25 * dt))
            }
            // A slow bob, as the bell pulses.
            let t = clock * 0.8 + j.phase
            j.position = CGPoint(x: j.home.x + j.offset.dx + CGFloat(sin(t * 0.7)) * unit * 0.03,
                                 y: j.home.y + j.offset.dy + CGFloat(sin(t)) * unit * 0.025)
            jellies[i] = j
        }
        // A let-go boulder rolls down through the gap and onto the ledge below, slow to start and to settle.
        for i in octopi.indices {
            guard let at = octopi[i].releasedAt else { continue }
            let t = CGFloat(min(1, (clock - at) / Self.boulderRoll))
            let s = t * t * (3 - 2 * t)
            let a = octopi[i].boulderHome, b = octopi[i].via, c = octopi[i].rest
            let u = 1 - s
            octopi[i].boulder = CGPoint(x: u * u * a.x + 2 * u * s * b.x + s * s * c.x,
                                        y: u * u * a.y + 2 * u * s * b.y + s * s * c.y)
        }
    }

    /// Bounced off a moon jelly: like a dart, and if it's glowing, some of its light comes too.
    private func bounced(offJelly index: Int) {
        let direction = velocity.normalized
        dartTimer = 0.3
        dartDirection = direction
        slowTime = 0
        guard bounceCooldown <= 0 else { return }
        bounceCooldown = 0.2
        let gain = min(1 - light, tuning.jellyRefill * Double(jellies[index].charge))
        light += gain
        if chain > 0 { chainLight += gain }
        jellies[index].charge = 0
        stats.jellies += 1
        model.live = stats
        effects.append(Effect(kind: .jelly(gain: gain), position: jellies[index].position, start: clock, duration: 0.9))
        if tuning.haptics { softTap.impactOccurred(intensity: 1) }
    }

    /// Bounced off a puffed pufferfish: no light lost, the chain lives on, and Gulp flies off like a dart.
    private func bounced(off index: Int) {
        let direction = velocity.normalized
        dartTimer = 0.3
        dartDirection = direction
        slowTime = 0
        guard bounceCooldown <= 0 else { return }
        bounceCooldown = 0.2
        stats.bounces += 1
        model.live = stats
        effects.append(Effect(kind: .bounce, position: puffers[index].position, start: clock, duration: 0.4))
        if tuning.haptics { lightTap.impactOccurred(intensity: 1) }
    }

    /// Passing close by a seahorse that's holding tight, fast enough, Gulp grabs on and swings round it.
    private func grabSeahorse() {
        guard playing, grabCooldown <= 0 else { return }
        let speed = velocity.length
        guard speed > 120 else { return }
        for (i, horse) in seahorses.enumerated() where clock >= horse.restUntil {
            let offset = CGVector(dx: gulp.x - horse.pole.x, dy: gulp.y - horse.pole.y)
            let distance = offset.length
            // Touch it and it grabs on; lit up by a glow, it reaches out to Gulp from much further.
            let reach = clock < horse.heldUntil ? grabRadius : touchGrabRadius
            guard distance < reach, distance > radius * 0.5 else { continue }
            seahorses[i].heldUntil = max(horse.heldUntil, clock + 1.2)
            // Swing the way Gulp is already going round the pole.
            let across = (offset.dx * velocity.dy - offset.dy * velocity.dx) / distance
            swing = Swing(index: i, radius: max(distance, radius * 1.3), angle: atan2(offset.dy, offset.dx),
                          spin: across >= 0 ? 1 : -1, speed: max(speed, CGFloat(tuning.swingSpeed)))
            dartTimer = 0
            slowTime = 0
            stats.swings += 1
            model.live = stats
            effects.append(Effect(kind: .grab, position: horse.pole, start: clock, duration: 0.35))
            if tuning.haptics { lightTap.impactOccurred(intensity: 0.9) }
            return
        }
    }

    /// Swimming into a lit lure: the anglerfish bites, takes light, throws Gulp out of its mouth, and its
    /// lure goes dark for a while.
    private func checkAnglers() {
        guard playing else { return }
        for i in anglers.indices where clock >= anglers[i].darkUntil
            && (gulp.distance(to: anglers[i].lure) < biteRadius || gulp.distance(to: anglers[i].mouth) < mouthBiteRadius) {
            let a = anglers[i]
            let before = light
            spend(tuning.anglerBite)
            endChain()
            anglers[i].darkUntil = clock + tuning.anglerRest
            anglers[i].revealedUntil = clock + 2
            anglers[i].bitAt = clock
            if let s = swing { letGo(of: s, boost: 1) }
            // Thrown clear of the jaws: away from the mouth, and back the way it faces.
            var away = CGVector(dx: gulp.x - a.mouth.x, dy: gulp.y - a.mouth.y).normalized
            away = CGVector(dx: away.dx + a.facing * 0.6, dy: away.dy + 0.3).normalized
            velocity = away * 380
            dartTimer = 0
            dartDirection = away
            stats.bites += 1
            model.live = stats
            effects.append(Effect(kind: .bite(loss: before - light), position: gulp, start: clock, duration: 0.9))
            model.flash("Anglerfish! That wasn't sparkle")
            if tuning.haptics { hardTap.impactOccurred(intensity: 1) }
            return
        }
    }

    /// Touching an octopus startles it into letting go.
    private func touchOctopi() {
        guard playing else { return }
        for i in octopi.indices where octopi[i].releasedAt == nil && gulp.distance(to: octopi[i].centre) < octopusTouch {
            release(i)
        }
    }

    /// The octopus squirts ink, lets go of its boulder, and hides.
    private func release(_ i: Int) {
        guard octopi[i].releasedAt == nil else { return }
        octopi[i].releasedAt = clock
        stats.octopi += 1
        model.live = stats
        effects.append(Effect(kind: .ink, position: octopi[i].centre, start: clock, duration: 1.8))
        model.flash("The octopus let go!")
        print("[Deepglow] Octopus let go at \(String(format: "%.1f", clock)) s")
        if tuning.haptics { lightTap.impactOccurred(intensity: 0.8) }
    }

    /// Swimming into a gulper eel's open mouth: it swallows Gulp whole. A swing or a chain carries on after.
    private func checkGulpers() {
        guard playing, swallowed == nil else { return }
        for i in gulpers.indices where clock >= gulpers[i].restUntil && gulp.distance(to: gulpers[i].mouth) < gulpRadius
            // From in front of the mouth, not from behind its head.
            && (gulp.x - gulpers[i].mouth.x) * gulpers[i].facing > -radius * 0.5 {
            swing = nil
            swallowed = i
            gulpers[i].swallowedAt = clock
            velocity = .zero
            dartTimer = 0
            slowTime = 0
            stats.gulps += 1
            model.live = stats
            effects.append(Effect(kind: .swallow, position: gulpers[i].mouth, start: clock, duration: Self.swallowTime))
            if tuning.haptics { softTap.impactOccurred(intensity: 1) }
            return
        }
    }

    /// Out of the mouth like a cannon, along the eel's shot. It flies like a long dart, so the chain lives on.
    private func spit(_ i: Int) {
        swallowed = nil
        let g = gulpers[i]
        gulpers[i].spatAt = clock
        gulpers[i].restUntil = clock + Self.gulperRest
        gulp = g.mouth
        velocity = g.shot * Self.spitSpeed
        dartTimer = Self.spitTime
        dartDirection = g.shot
        slowTime = 0
        effects.append(Effect(kind: .spit, position: g.mouth, start: clock, duration: 0.5))
        if stats.gulps == 1 { model.flash("Spat out by a gulper eel!") }
        print("[Deepglow] Gulper eel spat Gulp out at \(String(format: "%.1f", clock)) s")
        if tuning.haptics { hardTap.impactOccurred(intensity: 0.9) }
    }

    /// Lets go of a swing, flying off the way Gulp was swinging.
    private func letGo(of s: Swing, boost: CGFloat) {
        swing = nil
        grabCooldown = 0.6
        seahorses[s.index].restUntil = clock + Self.seahorseRest
        velocity = s.tangent * (s.speed * boost)
        dartTimer = 0.3
        dartDirection = s.tangent
        effects.append(Effect(kind: .release, position: seahorses[s.index].pole, start: clock, duration: 0.35))
    }

    /// The first time a creature comes into Gulp's light (just past the reach ring), it goes in the journal,
    /// and can later move into the home reef. An anglerfish only counts once it has been seen: lit by a glow
    /// or the plankton, or by biting.
    private func meetCreatures() {
        let near = reachRadius * 1.2
        if !model.hasMet(.puffer), puffers.contains(where: { $0.position.distance(to: gulp) < near }) {
            model.meet(.puffer)
        }
        if !model.hasMet(.seahorse), seahorses.contains(where: { $0.pole.distance(to: gulp) < near }) {
            model.meet(.seahorse)
        }
        if !model.hasMet(.jelly), jellies.contains(where: { $0.position.distance(to: gulp) < near }) {
            model.meet(.jelly)
        }
        if !model.hasMet(.angler), anglers.contains(where: {
            $0.body.distance(to: gulp) < near && (clock < $0.revealedUntil || clock - $0.bitAt < 1)
        }) {
            model.meet(.angler)
        }
    }

    private func collectSeeds() {
        for (i, seed) in course.seeds.enumerated() where !seedsTaken[i] && seed.distance(to: gulp) < radius + 10 {
            seedsTaken[i] = true
            stats.seeds += 1
            model.live = stats
            model.seeds = stats.seeds
            model.flash("Glowseed! · \(stats.seeds)")
            effects.append(Effect(kind: .seed, position: seed, start: clock, duration: 0.9))
            if tuning.haptics { hardTap.impactOccurred(intensity: 0.6) }
        }
    }

    /// Moves Gulp in small steps so a fast dart can't pass through a thin rock.
    private func move(_ dt: Double) {
        let travel = velocity.length * CGFloat(dt)
        let steps = max(1, Int((travel / (radius * 0.25)).rounded(.up)))
        let h = CGFloat(dt) / CGFloat(steps)
        for _ in 0..<steps {
            gulp.x += velocity.dx * h
            gulp.y += velocity.dy * h
            if collides { resolveCollisions() }
        }
    }

    private func resolveCollisions() {
        let r = radius
        // The sides, the surface and the sea floor.
        if gulp.x - r < 0 { contact(normal: CGVector(dx: 1, dy: 0), depth: r - gulp.x) }
        if gulp.x + r > unit { contact(normal: CGVector(dx: -1, dy: 0), depth: gulp.x + r - unit) }
        if gulp.y + r > Course.surface { contact(normal: CGVector(dx: 0, dy: -1), depth: gulp.y + r - Course.surface) }
        if gulp.y - r < course.bottom { contact(normal: CGVector(dx: 0, dy: 1), depth: course.bottom - (gulp.y - r)) }

        // Rocks are rounded rectangles: a circle against the rectangle shrunk by the corner radius.
        for rock in course.rocks {
            let corner = Self.cornerRadius(of: rock)
            let core = rock.insetBy(dx: corner, dy: corner)
            let reach = r + corner
            let closest = CGPoint(x: min(max(gulp.x, core.minX), core.maxX), y: min(max(gulp.y, core.minY), core.maxY))
            let dx = gulp.x - closest.x, dy = gulp.y - closest.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance < reach else { continue }
            if distance > 0.0001 {
                contact(normal: CGVector(dx: dx / distance, dy: dy / distance), depth: reach - distance)
            } else {
                // The centre is inside the core: push out the shortest way.
                let pushes = [(CGVector(dx: -1, dy: 0), gulp.x - core.minX), (CGVector(dx: 1, dy: 0), core.maxX - gulp.x),
                              (CGVector(dx: 0, dy: -1), gulp.y - core.minY), (CGVector(dx: 0, dy: 1), core.maxY - gulp.y)]
                if let best = pushes.min(by: { $0.1 < $1.1 }) { contact(normal: best.0, depth: best.1 + reach) }
            }
        }

        // Pufferfish: touching one startles it into a spiky ball at once, a bumper that throws Gulp off at speed.
        for i in puffers.indices {
            if playing, puffers[i].puff < 0.5, gulp.distance(to: puffers[i].position) < r + pufferRadius(0) {
                startle(i)
            }
            let p = puffers[i]
            let reach = r + pufferRadius(p.puff)
            let dx = gulp.x - p.position.x, dy = gulp.y - p.position.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance < reach, distance > 0.0001 else { continue }
            let n = CGVector(dx: dx / distance, dy: dy / distance)
            gulp.x += n.dx * (reach - distance)
            gulp.y += n.dy * (reach - distance)
            let into = velocity.dx * n.dx + velocity.dy * n.dy
            guard into < 0 || velocity.length < 1 else { continue }
            velocity.dx -= 2 * min(0, into) * n.dx
            velocity.dy -= 2 * min(0, into) * n.dy
            // Even a gentle touch gets thrown off, the way Gulp hit it.
            let away = velocity.length < 1 ? n : velocity.normalized
            velocity = away * max(velocity.length, CGFloat(tuning.bounceSpeed))
            bouncedOff = i
        }

        // Anglerfish: solid, head to tail. Gulp bumps off one like a rock.
        for a in anglers {
            for part in Self.anglerShape {
                let centre = CGPoint(x: a.body.x + a.facing * part.offset.dx * unit, y: a.body.y + part.offset.dy * unit)
                let reach = r + part.radius * unit
                let dx = gulp.x - centre.x, dy = gulp.y - centre.y
                let distance = (dx * dx + dy * dy).squareRoot()
                guard distance < reach, distance > 0.0001 else { continue }
                contact(normal: CGVector(dx: dx / distance, dy: dy / distance), depth: reach - distance)
            }
        }

        // Octopus boulders: solid, held in the gap or rolling away.
        for o in octopi {
            let reach = r + boulderRadius
            let dx = gulp.x - o.boulder.x, dy = gulp.y - o.boulder.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance < reach, distance > 0.0001 else { continue }
            contact(normal: CGVector(dx: dx / distance, dy: dy / distance), depth: reach - distance)
            // Stuck on a held boulder: the octopus is right there, and a glow reaches it.
            if playing, o.releasedAt == nil, !octopusHinted {
                octopusHinted = true
                model.flash("Tap to glow at the octopus")
            }
        }

        // Moon jellies: a soft trampoline.
        for i in jellies.indices {
            let reach = r + jellyRadius
            let dx = gulp.x - jellies[i].position.x, dy = gulp.y - jellies[i].position.y
            let distance = (dx * dx + dy * dy).squareRoot()
            guard distance < reach, distance > 0.0001 else { continue }
            let n = CGVector(dx: dx / distance, dy: dy / distance)
            gulp.x += n.dx * (reach - distance)
            gulp.y += n.dy * (reach - distance)
            let into = velocity.dx * n.dx + velocity.dy * n.dy
            guard into < 0 else { continue }
            if jellies[i].charge < 0.35 {
                // Spent, it's just soft: Gulp slides round it instead of being thrown back up.
                velocity.dx -= into * n.dx
                velocity.dy -= into * n.dy
                continue
            }
            velocity.dx -= 2 * into * n.dx
            velocity.dy -= 2 * into * n.dy
            velocity = velocity.normalized * max(velocity.length, CGFloat(tuning.jellyBounce))
            bouncedJelly = i
        }
    }

    private func contact(normal n: CGVector, depth: CGFloat) {
        gulp.x += n.dx * depth
        gulp.y += n.dy * depth
        let into = velocity.dx * n.dx + velocity.dy * n.dy
        guard into < 0 else { return }
        velocity.dx -= (1 + Self.restitution) * into * n.dx
        velocity.dy -= (1 + Self.restitution) * into * n.dy
        hardestHit = max(hardestHit, -into)
    }

    /// How round a rock's corners are, shared with the renderer so what you see is what you hit.
    static func cornerRadius(of rock: CGRect) -> CGFloat { min(14, rock.height / 3, rock.width / 3) }

    private func bumped(at speed: CGFloat) {
        guard playing, bumpCooldown <= 0, Double(speed) >= tuning.bumpImpulse else { return }
        bumpCooldown = 0.4
        dartTimer = 0
        endChain()
        spend(tuning.bumpCost)
        stats.bumps += 1
        model.live = stats
        effects.append(Effect(kind: .bump, position: gulp, start: clock, duration: 0.35))
        if tuning.haptics { hardTap.impactOccurred(intensity: 1) }
    }

    private func collectSparkles(speed: Double) {
        let reachDistance = radius + 10
        for (i, point) in course.sparkles.enumerated() where !collected[i] && point.distance(to: gulp) < reachDistance {
            collected[i] = true
            if speed >= tuning.chainSpeed {
                chain += 1
            } else {
                endChain()
                chain = 1
            }
            slowTime = 0
            let refill = min(tuning.chainMaxRefill, tuning.sparkleRefill + tuning.chainBonus * Double(chain - 1))
            let gain = min(1, light + refill) - light
            light += gain
            chainLight += gain
            stats.sparkles += 1
            stats.longestChain = max(stats.longestChain, chain)
            stats.chainBonusLight += refill - tuning.sparkleRefill
            effects.append(Effect(kind: .sparkle(chain: chain, gain: refill), position: point, start: clock, duration: 0.9))
            if tuning.haptics { softTap.impactOccurred(intensity: min(1, 0.35 + 0.08 * CGFloat(chain))) }
        }
    }

    private func spend(_ amount: Double) {
        light = max(0, light - amount)
    }

    enum Ending { case bottom, home, outOfLight }

    private func finish(_ ending: Ending) {
        let reachedLamp = ending == .bottom
        playing = false
        swing = nil
        swim = nil
        track = nil
        stick = nil
        gripShown = false
        stats.seconds = elapsed
        stats.depth = model.depth
        stats.reachedLamp = reachedLamp
        stats.wentHome = ending == .home
        stats.multiplier = stats.lamps
        // Seeds come home multiplied by the lamps woken this dive. Running out of light drops them all.
        stats.banked = ending == .outOfLight ? 0 : stats.seeds * stats.lamps
        model.glowseeds += stats.banked
        model.homeOpen = false
        if stats.depth > model.bestDepth {
            stats.deepest = model.bestDepth > 0
            model.bestDepth = stats.depth
        }
        if reachedLamp {
            light = 1
            velocity = .zero
            lampReached = true
        } else if ending == .home {
            collides = false
        } else {
            // Out of light: Gulp floats gently back up, through the rocks.
            collides = false
            velocity = CGVector(dx: 0, dy: 70)
        }
        model.light = light
        model.live = stats
        model.ended = stats
        model.runs.append(stats)
        print(stats.logLine)
    }

    // MARK: Moves

    private func glow() {
        spend(tuning.glowCost)
        stats.glows += 1
        effects.append(Effect(kind: .glow, position: gulp, start: clock, duration: 0.45))
        if tuning.haptics { softTap.impactOccurred(intensity: 0.6) }
        // Everything inside the reach ring reacts.
        for i in puffers.indices where puffers[i].position.distance(to: gulp) <= reachRadius + pufferRadius(puffers[i].puff) {
            startle(i)
        }
        for i in jellies.indices where jellies[i].position.distance(to: gulp) <= reachRadius + jellyRadius {
            jellies[i].drawnUntil = clock + 3
        }
        for i in seahorses.indices where seahorses[i].pole.distance(to: gulp) <= reachRadius + radius {
            seahorses[i].heldUntil = clock + tuning.holdTime
        }
        // An anglerfish lit up shows behind its lure. Glowing near one is how you tell a lure from sparkle.
        for i in anglers.indices where anglers[i].body.distance(to: gulp) <= reachRadius + anglerRadius * 2
            || anglers[i].lure.distance(to: gulp) <= reachRadius + radius {
            anglers[i].revealedUntil = clock + 3
        }
        // An octopus caught in the light lets go and hides.
        for i in octopi.indices where octopi[i].centre.distance(to: gulp) <= reachRadius + radius {
            release(i)
        }
    }

    /// A pufferfish puffs up: from a glow, or from Gulp touching it.
    private func startle(_ i: Int) {
        if clock >= puffers[i].puffedUntil {
            effects.append(Effect(kind: .puff, position: puffers[i].position, start: clock, duration: 0.4))
        }
        puffers[i].puffedUntil = clock + tuning.puffTime
        puffers[i].puff = max(puffers[i].puff, 0.6)
    }

    private func dart(_ direction: CGVector) {
        // Inside a gulper eel, there's nowhere to dart.
        guard swallowed == nil else { return }
        // A flick while swinging lets go, darting the new way.
        if let s = swing {
            swing = nil
            grabCooldown = 0.6
            seahorses[s.index].restUntil = clock + Self.seahorseRest
            effects.append(Effect(kind: .release, position: seahorses[s.index].pole, start: clock, duration: 0.35))
        }
        velocity = direction * tuning.dartSpeed
        dartTimer = tuning.dartTime
        dartDirection = direction
        spend(tuning.dartCost)
        stats.darts += 1
        effects.append(Effect(kind: .dart, position: gulp, start: clock, duration: 0.3))
        if tuning.haptics { lightTap.impactOccurred(intensity: 0.7) }
    }

    /// Whether a flick pushes Gulp: the thumb started on Gulp, or behind it (against the flick) within the push zone.
    private func isPush(from offset: CGVector, direction: CGVector) -> Bool {
        let distance = offset.length
        if distance <= radius * 1.1 { return true }
        guard distance <= tuning.pushZone else { return false }
        let cosine = (offset.dx * direction.dx + offset.dy * direction.dy) / distance
        return Double(cosine) >= cos(tuning.pushAngle * .pi / 180)
    }

    // MARK: Autopilot (testing only)

    var isPlaying: Bool { playing }
    /// The stats so far this dive.
    var liveStats: RunStats { stats }
    func autopilotSwim(_ direction: CGVector?) {
        guard playing else { return }
        started = true
        swim = direction.map { $0.normalized }
    }
    func autopilotDart(_ direction: CGVector) {
        guard playing else { return }
        started = true
        swim = nil
        dart(direction.normalized)
    }
    func autopilotGlow() {
        guard playing else { return }
        started = true
        glow()
    }

    // MARK: Touches (view points, y down)

    func touchesBegan(_ touches: Set<UITouch>, in view: UIView) {
        guard playing else { return }
        started = true
        for touch in touches {
            if var current = track, current.touch !== touch {
                // A second finger is the tester's "that did the wrong thing".
                stats.misreads += 1
                model.live = stats
                model.flash("Misread noted · \(stats.misreads)")
                if touch.timestamp - current.state.startTime < 0.3 {
                    current.state.ignored = true
                    track = current
                    swim = nil
                }
                continue
            }
            let point = touch.location(in: view)
            track = (touch, TouchTrack(point: point, time: touch.timestamp))
            let landed = worldPoint(fromView: point)
            let offset = CGVector(dx: gulp.x - landed.x, dy: gulp.y - landed.y)
            pushOffset = offset
            gripShown = tuning.pushToDart && Double(offset.length) <= tuning.pushZone
        }
    }

    func touchesMoved(_ touches: Set<UITouch>, in view: UIView) {
        guard playing, var current = track, touches.contains(current.touch) else { return }
        let point = current.touch.location(in: view)
        current.state.move(to: point, at: current.touch.timestamp)
        track = current
        if !current.state.ignored, current.state.isSwimming(at: current.touch.timestamp, tuning: tuning) {
            swim = current.state.stick
            stick = (current.state.anchor, point)
        }
    }

    func touchesEnded(_ touches: Set<UITouch>, in view: UIView) {
        guard let current = track, touches.contains(current.touch) else { return }
        track = nil
        swim = nil
        stick = nil
        gripShown = false
        let offset = pushOffset
        pushOffset = nil
        guard playing, !current.state.ignored else { return }
        let gesture = current.state.classify(endingAt: current.touch.location(in: view),
                                             time: current.touch.timestamp, tuning: tuning)
        var label = gesture.label
        switch gesture {
        case .tap: glow()
        case let .flick(direction):
            if !tuning.pushToDart || isPush(from: offset ?? .zero, direction: direction) {
                dart(direction)
            } else {
                // A fast swipe away from Gulp is just the end of a swim.
                stats.drags += 1
                stats.missedPushes += 1
                label = "FLICK not behind Gulp → swim"
                model.flash("Push from behind Gulp to dart")
            }
        case .drag: stats.drags += 1
        }
        model.live = stats
        model.lastGesture = label
        model.gestureCount += 1
    }

    func touchesCancelled(_ touches: Set<UITouch>) {
        guard let current = track, touches.contains(current.touch) else { return }
        track = nil
        swim = nil
        stick = nil
        gripShown = false
    }
}
