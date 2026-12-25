import CoreGraphics
import Foundation
import Observation
import PolyCore
import PolyMetal

/// What the canvas needs from the document window.
@MainActor protocol CompositeHost: AnyObject {
    var compositeGraph: CompositeGraph? { get }
    /// What a render of this moment would show. Nil while the project cannot be rendered.
    var compositeShot: CompositeShot? { get }
    /// Stores the graph as one step to undo.
    func store(_ graph: CompositeGraph?) -> Bool
    func reportTransientError(_ message: String)
    /// False while an agent builds. Says so.
    func personMayEdit() -> Bool
}

/// Editing of the compositing graph. A slider changes a draft, which the picture follows at once. Letting go stores it as one step.
@MainActor @Observable final class CompositeSession {
    /// Why there is no picture, and what helps.
    struct Problem: Equatable {
        let message: String
        /// Realistic can show it.
        var needsRealistic = false
    }

    @ObservationIgnored weak var host: (any CompositeHost)?
    @ObservationIgnored private(set) var worker: CompositeWorker
    /// How long the controls rest before the picture is made in full size.
    @ObservationIgnored var rest = Duration.milliseconds(350)

    /// The graph while a change is on its way, and the stored one it began with.
    private var draft: (graph: CompositeGraph, base: CompositeGraph?)?
    /// The card whose result is shown instead of the finished picture.
    private(set) var shown: NodeID?
    /// A part of the plain shot that is shown instead.
    private(set) var peek: CompositePeek?
    /// Chosen for sources that the project does not know. They are remembered until the project closes.
    var files: [CompositeInput: CompositeFile] = [:]
    private(set) var isSaving = false
    /// Says when a reset of the graphics chip holds up the picture.
    let resetNotice = GraphicsResetNotice()
    private(set) var picture: CompositeMade?
    private(set) var isSharp = false
    private(set) var isWorking = false
    private(set) var problem: Problem?
    private(set) var pictures: [NodeID: CompositeMade] = [:]
    private(set) var looks: [CompositeLook: Result<CompositeMade, any Error>] = [:]
    /// The mask that takes the next clicks on the picture.
    var picking: NodeID?
    /// The person moved this card, which no file holds.
    var outputPlace: SIMD2<Double>?
    /// Where looks focus and haze starts.
    private(set) var distance: Double?

    /// The shot without any steps, for as long as there is no graph.
    @ObservationIgnored private var plain: CompositeGraph?
    @ObservationIgnored private var peeking: (peek: CompositePeek, graph: CompositeGraph)?
    @ObservationIgnored private var pending: CompositeJob?
    @ObservationIgnored private var quick: Task<Void, Never>?
    @ObservationIgnored private var full: Task<Void, Never>?
    @ObservationIgnored private var small: Task<Void, Never>?
    @ObservationIgnored private var looking: Task<Void, Never>?
    @ObservationIgnored private var streaming: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    /// What the present picture was made from. Moving a card or switching the graph on asks for the same picture again.
    private struct Origin: Equatable {
        let graph: CompositeGraph, scene: DocumentSnapshot, settings: RenderSettings
        let clip: ClipID?, camera: ObjectID?, tick: Int64
        let engine: RenderEngineKind, tracing: PathTracerSettings, samples: Int, isTransparent: Bool
        let showing: NodeID?, peek: CompositePeek?
        let files: [CompositeInput: UUID]

        init(_ job: CompositeJob, peek: CompositePeek?) {
            self.peek = peek
            files = job.files.mapValues(\.id)
            var graph = job.graph
            (graph.layout, graph.isActive) = (nil, nil)
            let shot = job.shot
            (self.graph, scene, settings) = (graph, CompositeFilmShelf.scene(of: shot.snapshot), shot.snapshot.renderSettings)
            (clip, camera, tick, engine, tracing, samples, isTransparent, showing) = (shot.clip, shot.camera, shot.tick, shot.engine, shot.tracing, shot.samples, shot.isTransparent, job.showing)
        }
    }
    @ObservationIgnored private var origin: Origin?
    /// Pictures shown so far. Measurements wait for it.
    @ObservationIgnored private(set) var shows = 0

    /// - Parameter usesMetal: The processor gives the same pictures without it, only later.
    init(films: any FrameFilmSource = SceneFilmSource(), usesMetal: Bool = true) { worker = CompositeWorker(films: films, usesMetal: usesMetal) }

    /// Pictures of the interface use films that are quick to make.
    func replaceFilms(_ films: any FrameFilmSource, usesMetal: Bool = true) { (worker, origin) = (CompositeWorker(films: films, usesMetal: usesMetal), nil) }

    var graph: CompositeGraph? {
        if let draft, draft.base == host?.compositeGraph { return draft.graph }
        return host?.compositeGraph
    }
    var hasDraft: Bool { draft != nil && draft?.base == host?.compositeGraph }

    // MARK: - Editing

    /// - Parameter phase: While a control is held the change stays a draft.
    @discardableResult
    func edit(_ phase: NodeEditPhase = .done, _ change: (inout CompositeGraph) throws -> Void) -> Bool {
        guard let host, var next = graph, host.personMayEdit() else { return false }
        do {
            try change(&next)
            try next.validateStructure()
        } catch {
            host.reportTransientError(error.localizedDescription)
            return false
        }
        streaming?.cancel()
        draft = (next, host.compositeGraph)
        refresh()
        switch phase {
        case .moving: break
        case .streaming:
            streaming = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(400))
                if !Task.isCancelled { self?.finish() }
            }
        case .done: return finish()
        }
        return true
    }

    /// Stores a change that is still on its way. Call it before saving and closing.
    @discardableResult func finish() -> Bool {
        streaming?.cancel()
        guard let host, let draft else { return true }
        self.draft = nil
        guard draft.base == host.compositeGraph, draft.graph != draft.base else { return true }
        let isStored = host.store(draft.graph)
        if !isStored { refresh() }
        return isStored
    }

    /// Undo while a change is on its way takes only that back.
    func stepBack() -> Bool {
        guard hasDraft, draft?.graph != draft?.base else { return false }
        streaming?.cancel()
        draft = nil
        refresh()
        return true
    }

    /// Starts with the plain shot. A graph that the artist makes is used in renders, or it would seem to do nothing.
    func begin() {
        guard let host, let shot = host.compositeShot else { return }
        var graph = CompositeGraph.starter(canvas: shot.canvas)
        graph.isActive = true
        graph.tidy(pictures: true)
        replace(with: graph)
    }

    func use(_ look: CompositeLook, objects: [ObjectID]) {
        guard let host, let shot = host.compositeShot else { return }
        do {
            var graph = try look.graph(canvas: shot.canvas, options: .init(distance: distance ?? 5, objects: objects))
            graph.isActive = self.graph?.isActive ?? true
            graph.tidy(pictures: true)
            replace(with: graph)
        } catch { host.reportTransientError(error.localizedDescription) }
    }

    func remove() { replace(with: nil) }

    func replace(with graph: CompositeGraph?) {
        peek = nil
        (draft, shown, picking, outputPlace) = (nil, nil, nil, nil)
        if host?.store(graph) == true { refresh() }
    }

    func setActive(_ on: Bool) { edit { $0.isActive = on } }

    // MARK: - Showing

    func show(_ node: NodeID?) {
        shown = node == CompositeGraph.outputCard ? nil : node
        peek = nil
        refresh()
    }

    /// Shows a part of the plain shot. The cards stay as they are.
    func show(_ part: CompositePeek) {
        (peek, shown) = (part, nil)
        refresh()
    }

    /// The cards, and what the large picture shows.
    private func jobs(_ shot: CompositeShot) -> (cards: CompositeJob, picture: CompositeJob)? {
        guard let graph = graph ?? plain else { return nil }
        let cards = CompositeJob(graph: graph, shot: shot, showing: shown, files: files)
        guard let peek else { return (cards, cards) }
        if peeking?.peek != peek || peeking?.graph.canvas != shot.canvas { peeking = (peek, peek.graph(canvas: shot.canvas)) }
        let plain = peeking!.graph
        return (cards, CompositeJob(graph: plain, shot: shot, showing: plain.nodes[0].id))
    }

    /// Writes the picture that is shown now, in full size.
    func save(to url: URL) async throws {
        guard !isSaving, let shot = host?.compositeShot, let job = jobs(shot)?.picture else { throw CompositeError("There is no picture to save yet.") }
        isSaving = true
        let listener = resetNotice.begin()
        defer {
            isSaving = false
            resetNotice.end()
        }
        try await Task.detached(priority: .userInitiated) { [worker] in
            try await GraphicsResetReport.listening(listener) { try await worker.save(job, to: url) }
        }.value
    }

    func open() {
        isOpen = true
        refresh()
    }

    func close() {
        finish()
        isOpen = false
        picking = nil
        for task in [quick, full, small, looking] { task?.cancel() }
        (quick, full, small, looking, pending, origin) = (nil, nil, nil, nil, nil, nil)
        (picture, pictures, isWorking) = (nil, [:], false)
        resetNotice.end()
    }

    /// Makes the picture again after any change. A quick one follows the controls, the full one comes once they rest.
    /// - Parameter again: Also when nothing changed, after something went wrong.
    func refresh(again: Bool = false) {
        guard isOpen, let host else { return }
        // Before there are cards, the plain shot is on show.
        guard let shot = host.compositeShot else {
            // Work on the shot that is gone must not bring its picture back.
            for task in [quick, full, small, looking] { task?.cancel() }
            (quick, full, small, looking, pending, origin, problem) = (nil, nil, nil, nil, nil, nil, nil)
            (picture, pictures, isWorking) = (nil, [:], false)
            resetNotice.end()
            return
        }
        if graph == nil {
            if plain?.canvas != shot.canvas { plain = .starter(canvas: shot.canvas) }
            pictures = [:]
        }
        guard let graph = graph ?? plain else { return }
        if let shown, graph.node(shown) == nil { self.shown = nil }
        if let picking, graph.node(picking) == nil { self.picking = nil }
        guard let (cards, job) = jobs(shot) else { return }
        let wanted = Origin(cards, peek: peek)
        guard again || wanted != origin else { return }
        origin = wanted
        full?.cancel()
        pending = job
        isWorking = true
        if quick == nil {
            quick = Task { [weak self] in
                while let self, let next = self.pending, !Task.isCancelled {
                    self.pending = nil
                    await self.make(next)
                }
                if !Task.isCancelled { self?.quick = nil }
            }
        }
        full = Task { [weak self, rest] in
            try? await Task.sleep(for: rest)
            await self?.quick?.value
            guard let self, !Task.isCancelled else { return }
            // Cards that do not need what is missing go on working.
            if self.graph != nil { self.drawCards(cards) }
            guard self.problem == nil else { return self.isWorking = false }
            var sharp = job
            sharp.isDraft = false
            await self.make(sharp)
        }
    }

    private func make(_ job: CompositeJob) async {
        let result: Result<CompositeMade, any Error>
        let listener = resetNotice.begin()
        let task = Task.detached(priority: .userInitiated) { [worker] in try await GraphicsResetReport.listening(listener) { try await worker.render(job) } }
        do { result = .success(try await task.cancellableValue) } catch { result = .failure(error) }
        // A picture that was cancelled leaves the notice to the one after it.
        guard !Task.isCancelled else { return }
        resetNotice.end()
        switch result {
        case .success(let made):
            (picture, problem, isSharp) = (made, nil, !job.isDraft)
            shows += 1
        case .failure(is CancellationError): return
        case .failure(let error): problem = Self.problem(error, job)
        }
        if !job.isDraft || problem != nil { isWorking = false }
    }

    static func problem(_ error: any Error, _ job: CompositeJob) -> Problem {
        let message = error.localizedDescription
        return Problem(message: message, needsRealistic: job.shot.engine != .pathTracer && message.contains("Realistic"))
    }

    private func drawCards(_ job: CompositeJob) {
        small?.cancel()
        small = Task { [weak self, worker] in
            let task = Task.detached(priority: .utility) { try await worker.pictures(job) }
            let made = try? await task.cancellableValue
            guard !Task.isCancelled, let made else { return }
            self?.pictures = made
        }
    }

    /// Draws every look on the present shot.
    func drawLooks(objects: [ObjectID]) {
        guard let shot = host?.compositeShot else { return }
        looking?.cancel()
        looking = Task { [weak self, worker] in
            // The subject is what was chosen, or whatever is in the middle of the picture.
            let distance = await worker.distance(to: objects, in: shot)
            guard !Task.isCancelled else { return }
            self?.distance = distance
            await worker.looks(shot, options: .init(distance: distance ?? 5, objects: objects)) { look, result in self?.looks[look] = result }
        }
    }

    // MARK: - Choosing by clicking the picture

    func pick(at point: SIMD2<Double>) async {
        guard let id = picking, let shot = host?.compositeShot, let graph, case .effect(let effect)? = graph.node(id)?.operation else { return }
        guard let hit = await worker.pick(point, in: shot) else { host?.reportTransientError("There is nothing at that spot. Click an object in the picture."); return }
        edit { try $0.toggleTarget(hit.target(for: effect), on: id) }
    }
}

private extension Task where Failure == any Error {
    /// Waits for the work and passes a cancellation on to it.
    var cancellableValue: Success {
        get async throws { try await withTaskCancellationHandler { try await value } onCancel: { cancel() } }
    }
}
