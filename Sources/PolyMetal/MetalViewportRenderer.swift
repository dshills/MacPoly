import Foundation
import Metal
import MetalKit
import os
import simd
import PolyCore
import PolyEvaluation

/// Telemetry snapshot for the opt-in viewport diagnostics panel (`ARCH-03` / `T20`).
public struct ViewportDiagnosticsSnapshot: Sendable, Equatable {
    public var isDeviceAvailable: Bool
    public var deviceName: String
    public var libraryOrigin: ShaderLibraryOrigin?
    public var drawableWidth: Int
    public var drawableHeight: Int
    public var backingScaleFactor: Double
    public var renderedFrameCount: UInt64
    public var skippedNilDrawableCount: UInt64
    public var lastFrameDurationMs: Double
    public var lastPresentedIntervalMs: Double
    public var lastPickDurationMs: Double
    public var cacheStats: GPUCacheStats

    public init(
        isDeviceAvailable: Bool = false,
        deviceName: String = "Unavailable",
        libraryOrigin: ShaderLibraryOrigin? = nil,
        drawableWidth: Int = 0,
        drawableHeight: Int = 0,
        backingScaleFactor: Double = 1.0,
        renderedFrameCount: UInt64 = 0,
        skippedNilDrawableCount: UInt64 = 0,
        lastFrameDurationMs: Double = 0.0,
        lastPresentedIntervalMs: Double = 0.0,
        lastPickDurationMs: Double = 0.0,
        cacheStats: GPUCacheStats = GPUCacheStats()
    ) {
        self.isDeviceAvailable = isDeviceAvailable
        self.deviceName = deviceName
        self.libraryOrigin = libraryOrigin
        self.drawableWidth = drawableWidth
        self.drawableHeight = drawableHeight
        self.backingScaleFactor = backingScaleFactor
        self.renderedFrameCount = renderedFrameCount
        self.skippedNilDrawableCount = skippedNilDrawableCount
        self.lastFrameDurationMs = lastFrameDurationMs
        self.lastPresentedIntervalMs = lastPresentedIntervalMs
        self.lastPickDurationMs = lastPickDurationMs
        self.cacheStats = cacheStats
    }
}

/// Only issued for an actual drawable presentation. All times use the Core Animation
/// monotonic clock. A superseded frame still counts towards displayed frame cadence.
public struct ViewportPresentation: Sendable {
    public let documentID: DocumentID
    public let revision: UInt64
    public let packetIdentity: UUID
    public let packetSerial: UInt64
    public let inputSerial: UInt64
    public let frameSerial: UInt64
    public let quality: EvaluationQuality
    public let evaluatedTick: Int64
    public let cameraSignature: UInt64
    public let drawableWidth: Int
    public let drawableHeight: Int
    public let inputTime: Double?
    public let drawTime: Double
    public let presentedTime: Double
    public let intervalMilliseconds: Double?
    public var inputLatencyMilliseconds: Double? {
        guard let inputTime, isCurrent, presentedTime >= inputTime else { return nil }
        return (presentedTime - inputTime) * 1000
    }
    public let meshUploadBytes: UInt64
    public let meshBlitBytes: UInt64
    public let textureUploadBytes: UInt64
    public let instanceUploadBytes: UInt64
    public let overlayUploadBytes: UInt64
    public let isCurrent: Bool
}

/// No packet, buffers, drawable or view retained by the presentation callback.
struct SubmittedFrame: Sendable {
    let documentID: DocumentID
    let revision: UInt64
    let packetIdentity: UUID
    let quality: EvaluationQuality
    let tick: Int64
    let token: PickContextToken
    let packet: RenderPacket
    let serial: UInt64
    let inputSerial: UInt64
    let inputTime: Double?
    let drawTime: Double
    let renderGeneration: UInt64
    let meshUploadBytes: UInt64
    let meshBlitBytes: UInt64
    let textureUploadBytes: UInt64
    let instanceUploadBytes: UInt64
    let overlayUploadBytes: UInt64
}

/// Live Metal viewport renderer driving an `MTKView` with draw-on-invalidation when idle,
/// bounded in-flight frames, Retina 1x/2x support, device-loss resilience (`PLAT-01`),
/// `OSSignpost` telemetry (`T20`), and hybrid GPU/CPU picking (`UI-03` / `REND-01`).
@MainActor
public final class MetalViewportRenderer: NSObject, MTKViewDelegate {
    private static let signposter = OSSignposter(subsystem: "com.macpoly.PolyMetal", category: "Viewport")
    static let maxInFlightFrames = 3
    /// Three frames in flight, each with up to 48 bands. With the usual limit of 64 the main thread would wait for a new one.
    static let maxCommandBuffers = 256

    // MARK: - Device & Pipeline State

    public private(set) var device: (any MTLDevice)?
    public private(set) var commandQueue: (any MTLCommandQueue)?
    public private(set) var pipelines: PipelineCatalog?
    public private(set) var resourceCache: GPUResourceCache?
    public private(set) var sceneEncoder: SceneRenderEncoder?
    private var referenceRenderer: ReferencePictureRenderer?
    private var cameraBlur: CameraBlurRenderer?
    private var physicsRenderer: PhysicsOverlayRenderer?
    private var stageRenderer: StageRenderer?
    private var selectionRim: SelectionRim?
    private let inkRenderer = InkRenderer()
    private var stageRefiner: StageRefiner?
    private var screenMirror: ScreenMirror?
    private var flatMirror = FlatMirror()
    /// Built when path tracing is first shown, so opening a window does not wait for it.
    public var pathTracer: MetalPathTracer? {
        if tracer == nil, !tracerUnavailable, traceRetry.mayTrace(at: CACurrentMediaTime()), let device, let resourceCache {
            do {
                tracer = try MetalPathTracer(device: device, resourceCache: resourceCache, library: nil, recovery: nil,
                                             simulatedFailure: simulatedTraceFailure)
            } catch let failure as TraceBatchFailure where failure.isReset {
                traceLater(after: failure)
            } catch { tracerUnavailable = true }
        }
        return tracer
    }

    /// Asks for one more frame after a pause. The main thread goes on meanwhile.
    private func traceLater(after error: any Error) {
        let reset = (error as? TraceBatchFailure)?.isReset == true
        guard let pause = traceRetry.lost(at: CACurrentMediaTime(), reset: reset) else {
            recoversFromReset = false
            Self.log.error("The live view stopped tracing after \(self.traceRetry.losses) losses: \(error.localizedDescription, privacy: .public)")
            return
        }
        Self.log.warning("The live view traces again in \(pause) s: \(error.localizedDescription, privacy: .public)")
        // A loss of another kind does not end it. Only a good picture or giving up does.
        if reset { recoversFromReset = true }
        nextAttempt?.cancel()
        nextAttempt = Task { @MainActor [weak self] in
            do { try await Task.sleep(for: .seconds(pause)) } catch { return }
            self?.nextAttempt = nil
            self?.requestRedraw()
        }
    }

    /// What the last good traced frame on the screen shows. Nil when something else is on the screen.
    private struct TracedView: Equatable { let packet: UUID, generation: UInt64, width: Int, height: Int }
    private var shownTrace: TracedView?
    /// The first good pass after a start. The interface counts along from here.
    public var onTraceStarted: (@MainActor () -> Void)?

    /// During a short pause the last good picture stays. In a longer one the view goes on with its normal picture.
    private func holdsLastTrace(of packet: RenderPacket) -> Bool {
        guard let shownTrace, shadingMode == .pathTraced, !traceRetry.gaveUp, traceRetry.losses <= 2,
              !traceRetry.mayTrace(at: CACurrentMediaTime()) else { return false }
        return shownTrace == TracedView(packet: packet.packetIdentity, generation: renderGeneration,
                                        width: viewportMetrics.drawableWidth, height: viewportMetrics.drawableHeight)
    }

    private func finished(_ pass: LivePass, _ outcome: LivePass.Outcome, showing view: TracedView) {
        let state = pathTraceViewportState
        // Passes of an earlier start say nothing about this one. So several frames lost together count as one loss.
        guard pass.accumulation === state.accumulation else { return }
        if let failure = outcome.failure {
            state.resetAccumulation()
            traceLater(after: failure)
            requestRedraw()
        } else if outcome.isGood {
            state.completed += 1
            shownTrace = view
            recoversFromReset = false
            state.adaptBands(from: pass.bandPixels, slowest: outcome.slowestBand)
            if state.completed == 1 { onTraceStarted?() }
        }
    }

    /// Forgets earlier losses, so the next frame tries again.
    private func forgetLosses() {
        nextAttempt?.cancel()
        nextAttempt = nil
        tracerUnavailable = false
        traceRetry = LiveTraceRetry()
        recoversFromReset = false
    }

    /// The person asks for ray tracing again after it stopped.
    public func retryTracing() {
        forgetLosses()
        requestRedraw()
    }

    /// True while the view shows its normal picture because tracing failed too often. The view then says so.
    public var tracingStopped: Bool { traceRetry.gaveUp || tracerUnavailable }
    public var onTracingStopped: (@MainActor (Bool) -> Void)?
    /// It stopped because the graphics chip was reset again and again, not because this scene or this Mac cannot be traced.
    public var stoppedByResets: Bool { traceRetry.gaveUp && traceRetry.wasReset }
    /// From a reset until the first good traced frame after it. The view shows its other picture meanwhile.
    public private(set) var recoversFromReset = false {
        didSet { if oldValue != recoversFromReset { onRecovery?(recoversFromReset) } }
    }
    public var onRecovery: (@MainActor (Bool) -> Void)?

    private static let log = Logger(subsystem: "com.macpoly", category: "Render")
    private(set) var traceRetry = LiveTraceRetry() {
        didSet { if oldValue.gaveUp != traceRetry.gaveUp { onTracingStopped?(tracingStopped) } }
    }
    private(set) var nextAttempt: Task<Void, Never>?
    /// Tests fail finished command buffers of the tracer here.
    var simulatedTraceFailure: (@Sendable (any MTLCommandBuffer) -> NSError?)? {
        didSet { tracer?.simulatedFailure = simulatedTraceFailure }
    }
#if DEBUG
    /// Interface pictures show what a person sees when every attempt is lost.
    public func loseEveryTrace() {
        simulatedTraceFailure = { _ in NSError(domain: MTLCommandBufferErrorDomain, code: Int(MTLCommandBufferError.timeout.rawValue)) }
    }
#endif
    private var tracer: MetalPathTracer?
    private var tracerUnavailable = false {
        didSet { if oldValue != tracerUnavailable { onTracingStopped?(tracingStopped) } }
    }
    private(set) var pathTraceViewportState = MetalPathTracer.ProgressiveViewportState()

    public private(set) var isDeviceAvailable: Bool = false
    public private(set) var deviceFailureMessage: String?
    /// True while the shaders compile on the side, usually once after an update. Nothing is drawn yet and nothing has failed.
    public private(set) var isGettingReady = false
    /// True from then until the first picture is on screen.
    public private(set) var awaitsFirstPicture = false
    public var onFirstPicture: (@MainActor () -> Void)?

    /// Number of progressive samples accumulated for the current viewport camera/scene in `.pathTraced` mode.
    public var pathTraceSampleCount: Int { pathTraceViewportState.completed }
    /// Target progressive sample count before idle viewport path tracing pauses refinement.
    public var maxViewportPathTraceSamples: Int = 64

    private let resourceBroker: ResourceBroker
    private weak var attachedView: MTKView?
    private let inFlightSemaphore = DispatchSemaphore(value: maxInFlightFrames)
    /// Belongs to `commandQueue`. An earlier one goes on until its frames are done.
    private var frameOrder = LiveTraceOrder<any MTLCommandBuffer>()
    private var deferredDraw = false
    private(set) var renderGeneration: UInt64 = 0
    private var displayNumber: NSNumber?
    private var displayedToken: PickContextToken?
    /// What the person sees, also when newer packets wait for their frames.
    private var displayedPacket: RenderPacket?
    private var shownSerial: UInt64 = 0
    private var viewportTable: ViewportDrawTable?
    private var inputTime: Double?
    public private(set) var inputSerial: UInt64 = 0
    public private(set) var lastPresentation: ViewportPresentation?
    public var onPresentation: (@MainActor (ViewportPresentation) -> Void)?

    /// Stamp event receipt before evaluation, including programmatic viewport input.
    @discardableResult
    public func recordInput() -> UInt64 {
        inputTime = CACurrentMediaTime()
        inputSerial &+= 1
        Self.signposter.emitEvent("ViewportInput", "serial \(self.inputSerial)")
        return inputSerial
    }

    /// Lets the canvas take input again when the frame shows the newest packet.
    @discardableResult
    private func markShown(_ frame: SubmittedFrame) -> Bool {
        shownSerial = frame.serial
        let isValid = frame.renderGeneration == renderGeneration
        displayedToken = isValid ? frame.token : nil
        displayedPacket = isValid ? frame.packet : nil
        if isValid { stopAwaitingFirstPicture() }
        return isValid && frame.token == currentPickContextToken()
    }

    func presented(_ frame: SubmittedFrame, at time: Double) {
        // macOS can report 0 for a frame that is on screen. It has no timing to record, but the canvas must take clicks on it.
        if time == 0, frame.serial > shownSerial { markShown(frame) }
        guard time.isFinite, time >= frame.drawTime, time > (lastPresentation?.presentedTime ?? 0) else { return }
        let interval = lastPresentation.map { (time - $0.presentedTime) * 1000 }
        let current = frame.serial >= shownSerial ? markShown(frame) : false
        let sample = ViewportPresentation(
            documentID: frame.documentID, revision: frame.revision, packetIdentity: frame.packetIdentity,
            packetSerial: frame.token.packetSerial, inputSerial: frame.inputSerial, frameSerial: frame.serial,
            quality: frame.quality, evaluatedTick: frame.tick, cameraSignature: frame.token.cameraSignature,
            drawableWidth: frame.token.drawableWidth, drawableHeight: frame.token.drawableHeight,
            inputTime: frame.inputTime, drawTime: frame.drawTime, presentedTime: time,
            intervalMilliseconds: interval, meshUploadBytes: frame.meshUploadBytes,
            meshBlitBytes: frame.meshBlitBytes,
            textureUploadBytes: frame.textureUploadBytes, instanceUploadBytes: frame.instanceUploadBytes,
            overlayUploadBytes: frame.overlayUploadBytes, isCurrent: current && frame.inputSerial == inputSerial
        )
        lastPresentation = sample
        Self.signposter.emitEvent("ViewportPresented", "frame \(frame.serial) input \(frame.inputSerial) revision \(frame.revision)")
        onPresentation?(sample)
    }

    // Cached offscreen intermediate textures resized lazily on drawable size change
    private var hdrColorTexture: (any MTLTexture)?
    private var depthTexture: (any MTLTexture)?
    private var shadowMapTexture: (any MTLTexture)?
    private var pickIDTexture: (any MTLTexture)?
    private var pickDepthTexture: (any MTLTexture)?
    private var postHDRTextureA: (any MTLTexture)?
    private var postHDRTextureB: (any MTLTexture)?
    private var postBloomHalfA: (any MTLTexture)?
    private var postBloomHalfB: (any MTLTexture)?
    private var postPreFXAATexture: (any MTLTexture)?
    private var cachedTargetWidth: Int = 0
    private var cachedTargetHeight: Int = 0

    // Latest GPU pick buffer snapshot (automatically invalidated on camera/packet/size change)
    private var cachedPickSnapshot: GPUPickBufferSnapshot?
    private var pickTextureToken: PickContextToken?

    // MARK: - Viewport Configuration & Scene State

    private var paintMaps: SurfaceMaps?
    public var paintStroke: (any PaintPreviewSource)? {
        didSet {
            guard oldValue !== paintStroke else { return }
            paintMaps = nil
            invalidatePickCache()
            requestRedraw()
        }
    }

    public var currentPacket: RenderPacket? {
        didSet {
            guard oldValue?.packetIdentity != currentPacket?.packetIdentity else { return }
            if oldValue?.sceneIdentity != currentPacket?.sceneIdentity {
                paintMaps = nil
                motion.stop()
                pathTraceViewportState.invalidateScene()
            } else { motion.cameraChanged(at: CACurrentMediaTime()) }
            if let oldValue, oldValue.documentID != currentPacket?.documentID {
                viewportTable = nil
                screenMirror = nil
                flatMirror = FlatMirror()
                invalidateRenderMode()
                releaseRenderTargets()
                sceneEncoder?.discardOverlays()
                resourceCache?.clearAll()
            }
            traceRetry.sceneChanged()
            invalidatePickCache()
            requestRedraw()
        }
    }

    /// A camera shot uses render visibility and omits editor overlays and picking.
    /// Evaluation quality is independent of the view's purpose.
    public var isShotPreview = false {
        didSet {
            guard oldValue != isShotPreview else { return }
            invalidateRenderMode()
            viewportTable = nil
            sceneEncoder?.discardOverlays()
            pathTraceViewportState.invalidateScene()
            requestRedraw()
        }
    }

    public var shadingMode: ShadingMode = .solid {
        didSet {
            if shadingMode != oldValue {
                forgetLosses()
                invalidateRenderMode()
                motion = MotionDetail()
                motionTimes = MotionTimes()
                pathTraceViewportState.resetAccumulation()
                requestRedraw()
            }
        }
    }

    /// Light, sky and ground around the scene in Material view. Nil draws the plain view.
    public var stage: ViewStage? {
        didSet {
            if stage != oldValue { invalidateRenderMode(); requestRedraw() }
        }
    }

    public var xRayEnabled: Bool = false {
        didSet {
            if xRayEnabled != oldValue { invalidateRenderMode(); requestRedraw() }
        }
    }

    public var overlayContext: ViewportOverlayContext = ViewportOverlayContext() {
        didSet { requestRedraw() }
    }

    /// Shows surfaces with baked light the way a game does.
    public var showsBakedLight = false {
        didSet {
            if showsBakedLight != oldValue { invalidateRenderMode(); requestRedraw() }
        }
    }
    public var diagnosticMode: DiagnosticRenderMode = .none {
        didSet {
            if diagnosticMode != oldValue { invalidateRenderMode(); requestRedraw() }
        }
    }

    public var viewportMetrics: ViewportMetrics = ViewportMetrics(
        boundsWidth: 1280,
        boundsHeight: 720,
        drawableWidth: 1280,
        drawableHeight: 720,
        origin: .bottomLeft
    )

    /// What the current shadow map shows, or nil when it must be drawn again.
    private var drawnShadow: ShadowScene?
    private var shadowsDrawnAt = 0.0
    private var awaitsShadows = false
    private var closeShadow: CloseShadow?
    private var drawnCloseShadow: ShadowScene?
    private var cachedShadowSigKey: (UUID, Bool)?
    private var cachedShadowSigValue: UInt64 = 0
    private let lampShadows = KeptLampShadows()
    private(set) var shadowPassCount = 0

    /// Draws fewer pixels while the camera moves, if that is needed to keep up, and all of them when it stops.
    public var adaptsToMotion = true {
        didSet { if adaptsToMotion != oldValue { requestRedraw() } }
    }
    var motion = MotionDetail()
    private(set) var traceLook = TraceLook()
    /// Off only to compare with a sky that is read for every pixel.
    var preparesSkyLight = true
    private var motionTimes = MotionTimes()
    private var motionTargets: MotionTargets?
    private var awaitsRest = false
    /// Whether the last frame's soft effects took fewer samples.
    private(set) var drewFewerSamples = false
    /// Width of the last drawn scene as a part of the full width.
    public private(set) var lastSceneScale = 1.0

    // Telemetry counters
    private var renderedFrameCount: UInt64 = 0
    private var skippedNilDrawableCount: UInt64 = 0
    private var lastFrameDurationMs: Double = 0.0
    /// How long the graphics chip worked on the last finished frame, without waiting for the display.
    private(set) var lastGPUDurationMs: Double = 0
    private var lastPickDurationMs: Double = 0.0
    private(set) var needsRedrawFlag: Bool = true

    /// Callback invoked when device availability changes (e.g. device loss or recovery).
    public var onDeviceStateChanged: (@MainActor (Bool, String?) -> Void)?

    // MARK: - Initialization & Device Lifecycle (PLAT-01)

    public init(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), bundle: Bundle = .main,
                resourceBroker: ResourceBroker = .shared, waitsForShaders: Bool = true) {
        self.resourceBroker = resourceBroker
        super.init()
        if !waitsForShaders, let device, !SharedShaders.rasterIsReady(device: device, bundle: bundle) { getReady(device, bundle: bundle) }
        else { configureWithDevice(device, bundle: bundle) }
    }

    /// Lets the window appear while the shaders compile.
    private func getReady(_ device: any MTLDevice, bundle: Bundle) {
        self.device = device
        (isGettingReady, awaitsFirstPicture) = (true, true)
        nonisolated(unsafe) let device = device
        DispatchQueue.global(qos: .userInitiated).async {
            _ = try? SharedShaders.raster(device: device, bundle: bundle, warmStage: true)
            Task { @MainActor [weak self] in self?.finishGettingReady(bundle: bundle) }
        }
    }

    /// False during the first start after an update. A picture asked for then waits, so callers that can do without one ask first.
    public static func canDrawNow(device: (any MTLDevice)? = MTLCreateSystemDefaultDevice(), bundle: Bundle = .main) -> Bool {
        device.map { SharedShaders.rasterIsReady(device: $0, bundle: bundle) } ?? false
    }

    /// Sets the view up now. Waits for the shaders if they still compile, for callers that need a picture and cannot come back.
    public func finishGettingReady(bundle: Bundle = .main) {
        guard isGettingReady, let device else { return }
        if !configureWithDevice(device, bundle: bundle) { stopAwaitingFirstPicture() }
    }

    private func stopAwaitingFirstPicture() {
        guard awaitsFirstPicture else { return }
        awaitsFirstPicture = false
        onFirstPicture?()
    }

    /// Initializes or recovers the Metal stack on a device. Never crashes if `device == nil` (`PLAT-01`).
    @discardableResult
    public func configureWithDevice(_ newDevice: (any MTLDevice)?, bundle: Bundle = .main) -> Bool {
        isGettingReady = false
        releaseRenderTargets()
        invalidateRenderMode()
        viewportTable = nil
        pathTraceViewportState.invalidateScene()
        paintMaps = nil
        pathTraceViewportState.releaseTextures()

        guard let dev = newDevice else {
            self.device = nil
            self.commandQueue = nil
            self.pipelines = nil
            self.resourceCache = nil
            self.sceneEncoder = nil
            self.tracer = nil
            self.isDeviceAvailable = false
            self.deviceFailureMessage = PolyMetalError.noMetalDevice.localizedDescription
            onDeviceStateChanged?(false, deviceFailureMessage)
            return false
        }

        do {
            guard let queue = dev.makeCommandQueue(maxCommandBufferCount: Self.maxCommandBuffers) else {
                throw PolyMetalError.commandQueueCreationFailed
            }
            let catalog = try SharedShaders.raster(device: dev, bundle: bundle, warmStage: true)
            let cache = try GPUResourceCache(device: dev, resourceBroker: resourceBroker)
            let encoder = try SceneRenderEncoder(device: dev, pipelines: catalog, cache: cache)
            encoder.clearOrder.whenChanged { [weak self] in
                Task { @MainActor in
                    self?.stageRefiner?.reset()   // The pictures so far have the old order
                    self?.requestRedraw()
                }
            }

            self.device = dev
            self.commandQueue = queue
            self.frameOrder = LiveTraceOrder()
            self.pipelines = catalog
            self.resourceCache = cache
            self.sceneEncoder = encoder
            self.tracer = nil
            forgetLosses()
            self.isDeviceAvailable = true
            self.deviceFailureMessage = nil
            if let view = attachedView {
                view.device = dev
                requestRedraw()
            }
            onDeviceStateChanged?(true, nil)
            return true
        } catch {
            self.device = nil
            self.commandQueue = nil
            self.pipelines = nil
            self.resourceCache = nil
            self.sceneEncoder = nil
            self.tracer = nil
            self.isDeviceAvailable = false
            self.deviceFailureMessage = error.localizedDescription
            onDeviceStateChanged?(false, deviceFailureMessage)
            return false
        }
    }

    /// Handles runtime device loss or display GPU removal cleanly without resetting selection (`PLAT-01` / `T00`).
    public func handleDeviceLoss(reason: String = "Metal GPU device became unavailable.") {
        isGettingReady = false
        stopAwaitingFirstPicture()
        releaseRenderTargets()
        invalidateRenderMode()
        viewportTable = nil
        pathTraceViewportState.invalidateScene()
        paintMaps = nil
        pathTraceViewportState.releaseTextures()
        device = nil
        commandQueue = nil
        pipelines = nil
        resourceCache = nil
        sceneEncoder = nil
        referenceRenderer = nil
        physicsRenderer = nil
        stageRenderer = nil
        selectionRim = nil
        stageRefiner = nil
        screenMirror = nil
        flatMirror = FlatMirror()
        tracer = nil
        SharedShaders.discard()
        isDeviceAvailable = false
        deviceFailureMessage = "\(reason) Menus, Save Copy, and recovery remain available."
        onDeviceStateChanged?(false, deviceFailureMessage)
    }

    /// Attaches this renderer to an `MTKView`, enabling draw-on-invalidation when idle (`REND-01`).
    public func attach(to view: MTKView) {
        if attachedView !== view { attachedView?.delegate = nil }
        attachedView = view
        viewportMetrics.surfaceID = UUID()
        invalidateRenderMode()
        view.device = device
        view.colorPixelFormat = .bgra8Unorm
        view.depthStencilPixelFormat = .invalid // Managed via our own Depth32Float texture
        view.framebufferOnly = false
        view.isPaused = true
        view.enableSetNeedsDisplay = true
        view.autoResizeDrawable = true
        view.delegate = self

        synchronizeDrawable(in: view)
        requestRedraw()
    }

    /// Marks the viewport dirty so `MTKView` renders on the next display pass.
    public func requestRedraw() {
        needsRedrawFlag = true
        attachedView?.needsDisplay = true
    }

    public func invalidatePickCache() {
        cachedPickSnapshot = nil
        pickTextureToken = nil
    }

    private func invalidateRenderMode() {
        renderGeneration &+= 1
        displayedToken = nil
        displayedPacket = nil
        invalidatePickCache()
    }

    public func backingPropertiesChanged() {
        if let view = attachedView { synchronizeDrawable(in: view) }
        viewportMetrics.surfaceID = UUID()
        invalidateRenderMode()
        pathTraceViewportState.resetAccumulation()
        requestRedraw()
    }

    // MetalKit normally tracks the backing automatically. A scale change without
    // a layout change can arrive before the layer has adopted the new pixel size.
    private func synchronizeDrawable(in view: MTKView) {
        let native = view.preferredDrawableSize
        if view.autoResizeDrawable, native.width > 0, native.height > 0 {
            let pixels = CGSize(width: max(1, native.width.rounded()), height: max(1, native.height.rounded()))
            if view.drawableSize != pixels { view.drawableSize = pixels }
        }
        updateViewportMetrics(from: view)
    }

    /// Reject input against a pending frame. Headless/offscreen users may pick a packet directly.
    public func selectableContext() -> PickContextToken? { selectable()?.token }

    /// While a clip plays, the next packet is always on its way. Input then counts for the picture on screen,
    /// as long as only time has moved on.
    private func selectable() -> (packet: RenderPacket, token: PickContextToken)? {
        guard !isShotPreview, let token = currentPickContextToken(), let packet = currentPacket else { return nil }
        if attachedView?.window == nil || displayedToken == token { return (packet, token) }
        guard let shown = displayedPacket, let shownToken = displayedToken,
              shown.documentID == packet.documentID, shown.documentRevision == packet.documentRevision,
              shown.evaluatedTick != packet.evaluatedTick, shownToken.viewport == token.viewport else { return nil }
        return (shown, shownToken)
    }

#if DEBUG
    /// A window beyond every display never reports a frame as shown. Interface pictures call this before a made-up click.
    public func treatCurrentFrameAsDisplayed() {
        displayedToken = currentPickContextToken()
        displayedPacket = currentPacket
        stopAwaitingFirstPicture()
    }
#endif

    public func currentPickContextToken() -> PickContextToken? {
        if let view = attachedView { updateViewportMetrics(from: view) }
        guard let packet = currentPacket else { return nil }
        return PickContextToken(packet: packet, viewport: viewportMetrics)
    }

    public func diagnostics() -> ViewportDiagnosticsSnapshot {
        ViewportDiagnosticsSnapshot(
            isDeviceAvailable: isDeviceAvailable,
            deviceName: device?.name ?? "Unavailable",
            libraryOrigin: pipelines?.libraryOrigin,
            drawableWidth: viewportMetrics.drawableWidth,
            drawableHeight: viewportMetrics.drawableHeight,
            backingScaleFactor: viewportMetrics.backingScaleX,
            renderedFrameCount: renderedFrameCount,
            skippedNilDrawableCount: skippedNilDrawableCount,
            lastFrameDurationMs: lastFrameDurationMs,
            lastPresentedIntervalMs: lastPresentation?.intervalMilliseconds ?? 0,
            lastPickDurationMs: lastPickDurationMs,
            cacheStats: resourceCache?.stats() ?? GPUCacheStats()
        )
    }

    // MARK: - MTKViewDelegate

    public func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) {
        updateViewportMetrics(from: view, overrideDrawableSize: size)
        invalidatePickCache()
        pathTraceViewportState.resetAccumulation()
        requestRedraw()
    }

    public func draw(in view: MTKView) {
        guard let packet = currentPacket else { return }
        GPUResourceCache.withViewport(packet.documentID) { drawViewport(in: view) }
    }

    let volumeRest = VolumeRest()
    /// The number of this picture when whole pictures of a resting view are averaged. The smoke then follows it and keeps no average of its own.
    var averagedPicture: Int?
    /// Watches over the smoke's own average, as `StageRefiner.average` does over whole pictures.
    let volumeAverage = AverageGuard()
    private var volumeRefinement: Task<Void, Never>?
    private var refinedFrame = 0

    /// Draws on while the smoke still has grain. Each picture starts when the one before has left the graphics chip, so input waits for
    /// one at most. The first time it pauses a moment, to keep out of the way of playback and of a moving camera.
    private func refineVolumes(after command: any MTLCommandBuffer, shown: Bool) {
        volumeRefinement?.cancel()
        volumeRefinement = nil
        refinedFrame += 1
        guard shown else { return volumeRest.reset() }
        if volumeRest.grew {
            if volumeRest.isFirst { volumeAverage.startOver() }
            let run = volumeAverage.run, simulated = simulatedFrameFailure
            command.addCompletedHandler { [weak self] buffer in
                guard buffer.status != .completed || simulated?(buffer) == true else { return }
                Task { @MainActor [weak self] in
                    guard let self else { return }
                    self.lostFrame(of: run, in: self.volumeAverage) { self.volumeRest.reset() }
                }
            }
        }
        guard volumeRest.wantsMore else { return }
        let frame = refinedFrame, waits = volumeRest.isFirst
        command.addCompletedHandler { [weak self] buffer in
            let finished = buffer.status == .completed
            Task { @MainActor [weak self] in
                guard let self, self.refinedFrame == frame, finished else { return }
                self.volumeRefinement = Task { @MainActor [weak self] in
                    if waits { try? await Task.sleep(for: .milliseconds(120)) }
                    if !Task.isCancelled { self?.requestRedraw() }
                }
            }
        }
    }

    /// The first smoke of a session needs shaders that are not compiled yet. Until they are, the view shows the scene without it.
    private func volumesAreReady(_ packet: RenderPacket, device: any MTLDevice, traced: Bool) -> Bool {
        guard !packet.volumes.isEmpty else { return true }
        return SharedShaders.volumesAreReady(device: device, traced: traced) { [weak self] problem in
            Task { @MainActor [weak self] in
                guard let self else { return }
                if let problem { self.sceneEncoder?.cache.recordFailure(problem); return }
                // The stage may have averaged pictures without the smoke.
                self.stageRefiner?.reset()
                self.requestRedraw()
            }
        }
    }

    private func drawViewport(in view: MTKView) {
        let drawTime = CACurrentMediaTime()
        synchronizeDrawable(in: view)
        guard isDeviceAvailable,
              let dev = device,
              let queue = commandQueue,
              let encoder = sceneEncoder,
              let packet = currentPacket else {
            return
        }

        let before = encoder.cache.uploadCounters
        guard !view.bounds.isEmpty, view.drawableSize.width >= 1, view.drawableSize.height >= 1 else {
            skippedNilDrawableCount += 1
            return
        }

        guard !holdsLastTrace(of: packet) else { return }

        // Coalesce when the GPU is behind. Completion schedules one draw of the newest
        // state, preserving the final event without blocking AppKit on a semaphore.
        guard inFlightSemaphore.wait(timeout: .now()) == .success else {
            deferredDraw = true
            return
        }
        deferredDraw = false
        var committed = false
        defer { if !committed { inFlightSemaphore.signal() } }
        guard let drawable = view.currentDrawable else {
            skippedNilDrawableCount += 1
            return
        }
        // A drawable acquired before a resize can survive until this display
        // pass ends. Never resolve into it or pair it with a different depth size.
        let drawableW = drawable.texture.width
        let drawableH = drawable.texture.height
        guard drawableW == viewportMetrics.drawableWidth, drawableH == viewportMetrics.drawableHeight else {
            Task { @MainActor [weak self] in self?.requestRedraw() }
            return
        }

        let signpostID = Self.signposter.makeSignpostID()
        let state = Self.signposter.beginInterval("ViewportFrame", id: signpostID)
        let frameStart = CFAbsoluteTimeGetCurrent()

        guard ensureRenderTargets(width: drawableW, height: drawableH) else {
            Self.signposter.endInterval("ViewportFrame", state)
            return
        }

        guard let cmdBuf = queue.makeCommandBuffer(),
              let hdrTex = hdrColorTexture,
              let depthTex = depthTexture else {
            Self.signposter.endInterval("ViewportFrame", state)
            return
        }
        cmdBuf.label = "MacPoly.ViewportFrame"

        let sem = inFlightSemaphore
        cmdBuf.addCompletedHandler { [weak self] buffer in
            let failed = buffer.status == .error, seconds = buffer.gpuEndTime - buffer.gpuStartTime
            sem.signal()
            Task { @MainActor [weak self] in
                self?.lastGPUDurationMs = seconds * 1000
                // A discarded frame may have taken its shadow map with it.
                if failed { self?.drawnShadow = nil; self?.drawnCloseShadow = nil; self?.lampShadows.lost() }
                if let self, self.deferredDraw { self.requestRedraw() }
            }
        }

        // The editor table is culled for viewport visibility and contains selection tint.
        let xRay = xRayEnabled && !isShotPreview
        var drawing: ViewportDrawTable? = isShotPreview ? nil : ViewportDrawTable.prepare(
            packet: packet, xRay: xRay, tinted: !showsStage(for: packet), previous: viewportTable, cache: encoder.cache)
        viewportTable = drawing
        // Paint is speculative. Only this viewport's local draw table can
        // see it. Keep committed images available to exports and other views.
        if let stroke = paintStroke, !isShotPreview {
            do {
                let replay = paintMaps == nil
                let maps = try paintMaps ?? SurfaceMaps(packet: packet, cache: encoder.cache,
                    painting: stroke.imageIDs, commandBuffer: cmdBuf)
                try maps.updatePaint(stroke.takePreviewRegions(replay: replay),
                                     cache: encoder.cache, commandBuffer: cmdBuf)
                paintMaps = maps
                drawing?.paintMaps = maps
            } catch {
                paintMaps = nil
                encoder.cache.recordFailure(error.localizedDescription)
                Self.signposter.endInterval("ViewportFrame", state)
                return
            }
        }
        let usePathTracing = (shadingMode == .pathTraced) && drawing?.paintMaps == nil &&
            (diagnosticMode == .none) &&
            MetalPathTracer.isSupported(device: dev) &&
            traceRetry.mayTrace(at: CACurrentMediaTime()) &&
            (pathTracer != nil) && volumesAreReady(packet, device: dev, traced: true)
        let effectiveRasterMode: ShadingMode = (shadingMode == .pathTraced) ? .sceneLit : shadingMode

        let shown = shownStage(for: packet, shading: effectiveRasterMode)
        motion.hasSoftEffects = !usePathTracing && (shown != nil || packet.environment.postProcess.ssaoEnabled)
        for time in motionTimes.take() {
            // Shadows of lamps give way first.
            if let lamps = time.lamps, lampShadows.record(milliseconds: time.milliseconds, lamps, inFull: motion.step == 0) { continue }
            if let step = time.step { motion.record(milliseconds: time.milliseconds, step: step) }
        }
        let moves = adaptsToMotion && !isShotPreview && paintStroke == nil && diagnosticMode == .none && motion.moves(at: drawTime)
        // A change in a ray traced view shows at half size first. The full picture follows once nothing changes any more.
        if usePathTracing {
            traceLook.show(.init(packet: packet.packetIdentity, generation: renderGeneration, width: drawableW, height: drawableH), at: drawTime)
        }
        let looks = usePathTracing && adaptsToMotion && !isShotPreview && !(moves && motion.scale < 1) && traceLook.isWanted(at: drawTime)
        let scale = looks ? TraceLook.scale : moves ? motion.scale : 1
        let small = scale < 1 ? smallTargets(width: drawableW, height: drawableH, scale: scale, cache: encoder.cache) : nil
        // Less detail than at rest. The view needs a last frame in full.
        let isReduced = small != nil || moves && motion.step > 0 && motion.scale == 1
        let motionStep = isReduced ? motion.step : 0
        let fewerSamples = isReduced && moves && motion.fewerSamples
        drewFewerSamples = fewerSamples
        let sceneW = small?.width ?? drawableW, sceneH = small?.height ?? drawableH
        let sceneColor = small?.color ?? hdrTex, sceneDepth = small?.depth ?? depthTex
        lastSceneScale = Double(sceneW) / Double(drawableW)

        let isLit = diagnosticMode == .none && (effectiveRasterMode == .sceneLit || effectiveRasterMode == .materialPreview)
        // A frame with less detail is never part of the refined picture.
        let hasFewerLamps = lampShadows.begin(packet, moves: moves, adapts: adaptsToMotion && !isShotPreview && paintStroke == nil, at: drawTime)
        if isReduced || hasFewerLamps { stageRefiner?.reset() }
        let refiner = isReduced || hasFewerLamps ? nil : refiner(for: packet, shading: effectiveRasterMode, width: drawableW, height: drawableH, cache: encoder.cache,
                                                     inOwnLight: isLit && !usePathTracing)
        averagedPicture = refiner?.count

        let ownShadows = keptShadows(packet, light: nil, at: drawTime)
        var stageShadows: KeptShadows?
        var setup = encoder.buildLightingAndFrame(
            packet: packet,
            width: sceneW,
            height: sceneH,
            shadingMode: effectiveRasterMode,
            diagnosticMode: diagnosticMode,
            bakedLight: showsBakedLight && effectiveRasterMode != .materialPreview,
            transparentBackground: false,
            xRay: xRay,
            jitterPixels: refiner.map { StageRefiner.shift($0.count) } ?? .zero,
            forRender: isShotPreview,
            highContrast: !isShotPreview && overlayContext.highContrast,
            keptShadows: ownShadows,
            turn: refiner?.turn ?? 0,
            fewerSamples: fewerSamples
        )

        let stageFrame = shown.flatMap { shown -> StageFrame? in
            let renderer = stageRenderer.flatMap { $0.cache === encoder.cache ? $0 : nil } ?? StageRenderer(cache: encoder.cache)
            stageRenderer = renderer
            stageShadows = keptShadows(packet, light: renderer.light(for: shown).toKey, at: drawTime)
            return renderer.prepare(shown, packet: packet, turn: refiner?.turn ?? 0, fewerSamples: fewerSamples, keptShadows: stageShadows, setup: &setup)
        }

        var metrics = SceneRenderEncoder.PassMetrics()
        var resolvedLinearSource: any MTLTexture = sceneColor
        var shadowUpdate: ShadowScene?, closeUpdate: ShadowScene?

        var restsVolumes = false
        // Lines have the full detail of the window, also while the scene itself is drawn smaller.
        let inkPart = InkPart(left: 0, top: 0, width: drawableW, height: drawableH, fullWidth: drawableW, fullHeight: drawableH)
        func prepareInk() throws -> (any MTLTexture)? {
            try inkRenderer.prepare(inkPart, packet: packet, encoder: encoder, commandBuffer: cmdBuf, forRender: isShotPreview,
                                    table: isShotPreview ? nil : drawing)
        }
        var traced: (linearTexture: any MTLTexture, sampleCount: Int)?
        var pass: LivePass?
        let bands = LiveTraceFrame<any MTLCommandBuffer>()
        // The tracer starts afresh for another scene or size, so ask for the accumulation only when there is work.
        func currentPass() -> LivePass {
            let current = pass ?? LivePass(accumulation: pathTraceViewportState.accumulation, bandPixels: pathTraceViewportState.bandPixels,
                                           simulatedFailure: simulatedTraceFailure)
            pass = current
            return current
        }
        if usePathTracing, let tracer = pathTracer {
            do {
                traced = try tracer.encodeProgressiveViewportStep(
                    commandBuffer: cmdBuf,
                    state: pathTraceViewportState,
                    packet: packet,
                    width: sceneW,
                    height: sceneH,
                    depthTarget: sceneDepth,
                    forRender: isShotPreview,
                    submitBand: { band in
                        currentPass().track(band: band)
                        bands.hold(band)
                    }
                )
                _ = currentPass()
            } catch {
                pass = nil
                bands.drop()
                pathTraceViewportState.resetAccumulation()
                traceLater(after: error)
            }
        }
        if let ptResult = traced {
            resolvedLinearSource = ptResult.linearTexture
            do {
                resolvedLinearSource = try encoder.weather.draw(over: resolvedLinearSource, part: InkPart(resolvedLinearSource), packet: packet,
                                                                encoder: encoder, commandBuffer: cmdBuf, forRender: isShotPreview)
            } catch { encoder.cache.recordFailure("Weather cannot be drawn: \(error.localizedDescription)") }
            var glow = PostProcessSettings()
            let look = packet.environment.postProcess
            (glow.bloomEnabled, glow.bloomThreshold, glow.bloomIntensity, glow.bloomSpread) =
                (look.bloomEnabled, look.bloomThreshold, look.bloomIntensity, look.bloomSpread)
            // Finished pictures darken their corners a little less than this step does.
            glow.vignetteIntensity = look.vignetteIntensity * 0.42 / 0.45
            if look.bloomEnabled || look.vignetteIntensity > 1e-4, small != nil || ensurePostProcessTargets(width: drawableW, height: drawableH),
               let pA = small?.postA ?? postHDRTextureA, let pB = small?.postB ?? postHDRTextureB,
               let bA = small?.bloomA ?? postBloomHalfA, let bB = small?.bloomB ?? postBloomHalfB {
                resolvedLinearSource = encoder.encodeHDRPostProcess(
                    commandBuffer: cmdBuf, linearSource: resolvedLinearSource, depthSource: sceneDepth, postTargetA: pA, postTargetB: pB,
                    bloomHalfA: bA, bloomHalfB: bB, packet: packet, effects: glow)
            }
            metrics.drawCalls = 1
            metrics.triangleCount = packet.stats.visibleTriangleCount
        } else if let settled = refiner?.finished {
            resolvedLinearSource = settled
        } else {
            drawing?.encodeSparseUpdates(packet: packet, cache: encoder.cache, commandBuffer: cmdBuf)
            // 1. Directional Shadow Map
            // The first picture covers the whole scene from the light's side, so moving only the camera cannot change it.
            // The sharper ones are drawn again when the view has left them.
            let shadowScene = ShadowScene(scene: shadowCasterSignature(packet: packet, forRender: isShotPreview),
                                          forRender: isShotPreview, light: stageFrame?.light.toKey,
                                          windows: setup.frame.shadowWindows)
            if setup.hasShadowLight, let shadowTex = ensureShadowMap(setup.frame),
               drawnShadow != shadowScene || drawing?.paintMaps != nil {
                let old = drawing?.paintMaps == nil ? drawnShadow : nil
                drawnShadow = nil
                shadowPassCount += 1
                let complete = encoder.encodeShadowPass(
                    commandBuffer: cmdBuf,
                    packet: packet,
                    frameUniforms: setup.frame,
                    shadowMap: shadowTex,
                    forRender: isShotPreview,
                    viewportTable: drawing,
                    layers: shadowScene.outdated(since: old)
                )
                shadowUpdate = complete && drawing?.paintMaps == nil ? shadowScene : nil
            }
            // 1b. The same around the drawn figure. It lasts until the scene or the figure in view changes.
            closeUpdate = prepareCloseShadow(shadowScene, setup: setup, packet: packet, encoder: encoder, commandBuffer: cmdBuf,
                                             forRender: isShotPreview, drawing: drawing)

            // 1c. What the strongest lamps see, only in the light of the project itself.
            let castLamps = stageFrame == nil && isLit && effectiveRasterMode == .sceneLit && !packet.environment.studioPreviewOverride
                ? lampShadows.prepare(packet, forRender: isShotPreview, frame: setup.frame, encoder: encoder, commandBuffer: cmdBuf, table: drawing) : nil

            // 2. Main Linear HDR Scene Pass
            volumeRest.start()
            volumeAverage.pictureChanged(at: CACurrentMediaTime())
            // While the stage pauses after a loss, smoke must not go on with an average of its own.
            let stagePauses = stageFrame != nil && stageRefiner?.average.mayAverage(at: CACurrentMediaTime()) == false
            restsVolumes = !isReduced && averagedPicture == nil && !stagePauses && volumeAverage.mayAverage(at: CACurrentMediaTime())
            let canMirror = isLit && !xRay && paintStroke == nil && packet.volumes.isEmpty
            if canMirror, screenMirror == nil {
                screenMirror = ScreenMirror(catalog: encoder.pipelines, cache: encoder.cache)
            }
            let mirror = canMirror ? screenMirror : nil
            if !canMirror { screenMirror?.forget() }
            func drawScene(_ reflection: ScreenMirror.Frame?) -> SceneRenderEncoder.PassMetrics {
                encoder.encodeScenePass(
                    commandBuffer: cmdBuf,
                    packet: packet,
                    frameUniforms: setup.frame,
                    lights: setup.lights,
                    colorTarget: sceneColor,
                    depthTarget: sceneDepth,
                    shadowMap: setup.hasShadowLight ? shadowMapTexture : nil,
                    shadingMode: effectiveRasterMode,
                    xRay: xRay,
                    forRender: isShotPreview,
                    includeSelectionTint: !isShotPreview && overlayContext.options.showOutlines,
                    backdrop: isShotPreview ? nil : overlayContext.backdrop,
                    stage: stageFrame,
                    preparesSkyLight: preparesSkyLight,
                    viewportTable: drawing,
                    showsVolumes: volumesAreReady(packet, device: dev, traced: false),
                    volumePicture: averagedPicture,
                    volumeRest: restsVolumes ? volumeRest : nil,
                    closeShadow: closeShadow,
                    quickVolumes: isReduced && moves,
                    ordersGlassLater: true,
                    reflections: reflection,
                    clearMirrors: mirror != nil,
                    turns: moves,
                    flat: mirror == nil ? nil : flatMirror,
                    lampShadows: castLamps, turn: refiner?.turn ?? 0
                )
            }
            let remembered = mirror?.frame(camera: packet.cameraPositionWorld, picture: refiner?.count ?? 0, moves: moves)
            metrics = drawScene(remembered)
            if let mirror {
                if metrics.foundShine {
                    mirror.remember(color: sceneColor, depth: sceneDepth, frame: setup.frame, packet: packet, commandBuffer: cmdBuf)
                    // A new scene has no previous frame. Draw the first reflection
                    // immediately, without waiting for another camera movement.
                    if remembered == nil, let first = mirror.frame(camera: packet.cameraPositionWorld, picture: 0) {
                        metrics = drawScene(first)
                    }
                } else {
                    mirror.forget()
                }
                if metrics.awaitsShine {
                    ShineMap.whenRead { [weak self] in self?.invalidateRenderMode(); self?.requestRedraw() }
                }
            }
            // 2.4 Sunbeams in the haze, under corners and glow like the haze itself
            if diagnosticMode == .none, effectiveRasterMode == .sceneLit, stageFrame == nil, !xRay, setup.hasShadowLight {
                encoder.encodeSunShafts(commandBuffer: cmdBuf, packet: packet, frame: setup.frame, lights: setup.lights, shadowMap: shadowMapTexture,
                                        color: sceneColor, depth: sceneDepth)
            }
            var drawnParts: (any MTLTexture)?
            if diagnosticMode == .none, effectiveRasterMode == .sceneLit || effectiveRasterMode == .materialPreview {
                do { drawnParts = try prepareInk() } catch { encoder.cache.recordFailure("Ink lines cannot be drawn: \(error.localizedDescription)") }
            }
            // 2.5 Optional V1.8 Real-Time Post-Processing (SSAO, HDR Bloom, Vignette)
            let pp = stageFrame?.effects(over: packet.environment.postProcess) ?? packet.environment.postProcess
            if diagnosticMode == .none &&
               (effectiveRasterMode == .sceneLit || effectiveRasterMode == .materialPreview) &&
               (pp.ssaoEnabled || pp.bloomEnabled || pp.vignetteIntensity > 1e-4),
               small != nil || ensurePostProcessTargets(width: drawableW, height: drawableH),
               let pA = small?.postA ?? postHDRTextureA, let pB = small?.postB ?? postHDRTextureB,
               let bA = small?.bloomA ?? postBloomHalfA, let bB = small?.bloomB ?? postBloomHalfB {
                resolvedLinearSource = encoder.encodeHDRPostProcess(
                    commandBuffer: cmdBuf,
                    linearSource: sceneColor,
                    depthSource: sceneDepth,
                    postTargetA: pA,
                    postTargetB: pB,
                    bloomHalfA: bA,
                    bloomHalfB: bB,
                    packet: packet,
                    effects: pp,
                    turn: refiner?.turn ?? 0,
                    scale: Float(lastSceneScale),
                    fewerSamples: fewerSamples,
                    drawnParts: drawnParts,
                    lighting: SoftShadeScene(frame: setup.frame, lights: setup.lights, shadowMap: setup.hasShadowLight ? shadowMapTexture : nil,
                                             sky: stageFrame?.panorama, preparesSkyLight: preparesSkyLight)
                )
            }
            if let refiner {
                resolvedLinearSource = refiner.add(resolvedLinearSource, commandBuffer: cmdBuf, exposureStops: packet.environment.exposureStops)
                let run = refiner.average.run, simulated = simulatedFrameFailure
                cmdBuf.addCompletedHandler { [weak self] buffer in
                    guard buffer.status != .completed || simulated?(buffer) == true else { return }
                    Task { @MainActor [weak self] in 
                        guard let self, let refiner = self.stageRefiner else { return }
                        self.lostFrame(of: run, in: refiner.average) { refiner.reset() }
                    }
                }
            }
        }

        if let small {
            guard small.enlarge(resolvedLinearSource, commandBuffer: cmdBuf, color: hdrTex, depth: depthTex) else {
                // Its bands are never committed, but the pass was counted.
                if traced != nil { pathTraceViewportState.resetAccumulation() }
                Self.signposter.endInterval("ViewportFrame", state)
                return
            }
            resolvedLinearSource = hdrTex
        }

        if diagnosticMode == .none, traced != nil || effectiveRasterMode == .sceneLit || effectiveRasterMode == .materialPreview {
            do {
                if traced != nil { _ = try prepareInk() }
                resolvedLinearSource = try inkRenderer.draw(over: resolvedLinearSource, part: inkPart, packet: packet, encoder: encoder,
                                                            commandBuffer: cmdBuf, forRender: isShotPreview)
            } catch { encoder.cache.recordFailure("Ink lines cannot be drawn: \(error.localizedDescription)") }
        }

        // 3. Final Exposure + ACES Tone Map + sRGB Resolve -> MTKView Drawable (BGRA8Unorm) (+ optional FXAA)
        let useFXAA = traced == nil &&
            isLit &&
            (packet.environment.postProcess.fxaaEnabled || (refiner?.count ?? 0) < 6) &&
            drawable.texture.usage.contains(.shaderWrite) &&
            ensurePostProcessTargets(width: drawableW, height: drawableH)
        if useFXAA, let preFXAA = postPreFXAATexture {
            encoder.encodeResolvePass(
                commandBuffer: cmdBuf,
                linearSource: resolvedLinearSource,
                outputTarget: preFXAA,
                exposureStops: packet.environment.exposureStops,
                transparentBackground: false,
                applyToneMap: true,
                encodeSRGB: true,
                toneMapper: packet.environment.postProcess.toneMapper,
                anamorphicGlare: packet.environment.postProcess.anamorphicGlare,
                chromaticAberration: packet.environment.postProcess.chromaticAberration,
                colorLook: packet.environment.postProcess.colorLook,
                filmGrain: packet.environment.postProcess.filmGrain
            )
            encoder.encodeFXAAPass(
                commandBuffer: cmdBuf,
                srgbIn: preFXAA,
                srgbOut: drawable.texture
            )
        } else {
            encoder.encodeResolvePass(
                commandBuffer: cmdBuf,
                linearSource: resolvedLinearSource,
                outputTarget: drawable.texture,
                exposureStops: packet.environment.exposureStops,
                transparentBackground: false,
                applyToneMap: diagnosticMode == .none,
                encodeSRGB: true,
                toneMapper: packet.environment.postProcess.toneMapper,
                anamorphicGlare: (diagnosticMode == .none) ? packet.environment.postProcess.anamorphicGlare : 0.0,
                chromaticAberration: (diagnosticMode == .none) ? packet.environment.postProcess.chromaticAberration : 0.0,
                colorLook: (diagnosticMode == .none) ? packet.environment.postProcess.colorLook : .neutral,
                filmGrain: (diagnosticMode == .none) ? packet.environment.postProcess.filmGrain : 0.0
            )
        }

        if !usePathTracing, diagnosticMode == .none {
            drawCameraBlur(commandBuffer: cmdBuf, packet: packet, color: drawable.texture, depth: depthTex)
        }

        // 4. Independent Editor Overlays Pass (never drawn in OffscreenRenderer!)
        drawReferences(commandBuffer: cmdBuf, packet: packet, color: drawable.texture, depth: depthTex, xRay: xRay)
        if stageFrame != nil {
            let rim = selectionRim.flatMap { $0.cache === encoder.cache ? $0 : nil } ?? SelectionRim(cache: encoder.cache)
            selectionRim = rim
            rim.encode(packet, editing: overlayContext.selection.mode == .edit, commandBuffer: cmdBuf, color: drawable.texture,
                       width: 2 * Float(viewportMetrics.backingScaleY))
        }
        if !isShotPreview {
            // Lines stay where they are while the picture below them is refined.
            if refiner != nil { (setup.frame.viewportParams.z, setup.frame.viewportParams.w) = (0, 0) }
            encoder.encodeOverlaysPass(
                commandBuffer: cmdBuf,
                packet: packet,
                frameUniforms: setup.frame,
                colorTarget: drawable.texture,
                depthTarget: depthTex,
                overlayContext: overlayContext,
                xRay: xRay,
                pixelsPerPoint: Float(viewportMetrics.backingScaleY),
                viewportTable: drawing,
                stage: stageFrame,
                beforeHandles: physicsPass(packet: packet, color: drawable.texture)
            )
        }

        let after = encoder.cache.uploadCounters
        guard after.uploadFailures == before.uploadFailures else {
            // The unsent command buffer may contain consumed paint updates, or a part of an averaged picture.
            paintMaps = nil
            volumeRest.reset()
            stageRefiner?.reset()
            if traced != nil { pathTraceViewportState.resetAccumulation() }
            Self.signposter.endInterval("ViewportFrame", state)
            return
        }
        let submission = SubmittedFrame(
            documentID: packet.documentID, revision: packet.documentRevision, packetIdentity: packet.packetIdentity,
            quality: packet.quality, tick: packet.evaluatedTick,
            token: PickContextToken(packet: packet, viewport: viewportMetrics), packet: packet, serial: renderedFrameCount &+ 1,
            inputSerial: inputSerial, inputTime: inputTime, drawTime: drawTime, renderGeneration: renderGeneration,
            meshUploadBytes: after.meshUploadBytes &- before.meshUploadBytes,
            meshBlitBytes: after.meshBlitBytes &- before.meshBlitBytes,
            textureUploadBytes: after.textureUploadBytes &- before.textureUploadBytes,
            instanceUploadBytes: after.instanceUploadBytes &- before.instanceUploadBytes,
            overlayUploadBytes: after.overlayUploadBytes &- before.overlayUploadBytes
        )
        let accumulation = pass?.accumulation
        drawable.addPresentedHandler { [weak self] presentedDrawable in
            let timestamp = presentedDrawable.presentedTime
            // A lost frame is let go without being shown, and must not count as the picture that clicks refer to.
            if timestamp == 0, accumulation?.isLost == true { return }
            Task { @MainActor [weak self] in self?.presented(submission, at: timestamp) }
        }
        if let shadowUpdate {
            drawnShadow = shadowUpdate
            shadowsDrawnAt = drawTime
        }
        if let kept = stageFrame == nil ? ownShadows : stageShadows, kept.isBehind { drawShadowsLater() }
        if let closeUpdate { drawnCloseShadow = closeUpdate }
        // Uploads and a new shadow map say nothing about the next frame of the same move.
        // The bands of a traced frame have command buffers of their own, so its pass adds up the time.
        // A scene that plays draws its shadows for every frame, so there they count.
        let lampFrame = lampShadows.isBusy ? lampShadows.frame : nil
        if pass == nil, moves ? shadowUpdate == nil && !lampShadows.drewPictures : lampFrame != nil {
            let motionStep = moves ? motionStep : nil
            cmdBuf.addCompletedHandler { [motionTimes] buffer in
                guard buffer.status == .completed else { return }
                motionTimes.add(milliseconds: (buffer.gpuEndTime - buffer.gpuStartTime) * 1000, step: motionStep, lamps: lampFrame)
            }
        }
        committed = true
        refineVolumes(after: cmdBuf, shown: restsVolumes && !packet.volumes.isEmpty)
        if let pass {
            // A lost frame may show anything, so a traced one goes to the screen after its work is known to be good.
            let view = TracedView(packet: packet.packetIdentity, generation: renderGeneration, width: sceneW, height: sceneH)
            let share = lastSceneScale * lastSceneScale
            nonisolated(unsafe) let drawable = drawable
            pass.track(frame: cmdBuf) { [weak self, motionTimes] outcome in
                if outcome.isGood { drawable.present() }
                if outcome.isGood, moves {
                    motionTimes.add(milliseconds: outcome.duration * 1000 / (looks ? share : 1), step: motionStep)
                }
                Task { @MainActor [weak self] in
                    if outcome.isGood { self?.traceLook.record(seconds: outcome.duration / share) }
                    self?.finished(pass, outcome, showing: view)
                }
            }
        } else {
            shownTrace = nil
            cmdBuf.present(drawable)
        }
        bands.send(cmdBuf, to: frameOrder)

        let frameMs = (CFAbsoluteTimeGetCurrent() - frameStart) * 1000.0
        lastFrameDurationMs = frameMs
        renderedFrameCount += 1
        needsRedrawFlag = false
        resourceCache?.recordFrameMetrics(
            drawCalls: metrics.drawCalls,
            triangleCount: metrics.triangleCount,
            milliseconds: frameMs
        )

        if let refiner, !refiner.isFinished {
            Task { @MainActor [weak self] in self?.requestRedraw() }
        }

        if isReduced || hasFewerLamps || lampFrame != nil { sharpenAtRest() }

        // Continue progressive viewport accumulation while refining below target SPP
        if small == nil, let traced, traced.sampleCount < max(1, maxViewportPathTraceSamples) {
            Task { @MainActor [weak self] in
                guard let self, self.shadingMode == .pathTraced else { return }
                self.requestRedraw()
            }
        }

        Self.signposter.endInterval("ViewportFrame", state)
    }

    /// The smaller pictures for the size the last frames asked for.
    private func smallTargets(width: Int, height: Int, scale: Double, cache: GPUResourceCache) -> MotionTargets? {
        let w = max(1, Int((Double(width) * scale).rounded())), h = max(1, Int((Double(height) * scale).rounded()))
        if let kept = motionTargets, kept.cache === cache, kept.width == w, kept.height == h { return kept }
        let old = motionTargets.flatMap { $0.cache === cache ? $0 : nil }
        motionTargets = nil
        motionTargets = MotionTargets(width: w, height: h, cache: cache, reusing: old)
        return motionTargets
    }

    /// Draws the view once more in full as soon as it stands still. One wait serves a whole move.
    private func sharpenAtRest() {
        guard !awaitsRest else { return }
        awaitsRest = true
        Task { @MainActor [weak self] in
            while let left = self.map({ max($0.motion.untilRest(at: CACurrentMediaTime()), $0.lampShadows.untilRest(at: CACurrentMediaTime()), $0.traceLook.untilRest(at: CACurrentMediaTime())) }), left > 0 {
                try? await Task.sleep(for: .seconds(left + 0.002))
            }
            self?.awaitsRest = false
            self?.requestRedraw()
        }
    }

    /// Shows the camera's depth of field while editing. Path-traced frames already have it.
    private func drawCameraBlur(commandBuffer: any MTLCommandBuffer, packet: RenderPacket,
                                color: any MTLTexture, depth: any MTLTexture) {
        guard !isShotPreview, overlayContext.showsCameraBlur, let cache = resourceCache,
              let lens = CameraBlurRenderer.Lens(packet.activeCamera, width: color.width, height: color.height) else {
            cameraBlur = nil
            return
        }
        let renderer = cameraBlur.flatMap { $0.cache === cache ? $0 : nil } ?? CameraBlurRenderer(cache: cache)
        cameraBlur = renderer
        renderer.encode(lens, commandBuffer: commandBuffer, color: color, depth: depth)
    }

    public func showsStage(for packet: RenderPacket) -> Bool { shownStage(for: packet, shading: shadingMode) != nil }

    /// True when a still view has nothing left to refine.
    public var isSettled: Bool { stageRefiner?.isFinished ?? false }

    /// Refines what stands still. Playback, painting and navigation bring a new packet or stroke each time and start over.
    private func refiner(for packet: RenderPacket, shading: ShadingMode, width: Int, height: Int, cache: GPUResourceCache, inOwnLight: Bool) -> StageRefiner? {
        let stage = shownStage(for: packet, shading: shading)
        guard paintStroke == nil, stage != nil || inOwnLight && Self.refinesInOwnLight(packet) else { stageRefiner?.reset(); return nil }
        let refiner = stageRefiner.flatMap { $0.cache === cache ? $0 : nil } ?? StageRefiner(cache: cache)
        stageRefiner = refiner
        refiner.begin(.init(packet: packet.packetIdentity, stage: stage, generation: renderGeneration, width: width, height: height))
        return refiner.average.mayAverage(at: CACurrentMediaTime()) ? refiner : nil
    }

    /// Smoke has an average of its own outside the stage, with pauses that leave the graphics chip free for playback.
    private static func refinesInOwnLight(_ packet: RenderPacket) -> Bool { packet.volumes.isEmpty && !packet.instances.isEmpty }

    /// Whether a still view of this scene gets better with time, until `isSettled`.
    public func refines(_ packet: RenderPacket) -> Bool {
        showsStage(for: packet) || diagnosticMode == .none && (shadingMode == .sceneLit || shadingMode == .materialPreview) && Self.refinesInOwnLight(packet)
    }

    var refinedPicture: (any MTLTexture)? { stageRefiner?.sum }
    /// Tests report finished viewport frames as lost here.
    var simulatedFrameFailure: (@Sendable (any MTLCommandBuffer) -> Bool)?

    /// A frame that was added to an average did not complete. Shows a new single frame at once and refines again after a pause.
    private func lostFrame(of run: AverageGuard.Run, in average: AverageGuard, reset: () -> Void) {
        guard let loss = average.lost(run, at: CACurrentMediaTime()) else { return }
        reset()
        requestRedraw()
        guard case .averageAgain(let pause) = loss else {
            Self.log.error("The view is not refined any more, because too many frames were lost")
            return
        }
        Self.log.warning("A refined frame was lost. Refining starts over in \(pause) s")
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(pause))
            self?.requestRedraw()
        }
    }

    /// The stage never enters a shot, a diagnostic picture, or a view other than Material.
    func shownStage(for packet: RenderPacket, shading: ShadingMode) -> ViewStage? {
        guard !isShotPreview, shading == .materialPreview, diagnosticMode == .none, !xRayEnabled, ViewStage.suits(packet), var stage else { return nil }
        stage.sky = ViewStage.sky(of: packet.environment)
        return stage
    }

    /// A shot shows what the camera records, so it has none.
    var visibleReferences: [ReferenceOverlay] { isShotPreview ? [] : overlayContext.references }

    private func drawReferences(commandBuffer: any MTLCommandBuffer, packet: RenderPacket,
                                color: any MTLTexture, depth: any MTLTexture, xRay: Bool) {
        let references = visibleReferences
        guard !references.isEmpty, let cache = resourceCache else {
            referenceRenderer = nil
            return
        }
        if referenceRenderer?.cache !== cache { referenceRenderer = ReferencePictureRenderer(cache: cache) }
        referenceRenderer?.onReady = { [weak self] in self?.requestRedraw() }
        referenceRenderer?.encode(references, camera: packet.activeCamera, commandBuffer: commandBuffer,
                                  color: color, depth: depth, xRay: xRay)
    }

    var visiblePhysics: PhysicsOverlayState? { isShotPreview || !overlayContext.options.showPhysics ? nil : overlayContext.physics }

    /// Physics covers the outline of the selection, which often runs along the same edges, and stays under the handles.
    private func physicsPass(packet: RenderPacket, color: any MTLTexture) -> ((any MTLRenderCommandEncoder) -> Void)? {
        guard let physics = visiblePhysics, let cache = resourceCache else {
            physicsRenderer?.releaseShapes()
            return nil
        }
        let renderer = physicsRenderer.flatMap { $0.cache === cache ? $0 : nil } ?? PhysicsOverlayRenderer(cache: cache)
        physicsRenderer = renderer
        let size = SIMD2(Float(color.width), Float(color.height)), points = Float(viewportMetrics.backingScaleY)
        let halo = PhysicsOverlayStyle(backdrop: overlayContext.backdrop).halo
        return { renderer.encode(physics, camera: packet.activeCamera, in: $0, size: size, pixelsPerPoint: points, halo: halo) }
    }

    // MARK: - Picking API (Hybrid GPU ID Buffer + CPU BVH / Stale Rejection)

    public func pickObjectID(at point: SIMD2<Double>, expectedContext: PickContextToken?) -> PickOutcome<ObjectID> {
        switch visibleObjectSelection(at: point, expectedContext: expectedContext) {
        case .hit(let hit): return .hit(hit.objectID)
        case .empty: return .empty
        case .stale: return .stale
        }
    }

    public func visibleObjectSelection(at point: SIMD2<Double>, expectedContext: PickContextToken?) -> PickOutcome<VisibleObjectSelection> {
        guard isDeviceAvailable else {
            switch pickObject(at: point, expectedContext: expectedContext, useGPUIDPass: false) {
            case .hit(let hit): return .hit(.init(objectID: hit.objectID, pickID: hit.pickID, stableID: hit.stableID))
            case .empty: return .empty
            case .stale: return .stale
            }
        }
        let state = Self.signposter.beginInterval("PickObjectID", id: Self.signposter.makeSignpostID())
        let start = CACurrentMediaTime()
        defer {
            lastPickDurationMs = (CACurrentMediaTime() - start) * 1000
            Self.signposter.endInterval("PickObjectID", state)
        }
        guard let (packet, token) = selectable(),
              expectedContext == nil || expectedContext == token else { return .stale }
        guard viewportMetrics.toDrawablePixel(point) != nil else { return .empty }
        let snapshot = GPUResourceCache.withViewport(packet.documentID) {
            ensureGPUPickSnapshot(packet: packet, token: token, point: point)
        }
        guard let snapshot else { return .stale }
        return PickService.visibleObjectSelection(at: point, viewport: viewportMetrics, packet: packet, buffer: snapshot)
    }

    public func pickObject(
        at viewPoint: SIMD2<Double>,
        expectedContext: PickContextToken? = nil,
        useGPUIDPass: Bool = true
    ) -> PickOutcome<ObjectPickHit> {
        let signpostID = Self.signposter.makeSignpostID()
        let state = Self.signposter.beginInterval("PickObject", id: signpostID)
        let start = CFAbsoluteTimeGetCurrent()
        defer {
            lastPickDurationMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            Self.signposter.endInterval("PickObject", state)
        }

        guard let (packet, currentToken) = selectable() else { return .stale }
        if let expected = expectedContext, expected != currentToken {
            return .stale
        }

        var gpuSnapshot: GPUPickBufferSnapshot? = nil
        if useGPUIDPass && isDeviceAvailable {
            gpuSnapshot = GPUResourceCache.withViewport(packet.documentID) {
                ensureGPUPickSnapshot(packet: packet, token: currentToken, point: viewPoint)
            }
            // A failed pass cannot distinguish a discarded pixel or occluded object.
            // Explicit CPU queries and no-device picking remain available independently.
            guard gpuSnapshot != nil else { return .stale }
        }

        return PickService.pickObject(
            at: viewPoint,
            viewport: viewportMetrics,
            packet: packet,
            gpuPickBuffer: gpuSnapshot,
            expectedContext: expectedContext
        )
    }

    public func pickComponent(
        at viewPoint: SIMD2<Double>,
        activeObjectID: ObjectID,
        domain: ComponentDomain,
        xRay: Bool? = nil,
        hitRadiusPoints: Double = PickService.defaultHitRadiusPoints,
        expectedContext: PickContextToken? = nil
    ) -> PickOutcome<ComponentPickHit> {
        let signpostID = Self.signposter.makeSignpostID()
        let state = Self.signposter.beginInterval("PickComponent", id: signpostID)
        let start = CFAbsoluteTimeGetCurrent()
        defer {
            lastPickDurationMs = (CFAbsoluteTimeGetCurrent() - start) * 1000.0
            Self.signposter.endInterval("PickComponent", state)
        }

        guard let packet = selectable()?.packet else { return .stale }
        return PickService.pickComponent(
            at: viewPoint,
            viewport: viewportMetrics,
            packet: packet,
            activeObjectID: activeObjectID,
            domain: domain,
            xRay: xRay ?? xRayEnabled,
            hitRadiusPoints: hitRadiusPoints,
            expectedContext: expectedContext
        )
    }

    public func boxSelectObjects(
        rect: CGRect,
        region: ScreenRegion? = nil,
        expectedContext: PickContextToken? = nil,
        useGPUIDPass: Bool = true
    ) -> PickOutcome<[ObjectID]> {
        guard let (packet, currentToken) = selectable() else { return .stale }
        if let expected = expectedContext, expected != currentToken {
            return .stale
        }
        var gpuSnapshot: GPUPickBufferSnapshot? = nil
        if useGPUIDPass && isDeviceAvailable {
            gpuSnapshot = GPUResourceCache.withViewport(packet.documentID) {
                ensureGPUPickSnapshot(packet: packet, token: currentToken)
            }
            guard gpuSnapshot != nil else { return .stale }
        }
        return PickService.boxSelectObjects(
            rect: rect,
            region: region,
            viewport: viewportMetrics,
            packet: packet,
            gpuPickBuffer: gpuSnapshot,
            expectedContext: expectedContext
        )
    }

    public func boxSelectComponents(
        rect: CGRect,
        region: ScreenRegion? = nil,
        activeObjectID: ObjectID,
        domain: ComponentDomain,
        xRay: Bool? = nil,
        expectedContext: PickContextToken? = nil
    ) -> PickOutcome<[UInt64]> {
        guard let packet = selectable()?.packet else { return .stale }
        return PickService.boxSelectComponents(
            rect: rect,
            region: region,
            viewport: viewportMetrics,
            packet: packet,
            activeObjectID: activeObjectID,
            domain: domain,
            xRay: xRay ?? xRayEnabled,
            expectedContext: expectedContext
        )
    }

    // MARK: - Full-Quality Camera Preview Capture (for T16 Preview vs Final Verification)

    /// Captures the viewport's full-quality BGRA8 resolve output without overlays (converted to RGBA8)
    /// for pixel-level parity comparison against `OffscreenRenderer` (`REND-02` / `T16`).
    public func renderCameraPreviewRGBA8(
        packet: RenderPacket,
        width: Int,
        height: Int,
        transparentBackground: Bool = false
    ) throws -> [UInt8] {
        finishGettingReady()
        guard isDeviceAvailable,
              let queue = commandQueue,
              let encoder = sceneEncoder else {
            throw PolyMetalError.noMetalDevice
        }
        let uploadsBeforeCamera = encoder.cache.uploadFailureCount
        guard (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw PolyMetalError.invalidDimensions(width: width, height: height)
        }

        let hdrDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        hdrDesc.usage = [.renderTarget, .shaderRead]
        hdrDesc.storageMode = .private
        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDesc.usage = packet.volumes.isEmpty ? [.renderTarget] : [.renderTarget, .shaderRead]
        depthDesc.storageMode = .private
        let bgraDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        bgraDesc.usage = [.renderTarget, .shaderRead]
        bgraDesc.storageMode = .shared

        guard let hdrTex = resourceCache?.makeResidentTexture(hdrDesc),
              let dTex = resourceCache?.makeResidentTexture(depthDesc),
              let bgraTex = resourceCache?.makeResidentTexture(bgraDesc),
              let cmdBuf = queue.makeCommandBuffer() else {
            throw PolyMetalError.textureAllocationFailed(width: width, height: height)
        }

        let setup = encoder.buildLightingAndFrame(
            packet: packet,
            width: width,
            height: height,
            shadingMode: .sceneLit,
            diagnosticMode: .none,
            transparentBackground: transparentBackground,
            xRay: false,
            jitterPixels: .zero,
            forRender: true
        )

        if setup.hasShadowLight, let shadowTex = ensureShadowMap(setup.frame) {
            drawnShadow = nil
            encoder.encodeShadowPass(commandBuffer: cmdBuf, packet: packet, frameUniforms: setup.frame, shadowMap: shadowTex, forRender: true)
        }
        encoder.encodeScenePass(
            commandBuffer: cmdBuf,
            packet: packet,
            frameUniforms: setup.frame,
            lights: setup.lights,
            colorTarget: hdrTex,
            depthTarget: dTex,
            shadowMap: setup.hasShadowLight ? shadowMapTexture : nil,
            shadingMode: .sceneLit,
            xRay: false,
            forRender: true,
            includeSelectionTint: false,
            lampShadows: packet.environment.studioPreviewOverride ? nil
                : lampShadows.prepare(packet, forRender: true, frame: setup.frame, encoder: encoder, commandBuffer: cmdBuf, table: nil)
        )
        encoder.encodeResolvePass(
            commandBuffer: cmdBuf,
            linearSource: hdrTex,
            outputTarget: bgraTex,
            exposureStops: packet.environment.exposureStops,
            transparentBackground: setup.frame.backgroundColor.w > 0.5,
            applyToneMap: true,
            encodeSRGB: true,
            toneMapper: packet.environment.postProcess.toneMapper,
            anamorphicGlare: packet.environment.postProcess.anamorphicGlare,
            chromaticAberration: packet.environment.postProcess.chromaticAberration,
            colorLook: packet.environment.postProcess.colorLook,
            filmGrain: packet.environment.postProcess.filmGrain
        )

        guard encoder.cache.uploadFailureCount == uploadsBeforeCamera else {
            throw PolyMetalError.commandExecutionFailed(encoder.cache.stats().lastUploadError ?? "GPU upload failed")
        }
        cmdBuf.commit()
        cmdBuf.waitUntilCompleted()
        if cmdBuf.status != .completed {
            throw PolyMetalError.commandExecutionFailed(cmdBuf.error?.localizedDescription ?? "Viewport preview capture failed")
        }

        var bgra = [UInt8](repeating: 0, count: width * height * 4)
        bgra.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                bgraTex.getBytes(base, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
            }
        }
        // Swizzle BGRA -> RGBA for direct comparison against OffscreenRenderer RGBA8 output
        var rgba = [UInt8](repeating: 0, count: width * height * 4)
        for i in stride(from: 0, to: bgra.count, by: 4) {
            rgba[i] = bgra[i + 2]
            rgba[i + 1] = bgra[i + 1]
            rgba[i + 2] = bgra[i]
            rgba[i + 3] = bgra[i + 3]
        }
        return rgba
    }

    // MARK: - Internal Target Management

    private func updateViewportMetrics(from view: MTKView, overrideDrawableSize: CGSize? = nil) {
        let bounds = view.bounds.size
        let dSize = overrideDrawableSize ?? view.drawableSize
        let bw = max(Double(bounds.width), 1.0)
        let bh = max(Double(bounds.height), 1.0)
        let dw = max(Int(dSize.width.rounded()), 1)
        let dh = max(Int(dSize.height.rounded()), 1)
        let origin: ViewportOriginConvention = view.isFlipped ? .topLeft : .bottomLeft
        let number = view.window?.screen?.deviceDescription[NSDeviceDescriptionKey("NSScreenNumber")] as? NSNumber
        var metrics = ViewportMetrics(
            boundsWidth: bw,
            boundsHeight: bh,
            drawableWidth: dw,
            drawableHeight: dh,
            origin: origin,
            surfaceID: viewportMetrics.surfaceID
        )
        if metrics != viewportMetrics || number != displayNumber {
            metrics.surfaceID = UUID()
            displayNumber = number
            viewportMetrics = metrics
            invalidateRenderMode()
        }
    }

    private func ensureRenderTargets(width: Int, height: Int) -> Bool {
        if cachedTargetWidth == width && cachedTargetHeight == height &&
           hdrColorTexture != nil && depthTexture != nil {
            return true
        }
        // Drop obsolete attachments before charging replacements. Commands already
        // in flight retain their own textures and therefore keep their leases.
        releaseRenderTargets()
        let hdrDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        hdrDesc.usage = [.renderTarget, .shaderRead]
        hdrDesc.storageMode = .private

        let depthDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: width, height: height, mipmapped: false)
        depthDesc.usage = [.renderTarget, .shaderRead]
        depthDesc.storageMode = .private

        guard let hdr = resourceCache?.makeResidentTexture(hdrDesc),
              let depth = resourceCache?.makeResidentTexture(depthDesc) else {
            return false
        }
        hdr.label = "MacPoly.Viewport.HDR"
        depth.label = "MacPoly.Viewport.Depth"

        hdrColorTexture = hdr
        depthTexture = depth
        cachedTargetWidth = width
        cachedTargetHeight = height
        return true
    }

    private func ensurePostProcessTargets(width: Int, height: Int) -> Bool {
        if let a = postHDRTextureA, a.width == width, a.height == height,
           postHDRTextureB != nil, postBloomHalfA != nil, postBloomHalfB != nil, postPreFXAATexture != nil {
            return true
        }
        let fullDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: width, height: height, mipmapped: false)
        fullDesc.usage = [.shaderRead, .shaderWrite]
        fullDesc.storageMode = .private

        let glow = SceneGlow.viewSize(width: width, height: height)
        let halfDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba16Float, width: glow.width, height: glow.height, mipmapped: false)
        halfDesc.usage = [.shaderRead, .shaderWrite]
        halfDesc.storageMode = .private

        let preFXAADesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false)
        preFXAADesc.usage = [.renderTarget, .shaderRead]
        preFXAADesc.storageMode = .private

        guard let pA = resourceCache?.makeResidentTexture(fullDesc),
              let pB = resourceCache?.makeResidentTexture(fullDesc),
              let bA = resourceCache?.makeResidentTexture(halfDesc),
              let bB = resourceCache?.makeResidentTexture(halfDesc),
              let fx = resourceCache?.makeResidentTexture(preFXAADesc) else {
            return false
        }
        pA.label = "MacPoly.Viewport.PostA"
        pB.label = "MacPoly.Viewport.PostB"
        bA.label = "MacPoly.Viewport.BloomA"
        bB.label = "MacPoly.Viewport.BloomB"
        fx.label = "MacPoly.Viewport.PreFXAA"
        postHDRTextureA = pA
        postHDRTextureB = pB
        postBloomHalfA = bA
        postBloomHalfB = bB
        postPreFXAATexture = fx
        return true
    }

    private struct ShadowScene: Equatable {
        let scene: UInt64
        let forRender: Bool
        /// The stage's key light, or nil for the project's own.
        let light: SIMD3<Float>?
        let windows: [SIMD4<Float>]

        /// The layers to draw again. 0 is the whole scene.
        func outdated(since old: ShadowScene?) -> [Int] {
            guard let old, old.scene == scene, old.forRender == forRender, old.light == light else { return Array(0...windows.count) }
            return windows.indices.filter { $0 >= old.windows.count || old.windows[$0] != windows[$0] }.map { $0 + 1 }
        }
    }

    /// What the shadow pictures of this scene depend on, so that a new color or a brighter lamp does not draw them again.
    private func shadowCasterSignature(packet: RenderPacket, forRender: Bool) -> UInt64 {
        if let key = cachedShadowSigKey, key.0 == packet.sceneIdentity, key.1 == forRender { return cachedShadowSigValue }
        cachedShadowSigKey = (packet.sceneIdentity, forRender)
        cachedShadowSigValue = Self.shadowCasters(packet, forRender: forRender)
        return cachedShadowSigValue
    }

    /// Only for scenes in which everything visible is solid. Glass, cutouts and see-through surfaces shade by color, metal, pictures and
    /// painted transparency, and smoke by its content. Such a scene counts as new after every change.
    nonisolated static func shadowCasters(_ packet: RenderPacket, forRender: Bool) -> UInt64 {
        var h = Hasher()
        func changesEveryTime() -> UInt64 {
            var h = Hasher()
            h.combine(packet.sceneIdentity)
            return UInt64(bitPattern: Int64(h.finalize()))
        }
        /// False when something here is not plainly solid.
        func add(_ instance: RenderInstance) -> Bool {
            h.combine(instance.contentKey)
            let m = instance.worldMatrix
            for column in [m.columns.0, m.columns.1, m.columns.2, m.columns.3] { h.combine(column) }
            for slot in instance.materialSlots {
                guard let id = slot, let material = packet.materials[id] else { h.combine(0); continue }
                guard case .opaque = material.alphaMode, material.transmissionFactor <= 0, material.shaderGraph == nil else { return false }
                h.combine(material.doubleSided)
            }
            return true
        }
        guard packet.volumes.isEmpty, !packet.awaitsParticles else { return changesEveryTime() }
        // The light's own space is fitted around the whole scene.
        h.combine(packet.sceneBounds.min)
        h.combine(packet.sceneBounds.max)
        for instance in packet.instances where forRender ? instance.renderVisible : instance.viewportVisible {
            guard add(instance) else { return changesEveryTime() }
        }
        for batch in packet.instanceBatches where forRender ? batch.prototype.renderVisible : batch.prototype.viewportVisible {
            guard add(batch.prototype) else { return changesEveryTime() }
            h.combine(batch.placements.count)
            h.combine(batch.generation)
        }
        // The first lit sun throws the shadow, as in `buildLightingAndFrame`.
        let suns = packet.lights.filter { light in
            guard case .directional = light.kind else { return false }
            return light.intensity > 0 && light.castsShadows && (forRender ? light.renderVisible : light.viewportVisible)
        }
        for sun in suns { h.combine(sun.worldDirection) }
        h.combine(packet.lights.count)
        return UInt64(bitPattern: Int64(h.finalize()))
    }

    /// The sharper shadow pictures that already show this scene in this light.
    private func keptShadows(_ packet: RenderPacket, light: SIMD3<Float>?, at time: Double) -> KeptShadows? {
        guard let drawnShadow, drawnShadow.scene == shadowCasterSignature(packet: packet, forRender: isShotPreview), drawnShadow.forRender == isShotPreview, drawnShadow.light == light else { return nil }
        return KeptShadows(windows: drawnShadow.windows, waits: time - shadowsDrawnAt < KeptShadows.time)
    }

    /// Draws once more when the sharper shadow pictures may follow the view. One wait serves a whole move.
    private func drawShadowsLater() {
        guard !awaitsShadows else { return }
        awaitsShadows = true
        let left = shadowsDrawnAt + KeptShadows.time - CACurrentMediaTime()
        Task { @MainActor [weak self] in
            try? await Task.sleep(for: .seconds(max(left, 0) + 0.002))
            self?.awaitsShadows = false
            self?.requestRedraw()
        }
    }

    private func ensureShadowMap(_ frame: FrameUniforms) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.shadows(frame)
        if let existing = shadowMapTexture, existing.arrayLength >= desc.arrayLength { return existing }
        guard let tex = resourceCache?.makeResidentTexture(desc) else { return nil }
        tex.label = "MacPoly.Viewport.ShadowMap"
        drawnShadow = nil
        shadowMapTexture = tex
        return tex
    }

    private func prepareCloseShadow(_ scene: ShadowScene, setup: (frame: FrameUniforms, lights: [LightUniform], hasShadowLight: Bool),
                                    packet: RenderPacket, encoder: SceneRenderEncoder, commandBuffer: any MTLCommandBuffer,
                                    forRender: Bool, drawing: ViewportDrawTable?) -> ShadowScene? {
        // The sharper pictures of the large map follow the camera. This one does not depend on them.
        let scene = ShadowScene(scene: scene.scene, forRender: scene.forRender, light: scene.light, windows: [])
        guard setup.hasShadowLight, let maps = drawing?.paintMaps ?? encoder.cache.maps(packet),
              let area = CloseShadow.area(packet: packet, maps: maps, light: setup.frame.lightViewProjMatrix, forRender: forRender) else {
            (closeShadow, drawnCloseShadow) = (nil, nil)
            return nil
        }
        if let old = closeShadow, old.area == area, drawnCloseShadow == scene, drawing?.paintMaps == nil { return nil }
        drawnCloseShadow = nil
        guard let texture = closeShadow?.texture ?? makeShadowMap("MacPoly.Viewport.CloseShadow") else { return nil }
        let complete = encoder.encodeCloseShadow(area, commandBuffer: commandBuffer, packet: packet, frameUniforms: setup.frame,
                                                 texture: texture, forRender: forRender, viewportTable: drawing)
        closeShadow = CloseShadow(texture: texture, area: area)
        return complete && drawing?.paintMaps == nil ? scene : nil
    }

    private func makeShadowMap(_ label: String) -> (any MTLTexture)? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .depth32Float,
            width: ShaderConstants.shadowMapSize,
            height: ShaderConstants.shadowMapSize,
            mipmapped: false
        )
        desc.usage = [.renderTarget, .shaderRead]
        desc.storageMode = .private
        guard let tex = resourceCache?.makeResidentTexture(desc) else { return nil }
        tex.label = label
        return tex
    }

    private func ensureGPUPickSnapshot(packet: RenderPacket, token: PickContextToken,
                                       point: SIMD2<Double>? = nil) -> GPUPickBufferSnapshot? {
        if let cached = cachedPickSnapshot, cached.context == token {
            return cached
        }
        guard let queue = commandQueue, let encoder = sceneEncoder else {
            return nil
        }
        let w = viewportMetrics.drawableWidth
        let h = viewportMetrics.drawableHeight
        guard w >= 1, h >= 1, w <= 8192, h <= 8192 else { return nil }

        if pickIDTexture == nil || pickDepthTexture == nil || pickIDTexture?.width != w || pickIDTexture?.height != h {
            pickTextureToken = nil
            pickIDTexture = nil
            pickDepthTexture = nil
            let pDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .r32Uint, width: w, height: h, mipmapped: false)
            pDesc.usage = [.renderTarget, .shaderRead]
            pDesc.storageMode = .shared
            let dDesc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .depth32Float, width: w, height: h, mipmapped: false)
            dDesc.usage = [.renderTarget]
            dDesc.storageMode = .private
            guard let ids = resourceCache?.makeResidentTexture(pDesc),
                  let depth = resourceCache?.makeResidentTexture(dDesc) else { return nil }
            pickIDTexture = ids
            pickDepthTexture = depth
        }
        guard let pTex = pickIDTexture, let dTex = pickDepthTexture else { return nil }
        if pickTextureToken != token {
            guard let cmdBuf = queue.makeCommandBuffer() else { return nil }
            let uploadsBeforePick = encoder.cache.uploadFailureCount
            viewportTable = ViewportDrawTable.prepare(packet: packet, xRay: xRayEnabled,
                                                      previous: viewportTable, cache: encoder.cache)
            pickTextureToken = nil
            guard encoder.encodePickPass(
                commandBuffer: cmdBuf,
                packet: packet,
                pickTexture: pTex,
                depthTexture: dTex,
                pickMode: 0,
                activeObjectOnly: nil,
                skipLocked: true,
                viewportTable: viewportTable
            ), encoder.cache.uploadFailureCount == uploadsBeforePick else { return nil }
            cmdBuf.commit()
            cmdBuf.waitUntilCompleted()
            guard cmdBuf.status == .completed else { return nil }
            pickTextureToken = token
        }

        // Point queries need only one R32Uint value. A subsequent box query can
        // read the same immutable texture without repeating the scene pass.
        if let point {
            guard let pixel = viewportMetrics.toDrawablePixel(point) else { return nil }
            var rawID: UInt32 = 0
            pTex.getBytes(&rawID, bytesPerRow: MemoryLayout<UInt32>.stride,
                          from: MTLRegionMake2D(pixel.x, pixel.y, 1, 1), mipmapLevel: 0)
            return GPUPickBufferSnapshot(sample: SIMD2(pixel.x, pixel.y), context: token,
                                         id: packet.instanceBatches.isEmpty ? (viewportTable?.packetIDs[rawID] ?? 0) : rawID)
        }
        guard let lease = try? encoder.cache.resourceBroker.acquire(
            .init(cacheBytes: w * h * MemoryLayout<UInt32>.stride), documentID: packet.documentID
        ) else { return nil }
        var ids = [UInt32](repeating: 0, count: w * h)
        ids.withUnsafeMutableBytes { raw in
            if let base = raw.baseAddress {
                pTex.getBytes(base, bytesPerRow: w * MemoryLayout<UInt32>.stride, from: MTLRegionMake2D(0, 0, w, h), mipmapLevel: 0)
            }
        }
        let snapshot = GPUPickBufferSnapshot(width: w, height: h, context: token, ids: ids,
                                             packetIDs: packet.instanceBatches.isEmpty ? viewportTable?.packetIDs : nil, storageLease: lease)
        cachedPickSnapshot = snapshot
        return snapshot
    }

    private func releaseRenderTargets() {
        hdrColorTexture = nil
        depthTexture = nil
        shadowMapTexture = nil
        lampShadows.forget()
        invalidatePickCache()
        pickIDTexture = nil
        pickDepthTexture = nil
        postHDRTextureA = nil
        postHDRTextureB = nil
        postBloomHalfA = nil
        postBloomHalfB = nil
        postPreFXAATexture = nil
        motionTargets = nil
        paintMaps = nil
        pathTraceViewportState.releaseTextures()
        cachedTargetWidth = 0
        cachedTargetHeight = 0
    }
}
