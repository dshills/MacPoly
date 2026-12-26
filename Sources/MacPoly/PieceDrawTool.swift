import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Draws finished things on the canvas: a rope, a vine, a fence or any group that takes a path.
/// The real thing grows under the pointer through the document's preview, and lifting the pointer makes it one undo step.
@MainActor @Observable
final class PieceDrawTool {
    /// Everything that stays the same during one stroke, so that the growing object is one object.
    private struct Stroke {
        let surfaces: DrawingSurfaces
        let grain: Double
        let object = ObjectID(), mesh = MeshID(), white = MaterialID(), node = NodeID()
        var samples: [DrawnStroke.Sample]
        var step = 0
        var isShown = false
        var problem: String?
        /// Drawing waits as long as the last picture took, so a long stroke never falls behind the hand.
        var ready = ContinuousClock.now
    }

    private(set) var isActive = false
    private(set) var pieces: [DrawnPiece] = []
    private(set) var pieceID: NodeGroupID?
    var size = 1.0
    var calm = 0.5
    /// The most triangles one stroke should have. Longer strokes get simpler parts.
    var budget = 3_000
    /// What the stroke in hand, or the last one, has.
    private(set) var triangles: Int?
    private var stroke: Stroke?
    /// Pieces from the library that no stroke has brought into the project yet.
    private var guests: [DrawnPiece] = []

    static let budgets = [500, 1_000, 3_000, 10_000, 30_000]
    static let help = "Drag across a model. What you chose grows under the pointer. Undo takes back the last stroke, Esc stops."

    var piece: DrawnPiece? { pieces.first { $0.id == pieceID } }
    var isHolding: Bool { stroke != nil }
    var isOverBudget: Bool { (triangles ?? 0) > budget }

    /// The preview of a stroke is this tool's own. Any other preview has the canvas for itself.
    func owns(_ editor: DocumentEditorState) -> Bool { isActive && editor.workspace != .render && (isHolding || !editor.hasActivePreview) }

    /// Undo and edits of the project can add or remove groups while the bar is open.
    func refresh(_ editor: DocumentEditorState) {
        var now = editor.snapshot.drawnPieces()
        if !guests.isEmpty {
            let here = Set(editor.snapshot.geometryGroups.map(\.id))
            for guest in guests where !here.contains(guest.id) {
                if let i = now.firstIndex(where: { $0.id == guest.id }) { now[i] = guest } else { now.append(guest) }
            }
        }
        if now != pieces { pieces = now }
        if piece == nil { pieceID = pieces.first?.id }
    }

    func start(_ id: NodeGroupID? = nil, editor: DocumentEditorState) {
        guard editor.personMayEdit() else { return }
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return }
        guard editor.isMetalAvailable else { editor.reportTransientError("Drawing needs a Metal device."); return }
        refresh(editor)
        if let id {
            guard pieces.contains(where: { $0.id == id }) else {
                editor.reportTransientError("This group cannot be drawn. A group to draw with takes one curve and gives geometry.")
                return
            }
            pieceID = id
        }
        guard piece != nil else { return }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return }
        editor.stopPlayback()
        editor.curve.draw.stop(editor: editor)
        if editor.hairDraw.hair != nil { editor.hairDraw.stop(editor: editor) }
        if editor.hairShape.hair != nil { editor.hairShape.stop(editor: editor) }
        if editor.boneAttach.owns(editor) { editor.boneAttach.cancel(editor: editor) }
        editor.rig.stop(editor: editor)
        editor.lattice.stop(editor: editor)
        editor.groomTool.activeHost = nil
        editor.setTexturePaintMode(false)
        if editor.quadDraw.isActive { editor.quadDraw.stop(editor: editor) }
        if editor.workspace == .render { editor.setWorkspace(.model) }
        isActive = true
        triangles = nil
        editor.statusBannerMessage = Self.help
        editor.onRequestViewportRedraw?()
    }

    /// Draws with something from the library. It comes into the project with the first stroke.
    func start(with guest: DrawnPiece, editor: DocumentEditorState) {
        guard !isHolding else { return }
        guests.removeAll { $0.id == guest.id }
        guests.append(guest)
        start(guest.id, editor: editor)
    }

    func choose(_ id: NodeGroupID, editor: DocumentEditorState) {
        guard !isHolding, pieces.contains(where: { $0.id == id }) else { return }
        pieceID = id
        triangles = nil
        editor.onRequestViewportRedraw?()
    }

    func stop(editor: DocumentEditorState) {
        guard isActive else { return }
        drop(editor: editor)
        isActive = false
        triangles = nil
        if editor.statusBannerMessage == Self.help { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    /// Leaves the stroke in hand as if it had never been drawn. False when there is none.
    @discardableResult
    func drop(editor: DocumentEditorState) -> Bool {
        guard stroke != nil else { return false }
        stroke = nil
        triangles = nil
        editor.cancelVolumePreview()
        return true
    }

    // MARK: - The stroke

    func press(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard !isHolding, piece != nil, editor.personMayEdit(), let lens = view?.canvas, let ray = lens.ray(at: place(p)), let packet = editor.currentPacket else { return }
        let surfaces = DrawingSurfaces(packet)
        guard let hit = surfaces.hit(from: ray.origin, along: ray.direction) else {
            editor.reportTransientError(surfaces.isEmpty ? "There is nothing to draw on yet. Add a model or a floor first." : "Start the stroke on a model.")
            return
        }
        guard editor.beginVolumePreview(label: "Draw \(piece?.name ?? "")") else { return }
        triangles = 0
        stroke = Stroke(surfaces: surfaces, grain: lens.pointLength(at: hit.point) ?? 0, samples: [.init(hit.point, normal: hit.normal)])
    }

    func drag(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let lens = view?.canvas, extend(p, lens), let stroke, ContinuousClock.now >= stroke.ready else { return }
        show(editor: editor)
    }

    func release(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard stroke != nil else { return }
        if let lens = view?.canvas { _ = extend(p, lens) }
        show(editor: editor)
        guard let done = stroke, done.isShown, done.problem == nil else {
            // A click without a drag is no mistake worth a message.
            let problem = (stroke?.samples.count ?? 0) > 2 ? stroke?.problem : nil
            drop(editor: editor)
            if let problem { editor.reportTransientError(problem) }
            return
        }
        stroke = nil
        guard editor.commitVolumePreview() else { triangles = nil; return }
        editor.statusBannerMessage = Self.help
        editor.onRequestViewportRedraw?()
    }

    private func place(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }

    /// Beside every model the stroke goes on in the plane it left, so a gap does not break it.
    private func extend(_ p: NSPoint, _ lens: CanvasLens) -> Bool {
        guard var now = stroke, let last = now.samples.last, now.samples.count < CurveFit.sampleLimit, let ray = lens.ray(at: place(p)) else { return false }
        let next: DrawnStroke.Sample
        if let hit = now.surfaces.hit(from: ray.origin, along: ray.direction) { next = .init(hit.point, normal: hit.normal) }
        else if let out = last.normal, abs(simd_dot(out, ray.direction)) > 0.15, let point = lens.hit(at: place(p), plane: last.position, normal: out) { next = .init(point, normal: out) }
        else { return false }
        guard simd_distance(next.position, last.position) > now.grain * 0.5 else { return false }
        now.samples.append(next)
        stroke = now
        return true
    }

    private func show(editor: DocumentEditorState) {
        guard var now = stroke, let piece else { return }
        let begin = ContinuousClock.now
        do {
            let path = try DrawnStroke.path(now.samples, grain: now.grain, settings: piece.stroke(calm: calm, size: size), surface: now.surfaces.near)
            while true {
                let command = try editor.history.committedSnapshot.drawing(piece, along: path, size: size, step: now.step, as: now.object, mesh: now.mesh, white: now.white, node: now.node)
                now.problem = editor.updateVolumePreview(command)
                now.isShown = now.isShown || now.problem == nil
                guard now.problem == nil else { break }
                triangles = count(now.object, editor)
                // Only down: parts that change back and forth during a stroke would flicker.
                guard isOverBudget, now.step + 1 < DrawnPiece.steps, piece.values(step: now.step + 1) != piece.values(step: now.step) else { break }
                now.step += 1
            }
        } catch { now.problem = error.localizedDescription }
        let end = ContinuousClock.now
        now.ready = end + min(.milliseconds(120), end - begin)
        stroke = now
        editor.onRequestViewportRedraw?()
    }

    private func count(_ id: ObjectID, _ editor: DocumentEditorState) -> Int? {
        editor.currentPacket?.triangleCount(of: id)
    }

    /// Escape drops the stroke in hand first, then puts the tool away.
    func key(_ code: UInt16, editor: DocumentEditorState) -> Bool {
        switch code {
        case 53: if !drop(editor: editor) { stop(editor: editor) }
        case 36, 76: if !isHolding { stop(editor: editor) }
        default: return false
        }
        editor.onRequestViewportRedraw?()
        return true
    }
}

extension DocumentEditorState {
    /// Draws with a group from the library. `otherwise` is for groups that cannot be drawn. Without it, a message says why.
    @discardableResult
    func draw(with item: LibraryItem, otherwise: (() -> Void)? = nil) -> Task<Bool, Never> {
        Task {
            do {
                guard let asset = try await ReadyAsset.prepare(item, home: snapshot, method: AssetShelf.shared.method).value, asset.target.kind == .group else { return false }
                let piece = try snapshot.drawnPiece(NodeGroupID(rawValue: asset.target.id), from: asset.source)
                curve.pieces.start(with: piece, editor: self)
                return curve.pieces.isActive && curve.pieces.pieceID == piece.id
            } catch {
                if let otherwise { otherwise() } else { reportTransientError(error.localizedDescription) }
                return false
            }
        }
    }
}
