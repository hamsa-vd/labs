import Foundation
import Observation

/// Every number the toy is tuned by. Changed live from the tuning sheet and kept between launches.
/// Distances are in points: the screen is about 400 points wide.
struct Tuning: Codable, Equatable {
    // Movement
    var swimSpeed: Double = 260
    /// How quickly Gulp reaches the swim speed, per second.
    var swimResponse: Double = 6
    /// How quickly a glide slows down once the thumb lifts.
    var waterDrag: Double = 1.6
    var dartSpeed: Double = 900
    /// Seconds a dart keeps its speed before the water slows it.
    var dartTime: Double = 0.32

    // Gestures
    var tapMaxTime: Double = 0.22
    var tapSlop: Double = 12
    var flickSpeed: Double = 750
    /// A flick only darts when it pushes Gulp: the thumb starts on Gulp, or behind it.
    var pushToDart = true
    /// How far from Gulp's centre the thumb may start a push.
    var pushZone: Double = 140
    /// How far off straight-behind the thumb may start, in degrees.
    var pushAngle: Double = 70
    /// Where Gulp sits on screen, as a fraction of the screen height above the centre.
    var cameraLead: Double = 0.15

    // Light, as a fraction of a full belly
    var drainPerSecond: Double = 0.022
    var dartCost: Double = 0.03
    var glowCost: Double = 0.06
    var bumpCost: Double = 0.10
    /// A lone sparkle is a little less than a dart costs; a chain of three or more pays.
    var sparkleRefill: Double = 0.02
    /// Extra refill for each sparkle already in the chain.
    var chainBonus: Double = 0.012
    var chainMaxRefill: Double = 0.08
    /// A chain only grows while Gulp is faster than this, so it takes darts, not swimming.
    var chainSpeed: Double = 300
    /// Seconds below chain speed before the chain ends.
    var chainGrace: Double = 0.35
    /// How fast Gulp must hit a rock (points per second, into the rock) for it to count as a bump.
    var bumpImpulse: Double = 380

    // Creatures
    /// Seconds a pufferfish stays puffed after a glow.
    var puffTime: Double = 3.5
    /// The least speed a puffed pufferfish throws Gulp off at.
    var bounceSpeed: Double = 820
    /// Seconds a seahorse holds tight to its seagrass after a glow.
    var holdTime: Double = 5
    /// How far Gulp swings round a seahorse before it lets go, in turns.
    var swingTurns: Double = 0.75
    /// The least speed Gulp swings at.
    var swingSpeed: Double = 650
    /// Light a glowing moon jelly gives when Gulp bounces off it.
    var jellyRefill: Double = 0.07
    /// Seconds a jelly takes to glow fully again after giving its light.
    var jellyRecharge: Double = 9
    /// The least speed a jelly throws Gulp off at.
    var jellyBounce: Double = 650
    /// Light an anglerfish takes when Gulp swims into its lure.
    var anglerBite: Double = 0.2
    /// Seconds an anglerfish's lure stays dark after it bites.
    var anglerRest: Double = 5

    // Course
    /// Chunks in the twilight and midnight zones. The sunlit reef is always three.
    var twilightChunks: Double = 8
    var midnightChunks: Double = 10
    /// Which zone a dive starts in: 0 at the surface, 1 at the twilight lamp, 2 at the midnight lamp.
    var startZone = 0
    /// How much faster light drains in the midnight zone (the twilight is half way).
    var deepDrain: Double = 2.2
    /// How much of the sparkle is left in the midnight zone (the twilight is half way).
    var deepSparkle: Double = 0.5

    // Testing
    var haptics = true
    var showGestures = false
}

@MainActor
@Observable
final class TuningStore {
    /// Only Debug builds can change it (the tuning sheet is Debug only), so Release dives always use the defaults.
    private static let key = "deepglow.tuning"

    var value: Tuning {
        didSet {
            if let data = try? JSONEncoder().encode(value) {
                UserDefaults.standard.set(data, forKey: Self.key)
            }
        }
    }

    init() {
        if let data = UserDefaults.standard.data(forKey: Self.key),
           let saved = try? JSONDecoder().decode(Tuning.self, from: data) {
            value = saved
        } else {
            value = Tuning()
        }
        #if DEBUG
        // Launching with `-startZone 2` (Xcode scheme arguments, or `simctl launch`) starts deep, for testing.
        if let zone = UserDefaults.standard.string(forKey: "startZone").flatMap(Int.init) {
            value.startZone = zone
        }
        #endif
    }

    func reset() { value = Tuning() }
}
