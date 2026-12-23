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

/// Path traced films with every pass. Quick films, masks and regions are refused until the shared source replaces this one.
public final class TracedFilmSource: FrameFilmSource, @unchecked Sendable {
    private let lock = NSLock()
    private var tracer: MetalPathTracer?
    private let evaluator: SceneEvaluator

    public init(evaluator: SceneEvaluator = SceneEvaluator()) { self.evaluator = evaluator }

    public func film(_ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        guard request.engine == .pathTracer else { throw CompositeError("Quick renders cannot be composited yet. Choose Realistic.") }
        guard request.masks.isEmpty else { throw CompositeError("Object and material masks cannot be rendered yet.") }
        guard request.region == nil else { throw CompositeError("A region cannot be composited yet. Render the whole picture.") }
        let packet = evaluator.evaluate(snapshot: request.snapshot, clipID: request.clip, tick: request.tick, quality: .full, cameraObjectID: request.camera,
                                        aspectRatio: Double(request.width) / Double(max(1, request.height)))
        guard !packet.hasBlockingErrors else { throw CompositeError("The scene cannot be rendered. Check its diagnostics.") }
        var settings = request.tracing
        settings.enableAOVExport = !request.needs.subtracting(["Combined", "Depth", "Normal", "Albedo"]).isEmpty
        let plan = PathTraceTilePlan(width: request.width, height: request.height, transparentBackground: request.isTransparent)
        var film = LinearFilm(width: request.width, height: request.height,
                              metadata: ["macpoly/workingSpace": "Linear Rec.709", "macpoly/alpha": "premultiplied"])
        var planes = [String: [Float]]()
        lock.lock()
        defer { lock.unlock() }
        if tracer == nil { tracer = try MetalPathTracer() }
        _ = try tracer!.renderTiles(packet: packet, settings: settings, plan: plan, isCancelled: cancelled) { tile in
            for (name, plane) in tile.film().channels {
                guard case .float(let values) = plane else { continue }
                var whole = planes.removeValue(forKey: name) ?? [Float](repeating: 0, count: request.width * request.height)
                for y in 0..<tile.height {
                    let from = y * tile.width, to = (tile.y + y) * request.width + tile.x
                    whole.replaceSubrange(to..<(to + tile.width), with: values[from..<(from + tile.width)])
                }
                planes[name] = whole
            }
        }
        for (name, values) in planes { film.channels[name] = .float(values) }
        return film
    }
}
