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
