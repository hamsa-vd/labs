import CoreGraphics
import Foundation

/// What one thumb did, decided when it lifts.
/// Named so it doesn't hide SwiftUI's `Gesture` in the app.
enum DiveGesture: Equatable {
    case tap
    /// Direction in scene axes (y up), length 1.
    case flick(CGVector)
    case drag

    var label: String {
        switch self {
        case .tap: "TAP → glow"
        case .flick: "FLICK → dart"
        case .drag: "DRAG → swim"
        }
    }
}

/// One finger on the glass, in view coordinates (y down).
struct TouchTrack {
    struct Sample {
        let point: CGPoint
        let time: TimeInterval
    }

    let start: CGPoint
    let startTime: TimeInterval
    /// The floating stick's centre: it follows the thumb once the thumb goes past `stickRadius`.
    var anchor: CGPoint
    var samples: [Sample]
    /// Furthest the thumb has been from where it started.
    var travelled: CGFloat = 0
    /// Set when a second finger landed right after this one: the tester flagging a misread.
    var ignored = false

    static let stickRadius: CGFloat = 60
    /// How far back a flick's speed is measured.
    private static let flickWindow: TimeInterval = 0.08

    init(point: CGPoint, time: TimeInterval) {
        start = point
        startTime = time
        anchor = point
        samples = [Sample(point: point, time: time)]
    }

    mutating func move(to point: CGPoint, at time: TimeInterval) {
        samples.append(Sample(point: point, time: time))
        while samples.count > 2, time - samples[1].time > 0.15 { samples.removeFirst() }
        travelled = max(travelled, point.distance(to: start))
        let offset = point - anchor
        let length = offset.length
        if length > Self.stickRadius {
            anchor = anchor + offset * (1 - Self.stickRadius / length)
        }
    }

    /// Where the stick points, from -1 to 1 on each axis, in scene axes (y up).
    var stick: CGVector {
        guard let last = samples.last else { return .zero }
        let offset = last.point - anchor
        return CGVector(dx: offset.x / Self.stickRadius, dy: -offset.y / Self.stickRadius)
    }

    /// Whether this touch has become a swim rather than a possible tap.
    func isSwimming(at time: TimeInterval, tuning: Tuning) -> Bool {
        travelled > tuning.tapSlop || time - startTime > tuning.tapMaxTime
    }

    func classify(endingAt point: CGPoint, time: TimeInterval, tuning: Tuning) -> DiveGesture {
        let reference = samples.last { time - $0.time >= Self.flickWindow } ?? samples[0]
        let elapsed = max(time - reference.time, 1.0 / 120)
        let delta = point - reference.point
        let speed = delta.length / elapsed
        if speed >= tuning.flickSpeed, delta.length >= 12 {
            return .flick(CGVector(dx: delta.x / delta.length, dy: -delta.y / delta.length))
        }
        let travelledAll = max(travelled, point.distance(to: start))
        if time - startTime <= tuning.tapMaxTime, travelledAll <= tuning.tapSlop {
            return .tap
        }
        return .drag
    }
}

extension CGPoint {
    static func - (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x - b.x, y: a.y - b.y) }
    static func + (a: CGPoint, b: CGPoint) -> CGPoint { CGPoint(x: a.x + b.x, y: a.y + b.y) }
    static func * (a: CGPoint, k: CGFloat) -> CGPoint { CGPoint(x: a.x * k, y: a.y * k) }
    var length: CGFloat { (x * x + y * y).squareRoot() }
    func distance(to other: CGPoint) -> CGFloat { (self - other).length }
}

extension CGVector {
    var length: CGFloat { (dx * dx + dy * dy).squareRoot() }
    static func * (v: CGVector, k: CGFloat) -> CGVector { CGVector(dx: v.dx * k, dy: v.dy * k) }
    /// The same direction at length 1 (zero stays zero).
    var normalized: CGVector {
        let l = length
        return l > 0.0001 ? CGVector(dx: dx / l, dy: dy / l) : .zero
    }
}
