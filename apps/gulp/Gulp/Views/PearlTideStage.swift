import RealityKit
import SwiftUI

struct PearlTideStage: View {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    let hydration: PearlTideHydration
    let round: PearlTideRound?
    let heroHidden: Bool
    let loadsScene: Bool
    let canSteer: Bool
    let steer: (PearlTideRound.Lane) -> Void
    let onHeroFrame: (CGRect) -> Void
    let onStageReady: () -> Void

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let elapsed = round?.elapsed ?? 0
            let active = round?.finished == false
            let pearls = displayedPearls(in: size)
            let latestCatch = round?.pops.last
            let reacts = latestCatch.map { elapsed - $0.time < 0.19 } ?? false
            let position = round?.position ?? 0
            let lane = round?.selectedLane ?? .center
            let width = min(152, size.width * 0.42)
            let pad = Self.point(lane: position, flight: 1, in: size)
            let center = CGPoint(x: pad.x, y: pad.y - width * 0.04)
            let steering = Double(lane.rawValue) - position
            let bank = reduceMotion ? 0 : -0.18 * steering
            let pose = GulpWhalePose(center: center, width: width,
                                     yaw: reduceMotion ? 0 : 0.42 * steering,
                                     roll: bank, stroke: elapsed * 7,
                                     effort: reduceMotion ? 0 : 0.55 + min(0.45, abs(steering)))
            let look = GulpWhaleLook(fill: hydration.fill, overfull: hydration.overfull,
                                     gulping: reacts, colorScheme: colorScheme)
            ZStack {
                waterDetails(selectedLane: lane)

                Color.clear
                    .frame(width: width, height: width * WhaleMascot.aspect)
                    .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { frame in
                        if heroHidden { onHeroFrame(frame) }
                    }
                    .position(center)
                    .allowsHitTesting(false)
                    .accessibilityElement()
                    .accessibilityLabel(hydration.overfull ? "Gulp the whale, too full"
                                        : "Gulp the whale, \(Int(min(max(hydration.fill, 0), 1) * 100)) percent full")
                    .accessibilityHidden(heroHidden)

                ForEach(pearls) { pearl in
                    bubble(pearl)
                        .position(pearl.center)
                }
                .accessibilityHidden(true)

                if loadsScene {
                    let projection = GulpWhaleProjection(size: size)
                    if !heroHidden {
                        GulpWhaleScene(projection: projection, pose: pose, look: look)
                            .frame(width: size.width, height: size.height)
                            .allowsHitTesting(false)
                            .accessibilityHidden(true)
                    }
                    PearlTideScene(pearls: pearls, projection: projection, onStageReady: onStageReady)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                } else {
                    PearlSilhouettes(pearls: pearls)
                }

                if active && !reduceMotion {
                    ForEach(round?.pops ?? []) { pop in
                        let point = Self.point(lane: Double(pop.pearl.lane.rawValue), flight: 1, in: size)
                        burst(pop, age: (elapsed - pop.time) / PearlTideRound.popDuration)
                            .position(x: point.x, y: point.y - 36)
                    }
                    .allowsHitTesting(false)
                    .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
            .gesture(SpatialTapGesture().onEnded { tap in
                guard canSteer, !voiceOver else { return }
                let third = size.width / 3
                let lane: PearlTideRound.Lane = tap.location.x < third ? .left
                    : tap.location.x > third * 2 ? .right : .center
                steer(lane)
            })
        }
    }

    private func displayedPearls(in size: CGSize) -> [ProjectedPearl] {
        if let round, !round.finished {
            return round.pearls.map { pearl in
                let age = round.elapsed - pearl.born
                let flight = round.mode == .practice ? 0.64 : age / hydration.catchOpens
                return projected(pearl, flight: flight, in: size)
            }
        }
        return []
    }

    private func projected(_ pearl: PearlTideRound.Pearl, flight: Double, in size: CGSize) -> ProjectedPearl {
        let distance = min(1, flight)
        let depth = Float(7.4 - 3.1 * distance)
        let base = min(68, size.width * 0.20, size.height * 0.20)
        let scale = (0.60 + 0.40 * distance) * (pearl.isGolden ? 1.13 : 1)
        return ProjectedPearl(id: pearl.id, isGolden: pearl.isGolden,
                              center: Self.point(lane: Double(pearl.lane.rawValue), flight: flight, in: size),
                              diameter: base * scale, depth: depth)
    }

    private static func point(lane: Double, flight: Double, in size: CGSize) -> CGPoint {
        let spread = 0.55 + 0.45 * min(1, flight)
        let y = 0.10 + 0.64 * min(flight, 1) + 0.24 * max(0, flight - 1)
        return CGPoint(x: size.width * (0.5 + 0.32 * spread * lane), y: size.height * y)
    }

    private func bubble(_ pearl: ProjectedPearl) -> some View {
        let tint = pearl.isGolden ? Color(hex: 0xFFD68D) : Color(hex: 0xA3F2F6)
        return ZStack {
            Circle()
                .fill(.radialGradient(colors: [tint.opacity(0.22), tint.opacity(0.035), tint.opacity(0.12)],
                                      center: .center, startRadius: 0, endRadius: pearl.diameter / 2))
                .strokeBorder(tint.opacity(0.23), lineWidth: 1)
            Circle()
                .trim(from: 0, to: 0.88)
                .stroke(.linearGradient(colors: [tint, tint.opacity(0.24)], startPoint: .top, endPoint: .bottom),
                        style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
            Circle()
                .trim(from: 0.57, to: 0.69)
                .stroke(.white.opacity(0.72), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                .padding(5)
            if pearl.isGolden {
                Image(systemName: "sparkle")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(tint)
                    .shadow(color: tint.opacity(0.6), radius: 5)
                    .offset(x: pearl.diameter * 0.36, y: -pearl.diameter * 0.35)
            }
        }
        .frame(width: pearl.diameter, height: pearl.diameter)
    }

    private func burst(_ pop: PearlTideRound.Catch, age: Double) -> some View {
        let tint = pop.pearl.isGolden || pop.combo ? Color(hex: 0xFFD68D) : Color(hex: 0xA3F2F6)
        return ZStack {
            Circle()
                .strokeBorder(tint.opacity((1 - age) * 0.55), lineWidth: 1.5)
                .frame(width: 58 + age * 63, height: 58 + age * 63)
            ForEach(0..<7) { index in
                let angle = Double(index) * .pi * 2 / 7
                Circle()
                    .fill(tint.opacity(1 - age))
                    .frame(width: index.isMultiple(of: 2) ? 5 : 3)
                    .offset(x: cos(angle) * (19 + age * 38), y: sin(angle) * (19 + age * 38))
            }
            Text("+\(pop.points)")
                .font(.display(25, .black))
                .foregroundStyle(tint)
                .opacity(min(1, (1 - age) * 2.4))
                .offset(y: -age * 47)
        }
    }

    private func waterDetails(selectedLane: PearlTideRound.Lane) -> some View {
        Canvas { context, size in
            let w = size.width
            let h = size.height
            let mint = Color(hex: 0xA3F2F6)
            for lane in PearlTideRound.Lane.allCases {
                let top = Self.point(lane: Double(lane.rawValue), flight: 0, in: size)
                let pad = Self.point(lane: Double(lane.rawValue), flight: 1, in: size)
                let active = lane == selectedLane
                var current = Path()
                current.move(to: CGPoint(x: top.x - w * 0.044, y: 0))
                current.addLine(to: CGPoint(x: top.x + w * 0.044, y: 0))
                current.addQuadCurve(to: CGPoint(x: pad.x + w * 0.14, y: pad.y),
                                     control: CGPoint(x: pad.x + w * 0.045, y: h * 0.42))
                current.addLine(to: CGPoint(x: pad.x - w * 0.14, y: pad.y))
                current.addQuadCurve(to: CGPoint(x: top.x - w * 0.044, y: 0),
                                     control: CGPoint(x: pad.x - w * 0.045, y: h * 0.42))
                current.closeSubpath()
                context.fill(current, with: .linearGradient(Gradient(colors: [.clear, mint.opacity(active ? 0.15 : 0.07)]),
                                                            startPoint: .zero, endPoint: pad))

                let ring = CGRect(x: pad.x - w * 0.139, y: pad.y + 9, width: w * 0.278, height: h * 0.105)
                context.fill(Path(ellipseIn: ring), with: .color(mint.opacity(active ? 0.14 : 0.048)))
                context.stroke(Path(ellipseIn: ring), with: .color(mint.opacity(active ? 0.65 : 0.19)),
                               lineWidth: active ? 1.5 : 1)
                context.stroke(Path(ellipseIn: ring.insetBy(dx: -7, dy: -4)),
                               with: .color(mint.opacity(active ? 0.23 : 0.085)))
            }
            for index in 0..<27 {
                let x = w * CGFloat((index * 73 + 13) % 101) / 101
                let y = h * CGFloat((index * 47 + 31) % 103) / 103
                let radius = CGFloat(index % 4) * 0.55 + 0.8
                let dot = Path(ellipseIn: CGRect(x: x, y: y, width: radius * 2, height: radius * 2))
                context.fill(dot, with: .color(Color(hex: 0xA3F2F6, opacity: index % 6 == 0 ? 0.35 : 0.14)))
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

private struct ProjectedPearl: Identifiable, Equatable {
    let id: Int
    let isGolden: Bool
    let center: CGPoint
    let diameter: CGFloat
    let depth: Float
}

/// Keeps the pearls visible during the match cut and while RealityKit starts.
private struct PearlSilhouettes: View {
    let pearls: [ProjectedPearl]

    var body: some View {
        ForEach(pearls) { pearl in
            Circle()
                .fill(.radialGradient(
                    colors: [.white, Color(hex: pearl.isGolden ? 0xFFC66B : 0x92BDEB)],
                    center: .topLeading, startRadius: 0, endRadius: pearl.diameter * 0.68))
                .frame(width: pearl.diameter * 0.64, height: pearl.diameter * 0.64)
                .position(pearl.center)
        }
        .accessibilityHidden(true)
    }
}

/// A virtual camera and reusable 3D pearls. SwiftUI and the camera share the
/// projected positions so the bubble rings and tap targets stay aligned with the meshes.
private struct PearlTideScene: View {
    @State private var pool: Entity?
    let pearls: [ProjectedPearl]
    let projection: GulpWhaleProjection
    let onStageReady: () -> Void

    var body: some View {
        RealityView { content in
            let camera = PerspectiveCamera()
            let angle = 2 * atan(Float(max(projection.size.height, 1)) / (2 * projection.focalLength)) * 180 / .pi
            camera.camera = PerspectiveCameraComponent(fieldOfViewInDegrees: angle, fieldOfViewOrientation: .vertical)
            content.camera = .virtual
            content.renderingEffects.motionBlur = .disabled
            content.add(camera)
            content.add(light(0xFFF4E2, intensity: 3400, from: [-3, 5, 3]))
            content.add(light(0x85EDFF, intensity: 1600, from: [5, 0, 2]))
            content.add(light(0xA997FF, intensity: 2100, from: [0, -4, -3]))
            let white = material(base: 0xD8DDFF, emission: 0x6A9AF0)
            let gold = material(base: 0xFFBC53, emission: 0xCE6617)
            let mesh = MeshResource.generateSphere(radius: 1)
            let pool = Entity()
            pool.name = "Pearls"
            for _ in 0..<PearlTideRound.maxPearls {
                let pair = Entity()
                pair.addChild(ModelEntity(mesh: mesh, materials: [white]))
                pair.addChild(ModelEntity(mesh: mesh, materials: [gold]))
                pool.addChild(pair)
            }
            content.add(pool)
            placePearls(in: pool)
            self.pool = pool
            onStageReady()
        } placeholder: {
            PearlSilhouettes(pearls: pearls)
        }
        .onChange(of: pearls) { _, _ in
            if let pool { placePearls(in: pool) }
        }
    }

    private func placePearls(in pool: Entity) {
        for (index, pair) in pool.children.enumerated() {
            pair.isEnabled = index < pearls.count && projection.size.height > 0
            guard pair.isEnabled else { continue }
            let pearl = pearls[index]
            let pointsToWorld = pearl.depth / projection.focalLength
            pair.position = projection.position(at: pearl.center, depth: pearl.depth)
            // Leave space around the pearl for its glass bubble and lifetime ring.
            pair.scale = SIMD3(repeating: Float(pearl.diameter) * pointsToWorld * 0.32)
            pair.children[0].isEnabled = !pearl.isGolden
            pair.children[1].isEnabled = pearl.isGolden
        }
    }

    private func material(base: UInt32, emission: UInt32) -> PhysicallyBasedMaterial {
        var material = PhysicallyBasedMaterial()
        material.baseColor = .init(tint: UIColor(hex: base))
        material.emissiveColor = .init(color: UIColor(hex: emission))
        material.emissiveIntensity = 0.2
        material.metallic = 0.22
        material.roughness = 0.27
        material.clearcoat = 0.85
        return material
    }

    private func light(_ color: UInt32, intensity: Float, from position: SIMD3<Float>) -> DirectionalLight {
        let light = DirectionalLight()
        light.light.color = UIColor(hex: color)
        light.light.intensity = intensity
        light.look(at: .zero, from: position, relativeTo: nil)
        return light
    }
}
