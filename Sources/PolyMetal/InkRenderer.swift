import Metal
import PolyCore
import PolyEvaluation
import simd

/// The pipelines of the ink lines, made the first time a scene has some.
final class InkPipelines: @unchecked Sendable {
    struct Made {
        let guide: any MTLRenderPipelineState
        let edges: any MTLComputePipelineState
        let lines: any MTLComputePipelineState
    }

    private let library: any MTLLibrary
    private let lock = NSLock()
    private var made: Made?

    init(library: any MTLLibrary) { self.library = library }

    func pipelines() throws -> Made {
        lock.lock()
        defer { lock.unlock() }
        if let made { return made }
        func function(_ name: String) throws -> any MTLFunction {
            guard let found = library.makeFunction(name: name) else { throw PolyMetalError.shaderFunctionNotFound(name) }
            return found
        }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.Ink.Guide"
        descriptor.vertexFunction = try function("ink_guide_vertex")
        descriptor.fragmentFunction = try function("ink_guide_fragment")
        descriptor.colorAttachments[0].pixelFormat = .rgba32Uint
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let ready = Made(guide: try library.device.makeRenderPipelineState(descriptor: descriptor),
                         edges: try library.device.makeComputePipelineState(function: function("ink_edges_kernel")),
                         lines: try library.device.makeComputePipelineState(function: function("ink_lines_kernel")))
        made = ready
        return ready
    }
}

/// Same layout as `InkUniforms` in the shaders.
struct InkUniforms {
    var view: SIMD4<Float>
    var more: SIMD4<Float>
    var size: SIMD4<UInt32>

    /// A line of weight 1 is this wide in a picture 1,080 pixels high.
    static let width: Float = 2.4

    init(camera: EvaluatedCamera, width: Int, height: Int, scale: Int, heaviest: Double) {
        let p = camera.projMatrix.columns
        view = SIMD4(Float(p.0.x), Float(p.1.y), Float(p.2.x), Float(p.2.y))
        let unit = Self.width / 2 * Float(height) / 1080
        more = SIMD4(Float(p.3.x), Float(p.3.y), abs(p.2.w) > 0.5 ? 1 : 0, unit)
        let reach = min(Int((unit * Float(heaviest) * 1.18).rounded(.up)) + scale, 24)
        size = SIMD4(UInt32(width), UInt32(height), UInt32(scale), UInt32(reach))
    }
}

/// Draws the ink lines of anime materials over a finished picture, before it gets its brightness and colors for the screen.
/// The working view keeps one of these, so its textures last from frame to frame.
final class InkRenderer {
    private var guide: (any MTLTexture)?
    private var depth: (any MTLTexture)?
    private var edges: (any MTLTexture)?
    private var target: (any MTLTexture)?

    /// The picture with lines, or the same one when nothing in the scene has any.
    func draw(over source: any MTLTexture, packet: RenderPacket, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer,
              forRender: Bool, table: ViewportDrawTable? = nil) throws -> any MTLTexture {
        guard let maps = encoder.cache.maps(packet), maps.hasInk, let tiles = maps.tileTable else {
            (guide, depth, edges, target) = (nil, nil, nil, nil)
            return source
        }
        // Twice the detail gives smooth lines. Large pictures are fine enough without it.
        let scale = max(source.width, source.height) <= (forRender ? 8192 : 1600) ? 2 : 1
        let width = source.width * scale, height = source.height * scale
        let device = encoder.cache.device
        func texture(_ old: (any MTLTexture)?, _ format: MTLPixelFormat, _ width: Int, _ height: Int, _ usage: MTLTextureUsage, _ name: String) throws -> any MTLTexture {
            if let old, old.width == width, old.height == height, old.pixelFormat == format { return old }
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
            descriptor.usage = usage
            // The tracer reads its linear picture back for color management.
            descriptor.storageMode = name == "Target" ? source.storageMode : .private
            guard let made = device.makeTexture(descriptor: descriptor) else { throw PolyMetalError.textureAllocationFailed(width: width, height: height) }
            made.label = "MacPoly.Ink.\(name)"
            return made
        }
        let guide = try texture(guide, .rgba32Uint, width, height, [.renderTarget, .shaderRead], "Guide")
        let depth = try texture(depth, .depth32Float, width, height, .renderTarget, "Depth")
        let edges = try texture(edges, .rg32Uint, width, height, [.shaderRead, .shaderWrite], "Edges")
        let target = try texture(target, source.pixelFormat, source.width, source.height, [.shaderRead, .shaderWrite], "Target")
        (self.guide, self.depth, self.edges, self.target) = (guide, depth, edges, target)

        let pipelines = try encoder.pipelines.ink.pipelines()
        guard encoder.encodeInkGuide(commandBuffer: commandBuffer, packet: packet, pipeline: pipelines.guide, guide: guide, depth: depth,
                                     forRender: forRender, viewportTable: table),
              let compute = commandBuffer.makeComputeCommandEncoder() else { return source }
        let heaviest = packet.materials.values.lazy.compactMap { $0.anime?.line }.max() ?? 1
        var uniforms = InkUniforms(camera: packet.activeCamera, width: width, height: height, scale: scale, heaviest: heaviest)
        compute.label = "MacPoly.Ink"
        compute.setBytes(&uniforms, length: MemoryLayout<InkUniforms>.stride, index: 0)
        compute.setBuffer(tiles, offset: 0, index: 1)
        compute.setTexture(guide, index: 0)
        compute.setTexture(edges, index: 1)
        let group = MTLSize(width: 8, height: 8, depth: 1)
        compute.setComputePipelineState(pipelines.edges)
        compute.dispatchThreads(MTLSize(width: width, height: height, depth: 1), threadsPerThreadgroup: group)
        compute.setTexture(source, index: 2)
        compute.setTexture(target, index: 3)
        compute.setComputePipelineState(pipelines.lines)
        compute.dispatchThreads(MTLSize(width: source.width, height: source.height, depth: 1), threadsPerThreadgroup: group)
        compute.endEncoding()
        return target
    }
}
