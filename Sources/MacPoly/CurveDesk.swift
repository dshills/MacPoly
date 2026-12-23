import Foundation
import Observation
import PolyCore
import simd

struct CurveDrawOptions: Equatable {
    enum Style: String, CaseIterable { case points = "Points", freehand = "Freehand" }
    enum Place: String, CaseIterable { case surface = "Surface", ground = "Ground", view = "View", x = "X", y = "Y", z = "Z" }
    var style = Style.points
    var place = Place.surface
    /// Meters above the surface under the pointer.
    var offset = 0.0
    /// How far a fitted curve may stray from the drawn line, in screen points.
    var tolerance = 4.0
    var usesPressure = false
}

/// What the interface asks of the curve tools in the canvas.
@MainActor
protocol CurveCanvas: AnyObject {
    func isEditing(_ editor: DocumentEditorState) -> Bool
    func isDrawing(_ editor: DocumentEditorState) -> Bool
    var chosen: CurveSelection { get set }
    var options: CurveDrawOptions { get set }
    /// Points placed since the drawing started.
    var drawnPoints: Int { get }
    /// Shows the points and handles of the active curve.
    func edit(_ editor: DocumentEditorState)
    func draw(_ editor: DocumentEditorState)
    /// Keeps the drawing, or leaves the points.
    func finish(_ editor: DocumentEditorState)
    func cancel(_ editor: DocumentEditorState)
    /// Starts `extend`, `radius` or `tilt`, which follow the pointer.
    func begin(_ command: CurveCommand, _ editor: DocumentEditorState)
}

/// Keeps a selection without a canvas, until the canvas tools take its place.
@MainActor @Observable
final class CurveCanvasStandIn: CurveCanvas {
    var chosen = CurveSelection()
    var options = CurveDrawOptions()
    var drawnPoints = 0
    private var editing: ObjectID?
    private var drawing = false

    func isEditing(_ editor: DocumentEditorState) -> Bool { !drawing && editing != nil && editing == editor.activeObject?.id }
    func isDrawing(_ editor: DocumentEditorState) -> Bool { drawing }
    func edit(_ editor: DocumentEditorState) { editing = editor.activeObject?.id; chosen = .init() }
    func draw(_ editor: DocumentEditorState) { drawing = true; drawnPoints = 0 }
    func finish(_ editor: DocumentEditorState) { drawing ? (drawing = false) : (editing = nil) }
    func cancel(_ editor: DocumentEditorState) { finish(editor) }
    func begin(_ command: CurveCommand, _ editor: DocumentEditorState) { editor.reportTransientError("\(command.title) needs the canvas tools.") }
}

/// Everything the panels do to curve objects. Each change is one undo step, a held slider included.
@MainActor @Observable
final class CurveDesk {
    var canvas: any CurveCanvas = CurveCanvasStandIn()
    /// A slider or pad drag that shows each step before it is stored.
    private(set) var dragged: ObjectID?
    @ObservationIgnored private var worked = false
    @ObservationIgnored private var problem: String?

    // MARK: What there is

    func active(_ editor: DocumentEditorState) -> (id: ObjectID, curve: CurveSource)? {
        guard let object = editor.activeObject, let mesh = object.kind.meshData?.meshID,
              case .curve(let curve)? = editor.snapshot.geometrySources[mesh] else { return nil }
        return (object.id, curve)
    }

    func curves(in editor: DocumentEditorState) -> [ObjectID] {
        editor.selection.selectedObjectIDs.filter { editor.snapshot.curveSource(for: $0) != nil }
    }

    func text(_ id: ObjectID, _ editor: DocumentEditorState) -> TextSource? {
        guard let mesh = editor.snapshot.objects[id]?.kind.meshData?.meshID, case .text(let text)? = editor.snapshot.geometrySources[mesh] else { return nil }
        return text
    }

    /// Points that still exist. Undo can take some away.
    func chosen(in curve: CurveSource) -> CurveSelection {
        var result = canvas.chosen
        result.items = result.items.filter { curve.points.indices.contains($0.index) }
        if let active = result.active, !curve.points.indices.contains(active) { result.active = result.touched.last }
        return result
    }

    func situation(_ editor: DocumentEditorState) -> CurveSituation {
        var now = CurveSituation()
        now.isDrawing = canvas.isDrawing(editor)
        now.selectedCurves = curves(in: editor).count
        now.selectedTexts = editor.selection.selectedObjectIDs.count { text($0, editor) != nil }
        guard let (_, curve) = active(editor) else { return now }
        let chosen = chosen(in: curve)
        now.pointCount = curve.points.count
        now.chosen = Set(chosen.touched)
        now.chosenPoints = chosen.points.count
        now.isClosed = curve.cyclic
        now.basis = curve.basis
        now.isEditing = canvas.isEditing(editor)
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
            if case .failure(let error) = editor.history.beginPreview(label: label) { return error.localizedDescription }
            dragged = id
            worked = false
        }
        problem = nil
        switch editor.history.updatePreview(command: .batch(commands: [.reviseGeometry(objectID: id, source: source)], label: label)) {
        case .success: worked = true
        case .failure(let error): problem = Self.explain(error.localizedDescription)
        }
        editor.reevaluateScene()
        return problem
    }

    /// The mesh check names the broken face. An artist needs to know what to do about it.
    static func explain(_ message: String) -> String {
        let folds = ["Self-crossing", "zero area", "zero-area", "below tolerance"].contains { message.contains($0) }
        return folds ? "The profile folds over itself where the curve bends. Make it thinner, or bend the curve less." : message
    }

    @discardableResult
    private func store(_ source: GeometrySource, for id: ObjectID, label: String, _ editor: DocumentEditorState) -> Bool {
        if editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: source)], label: label)) { return true }
        if let message = editor.statusBannerMessage { editor.statusBannerMessage = Self.explain(message) }
        return false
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

    /// One edit of the chosen points. The selection follows them.
    func apply(_ edit: CurveEdit, label: String, _ editor: DocumentEditorState) {
        guard let (id, curve) = active(editor) else { return }
        do {
            let (next, chosen) = try curve.applying(edit, to: chosen(in: curve))
            if store(.curve(next), for: id, label: label, editor) { canvas.chosen = chosen }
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
        var commands = [DocumentCommand.reviseGeometry(objectID: id, source: .text(text))]
        let parent = object.parentID.map { doc.worldMatrix(objectID: $0) } ?? doc.placementTransform(for: object.collectionID)?.matrix ?? matrix_identity_double4x4
        if let place = try? Transform.reparent(worldMatrix: doc.worldMatrix(objectID: other), newParentWorld: parent) {
            commands.append(.setTransform(objectID: id, transform: place))
        }
        _ = editor.commit(.batch(commands: commands, label: "Put Text on Curve"))
    }

    func unlinkText(_ id: ObjectID, keepsShape: Bool, _ editor: DocumentEditorState) {
        guard var text = text(id, editor) else { return }
        text.baselineLink = nil
        if !keepsShape { text.baseline = nil }
        _ = editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: .text(text))], label: keepsShape ? "Stop Following Curve" : "Straighten Text"))
    }

    // MARK: Commands

    /// The command registry has already checked that the command can run.
    func run(_ command: CurveCommand, _ editor: DocumentEditorState) {
        if command == .draw { return canvas.isDrawing(editor) ? canvas.finish(editor) : canvas.draw(editor) }
        let selected = curves(in: editor), current = active(editor)
        switch command {
        case .draw: break
        case .extend, .radius, .tilt: canvas.begin(command, editor)
        case .insert:
            guard let curve = current?.curve, let segment = Self.segment(beside: chosen(in: curve), of: curve) else { return }
            apply(.insert(segment: segment, at: 0.5), label: "Insert Curve Point", editor)
        case .delete: apply(.delete, label: "Delete Curve Points", editor)
        case .close:
            guard let curve = current?.curve else { return }
            apply(.close(!curve.cyclic), label: curve.cyclic ? "Open Curve" : "Close Curve", editor)
        case .reverse: apply(.reverse, label: "Reverse Curve", editor)
        case .smooth, .aligned, .free, .straight: apply(.handles(command.handle!), label: command.title, editor)
        case .split:
            guard let (id, curve) = current, let point = chosen(in: curve).touched.first else { return }
            perform(editor) { try editor.snapshot.splitCurve(id, at: point).command }
        case .join:
            guard let id = current?.id ?? selected.last else { return }
            let other = selected.first { $0 != id } ?? id
            perform(editor) {
                let (end, otherEnd) = other == id ? (true, false) : Self.nearestEnds(id, other, editor.snapshot)
                return try editor.snapshot.joinCurves(id, end: end, to: other, otherEnd: otherEnd)
            }
        case .useAsProfile:
            guard let id = current?.id, let other = selected.first(where: { $0 != id }) else { return }
            useProfile(of: other, editor)
        case .textOnCurve:
            guard let curve = selected.first, let words = editor.selection.selectedObjectIDs.first(where: { text($0, editor) != nil }) else { return }
            put(text: words, on: curve, editor)
        }
    }

    private func perform(_ editor: DocumentEditorState, _ make: () throws -> DocumentCommand) {
        do { if editor.commit(try make()) { canvas.chosen = .init() } } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Between two chosen neighbours, or after the active point. The last point of an open curve has only a side before it.
    static func segment(beside chosen: CurveSelection, of curve: CurveSource) -> Int? {
        let points = chosen.touched, count = curve.points.count
        if points.count == 2 {
            if points[1] == points[0] + 1 { return points[0] }
            if curve.cyclic, points == [0, count - 1] { return count - 1 }
        }
        guard let active = chosen.active ?? points.last else { return nil }
        guard count > 1 else { return nil }
        return active == count - 1 && !curve.cyclic ? active - 1 : active
    }

    static func nearestEnds(_ a: ObjectID, _ b: ObjectID, _ doc: DocumentSnapshot) -> (Bool, Bool) {
        func ends(_ id: ObjectID) -> [SIMD3<Double>] {
            let world = doc.worldMatrix(objectID: id), points = doc.curveSource(for: id)?.points ?? []
            return [points.first, points.last].map { world.transformPoint($0?.position ?? .zero) }
        }
        let here = ends(a), there = ends(b)
        // Ends that are equally far apart continue from the last point.
        let pairs = [(true, false), (true, true), (false, false), (false, true)]
        return pairs.min { simd_distance(here[$0.0 ? 1 : 0], there[$0.1 ? 1 : 0]) < simd_distance(here[$1.0 ? 1 : 0], there[$1.1 ? 1 : 0]) }!
    }
}
