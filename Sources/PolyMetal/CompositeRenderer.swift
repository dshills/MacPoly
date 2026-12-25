import Foundation
import PolyCore
import PolyEvaluation

/// Renders a project's compositing graph: its sources, the graph itself and the last step to a picture. Every route uses this one.
/// It keeps engines and decoded pictures, so hold on to one while many frames are made.
public final class CompositeRenderer: @unchecked Sendable {
    private struct PictureKey: Hashable {
        let id: ImageID, digest: String, width, height: Int
    }

    public let films: any FrameFilmSource
    private let resolve: any FilmResolving
    private let evaluator: SceneEvaluator
    private let lock = NSLock()
    private var processor: CompositeProcessor?
    private var pictures = [PictureKey: LinearFilm]()

    public init(films: any FrameFilmSource, resolve: any FilmResolving, evaluator: SceneEvaluator = SceneEvaluator()) {
        self.films = films
        self.resolve = resolve
        self.evaluator = evaluator
    }

    public convenience init(evaluator: SceneEvaluator = SceneEvaluator()) {
        let source = SceneFilmSource(evaluator: evaluator)
        self.init(films: source, resolve: source, evaluator: evaluator)
    }

    /// The finished picture, as an ordinary render of the project shows it. `showing` picks another node than the output.
    /// Results that are not colors, such as masks and distances, are shown plainly, without exposure and tone mapping.
    /// Pass `inputs` from `inputs(_:of:showing:cancelled:)` to try other settings without rendering the scene again.
    public func png(_ graph: CompositeGraph, of request: FrameFilmRequest, showing node: NodeID? = nil, inputs: [CompositeInput: LinearFilm]? = nil,
                    cancelled: @Sendable () -> Bool = { false }) throws -> Data {
        var request = try ready(request)
        if let node, let shown = graph.nodes.first(where: { $0.id == node }), shown.operation.socket != .color {
            request.region = nil
            let made = try inputs ?? self.inputs(graph, of: request, showing: node, cancelled: cancelled)
            return try CompositeIO.png(kernel().render(graph: graph, frame: request.frame, inputs: made, showing: node, canvas: canvas(graph, request), tileSize: 512, cancelled: cancelled))
        }
        let film = try film(graph, of: request, showing: node, inputs: inputs, cancelled: cancelled)
        if graph.displayTone == .file { return try CompositeIO.png(film.cropped(to: request.region), color: request.snapshot.filmColor) }
        return try resolve.png(film, packet: request.packet!, transparent: request.isTransparent, region: request.region)
    }

    /// The renders and pictures that the graph reads, at the size of the request.
    public func inputs(_ graph: CompositeGraph, of request: FrameFilmRequest, showing node: NodeID? = nil,
                       cancelled: @Sendable () -> Bool = { false }) throws -> [CompositeInput: LinearFilm] {
        let request = try ready(request)
        return try gather(plan(graph, request, node), request, cancelled)
    }

    /// The result of the graph in linear light, before exposure and tone mapping.
    public func film(_ graph: CompositeGraph, of request: FrameFilmRequest, showing node: NodeID? = nil, inputs: [CompositeInput: LinearFilm]? = nil,
                     cancelled: @Sendable () -> Bool = { false }) throws -> LinearFilm {
        let request = try ready(request)
        let plan = try plan(graph, request, node)
        let inputs = try inputs ?? gather(plan, request, cancelled)
        let whole = FilmRegion(x: 0, y: 0, width: request.width, height: request.height), area = plan.shown ?? whole
        guard let made = try kernel().render(graph: plan.resolution.graph, frame: request.frame, inputs: inputs, tileSize: 512, region: area, cancelled: cancelled)[plan.output] else {
            throw CompositeError("The compositing graph made no picture.")
        }
        var film = made.placed(at: area, width: request.width, height: request.height)
        // Screen effects need to know the engine and the depth of the shot itself, or else of any render of this frame.
        let now = plan.resolution.requirements.compactMap { need in
            CompositeFilms.Render(need).flatMap { key in key.frameOffset == 0 ? (key, inputs[CompositeInput(need.source, frameOffset: 0)]) : nil }
        }
        film.carryDisplayInformation(from: (now.first { $0.0.isShot } ?? now.first)?.1, engine: request.engine)
        guard !cancelled() else { throw CancellationError() }
        return film
    }

    private struct Plan {
        let resolution: CompositeResolution
        let output: String
        /// What the last step reads, and what the graph reads for that. Nil is everything.
        let shown, needed: FilmRegion?
    }

    private func canvas(_ graph: CompositeGraph, _ request: FrameFilmRequest) -> CompositeCanvas {
        CompositeCanvas(width: request.width, height: request.height, pixelAspect: graph.canvas.pixelAspect)
    }

    private func plan(_ graph: CompositeGraph, _ request: FrameFilmRequest, _ node: NodeID?) throws -> Plan {
        guard graph.renderSourceCount <= CompositeGraph.maximumRenderSources else {
            throw CompositeError("This graph needs \(graph.renderSourceCount) renders for each frame. The limit is \(CompositeGraph.maximumRenderSources). Use the same source more than once instead.")
        }
        if let region = request.region, !region.fits(request.width, request.height) { throw CompositeError("The render region must be inside the picture.") }
        let resolution = try node.map { try graph.resolution(for: canvas(graph, request), showing: $0) } ?? graph.resolution(for: canvas(graph, request))
        guard let output = resolution.graph.outputs.first else { throw CompositeError("The compositing graph has no output. Connect a picture to Output, or turn off Use in Renders.") }
        // Quick effects such as glow reach across the picture, so Quick always renders all of it.
        guard request.engine == .pathTracer, let region = request.region else { return Plan(resolution: resolution, output: output.name, shown: nil, needed: nil) }
        let shown = region.grown(by: MetalPathTracer.displayReach(request.packet!, width: request.width, height: request.height), width: request.width, height: request.height)
        let needed = try resolution.graph.reach().map { shown.grown(by: $0, width: request.width, height: request.height) }
        return Plan(resolution: resolution, output: output.name, shown: shown, needed: needed)
    }

    private func gather(_ plan: Plan, _ request: FrameFilmRequest, _ cancelled: @Sendable () -> Bool) throws -> [CompositeInput: LinearFilm] {
        var base = request
        base.region = plan.needed
        return try CompositeFilms.gather(plan.resolution.requirements, base: base, from: films, picture: { try self.picture($0, request) }, cancelled: cancelled)
    }

    private func ready(_ request: FrameFilmRequest) throws -> FrameFilmRequest {
        guard request.packet == nil else { return request }
        let limits = RenderSettings.minDimension...RenderSettings.maxDimension
        guard limits.contains(request.width), limits.contains(request.height) else { throw PolyMetalError.invalidDimensions(width: request.width, height: request.height) }
        var request = request
        request.packet = request.scene(at: request.tick, evaluator: evaluator)
        return request
    }

    private func kernel() -> CompositeProcessor {
        lock.withLock {
            if let processor { return processor }
            // Every frame is new, so nothing is kept from one to the next.
            let made = CompositeProcessor(cacheBytes: 0, kernel: try? MetalCompositeKernel())
            processor = made
            return made
        }
    }

    /// Pictures stay the same from frame to frame.
    private func picture(_ id: ImageID, _ request: FrameFilmRequest) throws -> LinearFilm {
        let key = PictureKey(id: id, digest: request.snapshot.images[id]?.sha256 ?? "", width: request.width, height: request.height)
        if let known = lock.withLock({ pictures[key] }) { return known }
        let film = try CompositeIO.film(picture: id, of: request.snapshot, width: request.width, height: request.height)
        lock.withLock {
            if pictures.count >= 4 { pictures.removeAll() }
            pictures[key] = film
        }
        return film
    }
}
