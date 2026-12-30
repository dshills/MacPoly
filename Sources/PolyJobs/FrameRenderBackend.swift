import Foundation
import CryptoKit
import Metal
import os
import simd
import PolyCore
import PolyEvaluation
import PolyMetal

// MARK: - Injectable Frame Render Backend Protocol

/// Abstraction over single-frame offscreen PNG rendering, enabling both live Metal GPU execution
/// and deterministic CPU/fault-injected testing (`REND-02`, `REND-03`, `T16`).
public protocol FrameRenderBackend: Sendable {
    var rendererBuild: String { get }
    /// What the films of a compositing graph have to match.
    var engineKind: RenderEngineKind { get }
    var tracing: PathTracerSettings { get }
    /// Part of the identity of a delivery. A backend that wraps another one gives the name of that one.
    var engineName: String { get }
    func renderFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool
    ) throws -> Data

    func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                     transparentBackground: Bool, cancellationToken: RenderCancellationToken) throws -> Data

    /// Like the call above, with the project that the packet came from. Compositing needs it for further sources.
    func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int,
                     cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data

    /// The largest side of a single picture. Movies and image sequences always stop at `RenderSettings.maxDimension`.
    var largestSide: Int { get }

    /// Also tells how much of the picture is finished, from 0 to 1.
    func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                     cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data
}

extension FrameRenderBackend {
    public var engineKind: RenderEngineKind { .raster }
    public var tracing: PathTracerSettings { PathTracerSettings() }
    public var engineName: String { String(reflecting: type(of: self)) }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        try renderFrame(packet: packet, width: request.width, height: request.height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: request.isTransparent, cancellationToken: cancellationToken, progress: progress)
    }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int,
                            cancellationToken: RenderCancellationToken) throws -> Data {
        try renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken, progress: { _ in })
    }

    public var largestSide: Int { RenderSettings.maxDimension }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: transparentBackground, cancellationToken: cancellationToken)
    }

    /// Existing backends can finish their atomic operation. Multi-pass backends
    /// also check the same token between passes, before publishing a frame.
    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                            transparentBackground: Bool, cancellationToken: RenderCancellationToken) throws -> Data {
        guard !cancellationToken.isCancelled && !Task.isCancelled else { throw RenderJobError.cancelled }
        return try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                               transparentBackground: transparentBackground)
    }
}

// MARK: - Production Metal Offscreen Backend

/// Production GPU backend backed by `PolyMetal.OffscreenRenderer`.
public final class MetalFrameRenderBackend: FrameRenderBackend {
    public let rendererBuild: String
    private let rendererLock: OSAllocatedUnfairLock<OffscreenRenderer>
    private let films = SceneFilmSource()

    public init(
        renderer: OffscreenRenderer? = nil,
        rendererBuild: String = RenderJobRequest.defaultRendererBuild
    ) throws {
        self.rendererBuild = rendererBuild
        if let renderer {
            self.rendererLock = OSAllocatedUnfairLock(initialState: renderer)
        } else {
            do {
                let created = try OffscreenRenderer()
                self.rendererLock = OSAllocatedUnfairLock(initialState: created)
            } catch PolyMetalError.noMetalDevice {
                throw RenderJobError.noMetalDevice
            } catch {
                throw error
            }
        }
    }

    public func renderFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool
    ) throws -> Data {
        try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: transparentBackground, cancellationToken: RenderCancellationToken())
    }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        guard request.region != nil else {
            return try renderFrame(packet: packet, width: request.width, height: request.height, samplesPerPixel: samplesPerPixel,
                                   transparentBackground: request.isTransparent, cancellationToken: cancellationToken)
        }
        return try cancellationToken.whileRunning {
            try films.png(request.completed(for: self, packet: packet, samplesPerPixel: samplesPerPixel), packet: packet) { cancellationToken.isCancelled || Task.isCancelled }
        }
    }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                            transparentBackground: Bool, cancellationToken: RenderCancellationToken) throws -> Data {
        let settings = RenderSettings(
            width: width,
            height: height,
            samplesPerPixel: samplesPerPixel,
            transparentBackground: transparentBackground
        )
        return try rendererLock.withLock { renderer in
            do {
                let output = try renderer.renderFrame(
                    packet: packet,
                    settings: settings,
                    shadingMode: .sceneLit,
                    rejectBlockingErrors: true,
                    isCancelled: { cancellationToken.isCancelled || Task.isCancelled }
                )
                return output.pngData
            } catch is CancellationError {
                throw RenderJobError.cancelled
            } catch PolyMetalError.noMetalDevice {
                throw RenderJobError.noMetalDevice
            } catch {
                throw error
            }
        }
    }
}

// MARK: - Production Hardware Metal Path Tracer Backend (V1.4)

/// Production ray-traced GPU backend backed by `PolyMetal.MetalPathTracer`.
public final class PathTracedFrameRenderBackend: FrameRenderBackend {
    public static let defaultRendererBuild = "MacPoly-PathTracer-\(PolyCoreModule.version)+\(PolyCoreModule.build)"

    /// Invalidate older lighting where strands suppressed smooth panel reflections.
    /// Keep the tag two characters wide for existing 128-character manifest budgets.
    static func visibilityRevision(_ settings: PathTracerSettings) -> String {
        settings.enableDenoiser ? "dp" : "vo"
    }

    /// Sequence manifests already compare rendererBuild. Include the calibrated
    /// Metal GGX revision and every path setting. Raster settings alone cannot
    /// distinguish two Monte Carlo renders of the same scene and camera.
    static func sequenceBuild(_ base: String, settings: PathTracerSettings) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(settings)
        let digest = SHA256.hash(data: bytes).hexText
        let revision = visibilityRevision(settings)
        let shutter = settings.motionBlurShutter > 0 ? "-shutter-v2" : ""
        let build = "\(base)-metal-visibility-\(revision)-\(digest)\(shutter)"
        // Match the manifest reader. Truncating a custom identity could mix different renders.
        guard build.count <= 128 else {
            throw PolyCoreError.invalidOperation("The sequence renderer identifier exceeds 128 characters. Use a shorter renderer build name.")
        }
        return build
    }

    public let rendererBuild: String
    public let pathTracerSettings: PathTracerSettings
    public var engineKind: RenderEngineKind { .pathTracer }
    public var tracing: PathTracerSettings { pathTracerSettings }
    private let tracerLock: OSAllocatedUnfairLock<MetalPathTracer>
    private let films = SceneFilmSource()
    private let onOutput: (@Sendable (PathTraceOutput) throws -> Void)?

    public init(
        pathTracer: MetalPathTracer? = nil,
        settings: PathTracerSettings = PathTracerSettings(),
        rendererBuild: String = PathTracedFrameRenderBackend.defaultRendererBuild,
        onOutput: (@Sendable (PathTraceOutput) throws -> Void)? = nil
    ) throws {
        self.rendererBuild = try Self.sequenceBuild(rendererBuild, settings: settings)
        self.pathTracerSettings = settings
        self.onOutput = onOutput
        if let pathTracer {
            self.tracerLock = OSAllocatedUnfairLock(initialState: pathTracer)
        } else {
            guard let device = MTLCreateSystemDefaultDevice() else {
                throw RenderJobError.noMetalDevice
            }
            guard MetalPathTracer.isSupported(device: device) else {
                throw RenderJobError.gpuRenderFailure(
                    frame: 0,
                    message: "Metal hardware path tracing is not supported on GPU '\(device.name)'."
                )
            }
            do {
                let created = try MetalPathTracer(device: device)
                self.tracerLock = OSAllocatedUnfairLock(initialState: created)
            } catch PolyMetalError.noMetalDevice {
                throw RenderJobError.noMetalDevice
            } catch let jobErr as RenderJobError {
                throw jobErr
            } catch {
                throw RenderJobError.gpuRenderFailure(frame: 0, message: error.localizedDescription)
            }
        }
    }

    public var supportsHardwareRayTracing: Bool {
        tracerLock.withLock { $0.supportsHardwareRayTracing }
    }

    public func renderFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool
    ) throws -> Data {
        try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: transparentBackground, cancellationToken: RenderCancellationToken())
    }

    /// Motion blur needs the project, because it evaluates the scene at many moments. Without blur and region this is the direct route.
    /// A large picture shows one moment. `RenderNotice.leftOut` says so.
    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        let isLarge = max(request.width, request.height) > RenderSettings.maxDimension
        guard request.region != nil || (pathTracerSettings.motionBlurShutter > 0 && !isLarge) else {
            return try renderFrame(packet: packet, width: request.width, height: request.height, samplesPerPixel: samplesPerPixel,
                                   transparentBackground: request.isTransparent, cancellationToken: cancellationToken, progress: progress)
        }
        let png = try cancellationToken.whileRunning {
            try films.png(request.completed(for: self, packet: packet, samplesPerPixel: samplesPerPixel), packet: packet) { cancellationToken.isCancelled || Task.isCancelled }
        }
        // The passes come from the direct route, which shows the moment when the shutter opens.
        if pathTracerSettings.enableAOVExport {
            _ = try renderFrame(packet: packet, width: request.width, height: request.height, samplesPerPixel: samplesPerPixel,
                                transparentBackground: request.isTransparent, cancellationToken: cancellationToken)
        }
        return png
    }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int,
                            transparentBackground: Bool, cancellationToken: RenderCancellationToken) throws -> Data {
        try renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                        transparentBackground: transparentBackground, cancellationToken: cancellationToken, progress: { _ in })
    }

    /// The separate passes are only made for pictures that are rendered in one piece.
    public var largestSide: Int { pathTracerSettings.enableAOVExport ? RenderSettings.maxDimension : RenderSettings.maxLargeDimension }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                            cancellationToken: RenderCancellationToken, progress: (Double) -> Void) throws -> Data {
        let output = try tracerLock.withLockUnchecked { tracer -> PathTraceOutput in
            do {
                if max(width, height) > RenderSettings.maxDimension, max(width, height) <= largestSide {
                    return try tracer.renderLargePNG(
                        packet: packet, plan: LargePicturePlan(width: width, height: height, transparentBackground: transparentBackground),
                        settings: pathTracerSettings, isCancelled: { cancellationToken.isCancelled || Task.isCancelled }, progress: progress)
                }
                return try tracer.renderFrame(
                    packet: packet,
                    width: width,
                    height: height,
                    settings: pathTracerSettings,
                    transparentBackground: transparentBackground,
                    forRender: true,
                    isCancelled: { cancellationToken.isCancelled || Task.isCancelled }
                )
            } catch is CancellationError {
                throw RenderJobError.cancelled
            } catch PolyMetalError.noMetalDevice {
                throw RenderJobError.noMetalDevice
            } catch let jobErr as RenderJobError {
                throw jobErr
            } catch {
                let frameIndex = TimeClock.nearestFrame(forTicks: packet.evaluatedTick, fps: 24)
                throw RenderJobError.gpuRenderFailure(frame: frameIndex, message: error.localizedDescription)
            }
        }
        guard !cancellationToken.isCancelled && !Task.isCancelled else { throw RenderJobError.cancelled }
        try onOutput?(output)
        return output.pngData
    }

    /// Traces a few small parts of a picture to tell how long all of it takes. Meant for pictures that are rendered in tiles.
    public func estimate(packet: RenderPacket, width: Int, height: Int, transparentBackground: Bool,
                         cancellationToken: RenderCancellationToken = .init()) throws -> LargePictureEstimate {
        try tracerLock.withLock { tracer in
            try tracer.estimateLarge(packet: packet, plan: LargePicturePlan(width: width, height: height, transparentBackground: transparentBackground),
                                     settings: pathTracerSettings, isCancelled: { cancellationToken.isCancelled || Task.isCancelled })
        }
    }

    private enum LayerFile: String, CaseIterable {
        case albedo = "albedo.png"
        case normal = "normal.png"
        case depth = "depth.png"
        case linearHDR = "beauty-linear.tiff"
    }

    /// Check the actual atomic write destinations, including folders that have yet to be created.
    public static func validateLayerDestinations(still: URL, directory: URL) throws {
        func resolveDirectory(_ url: URL) -> (components: [String], caseSensitive: Bool) {
            var ancestor = url.absoluteURL.standardizedFileURL
            var tail: [String] = []
            while ancestor.pathComponents.count > 1, !FileManager.default.fileExists(atPath: ancestor.path) {
                tail.append(ancestor.lastPathComponent)
                ancestor.deleteLastPathComponent()
            }
            let resolved = ancestor.resolvingSymlinksInPath()
            let volume = try? resolved.resourceValues(forKeys: [.volumeSupportsCaseSensitiveNamesKey])
            return (resolved.pathComponents + tail.reversed(), volume?.volumeSupportsCaseSensitiveNames ?? false)
        }

        let picture = resolveDirectory(still.deletingLastPathComponent()).components + [still.lastPathComponent]
        let folder = resolveDirectory(directory)
        func sameName(_ a: String, _ b: String) -> Bool {
            folder.caseSensitive ? a == b : a.caseInsensitiveCompare(b) == .orderedSame
        }
        for layer in LayerFile.allCases {
            let path = folder.components + [layer.rawValue]
            // Neither file may also be a directory required by the other.
            if picture.starts(with: path, by: sameName) || path.starts(with: picture, by: sameName) {
                throw RenderJobError.ioError("The still '\(still.path)' conflicts with render layer '\(layer.rawValue)'. Choose a different file or layer folder.")
            }
        }
    }

    /// A requested layer export must finish before the job can publish the still.
    public static func layerWriter(to directory: URL) -> @Sendable (PathTraceOutput) throws -> Void {
        { output in
            guard let layers = output.aovs else {
                throw RenderJobError.ioError("Missing requested render layers for '\(directory.path)'.")
            }
            do {
                try writeAOVBundle(layers, to: directory)
            } catch {
                throw RenderJobError.ioError("Could not save render layers in '\(directory.path)'. \(error.localizedDescription)")
            }
        }
    }

    /// Writes the layer bundle, replacing each file atomically.
    @discardableResult
    public static func writeAOVBundle(
        _ aovs: PathTraceAOVBundle,
        to directoryURL: URL
    ) throws -> [String: URL] {
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let albedoURL = directoryURL.appendingPathComponent(LayerFile.albedo.rawValue, isDirectory: false)
        let normalURL = directoryURL.appendingPathComponent(LayerFile.normal.rawValue, isDirectory: false)
        let depthURL = directoryURL.appendingPathComponent(LayerFile.depth.rawValue, isDirectory: false)
        let linearHDRURL = directoryURL.appendingPathComponent(LayerFile.linearHDR.rawValue, isDirectory: false)

        try aovs.albedoPNG.write(to: albedoURL, options: .atomic)
        try aovs.normalPNG.write(to: normalURL, options: .atomic)
        try aovs.depthPNG.write(to: depthURL, options: .atomic)
        try aovs.linearHDRTIFF.write(to: linearHDRURL, options: .atomic)

        return [
            "albedo": albedoURL,
            "normal": normalURL,
            "depth": depthURL,
            "linearHDR": linearHDRURL
        ]
    }
}

// MARK: - Deterministic Mock Backend with Fault Injection

/// Deterministic sRGB PNG generator and fault-injection backend for unit & acceptance tests (`T16`).
/// Produces valid, color-tagged 8-bit sRGB PNGs whose pixel payload deterministically reflects the
/// evaluated `RenderPacket`, dimensions, sample count, and transparency setting.
public final class MockFrameRenderBackend: FrameRenderBackend {
    public struct Config: Sendable {
        public var perFrameDelayMilliseconds: Int
        /// Optional zero-based frame number (computed from `packet.evaluatedTick` at `fps`) that triggers a simulated GPU error.
        public var failAtFrame: Int?
        public var failMessage: String
        public var fps: Int
        /// Optional callback invoked after each frame finishes rendering (receives evaluated frame number and tick).
        public var onFrameRendered: (@Sendable (_ frame: Int, _ tick: Int64) -> Void)?
        /// Optional custom fault hook returning an error message to simulate GPU failure.
        public var customFault: (@Sendable (_ callIndex: Int, _ frame: Int, _ packet: RenderPacket) -> String?)?

        public init(
            perFrameDelayMilliseconds: Int = 0,
            failAtFrame: Int? = nil,
            failMessage: String = "Simulated Metal GPU command buffer failure",
            fps: Int = 24,
            onFrameRendered: (@Sendable (_ frame: Int, _ tick: Int64) -> Void)? = nil,
            customFault: (@Sendable (_ callIndex: Int, _ frame: Int, _ packet: RenderPacket) -> String?)? = nil
        ) {
            self.perFrameDelayMilliseconds = perFrameDelayMilliseconds
            self.failAtFrame = failAtFrame
            self.failMessage = failMessage
            self.fps = max(TimeClock.minFPS, min(TimeClock.maxFPS, fps))
            self.onFrameRendered = onFrameRendered
            self.customFault = customFault
        }
    }

    private struct MutableState: Sendable {
        var config: Config
        var callCount: Int = 0
        var renderedFrames: [Int] = []
        var renderedRevisions: [UInt64] = []
    }

    public let rendererBuild: String
    private let state: OSAllocatedUnfairLock<MutableState>

    public init(
        rendererBuild: String = RenderJobRequest.defaultRendererBuild,
        config: Config = Config()
    ) {
        self.rendererBuild = rendererBuild
        self.state = OSAllocatedUnfairLock(initialState: MutableState(config: config))
    }

    public convenience init(
        rendererBuild: String = RenderJobRequest.defaultRendererBuild,
        perFrameDelayMilliseconds: Int = 0,
        failAtFrame: Int? = nil,
        failMessage: String = "Simulated Metal GPU command buffer failure",
        fps: Int = 24,
        onFrameRendered: (@Sendable (_ frame: Int, _ tick: Int64) -> Void)? = nil
    ) {
        self.init(
            rendererBuild: rendererBuild,
            config: Config(
                perFrameDelayMilliseconds: perFrameDelayMilliseconds,
                failAtFrame: failAtFrame,
                failMessage: failMessage,
                fps: fps,
                onFrameRendered: onFrameRendered
            )
        )
    }

    public func updateConfig(_ transform: @Sendable (inout Config) -> Void) {
        state.withLock { s in
            transform(&s.config)
        }
    }

    public var renderedCallCount: Int {
        state.withLock { $0.callCount }
    }

    public var renderedFrames: [Int] {
        state.withLock { $0.renderedFrames }
    }

    public var renderedRevisions: [UInt64] {
        state.withLock { $0.renderedRevisions }
    }

    public func renderFrame(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool
    ) throws -> Data {
        let (callIndex, cfg) = state.withLock { s -> (Int, Config) in
            let idx = s.callCount
            s.callCount += 1
            return (idx, s.config)
        }

        let frame = TimeClock.nearestFrame(forTicks: packet.evaluatedTick, fps: cfg.fps)

        if cfg.perFrameDelayMilliseconds > 0 {
            let totalMs = cfg.perFrameDelayMilliseconds
            var remaining = totalMs
            while remaining > 0 {
                let slice = min(5, remaining)
                Thread.sleep(forTimeInterval: Double(slice) / 1000.0)
                remaining -= slice
            }
        }

        if let faultFrame = cfg.failAtFrame, faultFrame == frame {
            throw RenderJobError.gpuRenderFailure(frame: frame, message: cfg.failMessage)
        }
        if let customError = cfg.customFault?(callIndex, frame, packet) {
            throw RenderJobError.gpuRenderFailure(frame: frame, message: customError)
        }

        let seed = Self.packetSignatureBytes(
            packet: packet,
            width: width,
            height: height,
            samplesPerPixel: samplesPerPixel,
            transparentBackground: transparentBackground
        )

        let png = try Self.generateDeterministicPNG(
            seed: seed,
            width: width,
            height: height,
            transparentBackground: transparentBackground
        )

        state.withLock { s in
            s.renderedFrames.append(frame)
            s.renderedRevisions.append(packet.documentRevision)
        }
        cfg.onFrameRendered?(frame, packet.evaluatedTick)
        return png
    }

    // MARK: - Deterministic Packet Signature & PNG Synthesis

    private static func packetSignatureBytes(
        packet: RenderPacket,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool
    ) -> [UInt8] {
        var hasher = SHA256()

        func feedInt64(_ v: Int64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { hasher.update(bufferPointer: $0) }
        }

        func feedDouble(_ d: Double) {
            let norm = (d == 0.0) ? 0.0 : d
            var bits = norm.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { hasher.update(bufferPointer: $0) }
        }

        func feedString(_ s: String) {
            feedInt64(Int64(s.utf8.count))
            hasher.update(data: Data(s.utf8))
        }

        func feedMat4(_ m: simd_double4x4) {
            feedDouble(m.columns.0.x); feedDouble(m.columns.0.y); feedDouble(m.columns.0.z); feedDouble(m.columns.0.w)
            feedDouble(m.columns.1.x); feedDouble(m.columns.1.y); feedDouble(m.columns.1.z); feedDouble(m.columns.1.w)
            feedDouble(m.columns.2.x); feedDouble(m.columns.2.y); feedDouble(m.columns.2.z); feedDouble(m.columns.2.w)
            feedDouble(m.columns.3.x); feedDouble(m.columns.3.y); feedDouble(m.columns.3.z); feedDouble(m.columns.3.w)
        }

        feedString("macpoly.mock.frame.v1")
        feedInt64(Int64(width))
        feedInt64(Int64(height))
        feedInt64(Int64(samplesPerPixel))
        feedInt64(transparentBackground ? 1 : 0)
        feedInt64(packet.evaluatedTick)
        feedString(packet.clipID?.uuidString ?? "none")

        // Camera state
        feedString(packet.activeCamera.objectID?.uuidString ?? "fallback")
        feedMat4(packet.activeCamera.viewMatrix)
        feedMat4(packet.activeCamera.projMatrix)

        // Environment
        feedString(packet.environment.preset.rawValue)
        if packet.environment.softAurora { feedString("soft-aurora") }
        if packet.environment.waterLight != 0 { feedString("water-light"); feedDouble(packet.environment.waterLight) }
        if packet.environment.fullSkyLight { feedString("full-sky-light") }
        if packet.environment.sunShafts != 0 { feedString("sun-shafts"); feedDouble(packet.environment.sunShafts) }
        feedDouble(packet.environment.backgroundColor.x)
        feedDouble(packet.environment.backgroundColor.y)
        feedDouble(packet.environment.backgroundColor.z)
        feedDouble(packet.environment.exposureStops)
        feedDouble(packet.environment.ambientIntensity)
        if let sky = packet.environment.sunSky { feedString(sky.fingerprint) }

        // Lights
        feedInt64(Int64(packet.lights.count))
        for light in packet.lights {
            feedString(light.objectID.uuidString)
            feedDouble(light.worldPosition.x); feedDouble(light.worldPosition.y); feedDouble(light.worldPosition.z)
            feedDouble(light.worldDirection.x); feedDouble(light.worldDirection.y); feedDouble(light.worldDirection.z)
            feedDouble(light.linearColor.x); feedDouble(light.linearColor.y); feedDouble(light.linearColor.z)
            feedDouble(light.intensity)
            feedInt64(light.renderVisible ? 1 : 0)
            if light.shaping != .standard { feedString(light.shaping.fingerprint) }
        }

        // Instances and evaluated mesh hashes
        let visibleInstances = packet.instances.filter(\.renderVisible)
        feedInt64(Int64(visibleInstances.count))
        for inst in visibleInstances {
            feedString(inst.objectID.uuidString)
            if let mesh = packet.meshes[inst.contentKey] {
                feedString(mesh.canonicalContentKey)
                feedString(mesh.evaluatedMeshHash)
            } else {
                feedString(inst.contentKey)
            }
            feedMat4(inst.worldMatrix)
            feedInt64(Int64(inst.materialSlots.count))
            for slot in inst.materialSlots {
                feedString(slot?.uuidString ?? "default")
                if let matID = slot, let mat = packet.materials[matID] {
                    feedDouble(mat.baseColorFactor.x); feedDouble(mat.baseColorFactor.y)
                    feedDouble(mat.baseColorFactor.z); feedDouble(mat.baseColorFactor.w)
                    feedDouble(mat.metallicFactor)
                    feedDouble(mat.roughnessFactor)
                }
            }
        }

        // Smoke, fire and fog. Scenes without them keep their hashes.
        for volume in packet.volumes where volume.renderVisible {
            feedString(volume.objectID.uuidString)
            feedMat4(volume.world)
            feedString("\(volume.volume)")
            feedString(volume.bake?.digest ?? "none")
            feedDouble(volume.frame)
            feedDouble(volume.seconds)
        }

        return Array(hasher.finalize())
    }

    private static func generateDeterministicPNG(
        seed: [UInt8],
        width: Int,
        height: Int,
        transparentBackground: Bool
    ) throws -> Data {
        let pixelCount = width * height
        var rgba = [UInt8](repeating: 0, count: pixelCount * 4)

        let bgR = seed[0]
        let bgG = seed[1]
        let bgB = seed[2]
        let bgA: UInt8 = transparentBackground ? 0 : 255

        // Fill base color cleanly (fast PNG compression even at 4K)
        var i = 0
        while i < rgba.count {
            rgba[i] = bgR
            rgba[i + 1] = bgG
            rgba[i + 2] = bgB
            rgba[i + 3] = bgA
            i += 4
        }

        // Stamp all 32 digest bytes into the top-left pixels so every distinct packet produces unique PNG bytes
        let stampPixels = min(width, 16)
        for px in 0..<stampPixels {
            let base = px * 4
            rgba[base] = seed[(px * 2) % seed.count]
            rgba[base + 1] = seed[(px * 2 + 1) % seed.count]
            rgba[base + 2] = seed[(px * 3 + 5) % seed.count]
            rgba[base + 3] = 255
        }

        return try OffscreenRenderer.encodeSRGBPNG(
            rgba8Bytes: rgba,
            width: width,
            height: height,
            transparentBackground: transparentBackground
        )
    }
}
