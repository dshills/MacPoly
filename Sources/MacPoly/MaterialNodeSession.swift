import CoreGraphics
import Observation
import PolyCore
import PolyEvaluation
import SwiftUI

/// Keeps materials up to date with their nodes. An edit shows in the editor at once, its images are made beside the
/// interface, and the finished result becomes one undo step. Until then the document itself does not change: the
/// canvas borrows the quick result, so nothing else has to wait and nothing unfinished can be saved.
@MainActor
@Observable
final class MaterialNodeSession {
    typealias Phase = NodeEditPhase

    /// Changes that are not in the document yet.
    struct Draft {
        var graph: ShaderNodeGraph
        /// What the document held when the draft began.
        var base: ShaderNodeGraph?
        var label: String
        /// Edits that belong to the same undo step, such as a new image.
        var setup: [DocumentCommand] = []
        var unwrap = false
        /// Makes the images even when the nodes are the same as before.
        var again = false
        var moving = false
        /// Said once the change is in the document.
        var notes: [String] = []
        var problem: String?
        var needsUnwrap = false
        /// When the artist last changed it, to undo things in the order they were done.
        var order = 0
        var revision: UInt64 = 0

        func makes(_ id: MaterialID) -> Bool { setup.contains { if case .createMaterial(let made) = $0 { made.id == id } else { false } } }
    }

    private struct Job {
        let serial: Int
        let quick: Bool
        let task: Task<MaterialNodeBaker.Result, any Error>
    }

    @ObservationIgnored weak var editor: DocumentEditorState?
    private(set) var drafts: [MaterialID: Draft] = [:]
    /// Materials whose images are being made.
    private(set) var working: Set<MaterialID> = []
    private(set) var notes: [MaterialID: [String]] = [:]
    private(set) var pictures: [MaterialID: [NodeID: CGImage]] = [:]
    private var drawing: Set<MaterialID> = []
    /// A ready material was picked and its shape is being looked at.
    var isChoosing = false
    private(set) var surfaces: [MaterialID: MaterialNodeBaker.SurfaceState] = [:]

    @ObservationIgnored private var jobs: [MaterialID: Job] = [:]
    @ObservationIgnored private var looks: [MaterialID: MaterialNodeBaker.Result] = [:]
    @ObservationIgnored private var pauses: [MaterialID: Task<Void, Never>] = [:]
    @ObservationIgnored private var wanted: [MaterialID: ShaderNodeGraph] = [:]
    @ObservationIgnored private var painter: Task<Void, Never>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var orders = 0
    @ObservationIgnored private var isClosed = false
    @ObservationIgnored private let evaluator = SceneEvaluator(particles: .hidden)
    static let quickSize = 256

    /// The draft that is newer than everything in the document, which is what Undo takes back first.
    private var newest: MaterialID? {
        guard let now = editor?.committedSnapshot.revision else { return nil }
        return drafts.filter { $0.value.revision == now }.max { $0.value.order < $1.value.order }?.key
    }
    var hasDrafts: Bool { newest != nil }
    /// A new material is on its way into the project.
    var isMaking: Bool { drafts.contains { $0.value.makes($0.key) } }
    /// True while an edit is on its way into the document.
    var isBusy: Bool { isChoosing || !working.isEmpty || drafts.values.contains { $0.problem == nil } }

    /// A change the project would lose if it closed now.
    var hasUnfinished: Bool { isBusy || !drafts.isEmpty }

    /// Materials with a change that is not in the document.
    var unfinishedNames: [String] {
        drafts.keys.map { editor?.committedSnapshot.materials[$0]?.name ?? "New Material" }.sorted()
    }

    /// The nodes as the artist last left them.
    func graph(for id: MaterialID) -> ShaderNodeGraph? {
        drafts[id]?.graph ?? editor?.snapshot.materials[id]?.shaderGraph
    }

    /// The images of the project and those a draft is about to add.
    func images(for id: MaterialID) -> [ImageID: PolyCore.ImageResource] {
        var all = editor?.snapshot.images ?? [:]
        for case .addImage(let image) in drafts[id]?.setup ?? [] { all[image.id] = image }
        return all
    }

    // MARK: - Editing

    func edit(_ id: MaterialID, label: String = "Edit Material Nodes", phase: Phase = .done, _ change: (inout ShaderNodeGraph) -> Void) {
        guard var graph = graph(for: id) else { return }
        change(&graph)
        apply(graph, to: id, label: label, phase: phase)
    }

    /// - Parameters:
    ///   - setup: Edits that go before this one in the same undo step.
    ///   - unwrap: Allows a new UV map on the object that the pattern follows.
    ///   - again: Makes the images again although the nodes are the same.
    func apply(_ graph: ShaderNodeGraph, to id: MaterialID, label: String = "Edit Material Nodes", phase: Phase = .done,
               setup: [DocumentCommand] = [], unwrap: Bool = false, again: Bool = false, notes: [String] = []) {
        guard let editor, !isClosed else { return }
        guard !editor.committedSnapshot.isReadOnly else { return editor.reportTransientError("This project is read-only.") }
        let stored = editor.committedSnapshot.materials[id]?.shaderGraph
        let extra = !setup.isEmpty || unwrap || again
        if drafts[id] == nil, !extra, phase == .done, let stored, stored.recipe == graph.recipe {
            if stored != graph { place(graph, on: id, in: editor) }
            return
        }
        let same = drafts[id]?.graph.recipe == graph.recipe
        var draft = drafts[id] ?? Draft(graph: graph, base: stored, label: label)
        let wasMoving = draft.moving
        draft.graph = graph
        draft.label = label
        draft.setup += setup
        draft.unwrap = draft.unwrap || unwrap
        draft.again = draft.again || again
        draft.notes += notes
        draft.moving = phase != .done
        orders += 1
        (draft.order, draft.revision) = (orders, editor.committedSnapshot.revision)
        if !same || extra { (draft.problem, draft.needsUnwrap) = (nil, false) }
        drafts[id] = draft

        pauses.removeValue(forKey: id)?.cancel()
        if phase == .streaming {
            pauses[id] = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(450))
                guard !Task.isCancelled else { return }
                self?.finishMoving(id)
            }
        }
        // Moving a card changes nothing that a running or failed job depends on.
        if same, !extra, draft.moving == wasMoving, jobs[id] != nil || draft.problem != nil { return }
        run(id)
    }

    /// The end of a drag whose control went away before it could say so.
    func finishMoving(_ id: MaterialID) {
        pauses.removeValue(forKey: id)?.cancel()
        guard drafts[id]?.moving == true else { return }
        drafts[id]?.moving = false
        run(id)
    }

    func finishMoving() { for id in Array(drafts.keys) { finishMoving(id) } }

    /// Tries a draft once more after its reason to fail may have gone.
    func retry(_ id: MaterialID, unwrap: Bool = false) {
        guard drafts[id] != nil else { return }
        drafts[id]?.problem = nil
        drafts[id]?.needsUnwrap = false
        if unwrap { drafts[id]?.unwrap = true }
        run(id)
    }

    /// Makes the images again for the present shape.
    func refresh(_ id: MaterialID, unwrap: Bool = false) {
        guard let graph = graph(for: id) else { return }
        apply(graph, to: id, label: "Update Material Nodes", unwrap: unwrap, again: true)
    }

    func discard(_ id: MaterialID) {
        stop(id)
        drafts[id] = nil
        if looks.removeValue(forKey: id) != nil { editor?.reevaluateScene() }
    }

    func discardAll() { for id in Array(drafts.keys) { discard(id) } }

    /// Undo takes back edits that are not in the document yet before it touches the document.
    func stepBack() -> Bool {
        guard let newest else { return false }
        discard(newest)
        return true
    }

    func linkColor(from source: MaterialID, to target: MaterialID) {
        guard let editor, !isClosed, !hasUnfinished else { return }
        let scene = editor.committedSnapshot
        isChoosing = true
        Task { [weak self] in
            let command = await Task.detached(priority: .userInitiated) {
                Swift.Result { try MaterialNodeBaker.linkColor(from: source, to: target, in: scene) }
            }.value
            guard let self else { return }
            self.isChoosing = false
            guard !self.isClosed, let editor = self.editor else { return }
            guard editor.committedSnapshot.revision == scene.revision, !self.hasUnfinished else {
                return editor.reportTransientError("The project changed. Link the colors again.")
            }
            do {
                if editor.commit(try command.get()) {
                    editor.statusBannerMessage = "Colors linked. Edit either material to change both."
                }
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    func unlinkColor(_ id: MaterialID) {
        guard let editor, !isClosed, !hasUnfinished else { return }
        do {
            _ = editor.commit(try MaterialNodeBaker.unlinkColor(id, in: editor.committedSnapshot))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Takes the nodes away and keeps what they made as ordinary images.
    func removeNodes(from id: MaterialID) {
        Task { [weak self] in
            await self?.settled()
            guard let self, let editor, let graph = editor.committedSnapshot.materials[id]?.shaderGraph else { return }
            discard(id)
            guard graph.program == nil else { return editor.setShaderGraph(nil, for: id) }
            let snapshot = editor.committedSnapshot
            let made = await Task.detached(priority: .userInitiated) { Swift.Result { try MaterialNodeBaker.detach(id, in: snapshot) } }.value
            guard editor.committedSnapshot.materials[id] == snapshot.materials[id] else {
                return editor.reportTransientError("The material changed. Remove the nodes again.")
            }
            do {
                if editor.commit(try made.get()) { editor.statusBannerMessage = "The nodes are gone. Their images stay." }
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    /// Waits until every edit is in the document or has failed. An open preview or paint stroke can hold edits back,
    /// so a caller that must go on sets a limit.
    func settled(within limit: Duration = .seconds(120)) async {
        finishMoving()
        let end = ContinuousClock.now + limit
        while isBusy, !isClosed, ContinuousClock.now < end { try? await Task.sleep(for: .milliseconds(25)) }
    }

    func close() {
        isClosed = true
        for id in Array(jobs.keys) { stop(id) }
        for pause in pauses.values { pause.cancel() }
        painter?.cancel()
        pauses = [:]
        drafts = [:]
        looks = [:]
        wanted = [:]
        working = []
    }

    /// Lends the canvas the quick result of a change that is still being made.
    func show(in scene: inout DocumentSnapshot) {
        for (id, look) in looks where scene.materials[id] != nil {
            for result in [look] + look.linked where scene.materials[result.material.id] != nil {
                for image in result.images { scene.images[image.id] = image }
                scene.materials[result.material.id] = result.material
            }
        }
    }

    // MARK: - Work

    private func stop(_ id: MaterialID) {
        jobs.removeValue(forKey: id)?.task.cancel()
        pauses.removeValue(forKey: id)?.cancel()
        working.remove(id)
    }

    private func run(_ id: MaterialID) {
        guard let editor, let draft = drafts[id] else { return }
        if draft.moving {
            // A quick job always finishes, or a steady drag would never show anything.
            if jobs[id]?.quick == true { return }
        } else if draft.setup.isEmpty, !draft.unwrap, !draft.again,
                  let stored = editor.committedSnapshot.materials[id]?.shaderGraph, stored.maps != nil, stored.recipe == draft.graph.recipe {
            // Back where it started, so there is nothing to undo.
            discard(id)
            if stored != draft.graph { place(draft.graph, on: id, in: editor) }
            return
        }
        start(id, quick: draft.moving)
    }

    private func start(_ id: MaterialID, quick: Bool) {
        guard let editor, let draft = drafts[id] else { return }
        jobs[id]?.task.cancel()
        serial += 1
        let serial = serial, scene = editor.committedSnapshot, evaluator = evaluator
        let size = quick ? min(Self.quickSize, draft.graph.maps?.resolution ?? Self.quickSize) : nil
        let task = Task.detached(priority: .userInitiated) {
            var scene = scene
            if !draft.setup.isEmpty {
                scene = try DocumentReducer.apply(command: .batch(commands: draft.setup, label: draft.label), to: scene,
                                                  selection: SelectionState()).get().snapshot
            }
            try Task.checkCancellation()
            return try MaterialNodeBaker.bake(draft.graph, for: id, in: scene, resolution: size, unwrap: draft.unwrap && !quick, evaluator: evaluator)
        }
        jobs[id] = Job(serial: serial, quick: quick, task: task)
        working.insert(id)
        Task { [weak self] in
            let result = await task.result
            // Another tool may hold the document for a moment. The result waits for it.
            while !quick, let self, let editor = self.editor, self.jobs[id]?.serial == serial, editor.hasActivePreview || editor.activePaintStroke != nil {
                try? await Task.sleep(for: .milliseconds(150))
            }
            guard let self, self.jobs[id]?.serial == serial else { return }
            self.jobs[id] = nil
            self.working.remove(id)
            if quick { self.showQuick(result, for: id, from: draft.graph) } else { self.finish(result, for: id, from: draft.graph, in: scene) }
        }
    }

    private func showQuick(_ result: Swift.Result<MaterialNodeBaker.Result, any Error>, for id: MaterialID, from graph: ShaderNodeGraph) {
        guard let editor, let draft = drafts[id] else { return }
        switch result {
        case .success(let made):
            looks[id] = made
            drafts[id]?.problem = nil
            editor.reevaluateScene()
        case .failure(let error): fail(id, error)
        }
        if draft.graph.recipe != graph.recipe { run(id) }
    }

    private func finish(_ result: Swift.Result<MaterialNodeBaker.Result, any Error>, for id: MaterialID, from graph: ShaderNodeGraph,
                        in scene: DocumentSnapshot) {
        guard let editor, let draft = drafts[id] else { return }
        let now = editor.committedSnapshot
        guard now.materials[id] != nil || draft.makes(id) else { return discard(id) }
        if now.revision != scene.revision, !scene.gives(sameNodesAs: now, for: id, graph: graph) {
            // Something else changed first. Put this edit on top of it and make the images again.
            let theirs = now.materials[id]?.shaderGraph
            if theirs?.recipe != draft.base?.recipe {
                guard let theirs, theirs.program == nil else { return discard(id) }
                if let base = draft.base { drafts[id]?.graph = draft.graph.rebased(from: base, onto: theirs) }
            }
            drafts[id]?.base = theirs
            return start(id, quick: false)
        }
        do {
            let made = try result.get()
            var material = made.material
            // Cards may have moved while the images were made.
            let maps = material.shaderGraph?.maps
            material.shaderGraph = draft.graph
            material.shaderGraph?.maps = maps
            let linked = made.linked.map { $0.command(label: draft.label) }
            let main = DocumentCommand.setMaterialNodes(material: material, images: made.images, label: draft.label)
            let edits = draft.setup + [made.unwrap].compactMap { $0 } + [main] + linked
            let becameLive = draft.base?.maps == nil
            drafts[id] = nil
            let look = looks.removeValue(forKey: id)
            guard editor.commit(edits.count == 1 ? edits[0] : .batch(commands: edits, label: draft.label)) else {
                // The document has already said why.
                if !draft.makes(id) {
                    var kept = draft
                    kept.problem = editor.statusBannerMessage ?? "This change could not be applied."
                    drafts[id] = kept
                }
                if look != nil { editor.reevaluateScene() }
                return
            }
            notes[id] = draft.notes + made.notes
            if !draft.notes.isEmpty { editor.statusBannerMessage = draft.notes.joined(separator: " ") }
            if becameLive, editor.shadingMode == .solid || editor.shadingMode == .wireframe {
                editor.shadingMode = .materialPreview
                editor.reevaluateScene()
            }
        } catch {
            if looks.removeValue(forKey: id) != nil { editor.reevaluateScene() }
            fail(id, error)
        }
    }

    private func fail(_ id: MaterialID, _ error: any Error) {
        guard !(error is CancellationError) else { return }
        if let draft = drafts[id], draft.makes(id) {
            // No card shows a material that does not exist, so say it where it can be seen.
            discard(id)
            editor?.reportTransientError(error.localizedDescription)
            return
        }
        drafts[id]?.problem = error.localizedDescription
        drafts[id]?.needsUnwrap = error is MaterialNodeBaker.NeedsUnwrap
    }

    /// Stores where the cards lie. The images stay as they are.
    private func place(_ graph: ShaderNodeGraph, on id: MaterialID, in editor: DocumentEditorState) {
        guard var material = editor.committedSnapshot.materials[id] else { return }
        guard graph.maps != nil else { return editor.setShaderGraph(graph, for: id) }
        material.shaderGraph = graph
        material.shaderGraph?.maps = editor.committedSnapshot.materials[id]?.shaderGraph?.maps
        _ = editor.commit(.setMaterialNodes(material: material, images: [], label: "Arrange Nodes"))
    }

    // MARK: - Pictures and shape

    /// Draws the small pictures on the cards. Only the newest graph counts, but one that has begun is shown.
    func drawPictures(of graph: ShaderNodeGraph, for id: MaterialID) {
        guard graph.program == nil, !isClosed else { return }
        wanted[id] = graph
        drawing.insert(id)
        guard painter == nil else { return }
        painter = Task { [weak self] in
            while let self, !Task.isCancelled, let (id, graph) = self.wanted.popFirst() {
                let used = Set(graph.nodes.compactMap { $0.texture?.imageID })
                let images = self.images(for: id).filter { used.contains($0.key) }
                let made = await Task.detached(priority: .utility) { MaterialNodeBaker.pictures(of: graph, images: images, side: Self.pictureSide) }.value
                guard !Task.isCancelled else { return }
                self.pictures[id] = made.compactMapValues { Self.image($0, side: Self.pictureSide) }
                if self.wanted[id] == nil { self.drawing.remove(id) }
            }
            self?.painter = nil
        }
    }

    func isDrawing(_ id: MaterialID) -> Bool { drawing.contains(id) }

    nonisolated static let pictureSide = 128

    private static func image(_ bytes: Data, side: Int) -> CGImage? {
        guard bytes.count == side * side * 4, let provider = CGDataProvider(data: bytes as CFData), let space = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return CGImage(width: side, height: side, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: side * 4, space: space,
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue), provider: provider, decode: nil,
                       shouldInterpolate: true, intent: .defaultIntent)
    }

    /// Reading a dense shape takes a moment, so it waits for a pause in editing and runs beside the interface.
    func checkSurface(of id: MaterialID) async {
        if surfaces[id] != nil { try? await Task.sleep(for: .milliseconds(300)) }
        guard !Task.isCancelled, let editor else { return }
        let scene = editor.committedSnapshot, evaluator = evaluator
        // Flat graphs count too: one of their pictures may have been replaced.
        guard scene.materials[id]?.shaderGraph?.maps != nil else { return surfaces[id] = nil }
        let state = await Task.detached(priority: .utility) { MaterialNodeBaker.surfaceState(of: id, in: scene, evaluator: evaluator) }.value
        if !Task.isCancelled, surfaces[id] != state { surfaces[id] = state }
    }
}

extension ShaderNodeGraph {
    /// Only what changes the result: no card positions, names or finished images.
    var recipe: ShaderNodeGraph {
        var copy = self
        copy.name = ""
        for i in copy.nodes.indices {
            copy.nodes[i].canvasPosition = .zero
            copy.nodes[i].name = ""
        }
        copy.maps = maps.map { ShaderNodeMaps(resolution: $0.resolution, surface: $0.surface.map { .init(objectID: $0.objectID, uvLayerID: $0.uvLayerID) }) }
        return copy
    }

    /// Puts the difference between `base` and this graph on top of `other`, which changed at the same time.
    func rebased(from base: ShaderNodeGraph, onto other: ShaderNodeGraph) -> ShaderNodeGraph {
        var result = other
        if colorGroup != base.colorGroup { result.colorGroup = colorGroup }
        let before = Dictionary(base.nodes.map { ($0.id, $0) }) { a, _ in a }
        for node in nodes where before[node.id] != node {
            if let i = result.nodes.firstIndex(where: { $0.id == node.id }) { result.nodes[i] = node } else { result.nodes.append(node) }
        }
        let kept = Set(nodes.map(\.id)), links = Set(links), old = Set(base.links)
        result.nodes.removeAll { before[$0.id] != nil && !kept.contains($0.id) }
        result.links.removeAll { old.contains($0) && !links.contains($0) }
        for link in self.links where !old.contains(link) {
            result.links.removeAll { $0.toNodeID == link.toNodeID && $0.toSocket == link.toSocket }
            result.links.append(link)
        }
        let present = Set(result.nodes.map(\.id))
        result.links.removeAll { !present.contains($0.fromNodeID) || !present.contains($0.toNodeID) }
        if var maps, maps.resolution != base.maps?.resolution || maps.surface != base.maps?.surface {
            maps.images = other.maps?.images ?? []
            result.maps = maps
        }
        if case .failure = result.topologicalOrder() { return self }
        return result
    }
}

private extension DocumentSnapshot {
    /// Whether a result made from this snapshot is still right in `other`.
    func gives(sameNodesAs other: DocumentSnapshot, for id: MaterialID, graph: ShaderNodeGraph) -> Bool {
        // Another member can be re-linked, removed or edited while the group is baking.
        guard graph.colorGroup == nil, materials[id] == other.materials[id], graph.maps?.surface == nil else { return false }
        return graph.nodes.compactMap { $0.texture?.imageID }.allSatisfy { images[$0]?.sha256 == other.images[$0]?.sha256 }
    }
}
