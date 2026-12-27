import Foundation
import Metal
import PolyEvaluation
import simd

/// Matches `ClearScene` in the canvas shader.
struct ClearScene {
    /// x = height of the stage's ground relative to the camera, y = 1 when there is one,
    /// z = 1 when glass may show the background that is already drawn, w = 1 when the copy has smaller pictures for blur.
    var ground = SIMD4<Float>.zero
}

/// What a scene pass draws one after the other.
enum SurfacePart { case solid, clear, blended }

/// Lets the live view look through glass and water. Solid surfaces are drawn first. Glass then bends the view where it enters
/// and where it leaves an object, and looks up what lies there in a copy of the picture so far.
/// Scenes without clear materials never compile or copy anything.
final class LiveGlass: @unchecked Sendable {
    struct Pictures {
        /// The picture so far, with smaller copies for frosted glass, and its depth.
        let color, depth: any MTLTexture
        /// Where a straight line leaves the glass: the direction the surface faces there, and its depth.
        let exitNormal, exitDepth: any MTLTexture
    }

    /// Everything one picture needs. Nil when a shader or a texture could not be made, and glass is then drawn with the solid surfaces.
    struct Pass {
        let kind: LiveGlass
        let pictures: Pictures
        /// `plain` is a faster `surface` for materials that `SurfaceBinding.isPlain` allows.
        let surface, plain, exit: any MTLRenderPipelineState
        let painted: (any MTLRenderPipelineState)?

        init?(_ kind: LiveGlass, like target: any MTLTexture, stage: Bool, colors: Bool, soft: Bool = false, varied: Bool = false, rippled: Bool = false, mirrors: Bool = false, softSun: Bool = false, lamps: Bool = false) {
            guard let compiled = try? kind.preparePass(stage: stage, colors: colors, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps),
                  let pictures = kind.pictures(like: target) else { return nil }
            self.kind = kind
            self.surface = compiled.surface
            self.plain = compiled.plain
            self.exit = compiled.exit
            self.pictures = pictures
            self.painted = compiled.painted
        }
    }

    private struct Kind: Hashable { let stage, colors, plain, soft, varied, rippled, mirrors, softSun, lamps: Bool }
    private let library: any MTLLibrary
    private let lock = NSLock()
    private var surfaces: [Kind: any MTLRenderPipelineState] = [:]
    private var exits: (any MTLRenderPipelineState)?
    private var kept: Pictures?
    let mirrorDepth = MirrorDepth()
    let mirrorSearch = MirrorSearch()

    init(library: any MTLLibrary) { self.library = library }

    private func surfaceDescriptor(stage: Bool, colors: Bool, plain: Bool, soft: Bool, varied: Bool, rippled: Bool, mirrors: Bool, softSun: Bool, lamps: Bool) throws -> MTLRenderPipelineDescriptor {
        let constants = MTLFunctionConstantValues()
        var cutout = !plain, stage = stage, colors = colors, plain = plain, clear = true, soft = soft, varied = varied, rippled = rippled, mirrors = mirrors, softSun = softSun, lamps = lamps
        constants.setConstantValue(&cutout, type: .bool, index: 0)
        constants.setConstantValue(&stage, type: .bool, index: 1)
        constants.setConstantValue(&colors, type: .bool, index: 2)
        constants.setConstantValue(&plain, type: .bool, index: 4)
        constants.setConstantValue(&mirrors, type: .bool, index: 5)
        constants.setConstantValue(&clear, type: .bool, index: 6)
        constants.setConstantValue(&varied, type: .bool, index: 11)
        constants.setConstantValue(&soft, type: .bool, index: 14)
        constants.setConstantValue(&lamps, type: .bool, index: 15)
        constants.setConstantValue(&softSun, type: .bool, index: 16)
        constants.setConstantValue(&rippled, type: .bool, index: 12)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.PBR.Clear"
        descriptor.vertexFunction = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
        descriptor.fragmentFunction = try library.makeFunction(name: "pbr_fragment_instanced", constantValues: constants)
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        descriptor.depthAttachmentPixelFormat = .depth32Float
        return descriptor
    }

    private func exitDescriptor() throws -> MTLRenderPipelineDescriptor {
        let constants = MTLFunctionConstantValues()
        var colors = false
        constants.setConstantValue(&colors, type: .bool, index: 2)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.GlassExit"
        descriptor.vertexFunction = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
        descriptor.fragmentFunction = try library.makeFunction(name: "glass_exit_fragment", constantValues: constants)
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        descriptor.depthAttachmentPixelFormat = .depth32Float
        return descriptor
    }

    /// Starts all uncached clear-surface pipelines concurrently via PendingPipeline.
    func preparePass(stage: Bool, colors: Bool, soft: Bool, varied: Bool, rippled: Bool, mirrors: Bool, softSun: Bool, lamps: Bool) throws -> (surface: any MTLRenderPipelineState, plain: any MTLRenderPipelineState, exit: any MTLRenderPipelineState, painted: (any MTLRenderPipelineState)?) {
        let kSurface = Kind(stage: stage, colors: false, plain: false, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)
        let kPlain = Kind(stage: stage, colors: false, plain: true, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)
        let kPainted = Kind(stage: stage, colors: true, plain: false, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)

        let cached = lock.withLock {
            (surfaces[kSurface], surfaces[kPlain], exits, colors ? surfaces[kPainted] : nil)
        }
        let pSurface: PendingPipeline? = cached.0 == nil ? PendingPipeline(library.device, try surfaceDescriptor(stage: stage, colors: false, plain: false, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)) : nil
        let pPlain: PendingPipeline? = cached.1 == nil ? PendingPipeline(library.device, try surfaceDescriptor(stage: stage, colors: false, plain: true, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)) : nil
        let pExit: PendingPipeline? = cached.2 == nil ? PendingPipeline(library.device, try exitDescriptor()) : nil
        let pPainted: PendingPipeline? = (colors && cached.3 == nil) ? PendingPipeline(library.device, try surfaceDescriptor(stage: stage, colors: true, plain: false, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)) : nil

        let rSurface = try cached.0 ?? pSurface!.value()
        let rPlain = try cached.1 ?? pPlain!.value()
        let rExit = try cached.2 ?? pExit!.value()
        let rPainted = colors ? (try? cached.3 ?? pPainted?.value()) : nil

        lock.withLock {
            if surfaces[kSurface] == nil { surfaces[kSurface] = rSurface }
            if surfaces[kPlain] == nil { surfaces[kPlain] = rPlain }
            if exits == nil { exits = rExit }
            if let rPainted, surfaces[kPainted] == nil { surfaces[kPainted] = rPainted }
        }
        return (rSurface, rPlain, rExit, rPainted)
    }

    func surface(stage: Bool, colors: Bool, plain: Bool = false, soft: Bool = false, varied: Bool = false, rippled: Bool = false, mirrors: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> any MTLRenderPipelineState {
        let kind = Kind(stage: stage, colors: colors, plain: plain, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)
        if let ready = lock.withLock({ surfaces[kind] }) { return ready }
        let descriptor = try surfaceDescriptor(stage: stage, colors: colors, plain: plain, soft: soft, varied: varied, rippled: rippled, mirrors: mirrors, softSun: softSun, lamps: lamps)
        let made = try library.device.makeRenderPipelineState(descriptor: descriptor)
        lock.withLock { surfaces[kind] = made }
        return made
    }

    func exit() throws -> any MTLRenderPipelineState {
        if let ready = lock.withLock({ exits }) { return ready }
        let made = try library.device.makeRenderPipelineState(descriptor: try exitDescriptor())
        lock.withLock { if exits == nil { exits = made } }
        return made
    }

    /// Kept for the next frame while the size stays the same.
    func pictures(like target: any MTLTexture) -> Pictures? {
        lock.lock()
        defer { lock.unlock() }
        if let kept, kept.color.width == target.width, kept.color.height == target.height { return kept }
        kept = nil
        func texture(_ format: MTLPixelFormat, _ label: String, mipmapped: Bool = false, _ usage: MTLTextureUsage) -> (any MTLTexture)? {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: target.width, height: target.height, mipmapped: mipmapped)
            descriptor.storageMode = .private
            descriptor.usage = usage
            let made = target.device.makeTexture(descriptor: descriptor)
            made?.label = label
            return made
        }
        guard let color = texture(.rgba16Float, "MacPoly.BehindGlass", mipmapped: true, [.shaderRead, .renderTarget]),
              let depth = texture(.depth32Float, "MacPoly.BehindGlass.Depth", [.shaderRead, .renderTarget]),
              let normal = texture(.rgba16Float, "MacPoly.GlassExit", [.shaderRead, .renderTarget]),
              let exitDepth = texture(.depth32Float, "MacPoly.GlassExit.Depth", [.shaderRead, .renderTarget]) else { return nil }
        let made = Pictures(color: color, depth: depth, exitNormal: normal, exitDepth: exitDepth)
        kept = made
        return made
    }

    /// Copies the picture so far, or only what the last round changed. Returns false when that is not possible, and glass then shows only the sky.
    func copy(_ color: any MTLTexture, _ depth: any MTLTexture, to pictures: Pictures, after last: ClearOrder.Round? = nil, blurred: Bool, on commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return false }
        blit.label = "MacPoly.BehindGlass"
        var origin = MTLOrigin(), size = MTLSize(width: color.width, height: color.height, depth: 1)
        if let last {
            let whole = SIMD2(Float(color.width), Float(color.height))
            func pixels(_ place: SIMD2<Float>) -> SIMD2<Float> { simd_clamp(place * 0.5 + 0.5, .zero, .one) * whole }
            let a = pixels(SIMD2(last.low.x, -last.high.y)), b = pixels(SIMD2(last.high.x, -last.low.y))
            let low = simd_max(a.rounded(.down) - 2, .zero), high = simd_min(b.rounded(.up) + 2, whole)
            if all(low .< high) {
                origin = MTLOrigin(x: Int(low.x), y: Int(low.y), z: 0)
                size = MTLSize(width: Int(high.x - low.x), height: Int(high.y - low.y), depth: 1)
            }
        }
        for (from, to) in [(color, pictures.color), (depth, pictures.depth)] {
            blit.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: origin, sourceSize: size,
                      to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: origin)
        }
        if blurred, pictures.color.mipmapLevelCount > 1 { blit.generateMipmaps(for: pictures.color) }
        blit.endEncoding()
        return true
    }

    func bind(_ pictures: Pictures, scene: ClearScene, to encoder: any MTLRenderCommandEncoder) {
        var scene = scene
        encoder.setFragmentBytes(&scene, length: MemoryLayout<ClearScene>.stride, index: 18)
        encoder.setFragmentTexture(pictures.color, index: ShaderTextureIndex.behindGlass)
        encoder.setFragmentTexture(pictures.depth, index: ShaderTextureIndex.behindGlassDepth)
        encoder.setFragmentTexture(pictures.exitNormal, index: ShaderTextureIndex.glassExit)
        encoder.setFragmentTexture(pictures.exitDepth, index: ShaderTextureIndex.glassExitDepth)
    }
}
