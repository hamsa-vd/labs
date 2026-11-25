import Foundation

struct SunbreakRun {
    enum Lane: Int {
        case left = -1, center, right

        var title: String {
            switch self {
            case .left: "Left"
            case .center: "Center"
            case .right: "Right"
            }
        }
    }

    enum Move: Equatable {
        case jump, dive
    }

    enum Kind: String {
        case krill, driftwood, boom, buoy, reef

        var instruction: String {
            switch self {
            case .krill: "Krill"
            case .driftwood: "Jump over the log"
            case .boom: "Dive under the boom"
            case .buoy: "Steer around the buoy"
            case .reef: "Steer around the reef"
            }
        }

        var actionSymbol: String? {
            switch self {
            case .driftwood: "arrow.up"
            case .boom: "arrow.down"
            case .krill, .buoy, .reef: nil
            }
        }

        func clears(height: Double) -> Bool {
            switch self {
            case .driftwood: height >= 0.35
            case .boom: height <= -0.32
            case .krill, .buoy, .reef: false
            }
        }
    }

    struct Encounter: Identifiable {
        let id: Int
        let distance: Double
        let lane: Lane
        let kind: Kind
    }

    struct Event {
        let encounter: Encounter
        let time: TimeInterval
    }

    private struct Maneuver {
        let move: Move
        let started: TimeInterval

        var duration: TimeInterval { move == .jump ? 1.15 : 1.35 }

        func height(at time: TimeInterval) -> Double {
            let progress = (time - started) / duration
            guard progress > 0, progress < 1 else { return 0 }
            return sin(.pi * progress) * (move == .jump ? 1 : -0.82)
        }
    }

    static let duration: TimeInterval = 30
    static let sightDistance = 4.4
    private static let openingSpeed = 0.75
    private static let acceleration = 0.50 / duration
    private static let laneSpeed = 6.8

    // The route introduces each move individually, then alternates the safe lanes.
    private static let course: [Encounter] = [
        (1.30, Lane.center, Kind.krill), (2.30, .center, .krill),
        (3.20, .center, .krill), (4.45, .center, .driftwood),
        (5.38, .center, .krill), (6.48, .left, .krill), (7.42, .left, .krill),
        (8.00, .center, .reef), (8.95, .left, .krill), (9.78, .left, .buoy),
        (10.58, .center, .krill), (11.30, .center, .krill), (12.60, .center, .boom),
        (13.66, .center, .krill), (14.34, .right, .krill), (15.18, .right, .krill),
        (16.08, .center, .reef), (16.08, .right, .driftwood),
        (17.05, .right, .krill), (17.78, .center, .krill), (18.50, .left, .krill),
        (19.60, .left, .boom), (20.40, .left, .krill), (21.16, .center, .krill),
        (22.18, .right, .buoy), (22.18, .center, .driftwood),
        (23.00, .center, .krill), (23.78, .right, .krill), (24.52, .right, .krill),
        (25.44, .center, .buoy), (25.44, .right, .boom),
        (26.17, .right, .krill), (26.90, .center, .krill), (27.60, .left, .krill),
        (28.64, .left, .driftwood), (28.64, .right, .reef), (29.39, .left, .krill),
    ].enumerated().map { Encounter(id: $0.offset, distance: $0.element.0, lane: $0.element.1, kind: $0.element.2) }

    let startsAtNight: Bool
    private(set) var elapsed: TimeInterval = 0
    private(set) var position = 0.0
    private(set) var lane = Lane.center
    private(set) var collected = 0
    private(set) var bumps = 0
    private(set) var lastPickup: Event?
    private(set) var lastBump: Event?
    private var maneuver: Maneuver?
    private var nextEncounter = 0

    var finished: Bool { elapsed >= Self.duration }
    var distance: Double { Self.distance(at: elapsed) }
    var height: Double { maneuver?.height(at: elapsed) ?? 0 }

    var nightAmount: Double {
        let t = min(1, max(0, (elapsed - 13.5) / 3))
        let blend = t * t * (3 - 2 * t)
        return startsAtNight ? 1 - blend : blend
    }

    var visibleEncounters: [Encounter] {
        Self.course.filter { encounter in
            let ahead = encounter.distance - distance
            let exitDepth = encounter.kind == .krill ? -0.30 : -0.90
            return ahead > exitDepth && ahead <= Self.sightDistance
                && !(encounter.kind == .krill && lastPickup?.encounter.id == encounter.id)
        }
    }

    var nextHazard: Encounter? {
        Self.course[nextEncounter...].first {
            $0.lane == lane && $0.kind != .krill && $0.distance - distance <= 1.7
        }
    }

    mutating func steer(_ direction: Int) {
        guard !finished else { return }
        lane = Lane(rawValue: min(1, max(-1, lane.rawValue + direction))) ?? .center
    }

    @discardableResult
    mutating func perform(_ move: Move) -> Bool {
        guard !finished else { return false }
        if let maneuver, elapsed - maneuver.started < maneuver.duration { return false }
        maneuver = Maneuver(move: move, started: elapsed)
        return true
    }

    mutating func advance(by step: TimeInterval) {
        guard step > 0, !finished else { return }
        let priorTime = elapsed
        let priorPosition = position
        let destination = Double(lane.rawValue)
        elapsed = min(Self.duration, elapsed + step)
        position = Self.steer(from: priorPosition, to: destination, over: elapsed - priorTime)

        while nextEncounter < Self.course.count && Self.course[nextEncounter].distance <= distance {
            let encounter = Self.course[nextEncounter]
            nextEncounter += 1
            let arrival = Self.time(atDistance: encounter.distance)
            let atLane = Self.steer(from: priorPosition, to: destination, over: arrival - priorTime)
            let matched = abs(atLane - Double(encounter.lane.rawValue)) < 0.38
            guard matched else { continue }
            let atHeight = maneuver?.height(at: arrival) ?? 0
            let event = Event(encounter: encounter, time: arrival)
            if encounter.kind == .krill {
                collected += 1
                lastPickup = event
            } else if !encounter.kind.clears(height: atHeight) {
                bumps += 1
                lastBump = event
            }
        }
    }

    private static func steer(from start: Double, to end: Double, over time: TimeInterval) -> Double {
        let change = min(laneSpeed * max(0, time), abs(end - start))
        return start + (end >= start ? change : -change)
    }

    private static func distance(at time: TimeInterval) -> Double {
        time * (openingSpeed + acceleration * time / 2)
    }

    private static func time(atDistance distance: Double) -> TimeInterval {
        2 * distance / (openingSpeed + sqrt(openingSpeed * openingSpeed + 2 * acceleration * distance))
    }
}

enum SunbreakSwipe: Equatable {
    case edgeExit, steer(Int), move(SunbreakRun.Move)

    init?(startX: Double, dx: Double, dy: Double) {
        if startX <= 24 && dx > abs(dy) {
            guard dx >= 64 else { return nil }
            self = .edgeExit
        } else if abs(dx) > abs(dy) {
            guard abs(dx) >= 28 else { return nil }
            self = .steer(dx > 0 ? 1 : -1)
        } else {
            guard abs(dy) >= 28 else { return nil }
            self = .move(dy > 0 ? .dive : .jump)
        }
    }
}

struct SunbreakExit {
    static let interval: Duration = .seconds(3)
    private(set) var armedAt: ContinuousClock.Instant?

    mutating func swipe(at time: ContinuousClock.Instant) -> Bool {
        if let armedAt, armedAt.duration(to: time) < Self.interval { return true }
        armedAt = time
        return false
    }

    mutating func clear() {
        armedAt = nil
    }
}
