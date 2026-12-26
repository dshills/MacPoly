import Foundation
import PolyCore
import PolyEvaluation

/// One frame to render in linear light, before exposure and tone mapping.
public struct FrameFilmRequest: Sendable {
    public var snapshot: DocumentSnapshot
    public var clip: ClipID?
    public var tick: Int64
    /// Nil uses the camera of the shot.
    public var camera: ObjectID?
    public var width, height: Int
    public var engine: RenderEngineKind
    public var tracing: PathTracerSettings
    public var region: FilmRegion?
    /// Passes besides Combined, named as in `CompositeReference.pass`: Depth, Normal, Albedo, Vector and so on.
    public var needs: Set<String>
    /// Coverage of chosen objects or materials. Each becomes the channel `ViewLayer.<pass>.X`.
    public var masks: Set<CompositeMaskRequest>
    public var isTransparent: Bool
    /// 1 or 4, for Quick. Realistic takes its count from `tracing`.
    public var samplesPerPixel = 4
    /// Frames of the output, for frame offsets and the shutter. Nil uses the rate of the clip.
    public var rate: RationalRate?
    /// A free view, such as the one of the viewport. It replaces the camera of the shot, but not a camera named by a source.
    public var view: CameraOverride?
    public var quality = EvaluationQuality.full
    /// The evaluated scene of exactly this request, when the caller has it already.
    public var packet: RenderPacket?

    public init(snapshot: DocumentSnapshot, clip: ClipID? = nil, tick: Int64 = 0, camera: ObjectID? = nil, width: Int, height: Int,
                engine: RenderEngineKind = .raster, tracing: PathTracerSettings = .init(), region: FilmRegion? = nil,
                needs: Set<String> = [], masks: Set<CompositeMaskRequest> = [], isTransparent: Bool = false) {
        self.snapshot = snapshot
        self.clip = clip
        self.tick = tick
        self.camera = camera
        self.width = width
        self.height = height
        self.engine = engine
        self.tracing = tracing
        self.region = region
        self.needs = needs
        self.masks = masks
        self.isTransparent = isTransparent
    }
}

/// Renders the films a compositing graph reads. Films hold `ViewLayer.Combined.RGBA` in premultiplied Linear Rec.709 and one group of
/// channels for each pass. A distance of 0 means that nothing was hit.
public protocol FrameFilmSource: Sendable {
    func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm
}

public extension FrameFilmRequest {
    /// Without a clip of its own, a request shows the active one, like every render.
    var shownClip: ClipID? { clip ?? snapshot.renderSettings.activeClipID }

    var frameRate: RationalRate {
        let clip = shownClip.flatMap { snapshot.clips[$0] }
        return rate ?? clip?.action?.frameRate ?? (try? RationalRate(clip?.fps ?? 24)) ?? .film
    }

    /// The number of the frame that this request shows.
    var frame: Int { Int(clamping: frameRate.nearestIndex(at: tick)) }

    /// The same moment some frames earlier or later.
    func tick(offset: Int) -> Int64 {
        let rate = frameRate, index = rate.nearestIndex(at: tick)
        let moved = index.addingReportingOverflow(Int64(offset))
        return moved.overflow ? tick : rate.ticks(at: moved.partialValue) &+ (tick &- rate.ticks(at: index))
    }

    /// The same request for a source of a graph.
    func reading(scene: SceneID?, layer: ViewLayerID?, camera chosen: ObjectID?) throws -> Self {
        var result = self
        if scene != nil || layer != nil {
            result.packet = nil
            result.snapshot.sceneLayout = snapshot.editableSceneLayout()
            if let scene {
                guard result.snapshot.sceneLayout?.scenes.contains(where: { $0.id == scene }) == true else {
                    throw CompositeError("The compositing graph reads a scene that is no longer in the project. Choose another scene for that source.")
                }
                result.snapshot.sceneLayout?.activeSceneID = scene
            }
            if let layer {
                guard result.snapshot.sceneLayout?.activeScene?.layers.contains(where: { $0.id == layer }) == true else {
                    throw CompositeError("The compositing graph reads a view layer that is no longer in its scene. Choose another layer for that source.")
                }
                result.snapshot.sceneLayout?.updateScene { $0.activeLayerID = layer }
            }
        }
        if let chosen {
            guard result.snapshot.objects[chosen]?.kind.cameraData != nil, result.snapshot.belongsToSelectedScene(chosen) else {
                throw CompositeError("The compositing graph reads a camera that is no longer in its scene. Choose another camera for that source.")
            }
            if chosen != camera || view != nil { result.packet = nil }
            result.camera = chosen
            result.view = nil
        }
        return result
    }
}

extension FrameFilmRequest {
    /// The scene at a moment, seen by `camera` or else by the camera of the request.
    func scene(at tick: Int64, camera chosen: ObjectID? = nil, evaluator: SceneEvaluator) -> RenderPacket {
        if tick == self.tick, let packet { return packet }
        return evaluator.evaluate(snapshot: snapshot, clipID: shownClip, tick: tick, quality: quality, cameraOverride: view, cameraObjectID: chosen ?? camera,
                                  aspectRatio: Double(width) / Double(max(1, height)))
    }
}

public extension MetalPathTracer {
    /// The tiles of a request, with its shutter and motion between frames. `settings` stands in for the settings of the request.
    /// `isRaw` leaves out ink lines and keeps some moments of a shutter apart, for a filter and lines over the whole picture later.
    /// `sampleStride` 2 takes every other sample, for pictures without motion blur.
    func renderTiles(_ request: FrameFilmRequest, settings: PathTracerSettings, plan: PathTraceTilePlan, evaluator: SceneEvaluator, withMotion: Bool = false, isRaw: Bool = false, sampleStride: Int = 1,
                     cancelled: @Sendable () -> Bool, consume: (PathTraceTile) throws -> Void) throws {
        guard settings.motionBlurShutter > 0 || withMotion else {
            _ = try renderTiles(packet: request.scene(at: request.tick, evaluator: evaluator), settings: settings, plan: plan, linesInColor: !isRaw,
                                sampleStride: sampleStride, isCancelled: cancelled, consume: consume)
            return
        }
        let next = request.tick(offset: 1)
        try TemporalTransport.render(start: request.tick, next: max(request.tick, next), settings: settings, plan: plan, backend: "metal", evaluator: evaluator,
                                     documentID: request.snapshot.documentID, strata: SceneFilmSource.shutterTimes, splits: isRaw, motion: (request.tick(offset: -1), next),
                                     isCancelled: cancelled, consume: consume, trace: { packet, settings, plan, deliver in
            _ = try renderTiles(packet: packet, settings: settings, plan: plan, linesInColor: !isRaw, sampleStride: sampleStride,
                                isCancelled: cancelled, consume: deliver)
        }, evaluate: { request.scene(at: $0, camera: $1, evaluator: evaluator) })
    }
}

private extension RationalRate { static let film = try! RationalRate(24) }

public extension RenderEngineKind {
    /// Why pictures of this kind cannot show motion blur. Nil when they can.
    var motionBlurRefusal: String? {
        self == .pathTracer ? nil : "Quick pictures show one moment, so they have no motion blur. Choose Realistic to use it."
    }
}

/// Films and finished pictures of both engines. The engines start when they are first needed.
public final class SceneFilmSource: FrameFilmSource, FilmResolving, @unchecked Sendable {
    static let engineKey = "macpoly/engine"
    /// Set when the glow of the scene is in the picture.
    static let glowKey = "macpoly/glow"
    /// Motion blur mixes pictures of this many moments, or of one for each sample.
    static let shutterTimes = 32

    private let lock = NSLock()
    private var quick: OffscreenRenderer?
    private var tracer: MetalPathTracer?
    private let evaluator: SceneEvaluator
    /// Smaller strips and tiles than usual, for tests of their borders.
    var stripRows, tileSize: Int?

    public init(evaluator: SceneEvaluator = SceneEvaluator(), quick: OffscreenRenderer? = nil) {
        self.evaluator = evaluator
        self.quick = quick
    }

    /// Only with the lock held.
    private func quickRenderer() throws -> OffscreenRenderer {
        if let quick { return quick }
        let made = try OffscreenRenderer()
        quick = made
        return made
    }

    private func pathTracer(for purpose: String) throws -> MetalPathTracer {
        if let tracer { return tracer }
        guard MetalPathTracer.isSupported() else { throw CompositeError("\(purpose) a Mac with hardware ray tracing.") }
        let made = try MetalPathTracer()
        tracer = made
        return made
    }

    public func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        let limits = RenderSettings.minDimension...RenderSettings.maxDimension
        guard limits.contains(request.width), limits.contains(request.height) else { throw PolyMetalError.invalidDimensions(width: request.width, height: request.height) }
        if let region = request.region, !region.fits(request.width, request.height) { throw CompositeError("The render region must be inside the picture.") }
        guard !cancelled() else { throw CancellationError() }
        var request = request
        let packet = request.scene(at: request.tick, evaluator: evaluator)
        request.packet = packet
        guard !packet.hasBlockingErrors else {
            let reasons = packet.diagnostics.filter { $0.severity == .error }.map(\.message)
            throw PolyMetalError.blockingSceneErrors(reasons.isEmpty ? ["Scene evaluation failed."] : reasons)
        }
        lock.lock()
        defer { lock.unlock() }
        var film = request.engine == .pathTracer ? try traced(request, packet, cancelled) : try rasterized(request, packet, cancelled)
        if !request.masks.isEmpty {
            // The same moments and lens as the picture, so that the edges agree.
            let blur = request.engine == .pathTracer ? request.tracing.motionBlurShutter : 0
            let length = Double(request.tick(offset: 1) - request.tick) * blur
            var lens = request.tracing
            if request.engine != .pathTracer { lens.apertureFStop = 0 }
            let camera = packet.activeCamera.objectID
            let covered = try pathTracer(for: "Object and material masks need").coverage(request.masks, width: request.width, height: request.height, region: request.region,
                                                                                         lens: lens, isStill: length <= 0, cancelled: cancelled) { moment in
                length > 0 ? request.scene(at: request.tick + Int64((length * moment).rounded()), camera: camera, evaluator: evaluator) : packet
            }
            for (name, values) in covered { film.channels["ViewLayer.\(name).X"] = .float(values) }
        }
        film.metadata[Self.engineKey] = request.engine.rawValue
        return film
    }

    private func rasterized(_ request: FrameFilmRequest, _ packet: RenderPacket, _ cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        if let pass = request.needs.subtracting(["Combined", "Depth"]).min() {
            throw CompositeError("Needs Realistic. Quick pictures have colors and distances, but no ‘\(pass)’ pass. Choose Realistic, or disconnect that pass.")
        }
        return try quickRenderer().film(packet: packet, width: request.width, height: request.height, samplesPerPixel: request.samplesPerPixel >= 4 ? 4 : 1,
                                        isTransparent: request.isTransparent, withDepth: request.needs.contains("Depth"), isCancelled: cancelled)
    }

    private func traced(_ request: FrameFilmRequest, _ packet: RenderPacket, _ cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        let tracer = try pathTracer(for: "Realistic pictures need")
        var extra = request.needs.subtracting(["Combined", "Depth", "Normal", "Albedo", "Mist"])
        let hasMattes = extra.contains { $0.hasPrefix("Crypto") }
        if hasMattes { extra.formUnion(["ObjectID", "MaterialID"]) }
        let tracing = request.tracing, compares = tracing.enableDenoiser && tracing.samplesPerPixel > 1
        var planes: TracedPlanes
        // The ordinary denoiser derives gain and depth from both halves of the
        // entire film. A separate downscaled probe changes those values for a
        // crop. Share the whole-film path only where the renderer measures it
        // that way. Large pictures already use the same small probe for tiles.
        let plan = LargePicturePlan(width: request.width, height: request.height, transparentBackground: request.isTransparent)
        if compares, extra.isEmpty, request.region == nil || plan.isMeasuredWhole, tracing.motionBlurShutter <= 0 {
            planes = try withoutActuallyEscaping(cancelled) {
                try tracer.cleanedPlanes(packet: packet, width: request.width, height: request.height, settings: tracing,
                                         transparentBackground: request.isTransparent, rows: stripRows, isCancelled: $0)
            }
        } else {
            planes = try tiled(request, packet, tracer, extra, compares, cancelled)
        }
        var film = planes.film(mattes: hasMattes ? FilmMatteManifest(packet: packet) : nil)
        if SceneGlow(packet, tracing) != nil { film.metadata[Self.glowKey] = "1" }
        for pass in request.needs.sorted() where !film.channels.keys.contains(where: { $0.hasPrefix("ViewLayer.\(pass).") }) {
            throw CompositeError("This render has no pass called ‘\(pass)’. Choose another pass for that source.")
        }
        return film
    }

    /// Extra passes, regions and motion blur come from tiles. The filter and the ink lines follow once, over everything, so no tile shows its border.
    private func tiled(_ request: FrameFilmRequest, _ packet: RenderPacket, _ tracer: MetalPathTracer, _ extra: Set<String>, _ compares: Bool,
                       _ cancelled: @Sendable () -> Bool) throws -> TracedPlanes {
        var settings = request.tracing
        settings.enableAOVExport = !extra.isEmpty
        settings.enableDenoiser = false
        let whole = FilmRegion(x: 0, y: 0, width: request.width, height: request.height)
        // What the filter reads to each side: five passes of 62 pixels in all for a single sample.
        let reach = compares ? FilmDenoiserSettings().reach : request.tracing.enableDenoiser ? 62 : 0
        // Glow also comes in from outside a region. What is traced for it is cut off with the rest.
        let glow = SceneGlow(packet, request.tracing), light = glow?.reach(width: request.width, height: request.height) ?? 0
        let area = request.region?.grown(by: light + reach, width: request.width, height: request.height) ?? whole
        func trace(_ settings: PathTracerSettings, from start: Int, by stride: Int, withMotion: Bool) throws -> TracedPlanes {
            let plan = PathTraceTilePlan(width: request.width, height: request.height, tileSize: tileSize ?? (settings.enableAOVExport ? 512 : 1024),
                                         cropX: area.x, cropY: area.y, cropWidth: area.width, cropHeight: area.height, sampleStart: start,
                                         transparentBackground: request.isTransparent, memoryLimitBytes: 1 << 30)
            var planes = TracedPlanes(width: request.width, height: request.height)
            try tracer.renderTiles(request, settings: settings, plan: plan, evaluator: evaluator, withMotion: withMotion, isRaw: true, sampleStride: stride, cancelled: cancelled) {
                planes.add($0, origin: (area.x, area.y), keeping: extra)
            }
            guard !cancelled() else { throw CancellationError() }
            return planes
        }
        var planes: TracedPlanes
        if compares, settings.motionBlurShutter <= 0 {
            // Even and odd samples, the halves of a normal render.
            let total = settings.samplesPerPixel
            settings.samplesPerPixel = total - total / 2
            planes = try trace(settings, from: 0, by: 2, withMotion: extra.contains("Vector"))
            settings.samplesPerPixel = total / 2
            try planes.join(trace(settings, from: 1, by: 2, withMotion: false), share: Float(total / 2) / Float(total))
        } else {
            planes = try trace(settings, from: 0, by: 1, withMotion: extra.contains("Vector"))
            if compares { planes.splitMoments() }
        }
        if request.tracing.enableDenoiser {
            try tracer.clean(&planes, area: area, transparent: request.isTransparent, small: {
                try withoutActuallyEscaping(cancelled) {
                    try tracer.smallScale(packet: packet, width: request.width, height: request.height, settings: request.tracing,
                                          transparentBackground: request.isTransparent, isCancelled: $0)
                }
            }, cancelled: cancelled)
        }
        // One moment for the whole shutter, because drops have streaks of their own.
        if packet.environment.weather != nil {
            var rainy = planes.beauty
            try tracer.drawWeather(on: &rainy, part: InkPart(left: 0, top: 0, width: request.width, height: request.height, fullWidth: request.width, fullHeight: request.height),
                                   packet: packet, forRender: true)
            for y in area.y..<(area.y + area.height) {
                let row = (y * request.width + area.x)..<(y * request.width + area.x + area.width)
                planes.beauty.replaceSubrange(row, with: rainy[row])
            }
        }
        glow?.add(to: &planes.beauty, width: request.width, height: request.height)
        try tracer.drawLines(on: &planes, moments: moments(of: request, packet))
        return planes
    }

    /// The scene at every moment that the shutter sees, or as it is without motion blur. Lines need them only when something is drawn.
    private func moments(of request: FrameFilmRequest, _ packet: RenderPacket) -> [(packet: RenderPacket, weight: Float)] {
        let duration = Double(max(0, request.tick(offset: 1) - request.tick)) * request.tracing.motionBlurShutter
        guard duration > 0, packet.materials.values.contains(where: { $0.anime != nil }) else { return [(packet, 1)] }
        let total = request.tracing.samplesPerPixel, steps = min(total, Self.shutterTimes), camera = packet.activeCamera.objectID
        return (0..<steps).map { i in
            let samples = (i * total / steps)..<((i + 1) * total / steps)
            let tick = TemporalTransport.moment(samples, of: total, start: request.tick, duration: duration)
            return (request.scene(at: tick, camera: camera, evaluator: evaluator), Float(samples.count) / Float(total))
        }
    }

    public func png(_ film: LinearFilm, packet: RenderPacket, transparent: Bool, region: FilmRegion?) throws -> Data {
        let realistic = film.metadata[Self.engineKey] == RenderEngineKind.pathTracer.rawValue
        // Each engine has its own idea of a transparent backdrop. Both are kept.
        let isTransparent = transparent || (realistic && packet.environment.preset == .transparent)
        lock.lock()
        defer { lock.unlock() }
        var bytes: [UInt8]
        if realistic {
            let pixels = try CompositePlanes(film, .init("Film")).tile(.init(x: 0, y: 0, width: film.width, height: film.height)).pixels
            bytes = try pathTracer(for: "Realistic pictures need").displayRGBA8(linear: pixels, width: film.width, height: film.height, packet: packet, isTransparent: isTransparent,
                                                                                              hasGlow: film.metadata[Self.glowKey] != nil)
        } else {
            bytes = try quickRenderer().displayRGBA8(film: film, packet: packet, isTransparent: isTransparent)
        }
        if let region {
            for y in 0..<film.height {
                for x in 0..<film.width {
                    let i = (y * film.width + x) * 4
                    if x < region.x || y < region.y || x >= region.x + region.width || y >= region.y + region.height {
                        for c in 0..<4 { bytes[i + c] = 0 }
                    } else if !isTransparent { bytes[i + 3] = 255 }
                }
            }
        }
        return try OffscreenRenderer.encodeSRGBPNG(rgba8Bytes: bytes, width: film.width, height: film.height, transparentBackground: isTransparent || region != nil)
    }
}
