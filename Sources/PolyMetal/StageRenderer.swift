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
    /// The project's own sky, which then brings its light and ground.
    public internal(set) var sky: Sky?

    public struct Sky: Sendable, Equatable {
        public var preset: EnvironmentPreset
        /// Degrees.
        public var rotation: Double
    }

    public init(look: StageLook, isDark: Bool, grid: Float = 0.35) {
        self.look = look
        self.isDark = isDark
        self.grid = grid
    }

    /// Light the artist made is worth more than ours. A new project's single "Key Light" does not count, and one of the
    /// built-in skies keeps the stage and lights it.
    public static func suits(_ packet: RenderPacket) -> Bool {
        let environment = packet.environment
        return (isPlain(environment) || sky(of: environment) != nil) && hasOnlyKeyLight(packet)
    }

    /// The studio with no sky to see. Projects made before skies had a stage open on it only like this.
    public static func opensOnStage(_ packet: RenderPacket) -> Bool {
        isPlain(packet.environment) && packet.environment.preset == .studio && hasOnlyKeyLight(packet)
    }

    /// Nil unless one of the built-in skies can be seen. Fog is light the artist made.
    static func sky(of environment: EnvironmentSettings) -> Sky? {
        guard environment.hdriImageID == nil, environment.hdriVisibleInBackground, environment.preset.light != nil,
              environment.atmosphere.fogDensity <= 0 else { return nil }
        return Sky(preset: environment.preset, rotation: environment.hdriRotationDegrees)
    }

    private static func isPlain(_ environment: EnvironmentSettings) -> Bool {
        environment.hdriImageID == nil && !environment.hdriVisibleInBackground && (environment.preset == .studio || environment.preset == .transparent)
    }

    private static func hasOnlyKeyLight(_ packet: RenderPacket) -> Bool {
        packet.lights.count <= 1 && packet.lights.allSatisfy { if case .directional = $0.kind { true } else { false } }
    }

    var light: StageLight { sky.flatMap { StageLight.under($0) } ?? .values(look, dark: isDark) }
    /// Whether the lines of the grid have to be lighter than the ground.
    func hasDarkGround(_ light: StageLight) -> Bool { sky == nil ? isDark : light.ground.y < 0.15 }
}

/// One frame's stage, handed to the scene pass.
public struct StageFrame {
    let light: StageLight
    let finish: StageFinish
    /// What shapes reflect.
    let panorama: any MTLTexture
    /// What is seen behind them.
    let background: any MTLTexture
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
        encoder.setFragmentTexture(background, index: 1)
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
    private var panorama: (key: ViewStage, seen: any MTLTexture, reflected: any MTLTexture)?
    private var known: (key: ViewStage, light: StageLight)?
    private var unavailable = false

    init(cache: GPUResourceCache) { self.cache = cache }

    /// Replaces the frame's lights with the stage's, and returns what the scene pass needs. Nil leaves the frame alone.
    func prepare(_ stage: ViewStage, packet: RenderPacket, turn: Float = 0,
                 setup: inout (frame: FrameUniforms, lights: [LightUniform], hasShadowLight: Bool)) -> StageFrame? {
        guard prepareShaders(), let pipeline, let depthSampler, let sky = textures(for: stage) else { return nil }
        let light = light(for: stage)
        let bounds = packet.sceneBounds, eye = packet.cameraPositionWorld
        let center = bounds.isValid ? bounds.center : .zero
        // A shape that dips under the grid takes the ground with it, so nothing is ever half buried.
        let floor = bounds.isValid ? min(bounds.min.y, 0) : 0

        let travel = -light.toKey
        // The shadow of a tall object leaves the scene's own bounds, but its caster never does.
        setup.frame.lightViewProjMatrix = SceneRenderEncoder.computeDirectionalShadowMatrix(
            lightDirection: SIMD3<Double>(travel), sceneBounds: bounds, cameraPositionWorld: eye)
        // 2 and more asks for edges that soften with distance. The rest turns their pattern.
        setup.frame.shadowParams.x = 2 + turn
        setup.hasShadowLight = true
        setup.lights = [LightUniform(direction: travel, color: light.keyColor, intensity: light.keyIntensity, castsShadows: true)]
        setup.frame.lightCount = 1
        while setup.lights.count < ShaderConstants.maxLights { setup.lights.append(LightUniform()) }
        
        // Same size as in `computeDirectionalShadowMatrix`.
        let radius = bounds.isValid ? max(bounds.diagonal * 0.55, 2.5) : 5
        let softness = light.shadowSoftness / Float(radius * 2.4), depthRange = Float(radius * 5 + 1.9)
        setup.frame.hdriParams = SIMD4(0, softness * depthRange, 0, light.ambient)
        func wrapped(_ value: Double) -> Float { Float(value - (value / 10).rounded(.down) * 10) }
        let grid = light.ground * (stage.hasDarkGround(light) ? 2.4 : 0.45)
        var unshift = matrix_identity_float4x4
        unshift.columns.3 = SIMD4(-setup.frame.viewportParams.z, -setup.frame.viewportParams.w, 0, 1)
        return StageFrame(
            light: light, finish: .palette(stage.look), panorama: sky.reflected, background: sky.seen, pipeline: pipeline, depthSampler: depthSampler,
            uniforms: StageUniforms(
                invViewProj: setup.frame.invViewProjMatrix * unshift, lightViewProj: setup.frame.lightViewProjMatrix,
                zenith: SIMD4(light.zenith, light.pool), horizon: SIMD4(light.horizon, light.sheen),
                glow: SIMD4(light.glow, softness),
                ground: SIMD4(light.ground, Float(floor - eye.y)), toKey: SIMD4(light.toKey, 1),
                shadowTint: SIMD4(light.shadowTint, stage.grid),
                center: SIMD4(SIMD3<Float>(center - eye), Float(max(bounds.isValid ? bounds.diagonal * 0.5 : 2, 1))),
                cameraWorld: SIMD4(wrapped(eye.x), turn, wrapped(eye.z), depthRange),
                gridColor: SIMD4(grid, 1 / Float(ShaderConstants.shadowMapSize)),
                dome: SIMD4(light.dome == nil ? 0 : 1, 0, 0, 0)))
    }

    private func light(for stage: ViewStage) -> StageLight {
        var key = stage
        key.grid = 0
        if let known, known.key == key { return known.light }
        let light = stage.light
        known = (key, light)
        return light
    }

    private func textures(for stage: ViewStage) -> (seen: any MTLTexture, reflected: any MTLTexture)? {
        var key = stage
        key.grid = 0
        if let panorama, panorama.key == key { return (panorama.seen, panorama.reflected) }
        // A sky is also the background, where its shapes have to stay sharp.
        let width = stage.sky == nil ? 256 : 512, height = width / 2
        let pixels = light(for: stage).panorama(width: width, height: height)
        let label = "MacPoly.Stage.\(stage.look.rawValue)"
        guard let seen = cache.makeHDRITexture(from: HDRIImageBuffer(width: width, height: height, float32RGBA: pixels), label: label) else { return nil }
        var reflected = seen
        if stage.sky != nil {
            let soft = StageLight.softened(pixels, width: width, height: height)
            guard let texture = cache.makeHDRITexture(from: HDRIImageBuffer(width: soft.width, height: soft.height, float32RGBA: soft.pixels),
                                                      label: label + ".soft") else { return nil }
            reflected = texture
        }
        panorama = (key, seen, reflected)
        return (seen, reflected)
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
