import Foundation
import Metal
import PolyEvaluation
import simd

/// Finds what shiny surfaces mirror, in two small steps before they are drawn. The first draws only where each pixel's mirrored
/// direction leads, and the second follows it through a picture. The surfaces then read the result. Inside their own
/// large shader the search would cost several times as much, and here it can run at half size while a view turns.
final class MirrorSearch: @unchecked Sendable {
    /// Matches `MirrorSearch` in the shader.
    struct Uniforms {
        var fromClip, toClip: simd_float4x4
        var toThen: SIMD4<Float>
        var size: SIMD4<Float>
        var lens: SIMD4<Float>
        var flat = SIMD4<Float>.zero
        var flatClip = matrix_identity_float4x4, flatBack = matrix_identity_float4x4
        var flatShift = SIMD4<Float>.zero
        var air = SIMD4<Float>.zero, airHeight = SIMD4<Float>.zero
        var shift: SIMD4<Float>
    }

    /// What the search looks into. `depth` is there for a copy at full size, as glass and water have it.
    struct Source {
        let color, distances: any MTLTexture
        var depth: (any MTLTexture)?
    }

    struct Pictures {
        let shine, shineDepth, found: any MTLTexture

        func bind(_ encoder: any MTLRenderCommandEncoder) {
            encoder.setFragmentTexture(found, index: ShaderTextureIndex.mirrorFound)
            encoder.setFragmentTexture(shineDepth, index: ShaderTextureIndex.mirrorDepth)
        }
    }

    /// The surface shaders that write directions only. `tested` is for surfaces with holes.
    static func pipelines(_ catalog: PipelineCatalog, soft: Bool = false, varied: Bool = false, rippled: Bool = false, wet: Bool = false) throws -> MaterialBinder.Choice {
        func pending(cutout: Bool, plain: Bool) throws -> PendingPipeline {
            let constants = MTLFunctionConstantValues()
            for (index, value) in [(0, cutout), (1, false), (2, false), (4, plain), (11, varied), (12, rippled), (13, wet), (14, soft), (20, true)] {
                var value = value
                constants.setConstantValue(&value, type: .bool, index: index)
            }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.Shine"
            descriptor.vertexFunction = try catalog.library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
            descriptor.fragmentFunction = try catalog.library.makeFunction(name: "pbr_fragment_instanced", constantValues: constants)
            descriptor.colorAttachments[0].pixelFormat = .rgba16Unorm
            descriptor.depthAttachmentPixelFormat = .depth32Float
            return PendingPipeline(catalog.device, descriptor)
        }
        let pOpaque = try pending(cutout: false, plain: false)
        let pPlain = try pending(cutout: false, plain: true)
        let pTested = try pending(cutout: true, plain: false)
        return (opaque: try pOpaque.value(), plain: try pPlain.value(), tested: try pTested.value())
    }

    private let lock = NSLock()
    private var kept: Pictures?

    /// Kept for the next frame while the size stays the same. Nil when there is not enough memory.
    func pictures(width: Int, height: Int, cache: GPUResourceCache) -> Pictures? {
        lock.lock()
        defer { lock.unlock() }
        if let kept, kept.shine.width == width, kept.shine.height == height { return kept }
        kept = nil
        func texture(_ format: MTLPixelFormat, _ label: String, _ usage: MTLTextureUsage) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = usage
            descriptor.storageMode = .private
            let made = cache.makeResidentTexture(descriptor)
            made?.label = label
            return made
        }
        guard let shine = texture(.rgba16Unorm, "MacPoly.Shine", [.renderTarget, .shaderRead]),
              let depth = texture(.depth32Float, "MacPoly.Shine.Depth", [.renderTarget, .shaderRead]),
              let found = texture(.rgba16Float, "MacPoly.MirrorFound", [.shaderRead, .shaderWrite]) else { return nil }
        let made = Pictures(shine: shine, shineDepth: depth, found: found)
        kept = made
        return made
    }

    /// Starts the picture of directions. The caller draws the shiny surfaces into it.
    static func directions(_ pictures: Pictures, on commandBuffer: any MTLCommandBuffer) -> (any MTLRenderCommandEncoder)? {
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = pictures.shine
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = pictures.shineDepth
        pass.depthAttachment.loadAction = .clear
        pass.depthAttachment.storeAction = .store
        pass.depthAttachment.clearDepth = 1
        let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass)
        encoder?.label = "MacPoly.Shine"
        return encoder
    }

    static func search(_ pictures: Pictures, in source: Source, uniforms: Uniforms, flat: FlatMirror.Picture? = nil, catalog: PipelineCatalog, on commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return false }
        var uniforms = uniforms
        if let flat { (uniforms.flat, uniforms.flatClip, uniforms.flatBack, uniforms.flatShift) = (flat.plane, flat.toClip, flat.fromClip, SIMD4(flat.jitter.x, flat.jitter.y, 0, 0)) }
        encoder.label = "MacPoly.MirrorSearch"
        encoder.setComputePipelineState(source.depth == nil ? catalog.mirrorSearchPipeline : catalog.mirrorSearchClearPipeline)
        encoder.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 0)
        for (index, texture) in [pictures.shine, pictures.shineDepth, source.distances, source.color, pictures.found].enumerated() { encoder.setTexture(texture, index: index) }
        if let depth = source.depth { encoder.setTexture(depth, index: 5) }
        // Without a flat mirror nobody reads these, but something has to be there.
        encoder.setTexture(flat?.color ?? source.color, index: 6)
        encoder.setTexture(flat?.depth ?? pictures.shineDepth, index: 7)
        encoder.dispatchThreadgroups(MTLSize(width: (pictures.found.width + 7) / 8, height: (pictures.found.height + 7) / 8, depth: 1),
                                     threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
        encoder.endEncoding()
        return true
    }
}
