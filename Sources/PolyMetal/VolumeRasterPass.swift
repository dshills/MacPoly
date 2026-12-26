import Foundation
import Metal
import os
import PolyCore
import PolyEvaluation
import simd

/// Shaders for raster pictures with volumes. Scenes without volumes never compile them.
final class VolumePipelines: @unchecked Sendable {
    /// The usual surface shaders, which also look up the shadow of smoke.
    let surfaces: SurfacePipelines
    /// The same on the canvas's stage.
    let stage: SurfacePipelines
    let shade, open: any MTLComputePipelineState
    let volumes, averaged, rested, quick: any MTLRenderPipelineState
    let pointColors: PointColorPipelines
    let glass: LiveGlass

    init(device: any MTLDevice, source: String = VolumeShaderSource.raster()) throws {
        let options = MTLCompileOptions()
        options.mathMode = .safe
        options.languageVersion = .version2_4
        let library: any MTLLibrary
        do { library = try device.makeLibrary(source: source, options: options) } catch {
            throw PolyMetalError.shaderLibraryCompilationFailed("Smoke and fog: \(error.localizedDescription)")
        }
        func function(_ name: String) throws -> any MTLFunction {
            guard let made = library.makeFunction(name: name) else { throw PolyMetalError.shaderFunctionNotFound(name) }
            return made
        }
        var plain = false
        let meshConstants = MTLFunctionConstantValues()
        meshConstants.setConstantValue(&plain, type: .bool, index: 2)
        let mesh = try library.makeFunction(name: "mesh_vertex_instanced", constantValues: meshConstants)
        pointColors = PointColorPipelines(library: library)
        glass = LiveGlass(library: library)
        func surface(cutout: Bool, blends: Bool, stage: Bool = false, simple: Bool = false) throws -> PendingPipeline {
            let constants = MTLFunctionConstantValues()
            var cutout = cutout, stage = stage, simple = simple
            constants.setConstantValue(&cutout, type: .bool, index: 0)
            constants.setConstantValue(&stage, type: .bool, index: 1)
            constants.setConstantValue(&plain, type: .bool, index: 2)
            constants.setConstantValue(&simple, type: .bool, index: 4)
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.PBR.InSmoke"
            descriptor.vertexFunction = mesh
            descriptor.fragmentFunction = try library.makeFunction(name: "pbr_fragment_instanced", constantValues: constants)
            descriptor.depthAttachmentPixelFormat = .depth32Float
            Self.target(descriptor, blends: blends)
            return PendingPipeline(device, descriptor)
        }
        let usual = (try surface(cutout: false, blends: false), try surface(cutout: false, blends: false, simple: true),
                     try surface(cutout: true, blends: false), try surface(cutout: true, blends: true))
        let onStage = (try surface(cutout: false, blends: false, stage: true), try surface(cutout: false, blends: false, stage: true, simple: true),
                       try surface(cutout: true, blends: false, stage: true),
                       try surface(cutout: true, blends: true, stage: true))
        shade = try device.makeComputePipelineState(function: try function("smoke_shade_kernel"))
        open = try device.makeComputePipelineState(function: try function("smoke_open_kernel"))
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.label = "MacPoly.Volumes"
        descriptor.vertexFunction = try function("smoke_vertex")
        descriptor.fragmentFunction = try function("smoke_fragment")
        Self.target(descriptor, blends: true)
        volumes = try device.makeRenderPipelineState(descriptor: descriptor)
        // Into an average: the weight of the new picture is the blend color.
        let blend = descriptor.colorAttachments[0]!
        (blend.sourceRGBBlendFactor, blend.destinationRGBBlendFactor) = (.blendColor, .oneMinusBlendColor)
        (blend.sourceAlphaBlendFactor, blend.destinationAlphaBlendFactor) = (.blendAlpha, .oneMinusBlendAlpha)
        averaged = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.vertexFunction = try function("smoke_rest_vertex")
        descriptor.fragmentFunction = try function("smoke_rest_fragment")
        Self.target(descriptor, blends: true)
        rested = try device.makeRenderPipelineState(descriptor: descriptor)
        descriptor.fragmentFunction = try function("smoke_quick_fragment")
        quick = try device.makeRenderPipelineState(descriptor: descriptor)
        surfaces = (try usual.0.value(), try usual.1.value(), try usual.2.value(), try usual.3.value())
        stage = (try onStage.0.value(), try onStage.1.value(), try onStage.2.value(), try onStage.3.value())
    }

    /// Premultiplied source over, as the scene pass blends glass.
    static func target(_ descriptor: MTLRenderPipelineDescriptor, blends: Bool) {
        let attachment = descriptor.colorAttachments[0]!
        attachment.pixelFormat = .rgba16Float
        attachment.isBlendingEnabled = blends
        attachment.sourceRGBBlendFactor = .one
        attachment.destinationRGBBlendFactor = blends ? .oneMinusSourceAlpha : .zero
        attachment.sourceAlphaBlendFactor = .one
        attachment.destinationAlphaBlendFactor = blends ? .oneMinusSourceAlpha : .zero
    }
}

/// Matches `SmokeLight` in `VolumeShaderSource`.
struct VolumeLightMap {
    var toMap = matrix_identity_float4x4
    var direction = SIMD4<Float>.zero
    /// x: 1 when there is a map.
    var info = SIMD4<UInt32>.zero
}

/// What one picture needs, made before its surfaces are drawn.
public struct VolumeScene {
    let binding: VolumeBinding
    let pipelines: VolumePipelines
    let shade: VolumeLightMap
    let map: any MTLTexture
    let open: VolumeOpenness
}

/// How much light gets through to places all over each volume. Only a new shape of the smoke changes it, not the camera,
/// the lamps or the sky, so the last one is kept.
struct VolumeOpenness: @unchecked Sendable {
    static let side = 32
    struct Key: Equatable {
        let shapes: [SIMD4<Float>]
        let seeds: [UInt32]
        let textures: [ObjectIdentifier]

        init(_ binding: VolumeBinding) {
            shapes = binding.media.flatMap { m in
                let box = (0..<3).map { SIMD4(m.toBox[$0].xyz, 0) }
                return box + [SIMD4(m.color.w, m.cells.w, m.cool.w, 0), m.fog, m.noiseScale, m.noiseShift]
            }
            seeds = binding.media.map(\.mask.y)
            textures = binding.density.map(ObjectIdentifier.init)
        }
    }
    let key: Key
    let sides, depths: any MTLTexture
    /// Keeps the textures of the key alive, so that no other one takes their place in memory.
    let density: [any MTLTexture]
}

/// The smoke of a live view that rests. One picture has grain, because each pixel starts its steps elsewhere. While nothing
/// changes, each new picture adds to an average, and once that is smooth it is only laid over the scene. A picture counts when the
/// graphics chip has finished it. If one gets lost, the average may have gone with it, so it starts again.
public final class VolumeRest: @unchecked Sendable {
    static let pictures = 12
    private struct State {
        var key = Data(), average: (any MTLTexture)?, sent = 0, count = 0, run = 0, grew = false

        /// Pictures on their way belong to the run before, so they no longer count.
        mutating func restart() { (sent, count, run) = (0, 0, run + 1) }
    }
    private let state = OSAllocatedUnfairLock(uncheckedState: State())

    var average: (any MTLTexture)? { state.withLockUnchecked { $0.average } }
    /// Pictures that the graphics chip has finished.
    var count: Int { state.withLockUnchecked { $0.count } }
    /// Whether the picture since `start` added to the average, and it still has grain. Smoke out of sight adds nothing.
    var wantsMore: Bool { state.withLockUnchecked { $0.grew && $0.sent < Self.pictures } }
    /// Whether the picture since `start` is the first of a new average.
    var isFirst: Bool { state.withLockUnchecked { $0.sent == 1 } }
    /// Whether the picture since `start` added to the average.
    var grew: Bool { state.withLockUnchecked { $0.grew } }

    func start() { state.withLockUnchecked { $0.grew = false } }

    /// Forgets the average and frees its memory.
    func reset() {
        state.withLockUnchecked { state in
            state.restart()
            (state.key, state.average, state.grew) = (Data(), nil, false)
        }
    }

    /// Starts again when anything that the smoke depends on is different. Returns the average and how many pictures went into it.
    fileprivate func begin(_ packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform], sky: any MTLTexture, target: any MTLTexture,
                           forRender: Bool) -> (average: any MTLTexture, sent: Int)? {
        // Every edit, every frame of the timeline and every bake makes a new packet. A shot hides objects without one.
        var now = withUnsafeBytes(of: packet.packetIdentity) { Data($0) }
        now.append(forRender ? 1 : 0)
        withUnsafeBytes(of: frame) { now.append(contentsOf: $0) }
        lights.withUnsafeBytes { now.append(contentsOf: $0) }
        withUnsafeBytes(of: UInt(bitPattern: ObjectIdentifier(sky))) { now.append(contentsOf: $0) }
        return state.withLockUnchecked { state in
            if state.average?.width != target.width || state.average?.height != target.height {
                let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: target.width, height: target.height, mipmapped: false)
                descriptor.usage = [.renderTarget, .shaderRead]
                descriptor.storageMode = .private
                state.average = target.device.makeTexture(descriptor: descriptor)
                state.average?.label = "MacPoly.Smoke.Rest"
                state.restart()
            }
            if now != state.key { state.key = now; state.restart() }
            return state.average.map { ($0, state.sent) }
        }
    }

    /// Notes a picture on its way. `done` takes the result with what this returns.
    func send() -> Int {
        state.withLockUnchecked { state in
            (state.sent, state.grew) = (state.sent + 1, true)
            return state.run
        }
    }

    func done(_ run: Int, finished: Bool) {
        state.withLockUnchecked { state in
            guard run == state.run else { return }
            if finished { state.count += 1 } else { state.restart() }
        }
    }
}

/// Draws smoke, fire and fog over a finished raster scene, front to back along each pixel's ray.
final class VolumeRasterPass: @unchecked Sendable {
    /// Most steps along one pixel's ray, shared by all volumes that it crosses.
    static let renderSteps = 160, viewportSteps = 72
    /// Pixels in one command buffer of a final picture.
    static let bandPixels = 512 * 1024
    private static let mapSize = (side: 128, depth: 96)

    private let cache: GPUResourceCache
    private let last = OSAllocatedUnfairLock<VolumeOpenness?>(uncheckedState: nil)
    /// Small volumes take less time to draw in full than to composite.
    private static let quickPixels = 60_000
    /// Other shaders than the shared ones, so that tests can compare two versions.
    var replacement: VolumePipelines?
    init(cache: GPUResourceCache) { self.cache = cache }

    /// Nil when the picture shows no volumes, so that the caller keeps its usual shaders.
    func prepare(commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform], forRender: Bool,
                 shadingMode: ShadingMode) -> VolumeScene? {
        guard !packet.volumes.isEmpty, frame.diagnosticMode == 0, shadingMode != .wireframe,
              let binding = VolumeBinding(packet: packet, forRender: forRender, cache: cache) else { return nil }
        let pipelines: VolumePipelines
        do { pipelines = try replacement ?? SharedShaders.volumes(device: cache.device) } catch {
            cache.recordFailure(error.localizedDescription)
            return nil
        }
        var shade = VolumeLightMap(), fromMap = matrix_identity_float4x4
        // The light that the scene's shadow map belongs to. It is taken from the lights of this picture, which a canvas may replace.
        let light = frame.shadowParams.x > 0.5 ? lights.prefix(Int(frame.lightCount)).first { $0.positionAndKind.w == 0 && $0.spotParams.z > 0.5 } : nil
        if let light, let fit = Self.fit(binding.volumes, direction: SIMD3<Double>(light.directionAndRange.xyz), origin: packet.cameraPositionWorld) {
            fromMap = fit
            shade = VolumeLightMap(toMap: fit.inverse, direction: SIMD4(light.directionAndRange.xyz, 0), info: [1, 0, 0, 0])
        }
        let descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .r16Float
        let size = shade.info.x == 1 ? Self.mapSize : (side: 1, depth: 1)
        (descriptor.width, descriptor.height, descriptor.depth) = (size.side, size.side, size.depth)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let map = cache.makeResidentTexture(descriptor) else { return nil }
        map.label = "MacPoly.Smoke.Shade"
        if shade.info.x == 1 {
            guard let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
            encoder.label = "MacPoly.Smoke.Shade"
            encoder.setComputePipelineState(pipelines.shade)
            var set = VolumeSet(binding.media, steps: 1, shadowSteps: 1, smooth: false)
            encoder.setBytes(&set, length: MemoryLayout<VolumeSet>.stride, index: 0)
            encoder.setBytes(&shade, length: MemoryLayout<VolumeLightMap>.stride, index: 1)
            encoder.setBytes(&fromMap, length: MemoryLayout<simd_float4x4>.stride, index: 2)
            encoder.setTextures(binding.density, range: 0..<16)
            encoder.setTexture(map, index: 16)
            encoder.dispatchThreads(MTLSize(width: size.side, height: size.side, depth: 1), threadsPerThreadgroup: MTLSize(width: 8, height: 8, depth: 1))
            encoder.endEncoding()
        }
        guard let open = openness(binding, pipelines: pipelines, commandBuffer: commandBuffer) else { return nil }
        return VolumeScene(binding: binding, pipelines: pipelines, shade: shade, map: map, open: open)
    }

    private func openness(_ binding: VolumeBinding, pipelines: VolumePipelines, commandBuffer: any MTLCommandBuffer) -> VolumeOpenness? {
        let key = VolumeOpenness.Key(binding)
        if let kept = last.withLockUnchecked({ $0 }), kept.key == key { return kept }
        let side = VolumeOpenness.side, descriptor = MTLTextureDescriptor()
        descriptor.textureType = .type3D
        descriptor.pixelFormat = .rgba16Float
        (descriptor.width, descriptor.height, descriptor.depth) = (side, side, side * binding.media.count)
        descriptor.usage = [.shaderRead, .shaderWrite]
        descriptor.storageMode = .private
        guard let sides = cache.makeResidentTexture(descriptor), let depths = cache.makeResidentTexture(descriptor),
              let encoder = commandBuffer.makeComputeCommandEncoder() else { return nil }
        (sides.label, depths.label, encoder.label) = ("MacPoly.Smoke.Sides", "MacPoly.Smoke.Depths", "MacPoly.Smoke.Open")
        encoder.setComputePipelineState(pipelines.open)
        var set = VolumeSet(binding.media, steps: 1, shadowSteps: 1, smooth: false)
        encoder.setBytes(&set, length: MemoryLayout<VolumeSet>.stride, index: 0)
        encoder.setTextures(binding.density, range: 0..<16)
        encoder.setTexture(sides, index: 16)
        encoder.setTexture(depths, index: 17)
        encoder.dispatchThreads(MTLSize(width: side, height: side, depth: descriptor.depth), threadsPerThreadgroup: MTLSize(width: 4, height: 4, depth: 4))
        encoder.endEncoding()
        let made = VolumeOpenness(key: key, sides: sides, depths: depths, density: binding.density)
        // Another picture may use it only when it is finished. This command buffer could still be dropped.
        commandBuffer.addCompletedHandler { [last] in if $0.status == .completed { last.withLockUnchecked { $0 = made } } }
        return made
    }

    /// Lamps that shine through everything, one bit each. The first directional light says so itself. A canvas that brings
    /// lights of its own has none of them.
    private static func clear(_ lights: [LightUniform], packet: RenderPacket, frame: FrameUniforms, forRender: Bool) -> UInt32 {
        // Lamps of a fire come last. They have no shadow map, and the smoke around them dims them.
        let lamps = lights.prefix(Int(frame.lightCount)).filter { $0.spotParams.z >= 0 }
        let own = packet.lights.filter { (forRender ? $0.renderVisible : $0.viewportVisible) && $0.intensity > 0 }.prefix(lights.count)
        guard own.count == lamps.count, zip(own, lamps).allSatisfy({ light, uniform in
            SIMD3<Float>(light.worldDirection) == uniform.directionAndRange.xyz && Float(light.intensity) == uniform.colorAndIntensity.w
        }) else { return 0 }
        return own.enumerated().reduce(0) { mask, light in
            light.element.castsShadows || lights[light.offset].spotParams.z > 0.5 ? mask : mask | 1 << UInt32(light.offset)
        }
    }

    /// Takes the map, where each side runs from 0 to 1, to camera-relative space. It covers every box, with an empty border.
    private static func fit(_ volumes: [EvaluatedVolume], direction: SIMD3<Double>, origin: SIMD3<Double>) -> simd_float4x4? {
        guard let z = direction.normalized() else { return nil }
        let x = simd_normalize(simd_cross(abs(z.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0), z)), y = simd_cross(z, x)
        var low = SIMD3(repeating: Double.infinity), high = -low
        for corner in volumes.flatMap(\.corners) {
            let p = corner - origin, q = SIMD3(simd_dot(p, x), simd_dot(p, y), simd_dot(p, z))
            low = simd_min(low, q)
            high = simd_max(high, q)
        }
        let pad = simd_max(high - low, SIMD3(repeating: 1e-3)) / SIMD3(Double(mapSize.side - 4), Double(mapSize.side - 4), Double(mapSize.depth - 4)) * 2
        low -= pad
        high += pad
        let size = high - low, start = x * low.x + y * low.y + z * low.z
        guard size.isFinite, start.isFinite else { return nil }
        return simd_float4x4(columns: (SIMD4(SIMD3<Float>(x * size.x), 0), SIMD4(SIMD3<Float>(y * size.y), 0),
                                       SIMD4(SIMD3<Float>(z * size.z), 0), SIMD4(SIMD3<Float>(start), 1)))
    }

    /// Lets the surfaces of a scene pass look up the shadow of smoke.
    func bindShade(_ scene: VolumeScene, encoder: any MTLRenderCommandEncoder) {
        var shade = scene.shade
        encoder.setFragmentBytes(&shade, length: MemoryLayout<VolumeLightMap>.stride, index: 8)
        encoder.setFragmentTexture(scene.map, index: 7)
    }

    /// `picture` counts the pictures of an average, which each start their steps elsewhere. With `rest` the pass keeps that average itself.
    /// A `quick` picture belongs to a view that moves. Large smoke then gets a quarter of the pixels.
    /// `sky` lights the smoke from all around. `rows` limits the work of one command buffer. The depth of the surfaces is read as a texture.
    func encode(_ scene: VolumeScene, commandBuffer: any MTLCommandBuffer, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform],
                color: any MTLTexture, depth: any MTLTexture, sky: any MTLTexture, shadowMap: any MTLTexture, shadowSampler: any MTLSamplerState,
                forRender: Bool, picture: Int? = nil, rest: VolumeRest? = nil, rows: Range<Int>? = nil, quick: Bool = false) {
        let rows = rows ?? 0..<color.height
        guard let area = Self.area(scene.binding.volumes, camera: packet.activeCamera, width: color.width, rows: rows, height: color.height) else { return }
        let descriptor = MTLRenderPassDescriptor()
        let resting = rest?.begin(packet, frame: frame, lights: lights, sky: sky, target: color, forRender: forRender)
        let average = resting?.average, drawn = resting?.sent ?? 0
        defer { if let average { lay(average, over: color, area: area, pipelines: scene.pipelines, commandBuffer: commandBuffer) } }
        if average != nil, drawn >= VolumeRest.pictures { return }
        let small = quick && !forRender && rest == nil && area.width * area.height > Self.quickPixels ? quickTarget(for: color) : nil
        descriptor.colorAttachments[0].texture = average ?? small ?? color
        descriptor.colorAttachments[0].loadAction = small != nil || average != nil && drawn == 0 ? .clear : .load
        descriptor.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 0)
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.label = "MacPoly.Volumes"
        encoder.setRenderPipelineState(average == nil ? scene.pipelines.volumes : scene.pipelines.averaged)
        if average != nil {
            // The second picture takes the place of the first, which was drawn in haste.
            let weight = 1 / Float(max(1, drawn))
            encoder.setBlendColor(red: weight, green: weight, blue: weight, alpha: weight)
        }
        encoder.setScissorRect(small.map { Self.half(area, in: $0) } ?? area)
        // The first picture of a view may be one of many while it moves. Those that follow it have time for smooth smoke.
        let number = resting?.sent ?? picture
        let steps = forRender ? Self.renderSteps : Self.viewportSteps
        let smooth = number.map { $0 > 0 } ?? forRender ? scene.binding.smooth(cache: cache) : nil
        var set = VolumeSet(scene.binding.media, steps: steps, shadowSteps: 1, smooth: smooth != nil)
        var frame = frame, shade = scene.shade
        // Uniform fog needs steps only to find where shadows fall into it.
        let jitter = SIMD2(frame.viewportParams.z * frame.viewportParams.x, frame.viewportParams.w * frame.viewportParams.y)
        let shift = number.map { Float($0) * 0.618034 } ?? simd_dot(jitter, SIMD2(0.75, 1.75))
        var pass = (info: SIMD4<UInt32>(Self.clear(lights, packet: packet, frame: frame, forRender: forRender), UInt32(steps), forRender ? 48 : 24, 0),
                    shift: SIMD4<Float>(shift - floor(shift), small == nil ? 1 : 2, 0, 0))
        encoder.setFragmentBytes(&set, length: MemoryLayout<VolumeSet>.stride, index: 0)
        encoder.setFragmentBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setFragmentBytes(&shade, length: MemoryLayout<VolumeLightMap>.stride, index: 2)
        encoder.setFragmentBytes(&pass, length: 32, index: 3)
        lights.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 4) }
        encoder.setFragmentTextures(smooth?.density ?? scene.binding.density, range: 0..<16)
        encoder.setFragmentTextures(smooth?.heat ?? scene.binding.heat, range: 16..<32)
        encoder.setFragmentTexture(depth, index: 32)
        encoder.setFragmentTexture(shadowMap, index: 33)
        encoder.setFragmentTexture(scene.map, index: 35)
        encoder.setFragmentTexture(scene.open.sides, index: 36)
        encoder.setFragmentTexture(scene.open.depths, index: 37)
        encoder.setFragmentSamplerState(shadowSampler, index: 0)
        encoder.setVertexBytes(&frame, length: MemoryLayout<FrameUniforms>.stride, index: 1)
        encoder.setVertexTexture(sky, index: 0)
        encoder.setVertexSamplerState(cache.hdriSampler, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
        if let small { lay(small, over: color, area: area, pipelines: scene.pipelines, commandBuffer: commandBuffer, depth: depth) }
        if average != nil, let rest {
            let run = rest.send()
            commandBuffer.addCompletedHandler { rest.done(run, finished: $0.status == .completed) }
        }
    }

    private func quickTarget(for color: any MTLTexture) -> (any MTLTexture)? {
        // This target is private to one command buffer. A second view can be drawing on another queue.
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: (color.width + 1) / 2,
                                                                  height: (color.height + 1) / 2, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let target = color.device.makeTexture(descriptor: descriptor)
        target?.label = "MacPoly.Smoke.Quick"
        return target
    }

    /// The same area in a picture of half the width and height, with room for the pixels that `smoke_quick_fragment` reads beside it.
    private static func half(_ area: MTLScissorRect, in small: any MTLTexture) -> MTLScissorRect {
        let x = max(0, area.x / 2 - 1), y = max(0, area.y / 2 - 1)
        return MTLScissorRect(x: x, y: y, width: min(small.width, (area.x + area.width) / 2 + 2) - x, height: min(small.height, (area.y + area.height) / 2 + 2) - y)
    }

    /// Lays a finished average, or with `depth` a quick picture, over the scene.
    private func lay(_ average: any MTLTexture, over color: any MTLTexture, area: MTLScissorRect, pipelines: VolumePipelines,
                     commandBuffer: any MTLCommandBuffer, depth: (any MTLTexture)? = nil) {
        let descriptor = MTLRenderPassDescriptor()
        descriptor.colorAttachments[0].texture = color
        descriptor.colorAttachments[0].loadAction = .load
        descriptor.colorAttachments[0].storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: descriptor) else { return }
        encoder.label = "MacPoly.Volumes.Rest"
        encoder.setRenderPipelineState(depth == nil ? pipelines.rested : pipelines.quick)
        encoder.setScissorRect(area)
        encoder.setFragmentTexture(average, index: 0)
        if let depth { encoder.setFragmentTexture(depth, index: 1) }
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }

    /// The part of a band of rows that the boxes can cover. Nil when they are out of sight.
    private static func area(_ volumes: [EvaluatedVolume], camera: EvaluatedCamera, width: Int, rows: Range<Int>, height: Int) -> MTLScissorRect? {
        var low = SIMD2(Double.infinity, .infinity), high = -low
        for volume in volumes {
            let corners = volume.corners.map { camera.viewProjMatrix * SIMD4($0, 1) }
            if corners.allSatisfy({ $0.w <= 1e-6 }) { continue }
            guard corners.allSatisfy({ $0.w > 1e-6 }) else {
                (low, high) = (SIMD2(-1, -1), SIMD2(1, 1))
                break
            }
            for p in corners {
                low = simd_min(low, SIMD2(p.x, p.y) / p.w)
                high = simd_max(high, SIMD2(p.x, p.y) / p.w)
            }
        }
        // Two pixels more leave room for the jitter between samples.
        func pixel(_ value: Double, _ size: Int) -> Int { Int((max(-0.1, min(1.1, value)) * Double(size)).rounded(.down)) }
        guard low.x <= high.x else { return nil }
        let left = max(0, pixel(low.x * 0.5 + 0.5, width) - 2), right = min(width, pixel(high.x * 0.5 + 0.5, width) + 3)
        let top = max(rows.lowerBound, pixel(0.5 - high.y * 0.5, height) - 2), bottom = min(rows.upperBound, pixel(0.5 - low.y * 0.5, height) + 3)
        guard left < right, top < bottom else { return nil }
        return MTLScissorRect(x: left, y: top, width: right - left, height: bottom - top)
    }

    /// Bands of rows for a final picture, each small enough for one command buffer.
    static func bands(width: Int, height: Int) -> [Range<Int>] {
        let rows = max(1, bandPixels / max(1, width))
        return stride(from: 0, to: height, by: rows).map { $0..<min(height, $0 + rows) }
    }
}
