import Foundation

/// The water line is the exact value drawn on Today. Difficulty uses the same
/// goal and upper limit, including both endpoints in the calm range.
struct PearlTideHydration {
    enum Range {
        case below, within, above

        var current: String {
            switch self {
            case .below: "Quick current"
            case .within: "Calm current"
            case .above: "Strong current"
            }
        }

        var status: String {
            switch self {
            case .below: "Below Today’s range"
            case .within: "In Today’s range"
            case .above: "Above Today’s range"
            }
        }
    }

    let totalML: Int
    let goalML: Int
    let limitML: Int
    let fill: Double

    var range: Range {
        if totalML < goalML { return .below }
        if totalML > limitML { return .above }
        return .within
    }

    var overfull: Bool { range == .above }

    private var distanceFromRange: Double {
        let distance: Double
        switch range {
        case .below: distance = Double(goalML - totalML) / Double(max(goalML, 1))
        case .within: distance = 0
        case .above: distance = Double(totalML - limitML) / Double(max(limitML - goalML, 1))
        }
        return min(1, distance)
    }

    var travelTime: TimeInterval {
        switch range {
        case .below: 3.10 - 0.55 * distanceFromRange
        case .within: 3.65
        case .above: 2.95 - 0.65 * distanceFromRange
        }
    }

    var catchWindow: TimeInterval {
        switch range {
        case .below: 0.89 - 0.24 * distanceFromRange
        case .within: 1.28
        case .above: 0.81 - 0.25 * distanceFromRange
        }
    }

    var catchOpens: TimeInterval { travelTime - 0.45 * catchWindow }
    var catchCloses: TimeInterval { travelTime + 0.55 * catchWindow }
}

struct PearlTideRound {
    enum Mode: Equatable { case timed, practice }

    enum Lane: Int, CaseIterable {
        case left = -1, center, right

        var title: String {
            switch self {
            case .left: "Left"
            case .center: "Center"
            case .right: "Right"
            }
        }
    }

    struct Pearl: Identifiable {
        let id: Int
        let lane: Lane
        let born: TimeInterval
        var isGolden: Bool { id.isMultiple(of: 5) }
    }

    struct Catch: Identifiable {
        let pearl: Pearl
        let time: TimeInterval
        let points: Int
        let combo: Bool
        var id: Int { pearl.id }
    }

    static let duration: TimeInterval = 30
    static let practiceCount = 15
    static let popDuration: TimeInterval = 0.62
    static let maxPearls = 7

    let mode: Mode
    let hydration: PearlTideHydration
    private(set) var elapsed: TimeInterval = 0
    private(set) var score = 0
    private(set) var caught = 0
    private(set) var streak = 0
    private(set) var selectedLane: Lane = .center
    private(set) var position = 0.0
    private(set) var pearls: [Pearl] = []
    private(set) var pops: [Catch] = []
    private var lastLane: Lane?
    private var spawned = 0
    private var nextSpawn: TimeInterval = 0.86

    var finished: Bool {
        switch mode {
        case .timed: elapsed >= Self.duration
        case .practice: caught >= Self.practiceCount
        }
    }

    init(mode: Mode, hydration: PearlTideHydration) {
        self.mode = mode
        self.hydration = hydration
        spawn()
    }

    mutating func steer(to lane: Lane) {
        guard !finished else { return }
        selectedLane = lane
        if mode == .practice {
            position = Double(lane.rawValue)
            if let pearl = pearls.first, pearl.lane == lane {
                collect(pearl)
                if !finished { spawn() }
            }
        }
    }

    mutating func advance(by seconds: TimeInterval) {
        guard !finished, seconds > 0 else { return }
        let step = mode == .timed ? min(seconds, Self.duration - elapsed) : seconds
        elapsed += step
        pops.removeAll { elapsed - $0.time >= Self.popDuration }
        guard mode == .timed else { return }

        let target = Double(selectedLane.rawValue)
        position += min(step * 7, abs(target - position)) * (target >= position ? 1 : -1)
        for pearl in pearls {
            let age = elapsed - pearl.born
            if age > hydration.catchCloses {
                pearls.removeAll { $0.id == pearl.id }
                streak = 0
            } else if age >= hydration.catchOpens, abs(Double(pearl.lane.rawValue) - position) < 0.27 {
                collect(pearl)
            }
        }

        if finished {
            pearls.removeAll()
        } else if elapsed >= nextSpawn {
            if pearls.count < Self.maxPearls { spawn() }
            nextSpawn = elapsed + 0.86 - (elapsed / Self.duration) * 0.12
        }
    }

    private mutating func collect(_ pearl: Pearl) {
        pearls.removeAll { $0.id == pearl.id }
        caught += 1
        streak += 1
        let combo = streak.isMultiple(of: 3)
        let points = (pearl.isGolden ? 3 : 1) + (combo ? 2 : 0)
        score += points
        pops.append(Catch(pearl: pearl, time: elapsed, points: points, combo: combo))
    }

    private mutating func spawn() {
        guard let lane = Lane.allCases.filter({ $0 != lastLane }).randomElement() else { return }
        spawned += 1
        pearls.append(Pearl(id: spawned, lane: lane, born: elapsed))
        lastLane = lane
    }
}
