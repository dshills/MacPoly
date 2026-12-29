import Metal
import PolyEvaluation
import simd

/// Reflections of what is on screen, for views without time for rays. Each frame leaves its picture and distances behind at
/// half size, and smooth surfaces of the next frame look things up in them. What is not on screen stays the sky's.
public final class ScreenMirror: @unchecked Sendable {
    /// The remembered picture, ready to be searched for one frame.
    public struct Frame {
        let mirror: ScreenMirror
        let source: MirrorSearch.Source
        /// Without this frame's own camera.
        var uniforms: MirrorSearch.Uniforms
        /// One search for this many pixels across and down.
        let divisor: Int

        func pipelines(stage: Bool, painted: Bool, soft: Bool = false, varied: Bool = false, rippled: Bool = false, wet: Bool = false, softSun: Bool = false, lamps: Bool = false) -> SolidSurfacePipelines? { try? mirror.pipelines(stage: stage, painted: painted, soft: soft, varied: varied, rippled: rippled, wet: wet, softSun: softSun, lamps: lamps) }
    }

    /// Mirrors fade out between these. Rougher surfaces blur so widely that the sky's own reflection does as well.
    /// Surfaces at or above the second one keep their ordinary shaders, so there must be nothing left of the mirror there.
    /// Matches `mirrorFade` in the shader.
    static let fades: SIMD2<Float> = [0.3, 0.5]

    /// Compiled once for each set of shaders, whoever draws with them.
    final class Shaders: @unchecked Sendable {
        private let lock = NSLock()
        private struct Kind: Hashable { let soft, varied, rippled, wet: Bool }
        private var directions: [Kind: MaterialBinder.Choice] = [:]

        func shine(_ catalog: PipelineCatalog, soft: Bool = false, varied: Bool = false, rippled: Bool = false, wet: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> MaterialBinder.Choice {
            let key = Kind(soft: soft, varied: varied, rippled: rippled, wet: wet)
            if let known = lock.withLock({ directions[key] }) { return known }
            let result = try MirrorSearch.pipelines(catalog, soft: soft, varied: varied, rippled: rippled, wet: wet)
            lock.withLock { directions[key] = result }
            return result
        }
    }

    private let catalog: PipelineCatalog
    private let cache: GPUResourceCache
    private var memory: (any MTLTexture)?
    private let depth = MirrorDepth()
    let search = MirrorSearch()
    /// Mirrors come in softly over this many frames of a moving view.
    private static let arrival = 10
    private var age = 0
    private var seen: (toClip: simd_float4x4, camera: SIMD3<Double>, lens: SIMD4<Float>, depths: any MTLTexture, size: SIMD2<Float>)?

    init(catalog: PipelineCatalog, cache: GPUResourceCache) { (self.catalog, self.cache) = (catalog, cache) }

    func pipelines(stage: Bool, painted: Bool, soft: Bool = false, varied: Bool = false, rippled: Bool = false, wet: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> SolidSurfacePipelines {
        try catalog.pointColors.mirrorPipelines(stage: stage, colors: painted, soft: soft, varied: varied, rippled: rippled, wet: wet, softSun: softSun, lamps: lamps)
    }

    /// The remembered picture for a frame seen from `camera`. Nil when there is none, and then the frame shows only the sky's reflections.
    func frame(camera: SIMD3<Double>, picture: Int, moves: Bool = false) -> Frame? {
        guard let memory, let seen else { return nil }
        // A still view shifts the search by up to half a texel in every picture, or outlines would have stairs. All pixels shift alike,
        // because a pattern of their own would leave grain.
        func part(_ x: Float) -> Float { x - x.rounded(.down) - 0.5 }
        let shift = picture > 0 ? SIMD2(part(0.5 + Float(picture) * 0.75487767), part(0.5 + Float(picture) * 0.56984029)) : .zero
        let strength: Float = moves ? min(1, Float(age) / Float(Self.arrival)) : 1
        return Frame(mirror: self, source: MirrorSearch.Source(color: memory, distances: seen.depths), uniforms: MirrorSearch.Uniforms(
            fromClip: matrix_identity_float4x4, toClip: seen.toClip, toThen: SIMD4(SIMD3<Float>(camera - seen.camera), strength),
            size: SIMD4(seen.size.x, seen.size.y, moves ? 48 : 96, 1), lens: seen.lens, shift: SIMD4(0, 0, shift.x, shift.y)), divisor: moves ? 2 : 1)
    }

    /// Keeps a finished scene pass for the next frame.
    func remember(color: any MTLTexture, depth: any MTLTexture, frame: FrameUniforms, packet: RenderPacket, commandBuffer: any MTLCommandBuffer) {
        let width = max(1, (color.width + 1) / 2), height = max(1, (color.height + 1) / 2)
        if memory?.width != width || memory?.height != height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: true)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            memory = cache.makeResidentTexture(descriptor)
            memory?.label = "MacPoly.ScreenMemory"
        }
        guard let memory, let depths = self.depth.make(depth, catalog: catalog, cache: cache, on: commandBuffer),
              let encoder = commandBuffer.makeComputeCommandEncoder() else { forget(); return }
        encoder.label = "MacPoly.ScreenMemory"
        encoder.setComputePipelineState(catalog.screenMemoryPipeline)
        encoder.setTexture(color, index: 0)
        encoder.setTexture(depth, index: 1)
        encoder.setTexture(memory, index: 2)
        encoder.dispatchThreadgroups(MTLSize(width: (width + 7) / 8, height: (height + 7) / 8, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        if memory.mipmapLevelCount > 1, let blit = commandBuffer.makeBlitCommandEncoder() {
            blit.generateMipmaps(for: memory)
            blit.endEncoding()
        }
        seen = (frame.viewProjMatrix, packet.cameraPositionWorld, MirrorDepth.lens(packet.activeCamera.projMatrix), depths, SIMD2(Float(color.width), Float(color.height)) / 2)
        age = min(age + 1, Self.arrival)
    }

    /// An old picture must not turn up in a much later one.
    func forget() { (seen, age) = (nil, 0) }
}
