import Foundation
import CoreGraphics
import ImageIO
import Metal
import os
import simd
import UniformTypeIdentifiers
import PolyCore
import PolyEvaluation

// MARK: - Offscreen Render Result & Comparison Metrics

public struct OffscreenRenderOutput: Sendable {
    public let width: Int
    public let height: Int
    public let samplesPerPixel: Int
    public let transparentBackground: Bool
    /// Straight-alpha 8-bit sRGB RGBA bytes (tightly packed `width * height * 4`).
    public let rgba8SRGBBytes: [UInt8]
    /// Color-tagged 8-bit sRGB PNG data (`CGColorSpace.sRGB`, straight alpha when transparent).
    public let pngData: Data
    public let renderTimeMilliseconds: Double

    public init(
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool,
        rgba8SRGBBytes: [UInt8],
        pngData: Data,
        renderTimeMilliseconds: Double
    ) {
        self.width = width
        self.height = height
        self.samplesPerPixel = samplesPerPixel
        self.transparentBackground = transparentBackground
        self.rgba8SRGBBytes = rgba8SRGBBytes
        self.pngData = pngData
        self.renderTimeMilliseconds = renderTimeMilliseconds
    }
}

public struct ImageComparisonResult: Sendable, Equatable {
    public let totalPixels: Int
    public let matchingPixels: Int
    public let mismatchedPixels: Int
    public let maxChannelDelta: Int
    public let matchFraction: Double

    public init(totalPixels: Int, matchingPixels: Int, maxChannelDelta: Int) {
        self.totalPixels = totalPixels
        self.matchingPixels = matchingPixels
        self.mismatchedPixels = max(0, totalPixels - matchingPixels)
        self.maxChannelDelta = maxChannelDelta
        self.matchFraction = totalPixels > 0 ? Double(matchingPixels) / Double(totalPixels) : 1.0
    }
}

// MARK: - Offscreen Full-Quality PBR Renderer (REND-02)

/// Full-quality offscreen Metal PBR renderer sharing the exact same shaders, lighting,
/// shadows, exposure, tone mapping, and sRGB conversion as the viewport's camera preview,
/// strictly excluding all editor overlays (`REND-02`).
public final class OffscreenRenderer: @unchecked Sendable {
    /// Four deterministic rotated-grid subpixel offsets in pixel units for 4x spatial supersampling (`REND-02`).
    public static let rotatedGrid4xOffsets: [SIMD2<Float>] = [
        SIMD2<Float>(-0.125, -0.375),
        SIMD2<Float>( 0.375, -0.125),
        SIMD2<Float>(-0.375,  0.125),
        SIMD2<Float>( 0.125,  0.375)
    ]

    public let device: any MTLDevice
    public let commandQueue: any MTLCommandQueue
    public let pipelines: PipelineCatalog
    public let cache: GPUResourceCache
    public let sceneEncoder: SceneRenderEncoder

    public init(
        device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(),
        pipelines: PipelineCatalog? = nil,
        cache: GPUResourceCache? = nil,
        bundle: Bundle = .main
    ) throws {
        guard let dev = device else {
            throw PolyMetalError.noMetalDevice
        }
        guard let queue = dev.makeCommandQueue() else {
            throw PolyMetalError.commandQueueCreationFailed
        }
        let catalog = try pipelines ?? SharedShaders.raster(device: dev, bundle: bundle)
        let resCache = try cache ?? GPUResourceCache(device: dev)
        let encoder = try SceneRenderEncoder(device: dev, pipelines: catalog, cache: resCache)

        self.device = dev
        self.commandQueue = queue
        self.pipelines = catalog
        self.cache = resCache
        self.sceneEncoder = encoder
    }

    // MARK: - Full-Quality PBR PNG Render (REND-02)

    public func renderFrame(
        packet: RenderPacket,
        settings: RenderSettings,
        shadingMode: ShadingMode = .sceneLit,
        rejectBlockingErrors: Bool = false,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled }
    ) throws -> OffscreenRenderOutput {
        let startTime = CFAbsoluteTimeGetCurrent()

        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(settings.width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(settings.height) else {
            throw PolyMetalError.invalidDimensions(width: settings.width, height: settings.height)
        }
        guard settings.samplesPerPixel == 1 || settings.samplesPerPixel == 4 else {
            throw PolyMetalError.invalidSampleCount(settings.samplesPerPixel)
        }
        if rejectBlockingErrors && packet.hasBlockingErrors {
            let msgs = packet.diagnostics.filter { $0.severity == .error }.map(\.message)
            throw PolyMetalError.blockingSceneErrors(msgs.isEmpty ? ["Scene evaluation failed."] : msgs)
        }

        let rgbaBytes = try renderRGBA8SRGB(
            packet: packet,
            width: settings.width,
            height: settings.height,
            samplesPerPixel: settings.samplesPerPixel,
            transparentBackground: settings.transparentBackground,
            shadingMode: shadingMode,
            forRender: true, isCancelled: isCancelled
        )
        guard !isCancelled() else { throw CancellationError() }

        let pngData = try Self.encodeSRGBPNG(
            rgba8Bytes: rgbaBytes,
            width: settings.width,
            height: settings.height,
            transparentBackground: settings.transparentBackground
        )

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return OffscreenRenderOutput(
            width: settings.width,
            height: settings.height,
            samplesPerPixel: settings.samplesPerPixel,
            transparentBackground: settings.transparentBackground,
            rgba8SRGBBytes: rgbaBytes,
            pngData: pngData,
            renderTimeMilliseconds: elapsedMs
        )
    }

    /// Renders straight-alpha 8-bit sRGB RGBA bytes (shared by `renderFrame` and preview-vs-final comparison).
    public func renderRGBA8SRGB(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int = 1,
        transparentBackground: Bool = false,
        shadingMode: ShadingMode = .sceneLit,
        forRender: Bool = true,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled }
    ) throws -> [UInt8] {
        try recoverFrame(forRender: forRender, isCancelled: isCancelled) {
            try GPUResourceCache.checkingUploads(for: packet.documentID, priority: forRender ? .background : .foreground) {
                try encodeRGBA8SRGB(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                                    transparentBackground: transparentBackground, shadingMode: shadingMode, forRender: forRender)
            }
        }
    }

    // The attempt owns all render targets. A GPU reset can discard uploads in the
    // same command buffer. Drop their cache entries before rebuilding the frame.
    func recoverFrame<T>(forRender: Bool, isCancelled: () -> Bool, attempt: () throws -> T) throws -> T {
        guard !isCancelled() else { throw CancellationError() }
        do {
            do { return try attempt() }
            catch let failure as TraceBatchFailure where failure.isTransient {
                cache.clearAll()
                guard forRender else { throw failure }
                guard !isCancelled() else { throw CancellationError() }
                Logger(subsystem: "com.macpoly", category: "Render").warning("Replaying a discarded raster frame once")
                return try attempt()
            }
        } catch let failure as TraceBatchFailure {
            cache.clearAll()
            throw PolyMetalError.commandExecutionFailed(failure.message)
        }
    }

    private func encodeRGBA8SRGB(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int = 1,
        transparentBackground: Bool = false,
        shadingMode: ShadingMode = .sceneLit,
        forRender: Bool = true
    ) throws -> [UInt8] {
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }
        guard samplesPerPixel == 1 || samplesPerPixel == 4 else {
            throw PolyMetalError.invalidSampleCount(samplesPerPixel)
        }

        let hdrTex = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.HDR")
        let depthTex = try makeTexture(pixelFormat: .depth32Float, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.Depth")


        let baseSetup = sceneEncoder.buildLightingAndFrame(
            packet: packet,
            width: width,
            height: height,
            shadingMode: shadingMode,
            diagnosticMode: .none,
            transparentBackground: transparentBackground,
            xRay: false,
            jitterPixels: .zero,
            forRender: forRender
        )

        let shadowMap: (any MTLTexture)?
        if baseSetup.hasShadowLight {
            shadowMap = try makeTexture(.shadows(baseSetup.frame), label: "MacPoly.Offscreen.ShadowMap")
        } else {
            shadowMap = nil
        }

        let effectiveTransparent = baseSetup.frame.backgroundColor.w > 0.5

        func makeCommands() throws -> any MTLCommandBuffer {
            guard let commands = commandQueue.makeCommandBuffer() else {
                throw PolyMetalError.commandExecutionFailed("Failed to allocate MTLCommandBuffer.")
            }
            commands.label = "MacPoly.OffscreenRender"
            return commands
        }
        var cmdBuf = try makeCommands()
        var submitted: [any MTLCommandBuffer] = []
        // Buffers on one queue run in order, so waiting for the last one covers them all.
        func finish(_ fallback: String) throws {
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            for commands in submitted + [cmdBuf] where commands.status != .completed {
                let failure = TraceBatchFailure(cause: commands.error as NSError?,
                                                message: commands.error?.localizedDescription ?? "\(fallback) (status \(commands.status.rawValue))")
                TraceBatchFailure.report(failure)
                throw failure
            }
        }

        // 1. Directional Shadow Map (shared across all subpixel samples)
        if let shadowTex = shadowMap {
            sceneEncoder.encodeShadowPass(
                commandBuffer: cmdBuf,
                packet: packet,
                frameUniforms: baseSetup.frame,
                shadowMap: shadowTex,
                forRender: forRender
            )
        }
        var closeShadow: CloseShadow?
        if shadowMap != nil, let maps = sceneEncoder.cache.maps(packet),
           let area = CloseShadow.area(packet: packet, maps: maps, light: baseSetup.frame.lightViewProjMatrix, forRender: forRender) {
            let texture = try makeTexture(pixelFormat: .depth32Float, width: ShaderConstants.shadowMapSize, height: ShaderConstants.shadowMapSize,
                                          usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.CloseShadow")
            sceneEncoder.encodeCloseShadow(area, commandBuffer: cmdBuf, packet: packet, frameUniforms: baseSetup.frame, texture: texture, forRender: forRender)
            closeShadow = CloseShadow(texture: texture, area: area)
        }

        let lampShadows = try drawLampShadows(packet, frame: baseSetup.frame, shadingMode: shadingMode, forRender: forRender, commandBuffer: cmdBuf)

        // Volumes take the longest, so each band of them has a command buffer of its own.
        let smoke = sceneEncoder.volumes.prepare(commandBuffer: cmdBuf, packet: packet, frame: baseSetup.frame, lights: baseSetup.lights, forRender: forRender, shadingMode: shadingMode)
        func drawVolumes(_ frame: FrameUniforms, _ lights: [LightUniform]) throws {
            guard let smoke else { return }
            for rows in VolumeRasterPass.bands(width: width, height: height) {
                let next = try makeCommands()
                cmdBuf.commit()
                submitted.append(cmdBuf)
                cmdBuf = next
                sceneEncoder.encodeVolumes(smoke, commandBuffer: cmdBuf, packet: packet, frameUniforms: frame, lights: lights, colorTarget: hdrTex,
                                           depthTarget: depthTex, shadowMap: shadowMap, forRender: forRender, rows: rows)
            }
        }

        let resolveSource: any MTLTexture
        if samplesPerPixel == 4 {
            let accumTex = try makeTexture(pixelFormat: .rgba32Float, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.AccumLinear")
            for (idx, jitter) in Self.rotatedGrid4xOffsets.enumerated() {
                let sampleSetup = sceneEncoder.buildLightingAndFrame(
                    packet: packet,
                    width: width,
                    height: height,
                    shadingMode: shadingMode,
                    diagnosticMode: .none,
                    transparentBackground: transparentBackground,
                    xRay: false,
                    jitterPixels: jitter,
                    forRender: forRender,
                    turn: Float(idx) * 0.25
                )
                sceneEncoder.encodeScenePass(
                    commandBuffer: cmdBuf,
                    packet: packet,
                    frameUniforms: sampleSetup.frame,
                    lights: sampleSetup.lights,
                    colorTarget: hdrTex,
                    depthTarget: depthTex,
                    shadowMap: shadowMap,
                    shadingMode: shadingMode,
                    xRay: false,
                    forRender: forRender,
                    includeSelectionTint: false,
                    volumes: smoke, closeShadow: closeShadow, lampShadows: lampShadows, turn: Float(idx) * 0.25
                )
                try drawVolumes(sampleSetup.frame, sampleSetup.lights)
                sceneEncoder.encodeAccumulatePass(
                    commandBuffer: cmdBuf,
                    sampleHDR: hdrTex,
                    accumTarget: accumTex,
                    clearAccum: idx == 0,
                    weight: 0.25
                )
                // Let the GPU start on this sample while the next one is encoded.
                let next = try makeCommands()
                cmdBuf.commit()
                submitted.append(cmdBuf)
                cmdBuf = next
            }
            resolveSource = accumTex
        } else {
            sceneEncoder.encodeScenePass(
                commandBuffer: cmdBuf,
                packet: packet,
                frameUniforms: baseSetup.frame,
                lights: baseSetup.lights,
                colorTarget: hdrTex,
                depthTarget: depthTex,
                shadowMap: shadowMap,
                shadingMode: shadingMode,
                xRay: false,
                forRender: forRender,
                includeSelectionTint: false,
                volumes: smoke, closeShadow: closeShadow, lampShadows: lampShadows
            )
            try drawVolumes(baseSetup.frame, baseSetup.lights)
            resolveSource = hdrTex
        }

        // 1.5 Optional V1.8 Post-Processing (SSAO, HDR Bloom, Vignette) when active
        var finalLinearSource: any MTLTexture = resolveSource
        let pp = packet.environment.postProcess
        let drawsInk = shadingMode == .sceneLit || shadingMode == .materialPreview
        let ink = InkRenderer(), inkPart = InkPart(resolveSource)
        let drawnParts = drawsInk ? try ink.prepare(inkPart, packet: packet, encoder: sceneEncoder, commandBuffer: cmdBuf, forRender: forRender) : nil
        let allowPost = pp.isActive && (shadingMode == .sceneLit || shadingMode == .materialPreview)
        if allowPost && (pp.ssaoEnabled || pp.bloomEnabled || pp.vignetteIntensity > 1e-4) {
            let postA = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.Offscreen.PostA")
            let postB = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.Offscreen.PostB")
            let halfW = max(width / 2, 1)
            let halfH = max(height / 2, 1)
            let bloomA = try makeTexture(pixelFormat: .rgba16Float, width: halfW, height: halfH, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.Offscreen.BloomA")
            let bloomB = try makeTexture(pixelFormat: .rgba16Float, width: halfW, height: halfH, usage: [.shaderRead, .shaderWrite], storage: .private, label: "MacPoly.Offscreen.BloomB")
            finalLinearSource = sceneEncoder.encodeHDRPostProcess(
                commandBuffer: cmdBuf,
                linearSource: resolveSource,
                depthSource: depthTex,
                postTargetA: postA,
                postTargetB: postB,
                bloomHalfA: bloomA,
                bloomHalfB: bloomB,
                packet: packet,
                drawnParts: drawnParts,
                lighting: SoftShadeScene(frame: baseSetup.frame, lights: baseSetup.lights, shadowMap: shadowMap)
            )
        }

        if drawnParts != nil {
            finalLinearSource = try ink.draw(over: finalLinearSource, part: inkPart, packet: packet, encoder: sceneEncoder, commandBuffer: cmdBuf, forRender: forRender)
        }

        // A configured view replaces the legacy tone map and display look.
        // Explicitly copy private textures before reading float or half pixels.
        if let color = packet.filmColor {
            let half = finalLinearSource.pixelFormat == .rgba16Float
            let rowBytes = (width * (half ? 8 : 16) + 255) & ~255
            guard let buffer = device.makeBuffer(length:rowBytes*height,options:.storageModeShared),
                  let copy = cmdBuf.makeBlitCommandEncoder() else {
                throw PolyMetalError.commandExecutionFailed("Cannot allocate linear film readback.")
            }
            copy.copy(from:finalLinearSource,sourceSlice:0,sourceLevel:0,sourceOrigin:MTLOrigin(x:0,y:0,z:0),
                      sourceSize:MTLSize(width:width,height:height,depth:1),to:buffer,destinationOffset:0,
                      destinationBytesPerRow:rowBytes,destinationBytesPerImage:rowBytes*height)
            copy.endEncoding()
            try finish("Film readback failed")
            // Convert directly from the padded readback. Keep the MTLBuffer
            // alive through the synchronous workers without copying an HDR frame.
            return withExtendedLifetime(buffer) {
                let source = UnsafeRawBufferPointer(start: buffer.contents(), count: buffer.length)
                return color.displayRGBA8(linearRows: source, width: width, height: height,
                                          rowBytes: rowBytes, halfPrecision: half, dither: FineDither(width: width))
            }
        }

        // 2. Final linear -> exposure -> ACES tone map -> sRGB resolve (+ optional FXAA)
        let outTex = try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height, usage: [.renderTarget, .shaderRead, .shaderWrite], storage: .shared, label: "MacPoly.Offscreen.OutRGBA8")
        if allowPost && pp.fxaaEnabled {
            let preFXAA = try makeTexture(pixelFormat: .rgba8Unorm, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Offscreen.PreFXAA")
            sceneEncoder.encodeResolvePass(
                commandBuffer: cmdBuf,
                linearSource: finalLinearSource,
                outputTarget: preFXAA,
                exposureStops: packet.environment.exposureStops,
                transparentBackground: effectiveTransparent,
                applyToneMap: true,
                encodeSRGB: true,
                toneMapper: pp.toneMapper,
                anamorphicGlare: pp.anamorphicGlare,
                chromaticAberration: pp.chromaticAberration,
                colorLook: pp.colorLook,
                filmGrain: pp.filmGrain,
                fineDither: true
            )
            sceneEncoder.encodeFXAAPass(
                commandBuffer: cmdBuf,
                srgbIn: preFXAA,
                srgbOut: outTex
            )
        } else {
            sceneEncoder.encodeResolvePass(
                commandBuffer: cmdBuf,
                linearSource: finalLinearSource,
                outputTarget: outTex,
                exposureStops: packet.environment.exposureStops,
                transparentBackground: effectiveTransparent,
                applyToneMap: true,
                encodeSRGB: true,
                toneMapper: pp.toneMapper,
                anamorphicGlare: allowPost ? pp.anamorphicGlare : 0.0,
                chromaticAberration: allowPost ? pp.chromaticAberration : 0.0,
                colorLook: allowPost ? pp.colorLook : .neutral,
                filmGrain: allowPost ? pp.filmGrain : 0.0,
                fineDither: true
            )
        }

        try finish("Unknown GPU execution error")

        var pixels = [UInt8](repeating: 0, count: width * height * 4)
        pixels.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                outTex.getBytes(base, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        return pixels
    }

    // MARK: - Unlit Linear HDR Diagnostic Render (T13)

    /// Renders the scene in linear HDR (`RGBA16Float`) without tone mapping or sRGB display conversion
    /// and returns exact `SIMD4<Float>` linear pixels (top-left origin, row-major).
    public func renderDiagnosticLinear(
        packet: RenderPacket,
        width: Int,
        height: Int,
        mode: DiagnosticRenderMode = .unlitBaseColor,
        shadingMode: ShadingMode = .sceneLit,
        bakedLight: Bool = false
    ) throws -> [SIMD4<Float>] {
        try GPUResourceCache.checkingUploads(for: packet.documentID, priority: .background) {
            try encodeDiagnosticLinear(packet: packet, width: width, height: height, mode: mode, shadingMode: shadingMode, bakedLight: bakedLight)
        }
    }

    private func encodeDiagnosticLinear(
        packet: RenderPacket,
        width: Int,
        height: Int,
        mode: DiagnosticRenderMode = .unlitBaseColor,
        shadingMode: ShadingMode = .sceneLit,
        bakedLight: Bool = false
    ) throws -> [SIMD4<Float>] {
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }

        let hdrTex = try makeTexture(pixelFormat: .rgba16Float, width: width, height: height, usage: [.renderTarget, .shaderRead], storage: .shared, label: "MacPoly.Diagnostic.HDR")
        let depthTex = try makeTexture(pixelFormat: .depth32Float, width: width, height: height, usage: packet.volumes.isEmpty ? [.renderTarget] : [.renderTarget, .shaderRead], storage: .private, label: "MacPoly.Diagnostic.Depth")

        let setup = sceneEncoder.buildLightingAndFrame(
            packet: packet,
            width: width,
            height: height,
            shadingMode: shadingMode,
            diagnosticMode: mode,
            bakedLight: bakedLight,
            transparentBackground: false,
            xRay: false,
            jitterPixels: .zero,
            forRender: true
        )

        let shadowMap: (any MTLTexture)?
        if setup.hasShadowLight && mode == .none {
            shadowMap = try makeTexture(.shadows(setup.frame), label: "MacPoly.Diagnostic.ShadowMap")
        } else {
            shadowMap = nil
        }

        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate MTLCommandBuffer.")
        }
        if let shadowTex = shadowMap {
            sceneEncoder.encodeShadowPass(
                commandBuffer: cmdBuf,
                packet: packet,
                frameUniforms: setup.frame,
                shadowMap: shadowTex,
                forRender: true
            )
        }

        sceneEncoder.encodeScenePass(
            commandBuffer: cmdBuf,
            packet: packet,
            frameUniforms: setup.frame,
            lights: setup.lights,
            colorTarget: hdrTex,
            depthTarget: depthTex,
            shadowMap: shadowMap,
            shadingMode: shadingMode,
            xRay: false,
            forRender: true,
            includeSelectionTint: false,
            lampShadows: mode == .none ? try drawLampShadows(packet, frame: setup.frame, shadingMode: shadingMode, forRender: true, commandBuffer: cmdBuf) : nil
        )

        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        if cmdBuf.status != .completed {
            throw PolyMetalError.commandExecutionFailed(cmdBuf.error?.localizedDescription ?? "Diagnostic render failed")
        }

        var halfPixels = [Float16](repeating: 0, count: width * height * 4)
        halfPixels.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                hdrTex.getBytes(base, bytesPerRow: width * 8, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }

        var result: [SIMD4<Float>] = []
        result.reserveCapacity(width * height)
        var i = 0
        while i + 3 < halfPixels.count {
            result.append(SIMD4<Float>(
                Float(halfPixels[i]),
                Float(halfPixels[i + 1]),
                Float(halfPixels[i + 2]),
                Float(halfPixels[i + 3])
            ))
            i += 4
        }
        return result
    }

    // MARK: - Offscreen R32Uint ID Pick Pass (T00 / T04)

    public func renderObjectPickIDBuffer(
        packet: RenderPacket,
        viewport: ViewportMetrics,
        pickMode: UInt32 = 0,
        activeObjectOnly: ObjectID? = nil,
        skipLocked: Bool = true
    ) throws -> GPUPickBufferSnapshot {
        try GPUResourceCache.checkingUploads(for: packet.documentID, priority: .foreground) {
            try encodeObjectPickIDBuffer(packet: packet, viewport: viewport, pickMode: pickMode,
                                         activeObjectOnly: activeObjectOnly, skipLocked: skipLocked)
        }
    }

    private func encodeObjectPickIDBuffer(
        packet: RenderPacket,
        viewport: ViewportMetrics,
        pickMode: UInt32 = 0,
        activeObjectOnly: ObjectID? = nil,
        skipLocked: Bool = true
    ) throws -> GPUPickBufferSnapshot {
        let w = viewport.drawableWidth
        let h = viewport.drawableHeight
        guard w >= 1, h >= 1, w <= 8192, h <= 8192 else {
            throw PolyMetalError.invalidDimensions(width: w, height: h)
        }

        let pickTex = try makeTexture(pixelFormat: .r32Uint, width: w, height: h, usage: [.renderTarget, .shaderRead], storage: .shared, label: "MacPoly.Pick.R32Uint")
        let depthTex = try makeTexture(pixelFormat: .depth32Float, width: w, height: h, usage: [.renderTarget], storage: .private, label: "MacPoly.Pick.Depth")

        guard let cmdBuf = commandQueue.makeCommandBuffer() else {
            throw PolyMetalError.commandExecutionFailed("Failed to allocate MTLCommandBuffer for pick pass.")
        }
        sceneEncoder.encodePickPass(
            commandBuffer: cmdBuf,
            packet: packet,
            pickTexture: pickTex,
            depthTexture: depthTex,
            pickMode: pickMode,
            activeObjectOnly: activeObjectOnly,
            skipLocked: skipLocked
        )
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        if cmdBuf.status != .completed {
            throw PolyMetalError.commandExecutionFailed(cmdBuf.error?.localizedDescription ?? "Pick pass failed")
        }

        var ids = [UInt32](repeating: 0, count: w * h)
        ids.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                pickTex.getBytes(base, bytesPerRow: w * MemoryLayout<UInt32>.stride, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            }
        }
        return GPUPickBufferSnapshot(
            width: w,
            height: h,
            context: PickContextToken(packet: packet, viewport: viewport),
            ids: ids
        )
    }

    // MARK: - Color-Tagged 8-bit sRGB PNG Encoding (Straight Alpha, REND-02 / T16)

    public static func encodeSRGBPNG(
        rgba8Bytes: [UInt8],
        width: Int,
        height: Int,
        transparentBackground: Bool
    ) throws -> Data {
        guard width > 0, height > 0, width <= rgba8Bytes.count / 4 / height,
              rgba8Bytes.count == width * height * 4 else {
            throw PolyMetalError.imageEncodingFailed("Pixel buffer size mismatch for \(width)x\(height).")
        }
        if let png = ParallelPNG.encode(rgba8Bytes, width: width, height: height, alpha: transparentBackground) {
            return png
        }
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw PolyMetalError.imageEncodingFailed("Failed to create sRGB CGColorSpace.")
        }

        let alphaInfo: CGImageAlphaInfo = transparentBackground ? .last : .noneSkipLast
        let bitmapInfo = CGBitmapInfo(rawValue: alphaInfo.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)

        let rawData = Data(rgba8Bytes)
        guard let provider = CGDataProvider(data: rawData as CFData),
              let cgImage = CGImage(
                  width: width,
                  height: height,
                  bitsPerComponent: 8,
                  bitsPerPixel: 32,
                  bytesPerRow: width * 4,
                  space: srgbSpace,
                  bitmapInfo: bitmapInfo,
                  provider: provider,
                  decode: nil,
                  shouldInterpolate: false,
                  intent: .defaultIntent
              ) else {
            throw PolyMetalError.imageEncodingFailed("Failed to construct CGImage.")
        }

        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            UTType.png.identifier as CFString,
            1,
            nil
        ) else {
            throw PolyMetalError.imageEncodingFailed("Failed to create PNG CGImageDestination.")
        }

        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw PolyMetalError.imageEncodingFailed("CGImageDestinationFinalize returned false.")
        }
        return mutableData as Data
    }

    // MARK: - Image Comparison Utility (T16 / Section 3 Acceptance Protocol)

    /// Compares two tightly packed 8-bit sRGB RGBA buffers pixel-by-pixel against a per-channel tolerance (default `2` out of 255).
    public static func compareSRGBImages(
        lhsRGBA8: [UInt8],
        rhsRGBA8: [UInt8],
        channelTolerance: Int = 2
    ) -> ImageComparisonResult {
        let count = min(lhsRGBA8.count, rhsRGBA8.count) / 4
        var matching = 0
        var maxDelta = 0

        for i in 0..<count {
            let base = i * 4
            let dr = abs(Int(lhsRGBA8[base]) - Int(rhsRGBA8[base]))
            let dg = abs(Int(lhsRGBA8[base + 1]) - Int(rhsRGBA8[base + 1]))
            let db = abs(Int(lhsRGBA8[base + 2]) - Int(rhsRGBA8[base + 2]))
            let da = abs(Int(lhsRGBA8[base + 3]) - Int(rhsRGBA8[base + 3]))
            let pixelMax = max(max(dr, dg), max(db, da))
            if pixelMax > maxDelta { maxDelta = pixelMax }
            if pixelMax <= channelTolerance {
                matching += 1
            }
        }
        return ImageComparisonResult(totalPixels: count, matchingPixels: matching, maxChannelDelta: maxDelta)
    }

    // MARK: - Texture Allocation Helper

    private func makeTexture(
        pixelFormat: MTLPixelFormat,
        width: Int,
        height: Int,
        usage: MTLTextureUsage,
        storage: MTLStorageMode,
        label: String
    ) throws -> any MTLTexture {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: pixelFormat,
            width: width,
            height: height,
            mipmapped: false
        )
        desc.usage = usage
        desc.storageMode = storage
        return try makeTexture(desc, label: label)
    }

    private func makeTexture(_ desc: MTLTextureDescriptor, label: String) throws -> any MTLTexture {
        guard let tex = device.makeTexture(descriptor: desc) else {
            throw PolyMetalError.textureAllocationFailed(width: desc.width, height: desc.height)
        }
        tex.label = label
        return tex
    }
}

extension OffscreenRenderer {
    /// What the strongest lamps see, for one finished picture. Nil when none of them throws a shadow.
    private func drawLampShadows(_ packet: RenderPacket, frame: FrameUniforms, shadingMode: ShadingMode, forRender: Bool,
                                 commandBuffer: any MTLCommandBuffer) throws -> LampShadows? {
        guard shadingMode == .sceneLit || shadingMode == .pathTraced, !packet.environment.studioPreviewOverride,
              let plan = LampShadowPlan(packet, forRender: forRender) else { return nil }
        let texture = try makeTexture(plan.descriptor(), label: "MacPoly.Offscreen.LampShadows")
        sceneEncoder.encodeLampShadows(plan, texture: texture, commandBuffer: commandBuffer, packet: packet, frameUniforms: frame)
        return LampShadows(plan: plan, texture: texture)
    }
}
