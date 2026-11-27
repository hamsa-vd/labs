import Metal
import RealityKit
import UIKit

/// Gulp in 3D, from `Art/gulp.usdz` (exported from `blender/gulp_deepglow.blend`).
///
/// The model's parts keep their Blender names, so the look is set here part by part. The tail and
/// fins swing on their pivots as Gulp swims. Gulp turns for real: a U-turn swings it round to face
/// you on the way, and a nose-down turn rolls it over so its back stays on top.
@MainActor
final class GulpModel {
    /// Placed at Gulp's position in the world.
    let root = Entity()
    /// Turned to point Gulp's nose where it is going.
    private let turner = Entity()
    private let model: Entity
    private let tail: Entity?
    private let finLeft: Entity?
    private let finRight: Entity?
    private let water: Entity?
    private var waterMaterial: CustomMaterial?
    private let mouth: Entity?
    /// The mouth's centre in its parent's space, to open it around.
    private let mouthCentre: SIMD3<Float>

    private var orientation = simd_quatf(angle: 0, axis: [0, 0, 1])
    private var facingRight = true
    private var phase: Float = 0
    private var squash: Float = 0
    /// 1 right after a gulp, running down to 0.
    private var eating: Float = 0
    /// The water level being shown; it follows the real light smoothly, so a gulp visibly fills the belly.
    private var shownFill: Float = -1
    /// The glass, lit from inside by the water: kept so its glow can change.
    private var glass: PhysicallyBasedMaterial?
    private var shownShellGlow: Float = -1

    /// How quickly Gulp turns toward where it's steered, per second.
    private static let turnRate: Float = 7
    /// How quickly it levels out once it has stopped, per second.
    private static let levelRate: Float = 1.5

    /// `shellWidth` is how wide the round body is, in the stage's metres.
    init(model: Entity, shellWidth: Float) {
        self.model = model
        tail = model.findEntity(named: "pivot_tail")
        finLeft = model.findEntity(named: "pivot_fin_L")
        finRight = model.findEntity(named: "pivot_fin_R")
        water = Self.modelEntity(named: "whale_water", in: model)
        mouth = Self.modelEntity(named: "whale_mouth", in: model)
        mouthCentre = mouth.map { $0.visualBounds(relativeTo: $0.parent).center } ?? .zero

        shellBounds = Self.modelEntity(named: "whale_shell", in: model)?.visualBounds(relativeTo: model)
        turner.addChild(model)
        root.addChild(turner)
        applyLook()
        resize(shellWidth: shellWidth)
    }

    /// The shell's box in the model's own units, before any scaling.
    private let shellBounds: BoundingBox?

    /// Scales Gulp so the shell is `shellWidth` wide, centred on the shell.
    func resize(shellWidth: Float) {
        guard let shellBounds, shellWidth > 0 else { return }
        let scale = shellWidth / max(shellBounds.extents.x, 0.001)
        model.scale = SIMD3(repeating: scale)
        model.position = -shellBounds.center * scale
    }

    // MARK: Look

    private func applyLook() {
        func set(_ name: String, _ material: any Material) {
            Self.modelEntities(named: name, in: model).forEach { Self.setMaterial(material, on: $0) }
        }
        // Colours are the Blender mascot's, in sRGB.
        var glass = PhysicallyBasedMaterial()
        glass.baseColor = .init(tint: UIColor(red: 0.84, green: 0.91, blue: 0.98, alpha: 1))
        glass.roughness = 0.12
        glass.metallic = 0.0
        glass.clearcoat = 1.0
        glass.blending = .transparent(opacity: 0.3)
        glass.emissiveColor = .init(color: DiveStage.glowColor)
        glass.emissiveIntensity = 0
        set("whale_shell", glass)
        self.glass = glass

        // The outline is a slightly bigger copy seen from inside: only its back faces draw.
        var outline = UnlitMaterial(color: UIColor(red: 0.55, green: 0.76, blue: 1.0, alpha: 1))
        outline.faceCulling = .front
        set("whale_outline", outline)

        var fin = PhysicallyBasedMaterial()
        fin.baseColor = .init(tint: UIColor(red: 0.56, green: 0.76, blue: 1.0, alpha: 1))
        fin.emissiveColor = .init(color: UIColor(red: 0.56, green: 0.76, blue: 1.0, alpha: 1))
        fin.emissiveIntensity = 0.35
        fin.roughness = 0.45
        set("whale_tail", fin)
        set("whale_fin_L", fin)
        set("whale_fin_R", fin)

        let ink = UnlitMaterial(color: UIColor(red: 0.04, green: 0.22, blue: 0.55, alpha: 1))
        ["whale_eye_L", "whale_eye_R", "whale_mouth"].forEach { set($0, ink) }
        let glint = UnlitMaterial(color: .white)
        ["whale_glint_L", "whale_glint_R"].forEach { set($0, glint) }
        var blush = UnlitMaterial(color: UIColor(red: 0.96, green: 0.66, blue: 0.76, alpha: 1))
        blush.blending = .transparent(opacity: 0.8)
        ["whale_cheek_L", "whale_cheek_R"].forEach { set($0, blush) }
        var shine = UnlitMaterial(color: .white)
        shine.blending = .transparent(opacity: 0.6)
        set("whale_shine", shine)

        // Until the water shader is built, a plain full belly.
        if let water {
            Self.setMaterial(UnlitMaterial(color: UIColor(red: 0.30, green: 0.62, blue: 1.0, alpha: 1)), on: water)
        }
        if let water, let library = MTLCreateSystemDefaultDevice()?.makeDefaultLibrary(),
           library.functionNames.contains("gulpWater") {
            do {
                let shader = CustomMaterial.SurfaceShader(named: "gulpWater", in: library)
                var material = try CustomMaterial(surfaceShader: shader, lightingModel: .unlit)
                // Transparent blending, so the part above the water line (opacity 0) really vanishes.
                material.blending = .transparent(opacity: .init(floatLiteral: 1))
                material.faceCulling = .none
                Self.setMaterial(material, on: water)
                waterMaterial = material
            } catch {
                print("[Deepglow] Water shader failed: \(error)")
            }
        }
    }

    // MARK: Frame

    /// `steer` is where Gulp is trying to go (nil while gliding or knocked about); `fill` is the light, 0 to 1;
    /// `glow` is a tap's flash (1 fading to 0); `darkness` is how dark the sea is (0 sunlit, 1 no daylight).
    func update(velocity v: SIMD2<Float>, steer: SIMD2<Float>?, fill: Float, glow: Float, darkness: Float,
                clock: Double, dt: Float) {
        // Tail and fins: faster swimming, faster strokes.
        let speed = simd_length(v)
        phase += dt * (1.2 + speed / 150)
        let stroke = sin(phase * 2 * .pi)
        tail?.orientation = simd_quatf(angle: 16 * .pi / 180 * stroke, axis: [0, 1, 0])
        let flap = 18 * Float.pi / 180 * sin(phase * 2 * .pi + .pi / 2)
        finRight?.orientation = simd_quatf(angle: flap, axis: [1, 0, 0])
        finLeft?.orientation = simd_quatf(angle: -flap, axis: [1, 0, 0])

        // Turning.
        var target: simd_quatf?
        var rate = Self.turnRate
        if let steer, simd_length(steer) > 0.2 {
            let d = simd_normalize(steer)
            if d.x > 0.15 { facingRight = true } else if d.x < -0.15 { facingRight = false }
            target = Self.pose(heading: atan2(d.y, d.x), facingRight: facingRight)
        } else if speed < 40 {
            target = Self.pose(heading: facingRight ? 0 : .pi, facingRight: facingRight)
            rate = Self.levelRate
        }
        if let target {
            orientation = simd_slerp(orientation, target, min(1, rate * dt))
        }
        turner.orientation = orientation

        // A hit squashes Gulp for a moment; a gulp puffs it up.
        squash = max(0, squash - dt * 4)
        eating = max(0, eating - dt * 3.5)
        let open = eating > 0 ? sin((1 - eating) * .pi) : 0
        let s = 1 - 0.18 * sin(squash * .pi)
        let puff = 1 + 0.09 * open
        turner.scale = [puff / s, puff * s, puff]

        // The mouth opens: stretched tall around its own centre (the model is Z-up inside).
        if let mouth {
            let c = mouthCentre
            let stretch = simd_float4x4(diagonal: [1 + 0.25 * open, 1, 1 + 2.2 * open, 1])
            var toCentre = matrix_identity_float4x4
            toCentre.columns.3 = [c.x, c.y, c.z, 1]
            var fromCentre = matrix_identity_float4x4
            fromCentre.columns.3 = [-c.x, -c.y, -c.z, 1]
            mouth.transform = Transform(matrix: toCentre * stretch * fromCentre)
        }

        shownFill = shownFill < 0 ? fill : shownFill + (fill - shownFill) * min(1, dt * 5)
        // Each swallowed sparkle makes the water flash, so taking in light shows on Gulp itself.
        let sip = 0.6 * open
        updateWater(fill: shownFill, glow: max(glow, sip), darkness: darkness, clock: clock)

        // The glass catches the water's light from inside: more as the sea darkens, a flash on a glow.
        let shellGlow = shownFill * (0.08 + 0.4 * darkness) + 0.7 * max(glow, sip * 0.5)
        if abs(shellGlow - shownShellGlow) > 0.01, var glass, let shell = Self.modelEntity(named: "whale_shell", in: model) {
            glass.emissiveIntensity = shellGlow
            self.glass = glass
            shownShellGlow = shellGlow
            Self.setMaterial(glass, on: shell)
        }
    }

    func bump() { squash = 1 }

    /// Swallows a sparkle: the mouth opens and the body puffs.
    func eat() { eating = 1 }

    /// Where sparkle flies to when Gulp eats it, in world space.
    var mouthPosition: SIMD3<Float>? {
        mouth?.visualBounds(relativeTo: nil).center
    }

    /// Nose along `heading` with the back up. Facing left is Gulp swung round toward the camera,
    /// so a U-turn shows its face on the way.
    private static func pose(heading: Float, facingRight: Bool) -> simd_quatf {
        if facingRight {
            return simd_quatf(angle: heading, axis: [0, 0, 1])
        }
        // Slightly less than half a turn, so the swing goes toward the camera rather than away.
        return simd_quatf(angle: heading - .pi, axis: [0, 0, 1]) * simd_quatf(angle: -.pi + 0.001, axis: [0, 1, 0])
    }

    private func updateWater(fill: Float, glow: Float, darkness: Float, clock: Double) {
        guard let water, var material = waterMaterial else { return }
        let bounds = water.visualBounds(relativeTo: nil)
        let bottom = bounds.min.y, top = bounds.max.y
        let level = fill <= 0.001 ? bottom - 1 : bottom + (top - bottom) * fill
        // Brighter in the dark, where it's the only light, and a flash on a glow. Pulses when nearly empty.
        let pulse: Float = fill < 0.25 ? 0.7 + 0.3 * Float(sin(clock * 9)) : 1
        let brightness = pulse * (1 + 0.35 * darkness + 0.9 * glow)
        material.custom.value = [level, bottom, top, brightness]
        waterMaterial = material
        Self.setMaterial(material, on: water)
    }

    // MARK: Finding parts

    private static func setMaterial(_ material: any Material, on entity: Entity) {
        guard var component = entity.components[ModelComponent.self] else { return }
        component.materials = Array(repeating: material, count: max(1, component.materials.count))
        entity.components.set(component)
    }

    private static func modelEntity(named name: String, in root: Entity) -> Entity? {
        modelEntities(named: name, in: root).first
    }

    /// Every part with a mesh called `name`. (The export names both a part and its mesh after the Blender object.)
    private static func modelEntities(named name: String, in root: Entity) -> [Entity] {
        var found: [Entity] = []
        func visit(_ e: Entity) {
            if e.name == name, e.components.has(ModelComponent.self) { found.append(e) }
            e.children.forEach(visit)
        }
        visit(root)
        return found
    }
}
