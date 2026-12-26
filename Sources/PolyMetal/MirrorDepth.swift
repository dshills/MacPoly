import Foundation
import Metal
import PolyEvaluation
import simd

/// The distances of a picture at half size, and again and again at half of that, always of the nearest thing. A mirrored
/// direction jumps over empty parts with them, and still visits every texel where something stands.
final class MirrorDepth: @unchecked Sendable {
    /// Matches `kMirrorLevels` in the shader.
    static let levels = 6
    private let lock = NSLock()
    private var kept: (texture: any MTLTexture, views: [any MTLTexture])?

    /// Turns a value of the depth picture into a distance: (x + y z) / (z + w z). Matches `mirrorFar` in the shader.
    static func lens(_ projection: simd_double4x4) -> SIMD4<Float> {
        let slope = projection.columns.2.z, offset = projection.columns.3.z
        return SIMD4<Float>(projection.columns.2.w != 0 ? SIMD4(offset, 0, slope, 1) : SIMD4(offset, -1, slope, 0))
    }

    /// Nil when there is not enough memory. The texture belongs to this object and is written again by the next call.
    func make(_ depth: any MTLTexture, catalog: PipelineCatalog, cache: GPUResourceCache?, on commandBuffer: any MTLCommandBuffer) -> (any MTLTexture)? {
        lock.lock()
        defer { lock.unlock() }
        // Every level has to be exactly half of the one before.
        let whole = 1 << (Self.levels - 1)
        let width = (depth.width + 2 * whole - 1) / (2 * whole) * whole, height = (depth.height + 2 * whole - 1) / (2 * whole) * whole
        if kept?.texture.width != width || kept?.texture.height != height {
            kept = nil
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Float, width: width, height: height, mipmapped: true)
            descriptor.mipmapLevelCount = Self.levels
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            guard let texture = cache.map({ $0.makeResidentTexture(descriptor) }) ?? depth.device.makeTexture(descriptor: descriptor) else { return nil }
            texture.label = "MacPoly.MirrorDepth"
            let views = (0..<Self.levels).compactMap { texture.makeTextureView(pixelFormat: .r32Float, textureType: .type2D, levels: $0..<$0 + 1, slices: 0..<1) }
            guard views.count == Self.levels else { return nil }
            kept = (texture, views)
        }
        guard let kept, let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        encoder.label = "MacPoly.MirrorDepth"
        for level in 0..<Self.levels {
            encoder.setComputePipelineState(level == 0 ? catalog.mirrorDepthPipeline : catalog.mirrorDepthHalfPipeline)
            encoder.setTexture(level == 0 ? depth : kept.views[level - 1], index: 0)
            encoder.setTexture(kept.views[level], index: 1)
            encoder.dispatchThreadgroups(MTLSize(width: (kept.views[level].width + 7) / 8, height: (kept.views[level].height + 7) / 8, depth: 1),
                                         threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        }
        encoder.endEncoding()
        return kept.texture
    }
}
