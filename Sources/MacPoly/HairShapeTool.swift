import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd
import SwiftUI

/// Bends the locks of drawn hair in the 3D view. The chosen layer shows its guides, and every point of them can be dragged.
@MainActor @Observable
final class HairShapeTool {
    /// How near the pointer has to be to a point of a guide, in points of the screen.
    static let reach = 11.0

    private(set) var hair: ObjectID?
    /// The layer that is chosen, here and in the panel.
    private(set) var layer: HairLayer.ID?
    /// The lock that was touched last. Delete removes it.
    private(set) var chosen: HairGuideDrag.Handle?
    private var held: HairGuideDrag?
    private var bent: HairLayer?
    @ObservationIgnored private var canvas: (revision: UInt64, generation: UInt64, head: HairHead, world: simd_double4x4, bone: simd_double4x4)?

    typealias Sight = (origin: SIMD3<Double>, direction: SIMD3<Double>)
    var isDragging: Bool { held != nil }

    func owns(_ editor: DocumentEditorState) -> Bool { hair.map { HairDrawTool.canWork(on: $0, in: editor) } ?? false }

    func toggle(_ id: ObjectID, editor: DocumentEditorState) {
        if owns(editor), hair == id { return stop(editor: editor) }
        HairDrawTool.makeRoom(in: editor)
        (hair, chosen, held, bent) = (id, nil, nil, nil)
        editor.onRequestViewportRedraw?()
    }

    func stop(editor: DocumentEditorState) {
        (hair, chosen, held, bent, canvas) = (nil, nil, nil, nil, nil)
        editor.onRequestViewportRedraw?()
    }

    /// The panel chooses a layer.
    func choose(_ id: HairLayer.ID?, editor: DocumentEditorState) {
        (layer, chosen) = (id, nil)
        editor.onRequestViewportRedraw?()
    }

    private func layers(_ editor: DocumentEditorState) -> [HairLayer] { hair.flatMap { editor.snapshot.objects[$0]?.hair?.layers } ?? [] }
    private func picked(_ editor: DocumentEditorState) -> HairLayer? { let all = layers(editor); return all.first { $0.id == layer } ?? all.first }

    /// The head as it is shown now. Finding it takes a moment, so it is kept until the scene changes.
    private func stage(_ editor: DocumentEditorState) -> (head: HairHead, world: simd_double4x4)? {
        let scene = editor.snapshot
        guard let hair, let wearer = scene.wearer(ofHair: hair), let rig = scene.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID, let bones = scene.skeletons[rig], let top = try? HumanBones(bones).head,
              let bone = editor.currentPacket?.skeletons.first(where: { $0.id == rig })?.jointWorldMatrices[top] else { return nil }
        if let canvas, canvas.revision == scene.revision, canvas.generation == scene.generation, canvas.bone == bone { return (canvas.head, canvas.world) }
        guard let found = try? scene.hairCanvas(of: wearer, bone: { $0 == top ? bone : nil }) else { return nil }
        canvas = (scene.revision, scene.generation, found.head, found.world, bone)
        return found
    }

    private func ray(_ sight: Sight, _ world: simd_double4x4) -> HairGuideDrag.Ray? {
        let back = world.inverse
        return .init(origin: back.transformPoint(sight.origin), direction: back.transformDirection(sight.direction))
    }

    /// `beside` looks past the pointer, as far away as it reaches. Says whether a lock is held now.
    func press(_ sight: Sight, beside: Sight, editor: DocumentEditorState) {
        guard let stage = stage(editor), let ray = ray(sight, stage.world), let side = self.ray(beside, stage.world) else { return }
        defer { editor.onRequestViewportRedraw?() }
        let all = layers(editor)
        guard let handle = HairGuideDrag.handle(under: ray, beside: side, in: all, chosen: picked(editor)?.id) else { chosen = nil; return }
        // Another layer is chosen first, so that nobody bends a lock whose points did not show.
        guard handle.layer == picked(editor)?.id else { (layer, chosen) = (handle.layer, handle); return }
        (layer, chosen, held) = (handle.layer, handle, HairGuideDrag(handle, in: all, on: stage.head, ray: ray))
    }

    func drag(_ sight: Sight, editor: DocumentEditorState) {
        guard let held, let stage = stage(editor), let ray = ray(sight, stage.world), let next = held.bent(to: ray) else { return }
        bent = next
        editor.onRequestViewportRedraw?()
    }

    func release(editor: DocumentEditorState) {
        let next = bent
        (held, bent) = (nil, nil)
        editor.onRequestViewportRedraw?()
        guard let next else { return }
        commit("Bend Lock", editor: editor) { style in
            guard let at = style.layers?.firstIndex(where: { $0.id == next.id }) else { return }
            style.layers?[at] = next
        }
    }

    /// Delete removes the chosen lock. Without one the key does nothing here, and the character stays.
    func remove(editor: DocumentEditorState) {
        guard let handle = chosen, held == nil else { return editor.reportTransientError("Click a lock first, then Delete removes it.") }
        chosen = nil
        commit("Remove Lock", editor: editor) { $0 = try $0.removing(handle) }
    }

    private func commit(_ label: String, editor: DocumentEditorState, _ change: (inout HairStyle) throws -> Void) {
        do {
            let scene = editor.committedSnapshot
            guard let hair, var style = scene.objects[hair]?.hair, let wearer = scene.wearer(ofHair: hair), let rig = scene.objects[wearer]?.kind.meshData?.skinBinding?.skeletonID else { return }
            try change(&style)
            let made = try scene.hairCommand(style, on: wearer, replacing: hair), command = try HairMotion.adding(to: made.command, of: rig, in: scene)
            _ = editor.commit(.batch(commands: [command, .selectObjects(ids: [editor.selection.activeObjectID ?? wearer])], label: label))
            if let message = made.newBones.message { editor.reportTransientError(message) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Escape first lets go of the lock in hand, then of the tool.
    func escape(editor: DocumentEditorState) {
        if held == nil { stop(editor: editor) } else {
            (held, bent) = (nil, nil)
            editor.onRequestViewportRedraw?()
        }
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let shown = bent ?? picked(editor), let world = stage(editor)?.world else { return nil }
        var lines: [SIMD3<Double>] = [], bright = lines, dots = lines, big = lines
        for flipped in shown.isMirrored ? [false, true] : [false] {
            for (g, guide) in shown.guides.enumerated() {
                let isChosen = chosen?.layer == shown.id && chosen?.guide == g, path = guide.map { world.transformPoint(flipped ? [-$0.x, $0.y, $0.z] : $0) }, pairs = zip(path, path.dropFirst()).flatMap { [$0, $1] }
                if isChosen { bright += pairs } else { lines += pairs }
                for (p, at) in path.enumerated() { if isChosen, chosen?.point == p, chosen?.isFlipped == flipped { big.append(at) } else { dots.append(at) } }
            }
        }
        var sketch = SketchOverlayState()
        sketch.isOnTop = true
        sketch.lines = [.init(lines, color: [0.36, 0.72, 1, 0.75]), .init(bright, color: [1, 0.72, 0.25, 1])].filter { !$0.positions.isEmpty }
        sketch.points = [.init(dots, color: [0.36, 0.72, 1, 1], size: 7), .init(big, color: [1, 0.72, 0.25, 1], size: 11)].filter { !$0.positions.isEmpty }
        return sketch
    }
}
