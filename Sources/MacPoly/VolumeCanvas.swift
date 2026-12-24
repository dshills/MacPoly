import Foundation
import Observation
import PolyCore
import PolyEvaluation
import simd

/// Resizes the box of a volume by its sides, and picks emitters and obstacles, on the canvas. It has no interface code, so the
/// unit tests drive it with made-up points.
@MainActor
@Observable
final class VolumeCanvas {
    /// The side under the pointer, or the one that is dragged.
    private(set) var hovered: GasSettings.Side?
    /// What the next click on a shape does.
    private(set) var picking: (volume: ObjectID, list: VolumeSourceList)?
    /// The length of the dragged side.
    private(set) var length: Double?
    /// Why the present length cannot be used.
    private(set) var problem: String?

    private struct Drag {
        let id: ObjectID
        let side: VolumeBoxDrag
        let bothSides: Bool
        /// The document as it was. The drag always measures from it.
        let document: DocumentSnapshot
        let kind: SceneVolume.Kind
    }
    @ObservationIgnored private var drag: Drag?

    var isDragging: Bool { drag != nil }

    /// "Height 2.4", for the readout on the canvas. The unit is the caller's.
    var draggedSide: GasSettings.Side? { drag?.side.side }

    // MARK: - Handles

    /// True when the drawing has to change.
    func hover(_ point: SIMD2<Double>?, box: VolumeBox?, _ view: VolumeView?) -> Bool {
        guard !isDragging else { return false }
        var side: GasSettings.Side?
        if let point, let box, let view { side = box.handle(at: point, view) }
        guard side != hovered else { return false }
        hovered = side
        return true
    }

    /// Takes hold of the handle under a point. False when there is none, or when the box cannot change.
    func press(at point: SIMD2<Double>, on id: ObjectID, box: VolumeBox, _ view: VolumeView, in host: some VolumeHost) -> Bool {
        let document = host.volumeDocument
        guard !isDragging, !host.isVolumeBlocked, let kind = document.objects[id]?.volume?.kind, !document.effectiveLocked(objectID: id),
              let side = box.handle(at: point, view), let start = VolumeBoxDrag(side, of: box, at: point, view),
              host.beginVolumePreview(label: "Resize \(kind.title)") else { return false }
        drag = Drag(id: id, side: start, bothSides: VolumeResize.keepsMiddle(id, in: document), document: document, kind: kind)
        hovered = side
        length = box.size[side.axis]
        problem = nil
        return true
    }

    func move(to point: SIMD2<Double>, _ view: VolumeView, rounded: Bool = false, in host: some VolumeHost) {
        guard let drag, let new = drag.side.length(at: point, view, bothSides: drag.bothSides, rounded: rounded), new != length else { return }
        let side = drag.side.side
        length = new
        // Back at the start there is nothing to change, but the picture still has to go back.
        let command = VolumeResize.command(drag.id, axis: side.axis, to: new, moving: side, in: drag.document)
            ?? .setVolume(objectID: drag.id, drag.document.objects[drag.id]?.volume)
        problem = host.updateVolumePreview(command)
    }

    /// Applies the drag as one undo step. A press without a move changes nothing.
    @discardableResult
    func release(in host: some VolumeHost) -> Bool {
        guard let drag else { return false }
        let isNew = length != drag.side.box.size[drag.side.side.axis] && problem == nil
        end()
        guard isNew else { host.cancelVolumePreview(); return false }
        return host.commitVolumePreview()
    }

    /// Puts the box back.
    func cancel(in host: some VolumeHost) {
        guard isDragging else { return }
        end()
        host.cancelVolumePreview()
    }

    private func end() {
        drag = nil
        length = nil
        problem = nil
    }

    // MARK: - Emitters and obstacles

    func startPicking(_ list: VolumeSourceList, for id: ObjectID) { picking = (id, list) }
    func stopPicking() { picking = nil }

    /// Puts the clicked object in the list. Returns what to tell the artist. Nil when it worked.
    /// After a wrong click the artist may simply click again.
    func pick(_ object: ObjectID?, in host: some VolumeHost) -> String? {
        guard let picking else { return nil }
        let document = host.volumeDocument
        guard let volume = document.objects[picking.volume]?.volume, volume.needsBake else { self.picking = nil; return nil }
        guard let object else { return "Click a shape, or press Escape to stop picking." }
        if let problem = picking.list.refusal(of: object, for: volume, in: document) { return problem }
        guard host.applyVolume(.setVolume(objectID: picking.volume, picking.list.adding(object, to: volume))) else {
            return "‘\(document.objects[object]?.name ?? "")’ could not be added."
        }
        self.picking = nil
        return nil
    }
}
