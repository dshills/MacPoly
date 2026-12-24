import Metal
import os

/// The light of a sky from every direction, worked out once instead of for every pixel of every frame.
/// Layer 0 holds the soft light on a surface that faces that way, averaged over the whole sky.
/// The others hold reflections, from fairly smooth to fully rough. The rough ones are averaged in the same way.
final class SkyLight: @unchecked Sendable {
    /// Matches `kSkyLayers` in the shaders.
    static let reflections = 8
    /// Soft light and the six roughest reflections. Matches `kSkyFirstRough`.
    private static let averaged = 7
    static let width = 512, height = 256
    /// The sky is gathered into cells of this map before it is averaged, and the soft light is worked out at the same size.
    private static let cells = (width: 128, height: 64)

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
        func small(_ format: MTLPixelFormat, layers: Int? = nil) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: Self.cells.width, height: Self.cells.height, mipmapped: false)
            if let layers { descriptor.textureType = .type2DArray; descriptor.arrayLength = layers }
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            return cache.makeResidentTexture(descriptor)
        }
        guard let light = cache.makeResidentTexture(descriptor), let gathered = small(.rgba32Float),
              // Half floats, because the last step reads the soft light between pixels.
              let soft = small(.rgba16Float, layers: Self.averaged), let commands = queue.makeCommandBuffer(),
              let encoder = commands.makeComputeCommandEncoder() else { return nil }
        light.label = "MacPoly.SkyLight"
        commands.label = "MacPoly.SkyLight"
        let group = MTLSize(width: 8, height: 8, depth: 1), grid = MTLSize(width: Self.cells.width, height: Self.cells.height, depth: 1)
        encoder.setComputePipelineState(pipelines.skyGatherPipeline)
        encoder.setTexture(sky, index: 0)
        encoder.setTexture(gathered, index: 1)
        encoder.dispatchThreads(grid, threadsPerThreadgroup: group)
        encoder.setComputePipelineState(pipelines.skySoftPipeline)
        encoder.setTexture(gathered, index: 0)
        encoder.setTexture(soft, index: 1)
        encoder.dispatchThreads(MTLSize(width: Self.cells.width, height: Self.cells.height, depth: Self.averaged), threadsPerThreadgroup: group)
        encoder.setComputePipelineState(pipelines.skyLightPipeline)
        encoder.setTexture(soft, index: 2)
        encoder.setTexture(sky, index: 0)
        encoder.setTexture(light, index: 1)
        encoder.setSamplerState(cache.hdriSampler, index: 0)
        encoder.dispatchThreads(MTLSize(width: Self.width, height: Self.height, depth: descriptor.arrayLength),
                                threadsPerThreadgroup: group)
        encoder.endEncoding()
        commands.commit()
        kept.withLockUnchecked { $0 = Ready(sky: sky, light: light) }
        return light
    }
}
