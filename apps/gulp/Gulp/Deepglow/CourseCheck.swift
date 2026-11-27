import CoreGraphics
import Foundation

/// Testing only: builds many random dives and checks Gulp can get from the surface to the last lamp in
/// each. Launch with `-checkCourses 200` to check 200 dives; it prints a line per blocked spot, then a summary.
///
/// Gulp is a circle of radius 0.1 widths. Rocks, anglerfish bodies and octopus boulders (still held) block it. "Safe" also keeps it out
/// of every anglerfish's bite (its lure and its mouth). Creatures that bounce Gulp (puffers, jellies)
/// don't block: you can always bounce past them.
@MainActor
enum CourseCheck {
    static func runFromLaunch() {
        #if !DEBUG
        return
        #endif
        let count = UserDefaults.standard.integer(forKey: "checkCourses")
        guard count > 0 else { return }
        let w: CGFloat = 402
        var blocked = 0, unsafe = 0, tight = 0
        var spots: [String: Int] = [:]
        for _ in 0..<count {
            let course = Course.make(twilight: 8, midnight: 10, width: w, sparkleKept: 0.5)
            if let y = firstWall(in: course, width: w, safe: false) {
                blocked += 1
                spots[course.chunkName(at: y, width: w), default: 0] += 1
            } else if let y = firstWall(in: course, width: w, safe: true) {
                unsafe += 1
                spots["(bite only) " + course.chunkName(at: y, width: w), default: 0] += 1
            } else if let y = firstWall(in: course, width: w, safe: true, margin: 0.02) {
                tight += 1
                spots["(tight) " + course.chunkName(at: y, width: w), default: 0] += 1
            }
        }
        print("[CourseCheck] \(count) dives: \(blocked) blocked, \(unsafe) only passable through a bite, \(tight) with a safe way under 0.04 widths wider than Gulp")
        for (name, n) in spots.sorted(by: { $0.value > $1.value }) {
            print("[CourseCheck]   \(name): \(n)")
        }
    }

    /// The highest y that Gulp can't get below, or nil if the last lamp can be reached.
    /// `margin` widens Gulp, in screen widths, to find ways that are open but too tight to swim.
    static func firstWall(in course: Course, width w: CGFloat, safe: Bool, margin: CGFloat = 0) -> CGFloat? {
        let r = w * (0.1 + margin)
        let step = w * 0.0125
        let startY = -w * 0.3
        let endY = course.lamp.y
        let columns = Int(w / step) + 1
        let rows = Int((startY - endY) / step) + 1

        struct Circle { let centre: CGPoint; let radius: CGFloat }
        var circles: [Circle] = []
        for a in course.anglers {
            for part in DiveSim.anglerShape {
                circles.append(Circle(centre: CGPoint(x: a.body.x + a.facing * part.offset.dx * w, y: a.body.y + part.offset.dy * w),
                                      radius: r + part.radius * w))
            }
            if safe {
                let lure = CGPoint(x: a.body.x + a.facing * DiveSim.lureOffset.dx * w, y: a.body.y + DiveSim.lureOffset.dy * w)
                let mouth = CGPoint(x: a.body.x + a.facing * DiveSim.mouthOffset.dx * w, y: a.body.y + DiveSim.mouthOffset.dy * w)
                circles.append(Circle(centre: lure, radius: r + w * 0.04))
                circles.append(Circle(centre: mouth, radius: r + w * 0.03))
            }
        }

        // An octopus's boulder plugs its gap until it's let go: the way round must be open without it.
        for o in course.octopi {
            circles.append(Circle(centre: o.boulder, radius: r + Course.boulderRadius * w))
        }

        // What can touch each row, so each cell only tests what's near it.
        var rowRocks = Array(repeating: [CGRect](), count: rows)
        var rowCircles = Array(repeating: [Circle](), count: rows)
        func rowRange(_ top: CGFloat, _ bottom: CGFloat) -> ClosedRange<Int>? {
            let first = max(0, Int(((startY - top) / step).rounded(.down)))
            let last = min(rows - 1, Int(((startY - bottom) / step).rounded(.up)))
            return first <= last ? first...last : nil
        }
        for rock in course.rocks {
            if let range = rowRange(rock.maxY + r, rock.minY - r) { for i in range { rowRocks[i].append(rock) } }
        }
        for c in circles {
            if let range = rowRange(c.centre.y + c.radius, c.centre.y - c.radius) { for i in range { rowCircles[i].append(c) } }
        }

        func free(_ x: CGFloat, _ row: Int) -> Bool {
            let y = startY - CGFloat(row) * step
            if x < r || x > w - r { return false }
            for rock in rowRocks[row] {
                let corner = DiveSim.cornerRadius(of: rock)
                let core = rock.insetBy(dx: corner, dy: corner)
                let cx = min(max(x, core.minX), core.maxX), cy = min(max(y, core.minY), core.maxY)
                if hypot(x - cx, y - cy) < r + corner { return false }
            }
            for c in rowCircles[row] where hypot(c.centre.x - x, c.centre.y - y) < c.radius { return false }
            return true
        }

        var reached = Array(repeating: false, count: columns * rows)
        var queue: [Int] = []
        for i in 0..<columns where free(CGFloat(i) * step, 0) {
            reached[i] = true
            queue.append(i)
        }
        var deepestRow = 0
        var head = 0
        while head < queue.count {
            let cell = queue[head]; head += 1
            let row = cell / columns, column = cell % columns
            deepestRow = max(deepestRow, row)
            if row == rows - 1 { return nil }
            for (dc, dr) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let c = column + dc, rr = row + dr
                guard c >= 0, c < columns, rr >= 0, rr < rows else { continue }
                let next = rr * columns + c
                guard !reached[next], free(CGFloat(c) * step, rr) else { continue }
                reached[next] = true
                queue.append(next)
            }
        }
        return startY - CGFloat(deepestRow) * step
    }
}
