import AppKit
import SwiftUI
import UniformTypeIdentifiers
import simd
import PolyCore

/// Connects the UV canvas to the document. It holds the places of the points while they are dragged and commits each
/// finished change as one edit. The rules live in PolyCore.
@MainActor @Observable
final class UVTool {
    // What a click, a drag and the brush do
    var pickMode = UVPickMode.face
    var usesLasso = false
    var usesBrush = false
    var brushSize = 60.0 // Radius in screen points
    var brushStrength = 0.5
    var keepsBorders = true
    var followsStrip = false
    var unfoldsLive = false
    var snapTarget = UVSnap.Target.pixels
    var gridDivisions = 16
    // What the canvas shows
    var stretch: UVStretch?
    var showsMatching = true
    // Packing
    var pack = UVPackSettings()
    var packsSelection = false
    var packBox: (min: SIMD2<Float>, max: SIMD2<Float>)?
    var isDrawingBox = false
    var tile = 1001

    private(set) var layout: UVLayout?
    private(set) var marks = [Bool]()
    private(set) var markedCount = 0
    /// Selected faces, by face. Empty without any.
    private(set) var faceMarks = [Bool]()
    /// Edges that were picked as edges, and the lines they are.
    private(set) var edges: Set<UInt64>?
    private(set) var lineMarks: [Bool]?
    /// Live places, by point.
    private(set) var points = [SIMD2<Float>]()
    private(set) var drag: UVDrag?
    /// The drag follows the pointer without a button, as after pressing G on the 3D canvas.
    private(set) var isModal = false
    private(set) var isBrushing = false
    /// Asks before a copy changes objects that are not selected.
    private(set) var pendingCopy: String?
    /// Name of the work that runs in the background.
    private(set) var busy: String?

    @ObservationIgnored private var seen: SelectionState?
    @ObservationIgnored private var pointer = SIMD2<Float>.zero
    @ObservationIgnored private var kept = [Bool]()
    @ObservationIgnored private var work: Task<Void, Never>?
    @ObservationIgnored private var preview: Task<Void, Never>?
    @ObservationIgnored private var previewIsStale = false
    @ObservationIgnored private var live: Live?

    private struct Live {
        let id = UUID()
        let solver: UVSolver
        let pins: [UInt32]
        var goal: [SIMD2<Float>]
        var isRunning = false
        var isLast = false
    }

    var isEditing: Bool { drag != nil || isBrushing || live != nil }
    var hasSelection: Bool { markedCount > 0 }
    var isWorking: Bool { busy != nil }

    // MARK: - Following the document

    /// Takes over the current mesh and selection. A change to the mesh from elsewhere ends a drag.
    func sync(_ editor: DocumentEditorState) {
        let mesh = (editor.activeObject?.kind.meshData?.meshID).flatMap { editor.committedSnapshot.meshes[$0] }
        if mesh !== layout?.mesh {
            if isEditing { cancel(editor) }
            layout = mesh.flatMap { try? UVLayout($0) }
            points = layout?.points ?? []
            seen = nil
        }
        guard seen != editor.selection else { return }
        pendingCopy = nil
        seen = editor.selection
        let faces = editor.selection.selectedFaceIDs
        faceMarks = faces.isEmpty ? [] : layout?.mesh.faces.map { faces.contains($0.id) } ?? []
        guard let layout else { marks = []; markedCount = 0; edges = nil; lineMarks = nil; return }
        let selection = UVSelection(editor.selection, on: layout.mesh)
        marks = layout.marks(selection.corners)
        markedCount = UVLayout.count(marks)
        edges = selection.edges
        lineMarks = selection.edges.map(layout.lineMarks)
    }

    var bounds: (min: SIMD2<Float>, max: SIMD2<Float>)? {
        marks.count == points.count ? UVLayout.bounds(of: points, marks: marks) : nil
    }

    private func snap(_ editor: DocumentEditorState, pointsPerUnit: CGFloat) -> UVSnap? {
        let settings = editor.snapSettings
        guard settings.enabled else { return nil }
        let step = snapTarget == .pixels ? 1 / Float(editor.uvOptions.packTextureSize) : 1 / Float(max(1, gridDivisions))
        return UVSnap(target: snapTarget, step: step, reach: Float(10 / max(pointsPerUnit, 1)),
                      radians: Float(settings.rotationIncrementDegrees * .pi / 180), scale: Float(settings.scaleIncrement))
    }

    // MARK: - Dragging

    @discardableResult
    func begin(_ kind: UVDrag.Kind, at start: SIMD2<Float>, axis: UVAxis? = nil, modal: Bool = false, editor: DocumentEditorState) -> Bool {
        sync(editor)
        guard let layout, !isEditing, !isWorking, !editor.hasActivePreview else { return false }
        var moving = marks
        let pins = layout.points.indices.filter { marks[$0] && layout.isPinned($0) }
        if unfoldsLive, !pins.isEmpty {
            // Pins lead and the rest of their pieces follows.
            moving = marks.map { _ in false }
            for p in pins { moving[p] = true }
            do {
                let order = pins.map { UInt32($0) }
                let solver = try UVSolver(layout, movable: layout.movableAroundPins(of: Set(order)), scales: true)
                live = Live(solver: solver, pins: order, goal: pins.map { points[$0] })
            } catch { editor.reportTransientError(error.localizedDescription); return false }
        }
        guard let made = UVDrag(kind, points: points, marks: moving, start: start, axis: axis) else {
            live = nil
            editor.reportTransientError("Select points, edges, faces or pieces on the map first.")
            return false
        }
        guard editor.mayMovePaint(on: [layout.mesh.meshID]) else { live = nil; return false }
        drag = made
        isModal = modal
        pointer = start
        return true
    }

    func update(to place: SIMD2<Float>, pointsPerUnit: CGFloat, editor: DocumentEditorState) {
        guard let drag else { return }
        pointer = place
        let moved = drag.places(at: place, snap: snap(editor, pointsPerUnit: pointsPerUnit))
        if live != nil {
            live!.goal = live!.pins.map { moved[Int($0)] }
            stepLive(editor)
        } else {
            points = moved
            showInViewport(editor)
        }
    }

    func constrain(_ axis: UVAxis, pointsPerUnit: CGFloat, editor: DocumentEditorState) {
        guard drag != nil else { return }
        drag!.axis = drag!.axis == axis ? nil : axis
        update(to: pointer, pointsPerUnit: pointsPerUnit, editor: editor)
    }

    func type(_ character: Character, pointsPerUnit: CGFloat, editor: DocumentEditorState) -> Bool {
        guard drag != nil, drag!.type(character) else { return false }
        update(to: pointer, pointsPerUnit: pointsPerUnit, editor: editor)
        return true
    }

    func finish(_ editor: DocumentEditorState) {
        if let now = live {
            // A click or a key without a drag leaves the map as it is.
            if now.goal == now.pins.map({ layout?.points[Int($0)] ?? .zero }) { cancel(editor); return }
            live!.isLast = true
            drag = nil
            stepLive(editor)
            return
        }
        guard isEditing else { return }
        let label = isBrushing ? "Relax UVs" : drag.map { [.move: "Move UVs", .turn: "Rotate UVs", .scale: "Scale UVs"][$0.kind]! } ?? "Move UVs"
        commit(label, editor)
    }

    func cancel(_ editor: DocumentEditorState) {
        guard isEditing else { return }
        endPreview(editor)
        points = layout?.points ?? []
        editor.reevaluateScene()
    }

    /// Solves in the background, one step at a time, always towards the latest place of the pins.
    private func stepLive(_ editor: DocumentEditorState) {
        guard let now = live, !now.isRunning else { return }
        live!.isRunning = true
        Task {
            let result = await Task.detached(priority: .userInitiated) { () -> Result<([SIMD2<Float>], Double), any Error> in
                Result {
                    try now.solver.move(now.pins, to: now.goal)
                    let moved = now.isLast ? try now.solver.step(rounds: 80, inner: 60) : try now.solver.step(rounds: 2, inner: 12)
                    return (now.solver.points(guarded: false), moved)
                }
            }.value
            guard live?.id == now.id else { return } // Cancelled meanwhile
            live!.isRunning = false
            switch result {
            case .failure(let error):
                cancel(editor)
                editor.reportTransientError(error.localizedDescription)
            case .success(let (places, moved)):
                points = places
                if now.isLast { commit("Move UV Pins", editor); return }
                showInViewport(editor)
                if live!.goal != now.goal || live!.isLast || moved > 1e-5 { stepLive(editor) }
            }
        }
    }

    // MARK: - Relax brush

    func beginBrush(at place: SIMD2<Float>, pointsPerUnit: CGFloat, editor: DocumentEditorState) {
        sync(editor)
        guard let layout, !isEditing, !isWorking, !editor.hasActivePreview, editor.mayMovePaint(on: [layout.mesh.meshID]) else { return }
        kept = points.indices.map { layout.isPinned($0) || (keepsBorders && layout.isBorder($0)) }
        isBrushing = true
        pointer = place
        dab(at: place, pointsPerUnit: pointsPerUnit, editor: editor)
    }

    func brush(to place: SIMD2<Float>, pointsPerUnit: CGFloat, editor: DocumentEditorState) {
        guard isBrushing else { return }
        pointer = place
        dab(at: place, pointsPerUnit: pointsPerUnit, editor: editor)
    }

    private func dab(at place: SIMD2<Float>, pointsPerUnit: CGFloat, editor: DocumentEditorState) {
        guard let layout else { return }
        points = layout.relaxing(points, at: place, radius: Float(brushSize / max(pointsPerUnit, 1)), strength: Float(brushStrength), kept: kept)
        showInViewport(editor)
    }

    // MARK: - Showing and committing

    /// Follows on the 3D canvas as fast as it can without holding up the drag.
    private func showInViewport(_ editor: DocumentEditorState) {
        guard let layout else { return }
        guard preview == nil else { previewIsStale = true; return }
        previewIsStale = false
        let places = points
        preview = Task {
            let mesh = await Task.detached(priority: .userInitiated) { () -> MeshHandle? in
                let mesh = try? layout.mesh(withPoints: places)
                // The interface compares scenes by the content of their meshes. The mesh keeps this, so the main thread never works it out.
                _ = mesh?.contentHashData
                return mesh
            }.value
            guard !Task.isCancelled else { return }
            if let mesh, isEditing { editor.previewUVs(mesh) }
            try? await Task.sleep(for: .milliseconds(40))
            guard !Task.isCancelled else { return }
            preview = nil
            if previewIsStale { showInViewport(editor) }
        }
    }

    private func endPreview(_ editor: DocumentEditorState) {
        preview?.cancel()
        preview = nil
        previewIsStale = false
        drag = nil
        live = nil
        isModal = false
        isBrushing = false
        editor.previewUVs(nil)
    }

    private func commit(_ label: String, _ editor: DocumentEditorState) {
        guard let layout else { return }
        let places = points
        endPreview(editor)
        do {
            guard editor.committedSnapshot.meshes[layout.mesh.meshID] === layout.mesh else { throw PolyCoreError.invalidOperation("The shape changed meanwhile, so nothing was applied. Try again.") }
            let mesh = try layout.mesh(withPoints: places)
            guard mesh !== layout.mesh else { editor.reevaluateScene(); return }
            if !editor.commit(.replaceMesh(meshID: mesh.meshID, newMesh: mesh, label: label)) {
                points = layout.points
                editor.reevaluateScene()
            }
            sync(editor)
        } catch {
            points = layout.points
            editor.reevaluateScene()
            editor.reportTransientError(error.localizedDescription)
        }
    }

    // MARK: - Commands

    /// Why a command is not available now, or nil.
    func obstacle(to edit: UVEdit?, editor: DocumentEditorState) -> String? {
        if layout == nil { return "Select an object with a surface first." }
        if let busy { return "Wait until ‘\(busy)’ is done, or stop it." }
        if isEditing || editor.hasActivePreview { return "Finish the change you are making first." }
        switch edit {
        case .relax, nil: return nil
        case .pack: return packsSelection && !hasSelection ? "Select the pieces to pack, or turn off Only Selected Pieces." : nil
        case .rip, .stitch, .weld: return hasSelection ? nil : "Select edges on the map first."
        case .split, .straighten: return hasSelection ? nil : "Select faces on the map first."
        default: return hasSelection ? nil : "Select pieces on the map first."
        }
    }

    /// Runs off the main thread and commits as one edit. The document stays as it is when the work fails or is stopped.
    func run(_ edit: UVEdit, editor: DocumentEditorState) {
        sync(editor)
        if let reason = obstacle(to: edit, editor: editor) { editor.reportTransientError(reason); return }
        guard let layout, editor.mayMovePaint(on: [layout.mesh.meshID], change: { [weak self, weak editor] in
            if let self, let editor { run(edit, editor: editor) }
        }) else { return }
        var selection = UVSelection(editor.selection, on: layout.mesh)
        if case .pack = edit, !packsSelection { selection = UVSelection() }
        let faces = !editor.selection.selectedFaceIDs.isEmpty
        let started = editor.selection
        busy = edit.label
        work = Task {
            let task = Task.detached(priority: .userInitiated) { [selection] in
                Result {
                    let output = try edit.apply(to: layout, selection: selection, keepGoing: { !Task.isCancelled })
                    _ = output.mesh.contentHashData // Kept by the mesh, see showInViewport.
                    return output
                }
            }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            busy = nil
            work = nil
            switch result {
            case .failure(is CancellationError): break
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            case .success(let output):
                guard !Task.isCancelled else { return }
                guard editor.committedSnapshot.meshes[layout.mesh.meshID] === layout.mesh else {
                    editor.reportTransientError("The shape changed meanwhile, so nothing was applied. Try again.")
                    return
                }
                // The artist may have gone on to something else, which stays selected.
                let isCurrent = editor.selection == started
                if output.mesh !== layout.mesh, !editor.commit(.replaceMesh(meshID: output.mesh.meshID, newMesh: output.mesh, label: edit.label)) { return }
                if isCurrent, let corners = output.corners { select(corners, faces: faces, on: output.mesh, editor) }
                if let note = output.note { editor.statusBannerMessage = note }
                sync(editor)
            }
        }
    }

    func stopWork() { work?.cancel(); pendingCopy = nil }

    private func select(_ corners: Set<UInt64>, faces: Bool, on mesh: MeshHandle, _ editor: DocumentEditorState) {
        var picked = MeshComponentSelection()
        picked.corners = corners
        if faces {
            let records = mesh.corners
            for face in mesh.faces where (Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)).allSatisfy({ corners.contains(records[$0].id) }) {
                picked.faces.insert(face.id)
            }
            picked.active = picked.faces.min()
        }
        editor.updateSelection { $0.selectUV(picked, on: mesh, additive: false) }
    }

    func packPieces(_ editor: DocumentEditorState) {
        var settings = pack
        settings.textureSize = editor.uvOptions.packTextureSize
        settings.paddingPixels = editor.uvOptions.packPaddingPixels
        settings.fill(tile: tile)
        if let packBox { settings.min = SIMD2<Double>(packBox.min); settings.max = SIMD2<Double>(packBox.max) }
        run(.pack(settings), editor: editor)
    }

    /// Moves and sizes the selection so that its box has exactly these values.
    func setBox(min low: SIMD2<Float>, size: SIMD2<Float>, editor: DocumentEditorState) {
        sync(editor)
        guard let box = bounds else { return }
        let old = box.max - box.min
        let scale = SIMD2(old.x > 1e-7 ? size.x / old.x : 1, old.y > 1e-7 ? size.y / old.y : 1)
        guard scale.x.isFinite, scale.y.isFinite, scale.x > 0, scale.y > 0 else {
            editor.reportTransientError("Width and height have to be above zero.")
            return
        }
        run(.transform(move: low - box.min, radians: 0, scale: scale, pivot: box.min), editor: editor)
    }

    // MARK: - Other objects and files

    /// Selected mesh objects that could take the UVs of the active one.
    func copyTargets(_ editor: DocumentEditorState) -> [MeshID] {
        guard let source = layout?.mesh.meshID else { return [] }
        let ids = editor.selection.selectedObjectIDs.compactMap { editor.committedSnapshot.objects[$0]?.kind.meshData?.meshID }
        return Set(ids).subtracting([source]).sorted()
    }

    /// Objects that are not selected but share a mesh with a target, so a copy would change them too.
    private func copyBystanders(_ targets: [MeshID], _ editor: DocumentEditorState) -> [String] {
        let snapshot = editor.committedSnapshot, chosen = Set(editor.selection.selectedObjectIDs)
        return targets.flatMap { snapshot.objectsUsingMesh($0) }.filter { !chosen.contains($0) }.compactMap { snapshot.objects[$0]?.name }.sorted()
    }

    func cancelCopy() { pendingCopy = nil }

    func copyToSelected(_ editor: DocumentEditorState, includingShared: Bool = false) {
        sync(editor)
        pendingCopy = nil
        guard let source = layout?.mesh, obstacle(to: nil, editor: editor) == nil else { return }
        let targets = copyTargets(editor), others = copyBystanders(targets, editor)
        guard !targets.isEmpty else { return }
        if !others.isEmpty, !includingShared {
            let names = others.prefix(3).joined(separator: ", ") + (others.count > 3 ? " and \(others.count - 3) more" : "")
            pendingCopy = "\(names) \(others.count == 1 ? "shares" : "share") a map with the selected objects and would change too."
            return
        }
        guard editor.mayMovePaint(on: targets, change: { [weak self, weak editor] in
            if let self, let editor { copyToSelected(editor, includingShared: includingShared) }
        }) else { return }
        let snapshot = editor.committedSnapshot
        let meshes = targets.compactMap { snapshot.meshes[$0] }, objects = Set(targets.flatMap { snapshot.objectsUsingMesh($0) }).count
        busy = "Copy UVs"
        work = Task {
            let task = Task.detached(priority: .userInitiated) {
                Result { try meshes.map { mesh in
                    try Task.checkCancellation()
                    return DocumentCommand.replaceMesh(meshID: mesh.meshID, newMesh: try mesh.copyingUVs(from: source), label: "Copy UVs")
                } }
            }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            busy = nil
            work = nil
            switch result {
            case .failure(is CancellationError): break
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            case .success(let commands):
                guard !Task.isCancelled else { return }
                guard meshes.allSatisfy({ editor.committedSnapshot.meshes[$0.meshID] === $0 }) else {
                    editor.reportTransientError("The shapes changed meanwhile, so nothing was copied. Try again.")
                    return
                }
                if editor.commit(.batch(commands: commands, label: "Copy UVs")) {
                    editor.statusBannerMessage = objects == 1 ? "Copied the UVs to 1 object." : "Copied the UVs to \(objects) objects."
                }
            }
        }
    }

    func savePicture(_ editor: DocumentEditorState) {
        sync(editor)
        guard let layout else { return }
        let panel = NSSavePanel()
        panel.title = "Save Layout Picture"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "\(editor.activeObject?.name ?? "UV") \(tile).png"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let size = Int(editor.uvOptions.packTextureSize), tile = tile
        busy = "Save Layout Picture"
        work = Task {
            let task = Task.detached(priority: .userInitiated) {
                Result {
                    let data = try UVLayoutPicture.png(layout, size: size, tile: tile)
                    try Task.checkCancellation()
                    try data.write(to: url, options: .atomic)
                }
            }
            let result = await withTaskCancellationHandler { await task.value } onCancel: { task.cancel() }
            busy = nil
            work = nil
            switch result {
            case .failure(is CancellationError): break
            case .success: editor.statusBannerMessage = "Saved \(url.lastPathComponent)."
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            }
        }
    }
}
