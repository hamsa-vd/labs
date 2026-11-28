import CoreGraphics
import Foundation

/// Plays dives by itself in fast-forward, for checking the balance of a whole dive. Testing only.
///
/// Launch with `-autopilot 1` for a player who darts through sparkle (a good player), or `-autopilot 2`
/// for one who only swims (the pitch says careful swimming alone shouldn't reach the bottom).
/// Each dive prints a line starting `[Autopilot]` with the time and light left in each zone.
@MainActor
final class Autopilot {
    enum Style: Int { case darter = 1, swimmer = 2 }

    let style: Style
    /// Sim steps per frame: 8, fast-forward, unless launched with `-autopilotSpeed 1` to watch it play.
    let speed = UserDefaults.standard.integer(forKey: "autopilotSpeed") == 1 ? 1 : 8
    /// With `-autopilotHome N`, it goes home at lamp N (1 or 2) instead of diving on.
    let homeAt = UserDefaults.standard.integer(forKey: "autopilotHome")

    private var dive = 0
    private var lastDiveID = -1
    private var nextThink: TimeInterval = 0
    private var zoneStart: TimeInterval = 0
    private var zoneLog: [String] = []
    private var woken: [Bool] = []
    private var lastLight: Double = 1
    private var lowest: Double = 1
    private var deepestY: CGFloat = 0
    private var deepestAt: TimeInterval = 0
    private var endedAt: TimeInterval?
    private var results: [(lamp: Bool, metres: Int)] = []
    /// Light gained this dive, apart from lamps: all of it, and the part taken while swinging.
    private var gained: Double = 0
    private var swingGained: Double = 0
    private var allGained: Double = 0
    private var allSwingGained: Double = 0

    static func fromLaunch() -> Autopilot? {
        #if DEBUG
        guard let raw = UserDefaults.standard.string(forKey: "autopilot"), let n = Int(raw),
              let style = Style(rawValue: n) else { return nil }
        return Autopilot(style: style)
        #else
        return nil
        #endif
    }

    init(style: Style) { self.style = style }

    func frame(_ sim: DiveSim) {
        let dt = 1.0 / 60
        for _ in 0..<speed {
            drive(sim)
            sim.step(dt)
        }
    }

    private func drive(_ sim: DiveSim) {
        guard sim.unit > 0 else { return }
        if sim.diveID != lastDiveID { begin(sim) }
        guard sim.isPlaying else {
            if endedAt == nil { end(sim) }
            // Going home on purpose is for looking at the card, so it stays.
            if homeAt == 0, let endedAt, sim.clock - endedAt > 0.5 { sim.newDive() }
            return
        }
        // Zone log: the light left just before each lamp fills it.
        var lampNow = false
        for (i, w) in sim.lampsWoken.enumerated() where w && !woken[i] {
            woken[i] = true
            lampNow = true
            zoneLog.append(String(format: "%@ %.0fs (left %.0f%%)", zoneName(i), sim.clock - zoneStart, lastLight * 100))
            zoneStart = sim.clock
        }
        if !lampNow, sim.light > lastLight {
            gained += sim.light - lastLight
            if sim.swing != nil { swingGained += sim.light - lastLight }
        }
        lastLight = sim.light
        lowest = min(lowest, sim.light)
        if sim.gulp.y < deepestY - sim.radius {
            deepestY = sim.gulp.y
            deepestAt = sim.clock
        }
        guard sim.clock >= nextThink else { return }
        nextThink = sim.clock + 0.1
        think(sim)
    }

    private func zoneName(_ lamp: Int) -> String {
        ["sunlit", "twilight", "midnight"][min(lamp, 2)]
    }

    private func begin(_ sim: DiveSim) {
        lastDiveID = sim.diveID
        dive += 1
        woken = sim.lampsWoken
        zoneStart = sim.clock
        zoneLog = []
        lastLight = 1
        lowest = 1
        deepestY = sim.gulp.y
        deepestAt = sim.clock
        endedAt = nil
        nextThink = sim.clock + 0.3
        gained = 0
        swingGained = 0
    }

    private func end(_ sim: DiveSim) {
        endedAt = sim.clock
        let s = sim.liveStats
        if !s.reachedLamp && !s.wentHome {
            let chunk = sim.course.chunkName(at: sim.gulp.y, width: sim.unit)
            zoneLog.append(String(format: "%@ %.0fs (ran out in %@)", sim.zone.name, sim.clock - zoneStart, chunk))
        }
        results.append((s.reachedLamp, s.depth))
        allGained += gained
        allSwingGained += swingGained
        zoneLog.append(String(format: "gained %.0f%% (swings %.0f%%, all dives %.0f%%)", gained * 100, swingGained * 100,
                              allSwingGained / max(0.001, allGained) * 100))
        let reached = results.filter(\.lamp).count
        let mean = results.map(\.metres).reduce(0, +) / results.count
        print(String(format: "[Autopilot] dive %d %@: %@ at %d m in %.0fs · %@ · lowest %.0f%% · darts %d bumps %d sparkles %d chain %d bounces %d swings %d jellies %d octopi %d gulps %d glows %d · so far %d of %d reached the bottom, mean %d m",
                     dive, style == .darter ? "darter" : "swimmer", s.reachedLamp ? "BOTTOM" : s.wentHome ? "HOME with \(s.banked)" : "out of light",
                     s.depth, s.seconds, zoneLog.joined(separator: " · "), lowest * 100,
                     s.darts, s.bumps, s.sparkles, s.longestChain, s.bounces, s.swings, s.jellies, s.octopi, s.gulps, s.glows,
                     reached, results.count, mean))
    }

    // MARK: Deciding

    private func think(_ sim: DiveSim) {
        if sim.swing != nil { return }
        if homeAt > 0, sim.homeIsOpen(homeAt - 1) {
            let home = sim.course.homes[homeAt - 1]
            sim.autopilotSwim(CGVector(dx: home.x - sim.gulp.x, dy: home.y - sim.gulp.y))
            return
        }
        let moving = sim.velocity.length
        let g = sim.gulp
        let w = sim.unit
        // An octopus still holding its boulder, within a glow's reach: glow, and it lets go.
        if sim.octopi.contains(where: { $0.releasedAt == nil && $0.centre.distance(to: g) <= sim.reachRadius + sim.radius }),
           sim.light > sim.tuning.glowCost + 0.1 {
            sim.autopilotGlow()
            return
        }
        // Moving fast: let it play out, unless a rock is coming up. Then steer, which brakes.
        if moving > 480 {
            let v = sim.velocity
            let ahead = CGPoint(x: g.x + v.dx * 0.3, y: g.y + v.dy * 0.3)
            if !clear(sim, from: g, to: ahead) {
                sim.autopilotSwim(downWay(sim) ?? CGVector(dx: -v.dx, dy: -v.dy))
            }
            return
        }

        // Stuck: no new depth for a while. Try somewhere else.
        if sim.clock - deepestAt > 4 {
            deepestAt = sim.clock
            let a = CGFloat.random(in: 0..<(2 * .pi))
            go(sim, CGVector(dx: cos(a), dy: sin(a)), far: true)
            return
        }

        // The next sparkle worth going for: below or level, near, and in the clear.
        var best: (point: CGPoint, score: CGFloat)?
        for (i, s) in sim.course.sparkles.enumerated() where !sim.collected[i] {
            guard s.y < g.y + w * 0.12 else { continue }
            let d = g.distance(to: s)
            guard d < w * 1.1, clear(sim, from: g, to: s) else { continue }
            let score = d - (g.y - s.y) * 0.8
            if best == nil || score < best!.score { best = (s, score) }
        }
        if let best {
            let dir = CGVector(dx: best.point.x - g.x, dy: best.point.y - g.y).normalized
            // A dart glides on well past the sparkle: only dart if that run is clear too.
            let overshoot = CGPoint(x: best.point.x + dir.dx * w * 0.5, y: best.point.y + dir.dy * w * 0.5)
            let far = g.distance(to: best.point) > w * 0.25 && clear(sim, from: g, to: overshoot)
            go(sim, dir, far: far)
            return
        }

        // No sparkle in reach: head down through the clearest way.
        if let dir = downWay(sim, length: 1.2) {
            go(sim, dir, far: true)
            return
        }
        if let dir = downWay(sim) {
            go(sim, dir, far: false)
            return
        }
        // Boxed in: go sideways toward the middle.
        go(sim, CGVector(dx: g.x < w / 2 ? 1 : -1, dy: -0.2), far: false)
    }

    private func go(_ sim: DiveSim, _ direction: CGVector, far: Bool) {
        let dartCost = sim.tuning.dartCost
        if style == .darter, far, sim.light > dartCost + 0.04 {
            sim.autopilotDart(direction)
        } else {
            sim.autopilotSwim(direction)
        }
    }

    /// The direction nearest straight down that is clear for `length` screen widths.
    private func downWay(_ sim: DiveSim, length: CGFloat = 0.6) -> CGVector? {
        let g = sim.gulp
        var angles: [CGFloat] = [0]
        for k in 1...8 { angles += [CGFloat(k) * 0.17, -CGFloat(k) * 0.17] }
        for a in angles {
            let dir = CGVector(dx: sin(a), dy: -cos(a))
            let end = CGPoint(x: g.x + dir.dx * sim.unit * length, y: g.y + dir.dy * sim.unit * length)
            if clear(sim, from: g, to: end) { return dir }
        }
        return nil
    }

    /// Whether Gulp could pass from `a` to `b` without touching a rock.
    private func clear(_ sim: DiveSim, from a: CGPoint, to b: CGPoint) -> Bool {
        let r = sim.radius * 0.9
        let length = a.distance(to: b)
        let steps = max(1, Int(length / (r * 0.5)))
        for k in 0...steps {
            let t = CGFloat(k) / CGFloat(steps)
            let p = CGPoint(x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t)
            if p.x < r || p.x > sim.unit - r { return false }
            for rock in sim.course.rocks where rock.insetBy(dx: -r, dy: -r).contains(p) { return false }
            for o in sim.octopi where o.boulder.distance(to: p) < r + sim.boulderRadius { return false }
        }
        return true
    }
}
