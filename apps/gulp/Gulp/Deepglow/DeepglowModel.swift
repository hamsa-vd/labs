import Foundation
import Observation

/// Numbers from one dive, shown at the end and printed to the console for comparing runs.
struct RunStats: Equatable {
    var seconds: Double = 0
    var depth = 0
    var reachedLamp = false
    var darts = 0
    var glows = 0
    var drags = 0
    /// Second-finger taps: the tester saying "that gesture did the wrong thing".
    var misreads = 0
    /// Flicks that started too far from Gulp, or in front of it, so didn't dart.
    var missedPushes = 0
    var bumps = 0
    /// Bounces off puffed pufferfish, and swings round seahorses.
    var bounces = 0
    var swings = 0
    /// Bounces off moon jellies.
    var jellies = 0
    /// Times an anglerfish bit.
    var bites = 0
    /// Octopuses that let go of their boulder, and rides out of a gulper eel.
    var octopi = 0
    var gulps = 0
    /// Zone lamps woken, the last one included.
    var lamps = 0
    /// Levels are the zones. The level this dive started at (0 is the surface), and how many are done,
    /// the ones skipped by starting deeper included.
    var startLevel = 0
    var levelsDone = 0
    /// Deeper than any dive before it.
    var deepest = false
    /// Glowseeds picked up. Running out of light drops them all.
    var seeds = 0
    /// Gulp swam into a lamp's way home.
    var wentHome = false
    /// Lamps woken in this dive, so what the seeds were multiplied by, and the glowseeds it brought home.
    var multiplier = 0
    var banked = 0
    var sparkles = 0
    var longestChain = 0
    /// Light gained above the plain refill, thanks to chains.
    var chainBonusLight: Double = 0

    var gestures: Int { darts + glows + drags }

    var misreadText: String {
        guard gestures > 0 else { return "0" }
        let percent = Double(misreads) / Double(gestures) * 100
        return "\(misreads) of \(gestures) (\(String(format: "%.0f", percent))%)"
    }

    /// How the dive ended, for the log.
    var endingName: String { reachedLamp ? "lamp" : wentHome ? "home" : "out-of-light" }

    var logLine: String {
        String(format: "[Deepglow] %@ banked=%d in %.0fs depth=%dm darts=%d glows=%d drags=%d misreads=%d missedPushes=%d bumps=%d bounces=%d swings=%d jellies=%d lamps=%d bites=%d octopi=%d gulps=%d seeds=%d sparkles=%d chain=%d chainBonus=%.2f",
               endingName, banked, seconds, depth, darts, glows, drags, misreads, missedPushes,
               bumps, bounces, swings, jellies, lamps, bites, octopi, gulps, seeds, sparkles, longestChain, chainBonusLight)
    }
}

/// What the SwiftUI layer shows over the scene.
@MainActor
@Observable
final class DeepglowModel {
    var light: Double = 1
    var depth = 0
    var zone = Zone.sunlit.name
    /// The deepest any dive has gone, in metres, kept between launches.
    var bestDepth = UserDefaults.standard.integer(forKey: "deepglow.bestDepth") {
        didSet { UserDefaults.standard.set(bestDepth, forKey: "deepglow.bestDepth") }
    }
    var chain = 0
    /// Light the current chain has given so far.
    var chainLight: Double = 0
    var seeds = 0
    /// What the seeds carried would be multiplied by if Gulp went home now: the lamps woken this dive.
    var multiplier = 0
    /// Every glowseed brought home, kept between launches. They'll bring the home reef back to life.
    var glowseeds = UserDefaults.standard.integer(forKey: "deepglow.glowseeds") {
        didSet { UserDefaults.standard.set(glowseeds, forKey: "deepglow.glowseeds") }
    }
    /// The most lamps ever woken in one reef, 0 to 3, kept between launches. A dive can start at any of them.
    var lampsReached = UserDefaults.standard.integer(forKey: "deepglow.lampsReached") {
        didSet { UserDefaults.standard.set(lampsReached, forKey: "deepglow.lampsReached") }
    }
    /// Set while a lamp's way home is open, so the banner can say what going home would bring.
    var homeOpen = false
    /// The creatures Gulp can meet. The home reef (still to come) will let the ones met move in.
    enum Creature: String {
        case puffer, seahorse, jelly, angler

        var name: String {
            switch self {
            case .puffer: "Pufferfish"
            case .seahorse: "Seahorse"
            case .jelly: "Moon jelly"
            case .angler: "Anglerfish"
            }
        }
    }

    /// Creatures met in dives (seen up close in Gulp's light), kept between launches, for the home reef.
    var met = Set(UserDefaults.standard.stringArray(forKey: "deepglow.met") ?? []) {
        didSet { UserDefaults.standard.set(Array(met).sorted(), forKey: "deepglow.met") }
    }
    func hasMet(_ creature: Creature) -> Bool { met.contains(creature.rawValue) }

    /// Remembers a creature the first time Gulp sees it up close.
    func meet(_ creature: Creature) {
        guard !hasMet(creature) else { return }
        met.insert(creature.rawValue)
        print("[Deepglow] Met a \(creature.rawValue)")
        flash("First meeting · \(creature.name)")
    }
    var live = RunStats()
    var lastGesture = ""
    var gestureCount = 0
    var notice: String?
    var noticeCount = 0
    var ended: RunStats?
    var runs: [RunStats] = []
    /// Levels finished in this dive, 0 to 3.
    var levelsDone = 0
    /// The level just finished, for the banner, and a count that goes up each time.
    var completedLevel = 0
    var completedCount = 0

    func completeLevel(_ level: Int) {
        completedLevel = level
        completedCount += 1
    }

    func reset() {
        light = 1
        depth = 0
        zone = Zone.sunlit.name
        chain = 0
        chainLight = 0
        seeds = 0
        multiplier = 0
        homeOpen = false
        live = RunStats()
        lastGesture = ""
        ended = nil
    }

    func flash(_ text: String) {
        notice = text
        noticeCount += 1
    }
}
