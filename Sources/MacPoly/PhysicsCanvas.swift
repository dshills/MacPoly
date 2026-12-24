import Foundation
import PolyCore
import PolyMetal
import simd

/// Shows physics on the canvas, and selects, moves and turns joints there. Every change is one document command.
/// Which joint is selected lives in `DocumentEditorState.selectedPhysicsJointID`.
@MainActor @Observable
final class PhysicsCanvas {
    /// The joint as a drag shows it before it is applied.
    private var live: PhysicsJoint?
    private struct Drag {
        let joint: PhysicsJoint
        let object: simd_double4x4
        let position: SIMD3<Double>
        let rotation: Quatd
        /// The second object, while the drag moves the end it holds.
        let end: simd_double4x4?
        let movesEnd: Bool
    }
    @ObservationIgnored private var start: Drag?
    @ObservationIgnored private let builder = PhysicsOverlayBuilder()

    /// The spring or distance joint that is held by its second end.
    private var heldByEnd: UUID?

    var isDragging: Bool { start != nil }

    // MARK: - Selection

    /// The selected joint, also while it is dragged. Nil in the stages and modes where joints are not shown.
    func selected(in editor: DocumentEditorState) -> PhysicsJoint? {
        guard let id = editor.selectedPhysicsJointID, editor.selection.mode == .object, editor.workspace != .render, !editor.rig.owns(editor),
              editor.overlayOptions.showPhysics else { return nil }
        if let live, live.id == id { return live }
        return editor.snapshot.physics?.joints.first { $0.id == id }
    }

    /// Selects the joint under a point of the canvas. Its first object is selected with it unless one of the two already is,
    /// so that the inspector shows where the joint belongs.
    func pick(at point: SIMD2<Double>, size: SIMD2<Double>, in editor: DocumentEditorState) -> Bool {
        guard editor.selection.mode == .object, editor.workspace != .render, editor.overlayOptions.showPhysics, !editor.hasActivePreview,
              !editor.rig.owns(editor),
              editor.snapshot.physics?.joints.isEmpty == false, let packet = editor.currentPacket else { return false }
        let view = PhysicsView(camera: packet.activeCamera, size: size)
        let symbols = builder.symbols(of: editor.snapshot, packet: packet, selection: editor.selection,
                                      selectedJoint: editor.selectedPhysicsJointID, view: view, style: .init())
        guard let id = PhysicsJointSymbol.pick(symbols, at: point, view: view), let symbol = symbols.first(where: { $0.id == id }),
              let joint = editor.snapshot.physics?.joints.first(where: { $0.id == id }) else { return false }
        let chosen = editor.selection.selectedObjectIDs
        if !chosen.contains(joint.first), !(joint.second.map(chosen.contains) ?? false) {
            editor.updateSelection { $0.selectSingleObject(joint.first) }
        }
        editor.references.deselect()
        editor.selectedPhysicsJointID = id
        heldByEnd = symbol.isOnEnd(point, view: view) ? id : nil
        editor.onRequestViewportRedraw?()
        return true
    }

    /// The handles are on the second end of the selected joint.
    func holdsEnd(in editor: DocumentEditorState) -> Bool {
        guard let joint = selected(in: editor) else { return false }
        return joint.hasTwoEnds && heldByEnd == joint.id
    }

    /// Where the selected joint, or the end of it that is held, is in the world.
    func pose(in editor: DocumentEditorState) -> (position: SIMD3<Double>, rotation: Quatd)? {
        guard let joint = selected(in: editor), let packet = editor.currentPacket, let world = packet.worldMatrices[joint.first],
              let pose = joint.pose(on: world) else { return nil }
        guard holdsEnd(in: editor), let end = PhysicsOverlayBuilder.secondEnd(of: joint, snapshot: editor.snapshot, packet: packet) else { return pose }
        return (end, pose.rotation)
    }

    /// Where the handles stand. Nothing resizes a joint, and one that runs between two points has no direction of its own.
    func pivot(in editor: DocumentEditorState) -> SIMD3<Double>? {
        guard let joint = selected(in: editor), editor.activeGizmoTool != .scale,
              editor.activeGizmoTool != .rotate || !joint.hasTwoEnds else { return nil }
        return pose(in: editor)?.position
    }

    // MARK: - Drawing

    func overlay(in editor: DocumentEditorState, backdrop: ViewportBackdrop?) -> PhysicsOverlayState? {
        guard editor.workspace != .render, editor.overlayOptions.showPhysics, let packet = editor.currentPacket else { return nil }
        builder.onReady = { [weak editor] in editor?.onRequestViewportRedraw?() }
        let size = SIMD2(Double(editor.viewportSizePoints.width), Double(editor.viewportSizePoints.height))
        return builder.overlay(of: editor.snapshot, packet: packet, selection: editor.selection, selectedJoint: selected(in: editor)?.id,
                               holdsEnd: holdsEnd(in: editor), changedJoint: live, view: PhysicsView(camera: packet.activeCamera, size: size), style: .init(backdrop: backdrop))
    }

    // MARK: - Dragging the handles

    func beginDrag(in editor: DocumentEditorState) -> Bool {
        guard let joint = selected(in: editor), let packet = editor.currentPacket, let world = packet.worldMatrices[joint.first],
              let pose = pose(in: editor) else { return false }
        start = Drag(joint: joint, object: world, position: pose.position, rotation: pose.rotation,
                     end: joint.second.flatMap { packet.worldMatrices[$0] }, movesEnd: holdsEnd(in: editor))
        live = joint
        return true
    }

    func drag(_ delta: GizmoDragDelta, session: GizmoDragSession, in editor: DocumentEditorState) {
        guard let start else { return }
        var joint = start.joint, position = start.position, rotation = start.rotation
        switch session.tool {
        case .translate: position += delta.translationDelta
        case .rotate: rotation = Quatd(axis: delta.rotationAxis, angleRadians: delta.rotationAngleRadians) * rotation
        case .scale, .select: return
        }
        if start.movesEnd {
            guard session.tool == .translate, joint.setSecondEnd(position, on: start.end) else { return }
            live = joint
            editor.onRequestViewportRedraw?()
            return
        }
        guard joint.setPose(position: position, rotation: rotation, on: start.object) else { return }
        // Only what the tool changes, without rounding in the rest.
        if session.tool == .translate { joint.rotation = start.joint.rotation } else { joint.position = start.joint.position }
        live = joint
        editor.onRequestViewportRedraw?()
    }

    func endDrag(in editor: DocumentEditorState) -> Bool {
        guard let before = start?.joint, let joint = live else { cancelDrag(); return false }
        cancelDrag()
        guard joint != before else { editor.onRequestViewportRedraw?(); return false }
        return change(joint.rotation != before.rotation ? "Turn Joint" : "Move Joint", in: editor) { joints in
            guard let index = joints.firstIndex(where: { $0.id == joint.id }) else { return }
            joints[index].position = joint.position
            joints[index].rotation = joint.rotation
            joints[index].secondPosition = joint.secondPosition
        }
    }

    func cancelDrag() {
        start = nil
        live = nil
    }

    // MARK: - Changes

    func remove(_ id: UUID, in editor: DocumentEditorState) {
        if change("Remove Joint", in: editor, { $0.removeAll { $0.id == id } }), editor.selectedPhysicsJointID == id {
            editor.selectedPhysicsJointID = nil
        }
    }

    private func change(_ label: String, in editor: DocumentEditorState, _ edit: (inout [PhysicsJoint]) -> Void) -> Bool {
        guard let physics = editor.committedSnapshot.physics else { return false }
        var joints = physics.joints
        edit(&joints)
        guard joints != physics.joints else { return false }
        return editor.commit(.batch(commands: [.setScenePhysics(world: physics.world, joints: joints)], label: label))
    }
}
