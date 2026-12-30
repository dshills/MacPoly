import Metal
import PolyCore
import PolyEvaluation
import simd

/// The pipelines of the ink lines, made the first time a scene has some.
final class InkPipelines: @unchecked Sendable {
    struct Made {
        let guide: any MTLRenderPipelineState
        /// The same for the lines along marked edges.
        let marks: any MTLRenderPipelineState
        let edges: any MTLComputePipelineState
        let lines: any MTLComputePipelineState
        /// Contact shading that leaves drawn surfaces alone.
        let shading: any MTLComputePipelineState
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
        descriptor.fragmentFunction = try library.makeFunction(name: "ink_guide_fragment", constantValues: MTLFunctionConstantValues())
        descriptor.colorAttachments[0].pixelFormat = .rgba32Uint
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let guide = try library.device.makeRenderPipelineState(descriptor: descriptor)
        let marked = MTLFunctionConstantValues()
        var mark = true
        marked.setConstantValue(&mark, type: .bool, index: 7)
        descriptor.label = "MacPoly.Ink.Marks"
        descriptor.fragmentFunction = try library.makeFunction(name: "ink_guide_fragment", constantValues: marked)
        let drawn = MTLFunctionConstantValues()
        var yes = true
        drawn.setConstantValue(&yes, type: .bool, index: 9)
        var no = false
        for index in [1, 10] { drawn.setConstantValue(&no, type: .bool, index: index) }
        let ready = Made(guide: guide, marks: try library.device.makeRenderPipelineState(descriptor: descriptor),
                         edges: try library.device.makeComputePipelineState(function: function("ink_edges_kernel")),
                         lines: try library.device.makeComputePipelineState(function: function("ink_lines_kernel")),
                         shading: try library.device.makeComputePipelineState(function: library.makeFunction(name: "post_ssao_kernel", constantValues: drawn)))
        made = ready
        return ready
    }
}

/// Same layout as `InkUniforms` in the shaders.
struct InkUniforms {
    var view: SIMD4<Float>
    var more: SIMD4<Float>
    var size: SIMD4<UInt32>
    var paper: SIMD4<Float>
    var up: SIMD4<Float>
    var fog: SIMD4<Float>
    var fogHeight: SIMD4<Float>
    var film: SIMD4<Float>

    /// A line of weight 1 is this wide in a picture 1,080 pixels high.
    static let width: Float = 1.9
    /// How many pixels around it a line can cover at most.
    static let reach = 24
}

/// The part of a picture that is drawn at once. Very large final pictures are made in tiles.
struct InkPart {
    var left = 0, top = 0
    var width: Int, height: Int
    var fullWidth: Int, fullHeight: Int

    init(_ texture: any MTLTexture) {
        (width, height) = (texture.width, texture.height)
        (fullWidth, fullHeight) = (width, height)
    }

    init(left: Int, top: Int, width: Int, height: Int, fullWidth: Int, fullHeight: Int) {
        (self.left, self.top, self.width, self.height, self.fullWidth, self.fullHeight) = (left, top, width, height, fullWidth, fullHeight)
    }

    /// Guide pixels per picture pixel. Twice the detail gives smooth lines. Large pictures are fine enough without it.
    func scale(forRender: Bool) -> Int { max(fullWidth, fullHeight) <= (forRender ? 4096 : 1600) ? 2 : 1 }

    /// Brings this part of the picture to the whole view.
    var crop: simd_float4x4 {
        let x = Float(fullWidth) / Float(width), y = Float(fullHeight) / Float(height)
        return simd_float4x4(rows: [SIMD4(x, 0, 0, x - 1 - 2 * Float(left) / Float(width)),
                                    SIMD4(0, y, 0, 1 - y + 2 * Float(top) / Float(height)), SIMD4(0, 0, 1, 0), SIMD4(0, 0, 0, 1)])
    }
}

/// Draws the ink lines of anime materials over a finished picture, before it gets its brightness and colors for the screen.
/// The working view keeps one of these, so its textures last from frame to frame.
final class InkRenderer {
    private var guide: (any MTLTexture)?
    private var depth: (any MTLTexture)?
    private var edges: (any MTLTexture)?
    private var target: (any MTLTexture)?
    // Guide offsets address this exact buffer. Another scene can evict its maps before draw.
    private var guideTiles: (any MTLBuffer)?

    static func bytesPerPixel(scale: Int) -> Int { scale * scale * 28 + 16 }

    /// Rows above and below that a part of a picture needs, so that its lines and the soft shade between shapes fit the next part.
    static func reach(packet: RenderPacket, scale: Int) -> Int {
        InkUniforms.reach + 2 + (packet.materials.values.contains { ($0.anime?.contact ?? 0) > 0 } ? 160 / scale : 0)
    }

    private func texture(_ old: (any MTLTexture)?, _ device: any MTLDevice, _ format: MTLPixelFormat, _ width: Int, _ height: Int,
                         _ usage: MTLTextureUsage, storage: MTLStorageMode = .private, _ name: String) throws -> any MTLTexture {
        if let old, old.width == width, old.height == height, old.pixelFormat == format { return old }
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: width, height: height, mipmapped: false)
        descriptor.usage = usage
        descriptor.storageMode = storage
        guard let made = device.makeTexture(descriptor: descriptor) else { throw PolyMetalError.textureAllocationFailed(width: width, height: height) }
        made.label = "MacPoly.Ink.\(name)"
        return made
    }

    /// Distance, normal, object and look of each pixel, or nil when nothing in the scene is drawn.
    /// Contact shading reads it too, to leave drawn surfaces alone.
    func prepare(_ part: InkPart, packet: RenderPacket, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer,
                 forRender: Bool, table: ViewportDrawTable? = nil) throws -> (any MTLTexture)? {
        guideTiles = nil
        guard let maps = encoder.cache.maps(packet), maps.hasInk, let tiles = maps.tileTable else {
            (guide, depth, edges, target) = (nil, nil, nil, nil)
            return nil
        }
        let scale = part.scale(forRender: forRender), device = encoder.cache.device
        let guide = try texture(guide, device, .rgba32Uint, part.width * scale, part.height * scale, [.renderTarget, .shaderRead], "Guide")
        let depth = try texture(depth, device, .depth32Float, part.width * scale, part.height * scale, .renderTarget, "Depth")
        (self.guide, self.depth) = (guide, depth)
        let pipelines = try encoder.pipelines.ink.pipelines()
        guard encoder.encodeInkGuide(commandBuffer: commandBuffer, packet: packet, maps: maps,
                                     pipeline: pipelines.guide, marks: pipelines.marks, guide: guide, depth: depth,
                                     crop: part.crop, forRender: forRender, viewportTable: table) else { return nil }
        guideTiles = tiles
        return guide
    }

    /// The picture with lines, or the same one when `prepare` found nothing to draw.
    func draw(over source: any MTLTexture, part: InkPart, packet: RenderPacket, encoder: SceneRenderEncoder,
              commandBuffer: any MTLCommandBuffer, forRender: Bool) throws -> any MTLTexture {
        guard let guide, let tiles = guideTiles else { return source }
        let device = encoder.cache.device, scale = part.scale(forRender: forRender)
        let edges = try texture(edges, device, .rg32Uint, guide.width, guide.height, [.shaderRead, .shaderWrite], "Edges")
        // The tracer reads its linear picture back for color management.
        let target = try texture(target, device, source.pixelFormat, source.width, source.height, [.shaderRead, .shaderWrite],
                                 storage: source.storageMode, "Target")
        (self.edges, self.target) = (edges, target)
        let pipelines = try encoder.pipelines.ink.pipelines()
        guard let compute = commandBuffer.makeComputeCommandEncoder() else { return source }
        let heaviest = Float(packet.materials.values.lazy.compactMap { $0.anime?.line }.max() ?? 1)
        let p = (part.crop * packet.activeCamera.projMatrixFloat).columns
        // Small pictures get slightly stronger lines, so that a thumbnail still shows them.
        let unit = max(InkUniforms.width / 2 * Float(part.fullHeight) / 1080, 0.55)
        func radius(_ weight: Float) -> Int {
            min(Int((unit * weight * 1.18).rounded(.up)) + 1, InkUniforms.reach) * scale
        }
        // A material's outline can widen the edge search, never the contact shading on other surfaces.
        let reach = radius(heaviest)
        let contactRadius = radius(1) & ~1
        let air = SceneRenderEncoder.air(packet), view = packet.activeCamera.cameraRelativeViewMatrix
        var uniforms = InkUniforms(view: SIMD4(p.0.x, p.1.y, p.2.x, p.2.y), more: SIMD4(p.3.x, p.3.y, abs(p.2.w) > 0.5 ? 1 : 0, unit * Float(scale)),
                                   size: SIMD4(UInt32(guide.width), UInt32(guide.height), UInt32(scale), UInt32(reach)),
                                   paper: SIMD4(Float(part.left), Float(part.top), 560 / Float(part.fullHeight), Float(contactRadius)),
                                   up: SIMD4(view.columns.1.x, view.columns.1.y, view.columns.1.z, 0), fog: air.color, fogHeight: air.height,
                                   // A view of its own replaces the film curve, so nothing has to be undone there.
                                   film: SIMD4(Float(exp2(packet.environment.exposureStops)),
                                               packet.filmColor == nil ? Float(packet.environment.postProcess.toneMapper.shaderCode) : -1, 0, 0))
        compute.label = "MacPoly.Ink"
        compute.setBytes(&uniforms, length: MemoryLayout<InkUniforms>.stride, index: 0)
        compute.setBuffer(tiles, offset: 0, index: 1)
        compute.setTexture(guide, index: 0)
        compute.setTexture(edges, index: 1)
        let group = MTLSize(width: 8, height: 8, depth: 1)
        compute.setComputePipelineState(pipelines.edges)
        compute.dispatchThreads(MTLSize(width: guide.width, height: guide.height, depth: 1), threadsPerThreadgroup: group)
        compute.setTexture(source, index: 2)
        compute.setTexture(target, index: 3)
        compute.setComputePipelineState(pipelines.lines)
        compute.dispatchThreads(MTLSize(width: source.width, height: source.height, depth: 1), threadsPerThreadgroup: group)
        compute.endEncoding()
        return target
    }
}
