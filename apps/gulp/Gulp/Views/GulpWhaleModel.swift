import SwiftUI
import simd

/// A camera-space pose for the same model on Today, in the dive, and in play.
struct GulpWhalePose: Equatable {
    var center: CGPoint
    var width: CGFloat
    var yaw: Double = 0
    var pitch: Double = 0
    var roll: Double = 0
    var stroke: Double = 0
    var effort: Double = 0
}

struct GulpWhaleLook: Equatable {
    let fill: Double
    let overfull: Bool
    let gulping: Bool
    let colorScheme: ColorScheme
}

struct GulpWhaleProjection: Equatable {
    let size: CGSize
    var focalLength: Float = 720

    func position(at point: CGPoint, depth: Float) -> SIMD3<Float> {
        let unitsPerPoint = depth / focalLength
        return [Float(point.x - size.width / 2) * unitsPerPoint,
                Float(size.height / 2 - point.y) * unitsPerPoint, -depth]
    }

    var matrix: simd_float4x4 {
        let near: Float = 0.05
        let far: Float = 100
        let depth = far / (near - far)
        return simd_float4x4(columns: (
            [2 * focalLength / Float(max(1, size.width)), 0, 0, 0],
            [0, 2 * focalLength / Float(max(1, size.height)), 0, 0],
            [0, 0, depth, -1],
            [0, 0, near * depth, 0]
        ))
    }

    func modelMatrix(for pose: GulpWhalePose) -> simd_float4x4 {
        let distance = focalLength * 2.69 / Float(max(1, pose.width))
        let orientation = simd_quatf(angle: Float(pose.roll), axis: [0, 0, 1])
            * simd_quatf(angle: Float(pose.yaw), axis: [0, 1, 0])
            * simd_quatf(angle: Float(pose.pitch), axis: [1, 0, 0])
        return whaleTransform(position(at: pose.center, depth: distance), rotation: orientation)
    }
}

struct GulpWhaleFrame: Equatable {
    let projection: GulpWhaleProjection
    let pose: GulpWhalePose
    let look: GulpWhaleLook
}

final class GulpWhaleMesh {
    struct Vertex {
        let position: SIMD3<Float>
        let normal: SIMD3<Float>
        let uv: SIMD2<Float>
    }

    let vertices: [Vertex]
    let indices: [UInt32]

    init(vertices: [Vertex], indices: [UInt32]) {
        self.vertices = vertices
        self.indices = indices
    }
}

/// A solid rig and model-space surface parts. The camera sees the flippers
/// and face emerge from behind the body as the same mesh is rotated.
enum GulpWhaleModel {
    struct Part {
        enum Joint { case body, leftFin, rightFin, tail }
        enum Visible { case always, eyes, squint, smile, gulp, spout }
        enum Surface { case shell, fin, cheek, paint(UInt32) }

        let mesh: GulpWhaleMesh
        var transform = matrix_identity_float4x4
        var joint: Joint = .body
        var visible: Visible = .always
        var surface: Surface = .paint(0)
        var gloss: Float = 0.4

        func shows(in look: GulpWhaleLook) -> Bool {
            switch visible {
            case .always: true
            case .eyes: !look.overfull
            case .squint: look.overfull
            case .smile: !look.overfull && !look.gulping
            case .gulp: !look.overfull && look.gulping
            case .spout: look.fill >= 0.999
            }
        }

        func palette(for look: GulpWhaleLook) -> SIMD4<Float> {
            let hex: UInt32
            switch surface {
            case .shell: return [0, 0, 0, 1]
            case .fin: hex = look.colorScheme == .dark ? 0x2B81C9 : 0x79BDF7
            case .cheek: hex = look.overfull ? 0x85D9A6 : 0xF08CAF
            case .paint(let color): hex = color
            }
            return [Float((hex >> 16) & 255) / 255, Float((hex >> 8) & 255) / 255, Float(hex & 255) / 255, 0]
        }

        func animatedTransform(stroke: Double, effort: Double) -> simd_float4x4 {
            let kick = Float(sin(stroke) * effort)
            let jointTransform: simd_float4x4
            switch joint {
            case .body: return transform
            case .leftFin:
                jointTransform = whaleTransform([-0.62, -0.25, 0.28],
                                                rotation: simd_quatf(angle: -0.32 * kick, axis: [0, 0, 1]))
            case .rightFin:
                jointTransform = whaleTransform([0.62, -0.25, 0.28],
                                                rotation: simd_quatf(angle: 0.32 * kick, axis: [0, 0, 1]))
            case .tail:
                jointTransform = whaleTransform([0, 0.16, -0.76],
                                                rotation: simd_quatf(angle: 0.30 * kick, axis: [1, 0, 0]))
            }
            return jointTransform * transform
        }
    }

    static let parts: [Part] = {
        let ink: UInt32 = 0x0D305F
        let blue: UInt32 = 0x52C7FE
        var result: [Part] = [
            .init(mesh: WhaleMeshes.body, surface: .shell, gloss: 0.72),
            .init(mesh: WhaleMeshes.rightFin, joint: .rightFin, surface: .fin),
            .init(mesh: WhaleMeshes.leftFin, joint: .leftFin, surface: .fin),
            .init(mesh: WhaleMeshes.sphere,
                  transform: whaleTransform([0, 0.02, -0.29], shape: [0.22, 0.17, 0.52],
                                             rotation: simd_quatf(angle: 0.31, axis: [1, 0, 0])),
                  joint: .tail, surface: .fin),
            .init(mesh: WhaleMeshes.rightFluke, transform: whaleTransform([0, 0.19, -0.65]), joint: .tail, surface: .fin),
            .init(mesh: WhaleMeshes.leftFluke, transform: whaleTransform([0, 0.19, -0.65]), joint: .tail, surface: .fin),
        ]
        for side: Float in [-1, 1] {
            let eye = faceTransform(x: side * 0.30, y: 0.18, shape: [0.092, 0.099, 0.036])
            result.append(.init(mesh: WhaleMeshes.sphere, transform: eye, visible: .eyes, surface: .paint(ink), gloss: 0.64))
            result.append(.init(mesh: WhaleMeshes.sphere,
                                transform: eye * whaleTransform([-0.25, 0.27, 0.92], shape: [0.26, 0.25, 0.30]),
                                visible: .eyes, surface: .paint(0xF7FCFF)))
            result.append(.init(mesh: WhaleMeshes.sphere,
                                transform: faceTransform(x: side * 0.50, y: -0.047, shape: [0.112, 0.054, 0.023]),
                                surface: .cheek))
            let center = side * 0.30
            result.append(line([(center + side * 0.040, 0.25), (center - side * 0.040, 0.18),
                                (center + side * 0.040, 0.11)], radius: 0.026, color: ink, visible: .squint))

            let water = (0...12).map { step -> SIMD3<Float> in
                let t = Float(step) / 12
                return [side * 0.27 * t * t, 0.67 + 0.36 * t - 0.06 * t * t, 0.09 - 0.04 * t]
            }
            result.append(.init(mesh: WhaleMeshes.tube(water, radius: 0.027), visible: .spout, surface: .paint(blue), gloss: 0.65))
            result.append(.init(mesh: WhaleMeshes.sphere,
                                transform: whaleTransform([side * 0.33, 1.01, 0.04], shape: [0.043, 0.051, 0.043]),
                                visible: .spout, surface: .paint(blue), gloss: 0.65))
        }

        let samples = (0...24).map { Float($0) / 24 }
        result.append(line(samples.map { t in
            ((t - 0.5) * 0.38, -0.222 + 0.117 * pow(2 * t - 1, 2))
        }, radius: 0.027, color: ink, visible: .smile))
        result.append(line(samples.map { t in
            ((t - 0.5) * 0.35, -0.159 + 0.030 * sin(t * .pi * 4))
        }, radius: 0.025, color: ink, visible: .squint))
        result.append(.init(mesh: WhaleMeshes.sphere,
                            transform: faceTransform(x: 0, y: -0.145, shape: [0.064, 0.089, 0.029]),
                            visible: .gulp, surface: .paint(ink)))
        return result
    }()

    private static func faceTransform(x: Float, y: Float, shape: SIMD3<Float>) -> simd_float4x4 {
        let point = WhaleMeshes.facePoint(x: x, y: y)
        let normal = simd_normalize(SIMD3<Float>(x / 0.65, y - 0.06, point.z / 0.89))
        return whaleTransform(point + normal * 0.012, shape: shape,
                              rotation: simd_quatf(from: [0, 0, 1], to: normal))
    }

    private static func line(_ profile: [(Float, Float)], radius: Float, color: UInt32, visible: Part.Visible) -> Part {
        let points = profile.map { WhaleMeshes.facePoint(x: $0.0, y: $0.1) + [0, 0, 0.015] }
        return Part(mesh: WhaleMeshes.tube(points, radius: radius), visible: visible, surface: .paint(color))
    }
}

private func whaleTransform(_ position: SIMD3<Float>, shape: SIMD3<Float> = [1, 1, 1],
                            rotation: simd_quatf = simd_quatf(angle: 0, axis: [0, 1, 0])) -> simd_float4x4 {
    var matrix = simd_float4x4(rotation)
    matrix.columns.0 *= shape.x
    matrix.columns.1 *= shape.y
    matrix.columns.2 *= shape.z
    matrix.columns.3 = SIMD4(position, 1)
    return matrix
}

private enum WhaleMeshes {
    static let sphere = surface(rings: 16, around: 24) { angle, length in
        let q = -cos(length * .pi)
        let radius = sin(length * .pi)
        return [radius * cos(angle), radius * sin(angle), q]
    }
    static let body = surface(rings: 38, around: 60, textured: true) { angle, length in
        let q = -cos(length * .pi)
        let section = crossSection(q)
        return [section.x * cos(angle), section.y * sin(angle) + section.z, q * 0.96]
    }
    static let rightFin = fin(side: 1, span: 0.46, breadth: 0.19, thickness: 0.073, sweep: -0.23, drop: -0.12)
    static let leftFin = fin(side: -1, span: 0.46, breadth: 0.19, thickness: 0.073, sweep: -0.23, drop: -0.12)
    static let rightFluke = fin(side: 1, span: 0.65, breadth: 0.24, thickness: 0.080, sweep: -0.22, drop: 0.15)
    static let leftFluke = fin(side: -1, span: 0.65, breadth: 0.24, thickness: 0.080, sweep: -0.22, drop: 0.15)

    private static func crossSection(_ q: Float) -> SIMD3<Float> {
        let curve = sqrt(max(0.000001, 1 - q * q))
        return [0.80 * curve * (1 + q * 0.25), 0.64 * curve * (1 + q * 0.17), 0.065 + q * 0.067]
    }

    static func facePoint(x: Float, y: Float) -> SIMD3<Float> {
        var near: Float = 0
        var far: Float = 1
        for _ in 0..<18 {
            let q = (near + far) / 2
            let section = crossSection(q)
            let xRatio = x / section.x
            let yRatio = (y - section.z) / section.y
            if xRatio * xRatio + yRatio * yRatio < 1 { near = q } else { far = q }
        }
        return [x, y, near * 0.96]
    }

    private static func fin(side: Float, span: Float, breadth: Float, thickness: Float,
                            sweep: Float, drop: Float) -> GulpWhaleMesh {
        surface(rings: 18, around: 24, reverse: side < 0) { angle, length in
            let t = (1 - cos(.pi * length)) * 0.5
            let taper = pow(max(0.001, sin(.pi * t)), 0.64) * (1 - 0.35 * t)
            return [side * t * span, drop * t + thickness * taper * cos(angle),
                    sweep * t * t + breadth * taper * sin(angle)]
        }
    }

    static func tube(_ points: [SIMD3<Float>], radius: Float) -> GulpWhaleMesh {
        let sides = 9
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        for index in points.indices {
            let tangent = simd_normalize(points[min(index + 1, points.count - 1)] - points[max(index - 1, 0)])
            let across = simd_normalize(simd_cross(tangent, [0, 0, 1]))
            let up = simd_cross(tangent, across)
            for slice in 0...sides {
                let angle = Float(slice) * 2 * .pi / Float(sides)
                let normal = cos(angle) * across + sin(angle) * up
                positions.append(points[index] + radius * normal)
                normals.append(normal)
            }
        }
        return mesh(positions: positions, normals: normals, uv: [],
                    rings: points.count - 1, around: sides, reverse: false)
    }

    private static func surface(rings: Int, around: Int, reverse: Bool = false, textured: Bool = false,
                                point: (Float, Float) -> SIMD3<Float>) -> GulpWhaleMesh {
        var positions: [SIMD3<Float>] = []
        var normals: [SIMD3<Float>] = []
        var uv: [SIMD2<Float>] = []
        let step: Float = 0.001
        for ring in 0...rings {
            let t = max(step, min(1 - step, Float(ring) / Float(rings)))
            for slice in 0...around {
                let u = Float(slice) / Float(around)
                let angle = u * 2 * .pi
                let center = point(angle, t)
                let across = point(angle + step, t) - point(angle - step, t)
                let along = point(angle, min(1 - step, t + step)) - point(angle, max(step, t - step))
                let normal = simd_normalize(simd_cross(across, along))
                positions.append(center)
                normals.append(reverse ? -normal : normal)
                if textured { uv.append([u, t]) }
            }
        }
        return mesh(positions: positions, normals: normals, uv: uv, rings: rings, around: around, reverse: reverse)
    }

    private static func mesh(positions: [SIMD3<Float>], normals: [SIMD3<Float>], uv: [SIMD2<Float>],
                             rings: Int, around: Int, reverse: Bool) -> GulpWhaleMesh {
        var triangles: [UInt32] = []
        let stride = around + 1
        for ring in 0..<rings {
            for slice in 0..<around {
                let a = UInt32(ring * stride + slice)
                let b = a + 1
                let c = a + UInt32(stride)
                let d = c + 1
                triangles.append(contentsOf: reverse ? [a, c, b, b, c, d] : [a, b, c, b, d, c])
            }
        }
        let vertices = positions.indices.map { index in
            GulpWhaleMesh.Vertex(position: positions[index], normal: normals[index], uv: uv.isEmpty ? .zero : uv[index])
        }
        return GulpWhaleMesh(vertices: vertices, indices: triangles)
    }
}
