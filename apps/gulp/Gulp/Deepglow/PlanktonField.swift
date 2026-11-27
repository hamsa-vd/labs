import RealityKit
import UIKit

/// Glowing plankton in the twilight and midnight zones: clouds of tiny lights that are almost invisible
/// until Gulp swims through them, then flash blue and fade, leaving a trail behind it.
///
/// Each cloud flickers faintly on its own, so you can see where one is. Round an anglerfish the flickering
/// is thicker, because the fish's breathing stirs the water: that's the tell. Stirring a cloud also lights
/// the rocks round Gulp in blue, and shows any anglerfish nearby (see `DiveSim.stirPlankton`).
@MainActor
final class PlanktonField {
    let root = Entity()

    /// Follows Gulp. Its emitter makes the stirred plankton, and its light shines that blue on the rocks.
    private let trail = Entity()
    private var clouds: [(entity: Entity, centre: SIMD2<Float>, radius: Float)] = []
    private var shownRate: Float = -1
    private var lastGlow: TimeInterval = -1
    private var builtDive = -1

    /// Dinoflagellate blue: deeper and more electric than Gulp's own light blue.
    static let color = UIColor(red: 0.22, green: 0.62, blue: 1.0, alpha: 1)
    private static let flash = UIColor(red: 0.45, green: 0.82, blue: 1.0, alpha: 1)
    private static let faded = UIColor(red: 0.0, green: 0.12, blue: 0.55, alpha: 1)

    init() {
        root.addChild(trail)
        trail.components.set(PointLightComponent(color: Self.color, intensity: 0, attenuationRadius: 3))
    }

    /// Lays a cloud emitter for each plankton cloud, and a thicker flicker round each anglerfish.
    func build(_ sim: DiveSim, metres m: Float) {
        guard builtDive != sim.diveID else { return }
        builtDive = sim.diveID
        for cloud in clouds { cloud.entity.removeFromParent() }
        clouds = []
        let gulpRadius = Float(sim.radius) * m

        var stirred = Self.emitter(size: gulpRadius * 1.5)
        stirred.mainEmitter.birthRate = 0
        stirred.burstCount = 0
        trail.components.set(stirred)
        shownRate = 0

        for cloud in sim.course.plankton {
            let radius = Float(cloud.radius) * m
            let entity = Entity()
            entity.position = [Float(cloud.centre.x) * m, Float(cloud.centre.y) * m, -0.2]
            var faint = Self.emitter(size: radius * 1.6)
            // About one flicker a second for each Gulp-sized patch of cloud.
            faint.mainEmitter.birthRate = 1.2 * (radius * radius) / (gulpRadius * gulpRadius)
            faint.mainEmitter.lifeSpan = 0.7
            faint.mainEmitter.size = 0.04
            faint.mainEmitter.color = .evolving(start: .single(Self.color.withAlphaComponent(0.7)),
                                                end: .single(Self.faded.withAlphaComponent(0)))
            entity.components.set(faint)
            entity.isEnabled = false
            root.addChild(entity)
            clouds.append((entity, [Float(cloud.centre.x) * m, Float(cloud.centre.y) * m], radius))
        }
        for angler in sim.anglers {
            let entity = Entity()
            entity.position = [Float(angler.body.x) * m, Float(angler.body.y) * m, -0.15]
            let size = Float(sim.anglerRadius) * m * 3.2
            var breath = Self.emitter(size: size)
            breath.mainEmitter.birthRate = 9
            breath.mainEmitter.lifeSpan = 0.9
            breath.mainEmitter.size = 0.045
            breath.mainEmitter.color = .evolving(start: .single(Self.color.withAlphaComponent(0.9)),
                                                 end: .single(Self.faded.withAlphaComponent(0)))
            entity.components.set(breath)
            entity.isEnabled = false
            root.addChild(entity)
            clouds.append((entity, [Float(angler.body.x) * m, Float(angler.body.y) * m], size))
        }
    }

    func update(_ sim: DiveSim, metres m: Float, centre: SIMD2<Float>, viewSize: SIMD2<Float>, darkness: Float) {
        let gulp = SIMD3<Float>(Float(sim.gulp.x) * m, Float(sim.gulp.y) * m, -0.1)
        trail.position = gulp

        // Only the clouds near the screen run.
        let reach = viewSize * 0.5 + 1
        for cloud in clouds {
            let d = abs(cloud.centre - centre)
            let near = d.x < reach.x + cloud.radius && d.y < reach.y + cloud.radius
            if cloud.entity.isEnabled != near { cloud.entity.isEnabled = near }
        }

        guard var stirred = trail.components[ParticleEmitterComponent.self] else { return }
        var changed = false
        // Stepped, so the emitter isn't reset every frame.
        let rate = (Float(sim.stir) * 280 / 20).rounded() * 20
        if rate != shownRate {
            shownRate = rate
            stirred.mainEmitter.birthRate = rate
            changed = true
        }
        // A glow inside a cloud sets the whole patch round Gulp alight at once.
        if let glow = sim.effects.last(where: { if case .glow = $0.kind { true } else { false } }), glow.start > lastGlow {
            lastGlow = glow.start
            let density = Float(sim.planktonDensity(at: sim.gulp))
            if density > 0.05 {
                stirred.burstCount = Int(240 * density)
                stirred.emitterShapeSize = SIMD3(repeating: Float(sim.reachRadius) * m * 1.6)
                stirred.burst()
                changed = true
            }
        } else if stirred.emitterShapeSize.x > Float(sim.radius) * m * 1.6 {
            stirred.emitterShapeSize = SIMD3(repeating: Float(sim.radius) * m * 1.5)
            changed = true
        }
        if changed { trail.components.set(stirred) }

        if var light = trail.components[PointLightComponent.self] {
            light.intensity = 60000 * Float(sim.stir) * max(darkness, 0.3)
            light.attenuationRadius = Float(sim.reachRadius) * m * 2
            trail.components.set(light)
        }
    }

    /// Specks that flash white-blue, fade to deep blue and go out, staying where they were born.
    private static func emitter(size: Float) -> ParticleEmitterComponent {
        var e = ParticleEmitterComponent()
        e.emitterShape = .sphere
        e.emitterShapeSize = [size, size, 0.02]
        e.birthLocation = .volume
        e.birthDirection = .normal
        e.speed = 0.04
        e.speedVariation = 0.03
        e.particlesInheritTransform = false
        e.mainEmitter.birthRate = 0
        e.mainEmitter.lifeSpan = 1.8
        e.mainEmitter.lifeSpanVariation = 0.7
        e.mainEmitter.size = 0.06
        e.mainEmitter.sizeVariation = 0.025
        e.mainEmitter.sizeMultiplierAtEndOfLifespan = 0.5
        e.mainEmitter.color = .evolving(start: .single(flash), end: .single(faded.withAlphaComponent(0)))
        e.mainEmitter.blendMode = .additive
        e.mainEmitter.isLightingEnabled = false
        e.mainEmitter.dampingFactor = 2
        e.mainEmitter.noiseStrength = 0.02
        e.mainEmitter.noiseScale = 1
        e.mainEmitter.noiseAnimationSpeed = 0.2
        return e
    }
}
