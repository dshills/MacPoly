import Foundation
import Metal
import os
import PolyCore
import PolyEvaluation
import simd

/// Compiled the first time a scene has weather.
final class WeatherPipelines: @unchecked Sendable {
    let drops, splashes, veil: any MTLRenderPipelineState
    /// The same over the wide linear picture of the path tracer.
    let wideDrops, wideSplashes, wideVeil: any MTLRenderPipelineState

    init(device: any MTLDevice) throws {
        let options = MTLCompileOptions()
        options.languageVersion = .version2_4
        let library: any MTLLibrary
        do { library = try device.makeLibrary(source: WeatherShaderSource.raster, options: options) } catch {
            throw PolyMetalError.shaderLibraryCompilationFailed("Weather: \(error.localizedDescription)")
        }
        func pipeline(_ vertex: String, _ format: MTLPixelFormat, _ picture: String = "weather_fragment", tested: Bool = true) throws -> PendingPipeline {
            guard let vertexFunction = library.makeFunction(name: vertex) else { throw PolyMetalError.shaderFunctionNotFound(vertex) }
            guard let fragment = library.makeFunction(name: picture) else { throw PolyMetalError.shaderFunctionNotFound(picture) }
            let descriptor = MTLRenderPipelineDescriptor()
            descriptor.label = "MacPoly.Weather"
            descriptor.vertexFunction = vertexFunction
            descriptor.fragmentFunction = fragment
            if tested { descriptor.depthAttachmentPixelFormat = .depth32Float }
            let target = descriptor.colorAttachments[0]!
            target.pixelFormat = format
            target.isBlendingEnabled = true
            target.sourceRGBBlendFactor = .one
            target.destinationRGBBlendFactor = .oneMinusSourceAlpha
            target.sourceAlphaBlendFactor = .one
            target.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return PendingPipeline(device, descriptor)
        }
        let started = (try pipeline("weather_drop_vertex", .rgba16Float), try pipeline("weather_splash_vertex", .rgba16Float),
                       try pipeline("weather_drop_vertex", .rgba32Float), try pipeline("weather_splash_vertex", .rgba32Float),
                       try pipeline("weather_veil_vertex", .rgba16Float, "weather_veil_fragment", tested: false),
                       try pipeline("weather_veil_vertex", .rgba32Float, "weather_veil_fragment", tested: false))
        drops = try started.0.value()
        splashes = try started.1.value()
        wideDrops = try started.2.value()
        wideSplashes = try started.3.value()
        veil = try started.4.value()
        wideVeil = try started.5.value()
    }
}

/// Same layout as `WeatherCover` in the weather shaders and both surface shaders.
struct WeatherCoverUniforms {
    /// xy = how far the rain is blown per meter of its fall, zw = middle of the picture, seen from the camera.
    var shear = SIMD4<Float>.zero
    /// x = top of the picture above the camera, y = 1 / its depth, z = 1 / half its side, w = tolerance in depth.
    var range = SIMD4<Float>.zero
    /// x = wetness, yz = place of the camera in the pattern of puddles, w = scale of the scene.
    var look = SIMD4<Float>.zero
}

struct WeatherFrameUniforms {
    var viewProj: simd_float4x4
    var right, up, pixel, sky, fog, fogMore: SIMD4<Float>
    var cover: WeatherCoverUniforms
    var toWorld: simd_float4x4
    var veil: SIMD4<Float>
}

struct WeatherGroupUniforms {
    var velocity, box, center, start: SIMD4<Float>
    var turns: SIMD4<Int32>
}

/// Where the drops of a moment are. Plain numbers, so that tests can read them without drawing.
struct WeatherField {
    struct Group {
        var uniforms: WeatherGroupUniforms
        var count: Int
    }

    var drops: [Group] = []
    var splashes: [Group] = []
    /// How far the shelter of a roof is moved along x and z for each meter below it.
    var drift: SIMD2<Double>
    /// Side of the largest box.
    var reach: Double
    /// The moment. It starts again after two hours, which keeps swaying flakes and splashes exact.
    var seconds: Float
    /// How much of the light the far drops take away per meter.
    var veil: Float

    /// Rain is seen for a fiftieth of a second, whatever the shutter does, so it has streaks in every picture.
    static let rainStreak = 1.0 / 50, snowStreak = 1.0 / 260
    /// Strong wind drives rain between houses and below the edge of a roof, so shelter leans no further than this, in meters per meter.
    static let mostLean = 0.35

    init(_ weather: WeatherSettings, seconds: Double, camera: SIMD3<Double>, forward: SIMD3<Double>) {
        let snow = weather.kind == .snow, scale = weather.scale, amount = weather.amount
        // Light rain has small, slow drops. Everything slows down with the scale, so a miniature takes the same time.
        let fall = (snow ? 1.0 + 0.5 * amount : 6.5 + 2.5 * amount) * scale
        let wind = weather.wind * scale
        let lean = wind / fall
        drift = lean * min(1, Self.mostLean / max(simd_length(lean), 1e-9))
        let sides: [Double] = snow ? [4.5, 13, 38] : [6, 17, 46]
        let counts: [Double] = snow ? [5_200, 13_000, 21_000] : [5_000, 16_000, 30_000]
        reach = sides.last! * scale
        self.seconds = Float(fmod(seconds, 7_200))
        veil = Float((snow ? 0.018 : 0.011) * amount * amount / scale)
        let share = amount <= 0 ? 0 : 0.06 + 0.94 * pow(amount, 1.35)

        func lattice(_ side: Double, _ velocity: SIMD3<Double>, _ center: SIMD3<Double>, kind: Int) -> (SIMD4<Float>, SIMD4<Int32>) {
            let moved = (velocity * seconds - camera - center) / side + 0.5
            let whole = moved.rounded(.down)
            let turns = SIMD3<Int32>(clamping(whole.x), clamping(whole.y), clamping(whole.z))
            return (SIMD4(SIMD3<Float>(moved - whole), 0), SIMD4(turns, Int32(kind)))
        }
        func clamping(_ value: Double) -> Int32 { Int32(truncatingIfNeeded: Int64(max(-9e17, min(9e17, value.isFinite ? value : 0)))) }

        for (layer, side) in sides.enumerated() {
            // Drops of three speeds, so that they do not move as one.
            for (part, speed) in [0.86, 1.0, 1.17].enumerated() {
                let velocity = SIMD3(wind.x, -fall * speed, wind.y)
                let kind = layer * 3 + part, box = side * scale, center = forward * 0.3 * box
                let (start, turns) = lattice(box, velocity, center, kind: kind)
                let count = Int((counts[layer] * share / 3).rounded())
                guard count > 0 else { continue }
                let radius = (snow ? [0.0042, 0.0062, 0.0095][layer] : [0.0011, 0.0016, 0.0026][layer]) * scale
                drops.append(Group(uniforms: WeatherGroupUniforms(
                    velocity: SIMD4(SIMD3<Float>(velocity), Float(snow ? Self.snowStreak : Self.rainStreak)),
                    box: SIMD4(Float(box), Float(radius), snow ? 0.95 : 0.5, snow ? Float(0.16 * scale) : 0),
                    center: SIMD4(SIMD3<Float>(center), 0), start: start, turns: turns), count: count))
            }
        }
        guard !snow else { return }
        for (layer, side) in [11.0, 34].enumerated() {
            let box = side * scale
            // The ground below the camera is reached by rain that would pass the camera a little upwind. The height is that of a person.
            let center = SIMD3(forward.x * 0.35 * box - drift.x * 1.6 * scale, 0, forward.z * 0.35 * box - drift.y * 1.6 * scale)
            // The places are counted where the rain would cross the height of the world's floor.
            let from = SIMD3(camera.x + drift.x * camera.y, 0, camera.z + drift.y * camera.y)
            let moved = (-from - center) / box + 0.5, whole = moved.rounded(.down)
            splashes.append(Group(uniforms: WeatherGroupUniforms(
                velocity: .zero, box: SIMD4(Float(box), Float([0.038, 0.046][layer] * scale), 0.95, 0),
                center: SIMD4(SIMD3<Float>(center), 0), start: SIMD4(SIMD3<Float>(moved - whole), 0), turns: SIMD4(0, 0, 0, Int32(20 + layer))),
                count: Int(([2_400, 5_200][layer] * share).rounded())))
        }
    }
}

/// Draws rain and snow, and the picture of what they meet first when they fall. One for each scene encoder.
final class WeatherPass: @unchecked Sendable {
    private struct Key: Equatable {
        let scene: UUID
        let forRender: Bool
        let middle: SIMD2<Double>
        let drift: SIMD2<Double>
        let top, depth, half: Double
    }
    private struct Kept { var key: Key; var texture: any MTLTexture }
    private let kept = OSAllocatedUnfairLock<Kept?>(uncheckedState: nil)
    /// For weather over a traced picture. The working view uses them from frame to frame.
    private let pictures = OSAllocatedUnfairLock<(color: any MTLTexture, depth: any MTLTexture)?>(uncheckedState: nil)
    static let side = 2048

    /// What the drops of one picture need.
    struct Scene {
        let settings: WeatherSettings
        let field: WeatherField
        let cover: any MTLTexture
        let uniforms: WeatherCoverUniforms
        var isWet: Bool { settings.wetness > 0 }

        /// For surfaces that rain makes wet.
        func bindCover(to encoder: any MTLRenderCommandEncoder) {
            var values = uniforms
            encoder.setFragmentBytes(&values, length: MemoryLayout<WeatherCoverUniforms>.stride, index: 20)
            encoder.setFragmentTexture(cover, index: 19)
        }
    }

    struct Place {
        let field: WeatherField
        let uniforms: WeatherCoverUniforms
        let middle: SIMD2<Double>
        let top, depth, half: Double
    }

    /// Where the drops are, and which part of the scene the picture of the shelter shows.
    static func place(_ settings: WeatherSettings, _ packet: RenderPacket, tick: Int64? = nil) -> Place {
        let camera = packet.cameraPositionWorld
        let field = WeatherField(settings, seconds: TimeClock.ticksToSeconds(tick ?? packet.evaluatedTick), camera: camera, forward: packet.activeCamera.forward)
        // The picture moves in steps, so that it lasts while the camera moves a little.
        let step = field.reach / 16, half = field.reach * 0.66
        let ahead = SIMD2(packet.activeCamera.forward.x, packet.activeCamera.forward.z) * 0.3 * field.reach
        let above = SIMD2(camera.x, camera.z) + field.drift * camera.y
        let middle = ((above + ahead) / step).rounded(.toNearestOrAwayFromZero) * step, from = middle - above
        var low = camera.y - 60 * settings.scale, high = camera.y + 60 * settings.scale
        if packet.sceneBounds.isValid {
            low = max(packet.sceneBounds.min.y, camera.y - 2_000 * settings.scale)
            high = min(packet.sceneBounds.max.y, camera.y + 2_000 * settings.scale)
        }
        let margin = 0.5 * settings.scale
        (low, high) = (min(low, high) - margin, max(low, high) + margin)
        let period = 512.0, pattern = SIMD2(camera.x, camera.z) / settings.scale
        let puddles = pattern - (pattern / period).rounded(.down) * period
        return Place(field: field, uniforms: WeatherCoverUniforms(
            shear: SIMD4(Float(-field.drift.x), Float(-field.drift.y), Float(from.x), Float(from.y)),
            range: SIMD4(Float(high - camera.y), Float(1 / (high - low)), Float(1 / half), Float(0.05 * settings.scale / (high - low))),
            look: SIMD4(Float(settings.wetness), Float(puddles.x), Float(puddles.y), Float(settings.scale))),
            middle: middle, top: high, depth: high - low, half: half)
    }

    /// Nil in fair weather, and when the picture has no room for it. `tick` is the moment, usually that of the packet.
    func prepare(_ packet: RenderPacket, tick: Int64? = nil, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer, frame: FrameUniforms,
                 forRender: Bool, table: ViewportDrawTable?) -> Scene? {
        guard let settings = packet.environment.weather, settings.isValid else { return nil }
        let place = Self.place(settings, packet, tick: tick), field = place.field, uniforms = place.uniforms
        let key = Key(scene: packet.sceneIdentity, forRender: forRender, middle: place.middle, drift: field.drift, top: place.top, depth: place.depth, half: place.half)
        if table?.paintMaps == nil, let ready = kept.withLockUnchecked({ $0?.key == key ? $0?.texture : nil }) {
            return Scene(settings: settings, field: field, cover: ready, uniforms: uniforms)
        }
        // Always a new one, because a picture on another thread may still read the last.
        guard let texture = Self.texture(encoder.device) else { return nil }
        var frame = frame
        frame.lightViewProjMatrix = Self.matrix(uniforms)
        guard encoder.encodeDepth(commandBuffer: commandBuffer, packet: packet, frame: frame, texture: texture, clear: true, windowed: true,
                                  forRender: forRender, table: table) else {
            kept.withLockUnchecked { $0 = nil }
            return Scene(settings: settings, field: field, cover: texture, uniforms: uniforms)
        }
        kept.withLockUnchecked { $0 = Kept(key: key, texture: texture) }
        commandBuffer.addCompletedHandler { [weak self] buffer in
            guard buffer.status != .completed else { return }
            self?.kept.withLockUnchecked { $0 = nil }
        }
        return Scene(settings: settings, field: field, cover: texture, uniforms: uniforms)
    }

    /// Looks down along the falling rain, with -z at the top.
    static func matrix(_ c: WeatherCoverUniforms) -> simd_float4x4 {
        let n = c.range.z
        return simd_float4x4(rows: [SIMD4(n, -c.shear.x * n, 0, -c.shear.z * n), SIMD4(0, c.shear.y * n, -n, c.shear.w * n),
                                    SIMD4(0, -c.range.y, 0, c.range.x * c.range.y), SIMD4(0, 0, 0, 1)])
    }

    private static func texture(_ device: any MTLDevice) -> (any MTLTexture)? {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: side, height: side, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .private
        let made = device.makeTexture(descriptor: descriptor)
        made?.label = "MacPoly.Weather.Cover"
        return made
    }

    /// A traced picture in linear light with rain or snow over it, or the same one in fair weather. Drops are drawn after the noise is gone,
    /// so no filter can take them for noise, and clear glass does not hide them.
    func draw(over source: any MTLTexture, part: InkPart, packet: RenderPacket, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer,
              forRender: Bool, tick: Int64? = nil) throws -> any MTLTexture {
        guard packet.environment.weather != nil else { return source }
        let setup = encoder.buildLightingAndFrame(packet: packet, width: part.fullWidth, height: part.fullHeight, shadingMode: .sceneLit, forRender: forRender)
        guard let scene = prepare(packet, tick: tick, encoder: encoder, commandBuffer: commandBuffer, frame: setup.frame, forRender: forRender, table: nil) else {
            return source
        }
        func texture(_ format: MTLPixelFormat, _ usage: MTLTextureUsage, _ storage: MTLStorageMode, _ name: String) throws -> any MTLTexture {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: format, width: source.width, height: source.height, mipmapped: false)
            descriptor.usage = usage
            descriptor.storageMode = storage
            guard let made = encoder.device.makeTexture(descriptor: descriptor) else {
                throw PolyMetalError.textureAllocationFailed(width: source.width, height: source.height)
            }
            made.label = "MacPoly.Weather.\(name)"
            return made
        }
        let old = pictures.withLockUnchecked { $0 }
        let fits = old.map { $0.color.width == source.width && $0.color.height == source.height && $0.color.pixelFormat == source.pixelFormat
            && $0.color.storageMode == source.storageMode && $0.color !== source } ?? false
        let color = try fits ? old!.color : texture(source.pixelFormat, [.renderTarget, .shaderRead, .shaderWrite], source.storageMode, "Picture")
        let depth = try fits ? old!.depth : texture(.depth32Float, [.renderTarget, .shaderRead], .private, "Depth")
        pictures.withLockUnchecked { $0 = (color, depth) }
        guard let copy = commandBuffer.makeBlitCommandEncoder() else { return source }
        copy.copy(from: source, to: color)
        copy.endEncoding()
        var frame = setup.frame
        frame.lightViewProjMatrix = part.crop * frame.viewProjMatrix
        _ = encoder.encodeDepth(commandBuffer: commandBuffer, packet: packet, frame: frame, texture: depth, clear: false, windowed: false, forRender: forRender, table: nil)
        draw(scene, over: color, depth: depth, packet: packet, frame: setup.frame, lights: setup.lights,
             sky: encoder.cache.hdriTexture(for: packet.environment, images: packet.images), sampler: encoder.cache.hdriSampler, height: part.fullHeight,
             part: part, depthState: encoder.pipelines.depthLessEqualNoWrite, commandBuffer: commandBuffer)
        return color
    }

    /// Draws the drops over `color`, behind everything in `depth`. `height` is that of the whole picture, of which this may be a part.
    func draw(_ scene: Scene, over color: any MTLTexture, depth: any MTLTexture, packet: RenderPacket, frame: FrameUniforms, lights: [LightUniform],
              sky: any MTLTexture, sampler: any MTLSamplerState, height: Int, part: InkPart? = nil,
              depthState: any MTLDepthStencilState, commandBuffer: any MTLCommandBuffer) {
        guard let pipelines = try? SharedShaders.weather(device: commandBuffer.device) else { return }
        let camera = packet.activeCamera, view = camera.cameraRelativeViewMatrix, projection = camera.projMatrixFloat
        let crop = part?.crop ?? matrix_identity_float4x4
        let real = frame.flags & FrameUniforms.flagCalibrated != 0
        var uniforms = WeatherFrameUniforms(
            viewProj: crop * frame.viewProjMatrix,
            right: SIMD4(view.columns.0.x, view.columns.1.x, view.columns.2.x, 0), up: SIMD4(view.columns.0.y, view.columns.1.y, view.columns.2.y, 0),
            pixel: SIMD4(2 / max(abs(projection.columns.1.y) * Float(height), 1e-9), camera.orthoWidth == nil ? 0 : 1,
                         scene.field.seconds, Float(scene.settings.scale)),
            sky: SIMD4(frame.hdriParams.x, max(frame.hdriParams.w, 0), real ? 1 : 0, Float(min(lights.count, Int(frame.lightCount)))),
            fog: frame.fogColorAndDensity, fogMore: SIMD4(frame.fogHeightParams.z, frame.fogHeightParams.w, 0, 0), cover: scene.uniforms,
            toWorld: (crop * frame.viewProjMatrix).inverse, veil: SIMD4(scene.field.veil, Float(140 * scene.settings.scale), Float(part?.left ?? 0), Float(part?.top ?? 0)))
        let wide = color.pixelFormat == .rgba32Float
        let lamps = lights.isEmpty ? [LightUniform(position: .zero, kind: 0, direction: SIMD3(0, -1, 0), range: 0, color: .zero, intensity: 0, castsShadows: false)] : lights
        if uniforms.veil.x > 0 {
            let over = MTLRenderPassDescriptor()
            over.colorAttachments[0].texture = color
            over.colorAttachments[0].loadAction = .load
            over.colorAttachments[0].storeAction = .store
            guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: over) else { return }
            encoder.label = "MacPoly.Weather.Veil"
            encoder.setRenderPipelineState(wide ? pipelines.wideVeil : pipelines.veil)
            encoder.setVertexBytes(&uniforms, length: MemoryLayout<WeatherFrameUniforms>.stride, index: 0)
            encoder.setVertexTexture(sky, index: 1)
            encoder.setVertexSamplerState(sampler, index: 0)
            encoder.setFragmentBytes(&uniforms, length: MemoryLayout<WeatherFrameUniforms>.stride, index: 0)
            lamps.withUnsafeBytes { encoder.setFragmentBytes($0.baseAddress!, length: $0.count, index: 2) }
            encoder.setFragmentTexture(depth, index: 0)
            encoder.setFragmentTexture(scene.cover, index: 1)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
        }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = color
        pass.colorAttachments[0].loadAction = .load
        pass.colorAttachments[0].storeAction = .store
        pass.depthAttachment.texture = depth
        pass.depthAttachment.loadAction = .load
        pass.depthAttachment.storeAction = .store
        guard let encoder = commandBuffer.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.label = "MacPoly.Weather"
        defer { encoder.endEncoding() }
        encoder.setDepthStencilState(depthState)
        encoder.setCullMode(.none)
        encoder.setVertexBytes(&uniforms, length: MemoryLayout<WeatherFrameUniforms>.stride, index: 0)
        lamps.withUnsafeBytes { encoder.setVertexBytes($0.baseAddress!, length: $0.count, index: 2) }
        encoder.setVertexTexture(scene.cover, index: 0)
        encoder.setVertexTexture(sky, index: 1)
        encoder.setVertexSamplerState(sampler, index: 0)
        var snow: UInt32 = scene.settings.kind == .snow ? 1 : 0
        encoder.setVertexBytes(&snow, length: 4, index: 3)
        for (groups, pipeline, copies) in [(scene.field.splashes, wide ? pipelines.wideSplashes : pipelines.splashes, 2),
                                           (scene.field.drops.reversed(), wide ? pipelines.wideDrops : pipelines.drops, 1)] where !groups.isEmpty {
            encoder.setRenderPipelineState(pipeline)
            for group in groups where group.count > 0 {
                var values = group.uniforms
                encoder.setVertexBytes(&values, length: MemoryLayout<WeatherGroupUniforms>.stride, index: 1)
                encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4, instanceCount: group.count * copies)
            }
        }
    }
}

extension MetalPathTracer {
    /// The traced light with rain or snow, in fair weather the same texture.
    func drawWeather(over source: any MTLTexture, part: InkPart, packet: RenderPacket, commands: any MTLCommandBuffer, forRender: Bool) throws -> any MTLTexture {
        guard packet.environment.weather != nil else { return source }
        let raster = try SceneRenderEncoder(device: device, pipelines: SharedShaders.raster(device: device, bundle: .main), cache: resourceCache)
        return try raster.weather.draw(over: source, part: part, packet: packet, encoder: raster, commandBuffer: commands, forRender: forRender)
    }

    /// The same for some rows or all of a picture that is kept outside of the graphics chip.
    func drawWeather(on pixels: inout [SIMD4<Float>], part: InkPart, packet: RenderPacket, forRender: Bool) throws {
        guard packet.environment.weather != nil, !pixels.isEmpty else { return }
        let source = try makeTexture(pixelFormat: .rgba32Float, width: part.width, height: part.height, usage: .shaderRead, storage: .shared, label: "MacPoly.Weather.Light")
        let region = MTLRegionMake2D(0, 0, part.width, part.height)
        pixels.withUnsafeBytes { source.replace(region: region, mipmapLevel: 0, withBytes: $0.baseAddress!, bytesPerRow: part.width * 16) }
        guard let commands = commandQueue.makeCommandBuffer() else { throw PolyMetalError.commandExecutionFailed("Could not start drawing the weather.") }
        commands.label = "MacPoly.PT.Weather"
        let result = try drawWeather(over: source, part: part, packet: packet, commands: commands, forRender: forRender)
        commands.commit()
        try finish(commands) { $0 }
        pixels.withUnsafeMutableBytes { result.getBytes($0.baseAddress!, bytesPerRow: part.width * 16, from: region, mipmapLevel: 0) }
    }
}
