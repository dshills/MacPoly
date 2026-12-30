import Metal

/// Shared by live pipeline creation and the build-time archive generator.
/// Unspecified constants in the ordinary shader must remain unspecified.
enum SurfacePipeline {
    static func meshConstants() -> MTLFunctionConstantValues {
        let values = MTLFunctionConstantValues()
        set(values, 2, false)
        return values
    }

    static func fragmentConstants(stage: Bool, cutout: Bool, plain: Bool) -> MTLFunctionConstantValues {
        let values = meshConstants()
        set(values, 0, cutout)
        set(values, 1, stage)
        set(values, 4, plain)
        return values
    }

    struct Variant: Hashable {
        var stage = false, colors = false, drawn = false, soft = false, varied = false
        var rippled = false, wet = false, softSun = false, lamps = false

        var hasPlain: Bool { (soft || rippled || wet || softSun || lamps) && !colors }

        func constants(cutout: Bool, plain: Bool, mirrors: Bool) -> MTLFunctionConstantValues {
            let values = MTLFunctionConstantValues()
            set(values, 0, cutout)
            set(values, 1, stage)
            set(values, 2, colors)
            set(values, 4, plain)
            set(values, 5, mirrors)
            set(values, 8, drawn && !plain)
            set(values, 11, varied)
            set(values, 12, rippled)
            set(values, 13, wet)
            set(values, 14, soft)
            set(values, 15, lamps)
            set(values, 16, softSun)
            return values
        }
    }

    /// Glass has a different set of defined constants from an opaque variant.
    /// In particular, plain glass skips alpha testing and both paths enable refraction.
    struct Glass: Hashable {
        var stage = false, colors = false, plain = false, soft = false, varied = false
        var rippled = false, mirrors = false, softSun = false, lamps = false

        func descriptor(library: any MTLLibrary, archive: (any MTLBinaryArchive)? = nil) throws -> MTLRenderPipelineDescriptor {
            let flags = MTLFunctionConstantValues()
            set(flags, 0, !plain)
            set(flags, 1, stage)
            set(flags, 2, colors)
            set(flags, 4, plain)
            set(flags, 5, mirrors)
            set(flags, 6, true)
            set(flags, 11, varied)
            set(flags, 12, rippled)
            set(flags, 14, soft)
            set(flags, 15, lamps)
            set(flags, 16, softSun)
            let vertex = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: flags)
            let fragment = try library.makeFunction(name: "pbr_fragment_instanced", constantValues: flags)
            let result = SurfacePipeline.descriptor(vertex: vertex, fragment: fragment, blended: false, archive: archive)
            result.label = "MacPoly.PBR.Clear"
            return result
        }
    }

    private static func set(_ constants: MTLFunctionConstantValues, _ index: Int, _ value: Bool) {
        var flag = value
        constants.setConstantValue(&flag, type: .bool, index: index)
    }

    static func descriptor(vertex: any MTLFunction, fragment: any MTLFunction,
                           blended: Bool, archive: (any MTLBinaryArchive)? = nil) -> MTLRenderPipelineDescriptor {
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = vertex
        descriptor.fragmentFunction = fragment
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
        if let archive { descriptor.binaryArchives = [archive] }
        return descriptor
    }
}
