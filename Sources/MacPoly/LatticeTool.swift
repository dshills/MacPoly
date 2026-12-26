import AppKit
import PolyCore
import PolyMetal
import simd

/// Moves the control points of a Lattice modifier on the canvas. Started from the modifier's row.
/// The modifier keeps the points. This type only knows which lattice is open and what is chosen.
@MainActor @Observable
final class LatticeTool: PointTool {
    private struct Target: Equatable { let object: ObjectID; let modifier: ModifierID }
    private struct Live { let settings: LatticeSettings }

    private var target: Target?
    private var chosen: (points: Set<Int>, active: Int?, size: SIMD3<Int>) = ([], nil, .zero)
    private var live: Live?
    @ObservationIgnored private var pressed: Int?

    let pointsName = "Lattice Points"
    static let help = "Lattice: drag points or use G, R and S. Delete puts chosen points back. Esc or Return when done."

    private func modifier(_ scene: DocumentSnapshot) -> (ModifierSpec, LatticeSettings)? {
        guard let target, let found = scene.objects[target.object]?.kind.meshData?.modifiers.first(where: { $0.id == target.modifier }),
              case .surface(.lattice(let settings)) = found.kind else { return nil }
        return (found, settings)
    }

    func isEditing(_ modifier: ModifierID, of object: ObjectID, editor: DocumentEditorState) -> Bool {
        target == Target(object: object, modifier: modifier) && owns(editor)
    }

    func owns(_ editor: DocumentEditorState) -> Bool {
        guard let target, editor.selection.mode == .object, editor.workspace != .render, editor.selection.activeObjectID == target.object,
              editor.selection.selectedObjectIDs.contains(target.object) else { return false }
        return modifier(editor.committedSnapshot) != nil
    }

    func start(_ modifier: ModifierID, of object: ObjectID, editor: DocumentEditorState) {
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        guard !editor.snapshot.effectiveLocked(objectID: object) else { editor.reportTransientError("Unlock the object before editing its lattice."); return }
        editor.curve.stopDrawing(editor: editor)
        editor.rig.stop(editor: editor)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        if editor.workspace == .render { editor.setWorkspace(.model) }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        editor.updateSelection { $0.selectSingleObject(object) }
        target = Target(object: object, modifier: modifier)
        chosen = ([], nil, .zero)
        guard owns(editor) else {
            target = nil
            editor.reportTransientError("This lattice cannot be edited now. Select its object in Object mode.")
            return
        }
        editor.statusBannerMessage = Self.help
        editor.onRequestViewportRedraw?()
    }

    func stop(editor: DocumentEditorState) {
        guard target != nil else { return }
        target = nil
        chosen = ([], nil, .zero)
        if editor.statusBannerMessage == Self.help { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    private func settings(_ editor: DocumentEditorState) -> LatticeSettings? { live?.settings ?? modifier(editor.snapshot)?.1 }

    private func world(_ settings: LatticeSettings, _ editor: DocumentEditorState) -> simd_double4x4 {
        guard let id = target?.object else { return matrix_identity_double4x4 }
        return (editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)) * settings.transform.matrix
    }

    private func size(_ lattice: LatticeSource) -> SIMD3<Int> { SIMD3(lattice.resolutionU, lattice.resolutionV, lattice.resolutionW) }

    /// Another resolution makes old indices meaningless.
    func points(in editor: DocumentEditorState) -> Set<Int> {
        settings(editor).map { size($0.source) } == chosen.size ? chosen.points : []
    }

    /// The point that exact values are for.
    func activePoint(in editor: DocumentEditorState) -> Int? {
        chosen.active.flatMap { points(in: editor).contains($0) ? $0 : nil }
    }

    func choose(_ point: Int, editor: DocumentEditorState) { select([point], active: point, editor) }

    func hasSelection(_ editor: DocumentEditorState) -> Bool { !points(in: editor).isEmpty }

    func chosenPlaces(_ editor: DocumentEditorState) -> (all: [SIMD3<Double>], active: SIMD3<Double>?) {
        guard let settings = settings(editor) else { return ([], nil) }
        let world = world(settings, editor), points = points(in: editor)
        func place(_ i: Int) -> SIMD3<Double>? { settings.source.place(at: i).map(world.transformPoint) }
        return (points.sorted().compactMap(place), activePoint(in: editor).flatMap(place))
    }

    private func select(_ points: Set<Int>, active: Int?, _ editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let size = settings(editor).map({ size($0.source) }) else { return }
        chosen = (points, active.flatMap { points.contains($0) ? $0 : nil } ?? points.max(), size)
        editor.onRequestViewportRedraw?()
    }

    func selectAll(_ editor: DocumentEditorState) { select(Set(settings(editor)?.source.offsets.indices ?? 0..<0), active: nil, editor) }
    func clear(_ editor: DocumentEditorState) { select([], active: nil, editor) }
    func invert(_ editor: DocumentEditorState) {
        select(Set(settings(editor)?.source.offsets.indices ?? 0..<0).subtracting(points(in: editor)), active: nil, editor)
    }

    func summary(in editor: DocumentEditorState) -> String {
        let count = points(in: editor).count
        return "\(editor.activeObject?.name ?? "Lattice"): \(count) lattice \(count == 1 ? "point" : "points") selected"
    }

    // MARK: - Changes

    private func command(_ next: LatticeSettings, _ label: String, _ editor: DocumentEditorState) throws -> DocumentCommand {
        guard let target, var spec = modifier(editor.committedSnapshot)?.0 else { throw PolyCoreError.invalidOperation("The lattice no longer exists.") }
        spec.kind = .surface(.lattice(next))
        return .batch(commands: [.updateModifier(objectID: target.object, modifier: spec)], label: label)
    }

    func preview(_ request: MeshEditTransform, editor: DocumentEditorState) throws -> String? {
        pressed = nil
        guard let base = modifier(editor.committedSnapshot)?.1 else { throw PolyCoreError.invalidOperation("The lattice no longer exists.") }
        let verb = switch request.motion { case .move: "Move"; case .rotate: "Rotate"; case .scale: "Scale" }
        let label = "\(verb) Lattice Points"
        var next = base
        next.source = try base.source.moving(chosen.points, by: request, world: world(base, editor))
        if next == base {
            // Coming back to the start must leave nothing behind, not the step before.
            editor.history.cancelPreview()
            _ = editor.history.beginPreview(label: label)
            live = Live(settings: next)
            return nil
        }
        let outcome = try editor.history.updatePreview(command: command(next, label, editor)).get()
        live = Live(settings: next)
        return outcome.diagnostics.first?.message
    }

    func settle(_ editor: DocumentEditorState) throws {}
    func previewEnded() { if live != nil { live = nil } }

    /// Puts the chosen points back where the lattice began.
    func reset(editor: DocumentEditorState) {
        let points = points(in: editor)
        guard !points.isEmpty, var next = modifier(editor.committedSnapshot)?.1 else { editor.reportTransientError("Select lattice points first."); return }
        guard points.contains(where: { next.source.offsets[$0] != .zero }) else { return }
        for i in points { next.source.offsets[i] = .zero }
        do { _ = editor.commit(try command(next, "Reset Lattice Points", editor)) } catch { editor.reportTransientError(error.localizedDescription) }
    }

    // MARK: - Pointer

    private func place(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }

    func press(_ p: NSPoint, toggle: Bool, clicks: Int, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> PointPress? {
        pressed = nil
        guard let view, let settings = settings(editor) else { return nil }
        let world = world(settings, editor)
        guard let i = settings.source.point(at: place(p), world: world, lens: view.canvas) else { return nil }
        var points = points(in: editor)
        if toggle {
            if points.remove(i) == nil { points.insert(i) }
            select(points, active: i, editor)
            return .handled
        }
        if points.contains(i) { pressed = i } else { points = [i] }
        select(points, active: i, editor)
        return settings.source.place(at: i).map { .grab(world.transformPoint($0)) } ?? .handled
    }

    func clicked(_ editor: DocumentEditorState) {
        guard let i = pressed else { return }
        pressed = nil
        select([i], active: i, editor)
    }

    func select(in areas: [ScreenRegion], _ way: SelectionCombine, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let view, let settings = settings(editor) else { return }
        let found = settings.source.points(world: world(settings, editor), lens: view.canvas) { p in areas.contains { $0.contains(p) } }
        let before = points(in: editor)
        select(way == .replace ? found : way == .add ? before.union(found) : before.subtracting(found), active: nil, editor)
    }

    func key(_ code: UInt16, _ flags: NSEvent.ModifierFlags, editor: DocumentEditorState) -> Bool {
        guard owns(editor), !editor.hasActivePreview, flags.isEmpty, [36, 53, 76].contains(code) else { return false }
        stop(editor: editor)
        return true
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let settings = settings(editor) else { return nil }
        return SketchOverlayState(lattice: settings.source, chosen: points(in: editor), active: activePoint(in: editor),
                                  world: world(settings, editor))
    }
}
