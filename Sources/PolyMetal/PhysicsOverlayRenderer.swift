import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// Draws `PhysicsOverlayState` over a finished viewport frame. Offscreen renders have no path to this pass.
@MainActor
final class PhysicsOverlayRenderer {
    let cache: GPUResourceCache
    private var linePipeline: (any MTLRenderPipelineState)?
    private var fillPipeline: (any MTLRenderPipelineState)?
    private var front: (any MTLDepthStencilState)?
    private var hidden: (any MTLDepthStencilState)?
    private var always: (any MTLDepthStencilState)?
    private var unavailable = false
    /// Uploaded once per shape, not once per frame.
    private var shapeBuffers: [ObjectIdentifier: (lines: PhysicsOverlayState.Lines, buffer: any MTLBuffer)] = [:]
    var residentShapeCount: Int { shapeBuffers.count }

    init(cache: GPUResourceCache) { self.cache = cache }

    /// One line. The width is negative for a round cap.
    private struct Line {
        var ax: Float, ay: Float, az: Float
        var width: Float
        var bx: Float, by: Float, bz: Float
        var color: UInt32

        init(_ a: SIMD3<Float>, _ b: SIMD3<Float>, width: Float, color: SIMD4<Float>) {
            (ax, ay, az, bx, by, bz) = (a.x, a.y, a.z, b.x, b.y, b.z)
            self.width = width
            self.color = Self.pack(color)
        }

        static func pack(_ color: SIMD4<Float>) -> UInt32 {
            let c = SIMD4<UInt32>((simd_clamp(color, .zero, .one) * 255).rounded(.toNearestOrAwayFromZero))
            return c.x | c.y << 8 | c.z << 16 | c.w << 24
        }
    }

    private struct Corner {
        var x: Float, y: Float, z: Float
        var color: UInt32
    }

    private struct Uniforms {
        var model: simd_float4x4
        var viewProjection: simd_float4x4
        /// Multiplies every color.
        var tint: SIMD4<Float>
        /// xyz = the way the camera looks, w = how far lines come toward the eye, as a fraction of their distance.
        var forward: SIMD4<Float>
        /// xy = size in pixels, z = pixels per point, w = points added to every width.
        var screen: SIMD4<Float>
    }

    /// Draws in a pass of its own.
    func encode(_ state: PhysicsOverlayState, camera: EvaluatedCamera, commandBuffer: any MTLCommandBuffer,
                color: any MTLTexture, depth: any MTLTexture, pixelsPerPoint: Float, halo: SIMD4<Float>) {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "MacPoly.Physics"
        encode(state, camera: camera, in: encoder, size: SIMD2(Float(color.width), Float(color.height)), pixelsPerPoint: pixelsPerPoint, halo: halo)
        encoder.endEncoding()
    }

    /// - Parameter size: Of the picture, in pixels.
    func encode(_ state: PhysicsOverlayState, camera: EvaluatedCamera, in encoder: any MTLRenderCommandEncoder, size: SIMD2<Float>,
                pixelsPerPoint: Float, halo: SIMD4<Float>) {
        let wanted = Set(state.shapes.map { ObjectIdentifier($0.lines) })
        shapeBuffers = shapeBuffers.filter { wanted.contains($0.key) }
        guard !state.isEmpty, preparePipelines(), let linePipeline, let fillPipeline, let front, let hidden, let always else { return }

        encoder.setCullMode(.none)

        let eye = camera.position
        var uniforms = Uniforms(model: matrix_identity_float4x4, viewProjection: camera.cameraRelativeViewProjMatrix, tint: .one,
                                forward: SIMD4(SIMD3<Float>(camera.forward), 0.002),
                                screen: SIMD4(size.x, size.y, pixelsPerPoint, 0))
        func draw(_ count: Int) {
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: count)
        }
        func bind<T>(_ values: [T]) -> Bool {
            values.withUnsafeBytes { raw in
                guard let source = raw.baseAddress, raw.count > 0 else { return false }
                if raw.count <= 4096 { encoder.setVertexBytes(source, length: raw.count, index: 0); return true }
                guard let buffer = cache.makeOverlayBuffer(raw) else { return false }
                encoder.setVertexBuffer(buffer, offset: 0, index: 0)
                return true
            }
        }
        func lines(_ strokes: [PhysicsOverlayState.Stroke]) -> [Line] {
            strokes.map { Line(SIMD3<Float>($0.a - eye), SIMD3<Float>($0.b - eye), width: $0.isRound ? -$0.width : $0.width, color: $0.color) }
        }

        encoder.setRenderPipelineState(linePipeline)
        for shape in state.shapes {
            guard let buffer = buffer(for: shape.lines) else { continue }
            var place = shape.place
            place.columns.3 -= SIMD4(eye, 0)
            uniforms.model = simd_float4x4(SIMD4<Float>(place.columns.0), SIMD4<Float>(place.columns.1),
                                           SIMD4<Float>(place.columns.2), SIMD4<Float>(place.columns.3))
            encoder.setVertexBuffer(buffer, offset: 0, index: 0)
            let count = shape.lines.points.count / 2
            let grow = shape.width - 1
            // What the model covers stays faintly visible, so that the whole shape can be read.
            for (depth, tint, wider) in [(hidden, shape.color * SIMD4(1, 1, 1, 0.28), Float(0)), (front, halo * SIMD4(1, 1, 1, 0.6), 1.6),
                                         (front, shape.color, 0)] {
                encoder.setDepthStencilState(depth)
                uniforms.tint = tint
                uniforms.screen.w = grow + wider
                draw(count)
            }
        }
        uniforms.model = matrix_identity_float4x4
        uniforms.screen.w = 0
        if bind(lines(state.pins)) {
            // Pins lean toward the eye, so that the cloth they stand on does not cut them off.
            uniforms.forward.w = 0.01
            for (depth, alpha) in [(hidden, Float(0.25)), (front, 1)] {
                encoder.setDepthStencilState(depth)
                uniforms.tint = SIMD4(1, 1, 1, alpha)
                draw(state.pins.count)
            }
        }
        uniforms.tint = .one
        encoder.setDepthStencilState(always)
        let corners = state.fills.flatMap { fill -> [Corner] in
            let color = Line.pack(fill.color)
            return fill.triangles.map { let p = SIMD3<Float>($0 - eye); return Corner(x: p.x, y: p.y, z: p.z, color: color) }
        }
        if bind(corners) {
            encoder.setRenderPipelineState(fillPipeline)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: corners.count)
        }
        if bind(lines(state.symbols)) {
            encoder.setRenderPipelineState(linePipeline)
            draw(state.symbols.count)
        }
    }

    /// Keeps the pipelines, which take a moment to make.
    func releaseShapes() { shapeBuffers.removeAll() }

    private func buffer(for lines: PhysicsOverlayState.Lines) -> (any MTLBuffer)? {
        if let known = shapeBuffers[ObjectIdentifier(lines)] { return known.buffer }
        let points = lines.points
        let data = stride(from: 0, to: points.count - 1, by: 2).map { Line(points[$0], points[$0 + 1], width: 1, color: .one) }
        guard let buffer = data.withUnsafeBytes({ cache.makeOverlayBuffer($0) }) else { return nil }
        shapeBuffers[ObjectIdentifier(lines)] = (lines, buffer)
        return buffer
    }

    private func preparePipelines() -> Bool {
        if always != nil { return true }
        guard !unavailable else { return false }
        do {
            let library = try cache.device.makeLibrary(source: Self.source, options: nil)
            func pipeline(_ name: String) throws -> any MTLRenderPipelineState {
                let descriptor = MTLRenderPipelineDescriptor()
                descriptor.label = "MacPoly.Physics.\(name)"
                descriptor.vertexFunction = library.makeFunction(name: "physics\(name)Vertex")
                descriptor.fragmentFunction = library.makeFunction(name: "physics\(name)Fragment")
                let target = descriptor.colorAttachments[0]!
                target.pixelFormat = .bgra8Unorm
                target.isBlendingEnabled = true
                target.sourceRGBBlendFactor = .one
                target.sourceAlphaBlendFactor = .one
                target.destinationRGBBlendFactor = .oneMinusSourceAlpha
                target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
                descriptor.depthAttachmentPixelFormat = .depth32Float
                return try cache.device.makeRenderPipelineState(descriptor: descriptor)
            }
            linePipeline = try pipeline("Line")
            fillPipeline = try pipeline("Fill")
            func state(_ compare: MTLCompareFunction) -> (any MTLDepthStencilState)? {
                let descriptor = MTLDepthStencilDescriptor()
                descriptor.depthCompareFunction = compare
                descriptor.isDepthWriteEnabled = false
                return cache.device.makeDepthStencilState(descriptor: descriptor)
            }
            front = state(.lessEqual)
            hidden = state(.greater)
            always = state(.always)
            return front != nil && hidden != nil && always != nil
        } catch {
            unavailable = true
            cache.recordFailure("Physics shapes and joints cannot be drawn: \(error.localizedDescription)")
            return false
        }
    }

    private static let source = """
    #include <metal_stdlib>
    using namespace metal;

    struct Uniforms {
        float4x4 model;
        float4x4 viewProjection;
        float4 tint;
        float4 forward;
        float4 screen;
    };
    struct Line {
        packed_float3 a;
        float width;
        packed_float3 b;
        uint color;
    };
    struct LineVarying {
        float4 position [[position]];
        /// Pixels along the line from its start, and across it from its middle.
        float2 place;
        float length [[flat]];
        float radius [[flat]];
        float isRound [[flat]];
        float4 color [[flat]];
    };

    vertex LineVarying physicsLineVertex(uint id [[vertex_id]], uint which [[instance_id]],
                                         const device Line *lines [[buffer(0)]], constant Uniforms &u [[buffer(1)]]) {
        Line line = lines[which];
        LineVarying out = {};
        out.position = float4(0, 0, 0, 1);
        float3 p = (u.model * float4(float3(line.a), 1)).xyz, q = (u.model * float4(float3(line.b), 1)).xyz;
        float4 a = u.viewProjection * float4(p, 1), b = u.viewProjection * float4(q, 1);
        // Cut what lies in front of the near plane, where nothing can be projected.
        if (a.z < 0 && b.z < 0) return out;
        if (a.z < 0) { float t = a.z / (a.z - b.z); a = mix(a, b, t); p = mix(p, q, t); }
        if (b.z < 0) { float t = b.z / (b.z - a.z); b = mix(b, a, t); q = mix(q, p, t); }
        if (a.w <= 0 || b.w <= 0) return out;
        float2 size = u.screen.xy;
        float2 start = (a.xy / a.w * float2(0.5, -0.5) + 0.5) * size, end = (b.xy / b.w * float2(0.5, -0.5) + 0.5) * size;
        float run = distance(start, end);
        float2 along = run > 1e-4 ? (end - start) / run : float2(1, 0), across = float2(-along.y, along.x);
        out.radius = max((abs(line.width) + u.screen.w) * u.screen.z * 0.5, 0.5);
        out.isRound = line.width < 0 ? 1 : 0;
        out.length = run;
        float reach = out.radius + 1, extra = out.isRound > 0 ? reach : 1;
        out.place = float2((id & 1) ? run + extra : -extra, (id & 2) ? reach : -reach);
        float2 pixel = start + along * out.place.x + across * out.place.y;
        // Only the depth moves toward the eye. The line stays where it is on screen.
        p -= u.forward.xyz * dot(p, u.forward.xyz) * u.forward.w;
        q -= u.forward.xyz * dot(q, u.forward.xyz) * u.forward.w;
        float4 nearA = u.viewProjection * float4(p, 1), nearB = u.viewProjection * float4(q, 1);
        float t = run > 1e-4 ? saturate(out.place.x / run) : 0;
        float z = mix(nearA.z / max(nearA.w, 1e-6), nearB.z / max(nearB.w, 1e-6), t);
        out.position = float4(pixel / size * float2(2, -2) + float2(-1, 1), saturate(z), 1);
        out.color = unpack_unorm4x8_to_float(line.color) * u.tint;
        return out;
    }

    fragment float4 physicsLineFragment(LineVarying in [[stage_in]]) {
        float cover;
        if (in.isRound > 0) {
            float2 away = float2(in.place.x - clamp(in.place.x, 0.0, in.length), in.place.y);
            cover = saturate(in.radius - length(away) + 0.5);
        } else {
            cover = saturate(in.radius - abs(in.place.y) + 0.5) * saturate(min(in.place.x, in.length - in.place.x) + 0.5);
        }
        float alpha = in.color.a * cover;
        return float4(in.color.rgb * alpha, alpha);
    }

    struct Corner {
        packed_float3 position;
        uint color;
    };
    struct FillVarying {
        float4 position [[position]];
        float4 color;
    };

    vertex FillVarying physicsFillVertex(uint id [[vertex_id]], const device Corner *corners [[buffer(0)]],
                                         constant Uniforms &u [[buffer(1)]]) {
        FillVarying out;
        out.position = u.viewProjection * float4(float3(corners[id].position), 1);
        out.color = unpack_unorm4x8_to_float(corners[id].color);
        return out;
    }

    fragment float4 physicsFillFragment(FillVarying in [[stage_in]]) {
        return float4(in.color.rgb * in.color.a, in.color.a);
    }
    """
}
