@preconcurrency import MetalKit
import OSLog
import SwiftUI
import simd

/// Today uses the same rig as the dive. The yaw participates in SwiftUI's
/// spring animation while RealityKit redraws the model at each angle.
struct GulpWhaleView: View, Animatable {
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var progress: Double
    var turn: Double
    var animated: Bool
    var gulping: Bool
    var overfull: Bool
    var size: CGFloat = 230

    var animatableData: AnimatablePair<Double, Double> {
        get { AnimatablePair(progress, turn) }
        set { progress = newValue.first; turn = newValue.second }
    }

    var body: some View {
        let height = size * WhaleMascot.aspect
        let viewportWidth = size * 1.20
        let live = animated && !reduceMotion
        TimelineView(.animation(minimumInterval: 1 / 30, paused: !live)) { frame in
            let phase = live ? (frame.date.timeIntervalSinceReferenceDate * 4)
                .truncatingRemainder(dividingBy: 2 * .pi) : 0
            let yaw = (1 - turn / 180) * .pi / 2
            let center = CGPoint(x: viewportWidth / 2 + size * 0.112 * sin(yaw),
                                 y: height / 2 + sin(phase * 0.5) * 1.4)
            let pose = GulpWhalePose(center: center, width: size, yaw: yaw,
                                     stroke: phase, effort: live ? 0.37 : 0)
            GulpWhaleScene(projection: GulpWhaleProjection(size: CGSize(width: viewportWidth, height: height)),
                           pose: pose, look: GulpWhaleLook(fill: progress, overfull: overfull,
                                                         gulping: gulping, colorScheme: colorScheme))
                .frame(width: viewportWidth, height: height)
        }
        .frame(width: size, height: height)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}

/// A depth-buffered 3D view whose redraws are driven by the shot's pose.
struct GulpWhaleScene: UIViewRepresentable {
    struct Playback {
        let duration: TimeInterval
        let sample: (TimeInterval) -> GulpWhaleFrame
        let didDraw: (TimeInterval) -> Void
    }

    let projection: GulpWhaleProjection
    let pose: GulpWhalePose
    let look: GulpWhaleLook
    var onModelReady: (() -> Void)?
    var playback: Playback?

    func makeCoordinator() -> Renderer { Renderer() }

    func makeUIView(context: Context) -> MTKView {
        let resources = Renderer.resources
        let view = MTKView(frame: .zero, device: resources?.device)
        view.colorPixelFormat = .bgra8Unorm_srgb
        view.depthStencilPixelFormat = .depth32Float
        view.sampleCount = resources?.sampleCount ?? 1
        view.clearColor = MTLClearColorMake(0, 0, 0, 0)
        view.contentScaleFactor = 2
        view.isOpaque = false
        view.layer.isOpaque = false
        view.backgroundColor = .clear
        view.isUserInteractionEnabled = false
        view.accessibilityElementsHidden = true
        view.preferredFramesPerSecond = 60
        view.isPaused = playback == nil
        view.enableSetNeedsDisplay = false
        view.delegate = context.coordinator
        return view
    }

    func updateUIView(_ view: MTKView, context: Context) {
        let next = GulpWhaleFrame(projection: projection, pose: pose, look: look)
        let renderer = context.coordinator
        renderer.playback = playback
        if !renderer.hasDrawn { renderer.onReady = onModelReady }
        guard renderer.frame != next else { return }
        renderer.frame = next
        if playback == nil, view.window != nil { view.draw() }
    }

    @MainActor
    final class Renderer: NSObject, MTKViewDelegate {
        fileprivate static let resources = Resources()
        var frame: GulpWhaleFrame?
        var playback: Playback?
        var onReady: (() -> Void)?
        private(set) var hasDrawn = false
        private var playhead: TimeInterval = 0
        private var previousFrame: TimeInterval?

        func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
            Task { @MainActor [weak view] in view?.draw() }
        }

        func draw(in view: MTKView) {
            guard let resources = Self.resources, var frame,
                  let pass = view.currentRenderPassDescriptor, let drawable = view.currentDrawable,
                  let command = resources.queue.makeCommandBuffer(),
                  let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }

            let last = playhead
            if let playback {
                let now = CACurrentMediaTime()
                // Advance only after we have a drawable. A slow frame can
                // lengthen the shot but can't jump over an intermediate pose.
                playhead = min(playback.duration, last + min(0.043, now - (previousFrame ?? now)))
                previousFrame = now
                frame = playback.sample(playhead)
            }

            encoder.setRenderPipelineState(resources.pipeline)
            encoder.setDepthStencilState(resources.depth)
            let root = frame.projection.modelMatrix(for: frame.pose)
            let camera = frame.projection.matrix
            let dark: Float = frame.look.colorScheme == .dark ? 1 : 0

            for part in resources.parts where part.description.shows(in: frame.look) {
                let local = part.description.animatedTransform(stroke: frame.pose.stroke, effort: frame.pose.effort)
                let model = root * local
                var uniforms = Uniforms(clipFromLocal: camera * model, viewFromLocal: model,
                                        normalFromLocal: simd_transpose(simd_inverse(model)),
                                        color: part.description.palette(for: frame.look),
                                        values: [Float(frame.look.fill), dark, part.description.gloss, 0])
                encoder.setVertexBuffer(part.vertices, offset: 0, index: 0)
                encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                encoder.setFragmentBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
                encoder.drawIndexedPrimitives(type: .triangle, indexCount: part.indexCount,
                                              indexType: .uint32, indexBuffer: part.indices, indexBufferOffset: 0)
            }

            encoder.endEncoding()
            command.present(drawable)
            command.commit()
            if !hasDrawn {
                hasDrawn = true
                let ready = onReady
                onReady = nil
                Task { @MainActor in ready?() }
            }
            if let playback, playhead > last {
                let elapsed = playhead
                if elapsed >= playback.duration { view.isPaused = true }
                Task { @MainActor in playback.didDraw(elapsed) }
            }
        }
    }
}

private struct Uniforms {
    let clipFromLocal: simd_float4x4
    let viewFromLocal: simd_float4x4
    let normalFromLocal: simd_float4x4
    let color: SIMD4<Float>
    let values: SIMD4<Float>
}

private final class Resources {
    struct PartBuffer {
        let description: GulpWhaleModel.Part
        let vertices: MTLBuffer
        let indices: MTLBuffer
        let indexCount: Int
    }

    let device: MTLDevice
    let queue: MTLCommandQueue
    let pipeline: MTLRenderPipelineState
    let depth: MTLDepthStencilState
    let sampleCount: Int
    let parts: [PartBuffer]

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(), let queue = device.makeCommandQueue() else { return nil }
        self.device = device
        self.queue = queue
        self.sampleCount = device.supportsTextureSampleCount(2) ? 2 : 1

        do {
            let library = try device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.vertexFunction = library.makeFunction(name: "whaleVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "whaleFragment")
            descriptor.colorAttachments[0].pixelFormat = .bgra8Unorm_srgb
            descriptor.depthAttachmentPixelFormat = .depth32Float
            descriptor.rasterSampleCount = sampleCount
            pipeline = try device.makeRenderPipelineState(descriptor: descriptor)
        } catch {
            Logger(subsystem: "com.hamsa.gulp", category: "Whale").error("Unable to prepare the whale renderer: \(error.localizedDescription)")
            return nil
        }

        let depthDescriptor = MTLDepthStencilDescriptor()
        depthDescriptor.depthCompareFunction = .less
        depthDescriptor.isDepthWriteEnabled = true
        guard let depth = device.makeDepthStencilState(descriptor: depthDescriptor) else { return nil }
        self.depth = depth

        var meshBuffers: [ObjectIdentifier: (MTLBuffer, MTLBuffer)] = [:]
        var parts: [PartBuffer] = []
        for part in GulpWhaleModel.parts {
            let key = ObjectIdentifier(part.mesh)
            if meshBuffers[key] == nil {
                let vertices = part.mesh.vertices.withUnsafeBytes { bytes in
                    bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count) }
                }
                let indices = part.mesh.indices.withUnsafeBytes { bytes in
                    bytes.baseAddress.flatMap { device.makeBuffer(bytes: $0, length: bytes.count) }
                }
                guard let vertices, let indices else { return nil }
                meshBuffers[key] = (vertices, indices)
            }
            guard let (vertices, indices) = meshBuffers[key] else { return nil }
            parts.append(PartBuffer(description: part, vertices: vertices, indices: indices,
                                    indexCount: part.mesh.indices.count))
        }
        self.parts = parts
    }

    private static let shader = """
        #include <metal_stdlib>
        using namespace metal;

        struct Vertex {
            float3 position;
            float3 normal;
            float2 uv;
        };

        struct Uniforms {
            float4x4 clipFromLocal;
            float4x4 viewFromLocal;
            float4x4 normalFromLocal;
            float4 color;
            float4 values;
        };

        struct Raster {
            float4 position [[position]];
            float3 surfacePosition;
            float3 viewPosition;
            float3 normal;
            float2 uv;
        };

        vertex Raster whaleVertex(uint id [[vertex_id]], device const Vertex *vertices [[buffer(0)]],
                                constant Uniforms &frame [[buffer(1)]]) {
            Vertex point = vertices[id];
            Raster out;
            out.position = frame.clipFromLocal * float4(point.position, 1);
            out.surfacePosition = point.position;
            out.viewPosition = (frame.viewFromLocal * float4(point.position, 1)).xyz;
            out.normal = (frame.normalFromLocal * float4(point.normal, 0)).xyz;
            out.uv = point.uv;
            return out;
        }

        fragment float4 whaleFragment(Raster in [[stage_in]], constant Uniforms &frame [[buffer(1)]]) {
            float3 color = frame.color.rgb;
            if (frame.color.w > 0.5) {
                // The waterline is defined in model-space height, shared by
                // every angle and clipped to the solid body by the depth pass.
                float height = mix(-0.60, 0.71, saturate(frame.values.x));
                float water = height - in.surfacePosition.y + 0.023 * sin(in.uv.x * 12.56637);
                float3 shell = mix(float3(0.72, 0.86, 0.98), float3(0.21, 0.42, 0.62), frame.values.y);
                float3 blue = mix(float3(0.20, 0.75, 0.99), float3(0.08, 0.37, 0.86), saturate(water / 1.02));
                blue = mix(blue, float3(0.55, 0.88, 1.0), 0.33 * (1 - smoothstep(0.012, 0.045, abs(water))));
                color = mix(shell, blue, smoothstep(-0.009, 0.009, water));
            }

            float3 normal = normalize(in.normal);
            float3 view = normalize(-in.viewPosition);
            float3 key = normalize(float3(-0.42, 0.72, 0.68));
            float3 wash = normalize(float3(0.64, -0.35, 0.70));
            float diffuse = 0.52 + 0.37 * saturate(dot(normal, key)) + 0.18 * saturate(dot(normal, wash));
            float gloss = pow(saturate(dot(normal, normalize(key + view))), 29.0) * frame.values.z;
            float rim = pow(1 - saturate(dot(normal, view)), 3.0) * 0.10;
            float3 lit = pow(color, float3(2.2)) * diffuse + gloss * float3(0.67, 0.82, 0.90)
                       + rim * float3(0.30, 0.54, 0.74);
            return float4(saturate(lit), 1);
        }
        """
}
