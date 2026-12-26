import Metal
import PolyCore
import PolyEvaluation
import simd

/// Sunbeams in haze and fog, and the shadows that things throw into it. A pass of its own after the scene, at half the size, that adds
/// to the picture. Scenes without haze, without a sun or with the setting at 0 never compile or draw any of it.
final class LightShafts: @unchecked Sendable {
    private struct Uniforms { var sun, toSun: SIMD4<Float> }
    private struct Made { let gather, soft: any MTLComputePipelineState }

    private let library: any MTLLibrary
    private let lock = NSLock()
    private var made: Made?
    private var lay: [MTLPixelFormat: any MTLRenderPipelineState] = [:]

    init(library: any MTLLibrary) { self.library = library }

    private func pipelines(_ format: MTLPixelFormat) throws -> (Made, any MTLRenderPipelineState) {
        lock.lock()
        defer { lock.unlock() }
        func function(_ name: String) throws -> any MTLFunction {
            guard let found = library.makeFunction(name: name) else { throw PolyMetalError.pipelineCreationFailed(name) }
            return found
        }
        let compute = try made ?? Made(gather: library.device.makeComputePipelineState(function: function("shaft_gather_kernel")),
                                       soft: library.device.makeComputePipelineState(function: function("shaft_soft_kernel")))
        made = compute
        if let ready = lay[format] { return (compute, ready) }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.Shafts"
        descriptor.vertexFunction = try function("fullscreen_vertex")
        descriptor.fragmentFunction = try function("shaft_fragment")
        let color = descriptor.colorAttachments[0]!
        color.pixelFormat = format
        color.isBlendingEnabled = true
        color.sourceRGBBlendFactor = .one
        color.destinationRGBBlendFactor = .one
        color.writeMask = [.red, .green, .blue]
        let ready = try library.device.makeRenderPipelineState(descriptor: descriptor)
        lay[format] = ready
        return (compute, ready)
    }

    /// The sun that throws the shadows, or nil when there is nothing to draw.
    static func sun(_ packet: RenderPacket, lights: [LightUniform]) -> LightUniform? {
        guard packet.environment.sunShafts > 0, packet.environment.atmosphere.isActive, packet.activeCamera.orthoWidth == nil else { return nil }
        return lights.first { $0.positionAndKind.w < 0.5 && $0.spotParams.z > 0.5 && $0.colorAndIntensity.w > 0 }
    }

    /// Adds the beams to `color`. `depth` belongs to the same picture.
    func draw(commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform], shadowMap: (any MTLTexture)?,
              color: any MTLTexture, depth: any MTLTexture, pipelines catalog: PipelineCatalog, targets: Targets) throws {
        guard let shadowMap, frame.shadowParams.x > 0.5, let sun = Self.sun(packet, lights: lights) else { return }
        let (compute, lay) = try pipelines(color.pixelFormat)
        guard let (first, second) = targets.pair(device: library.device, width: max(color.width / 2, 1), height: max(color.height / 2, 1)) else {
            throw PolyMetalError.commandExecutionFailed("No memory for sunbeams.")
        }
        let way = SIMD3(sun.directionAndRange.x, sun.directionAndRange.y, sun.directionAndRange.z), length = simd_length(way)
        guard length > 1e-6 else { return }
        let light = SIMD3(sun.colorAndIntensity.x, sun.colorAndIntensity.y, sun.colorAndIntensity.z) * sun.colorAndIntensity.w
        var frame = frame, uniforms = Uniforms(sun: SIMD4(light, Float(packet.environment.sunShafts)), toSun: SIMD4(-way / length, frame.backgroundColor.w > 0.5 ? 1 : 0))
        guard let gather = commandBuffer.makeComputeCommandEncoder() else { return }
        gather.label = "MacPoly.Shafts.Gather"
        let grid = MTLSize(width: first.width, height: first.height, depth: 1), group = MTLSize(width: 8, height: 8, depth: 1)
        gather.setComputePipelineState(compute.gather)
        gather.setBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        gather.setBytes(&uniforms, length: MemoryLayout<Uniforms>.stride, index: 1)
        gather.setTexture(depth, index: 0)
        gather.setTexture(first, index: 1)
        gather.setTexture(shadowMap.asShadows(layered: true), index: 2)
        catalog.clearShadows.bind(frame.shadowUse.z > 0.5, to: gather)
        gather.setSamplerState(catalog.shadowCompareSampler, index: 0)
        gather.dispatchThreads(grid, threadsPerThreadgroup: group)
        // Steps of one encoder run in order, so this reads what the first one wrote.
        gather.setComputePipelineState(compute.soft)
        gather.setTexture(first, index: 0)
        gather.setTexture(second, index: 1)
        gather.dispatchThreads(grid, threadsPerThreadgroup: group)
        gather.endEncoding()

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "MacPoly.Shafts.Lay"
        encoder.setRenderPipelineState(lay)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 0)
        encoder.setFragmentTexture(depth, index: 0)
        encoder.setFragmentTexture(second, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// The two small pictures of one renderer, kept while its size stays the same.
    final class Targets: @unchecked Sendable {
        private let lock = NSLock()
        private var kept: (any MTLTexture, any MTLTexture)?

        func pair(device: any MTLDevice, width: Int, height: Int) -> (any MTLTexture, any MTLTexture)? {
            lock.lock()
            defer { lock.unlock() }
            if let kept, kept.0.width == width, kept.0.height == height { return kept }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
            descriptor.usage = [.shaderRead, .shaderWrite]
            descriptor.storageMode = .private
            guard let a = device.makeTexture(descriptor: descriptor), let b = device.makeTexture(descriptor: descriptor) else { return nil }
            (a.label, b.label) = ("MacPoly.Shafts.A", "MacPoly.Shafts.B")
            kept = (a, b)
            return kept
        }
    }
}

extension SceneRenderEncoder {
    /// Sunbeams over a finished scene pass, before corners and glow.
    func encodeSunShafts(commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform],
                         shadowMap: (any MTLTexture)?, color: any MTLTexture, depth: any MTLTexture) {
        do {
            try pipelines.lightShafts.draw(commandBuffer: commandBuffer, packet: packet, frame: frame, lights: lights, shadowMap: shadowMap,
                                           color: color, depth: depth, pipelines: pipelines, targets: shaftTargets)
        } catch { cache.recordFailure("Sunbeams cannot be drawn: \(error.localizedDescription)") }
    }
}
