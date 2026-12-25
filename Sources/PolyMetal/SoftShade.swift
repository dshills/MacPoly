import Metal

/// What darkened corners need to tell light of the surroundings from sun and lamps.
public struct SoftShadeScene {
    let frame: FrameUniforms
    let lights: [LightUniform]
    let shadowMap: (any MTLTexture)?
    /// The stage's own sky. Nil takes the scene's.
    var sky: (any MTLTexture)?
    var preparesSkyLight = true
}

/// The version of the corner effect that darkens only light of the surroundings, made the first time a scene asks for it.
final class SoftShade: @unchecked Sendable {
    private let library: any MTLLibrary
    private let lock = NSLock()
    private var made: [Bool: any MTLComputePipelineState] = [:]

    init(library: any MTLLibrary) { self.library = library }

    /// - Parameter drawn: Some surfaces have the anime look and stay as they are.
    func pipeline(drawn: Bool) throws -> any MTLComputePipelineState {
        lock.lock()
        defer { lock.unlock() }
        if let ready = made[drawn] { return ready }
        let values = MTLFunctionConstantValues()
        var drawn = drawn, stage = false, skyOnly = true
        values.setConstantValue(&stage, type: .bool, index: 1)
        values.setConstantValue(&drawn, type: .bool, index: 9)
        values.setConstantValue(&skyOnly, type: .bool, index: 10)
        let ready = try library.device.makeComputePipelineState(function: library.makeFunction(name: "post_ssao_kernel", constantValues: values))
        made[drawn] = ready
        return ready
    }
}
