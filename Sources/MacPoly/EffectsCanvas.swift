import Foundation
import PolyCore
import PolyMetal
import simd

/// Forces, hidden emitters and the breaking point on the canvas. A force is an ordinary object, so the handles, snapping, undo and
/// Delete work on it as they do everywhere. This only draws it and finds it under a click.
@MainActor @Observable
final class EffectsCanvas {
    /// The object whose breaking point the next click sets.
    private(set) var pointTarget: ObjectID?

    private func view(_ editor: DocumentEditorState) -> PhysicsView? {
        guard let camera = editor.currentPacket?.activeCamera else { return nil }
        return PhysicsView(camera: camera, size: SIMD2(Double(editor.viewportSizePoints.width), Double(editor.viewportSizePoints.height)))
    }

    private func isShown(_ editor: DocumentEditorState) -> Bool {
        editor.workspace != .render && editor.overlayOptions.showPhysics && editor.selection.mode == .object
    }

    /// Draws into the same pass as collision shapes and joints.
    func overlay(over physics: PhysicsOverlayState?, in editor: DocumentEditorState, backdrop: ViewportBackdrop?) -> PhysicsOverlayState? {
        guard isShown(editor), let packet = editor.currentPacket, let view = view(editor) else { return physics }
        var symbols = EffectSymbol.symbols(of: editor.snapshot, packet: packet, selection: editor.selection, view: view, backdrop: backdrop)
        if let object = editor.activeObject, let focus = editor.effects.settings(for: object.id).focus {
            symbols.append(EffectSymbol(focus: focus, view: view, backdrop: backdrop))
        }
        guard !symbols.isEmpty else { return physics }
        var state = physics ?? PhysicsOverlayState()
        for symbol in symbols { state.add(symbol) }
        return state
    }

    /// Selects the force or hidden emitter under a point of the canvas. Shift adds it to the selection or takes it out.
    func pick(at point: SIMD2<Double>, toggle: Bool, in editor: DocumentEditorState) -> Bool {
        guard isShown(editor), !editor.hasActivePreview, let packet = editor.currentPacket, let view = view(editor) else { return false }
        let symbols = EffectSymbol.symbols(of: editor.snapshot, packet: packet, selection: editor.selection, view: view)
        guard let id = EffectSymbol.pick(symbols, at: point, view: view) else { return false }
        editor.updateSelection { selection in
            guard toggle else { return selection.selectSingleObject(id) }
            if let index = selection.selectedObjectIDs.firstIndex(of: id) {
                selection.selectedObjectIDs.remove(at: index)
                if selection.activeObjectID == id { selection.activeObjectID = selection.selectedObjectIDs.last }
            } else {
                selection.selectedObjectIDs.append(id)
                selection.activeObjectID = id
            }
        }
        return true
    }

    // MARK: - Breaking point

    func isChoosingPoint(in editor: DocumentEditorState) -> Bool {
        pointTarget != nil && pointTarget == editor.selection.activeObjectID && editor.selection.mode == .object && editor.workspace != .render
    }

    func choosePoint(on id: ObjectID, in editor: DocumentEditorState) {
        pointTarget = id
        editor.onRequestViewportRedraw?()
    }

    func stopChoosing(in editor: DocumentEditorState) {
        pointTarget = nil
        editor.onRequestViewportRedraw?()
    }

    /// The click landed on an object, or on nothing. Only the object that will break takes the point.
    func setPoint(_ hit: (id: ObjectID, place: SIMD3<Double>)?, in editor: DocumentEditorState) {
        guard let target = pointTarget else { return }
        guard let hit, hit.id == target, hit.place.isFinite else {
            return editor.reportTransientError("Click on ‘\(editor.snapshot.objects[target]?.name ?? "the object")’ where it should break the most.")
        }
        editor.effects.aim(at: hit.place, on: target)
        stopChoosing(in: editor)
    }
}
