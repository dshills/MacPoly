import Foundation
import PolyCore
import PolyEvaluation
import PolyMetal

/// Runs the project's compositing graph between a renderer and its resolve step, when the graph is used in renders.
public final class CompositedFrameBackend: FrameRenderBackend, @unchecked Sendable {
    private struct PictureKey: Hashable {
        let id: ImageID, digest: String, width: Int, height: Int
    }

    private let engine: any FrameRenderBackend
    private let films: any FrameFilmSource
    private let resolve: any FilmResolving
    private let lock = NSLock()
    private var processor: CompositeProcessor?
    /// Pictures stay the same from frame to frame.
    private var pictures = [PictureKey: LinearFilm]()

    public var rendererBuild: String { engine.rendererBuild }
    public var engineKind: RenderEngineKind { engine.engineKind }
    public var tracing: PathTracerSettings { engine.tracing }
    public var engineName: String { engine.engineName }

    public init(wrapping engine: any FrameRenderBackend, films: any FrameFilmSource, resolve: any FilmResolving) {
        self.engine = engine
        self.films = films
        self.resolve = resolve
    }

    public convenience init(wrapping engine: any FrameRenderBackend, source: SceneFilmSource = SceneFilmSource()) {
        self.init(wrapping: engine, films: source, resolve: source)
    }

    /// Without the project there is no graph, so this is the plain render.
    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool) throws -> Data {
        try engine.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel, transparentBackground: transparentBackground)
    }

    public func renderFrame(packet: RenderPacket, width: Int, height: Int, samplesPerPixel: Int, transparentBackground: Bool,
                            cancellationToken: RenderCancellationToken) throws -> Data {
        try engine.renderFrame(packet: packet, width: width, height: height, samplesPerPixel: samplesPerPixel,
                               transparentBackground: transparentBackground, cancellationToken: cancellationToken)
    }

    public func renderFrame(request: FrameFilmRequest, packet: RenderPacket, samplesPerPixel: Int, cancellationToken: RenderCancellationToken) throws -> Data {
        guard let graph = request.snapshot.compositeGraph, graph.isActive == true else {
            return try engine.renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken)
        }
        let png = try cancellationToken.whileRunning {
            let read = request.completed(for: engine, packet: packet, samplesPerPixel: samplesPerPixel)
            let film = try composite(graph, read) { cancellationToken.isCancelled || Task.isCancelled }
            return try resolve.png(film, packet: packet, transparent: request.isTransparent, region: request.region)
        }
        // The caller also wants the raw passes of the engine, which only its own render makes.
        if engine.tracing.enableAOVExport {
            _ = try engine.renderFrame(request: request, packet: packet, samplesPerPixel: samplesPerPixel, cancellationToken: cancellationToken)
        }
        return png
    }

    /// The result of the graph in linear light, with the engine and settings of the request, which must hold its packet.
    func film(_ request: FrameFilmRequest, cancellationToken: RenderCancellationToken) throws -> LinearFilm {
        guard let graph = request.snapshot.compositeGraph, request.packet != nil else { throw CompositeError("There is nothing to composite.") }
        return try cancellationToken.whileRunning { try composite(graph, request) { cancellationToken.isCancelled || Task.isCancelled } }
    }

    private func composite(_ graph: CompositeGraph, _ request: FrameFilmRequest, cancelled: @Sendable () -> Bool) throws -> LinearFilm {
        guard graph.renderSourceCount <= CompositeGraph.maximumRenderSources else {
            throw CompositeError("This graph needs \(graph.renderSourceCount) renders for each frame. The limit is \(CompositeGraph.maximumRenderSources). Use the same source more than once instead.")
        }
        let packet = request.packet!
        let canvas = CompositeCanvas(width: request.width, height: request.height, pixelAspect: graph.canvas.pixelAspect)
        let resolution = try graph.resolution(for: canvas)
        guard let output = resolution.graph.outputs.first else { throw CompositeError("The compositing graph has no output. Connect a picture to Output, or turn off Use in Renders.") }

        // Quick effects such as glow reach across the picture, so Quick always renders all of it.
        let isTraced = request.engine == .pathTracer
        let shown = isTraced ? request.region?.grown(by: MetalPathTracer.displayReach(packet, width: request.width, height: request.height), width: request.width, height: request.height) : nil
        let reach = try resolution.graph.reach()
        let needed = reach.flatMap { shown?.grown(by: $0, width: request.width, height: request.height) }

        struct Key: Hashable { let scene: SceneID?, layer: ViewLayerID?, camera: ObjectID?, offset: Int }
        var renders = [Key: (passes: Set<String>, masks: Set<CompositeMaskRequest>)]()
        func key(_ need: CompositeRequirement) -> Key? {
            guard case .render(let scene, let layer, let camera)? = need.binding else { return nil }
            return Key(scene: scene, layer: layer, camera: camera, offset: need.frameOffset)
        }
        // Several names may stand for the same render.
        for need in resolution.requirements {
            guard let key = key(need) else { continue }
            renders[key, default: ([], [])].passes.formUnion(need.passes)
            renders[key]!.masks.formUnion(need.masks)
        }
        var rendered = [Key: LinearFilm]()
        var inputs = [CompositeInput: LinearFilm]()
        for need in resolution.requirements {
            guard !cancelled() else { throw CancellationError() }
            let film: LinearFilm
            if let key = key(need) {
                if let known = rendered[key] { film = known } else {
                    var read = try request.reading(scene: key.scene, layer: key.layer, camera: key.camera)
                    if key.offset != 0 {
                        read.tick = request.tick(offset: key.offset)
                        read.packet = nil
                    }
                    read.needs = renders[key]!.passes
                    read.masks = renders[key]!.masks
                    read.region = needed
                    film = try films.film(read, cancelled: cancelled)
                    rendered[key] = film
                }
            } else if case .picture(let id)? = need.binding {
                guard need.passes.isSubset(of: ["Combined"]), need.masks.isEmpty else {
                    throw CompositeError("Pictures have colors only. Choose a render for the source ‘\(need.source)’, or disconnect its other passes.")
                }
                film = try picture(id, request)
            } else {
                throw CompositeError("Nothing is chosen for the source ‘\(need.source)’ of the compositing graph. Choose a render or a picture.")
            }
            inputs[CompositeInput(need.source, frameOffset: need.frameOffset)] = film
        }

        let area = shown ?? FilmRegion(x: 0, y: 0, width: request.width, height: request.height)
        guard let made = try graphProcessor().render(graph: resolution.graph, frame: request.frame, inputs: inputs, tileSize: 512, region: area, cancelled: cancelled)[output.name] else {
            throw CompositeError("The compositing graph made no picture.")
        }
        var film = made.placed(at: area, width: request.width, height: request.height)
        // Screen effects need to know the engine and the depth of the shot itself, or else of any render of this frame.
        let shot = rendered[Key(scene: nil, layer: nil, camera: nil, offset: 0)]
            ?? resolution.requirements.lazy.filter { $0.frameOffset == 0 }.compactMap { key($0).flatMap { rendered[$0] } }.first
        film.carryDisplayInformation(from: shot, engine: request.engine)
        guard !cancelled() else { throw CancellationError() }
        return film
    }

    private func graphProcessor() -> CompositeProcessor {
        lock.withLock {
            if let processor { return processor }
            // Every frame is new, so nothing is kept from one to the next.
            let made = CompositeProcessor(cacheBytes: 0, kernel: try? MetalCompositeKernel())
            processor = made
            return made
        }
    }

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

extension FrameFilmRequest {
    /// With what the renderer decides.
    func completed(for engine: any FrameRenderBackend, packet: RenderPacket, samplesPerPixel: Int) -> Self {
        var result = self
        result.engine = engine.engineKind
        result.tracing = engine.tracing
        result.tracing.enableAOVExport = false
        result.samplesPerPixel = samplesPerPixel
        result.packet = packet
        return result
    }
}

extension SceneFilmSource {
    /// A render without the graph, through linear light. For regions and motion blur, which the engines' direct routes do not have.
    func png(_ request: FrameFilmRequest, packet: RenderPacket, cancelled: @Sendable () -> Bool) throws -> Data {
        var read = request
        if request.engine == .pathTracer {
            read.region = request.region?.grown(by: MetalPathTracer.displayReach(packet, width: request.width, height: request.height), width: request.width, height: request.height)
        }
        let film = try film(read, cancelled: cancelled)
        guard !cancelled() else { throw CancellationError() }
        return try png(film, packet: packet, transparent: request.isTransparent, region: request.region)
    }
}

extension RenderCancellationToken {
    /// Jobs expect their own error when the work stops early.
    func whileRunning<T>(_ work: () throws -> T) throws -> T {
        do {
            guard !isCancelled && !Task.isCancelled else { throw CancellationError() }
            return try work()
        } catch is CancellationError {
            throw RenderJobError.cancelled
        } catch PolyMetalError.noMetalDevice {
            throw RenderJobError.noMetalDevice
        }
    }
}
