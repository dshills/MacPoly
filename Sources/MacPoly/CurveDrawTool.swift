import AppKit
import PolyCore
import PolyMetal
import simd

/// Draws a curve on the canvas. `CurveDrawing` keeps the points, and the document changes once, when the curve is finished.
@MainActor @Observable
final class CurveDrawTool {
    /// Changes count from the next point or stroke on.
    var settings = CurveDrawing.Settings() { didSet { drawing?.settings = settings } }
    private(set) var drawing: CurveDrawing?
    /// The end that is continued, true for the last point. Nil for a new curve.
    private(set) var continued: (object: ObjectID, end: Bool, base: CurveSource)?

    static let help = "Draw Curve: click to place points and drag to bend. Click the first point to close, Return to finish, Esc to stop."
    static let freehandHelp = "Draw Curve: drag to draw. Every stroke becomes a curve. Return or Esc to stop."

    var isActive: Bool { drawing != nil }
    var isHolding: Bool { drawing?.isHeld ?? false }
    var pointCount: Int { drawing?.points.count ?? 0 }
    /// Return has something to store.
    var canFinish: Bool { pointCount >= 2 }

    func owns(_ editor: DocumentEditorState) -> Bool { isActive && editor.workspace != .render && !editor.hasActivePreview }

    func start(curve tool: CurveTool, editor: DocumentEditorState) {
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        guard editor.isMetalAvailable else { editor.reportTransientError("Drawing needs a Metal device."); return }
        if tool.owns(editor), let id = tool.objectID(in: editor), let base = tool.source(in: editor), let end = base.chosenEnd(tool.selection(in: editor)) {
            let world = editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)
            let first = world.transformPoint(base.points[0].position), last = world.transformPoint(base.points[base.points.count - 1].position)
            continued = (id, end, base)
            drawing = CurveDrawing(settings: settings, from: end ? last : first, otherEnd: end ? first : last)
        } else {
            if editor.selection.mode != .object { editor.setInteractionMode(.object) }
            guard editor.selection.mode == .object else { return }
            editor.rig.stop(editor: editor)
            editor.lattice.stop(editor: editor)
            editor.groomTool.activeHost = nil
            editor.setTexturePaintMode(false)
            if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
            if editor.workspace == .render { editor.setWorkspace(.model) }
            continued = nil
            drawing = CurveDrawing(settings: settings, anchor: editor.selection.cursor3D)
        }
        editor.statusBannerMessage = settings.mode == .points ? Self.help : Self.freehandHelp
        editor.onRequestViewportRedraw?()
    }

    /// Leaves without storing anything.
    func stop(editor: DocumentEditorState) {
        guard isActive else { return }
        drawing = nil
        continued = nil
        if [Self.help, Self.freehandHelp].contains(editor.statusBannerMessage) { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    /// Stores the curve as one undo step.
    func finish(editor: DocumentEditorState) {
        guard let drawing, !drawing.isHeld else { return }
        guard drawing.hasInput || drawing.isClosed else { stop(editor: editor); return }
        do {
            if let continued {
                guard editor.snapshot.curveSource(for: continued.object) == continued.base else {
                    stop(editor: editor)
                    throw PolyCoreError.invalidOperation("The curve changed while it was drawn on. Select its end and draw again.")
                }
                let world = editor.currentPacket?.worldMatrices[continued.object] ?? editor.snapshot.worldMatrix(objectID: continued.object)
                let next = try drawing.finished(continuing: continued.base, end: continued.end, world: world)
                guard editor.curve.edit("Draw Curve", editor: editor, { _, _ in
                    (next, next.cyclic ? CurveSelection() : CurveSelection(points: [continued.end ? next.points.count - 1 : 0], active: continued.end ? next.points.count - 1 : 0))
                }) else { reopen(); return }
                stop(editor: editor)
            } else {
                guard try add(drawing.curve(), editor) else { reopen(); return }
                // A freehand artist draws the next stroke at once. Placed points are ready to be edited.
                if settings.mode == .freehand {
                    self.drawing = CurveDrawing(settings: settings, anchor: editor.selection.cursor3D)
                } else {
                    stop(editor: editor)
                    editor.setInteractionMode(.edit)
                }
                editor.onRequestViewportRedraw?()
            }
        } catch {
            reopen()
            editor.reportTransientError(error.localizedDescription)
        }
    }

    /// Placed points stay after a refusal. A stroke is drawn again.
    private func reopen() {
        guard var now = drawing else { return }
        if settings.mode == .freehand { while now.removeLast() {} }
        now.reopen()
        drawing = now
    }

    private func add(_ curve: CurveSource, _ editor: DocumentEditorState) throws -> Bool {
        let middle = BoundingBox3d(points: curve.points.map(\.position)).center
        var local = curve
        for i in local.points.indices {
            local.points[i].position -= middle
            local.points[i].incoming = local.points[i].incoming.map { $0 - middle }
            local.points[i].outgoing = local.points[i].outgoing.map { $0 - middle }
        }
        let scene = editor.snapshot
        let object = SceneObject(name: editor.makeUniqueName("Curve"), collectionID: scene.sceneLayout?.activeScene?.placements.keys.sorted().first ?? scene.rootCollectionID,
                                 transform: Transform(translation: middle),
                                 kind: .mesh(MeshObjectData(meshID: MeshID(), materialSlots: [scene.materials.keys.sorted().first])))
        return editor.commit(.batch(commands: [.addGeometry(object: object, source: .curve(local)), .selectObjects(ids: [object.id])], label: "Draw Curve"))
    }

    /// Undo takes back points before it touches the document. False when there are none.
    func removeLast(editor: DocumentEditorState) -> Bool {
        guard drawing?.hasInput == true else { return false }
        if drawing?.cancelHold() != true { _ = drawing?.removeLast() }
        editor.onRequestViewportRedraw?()
        return true
    }

    // MARK: - Pointer and keys

    private func place(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }
    private func hit(_ surface: () -> CurveDrawing.Hit?) -> CurveDrawing.Hit? { settings.plane == .surface ? surface() : nil }

    func hover(_ p: NSPoint, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) {
        guard let view else { return }
        drawing?.hover(at: place(p), lens: view.canvas, hit: hit(surface))
        editor.onRequestViewportRedraw?()
    }

    func press(_ p: NSPoint, pressure: Double, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) {
        guard let view else { return }
        do { if try drawing?.press(at: place(p), pressure: pressure, lens: view.canvas, hit: hit(surface)) == true { finish(editor: editor) } }
        catch { editor.reportTransientError(error.localizedDescription) }
        editor.onRequestViewportRedraw?()
    }

    func drag(_ p: NSPoint, pressure: Double, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) {
        guard let view else { return }
        drawing?.drag(to: place(p), pressure: pressure, lens: view.canvas, hit: settings.mode == .freehand ? hit(surface) : nil)
        editor.onRequestViewportRedraw?()
    }

    func release(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let view else { _ = drawing?.cancelHold(); return }
        do { if try drawing?.release(at: place(p), lens: view.canvas) == true { finish(editor: editor) } }
        catch { editor.reportTransientError(error.localizedDescription) }
        editor.onRequestViewportRedraw?()
    }

    func leave(editor: DocumentEditorState) {
        guard isActive, !isHolding else { return }
        drawing?.leave()
        editor.onRequestViewportRedraw?()
    }

    /// Escape first drops what is held, then the whole drawing.
    func key(_ code: UInt16, editor: DocumentEditorState) -> Bool {
        switch code {
        case 36, 76: finish(editor: editor)
        case 53: if drawing?.cancelHold() != true { stop(editor: editor) }
        case 51, 117: _ = removeLast(editor: editor)
        default: return false
        }
        editor.onRequestViewportRedraw?()
        return true
    }

    func overlay(lens: CanvasLens, editor: DocumentEditorState) -> SketchOverlayState? {
        drawing.map { SketchOverlayState(drawing: $0, lens: lens) }
    }
}
