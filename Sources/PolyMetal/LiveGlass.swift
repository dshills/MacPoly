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
    /// Objects are drawn from the back in at most this many rounds, each with a new copy, so that near glass shows the glass behind it.
    static let steps = 3
    /// The most rounds when clear objects stand inside each other, like a tube in the perfume of a bottle.
    static let nestedSteps = 6
    /// Finding out which of two objects lies behind the other takes a search index for each mesh. Above this it goes by their centers.
    private static let mostTriangles = 400_000

    /// Objects that are drawn at once, and the part of the picture they cover, from -1 to 1.
    struct Round {
        var instances: [RenderInstance] = []
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
    }

    private struct Seen {
        let instance: RenderInstance
        var low = SIMD2<Float>(repeating: .infinity), high = SIMD2<Float>(repeating: -.infinity)
        /// Where it starts and ends along the view.
        var near = Double.infinity, far = -Double.infinity
        let center: Double

        init(_ instance: RenderInstance, packet: RenderPacket) {
            self.instance = instance
            let bounds = instance.worldBounds, camera = packet.activeCamera.cameraRelativeViewProjMatrix, forward = packet.activeCamera.forward
            center = simd_dot(bounds.center - packet.cameraPositionWorld, forward)
            var around = false
            for corner in 0..<8 {
                let place = SIMD3(corner & 1 == 0 ? bounds.min.x : bounds.max.x, corner & 2 == 0 ? bounds.min.y : bounds.max.y,
                                  corner & 4 == 0 ? bounds.min.z : bounds.max.z) - packet.cameraPositionWorld
                near = min(near, simd_dot(place, forward))
                far = max(far, simd_dot(place, forward))
                let clip = camera * SIMD4(SIMD3<Float>(place), 1)
                guard clip.w > 1e-4 else { around = true; continue }
                low = simd_min(low, SIMD2(clip.x, clip.y) / clip.w)
                high = simd_max(high, SIMD2(clip.x, clip.y) / clip.w)
            }
            if around { (low, high) = (.init(repeating: -.infinity), .init(repeating: .infinity)) }
        }

        func covers(_ other: Seen) -> Bool { all(low .< other.high) && all(other.low .< high) }
    }

    /// Puts clear objects into rounds from the back to the front. Objects side by side in the picture share one.
    /// Where two overlap in the picture and in depth, a few lines from the camera tell which one is seen through the other:
    /// the honey through its jar, but a drop on the outside of the jar not.
    static func rounds(_ instances: [RenderInstance], packet: RenderPacket) -> [Round] {
        let items = instances.map { Seen($0, packet: packet) }.sorted { $0.center > $1.center }
        guard items.count > 1 else { return items.map { Round(instances: [$0.instance], low: $0.low, high: $0.high) } }
        // The objects that must be drawn before each one.
        var before = [[Int]](repeating: [], count: items.count), nested = false
        for b in items.indices {
            for a in 0..<b where items[a].covers(items[b]) {
                // `a` has the farther center.
                var isBehind = true
                if items[a].near < items[b].far {
                    let through = hidden(items[a].instance, by: items[b].instance, packet: packet), back = hidden(items[b].instance, by: items[a].instance, packet: packet)
                    if through > 0 || back > 0 { nested = true }
                    isBehind = through >= back
                }
                if isBehind { before[b].append(a) } else { before[a].append(b) }
            }
        }
        var step = [Int?](repeating: nil, count: items.count), order: [Int] = [], open = Set<Int>()
        func place(_ i: Int) {
            guard step[i] == nil, open.insert(i).inserted else { return }
            for other in before[i] { place(other) }
            // Three objects can each lie behind the next in a circle. The one that was reached first then comes last.
            step[i] = (before[i].compactMap { step[$0] }.max() ?? -1) + 1
            order.append(i)
        }
        for i in items.indices { place(i) }
        let count = (step.compactMap { $0 }.max() ?? 0) + 1, most = nested ? nestedSteps : steps
        var rounds = [Round](repeating: Round(), count: min(count, most))
        for i in order {
            // Too many: what stands inside something keeps its own round, and the things farthest away share one.
            let n = nested ? max(0, step[i]! - max(0, count - most)) : min(step[i]!, most - 1)
            rounds[n].instances.append(items[i].instance)
            rounds[n].low = simd_min(rounds[n].low, items[i].low)
            rounds[n].high = simd_max(rounds[n].high, items[i].high)
        }
        return rounds
    }

    /// The part of an object that the camera sees through another one, from 0 to 1.
    private static func hidden(_ instance: RenderInstance, by cover: RenderInstance, packet: RenderPacket) -> Double {
        guard let mesh = packet.meshes[instance.contentKey], let front = packet.meshes[cover.contentKey], front.triangleCount <= mostTriangles,
              mesh.displayMesh.vertexCount > 0 else { return 0 }
        let inverse = cover.worldMatrix.inverse
        guard inverse.isFinite else { return 0 }
        let eye = packet.cameraPositionWorld, forward = packet.activeCamera.forward, flat = packet.activeCamera.orthoWidth != nil
        let count = mesh.displayMesh.vertexCount, lines = min(count, 24)
        var behind = 0
        for i in 0..<lines {
            let point = mesh.displayMesh.vertices[(2 * i + 1) * count / (2 * lines)].position
            let place = instance.worldMatrix.transformPoint(SIMD3(Double(point.x), Double(point.y), Double(point.z)))
            let from = flat ? place - forward * (simd_dot(place - eye, forward)) : eye
            // Distances stay comparable in the space of the cover when the line is measured there.
            let start = inverse.transformPoint(from), end = inverse.transformPoint(place), way = simd_length(end - start)
            guard way > 1e-9, let hit = front.meshHandle.raycast(origin: start, direction: (end - start) / way) else { continue }
            if hit.distance < way * (1 - 1e-4) { behind += 1 }
        }
        return Double(behind) / Double(lines)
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

        init?(_ kind: LiveGlass, like target: any MTLTexture, stage: Bool, colors: Bool) {
            guard let surface = try? kind.surface(stage: stage, colors: false), let plain = try? kind.surface(stage: stage, colors: false, plain: true), let exit = try? kind.exit(),
                  let pictures = kind.pictures(like: target) else { return nil }
            self.kind = kind
            self.surface = surface
            self.plain = plain
            self.exit = exit
            self.pictures = pictures
            painted = colors ? try? kind.surface(stage: stage, colors: true) : nil
        }
    }

    private struct Kind: Hashable { let stage, colors, plain: Bool }
    private let library: any MTLLibrary
    private let lock = NSLock()
    private var surfaces: [Kind: any MTLRenderPipelineState] = [:]
    private var exits: (any MTLRenderPipelineState)?
    private var kept: Pictures?

    init(library: any MTLLibrary) { self.library = library }

    func surface(stage: Bool, colors: Bool, plain: Bool = false) throws -> any MTLRenderPipelineState {
        lock.lock()
        defer { lock.unlock() }
        let kind = Kind(stage: stage, colors: colors, plain: plain)
        if let ready = surfaces[kind] { return ready }
        let constants = MTLFunctionConstantValues()
        var cutout = !plain, stage = stage, colors = colors, plain = plain, clear = true
        constants.setConstantValue(&cutout, type: .bool, index: 0)
        constants.setConstantValue(&stage, type: .bool, index: 1)
        constants.setConstantValue(&colors, type: .bool, index: 2)
        constants.setConstantValue(&plain, type: .bool, index: 4)
        constants.setConstantValue(&clear, type: .bool, index: 6)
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

    /// Copies the picture so far, or only what the last round changed. Returns false when that is not possible, and glass then shows only the sky.
    func copy(_ color: any MTLTexture, _ depth: any MTLTexture, to pictures: Pictures, after last: Round? = nil, blurred: Bool, on commandBuffer: any MTLCommandBuffer) -> Bool {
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
