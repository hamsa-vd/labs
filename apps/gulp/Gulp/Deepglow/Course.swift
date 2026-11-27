import CoreGraphics
import Foundation

/// The zones of the pitch that one dive goes down through.
enum Zone: Int, CaseIterable {
    case sunlit, twilight, midnight

    var name: String {
        switch self {
        case .sunlit: "Sunlit Reef"
        case .twilight: "Twilight Zone"
        case .midnight: "Midnight Zone"
        }
    }

    /// Real depths, in metres, at the top and bottom of the zone.
    var metres: (top: Double, bottom: Double) {
        switch self {
        case .sunlit: (0, 200)
        case .twilight: (200, 1000)
        case .midnight: (1000, 4000)
        }
    }

    /// Daylight left at the top and bottom of the zone: 1 at the surface, 0 none at all. The sunlit
    /// reef is short and already dimming; the twilight goes from blue dusk to black.
    var daylight: (top: Double, bottom: Double) {
        switch self {
        case .sunlit: (1, 0.45)
        case .twilight: (0.45, 0)
        case .midnight: (0, 0)
        }
    }
}

/// One dive: a short sunlit reef, then the twilight and midnight zones, each made of hand-made chunks
/// shuffled and sometimes mirrored, stacked downwards. A lamp ends each zone; the last ends the dive.
/// World coordinates: x from 0 to the screen width, y going negative as you dive.
struct Course {
    /// A seahorse holding the tallest stem of a seagrass clump (or, in the dark, a sea whip).
    struct Seahorse {
        /// Where the seahorse holds on: the point Gulp swings round.
        var pole: CGPoint
        /// Where the plant grows from, on top of a rock.
        var base: CGPoint
        var zone: Zone
    }

    /// The stretch of the dive one zone takes up, its top higher (less negative) than its bottom.
    struct Section {
        let zone: Zone
        let top: CGFloat
        let bottom: CGFloat
    }

    /// A deep-sea anglerfish: its body, and which way it faces (+1 right, -1 left). Its lure hangs in front
    /// of its head and looks just like a sparkle.
    struct Angler {
        var body: CGPoint
        var facing: CGFloat
    }

    /// An octopus on a shelf, holding a boulder that plugs a gap. When it lets go, the boulder rolls down
    /// through the gap by way of `via` and comes to rest at `rest`.
    struct Octopus {
        /// Where it sits: the shelf top under it.
        var body: CGPoint
        /// +1 holding a boulder to its right, -1 to its left.
        var facing: CGFloat
        var boulder: CGPoint
        var via: CGPoint
        var rest: CGPoint
    }

    /// A gulper eel hanging in open water, its mouth open. It spits Gulp out along `shot`, a unit vector.
    struct Gulper {
        var mouth: CGPoint
        /// +1 its mouth opens to the right, -1 to the left.
        var facing: CGFloat
        var shot: CGVector
    }

    /// From where an octopus sits to the middle of its boulder, in screen widths, facing right.
    static let boulderOffset = CGVector(dx: 0.28, dy: 0.10)
    /// The boulder's radius, in screen widths.
    static let boulderRadius: CGFloat = 0.15

    /// A cloud of bioluminescent plankton, as a circle in world points.
    struct Plankton {
        var centre: CGPoint
        var radius: CGFloat
    }

    var rocks: [CGRect] = []
    var sparkles: [CGPoint] = []
    /// Where each pufferfish hovers.
    var puffers: [CGPoint] = []
    var seahorses: [Seahorse] = []
    /// Where each moon jelly drifts.
    var jellies: [CGPoint] = []
    var anglers: [Angler] = []
    var octopi: [Octopus] = []
    var gulpers: [Gulper] = []
    /// Clouds of glowing plankton in the dark zones: invisible until Gulp swims through and stirs them into
    /// blue light. Every anglerfish hides in one.
    var plankton: [Plankton] = []
    /// Glowseeds, tucked where a bounce, a swing or a jelly reaches them.
    var seeds: [CGPoint] = []
    /// One lamp at the bottom of each zone. Waking one refills Gulp; the last ends the dive.
    var lamps: [CGPoint] = []
    /// Beside every lamp but the last, the way home: swim in to go home with your glowseeds.
    var homes: [CGPoint] = []
    var sections: [Section] = []
    /// Each chunk's name and top, in order down the dive, for test logs.
    var chunks: [(name: String, top: CGFloat)] = []
    var bottom: CGFloat = 0

    /// The name of the chunk at `y`, or "open water" between them.
    func chunkName(at y: CGFloat, width: CGFloat) -> String {
        chunks.last { y <= $0.top && y > $0.top - Chunk.height * width }?.name ?? "open water"
    }

    /// The lamp at the end of the dive.
    var lamp: CGPoint { lamps.last ?? .zero }

    /// The surface. Gulp starts just below it.
    static let surface: CGFloat = 0

    func section(at y: CGFloat) -> Section {
        sections.first { y >= $0.bottom } ?? sections.last ?? Section(zone: .sunlit, top: 0, bottom: -1)
    }

    /// How far through its zone `y` is, 0 at the top to 1 at the lamp.
    private func through(_ section: Section, at y: CGFloat) -> Double {
        Double(min(1, max(0, (section.top - y) / max(1, section.top - section.bottom))))
    }

    /// Metres below the surface.
    func metres(at y: CGFloat) -> Double {
        let s = section(at: y)
        let range = s.zone.metres
        return range.top + (range.bottom - range.top) * through(s, at: y)
    }

    /// Daylight left at `y`, 1 at the surface to 0 in the midnight zone.
    func daylight(at y: CGFloat) -> Double {
        let s = section(at: y)
        let t = through(s, at: y)
        let light = s.zone.daylight
        // Eased, so the dusk deepens fast early in the twilight and the last of it lingers.
        let eased = s.zone == .twilight ? pow(t, 0.6) : t
        return light.top + (light.bottom - light.top) * eased
    }

    /// The y where `zone` starts.
    func top(of zone: Zone) -> CGFloat {
        sections.first { $0.zone == zone }?.top ?? 0
    }

    /// `twilight` and `midnight` are how many chunks each of those zones has. The sunlit reef is always
    /// the same three: the pufferfish and seahorse chunks, so every dive meets both, and one easy chunk.
    static func make(twilight: Int, midnight: Int, width w: CGFloat, sparkleKept deep: Double) -> Course {
        var course = Course()
        // A warm-up line straight down from the start, so the first flick finds something.
        for i in 0..<5 {
            course.sparkles.append(CGPoint(x: w * 0.5, y: -w * (0.95 + 0.13 * CGFloat(i))))
        }
        var top = -w * 1.8
        var sectionTop = Course.surface

        func lay(_ chunk: Chunk, zone: Zone, keep: Double) {
            let mirrored = Bool.random()
            func x(_ value: CGFloat, width: CGFloat = 0) -> CGFloat {
                (mirrored ? 1 - value - width : value) * w
            }
            func point(_ p: CGPoint) -> CGPoint { CGPoint(x: x(p.x), y: top - p.y * w) }
            for r in chunk.rocks {
                course.rocks.append(CGRect(x: x(r.minX, width: r.width), y: top - r.maxY * w,
                                           width: r.width * w, height: r.height * w))
            }
            // Deeper down there's less sparkle, so chains, bounces and jellies matter more.
            course.sparkles += chunk.sparkles.filter { _ in Double.random(in: 0..<1) < keep }.map(point)
            course.puffers += chunk.puffers.map(point)
            course.seahorses += chunk.seahorses.map { Seahorse(pole: point($0.pole), base: point($0.base), zone: zone) }
            course.jellies += chunk.jellies.map(point)
            course.anglers += chunk.anglers.map { Angler(body: point($0.body), facing: mirrored ? -$0.facing : $0.facing) }
            course.octopi += chunk.octopi.map { o in
                let facing: CGFloat = mirrored ? -o.facing : o.facing
                let body = point(o.body)
                let boulder = CGPoint(x: body.x + facing * Course.boulderOffset.dx * w, y: body.y + Course.boulderOffset.dy * w)
                return Octopus(body: body, facing: facing, boulder: boulder, via: point(o.via), rest: point(o.rest))
            }
            course.gulpers += chunk.gulpers.map { g in
                Gulper(mouth: point(g.mouth), facing: mirrored ? -g.facing : g.facing,
                       shot: CGVector(dx: (mirrored ? -1 : 1) * g.shot.dx, dy: -g.shot.dy).normalized)
            }
            course.seeds += chunk.seeds.map(point)
            // Plankton in the dark: round every anglerfish, and drifting clouds, more of them deeper down.
            if zone != .sunlit {
                for a in chunk.anglers {
                    course.plankton.append(Plankton(centre: point(a.body), radius: w * 0.42))
                }
                let clouds = zone == .midnight ? Int.random(in: 1...2) : (Bool.random() ? 1 : 0)
                for _ in 0..<clouds {
                    let centre = CGPoint(x: CGFloat.random(in: 0.15...0.85), y: CGFloat.random(in: 0.2...1.4))
                    course.plankton.append(Plankton(centre: point(centre), radius: w * CGFloat.random(in: 0.28...0.45)))
                }
            }
            course.chunks.append((chunk.name, top))
            top -= Chunk.height * w
        }

        /// Open water with the zone's lamp in the middle.
        func lampBreak(ending zone: Zone) {
            let lamp = CGPoint(x: w / 2, y: top - w * 0.55)
            course.lamps.append(lamp)
            // The way home sits to one side, a little below the lamp, so it's on screen under the banner
            // as Gulp wakes the lamp. The way down is the middle.
            if zone != .midnight {
                course.homes.append(CGPoint(x: w * (Bool.random() ? 0.17 : 0.83), y: lamp.y - w * 0.28))
            }
            top -= w * 1.1
            course.sections.append(Section(zone: zone, top: sectionTop, bottom: lamp.y))
            sectionTop = lamp.y
        }

        // Sunlit reef: short, bright, and where you meet the creatures.
        let easy: [Chunk] = [.diagonal, .slalom, .open, .pillars]
        for chunk in [Chunk.bumper, .carousel].shuffled() + [easy.randomElement()!] {
            lay(chunk, zone: .sunlit, keep: 1)
        }
        lampBreak(ending: .sunlit)

        // Twilight: the moon jelly is met second, before the sparkle thins out.
        let middle = (1 + deep) / 2
        var twilightOrder = Chunk.sequence(from: Chunk.all, count: max(2, twilight))
        twilightOrder.removeAll { $0.name == "jellyfield" }
        twilightOrder.insert(.jellyfield, at: 1)
        for chunk in twilightOrder.prefix(max(2, twilight)) {
            lay(chunk, zone: .twilight, keep: middle)
        }
        lampBreak(ending: .twilight)

        // Midnight: twice as many creature chunks, the least sparkle, and anglerfish.
        var midnightOrder = Chunk.sequence(from: Chunk.all + Chunk.creatures + Chunk.deep, count: max(2, midnight))
        #if DEBUG
        // Launching with `-chunk lure` (any chunk's name) puts that chunk first in the midnight zone, for testing.
        if let name = UserDefaults.standard.string(forKey: "chunk"),
           let forced = (Chunk.all + Chunk.deep).first(where: { $0.name == name }) {
            midnightOrder.insert(forced, at: 0)
        }
        #endif
        for chunk in midnightOrder {
            lay(chunk, zone: .midnight, keep: deep)
        }
        lampBreak(ending: .midnight)

        // No sparkle or glowseed near a way home, so nothing leads Gulp into it by accident.
        let homes = course.homes
        course.sparkles.removeAll { s in homes.contains { $0.distance(to: s) < w * 0.3 } }
        course.seeds.removeAll { s in homes.contains { $0.distance(to: s) < w * 0.3 } }
        course.bottom = top - w * 0.6
        return course
    }
}

/// A hand-made piece of reef. Units are screen widths; y goes down from the chunk's top.
private struct Chunk {
    static let height: CGFloat = 1.6

    var name: String
    var rocks: [CGRect]
    var sparkles: [CGPoint]
    var puffers: [CGPoint] = []
    var seahorses: [(pole: CGPoint, base: CGPoint)] = []
    var jellies: [CGPoint] = []
    var seeds: [CGPoint] = []
    /// Anglerfish bodies and facings. The lure hangs 0.27 widths ahead of the body and 0.32 above it.
    var anglers: [(body: CGPoint, facing: CGFloat)] = []
    /// Octopuses: where each sits on its shelf and which way it holds its boulder (which sits
    /// `Course.boulderOffset` from it), and the boulder's way down when it's let go.
    var octopi: [(body: CGPoint, facing: CGFloat, via: CGPoint, rest: CGPoint)] = []
    /// Gulper eels: the mouth, the way it opens, and the way it spits (y down, like the rest of a chunk).
    var gulpers: [(mouth: CGPoint, facing: CGFloat, shot: CGVector)] = []

    static let all: [Chunk] = [diagonal, slalom, gap, orbit, open, pillars, bumper, carousel, pinball, jellyfield, den]
    static let creatures: [Chunk] = [bumper, carousel, pinball, jellyfield, den]
    /// Only in the midnight zone.
    static let deep: [Chunk] = [lure, twinLure, gulper]

    /// An octopus on a shelf, its boulder plugging the gap in the middle, and the sparkle leading to it.
    /// Touch it (or glow near it) and it lets go: the boulder rolls down through the gap onto the ledge
    /// below, and the short way down opens, with a glowseed just under it. The long way is the narrow
    /// passage round the far end of the shelf.
    static let den = Chunk(
        name: "den",
        rocks: [CGRect(x: 0, y: 0.88, width: 0.36, height: 0.14), CGRect(x: 0.64, y: 0.88, width: 0.1, height: 0.14),
                CGRect(x: 0, y: 1.42, width: 0.3, height: 0.12)],
        sparkles: [CGPoint(x: 0.64, y: 0.1), CGPoint(x: 0.54, y: 0.24), CGPoint(x: 0.45, y: 0.38), CGPoint(x: 0.37, y: 0.52),
                   CGPoint(x: 0.3, y: 0.64), CGPoint(x: 0.25, y: 0.74),
                   CGPoint(x: 0.56, y: 1.26), CGPoint(x: 0.6, y: 1.42), CGPoint(x: 0.54, y: 1.56),
                   CGPoint(x: 0.88, y: 0.62), CGPoint(x: 0.88, y: 0.86), CGPoint(x: 0.86, y: 1.1)],
        seeds: [CGPoint(x: 0.5, y: 1.1)],
        octopi: [(body: CGPoint(x: 0.22, y: 0.88), facing: 1, via: CGPoint(x: 0.56, y: 1.35), rest: CGPoint(x: 0.16, y: 1.27))])

    /// A gulper eel hanging under a line of sparkle, its mouth open. Swim in and it swallows Gulp, then
    /// spits it like a cannon down through the narrow gap in the shelf below, along a line of sparkle to a
    /// glowseed. Without it, you thread the gap yourself.
    static let gulper = Chunk(
        name: "gulper",
        rocks: [CGRect(x: 0, y: 1.0, width: 0.42, height: 0.12), CGRect(x: 0.69, y: 1.0, width: 0.31, height: 0.12)],
        sparkles: [CGPoint(x: 0.76, y: 0.04), CGPoint(x: 0.67, y: 0.14), CGPoint(x: 0.58, y: 0.24), CGPoint(x: 0.49, y: 0.32),
                   CGPoint(x: 0.48, y: 0.69), CGPoint(x: 0.52, y: 0.89), CGPoint(x: 0.6, y: 1.28), CGPoint(x: 0.63, y: 1.46)],
        seeds: [CGPoint(x: 0.61, y: 1.37)],
        gulpers: [(mouth: CGPoint(x: 0.42, y: 0.42), facing: 1, shot: CGVector(dx: 0.2, dy: 0.98))])

    /// An anglerfish on a shelf, its lure at the end of a line of sparkle: chain down the line and it bites.
    /// The safe way is the longer line down the right. A glowseed waits behind its head, where it can't see.
    static let lure = Chunk(
        name: "lure",
        rocks: [CGRect(x: 0, y: 0.95, width: 0.44, height: 0.14), CGRect(x: 0.76, y: 1.28, width: 0.24, height: 0.12)],
        sparkles: [CGPoint(x: 0.18, y: 0.02), CGPoint(x: 0.29, y: 0.12), CGPoint(x: 0.4, y: 0.21), CGPoint(x: 0.47, y: 0.27),
                   CGPoint(x: 0.84, y: 0.22), CGPoint(x: 0.82, y: 0.42), CGPoint(x: 0.76, y: 0.62), CGPoint(x: 0.68, y: 0.82),
                   CGPoint(x: 0.62, y: 1.02), CGPoint(x: 0.52, y: 1.2), CGPoint(x: 0.42, y: 1.4)],
        seeds: [CGPoint(x: 0.08, y: 0.4)],
        anglers: [(body: CGPoint(x: 0.27, y: 0.64), facing: 1)])

    /// Two anglerfish on opposite walls, their lures hung in a straight column of sparkle. Dart straight
    /// down and both bite; weave round each lure and it's safe. A glowseed waits behind the lower one.
    static let twinLure = Chunk(
        name: "twin lure",
        rocks: [CGRect(x: 0, y: 0.74, width: 0.2, height: 0.12), CGRect(x: 0.66, y: 1.41, width: 0.34, height: 0.12)],
        sparkles: [CGPoint(x: 0.5, y: 0.0), CGPoint(x: 0.5, y: 0.4), CGPoint(x: 0.5, y: 0.55), CGPoint(x: 0.5, y: 1.02),
                   CGPoint(x: 0.5, y: 1.16), CGPoint(x: 0.5, y: 1.32), CGPoint(x: 0.5, y: 1.48),
                   CGPoint(x: 0.2, y: 0.1), CGPoint(x: 0.12, y: 0.22),
                   CGPoint(x: 0.46, y: 0.62), CGPoint(x: 0.36, y: 0.8), CGPoint(x: 0.38, y: 1.0)],
        seeds: [CGPoint(x: 0.9, y: 0.92)],
        anglers: [(body: CGPoint(x: 0.2, y: 0.47), facing: 1), (body: CGPoint(x: 0.84, y: 1.14), facing: -1)])

    /// `count` chunks drawn from `pool`, reshuffled as it runs out, never the same chunk twice in a row.
    static func sequence(from pool: [Chunk], count: Int) -> [Chunk] {
        var order: [Chunk] = []
        var bag: [Chunk] = []
        while order.count < count {
            if bag.isEmpty { bag = pool.shuffled() }
            let pick = bag.firstIndex { $0.name != order.last?.name } ?? 0
            order.append(bag.remove(at: pick))
        }
        return order
    }

    /// A long diagonal line: one clean flick takes the whole chain.
    static let diagonal = Chunk(
        name: "diagonal",
        rocks: [CGRect(x: 0.62, y: 0.25, width: 0.38, height: 0.14)],
        sparkles: (0..<7).map { CGPoint(x: 0.15 + 0.1 * CGFloat($0), y: 0.2 + 0.16 * CGFloat($0)) })

    /// Two shelves to weave between, with the sparkle following the S.
    static let slalom = Chunk(
        name: "slalom",
        rocks: [CGRect(x: 0, y: 0.3, width: 0.55, height: 0.12), CGRect(x: 0.45, y: 0.95, width: 0.55, height: 0.12)],
        sparkles: [CGPoint(x: 0.8, y: 0.25), CGPoint(x: 0.78, y: 0.45), CGPoint(x: 0.7, y: 0.6),
                   CGPoint(x: 0.55, y: 0.7), CGPoint(x: 0.4, y: 0.78), CGPoint(x: 0.25, y: 0.9),
                   CGPoint(x: 0.2, y: 1.1), CGPoint(x: 0.3, y: 1.3)])

    /// A narrow gap only a straight dart gets through cleanly.
    static let gap = Chunk(
        name: "gap",
        rocks: [CGRect(x: 0, y: 0.7, width: 0.37, height: 0.16), CGRect(x: 0.63, y: 0.7, width: 0.37, height: 0.16)],
        sparkles: (0..<8).map { CGPoint(x: 0.5, y: 0.25 + 0.15 * CGFloat($0)) })

    /// A ring of sparkle round a rock: chain it with flicks that curve round.
    static let orbit = Chunk(
        name: "orbit",
        rocks: [CGRect(x: 0.4, y: 0.62, width: 0.2, height: 0.2)],
        sparkles: stride(from: 0.0, to: 330.0, by: 30.0).map { degrees in
            let a = degrees * .pi / 180
            return CGPoint(x: 0.5 + 0.33 * cos(a), y: 0.72 + 0.33 * sin(a))
        })

    /// Open water with a little scattered sparkle and a pufferfish: a breather.
    static let open = Chunk(
        name: "open",
        rocks: [],
        sparkles: [CGPoint(x: 0.3, y: 0.3), CGPoint(x: 0.7, y: 0.5), CGPoint(x: 0.4, y: 0.8),
                   CGPoint(x: 0.6, y: 1.1), CGPoint(x: 0.35, y: 1.35)],
        puffers: [CGPoint(x: 0.72, y: 0.9)])

    /// Three boulders and a zigzag between them.
    static let pillars = Chunk(
        name: "pillars",
        rocks: [CGRect(x: 0.1, y: 0.35, width: 0.2, height: 0.2), CGRect(x: 0.68, y: 0.75, width: 0.2, height: 0.2),
                CGRect(x: 0.22, y: 1.15, width: 0.2, height: 0.2)],
        sparkles: [CGPoint(x: 0.5, y: 0.3), CGPoint(x: 0.45, y: 0.5), CGPoint(x: 0.4, y: 0.65),
                   CGPoint(x: 0.48, y: 0.8), CGPoint(x: 0.56, y: 0.95), CGPoint(x: 0.6, y: 1.1),
                   CGPoint(x: 0.55, y: 1.27)])

    /// A pufferfish above a long shelf. The sparkle leads into it; touch it and it puffs into a bumper that
    /// throws you on without a bump. A glowseed waits under the overhang on the far side: bounce up into
    /// it, or swim round the overhang's end and back.
    static let bumper = Chunk(
        name: "bumper",
        rocks: [CGRect(x: 0, y: 0.2, width: 0.34, height: 0.1), CGRect(x: 0, y: 1.0, width: 0.62, height: 0.12)],
        sparkles: [CGPoint(x: 0.82, y: 0.15), CGPoint(x: 0.74, y: 0.3), CGPoint(x: 0.64, y: 0.44),
                   CGPoint(x: 0.54, y: 0.56), CGPoint(x: 0.82, y: 0.86), CGPoint(x: 0.82, y: 1.06),
                   CGPoint(x: 0.74, y: 1.28), CGPoint(x: 0.6, y: 1.44)],
        puffers: [CGPoint(x: 0.34, y: 0.74)],
        seeds: [CGPoint(x: 0.12, y: 0.44)])

    /// A seahorse on its plant, ringed by sparkle. Swim into it and Gulp swings round the ring in one go
    /// and flies off. A glowseed waits under the shelf on the far side.
    static let carousel = Chunk(
        name: "carousel",
        // The rock under the plant sits clear of the swing (ring radius plus Gulp's own).
        rocks: [CGRect(x: 0.41, y: 1.22, width: 0.18, height: 0.16), CGRect(x: 0.76, y: 0.98, width: 0.24, height: 0.1)],
        sparkles: stride(from: 150.0, through: 390.0, by: 30.0).map { degrees in
            let a = degrees * .pi / 180
            return CGPoint(x: 0.5 + 0.3 * cos(a), y: 0.7 + 0.3 * sin(a))
        },
        seahorses: [(pole: CGPoint(x: 0.5, y: 0.7), base: CGPoint(x: 0.5, y: 1.22))],
        seeds: [CGPoint(x: 0.9, y: 1.22)])

    /// Three pufferfish down alternate walls, with the sparkle zigzagging between them: bounce from one
    /// to the next and the chain never breaks. A glowseed sits high on the far wall, where the first
    /// bounce points.
    static let pinball = Chunk(
        name: "pinball",
        rocks: [CGRect(x: 0, y: 0.5, width: 0.1, height: 0.5), CGRect(x: 0.9, y: 0.3, width: 0.1, height: 0.9)],
        sparkles: [CGPoint(x: 0.5, y: 0.22), CGPoint(x: 0.45, y: 0.45), CGPoint(x: 0.55, y: 0.62),
                   CGPoint(x: 0.5, y: 0.85), CGPoint(x: 0.45, y: 1.05), CGPoint(x: 0.55, y: 1.25),
                   CGPoint(x: 0.5, y: 1.45)],
        puffers: [CGPoint(x: 0.24, y: 0.36), CGPoint(x: 0.74, y: 0.78), CGPoint(x: 0.26, y: 1.2)],
        seeds: [CGPoint(x: 0.82, y: 0.2)])

    /// Moon jellies and hardly any sparkle: in the dark, the jellies are the light. Bounce off one that's
    /// still glowing and it gives you some of its light.
    static let jellyfield = Chunk(
        name: "jellyfield",
        rocks: [CGRect(x: 0.72, y: 1.3, width: 0.28, height: 0.12)],
        sparkles: [CGPoint(x: 0.6, y: 0.18), CGPoint(x: 0.45, y: 0.95), CGPoint(x: 0.3, y: 1.45)],
        jellies: [CGPoint(x: 0.3, y: 0.42), CGPoint(x: 0.7, y: 0.78), CGPoint(x: 0.34, y: 1.12)],
        seeds: [CGPoint(x: 0.88, y: 1.18)])
}
