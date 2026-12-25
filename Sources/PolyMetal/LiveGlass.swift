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
    /// Objects are drawn from the back in at most this many steps, each with a new copy, so that near glass shows the glass behind it.
    static let steps = 3

    /// The step of each object, given from the back to the front. Objects side by side in the picture share one.
    static func order(_ instances: [RenderInstance], packet: RenderPacket) -> [Int] {
        let camera = packet.activeCamera.cameraRelativeViewProjMatrix
        var seen: [(low: SIMD2<Float>, high: SIMD2<Float>, step: Int)] = []
        for instance in instances {
            let bounds = instance.worldBounds
            var low = SIMD2<Float>(repeating: .infinity), high = -low
            for corner in 0..<8 {
                let place = SIMD3(corner & 1 == 0 ? bounds.min.x : bounds.max.x, corner & 2 == 0 ? bounds.min.y : bounds.max.y,
                                  corner & 4 == 0 ? bounds.min.z : bounds.max.z) - packet.cameraPositionWorld
                let clip = camera * SIMD4(SIMD3<Float>(place), 1)
                guard clip.w > 1e-4 else { (low, high) = (.init(repeating: -.infinity), .init(repeating: .infinity)); break }
                low = simd_min(low, SIMD2(clip.x, clip.y) / clip.w)
                high = simd_max(high, SIMD2(clip.x, clip.y) / clip.w)
            }
            var step = 0
            for other in seen where other.step >= step && all(other.low .< high) && all(low .< other.high) { step = other.step + 1 }
            seen.append((low, high, min(step, steps - 1)))
        }
        return seen.map(\.step)
    }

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

        init?(_ kind: LiveGlass, like target: any MTLTexture, stage: Bool, colors: Bool, softSun: Bool = false, lamps: Bool = false) {
            guard let surface = try? kind.surface(stage: stage, colors: false, softSun: softSun, lamps: lamps), let plain = try? kind.surface(stage: stage, colors: false, plain: true, softSun: softSun, lamps: lamps), let exit = try? kind.exit(),
                  let pictures = kind.pictures(like: target) else { return nil }
            self.kind = kind
            self.surface = surface
            self.plain = plain
            self.exit = exit
            self.pictures = pictures
            painted = colors ? try? kind.surface(stage: stage, colors: true, softSun: softSun, lamps: lamps) : nil
        }
    }

    private struct Kind: Hashable { let stage, colors, plain, softSun, lamps: Bool }
    private let library: any MTLLibrary
    private let lock = NSLock()
    private var surfaces: [Kind: any MTLRenderPipelineState] = [:]
    private var exits: (any MTLRenderPipelineState)?
    private var kept: Pictures?

    init(library: any MTLLibrary) { self.library = library }

    func surface(stage: Bool, colors: Bool, plain: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> any MTLRenderPipelineState {
        lock.lock()
        defer { lock.unlock() }
        let kind = Kind(stage: stage, colors: colors, plain: plain, softSun: softSun, lamps: lamps)
        if let ready = surfaces[kind] { return ready }
        let constants = MTLFunctionConstantValues()
        var cutout = !plain, stage = stage, colors = colors, plain = plain, clear = true, softSun = softSun, lamps = lamps
        constants.setConstantValue(&cutout, type: .bool, index: 0)
        constants.setConstantValue(&stage, type: .bool, index: 1)
        constants.setConstantValue(&colors, type: .bool, index: 2)
        constants.setConstantValue(&plain, type: .bool, index: 4)
        constants.setConstantValue(&clear, type: .bool, index: 6)
        constants.setConstantValue(&lamps, type: .bool, index: 13)
        constants.setConstantValue(&softSun, type: .bool, index: 14)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.PBR.Clear"
        descriptor.vertexFunction = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
        descriptor.fragmentFunction = try library.makeFunction(name: "pbr_fragment_instanced", constantValues: constants)
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let made = try library.device.makeRenderPipelineState(descriptor: descriptor)
        surfaces[kind] = made
        return made
    }

    func exit() throws -> any MTLRenderPipelineState {
        lock.lock()
        defer { lock.unlock() }
        if let exits { return exits }
        let constants = MTLFunctionConstantValues()
        var colors = false
        constants.setConstantValue(&colors, type: .bool, index: 2)
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.GlassExit"
        descriptor.vertexFunction = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
        descriptor.fragmentFunction = try library.makeFunction(name: "glass_exit_fragment", constantValues: constants)
        descriptor.colorAttachments[0].pixelFormat = .rgba16Float
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let made = try library.device.makeRenderPipelineState(descriptor: descriptor)
        exits = made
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

    /// Copies the picture so far. Returns false when that is not possible, and glass then shows only the sky.
    func copy(_ color: any MTLTexture, _ depth: any MTLTexture, to pictures: Pictures, blurred: Bool, on commandBuffer: any MTLCommandBuffer) -> Bool {
        guard let blit = commandBuffer.makeBlitCommandEncoder() else { return false }
        blit.label = "MacPoly.BehindGlass"
        let size = MTLSize(width: color.width, height: color.height, depth: 1)
        for (from, to) in [(color, pictures.color), (depth, pictures.depth)] {
            blit.copy(from: from, sourceSlice: 0, sourceLevel: 0, sourceOrigin: MTLOrigin(), sourceSize: size,
                      to: to, destinationSlice: 0, destinationLevel: 0, destinationOrigin: MTLOrigin())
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
