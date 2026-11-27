import RealityKit
import UIKit

/// The way home beside each lamp but the last: a warm opening with a shaft of light and bubbles rising
/// out of it. It's faint until its lamp wakes, bright and breathing while it's open, and fades away once
/// Gulp swims on down past the lamp. Swimming in takes Gulp home (see `DiveSim.checkHomes`).
@MainActor
final class HomeGates {
    let root = Entity()

    private var gates: [(entity: Entity, halos: [(entity: Entity, opacity: Float)], bubbles: Entity)] = []
    private var levels: [Float] = []
    private var shown: [Float] = []
    private var builtDive = -1

    /// Warmer and whiter than sparkle: daylight, from up where home is.
    static let color = UIColor(red: 1.0, green: 0.90, blue: 0.66, alpha: 1)

    func build(_ sim: DiveSim, metres m: Float, halo: (UIColor) -> UnlitMaterial) {
        guard builtDive != sim.diveID else { return }
        builtDive = sim.diveID
        for gate in gates { gate.entity.removeFromParent() }
        gates = []
        let r = Float(sim.homeRadius) * m
        let plane = MeshResource.generatePlane(width: 1, height: 1)
        let warm = halo(Self.color)
        let white = halo(UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 1))

        for home in sim.course.homes {
            let entity = Entity()
            entity.position = [Float(home.x) * m, Float(home.y) * m, -0.05]

            func add(_ material: UnlitMaterial, size: SIMD2<Float>, y: Float = 0, opacity: Float) -> (Entity, Float) {
                let e = ModelEntity(mesh: plane, materials: [material])
                e.scale = [size.x, size.y, 1]
                e.position = [0, y, 0]
                e.components.set(OpacityComponent(opacity: 0))
                entity.addChild(e)
                return (e, opacity)
            }
            // A wide warm glow, a bright heart, and a shaft of light reaching up towards home.
            let halos = [add(warm, size: [r * 5, r * 5], opacity: 0.55),
                         add(white, size: [r * 2.2, r * 2.2], opacity: 0.95),
                         add(warm, size: [r * 2.4, r * 14], y: r * 6, opacity: 0.22)]

            let bubbles = Entity()
            bubbles.components.set(Self.bubbleEmitter(radius: r))
            bubbles.isEnabled = false
            entity.addChild(bubbles)

            entity.components.set(PointLightComponent(color: Self.color, intensity: 0, attenuationRadius: r * 6))
            root.addChild(entity)
            gates.append((entity, halos, bubbles))
        }
        levels = Array(repeating: 0, count: gates.count)
        shown = Array(repeating: -1, count: gates.count)
    }

    func update(_ sim: DiveSim, dt: Double, metres m: Float, centre: CGPoint, viewSize: CGSize) {
        for (i, gate) in gates.enumerated() where i < sim.course.homes.count {
            let home = sim.course.homes[i]
            let open = sim.homeIsOpen(i)
            let closed = i < sim.homesClosed.count && sim.homesClosed[i]
            // Faint while its lamp sleeps, so you see it coming; full and breathing once open.
            var target: Float = closed ? 0 : open ? 0.85 + 0.15 * sin(Float(sim.clock) * 2.4) : 0.22
            // The one Gulp went home through flares as it rides up.
            if sim.homeTaken == i { target = 1.3 }
            let rate: Float = target > levels[i] ? 3 : 1.2
            levels[i] += (target - levels[i]) * min(1, rate * Float(dt))
            let level = levels[i]

            let near = abs(home.y - centre.y) < viewSize.height * 0.6 + sim.unit * 1.5
            if gate.entity.isEnabled != (near && level > 0.01) { gate.entity.isEnabled = near && level > 0.01 }
            guard gate.entity.isEnabled else { continue }
            let bubbling = level > 0.5
            if gate.bubbles.isEnabled != bubbling { gate.bubbles.isEnabled = bubbling }
            guard abs(level - shown[i]) > 0.01 else { continue }
            shown[i] = level
            for halo in gate.halos {
                halo.entity.components.set(OpacityComponent(opacity: halo.opacity * level))
            }
            if var light = gate.entity.components[PointLightComponent.self] {
                light.intensity = 30000 * level
                gate.entity.components.set(light)
            }
        }
    }

    /// Small bright bubbles rising out of the opening and fading as they go up.
    private static func bubbleEmitter(radius r: Float) -> ParticleEmitterComponent {
        var e = ParticleEmitterComponent()
        e.emitterShape = .box
        e.emitterShapeSize = [r * 1.4, r * 0.4, 0.01]
        e.birthLocation = .volume
        e.birthDirection = .world
        e.emissionDirection = [0, 1, 0]
        e.speed = r * 3.2
        e.speedVariation = r * 1.2
        e.particlesInheritTransform = false
        e.mainEmitter.birthRate = 16
        e.mainEmitter.lifeSpan = 1.8
        e.mainEmitter.lifeSpanVariation = 0.5
        e.mainEmitter.size = r * 0.13
        e.mainEmitter.sizeVariation = r * 0.06
        e.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.6
        e.mainEmitter.color = .evolving(start: .single(UIColor(red: 1, green: 0.97, blue: 0.88, alpha: 0.9)),
                                        end: .single(color.withAlphaComponent(0)))
        e.mainEmitter.blendMode = .additive
        e.mainEmitter.isLightingEnabled = false
        e.mainEmitter.noiseStrength = r * 0.4
        e.mainEmitter.noiseScale = 1
        e.mainEmitter.noiseAnimationSpeed = 0.5
        return e
    }
}
