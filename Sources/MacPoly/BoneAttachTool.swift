import AppKit
import Observation
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Puts objects on bones: choose the object, run the command, click a bone. Also draws the line from an object to the bone that holds it.
@MainActor @Observable
final class BoneAttachTool {
    static let commands: Set<String> = ["object.attachToBone", "object.pickUpHere", "object.letGoHere", "object.detachFromBone"]

    enum Purpose: Equatable {
        case attach, pickUp
        var title: String { self == .attach ? "Attach to Bone" : "Pick Up Here" }
    }
    struct Choice: Identifiable, Equatable {
        let skeletonID: SkeletonID, jointID: JointID, name: String
        var id: JointID { jointID }
    }

    private(set) var purpose: Purpose?
    private(set) var objects = [ObjectID]()
    var place = BoneAttachmentMotion.Place.keep
    private(set) var hovered: JointID?
    @ObservationIgnored private var held: (key: HeldKey, links: [ObjectID: BoneLink])?
    @ObservationIgnored private var frames = [ObjectID: (key: HeldKey, frame: simd_double4x4?)]()
    private struct HeldKey: Equatable { let revision: UInt64, clip: ClipID?, frame: Int, ids: [ObjectID] }

    // MARK: - Commands

    func run(_ id: String, editor: DocumentEditorState) {
        switch id {
        case "object.attachToBone": start(.attach, editor: editor)
        case "object.pickUpHere": start(.pickUp, editor: editor)
        case "object.letGoHere": letGo(props(in: editor), editor: editor)
        case "object.detachFromBone": detach(props(in: editor), editor: editor)
        default: break
        }
    }

    /// The selected objects that a bone can hold. A character is moved by its own bones.
    private func props(in editor: DocumentEditorState) -> [ObjectID] {
        editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0].map { $0.kind.meshData?.skinBinding == nil } ?? false }
    }

    func start(_ next: Purpose, editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        guard !editor.hasActivePreview else { return editor.reportTransientError("Apply or cancel the active preview first.") }
        guard editor.snapshot.skeletons.values.contains(where: { !$0.joints.isEmpty }) else {
            return editor.reportTransientError("No character here has bones yet. Select its mesh and choose Add Human Rig, then attach this to a hand.")
        }
        let chosen = props(in: editor)
        guard !chosen.isEmpty else { return editor.reportTransientError("Select the object to attach first, such as a sword or a hat.") }
        // A bone that is chosen already, with the object beside its character, needs no second click.
        if editor.rig.isPosing(editor), let rig = editor.rig.skeletonID, editor.rig.bones.count == 1, let bone = editor.rig.bones.first {
            place = .keep
            return finish(next, chosen, rig, bone, editor)
        }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return }
        editor.rig.stop(editor: editor)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        editor.setTexturePaintMode(false)
        if editor.workspace == .render { editor.setWorkspace(.animate) }
        editor.statusBannerMessage = nil
        (purpose, objects, hovered, place) = (next, chosen, nil, .keep)
        redraw(editor)
    }

    func cancel(editor: DocumentEditorState) {
        (purpose, objects, hovered) = (nil, [], nil)
        redraw(editor)
    }

    /// True while a click in the canvas chooses a bone.
    func owns(_ editor: DocumentEditorState) -> Bool {
        purpose != nil && editor.selection.mode == .object && editor.workspace != .render
            && objects.contains { editor.snapshot.objects[$0] != nil } && !editor.snapshot.skeletons.isEmpty
    }

    func names(_ editor: DocumentEditorState) -> String {
        let known = objects.compactMap { editor.snapshot.objects[$0]?.name }
        return known.count == 1 ? "“\(known[0])”" : "\(known.count) objects"
    }

    /// Every bone by character, for the list in the panel. The canvas is not the only way to choose one.
    func choices(_ editor: DocumentEditorState) -> [(name: String, bones: [Choice])] {
        editor.snapshot.skeletons.values.filter { !$0.joints.isEmpty }.map { rig in
            (editor.snapshot.character(of: rig.id).flatMap { editor.snapshot.objects[$0]?.name } ?? rig.name,
             rig.joints.map { Choice(skeletonID: rig.id, jointID: $0.id, name: $0.name) })
        }.sorted { $0.0 < $1.0 }
    }

    func choose(_ choice: Choice, editor: DocumentEditorState) {
        guard let purpose, owns(editor) else { return }
        finish(purpose, objects, choice.skeletonID, choice.jointID, editor)
    }

    private func finish(_ purpose: Purpose, _ ids: [ObjectID], _ rig: SkeletonID, _ joint: JointID, _ editor: DocumentEditorState) {
        let done = change(editor) { scene, moment in
            let link = try BoneAttachmentMotion.link(rig, joint, in: scene)
            return purpose == .attach
                ? try BoneAttachmentMotion.attach(ids, to: link, place: place, in: scene, at: moment)
                : try BoneAttachmentMotion.pickUp(ids, with: link, place: place, in: scene, at: moment)
        } onCue: { purpose == .pickUp }
        guard done else { return }
        cancel(editor: editor)
    }

    func pickUp(_ ids: [ObjectID], _ rig: SkeletonID, _ joint: JointID, editor: DocumentEditorState) {
        place = .keep
        finish(.pickUp, ids, rig, joint, editor)
    }

    func letGo(_ ids: [ObjectID], editor: DocumentEditorState) {
        change(editor) { try BoneAttachmentMotion.letGo(ids, in: $0, at: $1) } onCue: { true }
    }

    func detach(_ ids: [ObjectID], only constraints: Set<UUID>? = nil, editor: DocumentEditorState) {
        change(editor) { try BoneAttachmentMotion.detach(ids, only: constraints, in: $0, at: $1) } onCue: { false }
    }

    /// One undo step for everything, with the notes that a person should read.
    @discardableResult
    private func change(_ editor: DocumentEditorState, _ make: (DocumentSnapshot, BoneAttachmentMotion.Moment) throws -> BoneAttachmentChange,
                        onCue: () -> Bool) -> Bool {
        guard editor.personMayEdit() else { return false }
        do {
            var scene = editor.committedSnapshot, moment = editor.attachmentMoment, setup: DocumentCommand?
            if onCue() { (scene, moment, setup) = try BoneAttachmentMotion.withAnimation(scene, moment) }
            let change = try make(scene, moment)
            guard editor.commit(.batch(commands: [setup, .changeAttachments(change)].compactMap { $0 }, label: change.label)) else { return false }
            editor.statusBannerMessage = change.notes.isEmpty ? nil : change.notes.joined(separator: " ")
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    // MARK: - Canvas

    private func bone(at point: NSPoint, _ view: QuadDrawTool.Lens?, _ editor: DocumentEditorState) -> Choice? {
        guard let view, let rigs = editor.currentPacket?.skeletons else { return nil }
        let id = BonePicker(bones: rigs.flatMap(\.bones), viewProjection: view.viewProjection, viewport: view.size).bone(at: SIMD2(point.x, point.y))
        guard let id, let rig = rigs.first(where: { $0.bones.contains { $0.jointID == id } }), let name = rig.bones.first(where: { $0.jointID == id })?.name else { return nil }
        return Choice(skeletonID: rig.id, jointID: id, name: name)
    }

    func hover(_ point: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        hover(bone(at: point, view, editor)?.jointID, editor)
        return true
    }

    func hover(_ id: JointID?, _ editor: DocumentEditorState) {
        guard hovered != id else { return }
        hovered = id
        redraw(editor)
    }

    func press(_ point: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        // A click beside every bone keeps asking, so a near miss costs nothing.
        if let choice = bone(at: point, view, editor) { choose(choice, editor: editor) }
        return true
    }

    func key(_ code: UInt16, editor: DocumentEditorState) -> Bool {
        guard code == 53, owns(editor) else { return false }
        cancel(editor: editor)
        return true
    }

    /// The one selected object that has an attachment, for the card on the canvas.
    func shownObject(_ editor: DocumentEditorState) -> (object: SceneObject, constraint: ObjectConstraint, attachment: BoneAttachment)? {
        guard purpose == nil, editor.selection.mode == .object, editor.workspace != .render, editor.selection.selectedObjectIDs.count == 1,
              editor.modalSession == nil, let object = editor.activeObject else { return nil }
        let own = object.constraints.filter { $0.enabled && $0.kind.attachment != nil }, now = holder(of: object.id, editor)
        guard let constraint = own.last(where: { $0.kind.attachment?.bone == now }) ?? own.last, let attachment = constraint.kind.attachment else { return nil }
        return (object, constraint, attachment)
    }

    /// True when the selected object could be put on a bone, and is not.
    func couldAttach(_ editor: DocumentEditorState) -> Bool {
        guard editor.selection.mode == .object, let object = editor.activeObject, editor.selection.selectedObjectIDs.contains(object.id), !object.isAttachedToBone else { return false }
        switch object.kind { case .mesh(let mesh) where mesh.skinBinding == nil: break; default: return false }
        return editor.snapshot.objects.values.contains { $0.kind.meshData?.skinBinding != nil }
    }

    /// Where the name of the bone under the pointer is written, in the points of the canvas.
    func label(_ editor: DocumentEditorState, in size: CGSize) -> (name: String, at: CGPoint)? {
        guard owns(editor), let hovered, let packet = editor.currentPacket, size.width > 1, size.height > 1,
              let bone = packet.skeletons.lazy.flatMap(\.bones).first(where: { $0.jointID == hovered }),
              let at = CameraMath.project(worldPoint: (bone.headWorld + bone.tailWorld) / 2, viewProjection: packet.activeCamera.viewProjMatrix, viewportSize: SIMD2(size.width, size.height)) else { return nil }
        return (bone.name, CGPoint(x: min(max(at.x, 60), size.width - 60), y: min(max(at.y - 26, 20), size.height - 20)))
    }

    func hoveredName(_ editor: DocumentEditorState) -> String? {
        hovered.flatMap { id in editor.snapshot.skeletons.values.lazy.flatMap(\.joints).first { $0.id == id }?.name }
    }

    /// The bones to choose from while picking.
    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let rigs = editor.currentPacket?.skeletons else { return nil }
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        let bones = rigs.flatMap(\.bones)
        overlay.lines = [.init(bones.flatMap { [$0.headWorld, $0.tailWorld] }, color: SIMD4(0.22, 0.74, 0.97, 1))]
        overlay.points = [.init(bones.map(\.headWorld), color: SIMD4(0.22, 0.74, 0.97, 1), size: 6)]
        if let bone = bones.first(where: { $0.jointID == hovered }) {
            RigTool.addBone(bone, to: &overlay)
            overlay.lines.append(.init(origins(objects, editor).flatMap { [$0, bone.headWorld] }, color: RigTool.highlight))
        }
        return overlay
    }

    /// A line from each selected object to the bone that holds it at this frame.
    func addLinks(to sketch: inout SketchOverlayState?, editor: DocumentEditorState) {
        guard !owns(editor), editor.selection.mode == .object, editor.workspace != .render, editor.snapshot.usesBoneAttachments else { return }
        let links = holders(editor)
        guard !links.isEmpty, let bones = editor.currentPacket?.skeletons.flatMap(\.bones) else { return }
        var lines = [SIMD3<Double>](), ends = [SIMD3<Double>]()
        for (id, link) in links {
            guard let from = origins([id], editor).first, let bone = bones.first(where: { $0.jointID == link.jointID }) else { continue }
            lines += [from, bone.headWorld, bone.headWorld, bone.tailWorld]
            ends += [from, bone.headWorld]
        }
        var result = sketch ?? SketchOverlayState()
        result.isOnTop = true
        result.lines.append(.init(lines, color: RigTool.highlight))
        result.points.append(.init(ends, color: RigTool.highlight, size: 6))
        sketch = result
    }

    private func origins(_ ids: [ObjectID], _ editor: DocumentEditorState) -> [SIMD3<Double>] {
        ids.compactMap { editor.currentPacket?.worldMatrices[$0]?.transformPoint(.zero) }
    }

    /// Which bones hold the selected objects at the shown frame. Kept until something changes, because every drawing asks.
    private func holders(_ editor: DocumentEditorState) -> [ObjectID: BoneLink] {
        let ids = Array(editor.selection.selectedObjectIDs.filter { editor.snapshot.objects[$0]?.isAttachedToBone == true }.prefix(16))
        guard !ids.isEmpty else { return [:] }
        let moment = editor.attachmentMoment, key = HeldKey(revision: editor.snapshot.revision, clip: moment.clipID, frame: moment.frame, ids: ids)
        if let held, held.key == key { return held.links }
        // While a preview changes the scene, its revision stays the same.
        var links = [ObjectID: BoneLink]()
        for id in ids { links[id] = BoneAttachmentMotion.holder(of: id, in: editor.snapshot, at: moment) }
        held = (key, links)
        return links
    }

    func holder(of id: ObjectID, _ editor: DocumentEditorState) -> BoneLink? {
        let known = holders(editor)
        if held?.key.ids.contains(id) == true { return known[id] }
        return BoneAttachmentMotion.holder(of: id, in: editor.snapshot, at: editor.attachmentMoment)
    }

    /// The frame of the bone that carries an object, for moving it on its bone. Kept during a drag.
    func frame(of id: ObjectID, _ editor: DocumentEditorState) -> simd_double4x4? {
        guard editor.committedSnapshot.objects[id]?.isAttachedToBone == true else { return nil }
        let moment = editor.attachmentMoment, key = HeldKey(revision: editor.committedSnapshot.revision, clip: moment.clipID, frame: moment.frame, ids: [id])
        if let known = frames[id], known.key == key { return known.frame }
        let frame = BoneAttachmentMotion.frames(of: [id], in: editor.committedSnapshot, at: moment)[id]
        frames = frames.filter { $0.value.key.revision == key.revision }
        frames[id] = (key, frame)
        return frame
    }

    private func redraw(_ editor: DocumentEditorState) { editor.onRequestViewportRedraw?() }
}
