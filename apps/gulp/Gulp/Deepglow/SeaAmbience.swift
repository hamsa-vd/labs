import RealityKit
import UIKit

/// Drifting specks in the water and soft sunlight reaching down from above.
@MainActor
final class SeaAmbience {
    let root = Entity()

    private static let shaftFadeDepth: Float = 0.6
    private static let deepSnowOpacity: Float = 0.2

    private var snow: [SnowLayer] = []
    private var shafts: [Shaft] = []

    init() {
        root.isEnabled = false
        do {
            let mask = try Self.mask(width: 32, height: 32) { u, v in
                let x = 2 * u - 1, y = 2 * v - 1
                return Self.smooth(1 - x * x - y * y)
            }
            let distant = Self.material(mask, tint: UIColor(red: 0.87, green: 0.88, blue: 0.80, alpha: 1))
            let near = Self.material(mask, tint: UIColor(red: 1, green: 0.96, blue: 0.86, alpha: 1))
            snow = [
                try SnowLayer(columns: 8, rows: 15, z: -1.1, spread: 0.28,
                              diameter: 0.014...0.035, opacity: 0.22, material: distant),
                try SnowLayer(columns: 5, rows: 8, z: 1.0, spread: 0.42,
                              diameter: 0.029...0.059, opacity: 0.28, material: near)
            ]
            for layer in snow { root.addChild(layer.entity) }
        } catch {
            print("[Deepglow] Marine snow failed: \(error)")
        }

        do {
            let mask = try Self.mask(width: 64, height: 128) { u, v in
                let x = 2 * u - 1
                let edge = Self.smooth(1 - abs(x))
                let streak = Self.smooth(1 - abs(x - 0.18) * 2.5)
                let ends = Self.smooth(min(v, 1 - v) / 0.4)
                return (0.8 * edge + 0.2 * streak) * ends
            }
            let light = Self.material(mask, tint: UIColor(red: 0.78, green: 0.93, blue: 1, alpha: 1))
            let plane = MeshResource.generatePlane(width: 1, height: 1)
            shafts = [
                Shaft(mesh: plane, material: light, x: -0.48, width: 0.29, slant: 0.11, opacity: 0.10),
                Shaft(mesh: plane, material: light, x: -0.24, width: 0.51, slant: 0.16, opacity: 0.15),
                Shaft(mesh: plane, material: light, x: 0.03, width: 0.23, slant: 0.14, opacity: 0.08),
                Shaft(mesh: plane, material: light, x: 0.25, width: 0.43, slant: 0.19, opacity: 0.12),
                Shaft(mesh: plane, material: light, x: 0.53, width: 0.32, slant: 0.22, opacity: 0.07)
            ]
            for shaft in shafts { root.addChild(shaft.entity) }
        } catch {
            print("[Deepglow] Light shafts failed: \(error)")
        }
    }

    /// Updates from the camera centre and visible size in metres, dive progress (0–1), and time in seconds.
    /// The drift is calculated from time, so it stays smooth at different frame rates.
    func update(centre: SIMD2<Float>, size: SIMD2<Float>, progress: Float, time: Double, dt _: Float) {
        guard size.x > 0, size.y > 0 else {
            root.isEnabled = false
            return
        }
        root.position = [centre.x, centre.y, 0]
        let seconds = Float(time)
        let snowFade = 1 - (1 - Self.deepSnowOpacity) * Self.smooth(progress)
        for layer in snow {
            layer.update(centre: centre, size: size, time: seconds, fade: snowFade)
        }

        let sunlight = 1 - Self.smooth(progress / Self.shaftFadeDepth)
        for (index, shaft) in shafts.enumerated() {
            let entity = shaft.entity
            let visible = sunlight > 0
            if entity.isEnabled != visible { entity.isEnabled = visible }
            guard visible else { continue }
            let phase = Float(index) * 1.8
            let sway = sin(seconds * 0.42 + phase)
            let shimmer = 0.72 + 0.28 * sin(seconds * (0.57 + Float(index) * 0.055) + phase)
            let angle = shaft.slant + 0.025 * sway
            // The bright part is above the centre of the view. Below it the shafts spread through the water.
            let rise = size.y * 0.38
            let x = size.x * (shaft.x + 0.022 * sway) - rise * tan(angle)
            entity.position = [x, rise, -10]
            entity.orientation = simd_quatf(angle: angle, axis: [0, 0, 1])
            entity.scale = [size.x * shaft.width, size.y * 2, 1]
            entity.components.set(OpacityComponent(opacity: shaft.opacity * sunlight * shimmer))
        }
        if !root.isEnabled { root.isEnabled = true }
    }

    private struct Shaft {
        let entity: ModelEntity
        let x: Float
        let width: Float
        let slant: Float
        let opacity: Float

        @MainActor
        init(mesh: MeshResource, material: UnlitMaterial, x: Float, width: Float, slant: Float, opacity: Float) {
            entity = ModelEntity(mesh: mesh, materials: [material])
            self.x = x
            self.width = width
            self.slant = slant
            self.opacity = opacity
        }
    }

    private struct Speck {
        let seed: SIMD2<Float>
        let velocity: SIMD2<Float>
        let radius: Float
        let z: Float
    }

    @MainActor
    private struct SnowLayer {
        private struct Vertex {
            var position: SIMD3<Float>
            var uv: SIMD2<Float>
        }

        /// Metres beyond each edge of the camera before a speck can wrap around.
        private static let padding: Float = 0.35

        let entity: ModelEntity
        private let mesh: LowLevelMesh
        private let specks: [Speck]
        private let z: Float
        private let opacity: Float

        init(columns: Int, rows: Int, z: Float, spread: Float, diameter: ClosedRange<Float>,
             opacity: Float, material: UnlitMaterial) throws {
            self.z = z
            self.opacity = opacity
            let count = columns * rows
            specks = (0..<count).map { index in
                let x = (Float(index % columns) + Float.random(in: 0..<1)) / Float(columns)
                let y = (Float(index / columns) + Float.random(in: 0..<1)) / Float(rows)
                return Speck(seed: [x, y],
                             velocity: [Float.random(in: -0.035...0.035), Float.random(in: -0.095 ... -0.035)],
                             radius: Float.random(in: diameter) / 2,
                             z: Float.random(in: -spread...spread))
            }

            var descriptor = LowLevelMesh.Descriptor()
            descriptor.vertexCapacity = count * 4
            descriptor.indexCapacity = count * 6
            descriptor.indexType = .uint16
            descriptor.vertexAttributes = [
                .init(semantic: .position, format: .float3, offset: 0),
                .init(semantic: .uv0, format: .float2, offset: MemoryLayout<Vertex>.offset(of: \.uv)!)
            ]
            descriptor.vertexLayouts = [.init(bufferIndex: 0, bufferStride: MemoryLayout<Vertex>.stride)]
            let mesh = try LowLevelMesh(descriptor: descriptor)
            mesh.withUnsafeMutableIndices { bytes in
                let indices = bytes.bindMemory(to: UInt16.self)
                for i in 0..<count {
                    let vertex = UInt16(i * 4), index = i * 6
                    indices[index] = vertex
                    indices[index + 1] = vertex + 1
                    indices[index + 2] = vertex + 2
                    indices[index + 3] = vertex
                    indices[index + 4] = vertex + 2
                    indices[index + 5] = vertex + 3
                }
            }
            // XY is scaled to the padded view. Leave room in the bounds for a quad at its edge.
            let edge = 0.5 + diameter.upperBound / (4 * Self.padding)
            let bounds = BoundingBox(min: [-edge, -edge, -spread], max: [edge, edge, spread])
            mesh.parts.replaceAll([LowLevelMesh.Part(indexCount: descriptor.indexCapacity, bounds: bounds)])
            self.mesh = mesh
            entity = ModelEntity(mesh: try MeshResource(from: mesh), materials: [material])
        }

        /// Moves a world-space field through a padded window, wrapping only outside the screen.
        func update(centre: SIMD2<Float>, size: SIMD2<Float>, time: Float, fade: Float) {
            let span = size + SIMD2(repeating: 2 * Self.padding)
            let inverseSpan = 1 / span
            let current: SIMD2<Float> = [0.09 * sin(time * 0.45 + z), 0]
            let offset = (current - centre) * inverseSpan
            mesh.replaceUnsafeMutableBytes(bufferIndex: 0) { bytes in
                let vertices = bytes.bindMemory(to: Vertex.self)
                for (i, speck) in specks.enumerated() {
                    let p = speck.seed + speck.velocity * time * inverseSpan + offset
                    let x = p.x - floor(p.x + 0.5), y = p.y - floor(p.y + 0.5)
                    let r = speck.radius * inverseSpan
                    let k = i * 4
                    vertices[k] = Vertex(position: [x - r.x, y - r.y, speck.z], uv: [0, 0])
                    vertices[k + 1] = Vertex(position: [x + r.x, y - r.y, speck.z], uv: [1, 0])
                    vertices[k + 2] = Vertex(position: [x + r.x, y + r.y, speck.z], uv: [1, 1])
                    vertices[k + 3] = Vertex(position: [x - r.x, y + r.y, speck.z], uv: [0, 1])
                }
            }
            entity.position.z = z
            entity.scale = [span.x, span.y, 1]
            entity.components.set(OpacityComponent(opacity: opacity * fade))
        }
    }

    /// The mask softens each shape. OpacityComponent fades the masked material as the dive goes deeper.
    private static func material(_ mask: TextureResource, tint: UIColor) -> UnlitMaterial {
        var material = UnlitMaterial(color: tint)
        material.blending = .transparent(opacity: .init(texture: .init(mask)))
        material.writesDepth = false
        return material
    }

    private enum MaskError: Error { case imageCreationFailed }

    private static func mask(width: Int, height: Int, sample: (Float, Float) -> Float) throws -> TextureResource {
        var pixels = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                let opacity = sample(Float(x) / Float(width - 1), Float(y) / Float(height - 1))
                pixels[y * width + x] = UInt8((255 * opacity).rounded())
            }
        }
        guard let provider = CGDataProvider(data: Data(pixels) as CFData),
              let image = CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 8,
                                  bytesPerRow: width, space: CGColorSpaceCreateDeviceGray(),
                                  bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.none.rawValue),
                                  provider: provider, decode: nil, shouldInterpolate: true, intent: .defaultIntent) else {
            throw MaskError.imageCreationFailed
        }
        return try TextureResource(image: image, options: .init(semantic: PhysicallyBasedMaterial.Opacity.textureSemantic))
    }

    private static func smooth(_ value: Float) -> Float {
        let t = min(1, max(0, value))
        return t * t * (3 - 2 * t)
    }
}
