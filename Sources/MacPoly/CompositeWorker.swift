import CoreGraphics
import Foundation
import ImageIO
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// The shot that the canvas works on: what a render of this moment would show.
struct CompositeShot: Sendable {
    var snapshot: DocumentSnapshot
    var clip: ClipID?
    var tick: Int64 = 0
    var camera: ObjectID?
    var width, height: Int
    var engine: RenderEngineKind
    var tracing = PathTracerSettings()
    /// Edge smoothing of Quick, 1 or 4.
    var samples = 4
    var isTransparent = false

    func request(_ canvas: CompositeCanvas, engine: RenderEngineKind, tracing: PathTracerSettings, isDraft: Bool) -> FrameFilmRequest {
        var request = FrameFilmRequest(snapshot: snapshot, clip: clip, tick: tick, camera: camera, width: canvas.width, height: canvas.height, engine: engine, tracing: tracing,
                                       isTransparent: isTransparent)
        request.quality = isDraft ? .viewport : .full
        request.samplesPerPixel = samples > 1 ? 4 : 1
        return request
    }

    var canvas: CompositeCanvas { CompositeCanvas(width: width, height: height) }
    var scene: FrameFilmRequest { request(canvas, engine: engine, tracing: tracing, isDraft: false) }

    /// A size with the shape of the shot and no side longer than `limit`.
    func size(limit: Int) -> CompositeCanvas {
        let scale = min(1, Double(limit) / Double(max(width, height)))
        return CompositeCanvas(width: max(1, Int((Double(width) * scale).rounded())), height: max(1, Int((Double(height) * scale).rounded())))
    }
}

struct CompositeJob: Sendable {
    var graph: CompositeGraph
    var shot: CompositeShot
    /// The card whose result is shown. Nil shows the finished picture.
    var showing: NodeID?
    /// A smaller picture that is quick to make.
    var isDraft = true
    /// Files for the sources that the project does not know.
    var files: [CompositeInput: CompositeFile] = [:]
}

struct CompositeMade: @unchecked Sendable {
    let image: CGImage
    let canvas: CompositeCanvas
}

/// Keeps the renders that a graph reads. They are made again only when the scene or a source changes, never because of the graph.
actor CompositeFilmShelf {
    private struct Key: Hashable {
        let source: CompositeSource?, name: String
        let offset, width, height: Int
        let tick: Int64
        let clip: ClipID?, camera: ObjectID?
        let engine: RenderEngineKind
        let tracing: PathTracerSettings
        let samples: Int
        let isTransparent, isDraft: Bool
        /// Masks are rendered on their own, so that choosing another object does not trace the picture again.
        let mask: CompositeMaskRequest?
    }

    private struct Entry {
        let key: Key
        let passes: Set<String>
        let id: String
        let task: Task<LinearFilm, any Error>
        var used: Int
    }

    private let films: any FrameFilmSource
    private var scene: DocumentSnapshot?
    private var entries: [Entry] = []
    private var clock = 0
    /// How many films were asked for. Tests hold it against the edits they made.
    private(set) var made = 0
    /// Files at the sizes that were needed last.
    private var sized: [(id: UUID, canvas: CompositeCanvas, film: LinearFilm)] = []
    /// Room for 12 pictures of 4K with depth.
    private static let most = 12

    init(films: any FrameFilmSource) { self.films = films }

    /// The parts of a project that a render shows.
    static func scene(of snapshot: DocumentSnapshot) -> DocumentSnapshot {
        var scene = snapshot
        (scene.compositeGraph, scene.revision, scene.generation, scene.name) = (nil, 0, 0, "")
        // The size, frame and camera of the shot are part of the key.
        scene.renderSettings = RenderSettings()
        return scene
    }

    func films(_ wanted: [CompositeRequirement], shot: CompositeShot, canvas: CompositeCanvas, tracing: PathTracerSettings, isDraft: Bool,
               files: [CompositeInput: CompositeFile] = [:]) async throws
        -> (films: [CompositeInput: LinearFilm], identities: [CompositeInput: String]) {
        let now = Self.scene(of: shot.snapshot)
        if let scene, scene != now {
            for entry in entries { entry.task.cancel() }
            entries = []
        }
        scene = now
        var found: [(CompositeInput, Entry)] = []
        var result: [CompositeInput: LinearFilm] = [:], names: [CompositeInput: String] = [:]
        for need in wanted {
            let input = CompositeInput(need.source, frameOffset: need.frameOffset)
            if need.binding == nil {
                guard let file = files[input] else { throw CompositeError("The file ‘\(need.source)’ is missing. Choose it on its card.") }
                guard need.masks.isEmpty else { throw CompositeError("A mask of objects or materials needs a render. Choose one under Reads on its card.") }
                for pass in need.passes where !file.parts.contains(where: { $0.pass == pass }) {
                    throw CompositeError("‘\(file.name)’ has no part called ‘\(pass)’. Choose another under Shows on its card, or another file.")
                }
                (result[input], names[input]) = (film(file, canvas), "file-\(file.id)-\(canvas.width)x\(canvas.height)")
                continue
            }
            if !need.passes.isEmpty { found.append((input, entry(need, passes: need.passes, mask: nil, shot, canvas, tracing, isDraft))) }
            for mask in need.masks { found.append((input, entry(need, passes: [], mask: mask, shot, canvas, tracing, isDraft))) }
        }
        while entries.count > Self.most, let oldest = entries.indices.min(by: { entries[$0].used < entries[$1].used }) { entries.remove(at: oldest) }
        for (input, entry) in found {
            do {
                let film = try await entry.task.value
                if result[input] == nil { result[input] = film } else { result[input]?.channels.merge(film.channels) { old, _ in old } }
            } catch {
                // A film that failed is tried again the next time.
                entries.removeAll { $0.id == entry.id }
                throw error
            }
            names[input, default: ""] += "." + entry.id
        }
        return (result, names)
    }

    private func film(_ file: CompositeFile, _ canvas: CompositeCanvas) -> LinearFilm {
        if let known = sized.first(where: { $0.id == file.id && $0.canvas == canvas }) { return known.film }
        let film = file.film(for: canvas)
        if sized.count >= 6 { sized.removeFirst() }
        sized.append((file.id, canvas, film))
        return film
    }

    private func entry(_ need: CompositeRequirement, passes: Set<String>, mask: CompositeMaskRequest?, _ shot: CompositeShot, _ canvas: CompositeCanvas,
                       _ tracing: PathTracerSettings, _ isDraft: Bool) -> Entry {
        // Coverage needs no light. A plain picture under it is quick, unless the edges have to be blurred like those of the render.
        let engine = mask != nil && tracing.motionBlurShutter == 0 && tracing.apertureFStop == 0 ? .raster : shot.engine
        let key = Key(source: need.binding, name: need.binding == nil ? need.source : "", offset: need.frameOffset, width: canvas.width, height: canvas.height, tick: shot.tick,
                      clip: shot.clip, camera: shot.camera, engine: engine, tracing: tracing, samples: shot.samples, isTransparent: shot.isTransparent, isDraft: isDraft, mask: mask)
        clock += 1
        let old = entries.firstIndex { $0.key == key }
        if let old, passes.isSubset(of: entries[old].passes) {
            entries[old].used = clock
            return entries[old]
        }
        var request = need
        (request.passes, request.masks) = (passes.union(["Combined"]), mask.map { [$0] } ?? [])
        // One render with everything instead of one for each pass.
        if let old, case .render = need.binding { request.passes.formUnion(entries[old].passes) }
        let base = shot.request(canvas, engine: engine, tracing: tracing, isDraft: isDraft)
        made += 1
        // Whoever waits for this film hears when a reset of the graphics chip holds it up.
        let work = GraphicsResetReport.carried { [films, request] (_: Void) in
            let result = try CompositeFilms.gather([request], base: base, from: films, cancelled: { Task.isCancelled })
            guard let film = result.values.first else { throw CompositeError("The render of ‘\(request.source)’ did not finish.") }
            return film
        }
        let task = Task.detached(priority: .userInitiated) { try work(()) }
        let entry = Entry(key: key, passes: request.passes, id: "\(made)", task: task, used: clock)
        if let old { entries[old] = entry } else { entries.append(entry) }
        return entry
    }
}

/// Makes the pictures of the canvas away from the main thread.
final class CompositeWorker: Sendable {
    static let draftSide = 960
    /// Larger screens do not exist, and a film of this size with depth already takes 300 MB.
    static let fullSide = 4096
    static let card = 272

    let shelf: CompositeFilmShelf
    private let processor: CompositeProcessor
    private let small: CompositeProcessor
    /// Makes the full picture exactly like a render. Without Metal the display step of the drafts has to do.
    private let finisher: CompositeRenderer?
    private let evaluator: SceneEvaluator

    init(films: any FrameFilmSource, usesMetal: Bool) {
        shelf = CompositeFilmShelf(films: films)
        let evaluator = SceneEvaluator()
        self.evaluator = evaluator
        finisher = usesMetal ? CompositeRenderer(films: films, resolve: films as? SceneFilmSource ?? SceneFilmSource(evaluator: evaluator), evaluator: evaluator) : nil
        // Without Metal the CPU gives the same result, only slower.
        processor = CompositeProcessor(kernel: usesMetal ? try? MetalCompositeKernel() : nil)
        small = CompositeProcessor(cacheBytes: 48 << 20)
    }

    private func tracing(_ job: CompositeJob) -> PathTracerSettings {
        var settings = job.shot.tracing
        settings.enableAOVExport = false
        if job.isDraft { settings.samplesPerPixel = min(settings.samplesPerPixel, 16) }
        return settings
    }

    /// Masks, distances and so on are shown without the tone mapping of the scene.
    private static func look(_ graph: CompositeGraph, _ node: NodeID, _ scene: DocumentSnapshot) -> CompositeDisplay.Look? {
        guard graph.node(node)?.operation.socket == .color else { return nil }
        // A color profile of the project applies either way, as it does in files.
        return graph.displayTone == .file && scene.filmColor == nil ? nil : .init(scene)
    }

    func render(_ job: CompositeJob) async throws -> CompositeMade {
        let canvas = job.shot.size(limit: job.isDraft ? Self.draftSide : Self.fullSide)
        let node = job.showing ?? job.graph.outputs[0].node
        let resolution = try job.graph.resolution(for: canvas, showing: node)
        let (films, names) = try await shelf.films(resolution.requirements, shot: job.shot, canvas: canvas, tracing: tracing(job), isDraft: job.isDraft, files: job.files)
        try Task.checkCancellation()
        if !job.isDraft, let finisher {
            let request = job.shot.request(canvas, engine: job.shot.engine, tracing: tracing(job), isDraft: false)
            let data = try finisher.png(job.graph, of: request, showing: job.showing, inputs: films, cancelled: { Task.isCancelled })
            guard let source = CGImageSourceCreateWithData(data as CFData, nil),
                  let image = CGImageSourceCreateImageAtIndex(source, 0, [kCGImageSourceShouldCacheImmediately: true] as CFDictionary) else { throw CompositeError("The picture could not be shown.") }
            return CompositeMade(image: image, canvas: canvas)
        }
        let tile = try processor.render(graph: job.graph, frame: frame(job.shot), inputs: films, showing: node, canvas: canvas, tileSize: 1024, identities: names,
                                        cancelled: { Task.isCancelled })
        guard let image = CompositeDisplay.image(tile, look: Self.look(job.graph, node, job.shot.snapshot)) else { throw CompositeError("The picture could not be shown.") }
        return CompositeMade(image: image, canvas: canvas)
    }

    /// Writes what is shown, in the size of the shot. PNG looks as on the screen. EXR holds linear light, or the plain values of distances and directions.
    func save(_ job: CompositeJob, to url: URL) async throws {
        guard let finisher else { throw CompositeError("Saving the picture needs a graphics processor.") }
        var job = job
        job.isDraft = false
        let canvas = job.shot.canvas, node = job.showing ?? job.graph.outputs[0].node, tracing = tracing(job)
        let resolution = try job.graph.resolution(for: canvas, showing: node)
        let films = try await shelf.films(resolution.requirements, shot: job.shot, canvas: canvas, tracing: tracing, isDraft: false, files: job.files).films
        let request = job.shot.request(canvas, engine: job.shot.engine, tracing: tracing, isDraft: false)
        guard url.pathExtension.lowercased() == "exr" else {
            return try finisher.png(job.graph, of: request, showing: job.showing, inputs: films).write(to: url, options: .atomic)
        }
        var film: LinearFilm
        if case .input(let read)? = job.graph.node(node)?.operation, read.socket != .color, let source = films[CompositeInput(read.source, frameOffset: read.frameOffset)] {
            let prefix = [read.layer, read.pass].filter { !$0.isEmpty }.map { $0 + "." }.joined()
            film = source
            film.channels = source.channels.filter { $0.key.hasPrefix(prefix) && !$0.key.dropFirst(prefix.count).contains(".") }
        } else {
            film = try finisher.film(job.graph, of: request, showing: job.showing, inputs: films)
            film.channels = film.channels.filter { $0.key.hasPrefix("ViewLayer.Combined.") }
        }
        try CompositeIO.write(film, to: url, color: job.shot.snapshot.filmColor)
    }

    private func frame(_ shot: CompositeShot) -> Int {
        shot.clip.flatMap { shot.snapshot.clips[$0] }.map { $0.nearestFrame(atTick: shot.tick) } ?? TimeClock.nearestFrame(forTicks: shot.tick, fps: 24)
    }

    private func smallFilms(_ requirements: [CompositeRequirement], _ job: CompositeJob, _ canvas: CompositeCanvas) async throws
        -> (films: [CompositeInput: LinearFilm], identities: [CompositeInput: String]) {
        var draft = job
        draft.isDraft = true
        var (films, names) = try await shelf.films(requirements, shot: job.shot, canvas: job.shot.size(limit: Self.draftSide), tracing: tracing(draft), isDraft: true, files: job.files)
        for (input, film) in films {
            films[input] = CompositeDisplay.small(film, width: canvas.width, height: canvas.height)
            names[input] = (names[input] ?? "") + ".small"
        }
        return (films, names)
    }

    /// A small picture of what every card makes.
    func pictures(_ job: CompositeJob) async throws -> [NodeID: CompositeMade] {
        let canvas = job.shot.size(limit: Self.card)
        var made: [NodeID: CompositeMade] = [:]
        // The finished picture first, so that all it needs comes from one render.
        for node in [job.graph.outputs[0].node] + job.graph.nodes.map(\.id) where made[node] == nil {
            try Task.checkCancellation()
            // A card that cannot be shown yet, such as a mask that needs Realistic, keeps its symbol.
            guard let resolution = try? job.graph.resolution(for: canvas, showing: node),
                  let (films, names) = try? await smallFilms(resolution.requirements, job, canvas),
                  let tile = try? small.render(graph: job.graph, frame: frame(job.shot), inputs: films, showing: node, canvas: canvas, tileSize: Self.card, identities: names,
                                               cancelled: { Task.isCancelled }),
                  let image = CompositeDisplay.image(tile, look: Self.look(job.graph, node, job.shot.snapshot)) else { continue }
            made[node] = CompositeMade(image: image, canvas: canvas)
        }
        return made
    }

    /// Each look on the artist's own shot, or why it cannot be shown.
    func looks(_ shot: CompositeShot, options: CompositeLook.Options, each: @MainActor @Sendable (CompositeLook, Result<CompositeMade, any Error>) -> Void) async {
        for look in CompositeLook.allCases {
            guard !Task.isCancelled else { return }
            let result: Result<CompositeMade, any Error>
            do {
                let canvas = shot.size(limit: Self.card), graph = try look.graph(canvas: shot.canvas, options: options)
                let job = CompositeJob(graph: graph, shot: shot), resolution = try graph.resolution(for: canvas)
                let (films, names) = try await smallFilms(resolution.requirements, job, canvas)
                let tile = try small.render(graph: graph, frame: frame(shot), inputs: films, showing: graph.outputs[0].node, canvas: canvas, tileSize: Self.card, identities: names)
                guard let image = CompositeDisplay.image(tile, look: .init(shot.snapshot)) else { throw CompositeError("The picture could not be shown.") }
                result = .success(CompositeMade(image: image, canvas: canvas))
            } catch { result = .failure(error) }
            guard !Task.isCancelled else { return }
            await each(look, result)
        }
    }

    /// The object and material under a point of the picture, from 0 to 1 across and down.
    func pick(_ point: SIMD2<Double>, in shot: CompositeShot) async -> CompositeSpot? { shot.scene.spot(at: point, evaluator: evaluator) }

    /// How far the nearest of these objects is, or whatever lies in the middle of the picture.
    func distance(to objects: [ObjectID], in shot: CompositeShot) async -> Double? { shot.scene.subjectDistance(objects, evaluator: evaluator) }
}
