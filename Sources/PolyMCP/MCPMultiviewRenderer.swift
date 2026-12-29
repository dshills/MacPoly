import Foundation
import CoreGraphics
import ImageIO
import os
import simd
import PolyCore
import PolyEvaluation
import PolyMetal

// MARK: - Thread-Safe Offscreen & Multiview Render Engine

internal final class MCPRenderEngine: Sendable {
    let evaluator: SceneEvaluator
    // Each server owns its previews. Reuse both the evaluated scene and the traced light.
    let lastLightMix = OSAllocatedUnfairLock<MCPToolRegistry.KeptLightMix?>(initialState: nil)
    let lastLightLayers = OSAllocatedUnfairLock<MCPToolRegistry.KeptLightLayers?>(initialState: nil)
    /// Draws the pictures of assets.
    let pictures = PictureArtist()
    private let rendererLock = OSAllocatedUnfairLock<OffscreenRenderer?>(initialState: nil)
    private let pathTracerLock = OSAllocatedUnfairLock<MetalPathTracer?>(initialState: nil)

    /// Renders with the project's compositing graph.
    let compositor: CompositeRenderer
    /// Pictures without a graph that need a region or motion blur.
    private let plain: SceneFilmSource

    init(evaluator: SceneEvaluator = SceneEvaluator(), compositeFilms: (any FrameFilmSource)? = nil) {
        self.evaluator = evaluator
        let source = SceneFilmSource(evaluator: evaluator)
        plain = source
        compositor = CompositeRenderer(films: compositeFilms ?? source, resolve: source, evaluator: evaluator)
    }

    private func withRenderer<T>(_ body: (OffscreenRenderer) throws -> T) throws -> T {
        try rendererLock.withLockUnchecked { cached in
            let renderer: OffscreenRenderer
            if let existing = cached {
                renderer = existing
            } else {
                renderer = try OffscreenRenderer()
                cached = renderer
            }
            return try body(renderer)
        }
    }

    func withPathTracer<T>(_ body: (MetalPathTracer) throws -> T) throws -> T {
        try pathTracerLock.withLockUnchecked { cached in
            let tracer: MetalPathTracer
            if let existing = cached {
                tracer = existing
            } else {
                guard MetalPathTracer.isSupported() else {
                    throw MCPToolError(
                        code: "PATHTRACER_UNSUPPORTED",
                        message: "Hardware Metal path tracing is not supported on this GPU device.",
                        suggestedAction: "Use engine: 'raster' on GPUs without Metal ray tracing support."
                    )
                }
                tracer = try MetalPathTracer()
                cached = tracer
            }
            return try body(tracer)
        }
    }

    /// The picture as an ordinary render shows it, when the project uses its compositing graph in renders. Nil when it does not.
    private func composited(_ snapshot: DocumentSnapshot, _ clip: ClipID?, _ camera: ObjectID?, _ packet: RenderPacket, _ width: Int, _ height: Int, _ engine: RenderEngineKind,
                            _ tracing: PathTracerSettings, _ samples: Int, _ transparent: Bool, _ region: FilmRegion?) throws -> (data: Data, milliseconds: Double)? {
        let graph = snapshot.compositeGraph.flatMap { $0.isActive == true ? $0 : nil }
        // The direct routes of the engines know no region and no motion blur, so those also go through linear light.
        guard graph != nil || region != nil || tracing.motionBlurShutter > 0 else { return nil }
        let start = Date()
        var request = FrameFilmRequest(snapshot: snapshot, clip: clip, tick: packet.evaluatedTick, camera: camera ?? packet.activeCamera.objectID, width: width, height: height,
                                       engine: engine, tracing: tracing, region: region, isTransparent: transparent)
        request.tracing.enableAOVExport = false
        request.samplesPerPixel = samples
        request.packet = packet
        let data = if let graph { try compositor.png(graph, of: request) { Task.isCancelled } } else { try plain.png(request, packet: packet) { Task.isCancelled } }
        return (data, Date().timeIntervalSince(start) * 1000)
    }

    // MARK: - Single Frame Render

    struct SingleFrameOutput: Sendable {
        let pngData: Data
        let width: Int
        let height: Int
        let samples: Int
        let transparent: Bool
        let shadingMode: ShadingMode
        let cameraName: String
        let renderTimeMs: Double
        let visibleTriangles: Int
        let sceneBounds: BoundingBox3d
    }

    func renderFrame(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int,
        cameraObjectID: ObjectID?,
        width: Int,
        height: Int,
        samples: Int,
        shadingMode: ShadingMode,
        transparent: Bool,
        region: FilmRegion? = nil,
        capture: (RenderPacket) -> Void = { _ in }
    ) throws -> SingleFrameOutput {
        let settings = RenderSettings(
            width: width,
            height: height,
            samplesPerPixel: samples,
            transparentBackground: transparent,
            activeCameraID: cameraObjectID ?? snapshot.renderSettings.activeCameraID,
            activeClipID: clipID ?? snapshot.renderSettings.activeClipID
        )
        try settings.validate()

        let packet = evaluator.evaluate(
            snapshot: snapshot,
            clipID: clipID,
            frame: frame,
            quality: .full,
            cameraObjectID: cameraObjectID,
            aspectRatio: settings.aspectRatio
        )

        capture(packet)
        let effectiveShading: ShadingMode = (shadingMode == .pathTraced) ? .sceneLit : shadingMode
        guard region == nil || effectiveShading == .sceneLit else {
            throw MCPToolError(code: "INVALID_REGION", message: "A render region shows the finished picture. Use shadingMode sceneLit, or remove region.")
        }
        // Views that show something else than the finished picture, such as wireframes, stay without the graph.
        if effectiveShading == .sceneLit, let png = try composited(snapshot, clipID, cameraObjectID, packet, width, height, .raster, .init(), samples, transparent, region) {
            return SingleFrameOutput(pngData: png.data, width: width, height: height, samples: samples, transparent: transparent, shadingMode: shadingMode,
                                     cameraName: packet.activeCamera.name, renderTimeMs: png.milliseconds, visibleTriangles: packet.stats.visibleTriangleCount, sceneBounds: packet.sceneBounds)
        }
        let output = try withRenderer { renderer in
            try renderer.renderFrame(
                packet: packet,
                settings: settings,
                shadingMode: effectiveShading,
                rejectBlockingErrors: false
            )
        }

        return SingleFrameOutput(
            pngData: output.pngData,
            width: output.width,
            height: output.height,
            samples: output.samplesPerPixel,
            transparent: output.transparentBackground,
            shadingMode: shadingMode,
            cameraName: packet.activeCamera.name,
            renderTimeMs: output.renderTimeMilliseconds,
            visibleTriangles: packet.stats.visibleTriangleCount,
            sceneBounds: packet.sceneBounds
        )
    }

    // MARK: - Single Frame Hardware Path Traced Render (V1.4)

    struct PathTracedFrameOutput: Sendable {
        let pngData: Data
        let width: Int
        let height: Int
        let samplesRendered: Int
        let usedHardwareRayTracing: Bool
        let transparent: Bool
        let cameraName: String
        let renderTimeMs: Double
        let visibleTriangles: Int
        let sceneBounds: BoundingBox3d
        let aovs: PathTraceAOVBundle?
    }

    func renderPathTracedFrame(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int,
        cameraObjectID: ObjectID?,
        width: Int,
        height: Int,
        pathTracerSettings: PathTracerSettings,
        transparent: Bool,
        portraitFinish: PortraitFinish? = nil,
        region: FilmRegion? = nil,
        capture: (RenderPacket) -> Void = { _ in }
    ) throws -> PathTracedFrameOutput {
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width) else {
            throw MCPToolError(
                code: "INVALID_DIMENSIONS",
                message: "Render width \(width) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxDimension)."
            )
        }
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw MCPToolError(
                code: "INVALID_DIMENSIONS",
                message: "Render height \(height) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxDimension)."
            )
        }

        let aspect = Double(max(width, 1)) / Double(max(height, 1))
        let packet = evaluator.evaluate(
            snapshot: snapshot,
            clipID: clipID,
            frame: frame,
            quality: .full,
            cameraObjectID: cameraObjectID,
            aspectRatio: aspect
        )

        capture(packet)
        let finished = try composited(snapshot, clipID, cameraObjectID, packet, width, height, .pathTracer, pathTracerSettings, 1, transparent, region)
        if let finished, !pathTracerSettings.enableAOVExport {
            return PathTracedFrameOutput(pngData: finished.data, width: width, height: height, samplesRendered: pathTracerSettings.samplesPerPixel, usedHardwareRayTracing: true,
                                         transparent: transparent, cameraName: packet.activeCamera.name, renderTimeMs: finished.milliseconds,
                                         visibleTriangles: packet.stats.visibleTriangleCount, sceneBounds: packet.sceneBounds, aovs: nil)
        }
        // Raw passes come from the engine's own render.
        let output = try withPathTracer { tracer in
            if let portraitFinish {
                return try tracer.renderPortrait(packet: packet, width: width, height: height,
                                                 settings: pathTracerSettings, finish: portraitFinish,
                                                 isCancelled: { Task.isCancelled })
            }
            return try tracer.renderFrame(
                packet: packet,
                width: width,
                height: height,
                settings: pathTracerSettings,
                transparentBackground: transparent,
                forRender: true
            )
        }

        return PathTracedFrameOutput(
            pngData: finished?.data ?? output.pngData,
            width: output.width,
            height: output.height,
            samplesRendered: output.samplesRendered,
            usedHardwareRayTracing: output.usedHardwareRayTracing,
            transparent: transparent,
            cameraName: packet.activeCamera.name,
            renderTimeMs: output.renderTimeMilliseconds,
            visibleTriangles: packet.stats.visibleTriangleCount,
            sceneBounds: packet.sceneBounds,
            aovs: output.aovs
        )
    }

    // MARK: - 2x2 Multiview Contact Sheet Renderer

    struct MultiviewOutput: Sendable {
        let pngData: Data
        let width: Int
        let height: Int
        let quadrantWidth: Int
        let quadrantHeight: Int
        let shadingMode: ShadingMode
        let renderTimeMs: Double
        let sceneBounds: BoundingBox3d
        let views: [String]
    }

    func renderMultiviewContactSheet(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        frame: Int,
        width: Int,
        height: Int,
        samples: Int,
        shadingMode: ShadingMode
    ) throws -> MultiviewOutput {
        let startTime = CFAbsoluteTimeGetCurrent()
        let clampedW = max(128, min(RenderSettings.maxDimension, width))
        let clampedH = max(128, min(RenderSettings.maxDimension, height))
        let evenW = clampedW - (clampedW % 2)
        let evenH = clampedH - (clampedH % 2)
        let quadW = evenW / 2
        let quadH = evenH / 2
        let quadAspect = Double(quadW) / Double(max(quadH, 1))
        let effectiveSamples = (samples == 4) ? 4 : 1

        // 1. Evaluate base scene once to discover exact world-space bounds at `frame`
        let basePacket = evaluator.evaluate(
            snapshot: snapshot,
            clipID: clipID,
            frame: frame,
            quality: .full,
            aspectRatio: quadAspect
        )

        let bounds: BoundingBox3d
        if basePacket.sceneBounds.isValid {
            bounds = basePacket.sceneBounds
        } else {
            bounds = BoundingBox3d(min: SIMD3<Double>(-1, -1, -1), max: SIMD3<Double>(1, 1, 1), isValid: true)
        }

        let center = bounds.center
        let ext = bounds.extents
        let radius = max(0.5, bounds.diagonal * 0.5)
        let orthoDist = max(radius * 4.0, 5.0)
        let nearClip = 0.01
        let farClip = max(orthoDist * 6.0, 200.0)
        let margin = 1.38

        let frontOrthoWidth = max(1.0, max(ext.x, ext.y * quadAspect) * margin)
        let rightOrthoWidth = max(1.0, max(ext.z, ext.y * quadAspect) * margin)
        let topOrthoWidth = max(1.0, max(ext.x, ext.z * quadAspect) * margin)

        // 3/4 perspective auto-framing
        let perspFocalMM = 50.0
        let hFOV = CameraMath.horizontalFOVRadians(focalLengthMM: perspFocalMM)
        let vFOV = CameraMath.verticalFOVRadians(focalLengthMM: perspFocalMM, aspectRatio: quadAspect)
        let minHalfFOV = max(0.05, min(hFOV, vFOV) * 0.5)
        let perspDir = SIMD3<Double>(1.0, 0.72, 1.15).normalized() ?? SIMD3<Double>(0.58, 0.42, 0.69)
        let perspDist = max((radius * 1.35) / sin(minHalfFOV), radius * 2.2)

        struct ViewSpec {
            let label: String
            let override: CameraOverride
            let col: Int
            let row: Int // 0 = top row, 1 = bottom row
        }

        let views: [ViewSpec] = [
            ViewSpec(
                label: "FRONT +Z",
                override: CameraOverride.lookAt(
                    eye: center + SIMD3<Double>(0, 0, orthoDist),
                    target: center,
                    up: SIMD3<Double>(0, 1, 0),
                    projection: .orthographic(width: frontOrthoWidth),
                    near: nearClip,
                    far: farClip,
                    aspectRatio: quadAspect,
                    name: "Front +Z"
                ),
                col: 0,
                row: 0
            ),
            ViewSpec(
                label: "RIGHT +X",
                override: CameraOverride.lookAt(
                    eye: center + SIMD3<Double>(orthoDist, 0, 0),
                    target: center,
                    up: SIMD3<Double>(0, 1, 0),
                    projection: .orthographic(width: rightOrthoWidth),
                    near: nearClip,
                    far: farClip,
                    aspectRatio: quadAspect,
                    name: "Right +X"
                ),
                col: 1,
                row: 0
            ),
            ViewSpec(
                label: "TOP +Y",
                override: CameraOverride.lookAt(
                    eye: center + SIMD3<Double>(0, orthoDist, 0),
                    target: center,
                    up: SIMD3<Double>(0, 0, -1),
                    projection: .orthographic(width: topOrthoWidth),
                    near: nearClip,
                    far: farClip,
                    aspectRatio: quadAspect,
                    name: "Top +Y"
                ),
                col: 0,
                row: 1
            ),
            ViewSpec(
                label: "3/4 PERSPECTIVE",
                override: CameraOverride.lookAt(
                    eye: center + perspDir * perspDist,
                    target: center,
                    up: SIMD3<Double>(0, 1, 0),
                    projection: .perspective(focalLengthMM: perspFocalMM),
                    near: max(0.01, perspDist * 0.005),
                    far: max(perspDist * 20.0, 200.0),
                    aspectRatio: quadAspect,
                    name: "3/4 Perspective"
                ),
                col: 1,
                row: 1
            )
        ]

        // 2. Render each quadrant via Metal OffscreenRenderer
        var renderedQuads: [(spec: ViewSpec, rgba: [UInt8])] = []
        renderedQuads.reserveCapacity(4)

        let effectiveShading: ShadingMode = (shadingMode == .pathTraced) ? .sceneLit : shadingMode
        try withRenderer { renderer in
            for spec in views {
                let packet = evaluator.evaluate(
                    snapshot: snapshot,
                    clipID: clipID,
                    frame: frame,
                    quality: .full,
                    cameraOverride: spec.override,
                    aspectRatio: quadAspect
                )
                let rgba = try renderer.renderRGBA8SRGB(
                    packet: packet,
                    width: quadW,
                    height: quadH,
                    samplesPerPixel: effectiveSamples,
                    transparentBackground: false,
                    shadingMode: effectiveShading,
                    forRender: true
                )
                renderedQuads.append((spec, rgba))
            }
        }

        // 3. Composite 2x2 grid into an sRGB CoreGraphics context with crisp dividers & HUD labels
        guard let srgbSpace = CGColorSpace(name: CGColorSpace.sRGB) else {
            throw MCPToolError(code: "RENDER_COLORSPACE_FAILED", message: "Failed to create sRGB color space.")
        }

        var canvasBytes = [UInt8](repeating: 0, count: evenW * evenH * 4)
        let pngData: Data = try canvasBytes.withUnsafeMutableBytes { rawBuf in
            guard let basePtr = rawBuf.baseAddress else {
                throw MCPToolError(code: "RENDER_BUFFER_FAILED", message: "Failed to allocate contact sheet buffer.")
            }
            let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
            guard let ctx = CGContext(
                data: basePtr,
                width: evenW,
                height: evenH,
                bitsPerComponent: 8,
                bytesPerRow: evenW * 4,
                space: srgbSpace,
                bitmapInfo: bitmapInfo.rawValue
            ) else {
                throw MCPToolError(code: "RENDER_CONTEXT_FAILED", message: "Failed to create CGContext for multiview contact sheet.")
            }

            // Flip coordinate system to top-left origin for intuitive layout & HUD drawing
            ctx.translateBy(x: 0, y: CGFloat(evenH))
            ctx.scaleBy(x: 1, y: -1)

            // Draw each rendered quadrant
            for item in renderedQuads {
                let qx = CGFloat(item.spec.col * quadW)
                let qy = CGFloat(item.spec.row * quadH)
                if let quadImage = Self.makeCGImage(rgba8: item.rgba, width: quadW, height: quadH, colorSpace: srgbSpace) {
                    // CGContext.draw draws images right-side-up in unflipped coords; counter-flip locally
                    ctx.saveGState()
                    ctx.translateBy(x: qx, y: qy + CGFloat(quadH))
                    ctx.scaleBy(x: 1, y: -1)
                    ctx.draw(quadImage, in: CGRect(x: 0, y: 0, width: quadW, height: quadH))
                    ctx.restoreGState()
                }
            }

            // Draw crisp 2px crosshair divider lines
            ctx.setFillColor(red: 0.24, green: 0.26, blue: 0.30, alpha: 0.92)
            ctx.fill(CGRect(x: CGFloat(quadW) - 1.0, y: 0, width: 2.0, height: CGFloat(evenH)))
            ctx.fill(CGRect(x: 0, y: CGFloat(quadH) - 1.0, width: CGFloat(evenW), height: 2.0))

            // Draw crisp pixel-sharp HUD label pill badges in each quadrant's top-left corner
            let pixelScale = max(1, min(3, quadW / 240))
            for item in renderedQuads {
                let originX = CGFloat(item.spec.col * quadW) + 10.0
                let originY = CGFloat(item.spec.row * quadH) + 10.0
                Self.drawHUDLabel(
                    ctx: ctx,
                    text: item.spec.label,
                    origin: CGPoint(x: originX, y: originY),
                    scale: CGFloat(pixelScale)
                )
            }

            guard let finalImage = ctx.makeImage() else {
                throw MCPToolError(code: "RENDER_IMAGE_FAILED", message: "Failed to materialize composite CGImage.")
            }
            return try Self.encodePNG(cgImage: finalImage)
        }

        let elapsedMs = (CFAbsoluteTimeGetCurrent() - startTime) * 1000.0
        return MultiviewOutput(
            pngData: pngData,
            width: evenW,
            height: evenH,
            quadrantWidth: quadW,
            quadrantHeight: quadH,
            shadingMode: shadingMode,
            renderTimeMs: elapsedMs,
            sceneBounds: bounds,
            views: views.map(\.label)
        )
    }

    // MARK: - CoreGraphics & Deterministic Pixel HUD Font Helpers

    private static func makeCGImage(
        rgba8: [UInt8],
        width: Int,
        height: Int,
        colorSpace: CGColorSpace
    ) -> CGImage? {
        let data = Data(rgba8)
        guard let provider = CGDataProvider(data: data as CFData) else { return nil }
        let bitmapInfo = CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue)
        return CGImage(
            width: width,
            height: height,
            bitsPerComponent: 8,
            bitsPerPixel: 32,
            bytesPerRow: width * 4,
            space: colorSpace,
            bitmapInfo: bitmapInfo,
            provider: provider,
            decode: nil,
            shouldInterpolate: false,
            intent: .defaultIntent
        )
    }

    static func encodePNG(cgImage: CGImage) throws -> Data {
        let mutableData = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(
            mutableData as CFMutableData,
            "public.png" as CFString,
            1,
            nil
        ) else {
            throw MCPToolError(code: "PNG_ENCODE_FAILED", message: "Failed to create PNG image destination.")
        }
        CGImageDestinationAddImage(destination, cgImage, nil)
        guard CGImageDestinationFinalize(destination) else {
            throw MCPToolError(code: "PNG_ENCODE_FAILED", message: "Failed to finalize PNG image encoding.")
        }
        return mutableData as Data
    }

    /// Deterministic 5x7 crisp bitmap font rendered in CoreGraphics (zero external font dependencies).
    private static func drawHUDLabel(ctx: CGContext, text: String, origin: CGPoint, scale: CGFloat) {
        let chars = Array(text.uppercased())
        let glyphW: CGFloat = 5.0 * scale
        let glyphH: CGFloat = 7.0 * scale
        let spacing: CGFloat = 1.5 * scale
        let padX: CGFloat = 6.0 * scale
        let padY: CGFloat = 4.0 * scale
        let totalTextW = CGFloat(chars.count) * (glyphW + spacing) - spacing
        let badgeRect = CGRect(
            x: origin.x,
            y: origin.y,
            width: max(totalTextW, 1) + padX * 2,
            height: glyphH + padY * 2
        )

        // Dark translucent badge background + crisp subtle border
        let badgePath = CGPath(roundedRect: badgeRect, cornerWidth: 4.0 * scale, cornerHeight: 4.0 * scale, transform: nil)
        ctx.saveGState()
        ctx.addPath(badgePath)
        ctx.setFillColor(red: 0.06, green: 0.07, blue: 0.09, alpha: 0.80)
        ctx.fillPath()
        ctx.addPath(badgePath)
        ctx.setStrokeColor(red: 0.72, green: 0.76, blue: 0.84, alpha: 0.45)
        ctx.setLineWidth(1.0)
        ctx.strokePath()

        ctx.setFillColor(red: 0.96, green: 0.97, blue: 0.99, alpha: 1.0)
        var cursorX = origin.x + padX
        let cursorY = origin.y + padY
        for ch in chars {
            let rows = glyph5x7(for: ch)
            for (rowIdx, bits) in rows.enumerated() {
                for colIdx in 0..<5 {
                    if (bits & (1 << (4 - colIdx))) != 0 {
                        ctx.fill(CGRect(
                            x: cursorX + CGFloat(colIdx) * scale,
                            y: cursorY + CGFloat(rowIdx) * scale,
                            width: scale,
                            height: scale
                        ))
                    }
                }
            }
            cursorX += glyphW + spacing
        }
        ctx.restoreGState()
    }

    private static func glyph5x7(for ch: Character) -> [UInt8] {
        switch ch {
        case "A": return [0x0E, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]
        case "B": return [0x1E, 0x11, 0x11, 0x1E, 0x11, 0x11, 0x1E]
        case "C": return [0x0E, 0x11, 0x10, 0x10, 0x10, 0x11, 0x0E]
        case "D": return [0x1C, 0x12, 0x11, 0x11, 0x11, 0x12, 0x1C]
        case "E": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x1F]
        case "F": return [0x1F, 0x10, 0x10, 0x1E, 0x10, 0x10, 0x10]
        case "G": return [0x0E, 0x11, 0x10, 0x17, 0x11, 0x11, 0x0F]
        case "H": return [0x11, 0x11, 0x11, 0x1F, 0x11, 0x11, 0x11]
        case "I": return [0x0E, 0x04, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "J": return [0x07, 0x02, 0x02, 0x02, 0x02, 0x12, 0x0C]
        case "K": return [0x11, 0x12, 0x14, 0x18, 0x14, 0x12, 0x11]
        case "L": return [0x10, 0x10, 0x10, 0x10, 0x10, 0x10, 0x1F]
        case "M": return [0x11, 0x1B, 0x15, 0x15, 0x11, 0x11, 0x11]
        case "N": return [0x11, 0x19, 0x15, 0x13, 0x11, 0x11, 0x11]
        case "O": return [0x0E, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "P": return [0x1E, 0x11, 0x11, 0x1E, 0x10, 0x10, 0x10]
        case "Q": return [0x0E, 0x11, 0x11, 0x11, 0x15, 0x12, 0x0D]
        case "R": return [0x1E, 0x11, 0x11, 0x1E, 0x14, 0x12, 0x11]
        case "S": return [0x0F, 0x10, 0x10, 0x0E, 0x01, 0x01, 0x1E]
        case "T": return [0x1F, 0x04, 0x04, 0x04, 0x04, 0x04, 0x04]
        case "U": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x11, 0x0E]
        case "V": return [0x11, 0x11, 0x11, 0x11, 0x11, 0x0A, 0x04]
        case "W": return [0x11, 0x11, 0x11, 0x15, 0x15, 0x1B, 0x11]
        case "X": return [0x11, 0x11, 0x0A, 0x04, 0x0A, 0x11, 0x11]
        case "Y": return [0x11, 0x11, 0x0A, 0x04, 0x04, 0x04, 0x04]
        case "Z": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x10, 0x1F]
        case "0": return [0x0E, 0x11, 0x13, 0x15, 0x19, 0x11, 0x0E]
        case "1": return [0x04, 0x0C, 0x04, 0x04, 0x04, 0x04, 0x0E]
        case "2": return [0x0E, 0x11, 0x01, 0x06, 0x08, 0x10, 0x1F]
        case "3": return [0x1E, 0x01, 0x01, 0x0E, 0x01, 0x01, 0x1E]
        case "4": return [0x02, 0x06, 0x0A, 0x12, 0x1F, 0x02, 0x02]
        case "5": return [0x1F, 0x10, 0x1E, 0x01, 0x01, 0x11, 0x0E]
        case "6": return [0x0E, 0x10, 0x10, 0x1E, 0x11, 0x11, 0x0E]
        case "7": return [0x1F, 0x01, 0x02, 0x04, 0x08, 0x08, 0x08]
        case "8": return [0x0E, 0x11, 0x11, 0x0E, 0x11, 0x11, 0x0E]
        case "9": return [0x0E, 0x11, 0x11, 0x0F, 0x01, 0x01, 0x0E]
        case "+": return [0x00, 0x04, 0x04, 0x1F, 0x04, 0x04, 0x00]
        case "-": return [0x00, 0x00, 0x00, 0x1F, 0x00, 0x00, 0x00]
        case "/": return [0x01, 0x02, 0x02, 0x04, 0x08, 0x08, 0x10]
        default:  return [0x00, 0x00, 0x00, 0x00, 0x00, 0x00, 0x00]
        }
    }
}
