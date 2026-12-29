import Metal
import PolyCore
import PolyEvaluation
import simd

/// Colors that a mesh carries on its corners. They multiply the base color, as game engines do with vertex colors.
/// They travel in the same buffer as extra UV maps, two entries for each corner. A mesh without them is drawn by
/// the ordinary shaders, which do not know about colors at all.
enum PointColors {
    /// The layer that also goes into game files. Nil when every corner is plain white.
    static func stream(_ mesh: EvaluatedRenderMesh) -> [SIMD2<Float>]? {
        values(mesh).map(packed)
    }

    /// Baked light on the corners. Only the view that shows what a game shows reads it.
    static func light(_ mesh: EvaluatedRenderMesh) -> [SIMD2<Float>]? {
        guard let light = mesh.meshHandle.pointLight, light.count == mesh.displayMesh.vertexCount else { return nil }
        return packed(light.map { SIMD4($0, 1) })
    }

    private static func packed(_ colors: [SIMD4<Float>]) -> [SIMD2<Float>] {
        var packed = [SIMD2<Float>]()
        packed.reserveCapacity(colors.count * 2)
        for color in colors {
            packed.append(color.lowHalf)
            packed.append(color.highHalf)
        }
        return packed
    }

    /// How heavy ink lines are at each corner.
    static func pens(_ mesh: EvaluatedRenderMesh) -> [SIMD2<Float>]? {
        guard let weights = mesh.meshHandle.lineWeights, weights.count == mesh.displayMesh.vertexCount else { return nil }
        return weights.map { SIMD2($0, 0) }
    }

    static func values(_ mesh: EvaluatedRenderMesh) -> [SIMD4<Float>]? {
        guard let colors = mesh.meshHandle.cornerColors(), colors.count == mesh.displayMesh.vertexCount,
              colors.contains(where: { $0 != .one }) else { return nil }
        return colors
    }
}

/// `plain` is a faster `opaque` for materials that `SurfaceBinding.isPlain` allows.
typealias SurfacePipelines = (opaque: any MTLRenderPipelineState, plain: any MTLRenderPipelineState,
                              cutout: any MTLRenderPipelineState, blended: any MTLRenderPipelineState)

/// Screen reflections only shade solid and alpha-tested surfaces.
typealias SolidSurfacePipelines = (opaque: any MTLRenderPipelineState, plain: any MTLRenderPipelineState,
                                      cutout: any MTLRenderPipelineState)

/// The surface shaders compiled with point colors, the anime look, copies that differ, light under water, wet ground, or several of these, made the first time a scene has some.
final class PointColorPipelines: @unchecked Sendable {
    private let library: any MTLLibrary
    private let lock = NSLock()
    private struct Kind: Hashable { let stage, colors, drawn, soft, varied, rippled, wet, softSun, lamps: Bool }
    private var made: [Kind: SurfacePipelines] = [:]
    private var reflected: [Kind: SolidSurfacePipelines] = [:]

    init(library: any MTLLibrary) { self.library = library }

    func pipelines(stage: Bool, colors: Bool = true, drawn: Bool = false, soft: Bool = false, varied: Bool = false, rippled: Bool = false, wet: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> SurfacePipelines {
        lock.lock()
        defer { lock.unlock() }
        let kind = Kind(stage: stage, colors: colors, drawn: drawn, soft: soft, varied: varied, rippled: rippled, wet: wet, softSun: softSun, lamps: lamps)
        if let ready = made[kind] { return ready }
        let pending = try start(kind, mirrors: false)
        // X-ray uses the very same functions as cutout. Only its attachment blends.
        let blended = pipeline(pending.mask, blended: true)
        let solid = try pending.value()
        let ready: SurfacePipelines = (solid.opaque, solid.plain, solid.cutout, try blended.value())
        made[kind] = ready
        return ready
    }

    func mirrorPipelines(stage: Bool, colors: Bool, soft: Bool = false, varied: Bool = false, rippled: Bool = false,
                         wet: Bool = false, softSun: Bool = false, lamps: Bool = false) throws -> SolidSurfacePipelines {
        lock.lock()
        defer { lock.unlock() }
        let kind = Kind(stage: stage, colors: colors, drawn: false, soft: soft, varied: varied, rippled: rippled,
                        wet: wet, softSun: softSun, lamps: lamps)
        if let ready = reflected[kind] { return ready }
        let ready = try start(kind, mirrors: true).value()
        reflected[kind] = ready
        return ready
    }

    private typealias Functions = (label: String, vertex: any MTLFunction, fragment: any MTLFunction)
    private struct Pending {
        let opaque: PendingPipeline
        let plain: PendingPipeline?
        let cutout: PendingPipeline
        let mask: Functions

        func value() throws -> SolidSurfacePipelines {
            let ready = try opaque.value()
            return (ready, try plain?.value() ?? ready, try cutout.value())
        }
    }

    private func start(_ kind: Kind, mirrors: Bool) throws -> Pending {
        func functions(cutout: Bool, plain: Bool = false) -> () throws -> Functions {
            let constants = MTLFunctionConstantValues()
            var cutout = cutout, stage = kind.stage, colors = kind.colors, drawn = kind.drawn && !plain
            var soft = kind.soft, varied = kind.varied, rippled = kind.rippled, plain = plain
            var wet = kind.wet, mirrors = mirrors, softSun = kind.softSun, lamps = kind.lamps
            constants.setConstantValue(&cutout, type: .bool, index: 0)
            constants.setConstantValue(&stage, type: .bool, index: 1)
            constants.setConstantValue(&colors, type: .bool, index: 2)
            constants.setConstantValue(&plain, type: .bool, index: 4)
            constants.setConstantValue(&mirrors, type: .bool, index: 5)
            constants.setConstantValue(&drawn, type: .bool, index: 8)
            constants.setConstantValue(&varied, type: .bool, index: 11)
            constants.setConstantValue(&soft, type: .bool, index: 14)
            constants.setConstantValue(&lamps, type: .bool, index: 15)
            constants.setConstantValue(&softSun, type: .bool, index: 16)
            constants.setConstantValue(&rippled, type: .bool, index: 12)
            constants.setConstantValue(&wet, type: .bool, index: 13)
            let label = drawn ? "MacPoly.PBR.Anime" : varied && !colors ? "MacPoly.PBR.VariedCopies" : "MacPoly.PBR.PointColors"
            let vertex = PendingFunction(library, "mesh_vertex_instanced", constants)
            let fragment = PendingFunction(library, "pbr_fragment_instanced", constants)
            return { (label, try vertex.value(), try fragment.value()) }
        }
        let base = functions(cutout: false)
        let masked = functions(cutout: true)
        let simple = (kind.soft || kind.rippled || kind.wet || kind.softSun || kind.lamps) && !kind.colors
        let fast = simple ? functions(cutout: false, plain: true) : nil

        let opaque = try pipeline(base())
        let mask = try masked()
        let cutout = pipeline(mask)
        let plain = try fast.map { try pipeline($0()) }
        return Pending(opaque: opaque, plain: plain, cutout: cutout, mask: mask)
    }

    private func pipeline(_ functions: Functions, blended: Bool = false) -> PendingPipeline {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = functions.label
        descriptor.vertexFunction = functions.vertex
        descriptor.fragmentFunction = functions.fragment
        descriptor.depthAttachmentPixelFormat = .depth32Float
        let target = descriptor.colorAttachments[0]!
        target.pixelFormat = .rgba16Float
        if blended {
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.sourceAlphaBlendFactor = .one
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
        }
        return PendingPipeline(library.device, descriptor)
    }
}
