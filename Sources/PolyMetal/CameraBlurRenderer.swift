import Metal
import PolyCore
import PolyEvaluation
import simd

/// The viewport owns a renderer on its main actor. Raster exports each own a separate instance
/// so their scratch textures never overlap. Realistic pictures already trace the lens.
final class CameraBlurRenderer {
    /// How the blur grows with distance, in pixels.
    struct Lens: Equatable {
        /// Diameter of the blur disc of something infinitely far away.
        var farBlur: Float
        var focusDistance: Float
        /// Turn a depth buffer value into meters: `z.y / (depth + z.x)`.
        var depth: SIMD2<Float>
        var maximum: Float

        /// Nil when the camera keeps everything sharp.
        init?(_ camera: EvaluatedCamera, width: Int, height: Int) {
            guard let focus = camera.optics.focus, focus.isEnabled, focus.fStop > 0,
                  case .perspective(let length) = camera.projection, width > 0, height > 0 else { return nil }
            let span = camera.optics.horizontalSpanMM(aspectRatio: camera.aspectRatio)
            // The path tracer keeps its plane of focus at exactly this distance, so leave out the thin-lens correction.
            let disc = length * length / (focus.fStop * focus.distance * 1000)
            farBlur = Float(disc / span * Double(width))
            guard farBlur > 0.5 else { return nil }
            focusDistance = Float(focus.distance)
            depth = SIMD2(Float(camera.projMatrix.columns.2.z), Float(camera.projMatrix.columns.3.z))
            maximum = Float(max(width, height)) * 0.03
        }

        /// The blur disc in pixels at a distance in meters.
        func disc(at distance: Float) -> Float { farBlur * abs(distance - focusDistance) / max(distance, 1e-4) }
    }

    let cache: GPUResourceCache
    private var pipeline: (any MTLRenderPipelineState)?
    private var source: (any MTLTexture)?
    private var unavailable = false

    init(cache: GPUResourceCache) { self.cache = cache }

    func encode(_ lens: Lens, commandBuffer: any MTLCommandBuffer, color: any MTLTexture, depth: any MTLTexture) {
        guard depth.usage.contains(.shaderRead), preparePipeline(format: color.pixelFormat), let pipeline,
              let copy = copyTarget(like: color), let blit = commandBuffer.makeBlitCommandEncoder() else { return }
        blit.label = "MacPoly.CameraBlur.Copy"
        blit.copy(from: color, sourceSlice: 0, sourceLevel: 0, to: copy, destinationSlice: 0, destinationLevel: 0, sliceCount: 1, levelCount: 1)
        if copy.mipmapLevelCount > 1 { blit.generateMipmaps(for: copy) }
        blit.endEncoding()
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "MacPoly.CameraBlur"
        encoder.setRenderPipelineState(pipeline)
        var lens = lens
        encoder.setFragmentBytes(&lens, length: MemoryLayout<Lens>.stride, index: 0)
        encoder.setFragmentTexture(copy, index: 0)
        encoder.setFragmentTexture(depth, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    private func copyTarget(like color: any MTLTexture) -> (any MTLTexture)? {
        if let source, source.width == color.width, source.height == color.height, source.pixelFormat == color.pixelFormat { return source }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: color.pixelFormat, width: color.width,
                                                                  height: color.height, mipmapped: true)
        descriptor.usage = .shaderRead
        descriptor.storageMode = .private
        source = cache.makeResidentTexture(descriptor)
        source?.label = "MacPoly.CameraBlur"
        return source
    }

    private func preparePipeline(format: MTLPixelFormat) -> Bool {
        if pipeline != nil { return true }
        guard !unavailable else { return false }
        do {
            let library = try cache.device.makeLibrary(source: Self.shader, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.CameraBlur"
            descriptor.vertexFunction = library.makeFunction(name: "cameraBlurVertex")
            descriptor.fragmentFunction = library.makeFunction(name: "cameraBlurFragment")
            descriptor.colorAttachments[0].pixelFormat = format
            pipeline = try cache.device.makeRenderPipelineState(descriptor: descriptor)
            return true
        } catch {
            unavailable = true
            cache.recordFailure("The camera blur cannot be shown: \(error.localizedDescription)")
            return false
        }
    }

    private static let shader = """
    #include <metal_stdlib>
    using namespace metal;

    struct Lens {
        float farBlur;
        float focusDistance;
        float2 depth;
        float maximum;
    };

    vertex float4 cameraBlurVertex(uint id [[vertex_id]]) {
        return float4(id == 1 ? 3 : -1, id == 2 ? 3 : -1, 0, 1);
    }

    static float meters(float value, constant Lens &lens) {
        return lens.depth.y / min(value + lens.depth.x, -1e-9);
    }
    // Radius in pixels of the blur disc at a distance.
    static float blur(float distance, constant Lens &lens) {
        float size = lens.farBlur * abs(distance - lens.focusDistance) / max(distance, 1e-4) * 0.5;
        return min(size, lens.maximum);
    }

    fragment float4 cameraBlurFragment(float4 position [[position]], constant Lens &lens [[buffer(0)]],
                                       texture2d<float> color [[texture(0)]], depth2d<float> depth [[texture(1)]]) {
        constexpr sampler smooth(filter::linear, mip_filter::linear, address::clamp_to_edge);
        constexpr sampler nearest(filter::nearest, address::clamp_to_edge);
        float2 size = float2(color.get_width(), color.get_height());
        uint2 pixel = min(uint2(position.xy), uint2(size) - 1);
        float4 own = color.read(pixel);
        float centerDepth = meters(depth.read(pixel), lens);
        float centerBlur = blur(centerDepth, lens);
        float reach = min(lens.maximum, lens.farBlur * 0.5 + lens.maximum * 0.25);

        // Light adds up in linear terms, so bright spots keep their weight.
        float3 sum = pow(own.rgb, float3(2.2));
        float total = 1;
        const int count = 72;
        // Each sample stands for the area between it and the next, so read it from a copy of about that size.
        float gap = reach * 1.77 / sqrt(float(count));
        // Turn the pattern a little from pixel to pixel to hide it.
        float turn = fract(52.9829189 * fract(dot(position.xy, float2(0.06711056, 0.00583715)))) * 6.2831853;
        for (int i = 1; i <= count; i++) {
            float radius = reach * sqrt(float(i) / float(count));
            float angle = turn + float(i) * 2.39996323;
            float2 uv = (position.xy + float2(cos(angle), sin(angle)) * radius) / size;
            float sampleDepth = meters(depth.sample(nearest, uv), lens);
            float sampleBlur = blur(sampleDepth, lens);
            // Something behind must not spread over what is sharp in front of it.
            if (sampleDepth > centerDepth) sampleBlur = min(sampleBlur, centerBlur * 2);
            // The soft disc boundary can overlap the center even at zero radius. Keep focused
            // strokes pixel-sharp, and ramp the weight in as the footprint becomes visible.
            float weight = smoothstep(radius - 1, radius + 1, sampleBlur) * smoothstep(0.25, 0.75, sampleBlur);
            // What is sharp stays out of the coarse copies, or it would glow around its edge.
            float detail = log2(max(min(gap, sampleBlur * 0.5), 1.0));
            sum += mix(sum / total, pow(color.sample(smooth, uv, level(detail)).rgb, float3(2.2)), weight);
            total += 1;
        }
        return float4(pow(sum / total, float3(1 / 2.2)), own.a);
    }
    """
}
