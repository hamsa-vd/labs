import SwiftUI

struct SunbreakStage: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let run: SunbreakRun
    let size: CGSize

    private let foam = Color(hex: 0xD7FFF6)

    var body: some View {
        let night = reduceMotion ? (run.nightAmount >= 0.5 ? 1.0 : 0.0) : run.nightAmount
        let distance = run.distance
        let visible = run.visibleEncounters.reversed()
        ZStack {
            ZStack {
                scenery("sunbreak-day")
                scenery("sunbreak-night").opacity(night)
            }
            .scaleEffect(reduceMotion ? 1 : 1 + 0.09 * distance / SunbreakRun.duration,
                         anchor: UnitPoint(x: 0.5, y: 0.37))
            current(at: reduceMotion ? 0 : distance)

            ForEach(visible) { encounter in
                if encounter.distance >= distance { piece(encounter, night: night) }
            }

            whale(night: night)

            ForEach(visible) { encounter in
                if encounter.distance < distance { piece(encounter, night: night) }
            }

            if !reduceMotion {
                bubbles
                feedback
            }
        }
        .frame(width: size.width, height: size.height)
        .clipped()
        .accessibilityHidden(true)
    }

    private func scenery(_ asset: String) -> some View {
        Image(asset)
            .resizable()
            .scaledToFill()
            .frame(width: size.width, height: size.height)
            .clipped()
    }

    private func piece(_ encounter: SunbreakRun.Encounter, night: Double) -> some View {
        let ahead = encounter.distance - run.distance
        let depth = depth(at: ahead)
        let location = point(lane: Double(encounter.lane.rawValue), ahead: ahead)
        let snack = encounter.kind == .krill
        let width = size.width * (snack ? 0.12 : 0.25) * (0.20 + 0.80 * depth)
        let hint = run.nextHazard?.id == encounter.id ? encounter.kind.actionSymbol : nil

        return Image("sunbreak-\(encounter.kind.rawValue)")
            .resizable()
            .scaledToFit()
            .frame(width: width, height: width)
            .brightness(-0.09 * night)
            .overlay(alignment: .top) {
                if let hint {
                    Image(systemName: hint)
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(Color(hex: 0x1A2842))
                        .frame(width: 31, height: 31)
                        .background(Color(hex: 0xFFE3A4), in: Circle())
                        .shadow(color: .black.opacity(0.30), radius: 5, y: 2)
                        .offset(y: -12)
                }
            }
            .position(x: location.x, y: location.y - width * (snack ? 0.32 : 0.14))
            .opacity(min(1, max(0, (SunbreakRun.sightDistance - ahead) * 2.6)))
    }

    private func whale(night: Double) -> some View {
        let bodyWidth = min(size.width * 0.31, 156)
        let surface = point(lane: run.position, ahead: 0)
        let height = run.height
        let dive = max(0, -height)
        let altitude = height >= 0 ? height * size.height * 0.145 : height * size.height * 0.078
        let bank = (Double(run.lane.rawValue) - run.position) * 13
        let bob = reduceMotion ? 0 : sin(run.distance * 7.2) * 2.4
        let hitTime = run.lastBump.map { run.elapsed - $0.time } ?? 1
        let bump = reduceMotion || hitTime >= 0.4 ? 0 : sin(hitTime * 60) * (1 - hitTime / 0.4) * 7
        return ZStack {
            Ellipse()
                .fill(Color(hex: 0x073E67).opacity(0.31 + dive * 0.23))
                .frame(width: bodyWidth * 0.76, height: bodyWidth * 0.19)
                .blur(radius: 3)
                .position(x: surface.x, y: surface.y + 5)

            Image("sunbreak-whale")
                .resizable()
                .scaledToFit()
                .frame(width: bodyWidth, height: bodyWidth)
                .rotationEffect(.degrees(reduceMotion ? 0 : bank + bump))
                .scaleEffect(x: 1 - 0.07 * dive, y: 1 + 0.10 * max(0, height))
                .brightness(-0.09 * night - 0.16 * dive)
                .opacity(1 - 0.24 * dive)
                .position(x: surface.x, y: surface.y - bodyWidth * 0.27 - altitude + bob)
        }
    }

    private func depth(at ahead: Double) -> Double {
        pow(1 - min(1, max(0, ahead / SunbreakRun.sightDistance)), 1.9)
    }

    private func point(lane: Double, ahead: Double) -> CGPoint {
        let depth = depth(at: ahead)
        let vertical = 0.39 + 0.40 * depth + max(0, -ahead) * 0.23
        return CGPoint(x: size.width * (0.5 + 0.245 * lane * (0.31 + 0.69 * depth)),
                       y: size.height * vertical)
    }

    private func current(at distance: Double) -> some View {
        Canvas { context, _ in
            let period = SunbreakRun.sightDistance + 0.90
            for index in 0..<10 {
                let ahead = SunbreakRun.sightDistance
                    - (distance + Double(index) * period / 10).truncatingRemainder(dividingBy: period)
                let depth = depth(at: ahead)
                let alpha = 0.27 * min(1, (SunbreakRun.sightDistance - ahead) * 2)
                for lane in [-0.50, 0.50] {
                    let first = point(lane: lane, ahead: ahead + 0.055)
                    let end = point(lane: lane, ahead: ahead - 0.06 - 0.11 * depth)
                    var streak = Path()
                    streak.move(to: first)
                    streak.addQuadCurve(to: end, control: CGPoint(x: (first.x + end.x) / 2 + 3.6 * depth,
                                                                   y: (first.y + end.y) / 2))
                    context.stroke(streak, with: .color(foam.opacity(alpha)),
                                   style: StrokeStyle(lineWidth: 0.7 + depth * 2.1, lineCap: .round))
                }
            }
            guard run.height < 0.26 else { return }
            let anchor = point(lane: run.position, ahead: 0)
            let size = size.width * 0.12
            for index in 0..<3 {
                let phase = (distance * 2 + Double(index) / 3).truncatingRemainder(dividingBy: 1)
                let width = size * (0.81 + phase * 1.46)
                let bounds = CGRect(x: anchor.x - width / 2, y: anchor.y + phase * 30,
                                    width: width, height: width * 0.24)
                context.stroke(Path(ellipseIn: bounds), with: .color(foam.opacity(0.50 * (1 - phase))),
                               lineWidth: 1 + phase)
            }
        }
    }

    private var bubbles: some View {
        Canvas { context, _ in
            let phase = (run.distance - 2.6).truncatingRemainder(dividingBy: 7.2)
            guard phase > 0, phase < 1.10, !run.finished else { return }
            let anchor = point(lane: run.position, ahead: 0)
            for index in 0..<3 {
                let progress = phase - Double(index) * 0.12
                guard progress > 0, progress < 0.87 else { continue }
                let rise = progress / 0.87
                let radius = size.width * (index == 0 ? 0.041 : 0.022) * sqrt(rise)
                let center = CGPoint(x: anchor.x + Double(index - 1) * 17 * rise,
                                     y: anchor.y + 15 + rise * 35)
                let rect = CGRect(x: center.x - radius, y: center.y - radius, width: radius * 2, height: radius * 2)
                let alpha = min(1, (1 - rise) * 4)
                let circle = Path(ellipseIn: rect)
                context.fill(circle, with: .radialGradient(Gradient(colors: [.clear, foam.opacity(alpha * 0.51)]),
                                                           center: center, startRadius: 0, endRadius: radius))
                context.stroke(circle, with: .color(foam.opacity(alpha * 0.72)), lineWidth: 1)
                let shine = CGRect(x: center.x - radius * 0.52, y: center.y - radius * 0.56,
                                   width: radius * 0.40, height: radius * 0.18)
                context.fill(Path(ellipseIn: shine), with: .color(.white.opacity(alpha)))
            }
        }
    }

    private var feedback: some View {
        Canvas { context, _ in
            guard let event = [run.lastPickup, run.lastBump].compactMap({ $0 }).max(by: { $0.time < $1.time }) else { return }
            let progress = (run.elapsed - event.time) / 0.42
            guard progress >= 0, progress < 1 else { return }
            let tint = event.encounter.kind == .krill ? Color(hex: 0xFFE6AF) : Color(hex: 0xFF8D8C)
            let point = point(lane: Double(event.encounter.lane.rawValue), ahead: 0)
            for index in 0..<8 {
                let angle = Double(index) * .pi / 4
                let radius = 24 + progress * 49
                let x = point.x + cos(angle) * radius
                let y = point.y - 24 + sin(angle) * radius * 0.46
                let diameter = (1 - progress) * 6
                let dot = Path(ellipseIn: CGRect(x: x, y: y, width: diameter, height: diameter))
                context.fill(dot, with: .color(tint.opacity(1 - progress)))
            }
        }
    }
}
