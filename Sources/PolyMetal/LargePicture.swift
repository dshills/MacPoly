import Foundation
import Metal
import PolyCore
import PolyEvaluation
import simd

/// Finished rows of a large picture, from left to right and top to bottom.
public struct LargePictureRows: Sendable {
    /// The first row, and how many follow.
    public let row, count: Int
    /// Linear light with alpha, the glow of the scene and the ink lines of drawn materials, before lens effects.
    public let linear: [SIMD4<Float>]
    /// The same without the glow, for separate passes. Empty unless they were asked for.
    var plain: [SIMD4<Float>] = []
    /// Colors for the screen or a PNG file.
    public let rgba8: [UInt8]
}

/// How a large picture is cut up. The defaults keep memory within a limit at any width.
public struct LargePicturePlan: Sendable, Equatable {
    public static let maximumSide = 16384

    public let width, height: Int
    /// Rows traced before they are cleaned, and pixels across that one tile traces.
    public let rows, tileWidth: Int
    public let transparentBackground: Bool
    /// Whether both halves stay in memory until the picture is traced, about 260 MB at most.
    var isMeasuredWhole: Bool

    public init(width: Int, height: Int, rows: Int? = nil, tileWidth: Int = 512, transparentBackground: Bool = false) {
        self.width = width
        self.height = height
        // Both halves of a row take 104 bytes per pixel.
        self.rows = rows ?? min(256, max(32, 200_000_000 / (104 * max(1, width))))
        self.tileWidth = tileWidth
        self.transparentBackground = transparentBackground
        isMeasuredWhole = width * height <= 2_500_000
    }

    func validate() throws {
        guard (1...Self.maximumSide).contains(width), (1...Self.maximumSide).contains(height), rows > 0, tileWidth > 0 else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }
    }
}

public extension MetalPathTracer {
    /// Renders a picture of up to 16,384 pixels a side, and hands out its finished rows from top to bottom.
    ///
    /// Every pixel is traced once, in tiles that show no edges: samples, cleaning and lens effects all go by the place in the whole
    /// picture. Rows that later ones no longer need are let go, so memory depends on the width and not on the height.
    func renderLarge(
        packet: RenderPacket, plan: LargePicturePlan, settings: PathTracerSettings,
        nextCameraViewProjMatrix: simd_float4x4? = nil, isCancelled: @escaping @Sendable () -> Bool = { false }, progress: (Double) -> Void = { _ in },
        consume: @escaping (LargePictureRows) throws -> Void
    ) throws {
        try plan.validate()
        guard !isCancelled() else { throw CancellationError() }
        guard device.supportsRaytracing else {
            throw PolyMetalError.unsupportedFeature("Metal ray tracing not supported on this GPU")
        }
        guard !packet.hasBlockingErrors else {
            throw PolyMetalError.commandExecutionFailed("The evaluated frame has blocking diagnostics.")
        }
        try traceStrips(packet: packet, plan: plan, settings: settings.focused(by: packet.activeCamera),
                        nextCameraViewProjMatrix: nextCameraViewProjMatrix, isCancelled: isCancelled, progress: progress, consume: consume)
    }
}

extension MetalPathTracer {
    /// Full, opaque stills only. External filters see linear RGB, never an
    /// already tone-mapped PNG. Existing delivery and recovery stay native.
    public func renderPortrait(packet: RenderPacket, width: Int, height: Int,
                               settings: PathTracerSettings, finish: PortraitFinish,
                               isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> PathTraceOutput {
        let start = Date()
        try PortraitFinish.validate(width: width, height: height, settings: settings)
        try finish.prepare(packet)
        guard device.supportsRaytracing else { throw PolyMetalError.unsupportedFeature("Metal tracing required.") }
        let plan = LargePicturePlan(width: width, height: height)
        var linear = [SIMD4<Float>](), bytes = [UInt8]()
        do {
            try traceStrips(packet: packet, plan: plan, settings: settings.focused(by: packet.activeCamera),
                            nextCameraViewProjMatrix: nil, isCancelled: isCancelled, useOIDN: finish.denoise) { rows in
                if finish.display { linear += rows.linear } else { bytes += rows.rgba8 }
            }
        } catch let failure as TraceBatchFailure {
            forgetUploads()
            throw failure
        }
        if finish.display {
            bytes = try PortraitFilm.agx(linear, width: width, height: height,
                                         stops: packet.environment.exposureStops, cancelled: isCancelled)
        }
        guard !isCancelled() else { throw CancellationError() }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: width, height: height, transparentBackground: false)
        return PathTraceOutput(width: width, height: height, samplesRendered: settings.samplesPerPixel,
                               pngData: png, rgba8SRGBBytes: bytes, aovs: nil,
                               renderTimeMilliseconds: Date().timeIntervalSince(start) * 1000, usedHardwareRayTracing: true)
    }

    /// An ordinary picture, traced in two halves and cleaned by the noise they show, like a large one.
    func renderCleaned(
        packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool, forRender: Bool,
        nextCameraViewProjMatrix: simd_float4x4?, isCancelled: @escaping @Sendable () -> Bool
    ) throws -> PathTraceOutput {
        let start = Date()
        let settings = settings.focused(by: packet.activeCamera)
        guard !isCancelled() else { throw CancellationError() }
        guard device.supportsRaytracing else {
            throw PolyMetalError.unsupportedFeature("Metal ray tracing not supported on this GPU")
        }
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }
        let transparent = transparentBackground || (packet.environment.preset == .transparent && forRender)
        if settings.enableDenoiser, width * height <= 2_500_000 {
            do {
                return try renderCleanedGPU(packet: packet, width: width, height: height, settings: settings,
                                            transparent: transparent, forRender: forRender,
                                            nextCameraViewProjMatrix: nextCameraViewProjMatrix,
                                            isCancelled: isCancelled, start: start)
            } catch let failure as TraceBatchFailure {
                forgetUploads()
                throw failure
            }
        }
        var rgba8: [UInt8] = [], linear: [SIMD4<Float>] = []
        var layers = settings.enableAOVExport ? FilmHalf(empty: 0) : nil
        rgba8.reserveCapacity(width * height * 4)
        do {
            try traceStrips(packet: packet, plan: LargePicturePlan(width: width, height: height, transparentBackground: transparentBackground),
                            settings: settings, forRender: forRender, nextCameraViewProjMatrix: nextCameraViewProjMatrix, isCancelled: isCancelled,
                            keepsPlain: settings.enableAOVExport, halves: { layers?.appendLayers($0, $1, share: $2) }) { rows in
                rgba8 += rows.rgba8
                if settings.enableAOVExport { linear += rows.plain }
            }
        } catch let failure as TraceBatchFailure {
            forgetUploads()
            throw failure
        }
        guard !isCancelled() else { throw CancellationError() }
        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba8, width: width, height: height, transparentBackground: transparent)
        let bundle = try layers.map { layers in
            func texture<T>(_ values: [T], _ format: MTLPixelFormat, _ name: String) throws -> any MTLTexture {
                let texture = try makeTexture(pixelFormat: format, width: width, height: height, usage: .shaderRead,
                                              storage: .shared, label: "MacPoly.PT.Pass." + name)
                values.withUnsafeBytes {
                    texture.replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
                                    withBytes: $0.baseAddress!, bytesPerRow: width * MemoryLayout<T>.stride)
                }
                return texture
            }
            return try encodeAOVBundle(linearBeautyTexture: texture(linear, .rgba32Float, "Color"),
                albedoTexture: texture(layers.albedo.map { SIMD4<Float16>($0) }, .rgba16Float, "Albedo"),
                normalTexture: texture(layers.normal.map { SIMD4<Float16>($0) }, .rgba16Float, "Normal"),
                depthTexture: texture(layers.depth, .r32Float, "Depth"), width: width, height: height, transparentBackground: transparent)
        }
        return PathTraceOutput(width: width, height: height, samplesRendered: Self.halfSamples(settings), pngData: png, rgba8SRGBBytes: rgba8,
                               aovs: bundle, renderTimeMilliseconds: Date().timeIntervalSince(start) * 1000, usedHardwareRayTracing: true)
    }

    /// The linear picture and surface layers of an ordinary render, before lens effects, for a compositing graph to work on.
    /// It runs the same steps as `renderCleaned`, so a graph that changes nothing shows exactly the normal picture. `rows` cuts it into strips.
    func cleanedPlanes(packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool, rows: Int? = nil,
                       isCancelled: @escaping @Sendable () -> Bool) throws -> TracedPlanes {
        var layers = FilmHalf(empty: 0), linear = [SIMD4<Float>]()
        linear.reserveCapacity(width * height)
        do {
            try traceStrips(packet: packet, plan: LargePicturePlan(width: width, height: height, rows: rows, transparentBackground: transparentBackground),
                            settings: settings.focused(by: packet.activeCamera), nextCameraViewProjMatrix: nil, isCancelled: isCancelled,
                            halves: { layers.appendLayers($0, $1, share: $2) }) { linear += $0.linear }
        } catch let failure as TraceBatchFailure {
            forgetUploads()
            throw failure
        }
        guard !isCancelled() else { throw CancellationError() }
        return TracedPlanes(width: width, height: height, beauty: linear, albedo: layers.albedo, normal: layers.normal, depth: layers.depth)
    }

    /// The measure that a normal render takes when it cannot measure the whole picture.
    func smallScale(packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings, transparentBackground: Bool,
                    isCancelled: @escaping @Sendable () -> Bool) throws -> FilmScale {
        let recovery = TraceRecovery(wait: recoveryWait)
        let prepared = try prepareScene(packet: packet, forRender: true, recovery: recovery, isCancelled: isCancelled)
        return try HalfTracer(tracer: self, packet: packet, prepared: prepared, settings: settings.focused(by: packet.activeCamera),
                              transparent: transparentBackground || packet.environment.preset == .transparent, nextCamera: nil, recovery: recovery)
            .scale(of: SIMD2(width, height), isCancelled: isCancelled)
    }

    /// Zero-copy GPU path for ordinary denoised renders (<= 2.5M pixels): traces both halves into private GPU textures,
    /// measures scale, denoises, draws ink, and resolves sRGB entirely on GPU before a single compact readback.
    private func renderCleanedGPU(
        packet: RenderPacket, width: Int, height: Int, settings: PathTracerSettings,
        transparent: Bool, forRender: Bool, nextCameraViewProjMatrix: simd_float4x4?,
        isCancelled: @escaping @Sendable () -> Bool, start: Date
    ) throws -> PathTraceOutput {
        let recovery = TraceRecovery(wait: recoveryWait)
        let prepared = try prepareScene(packet: packet, forRender: forRender, recovery: recovery, isCancelled: isCancelled)
        let tracer = HalfTracer(tracer: self, packet: packet, prepared: prepared, settings: settings,
                                transparent: transparent, nextCamera: nextCameraViewProjMatrix, recovery: recovery)
        let samples = Self.halfSamples(settings)
        let share = Float(samples / 2) / Float(samples)
        let halves = try tracer.traceTextures(film: SIMD2(width, height), left: 0, top: 0,
                                              width: width, height: height, samples: samples,
                                              isCancelled: isCancelled)

        let denoiser = try FilmDenoiser(device: device, queue: commandQueue, recovery: recovery, simulatedFailure: simulatedFailure)
        let scale = try denoiser.measureScale(first: halves.0, second: halves.1, width: width, height: height)

        let glow = SceneGlow(packet, settings)
        let needLinearCPU = packet.filmColor != nil || settings.enableAOVExport || glow != nil
        let denoisedTex = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height,
                                          usage: [.shaderRead, .shaderWrite],
                                          storage: needLinearCPU ? .shared : .private,
                                          label: "MacPoly.PT.Large.Denoised")
        try denoiser.denoiseGPU(first: halves.0, second: halves.1, width: width, height: height,
                                scale: scale, output: denoisedTex, isCancelled: isCancelled)
        guard !isCancelled() else { throw CancellationError() }

        let hasInk = prepared.maps.hasInk
        let ink = hasInk ? InkRenderer() : nil
        let targetSRGB: (any MTLTexture)? = packet.filmColor == nil
            ? try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height,
                              usage: .shaderWrite, storage: .shared, label: "MacPoly.PT.Large.Screen")
            : nil

        var aovTextures: (albedo: any MTLTexture, normal: any MTLTexture, depth: any MTLTexture)?
        if settings.enableAOVExport {
            aovTextures = (
                try makeTexture(pixelFormat: .rgba16Float, width: width, height: height,
                                usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.PT.Pass.Albedo"),
                try makeTexture(pixelFormat: .rgba16Float, width: width, height: height,
                                usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.PT.Pass.Normal"),
                try makeTexture(pixelFormat: .r32Float, width: width, height: height,
                                usage: [.shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.PT.Pass.Depth")
            )
        }

        // Match the striped path. Precipitation must survive denoising and
        // receive the same glow and lens treatment as the rest of the scene.
        let developed: any MTLTexture
        if packet.environment.weather != nil {
            developed = try recovery.run(cancelled: isCancelled) {
                guard let commands = commandQueue.makeCommandBuffer() else {
                    throw PolyMetalError.commandExecutionFailed("Could not start drawing the weather.")
                }
                commands.label = "MacPoly.PT.Weather"
                let picture = try drawWeather(over: denoisedTex, part: InkPart(denoisedTex), packet: packet,
                                              commands: commands, forRender: forRender)
                commands.commit()
                try finish(commands) { $0 }
                return picture
            }
        } else {
            developed = denoisedTex
        }
        // The glow lies under the lines, and the separate passes stay without it.
        let shining = try glow.map { try glowing(developed, $0) } ?? developed
        var linearSource: any MTLTexture = shining, plainSource: any MTLTexture = developed
        var light: (any MTLTexture)?
        if hasInk || targetSRGB != nil || aovTextures != nil {
            (linearSource, plainSource, light) = try recovery.run(cancelled: isCancelled) {
                guard let commands = commandQueue.makeCommandBuffer() else {
                    throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for lens effects.")
                }
                commands.label = "MacPoly.PT.Large.Lens"
                var src: any MTLTexture = shining, plain: any MTLTexture = developed
                var light: (any MTLTexture)?
                if let ink {
                    let part = InkPart(left: 0, top: 0, width: width, height: height, fullWidth: width, fullHeight: height)
                    src = try drawInk(ink, over: src, part: part, packet: packet, commands: commands, forRender: forRender)
                    if glow != nil, settings.enableAOVExport {
                        plain = try drawInk(ink, over: plain, part: part, packet: packet, commands: commands, forRender: forRender)
                    }
                }
                if glow == nil { plain = src }
                if glow != nil, transparent, packet.filmColor == nil { light = try encodeLight(of: src, packet: packet, commands: commands) }
                if let targetSRGB {
                    let effects = packet.environment.postProcess
                    try encodeResolveSRGB(commandBuffer: commands, linearBeauty: src, outputSRGB: targetSRGB,
                                      exposureStops: packet.environment.exposureStops, transparentBackground: transparent,
                                      applyToneMap: true, encodeSRGB: true, toneMapper: effects.toneMapper,
                                      anamorphicGlare: effects.anamorphicGlare, chromaticAberration: effects.chromaticAberration,
                                      vignetteIntensity: effects.vignetteIntensity, colorLook: effects.colorLook,
                                      filmGrain: effects.filmGrain,
                                      tileInfo: SIMD4(0, 0, UInt32(width), UInt32(height)))
                }
                if let aovs = aovTextures {
                    try denoiser.encodeCombineAOVs(commandBuffer: commands, first: halves.0, second: halves.1,
                                                   outAlbedo: aovs.albedo, outNormal: aovs.normal, outDepth: aovs.depth,
                                                   width: width, height: height, share: share)
                }
                commands.commit()
                try finish(commands) { $0 }
                return (src, plain, light)
            }
        }
        guard !isCancelled() else { throw CancellationError() }

        var rgba8: [UInt8]
        if let film = packet.filmColor {
            var linear = [SIMD4<Float>](repeating: .zero, count: width * height)
            linear.withUnsafeMutableBytes {
                linearSource.getBytes($0.baseAddress!, bytesPerRow: width * 16,
                                      from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            rgba8 = film.displayRGBA8(linear, premultiplied: true, dither: FineDither(width: width, top: 0))
            if glow != nil, transparent { GlowPicture.uncover(&rgba8, light: film.lightRGBA8(linear, dither: FineDither(width: width, top: 0))) }
        } else {
            var out = [UInt8](repeating: 0, count: width * height * 4)
            out.withUnsafeMutableBytes {
                targetSRGB!.getBytes($0.baseAddress!, bytesPerRow: width * 4,
                                     from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            rgba8 = out
            if let light { GlowPicture.uncover(&rgba8, light: bytes(of: light)) }
        }

        let png = try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: rgba8, width: width, height: height, transparentBackground: transparent)
        let bundle = try aovTextures.map { aovs in
            try encodeAOVBundle(linearBeautyTexture: plainSource,
                                albedoTexture: aovs.albedo,
                                normalTexture: aovs.normal,
                                depthTexture: aovs.depth,
                                width: width, height: height, transparentBackground: transparent)
        }
        return PathTraceOutput(width: width, height: height, samplesRendered: samples, pngData: png, rgba8SRGBBytes: rgba8,
                               aovs: bundle, renderTimeMilliseconds: Date().timeIntervalSince(start) * 1000, usedHardwareRayTracing: true)
    }

    /// Brightness and distance of a picture in tiles, from a small version of it.
    func filmScale(packet: RenderPacket, prepared: PreparedScene, settings: PathTracerSettings, plan: PathTraceTilePlan,
                   nextCameraViewProjMatrix: simd_float4x4?, recovery: TraceRecovery, isCancelled: @escaping @Sendable () -> Bool) throws -> FilmScale {
        var tracer = HalfTracer(tracer: self, packet: packet, prepared: prepared, settings: settings,
                                transparent: plan.transparentBackground || packet.environment.preset == .transparent,
                                nextCamera: nextCameraViewProjMatrix, recovery: recovery)
        tracer.tiles = plan
        let width = min(plan.width, 256), height = min(max(1, plan.height * width / plan.width), 1024)
        let small = try tracer.trace(film: SIMD2(width, height), left: 0, top: 0, width: width, height: height,
                                     samples: min(8, max(2, settings.samplesPerPixel)), isCancelled: isCancelled)
        return FilmScale(small.0, small.1)
    }

    /// Guide textures round to half precision once per batch. Composite tiles must use the same boundaries.
    static func halfBatchSize(dense: Bool) -> Int { dense ? 2 : 8 }

    /// Two halves need a sample each.
    private static func halfSamples(_ settings: PathTracerSettings) -> Int { max(2, min(4096, settings.samplesPerPixel)) }

    /// Traces rows from top to bottom, cleans them, applies the lens and hands them out. `halves` also gets both halves as they were traced,
    /// and how much the second one counts.
    private func traceStrips(
        packet: RenderPacket, plan: LargePicturePlan, settings: PathTracerSettings, forRender: Bool = true, nextCameraViewProjMatrix: simd_float4x4?,
        isCancelled: @escaping @Sendable () -> Bool, progress: (Double) -> Void = { _ in }, keepsPlain: Bool = false,
        useOIDN: Bool = false, halves: (FilmHalf, FilmHalf, Float) -> Void = { _, _, _ in }, consume: @escaping (LargePictureRows) throws -> Void
    ) throws {
        let recovery = TraceRecovery(wait: recoveryWait)
        let prepared = try prepareScene(packet: packet, forRender: forRender, recovery: recovery, isCancelled: isCancelled)
        let tracer = HalfTracer(tracer: self, packet: packet, prepared: prepared, settings: settings,
                                transparent: plan.transparentBackground || (packet.environment.preset == .transparent && forRender),
                                nextCamera: nextCameraViewProjMatrix, recovery: recovery, guideThroughClear: useOIDN)
        let lens = LensStrips(tracer: self, packet: packet, plan: plan, glow: SceneGlow(packet, settings), keepsPlain: keepsPlain,
                              transparent: tracer.transparent, hasInk: prepared.maps.hasInk, forRender: forRender,
                              recovery: recovery, isCancelled: isCancelled, output: consume)
        // Glow comes from the whole picture, so its rows wait until the last one is traced.
        let develop = try lens.glow.map { try GlowRows($0, plan: plan, isCancelled: isCancelled, output: { try lens.append($0, $1) }) }
        var done = 0
        let finished: ([SIMD4<Float>]) throws -> Void = { rows in
            var rows = rows
            let count = rows.count / plan.width
            try recovery.run(cancelled: isCancelled) {
                try self.drawWeather(on: &rows, part: InkPart(left: 0, top: done, width: plan.width, height: count, fullWidth: plan.width, fullHeight: plan.height),
                                     packet: packet, forRender: forRender)
            }
            done += count
            if let develop { try develop.append(rows) } else { try lens.append(rows) }
        }
        var strips: FilmStrips?
        func clean(_ scale: FilmScale) throws -> FilmStrips {
            try FilmStrips(denoiser: FilmDenoiser(device: device, queue: commandQueue, recovery: recovery, simulatedFailure: simulatedFailure),
                           width: plan.width, height: plan.height, scale: scale) { _, pixels in try finished(pixels) }
        }
        // All parts are cleaned by one brightness and distance. A picture of ordinary size is kept until it can be measured whole.
        // A larger one is measured on a small version, traced for this alone.
        var whole: (FilmHalf, FilmHalf)?
        if settings.enableDenoiser, plan.isMeasuredWhole {
            whole = (FilmHalf(empty: 0), FilmHalf(empty: 0))
        } else if settings.enableDenoiser {
            strips = try clean(tracer.scale(of: SIMD2(plan.width, plan.height), isCancelled: isCancelled))
        }
        let film = SIMD2(plan.width, plan.height)
        let samples = Self.halfSamples(settings)
        let share = Float(samples / 2) / Float(samples) // An odd number gives the first half one more.
        for top in stride(from: 0, to: plan.height, by: plan.rows) {
            let rows = min(plan.rows, plan.height - top)
            try autoreleasepool {
                var first = FilmHalf(empty: plan.width * rows), second = first
                for left in stride(from: 0, to: plan.width, by: plan.tileWidth) {
                    let width = min(plan.tileWidth, plan.width - left)
                    let tile = try autoreleasepool {
                        try tracer.trace(film: film, left: left, top: top, width: width, height: rows, samples: samples, isCancelled: isCancelled)
                    }
                    first.paste(tile.0, width: width, at: left, across: plan.width)
                    second.paste(tile.1, width: width, at: left, across: plan.width)
                    progress((Double(top) * Double(plan.width) + Double(rows * (left + width))) / (Double(plan.width) * Double(plan.height)))
                }
                halves(first, second, share)
                if whole != nil {
                    whole!.0.append(first)
                    whole!.1.append(second)
                } else if let strips {
                    try strips.append(first, second, isCancelled: isCancelled)
                } else {
                    try finished(zip(first.color, second.color).map { $0 + ($1 - $0) * share })
                }
            }
        }
        if let whole {
            if useOIDN {
                try finished(PortraitFilm.denoised(whole.0, whole.1, share: share, width: plan.width,
                                                  height: plan.height, cancelled: isCancelled))
            } else {
                try clean(FilmScale(whole.0, whole.1)).append(whole.0, whole.1, isCancelled: isCancelled)
            }
        }
    }
}

public extension MetalPathTracer {
    /// Measures nine small parts of a large picture and works out how long all of it takes.
    func estimateLarge(packet: RenderPacket, plan: LargePicturePlan, settings: PathTracerSettings,
                       isCancelled: @escaping @Sendable () -> Bool = { false }) throws -> LargePictureEstimate {
        try plan.validate()
        let settings = settings.focused(by: packet.activeCamera)
        let recovery = TraceRecovery(wait: recoveryWait), start = Date()
        let prepared = try prepareScene(packet: packet, forRender: true, recovery: recovery, isCancelled: isCancelled)
        let preparation = Date().timeIntervalSince(start)
        let tracer = HalfTracer(tracer: self, packet: packet, prepared: prepared, settings: settings,
                                transparent: plan.transparentBackground || packet.environment.preset == .transparent, nextCamera: nil, recovery: recovery)
        let film = SIMD2(plan.width, plan.height), width = min(256, plan.width), height = min(plan.rows, plan.height)
        func trace(_ part: Int, samples: Int) throws -> (FilmHalf, FilmHalf) {
            try tracer.trace(film: film, left: (plan.width - width) * (part % 3) / 2, top: (plan.height - height) * (part / 3) / 2,
                             width: width, height: height, samples: samples, isCancelled: isCancelled)
        }
        // The first commands also load the shaders and the scene.
        let warm = try trace(4, samples: 2)
        let samples = 4, tracing = Date()
        for part in 0..<9 { _ = try trace(part, samples: samples) }
        let sample = Date().timeIntervalSince(tracing) / Double(9 * width * height * samples)
        var pixel = 0.0
        if settings.enableDenoiser {
            let denoiser = try FilmDenoiser(device: device, queue: commandQueue, recovery: recovery)
            for _ in 0..<2 {
                let cleaning = Date()
                _ = try denoiser.denoise(warm.0, warm.1, width: width, height: height)
                pixel = Date().timeIntervalSince(cleaning) / Double(width * height)
            }
        }
        let pixels = Double(plan.width) * Double(plan.height)
        return LargePictureEstimate(seconds: preparation + pixels * (sample * Double(max(2, settings.samplesPerPixel)) + pixel))
    }
}

/// Traces a part of a picture in two halves: even samples in one and odd samples in the other.
///
/// The tracer averages by the number of samples a half already has, and picks its random path by the number of the sample in the
/// whole picture. So the two halves together hold the same samples as one picture would.
private struct HalfTracer {
    private struct Layers {
        let color, albedo, normal, depth: any MTLTexture
    }

    let tracer: MetalPathTracer
    let packet: RenderPacket
    let prepared: MetalPathTracer.PreparedScene
    let settings: PathTracerSettings
    let transparent: Bool
    let nextCamera: simd_float4x4?
    let recovery: TraceRecovery
    /// The camera and light limit of a picture in tiles.
    var tiles: PathTraceTilePlan?
    var guideThroughClear = false

    /// Brightness and distance of a picture of this size, from a small version of it.
    func scale(of film: SIMD2<Int>, isCancelled: @escaping @Sendable () -> Bool) throws -> FilmScale {
        let width = min(film.x, 256), height = min(max(1, film.y * width / film.x), 1024)
        let small = try trace(film: SIMD2(width, height), left: 0, top: 0, width: width, height: height,
                              samples: min(8, max(2, settings.samplesPerPixel)), isCancelled: isCancelled)
        return FilmScale(small.0, small.1)
    }

    func trace(film: SIMD2<Int>, left: Int, top: Int, width: Int, height: Int, samples: Int,
               isCancelled: @escaping @Sendable () -> Bool) throws -> (FilmHalf, FilmHalf) {
        let halves = try (0..<2).map { _ in try layers(width, height, storage: .shared) }
        // The first sample of a half overwrites what was there, so a lost tile simply starts again.
        try recovery.run(cancelled: isCancelled) {
            try trace(halves, film: film, left: left, top: top, width: width, height: height, samples: samples, isCancelled: isCancelled)
        }
        recovery.progress()
        return (read(halves[0], width, height), read(halves[1], width, height))
    }

    func traceTextures(film: SIMD2<Int>, left: Int, top: Int, width: Int, height: Int, samples: Int,
                       isCancelled: @escaping @Sendable () -> Bool) throws -> (FilmHalfTextures, FilmHalfTextures) {
        let halves = try (0..<2).map { _ in try layers(width, height, storage: .private) }
        try recovery.run(cancelled: isCancelled) {
            try trace(halves, film: film, left: left, top: top, width: width, height: height, samples: samples, isCancelled: isCancelled)
        }
        recovery.progress()
        return (
            FilmHalfTextures(color: halves[0].color, albedo: halves[0].albedo, normal: halves[0].normal, depth: halves[0].depth),
            FilmHalfTextures(color: halves[1].color, albedo: halves[1].albedo, normal: halves[1].normal, depth: halves[1].depth)
        )
    }

    private func trace(_ halves: [Layers], film: SIMD2<Int>, left: Int, top: Int, width: Int, height: Int, samples: Int,
                       isCancelled: @escaping @Sendable () -> Bool) throws {
        var uniforms = tracer.buildFrameUniforms(packet: packet, prepared: prepared, width: width, height: height,
            maxBounces: max(1, min(16, settings.maxBounces)), apertureFStop: settings.apertureFStop, focusDistance: settings.focusDistance,
            transparentBackground: transparent, seed: 0x9E37_79B9, motionBlurShutter: settings.motionBlurShutter,
            nextCameraViewProjMatrix: nextCamera)
        uniforms.sampling.w = guideThroughClear ? 1 : 0
        uniforms.cameraWorld.w = settings.bounceLimit(at: packet.environment.exposureStops)
        uniforms.tileInfo = SIMD4(UInt32(left), UInt32(top), UInt32(film.x), UInt32(film.y))
        if let tiles {
            uniforms.passInfo.w = PTTransportPasses.light(units: packet.calibratedLighting || tiles.calibrated, surfaces: packet.realisticSurfaces)
            if let limit = tiles.indirectClamp { uniforms.cameraWorld.w = limit }
            uniforms.shutterParams.y = tiles.transport.panoramic ? 1 : 0
            uniforms.shutterParams.z = Float(tiles.transport.eyeOffset)
            uniforms.shutterParams.w = Float(tiles.transport.convergenceDistance)
        }
        let dense = packet.instanceBatches.contains { (packet.meshes[$0.prototype.contentKey]?.triangleCount ?? 0) >= 100_000 }
        let base = dense ? 64 * 64 : packet.calibratedLighting ? 192 * 192 : 384 * 384
        // Smoke takes many more steps per ray, so each command covers fewer pixels.
        let budget = prepared.volumes.map { max(min(1024, base), base / $0.work(lights: min(ShaderConstants.maxLights, Int(prepared.lightCount)))) } ?? base
        let work = TraceWork(start: budget, fixed: prepared.volumes != nil,
                             hardwareRays: prepared.hasGeometry && tracer.device.supportsFamily(.apple9))
        var amounts: [ObjectIdentifier: Int] = [:]
        // With two commands in flight, one now and then finds no surface and still reports success. See `traceRegion`.
        var flight = TraceFlight<any MTLCommandBuffer>(serial: prepared.hasGeometry || dense, commit: { $0.commit() }) { [tracer] buffer in
            try tracer.finish(buffer) { "Part of a \(film.x)×\(film.y) picture: \($0)" }
            if let amount = amounts.removeValue(forKey: ObjectIdentifier(buffer)) {
                work.measured(seconds: buffer.gpuEndTime - buffer.gpuStartTime, amount: amount)
            }
        }
        defer { withExtendedLifetime(prepared) { flight.close() } }
        let multi = prepared.volumes == nil
        let halfCounts = [(samples + 1) / 2, samples / 2]
        let maxChunk = MetalPathTracer.halfBatchSize(dense: dense)
        if multi {
            for halfIndex in 0..<2 where halfCounts[halfIndex] > 0 {
                let half = halves[halfIndex]
                let total = halfCounts[halfIndex]
                for first in stride(from: 0, to: total, by: maxChunk) {
                    let count = min(maxChunk, total - first)
                    var row = 0
                    while row < height {
                        guard !isCancelled() else { throw CancellationError() }
                        guard let commands = tracer.commandQueue.makeCommandBuffer() else {
                            throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for a part of a picture.")
                        }
                        commands.label = "MacPoly.PT.Large"
                        let end = row + work.rows(width: width, samples: count, left: height - row,
                                                  height: height, resets: recovery.total)
                        uniforms.sampleIndex = UInt32(first)
                        uniforms.passInfo.z = UInt32(halfIndex)
                        try tracer.encodePathTraceSample(commandBuffer: commands, prepared: prepared, frameUniforms: uniforms,
                            accumBeauty: half.color, aovAlbedo: half.albedo, aovNormal: half.normal, aovDepth: half.depth,
                            rowRange: row..<end, sampleCount: count, sampleStep: 2)
                        amounts[ObjectIdentifier(commands)] = (end - row) * width * count
                        try flight.submit(commands, cancelled: isCancelled)
                        row = end
                    }
                }
            }
        } else {
            let batch = max(1, min(4, budget / (width * height)))
            let rows = work.rows(width: width, samples: batch, left: height, resets: recovery.total)
            for first in stride(from: 0, to: samples, by: batch) {
                for row in stride(from: 0, to: height, by: rows) {
                    guard !isCancelled() else { throw CancellationError() }
                    guard let commands = tracer.commandQueue.makeCommandBuffer() else {
                        throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for a part of a picture.")
                    }
                    commands.label = "MacPoly.PT.Large"
                    for sample in first..<min(first + batch, samples) {
                        let half = halves[sample & 1]
                        uniforms.sampleIndex = UInt32(sample / 2)
                        uniforms.passInfo.z = UInt32(sample - sample / 2)
                        try tracer.encodePathTraceSample(commandBuffer: commands, prepared: prepared, frameUniforms: uniforms,
                            accumBeauty: half.color, aovAlbedo: half.albedo, aovNormal: half.normal, aovDepth: half.depth,
                            rowRange: row..<min(row + rows, height))
                    }
                    try flight.submit(commands, cancelled: isCancelled)
                }
            }
        }
        try flight.drain()
    }

    private func layers(_ width: Int, _ height: Int, storage: MTLStorageMode = .shared) throws -> Layers {
        func make(_ format: MTLPixelFormat, _ name: String) throws -> any MTLTexture {
            try tracer.makeTexture(pixelFormat: format, width: width, height: height, usage: [.shaderRead, .shaderWrite],
                                   storage: storage, label: "MacPoly.PT.Large." + name)
        }
        return try Layers(color: make(.rgba32Float, "Color"), albedo: make(.rgba16Float, "Albedo"),
                          normal: make(.rgba16Float, "Normal"), depth: make(.r32Float, "Depth"))
    }

    private func read(_ layers: Layers, _ width: Int, _ height: Int) -> FilmHalf {
        func values<T>(_ texture: any MTLTexture, _ zero: T) -> [T] {
            var result = [T](repeating: zero, count: width * height)
            result.withUnsafeMutableBytes {
                texture.getBytes($0.baseAddress!, bytesPerRow: width * MemoryLayout<T>.stride,
                                 from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
            return result
        }
        return FilmHalf(color: values(layers.color, .zero),
                        albedo: values(layers.albedo, SIMD4<Float16>.zero).map { SIMD4<Float>($0) },
                        normal: values(layers.normal, SIMD4<Float16>.zero).map { SIMD4<Float>($0) },
                        depth: values(layers.depth, 0))
    }
}

/// Draws ink lines and applies lens effects and screen colors to rows that arrive from top to bottom.
/// Lines come after the cleaning, which would take them for noise or smear them, and before the lens, which bends them with the rest.
/// The glow lies under them, as in the live view.
private final class LensStrips {
    private let tracer: MetalPathTracer
    private let packet: RenderPacket
    private let plan: LargePicturePlan
    let glow: SceneGlow?
    private let keepsPlain: Bool
    private let transparent: Bool
    private let recovery: TraceRecovery
    private let isCancelled: @Sendable () -> Bool
    private let output: (LargePictureRows) throws -> Void
    private let ink: InkRenderer?
    private let forRender: Bool
    /// Rows above and below that an effect can read.
    private let reach: Int
    private var kept = 0, next = 0
    /// Without lines, since later rows need them again.
    private var pixels: [SIMD4<Float>] = []
    /// The same rows without the glow, when separate passes need them.
    private var plain: [SIMD4<Float>] = []

    init(tracer: MetalPathTracer, packet: RenderPacket, plan: LargePicturePlan, glow: SceneGlow?, keepsPlain: Bool, transparent: Bool, hasInk: Bool, forRender: Bool, recovery: TraceRecovery,
         isCancelled: @escaping @Sendable () -> Bool, output: @escaping (LargePictureRows) throws -> Void) {
        self.tracer = tracer
        self.packet = packet
        self.plan = plan
        self.glow = glow
        self.keepsPlain = keepsPlain
        self.transparent = transparent
        self.recovery = recovery
        self.isCancelled = isCancelled
        self.output = output
        self.forRender = forRender
        ink = hasInk ? InkRenderer() : nil
        let effects = packet.environment.postProcess
        // Color fringing moves a corner by 0.6 percent of the half height or less, and a glare star reaches 12 rows.
        let fringe = effects.chromaticAberration > 0 ? Int((Double(plan.height) * 0.006 * min(1, effects.chromaticAberration)).rounded(.up)) + 1 : 0
        let scale = InkPart(left: 0, top: 0, width: 1, height: 1, fullWidth: plan.width, fullHeight: plan.height).scale(forRender: forRender)
        reach = max(fringe, effects.anamorphicGlare > 0 ? 13 : 0) + (hasInk ? InkRenderer.reach(packet: packet, scale: scale) : 0)
    }

    /// `bare` holds the same rows without the glow.
    func append(_ rows: [SIMD4<Float>], _ bare: [SIMD4<Float>] = []) throws {
        pixels += rows
        if keepsPlain, glow != nil { plain += bare }
        let count = pixels.count / plan.width, end = kept + count
        let ready = end == plan.height ? end : end - reach
        guard ready > next else { return }
        let part = (next - kept) * plan.width..<(ready - kept) * plan.width
        var linear: [SIMD4<Float>], colors: [UInt8] = []
        if ink == nil, packet.filmColor != nil {
            linear = Array(pixels[part])
        } else {
            (linear, colors) = try autoreleasepool { try recovery.run(cancelled: isCancelled) { try resolve(count, part) } }
        }
        if let film = packet.filmColor {
            let dither = FineDither(width: plan.width, top: next)
            colors = film.displayRGBA8(linear, premultiplied: true, dither: dither)
            if glow != nil, transparent { GlowPicture.uncover(&colors, light: film.lightRGBA8(linear, dither: dither)) }
        }
        var bare: [SIMD4<Float>] = []
        if keepsPlain {
            bare = glow == nil ? linear : ink == nil ? Array(plain[part])
                : try autoreleasepool { try recovery.run(cancelled: isCancelled) { try drawn(over: plain, count, part) } }
        }
        try output(LargePictureRows(row: next, count: ready - next, linear: linear, plain: bare, rgba8: colors))
        next = ready
        let start = max(kept, next - reach)
        pixels.removeFirst((start - kept) * plan.width)
        if !plain.isEmpty { plain.removeFirst((start - kept) * plan.width) }
        kept = start
    }

    private func upload(_ pixels: [SIMD4<Float>], _ rows: Int) throws -> any MTLTexture {
        let source = try tracer.makeTexture(pixelFormat: .rgba32Float, width: plan.width, height: rows, usage: .shaderRead,
                                            storage: .shared, label: "MacPoly.PT.Large.Lens")
        pixels.withUnsafeBytes {
            source.replace(region: MTLRegionMake2D(0, 0, plan.width, rows), mipmapLevel: 0,
                           withBytes: $0.baseAddress!, bytesPerRow: plan.width * 16)
        }
        return source
    }

    private func inkPart(_ rows: Int) -> InkPart {
        InkPart(left: 0, top: kept, width: plan.width, height: rows, fullWidth: plan.width, fullHeight: plan.height)
    }

    /// Rows with only their lines.
    private func drawn(over pixels: [SIMD4<Float>], _ rows: Int, _ part: Range<Int>) throws -> [SIMD4<Float>] {
        guard let ink, let commands = tracer.commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for ink lines.")
        }
        commands.label = "MacPoly.PT.Large.Lines"
        let result = try tracer.drawInk(ink, over: upload(pixels, rows), part: inkPart(rows), packet: packet, commands: commands, forRender: forRender)
        commands.commit()
        try tracer.finish(commands) { $0 }
        var linear = [SIMD4<Float>](repeating: .zero, count: part.count)
        linear.withUnsafeMutableBytes {
            result.getBytes($0.baseAddress!, bytesPerRow: plan.width * 16,
                            from: MTLRegionMake2D(0, part.lowerBound / plan.width, plan.width, part.count / plan.width), mipmapLevel: 0)
        }
        return linear
    }

    /// Linear light with its lines, and colors for the screen unless the film color of the project makes them.
    private func resolve(_ rows: Int, _ part: Range<Int>) throws -> ([SIMD4<Float>], [UInt8]) {
        var source = try upload(pixels, rows)
        let target = try tracer.makeTexture(pixelFormat: .rgba8Unorm, width: plan.width, height: rows, usage: .shaderWrite,
                                            storage: .shared, label: "MacPoly.PT.Large.Screen")
        guard let commands = tracer.commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Failed to create command buffer for lens effects.")
        }
        commands.label = "MacPoly.PT.Large.Lens"
        if let ink {
            source = try tracer.drawInk(ink, over: source, part: inkPart(rows), packet: packet, commands: commands, forRender: forRender)
        }
        let effects = packet.environment.postProcess
        if packet.filmColor == nil { try tracer.encodeResolveSRGB(commandBuffer: commands, linearBeauty: source, outputSRGB: target,
            exposureStops: packet.environment.exposureStops, transparentBackground: transparent, applyToneMap: true, encodeSRGB: true,
            toneMapper: effects.toneMapper, anamorphicGlare: effects.anamorphicGlare, chromaticAberration: effects.chromaticAberration,
            vignetteIntensity: effects.vignetteIntensity, colorLook: effects.colorLook, filmGrain: effects.filmGrain,
            tileInfo: SIMD4(0, UInt32(kept), UInt32(plan.width), UInt32(plan.height))) }
        let place = SIMD4(0, UInt32(kept), UInt32(plan.width), UInt32(plan.height))
        let light = glow != nil && transparent && packet.filmColor == nil
            ? try tracer.encodeLight(of: source, packet: packet, tileInfo: place, commands: commands) : nil
        commands.commit()
        try tracer.finish(commands) { $0 }
        let region = MTLRegionMake2D(0, part.lowerBound / plan.width, plan.width, part.count / plan.width)
        var linear = Array(pixels[part])
        if ink != nil { linear.withUnsafeMutableBytes { source.getBytes($0.baseAddress!, bytesPerRow: plan.width * 16, from: region, mipmapLevel: 0) } }
        guard packet.filmColor == nil else { return (linear, []) }
        var result = [UInt8](repeating: 0, count: part.count * 4)
        result.withUnsafeMutableBytes { target.getBytes($0.baseAddress!, bytesPerRow: plan.width * 4, from: region, mipmapLevel: 0) }
        if let light {
            var bytes = result
            bytes.withUnsafeMutableBytes { light.getBytes($0.baseAddress!, bytesPerRow: plan.width * 4, from: region, mipmapLevel: 0) }
            GlowPicture.uncover(&result, light: bytes)
        }
        return (linear, result)
    }
}

private extension FilmHalf {
    init(empty count: Int) {
        self.init(color: .init(repeating: .zero, count: count), albedo: .init(repeating: .zero, count: count),
                  normal: .init(repeating: .zero, count: count), depth: .init(repeating: 0, count: count))
    }

    mutating func append(_ other: FilmHalf) {
        color += other.color
        albedo += other.albedo
        normal += other.normal
        depth += other.depth
    }

    /// Adds the surface layers of both halves together, without their color.
    mutating func appendLayers(_ a: FilmHalf, _ b: FilmHalf, share: Float) {
        albedo += zip(a.albedo, b.albedo).map { $0 + ($1 - $0) * share }
        normal += zip(a.normal, b.normal).map { $0 + ($1 - $0) * share }
        depth += zip(a.depth, b.depth).map { $0 + ($1 - $0) * share }
    }

    mutating func paste(_ tile: FilmHalf, width: Int, at left: Int, across: Int) {
        for row in 0..<tile.color.count / width {
            let from = row * width..<(row + 1) * width, to = row * across + left..<row * across + left + width
            color.replaceSubrange(to, with: tile.color[from])
            albedo.replaceSubrange(to, with: tile.albedo[from])
            normal.replaceSubrange(to, with: tile.normal[from])
            depth.replaceSubrange(to, with: tile.depth[from])
        }
    }
}
