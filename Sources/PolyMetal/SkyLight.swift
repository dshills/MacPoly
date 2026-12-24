import Metal
import os

/// The light of a sky from every direction, worked out once instead of for every pixel of every frame.
/// Layer 0 holds the soft light on a surface that faces that way. The others hold reflections, from fairly smooth to fully rough.
final class SkyLight: @unchecked Sendable {
    /// Matches `kSkyLayers` in the shaders.
    static let reflections = 8
    static let width = 512, height = 256

    private struct Ready { let sky: any MTLTexture; let light: any MTLTexture }
    private let kept = OSAllocatedUnfairLock<Ready?>(uncheckedState: nil)

    /// The prepared light for this sky, or nil when it could not be made and the sky has to be read directly.
    /// The work has a command buffer of its own, so that it survives a frame that is given up.
    func texture(for sky: any MTLTexture, queue: any MTLCommandQueue, pipelines: PipelineCatalog, cache: GPUResourceCache) -> (any MTLTexture)? {
        if let ready = kept.withLockUnchecked({ $0 }), ready.sky === sky { return ready.light }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type2DArray
        descriptor.pixelFormat = .rgba16Float
        descriptor.width = Self.width
        descriptor.height = Self.height
        descriptor.arrayLength = Self.reflections + 1
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let light = cache.makeResidentTexture(descriptor), let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { return nil }
        light.label = "MacPoly.SkyLight"
        commands.label = "MacPoly.SkyLight"
        encoder.setComputePipelineState(pipelines.skyLightPipeline)
        encoder.setTexture(sky, index: 0)
        encoder.setTexture(light, index: 1)
        encoder.setSamplerState(cache.hdriSampler, index: 0)
        encoder.dispatchThreads(MTLSize(width: Self.width, height: Self.height, depth: descriptor.arrayLength),
                                threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        commands.commit()
        kept.withLockUnchecked { $0 = Ready(sky: sky, light: light) }
        return light
    }
}
