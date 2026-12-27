import Foundation
import Observation
import PolyCore
import PolyAutomation
import simd

/// Everything the panels do to curve objects. Each change is one undo step, a held slider included.
@MainActor @Observable
final class CurveDesk {
    /// A slider or pad drag that shows each step before it is stored.
    private(set) var dragged: ObjectID?
    @ObservationIgnored private var worked = false
    @ObservationIgnored private var problem: String?
    @ObservationIgnored private var detail = CurvePreviewDetail()
    /// The last step that worked, in full detail, when the canvas shows fewer samples.
    @ObservationIgnored private var full: (id: ObjectID, curve: CurveSource, label: String)?

    // MARK: What there is

    /// In full detail, also while a drag in the canvas shows fewer samples.
    func active(_ editor: DocumentEditorState) -> (id: ObjectID, curve: CurveSource)? {
        guard let id = editor.curve.objectID(in: editor), let curve = editor.curve.source(in: editor) else { return nil }
        if dragged == id, let full { return (id, full.curve) }
        return (id, curve)
    }

    func curves(in editor: DocumentEditorState) -> [ObjectID] {
        editor.selection.selectedObjectIDs.filter { editor.snapshot.curveSource(for: $0) != nil }
    }

    func text(_ id: ObjectID, _ editor: DocumentEditorState) -> TextSource? {
        guard let mesh = editor.snapshot.objects[id]?.kind.meshData?.meshID, case .text(let text)? = editor.snapshot.geometrySources[mesh] else { return nil }
        return text
    }

    func situation(_ editor: DocumentEditorState) -> CurveSituation {
        var now = CurveSituation()
        now.isDrawing = editor.curve.isDrawing
        now.selectedCurves = curves(in: editor).count
        now.selectedTexts = editor.selection.selectedObjectIDs.count { text($0, editor) != nil }
        guard let (_, curve) = active(editor) else { return now }
        now.pointCount = curve.points.count
        now.isClosed = curve.cyclic
        now.basis = curve.basis
        now.isEditing = editor.curve.owns(editor)
        if now.isEditing {
            let chosen = editor.curve.selection(in: editor)
            now.chosen = Set(chosen.touched)
            now.chosenPoints = chosen.points.count
        }
        return now
    }

    /// Why this object cannot be changed at all.
    func obstacle(_ id: ObjectID, _ editor: DocumentEditorState) -> String? {
        if editor.snapshot.isReadOnly { return "This project is read-only. Save a copy to change it." }
        guard let data = editor.snapshot.objects[id]?.kind.meshData else { return nil }
        for user in editor.snapshot.objectsUsingMesh(data.meshID) {
            guard let object = editor.snapshot.objects[user], let mesh = object.kind.meshData else { continue }
            if editor.snapshot.effectiveLocked(objectID: user) { return "‘\(object.name)’ is locked. Unlock it in the scene panel first." }
            if !mesh.shapeKeys.isEmpty || mesh.skinBinding != nil { return "‘\(object.name)’ has shape keys or a rig. Convert a copy to change its curve." }
        }
        return nil
    }

    // MARK: Changes

    /// Shows a step without storing it. Returns why the step is refused. The object keeps the last one that worked.
    @discardableResult
    func show(_ source: GeometrySource, for id: ObjectID, label: String, _ editor: DocumentEditorState) -> String? {
        if dragged == nil {
            guard !editor.hasActivePreview else { return "Apply or cancel the active preview first." }
            guard editor.personMayEdit() else { return "An agent is building. Choose Take Over to edit by hand." }
            if case .failure(let error) = editor.history.beginPreview(label: label) { return error.localizedDescription }
            dragged = id
            worked = false
            detail = CurvePreviewDetail()
        }
        problem = nil
        var shown = source, whole: CurveSource?
        if case .curve(let curve) = source {
            let simpler = detail.shown(curve)
            if simpler != curve { (shown, whole) = (.curve(simpler), curve) }
        }
        let command = DocumentCommand.batch(commands: [.reviseGeometry(objectID: id, source: shown)], label: label)
        let result = if case .curve(let curve) = shown { detail.measuring(curve) { editor.history.updatePreview(command: command) } }
            else { editor.history.updatePreview(command: command) }
        switch result {
        case .success:
            worked = true
            full = whole.map { (id, $0, label) }
        case .failure(let error): problem = error.localizedDescription
        }
        editor.reevaluateScene()
        return problem
    }

    @discardableResult
    private func store(_ source: GeometrySource, for id: ObjectID, label: String, _ editor: DocumentEditorState) -> Bool {
        editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: source)], label: label))
    }

    /// `moving` is true while a slider or point is held. Letting go stores the last step that worked.
    func change(_ id: ObjectID, to source: GeometrySource, label: String, moving: Bool, _ editor: DocumentEditorState) {
        if dragged == nil, !moving {
            store(source, for: id, label: label, editor)
            return
        }
        show(source, for: id, label: label, editor)
        if !moving { endDrag(editor) }
    }

    /// Stores what a drag has shown.
    func endDrag(_ editor: DocumentEditorState, reports: Bool = true) {
        guard dragged != nil else { return }
        dragged = nil
        if worked, let full {
            // A curve that builds with fewer samples can still be refused in full detail.
            let command = DocumentCommand.batch(commands: [.reviseGeometry(objectID: full.id, source: .curve(full.curve))], label: full.label)
            if case .failure(let error) = editor.history.updatePreview(command: command) {
                problem = error.localizedDescription
                worked = false
            }
        }
        full = nil
        let result: HistoryCommitResult? = worked ? editor.history.commitPreview(policy: .warn) : nil
        if result.map({ editor.handleHistoryCommitResult($0, retryCommand: nil) }) != true { editor.history.cancelPreview() }
        if reports, let problem { editor.reportTransientError(problem) }
        problem = nil
        editor.reevaluateScene()
    }

    func revise(_ label: String, moving: Bool = false, _ editor: DocumentEditorState, _ edit: (inout CurveSource) throws -> Void) {
        guard case (let id, var curve)? = active(editor) else { return }
        do {
            try edit(&curve)
            change(id, to: .curve(curve), label: label, moving: moving, editor)
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func setBasis(_ basis: CurveSource.Basis, _ editor: DocumentEditorState) {
        revise("Change Curve Type", editor) { curve in
            curve.basis = basis
            if basis == .nurbs { curve.degree = min(curve.degree, curve.points.count - 1) }
            // Without handles a Bézier curve looks just like straight sides, so let it bend.
            if basis == .bezier, curve.points.allSatisfy({ $0.incoming == nil && $0.outgoing == nil && $0.incomingKind == nil && $0.outgoingKind == nil }) {
                curve = try curve.applying(.handles(.smooth), to: .all(of: curve)).0
            }
        }
    }

    // MARK: Links

    /// Curve objects that another object can follow.
    func sources(for id: ObjectID, _ editor: DocumentEditorState) -> [SceneObject] {
        let own = editor.snapshot.objects[id]?.kind.meshData?.meshID
        var seen = Set<MeshID>()
        return editor.snapshot.curveObjects.filter { object in
            guard let mesh = object.kind.meshData?.meshID, mesh != own else { return false }
            return seen.insert(mesh).inserted
        }
    }

    func name(of link: MeshID, _ editor: DocumentEditorState) -> String {
        editor.snapshot.objectsUsingMesh(link).compactMap { editor.snapshot.objects[$0]?.name }.min() ?? "a deleted curve"
    }

    func useProfile(of other: ObjectID, _ editor: DocumentEditorState) {
        let before = editor.committedSnapshot.revision
        var size = 1.0
        revise("Use Curve as Profile", editor) { curve in
            var profile = try editor.snapshot.linkedProfile(from: other, tubeRadius: curve.bevelRadius)
            let real = profile.scale
            curve.fill = false
            // The real size comes first. A shape too large for the bends is made smaller, so that the choice always shows something.
            for step in 0..<7 {
                size = pow(0.5, Double(step))
                profile.scale = real * size
                curve.profile = profile
                if let mesh = try? curve.generateMesh(), mesh.validate().isValid { break }
            }
        }
        if size < 1, editor.committedSnapshot.revision != before {
            // Good news with a remark, so no beep.
            editor.statusBannerMessage = "‘\(editor.snapshot.objects[other]?.name ?? "The curve")’ is shown at \((size * 100).formatted(.number.precision(.significantDigits(2))))% of its size, so that it fits the bends. Change it with Size."
        }
    }

    /// Text runs along a copy of the curve in its own space, so it also moves to where the curve is.
    func put(text id: ObjectID, on other: ObjectID, _ editor: DocumentEditorState) {
        let doc = editor.snapshot
        guard var text = text(id, editor), let object = doc.objects[id], let curve = doc.curveSource(for: other), let mesh = doc.objects[other]?.kind.meshData?.meshID else {
            return editor.reportTransientError("Select one text and one curve.")
        }
        text.baseline = curve.baselineCopy
        text.baselineLink = mesh
        let parent = object.parentID.map { doc.worldMatrix(objectID: $0) } ?? doc.placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
        do {
            let place = try Transform.reparent(worldMatrix: doc.worldMatrix(objectID: other), newParentWorld: parent)
            _ = editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: .text(text)), .setTransform(objectID: id, transform: place)], label: "Put Text on Curve"))
        } catch { editor.reportTransientError("The text cannot move to this curve. \(error.localizedDescription)") }
    }

    func unlinkText(_ id: ObjectID, keepsShape: Bool, _ editor: DocumentEditorState) {
        guard var text = text(id, editor) else { return }
        text.baselineLink = nil
        if !keepsShape { text.baseline = nil }
        _ = editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: .text(text))], label: keepsShape ? "Stop Following Curve" : "Straighten Text"))
    }

    // MARK: Commands

    /// The commands that need two objects. `CurveTool` runs the others. The command registry has already checked that they can run.
    func run(_ command: CurveCommand, _ editor: DocumentEditorState) {
        let selected = curves(in: editor)
        switch command {
        case .useAsProfile:
            guard let id = active(editor)?.id, let other = selected.first(where: { $0 != id }) else { return }
            useProfile(of: other, editor)
        case .textOnCurve:
            guard let curve = selected.first, let words = editor.selection.selectedObjectIDs.first(where: { text($0, editor) != nil }) else { return }
            put(text: words, on: curve, editor)
        default: break
        }
    }
}
