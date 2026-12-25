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

    static func values(_ mesh: EvaluatedRenderMesh) -> [SIMD4<Float>]? {
        guard let colors = mesh.meshHandle.cornerColors(), colors.count == mesh.displayMesh.vertexCount,
              colors.contains(where: { $0 != .one }) else { return nil }
        return colors
    }
}

/// `plain` is a faster `opaque` for materials that `SurfaceBinding.isPlain` allows.
typealias SurfacePipelines = (opaque: any MTLRenderPipelineState, plain: any MTLRenderPipelineState,
                              cutout: any MTLRenderPipelineState, blended: any MTLRenderPipelineState)

/// The surface shaders compiled with point colors, made the first time a scene has some.
final class PointColorPipelines: @unchecked Sendable {
    private let library: any MTLLibrary
    private let lock = NSLock()
    private var made: [Bool: SurfacePipelines] = [:]

    init(library: any MTLLibrary) { self.library = library }

    func pipelines(stage: Bool) throws -> SurfacePipelines {
        lock.lock()
        defer { lock.unlock() }
        if let ready = made[stage] { return ready }
        func pipeline(cutout: Bool, blended: Bool = false) throws -> PendingPipeline {
            let constants = MTLFunctionConstantValues()
            var cutout = cutout, stage = stage, colors = true
            constants.setConstantValue(&cutout, type: .bool, index: 0)
            constants.setConstantValue(&stage, type: .bool, index: 1)
            constants.setConstantValue(&colors, type: .bool, index: 2)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.PBR.PointColors"
            descriptor.vertexFunction = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: constants)
            descriptor.fragmentFunction = try library.makeFunction(name: "pbr_fragment_instanced", constantValues: constants)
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
        let started = (try pipeline(cutout: false), try pipeline(cutout: true), try pipeline(cutout: true, blended: true))
        let opaque = try started.0.value()
        let ready: SurfacePipelines = (opaque, opaque, try started.1.value(), try started.2.value())
        made[stage] = ready
        return ready
    }
}
