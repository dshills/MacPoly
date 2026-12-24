import Foundation
import Metal
import simd
import PolyCore
import PolyEvaluation

/// The stage a canvas shows. Nil means the plain view, which draws exactly as it did before stages existed.
public struct ViewStage: Sendable, Equatable {
    public var look: StageLook
    public var isDark: Bool
    /// 0 to 1.
    public var grid: Float

    public init(look: StageLook, isDark: Bool, grid: Float = 0.35) {
        self.look = look
        self.isDark = isDark
        self.grid = grid
    }

    /// Light the artist made is worth more than ours. A new project's single "Key Light" does not count.
    public static func suits(_ packet: RenderPacket) -> Bool {
        let environment = packet.environment
        return environment.hdriImageID == nil && !environment.hdriVisibleInBackground && environment.preset == .studio
            && packet.lights.count <= 1 && packet.lights.allSatisfy { if case .directional = $0.kind { true } else { false } }
    }
}

/// One frame's stage, handed to the scene pass.
public struct StageFrame {
    let light: StageLight
    let finish: StageFinish
    let panorama: any MTLTexture
    let pipeline: any MTLRenderPipelineState
    let depthSampler: any MTLSamplerState
    var uniforms: StageUniforms

    /// Darkens corners where shapes meet and lets bright reflections shine. A project's own effects win.
    func effects(over own: PostProcessSettings) -> PostProcessSettings {
        guard !own.ssaoEnabled, !own.bloomEnabled, own.vignetteIntensity <= 1e-4 else { return own }
        var effects = own
        effects.ssaoEnabled = true
        effects.ssaoIntensity = 0.8
        effects.ssaoRadius = max(0.05, min(4, Double(uniforms.center.w) * 0.2))
        effects.bloomEnabled = true
        effects.bloomThreshold = 1.6
        effects.bloomIntensity = 0.12
        return effects
    }

    func drawBackground(_ encoder: any MTLRenderCommandEncoder, pipelines: PipelineCatalog, shadow: any MTLTexture) {
        var uniforms = uniforms
        encoder.setRenderPipelineState(pipeline)
        encoder.setDepthStencilState(pipelines.depthAlwaysNoWrite)
        encoder.setCullMode(.none)
        encoder.setFragmentBytes(&uniforms, length: MemoryLayout<StageUniforms>.stride, index: 0)
        encoder.setFragmentTexture(shadow, index: 0)
        encoder.setFragmentSamplerState(pipelines.shadowCompareSampler, index: 0)
        encoder.setFragmentSamplerState(depthSampler, index: 1)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
    }
}

/// Light, sky and ground of the working canvas. Finished pictures and exports have no path to it.
@MainActor
final class StageRenderer {
    let cache: GPUResourceCache
    private var pipeline: (any MTLRenderPipelineState)?
    private var depthSampler: (any MTLSamplerState)?
    private var panorama: (key: ViewStage, texture: any MTLTexture)?
    private var unavailable = false

    init(cache: GPUResourceCache) { self.cache = cache }

    /// Replaces the frame's lights with the stage's, and returns what the scene pass needs. Nil leaves the frame alone.
    func prepare(_ stage: ViewStage, packet: RenderPacket, turn: Float = 0, fewerSamples: Bool = false,
                 setup: inout (frame: FrameUniforms, lights: [LightUniform], hasShadowLight: Bool)) -> StageFrame? {
        guard prepareShaders(), let pipeline, let depthSampler, let panorama = texture(for: stage) else { return nil }
        let light = StageLight.values(stage.look, dark: stage.isDark)
        let bounds = packet.sceneBounds, eye = packet.cameraPositionWorld
        let center = bounds.isValid ? bounds.center : .zero
        // A shape that dips under the grid takes the ground with it, so nothing is ever half buried.
        let floor = bounds.isValid ? min(bounds.min.y, 0) : 0

        let travel = -light.toKey
        // The shadow of a tall object leaves the scene's own bounds, but its caster never does.
        setup.frame.lightViewProjMatrix = SceneRenderEncoder.computeDirectionalShadowMatrix(
            lightDirection: SIMD3<Double>(travel), sceneBounds: bounds, cameraPositionWorld: eye)
        // 2 asks for edges that soften with distance, 3 for the same with fewer samples. The rest turns their pattern.
        setup.frame.shadowParams.x = (fewerSamples ? 3 : 2) + turn
        setup.hasShadowLight = true
        setup.lights = [LightUniform(direction: travel, color: light.keyColor, intensity: light.keyIntensity, castsShadows: true)]
        setup.frame.lightCount = 1
        while setup.lights.count < ShaderConstants.maxLights { setup.lights.append(LightUniform()) }
        
        // Same size as in `computeDirectionalShadowMatrix`.
        let radius = bounds.isValid ? max(bounds.diagonal * 0.55, 2.5) : 5
        let softness = light.shadowSoftness / Float(radius * 2.4), depthRange = Float(radius * 5 + 1.9)
        setup.frame.hdriParams = SIMD4(0, softness * depthRange, 0, light.ambient)
        func wrapped(_ value: Double) -> Float { Float(value - (value / 10).rounded(.down) * 10) }
        let grid = light.ground * (stage.isDark ? 2.4 : 0.45)
        var unshift = matrix_identity_float4x4
        unshift.columns.3 = SIMD4(-setup.frame.viewportParams.z, -setup.frame.viewportParams.w, 0, 1)
        return StageFrame(
            light: light, finish: .palette(stage.look), panorama: panorama, pipeline: pipeline, depthSampler: depthSampler,
            uniforms: StageUniforms(
                invViewProj: setup.frame.invViewProjMatrix * unshift, lightViewProj: setup.frame.lightViewProjMatrix,
                zenith: SIMD4(light.zenith, light.pool), horizon: SIMD4(light.horizon, light.sheen),
                glow: SIMD4(light.glow, softness),
                ground: SIMD4(light.ground, Float(floor - eye.y)), toKey: SIMD4(light.toKey, fewerSamples ? 2 : 1),
                shadowTint: SIMD4(light.shadowTint, stage.grid),
                center: SIMD4(SIMD3<Float>(center - eye), Float(max(bounds.isValid ? bounds.diagonal * 0.5 : 2, 1))),
                cameraWorld: SIMD4(wrapped(eye.x), turn, wrapped(eye.z), depthRange),
                gridColor: SIMD4(grid, 1 / Float(ShaderConstants.shadowMapSize))))
    }

    private func texture(for stage: ViewStage) -> (any MTLTexture)? {
        var key = stage
        key.grid = 0
        if let panorama, panorama.key == key { return panorama.texture }
        let width = 256, height = 128
        let pixels = StageLight.values(stage.look, dark: stage.isDark).panorama(width: width, height: height)
        guard let texture = cache.makeHDRITexture(from: HDRIImageBuffer(width: width, height: height, float32RGBA: pixels),
                                                  label: "MacPoly.Stage.\(stage.look.rawValue)") else { return nil }
        panorama = (key, texture)
        return texture
    }

    private func prepareShaders() -> Bool {
        if pipeline != nil { return true }
        guard !unavailable else { return false }
        do {
            let library = try cache.device.makeLibrary(source: StageShaderSource.text, options: nil)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.Stage"
            descriptor.vertexFunction = library.makeFunction(name: "stage_vertex")
            descriptor.fragmentFunction = library.makeFunction(name: "stage_fragment")
            descriptor.colorAttachments[0].pixelFormat = .rgba16Float
            descriptor.depthAttachmentPixelFormat = .depth32Float
            let sampling = MTLSamplerDescriptor()
            sampling.sAddressMode = .clampToEdge
            sampling.tAddressMode = .clampToEdge
            depthSampler = cache.device.makeSamplerState(descriptor: sampling)
            pipeline = try cache.device.makeRenderPipelineState(descriptor: descriptor)
            return depthSampler != nil
        } catch {
            unavailable = true
            cache.recordFailure("The stage cannot be drawn: \(error.localizedDescription)")
            return false
        }
    }
}
