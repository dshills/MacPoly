import AppKit
import SwiftUI
import simd
import PolyCore
import PolyMetal

/// Connects the viewport to `KnifeSession`. It resolves the edited mesh, commits
/// the finished path as one edit and draws the preview. The rules live in PolyCore.
@MainActor @Observable
final class KnifeTool {
    private(set) var session: KnifeSession?
    private(set) var isRunning = false
    var options = KnifeSession.Options()
    @ObservationIgnored private var objectID: ObjectID?
    @ObservationIgnored private var pointer: (point: NSPoint, lens: QuadDrawTool.Lens)?

    var pointCount: Int { session?.points.count ?? 0 }
    var isClosed: Bool { session?.isClosed ?? false }
    var canApply: Bool { session?.canApply ?? false }

    func toggle(editor: DocumentEditorState) {
        if owns(editor) { stop(editor: editor); return }
        guard editor.selection.mode == .edit, !editor.hasActivePreview else {
            editor.reportTransientError("Enter Edit mode and finish the active preview first.")
            return
        }
        stop(editor: editor)
        isRunning = true
    }

    func stop(editor: DocumentEditorState) {
        guard isRunning else { return }
        isRunning = false
        session = nil
        objectID = nil
        pointer = nil
        editor.onRequestViewportRedraw?()
    }

    /// True while the tool owns plain pointer input.
    func owns(_ editor: DocumentEditorState) -> Bool {
        isRunning && editor.selection.mode == .edit && editor.workspace != .render && !editor.hasActivePreview
    }

    private func matrix(_ id: ObjectID, _ editor: DocumentEditorState) -> simd_double4x4 {
        editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)
    }

    private func mesh(_ id: ObjectID, _ editor: DocumentEditorState) -> MeshHandle? {
        (editor.snapshot.objects[id]?.kind.meshData?.meshID).flatMap { editor.snapshot.meshes[$0] }
    }

    /// Follow the document. A path belongs to the mesh it was drawn on, so any other change to that mesh drops it.
    private func sync(_ lens: QuadDrawTool.Lens?, at point: NSPoint?, _ editor: DocumentEditorState) -> QuadDrawView? {
        guard let lens else { return nil }
        if let id = objectID, !editor.selection.selectedObjectIDs.contains(id) { objectID = nil; session = nil }
        if let id = objectID, let current = mesh(id, editor), session?.mesh != current {
            let lost = canApply
            session = KnifeSession(mesh: current)
            if lost { editor.statusBannerMessage = "The mesh changed, so the cut was started again." }
        }
        // Before the first point, follow the edited mesh under the pointer.
        if pointCount == 0 {
            var best: (id: ObjectID, distance: Double)?
            let choices = editor.selection.selectedObjectIDs.filter { mesh($0, editor) != nil }
            if choices.count > 1, let point {
                for id in choices {
                    let toWorld = matrix(id, editor)
                    let view = QuadDrawView(viewProjection: lens.viewProjection, cageToWorld: toWorld, viewport: lens.size)
                    guard let ray = view.ray(position(point)), let eye = QuadDrawView(viewProjection: lens.viewProjection, viewport: lens.size).ray(position(point)),
                          let hit = mesh(id, editor)?.raycast(origin: ray.origin, direction: ray.direction) else { continue }
                    let distance = simd_dot(toWorld.transformPoint(hit.point) - eye.origin, eye.direction)
                    if distance < best?.distance ?? .infinity { best = (id, distance) }
                }
            }
            let fallback = editor.selection.activeObjectID.flatMap { choices.contains($0) ? $0 : nil } ?? choices.first
            guard let id = best?.id ?? fallback, let current = mesh(id, editor) else { return nil }
            if objectID != id || session == nil {
                objectID = id
                session = KnifeSession(mesh: current)
            }
        }
        guard let objectID, session != nil else { return nil }
        return QuadDrawView(viewProjection: lens.viewProjection, cageToWorld: matrix(objectID, editor), viewport: lens.size)
    }

    private func position(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }

    /// The pointer methods return whether the tool consumed the event.
    func hover(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        pointer = view.map { (p, $0) }
        guard let view = sync(view, at: p, editor) else { return true }
        session?.hover(position(p), in: view, options: options)
        editor.onRequestViewportRedraw?()
        return true
    }

    func leave(editor: DocumentEditorState) {
        pointer = nil
        guard isRunning else { return }
        session?.leave()
        editor.onRequestViewportRedraw?()
    }

    func press(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        pointer = view.map { (p, $0) }
        guard let view = sync(view, at: p, editor) else { return true }
        perform(editor) { try $0.click(position(p), in: view, options: options) }
        return true
    }

    /// Join the last point to the first, in the current view.
    func close(editor: DocumentEditorState) {
        let size = editor.viewportSizePoints
        guard owns(editor), let camera = editor.currentPacket?.activeCamera, let view = sync(.init(viewProjection: camera.viewProjMatrix,
            size: SIMD2(max(1, Double(size.width)), max(1, Double(size.height)))), at: nil, editor) else { return }
        perform(editor) { try $0.close(in: view, options: options) }
    }

    private func perform(_ editor: DocumentEditorState, _ change: (inout KnifeSession) throws -> Void) {
        guard var next = session else { return }
        do {
            try change(&next)
            session = next
            if editor.statusBannerMessage != nil { editor.statusBannerMessage = nil }
        } catch { editor.reportTransientError(error.localizedDescription) }
        editor.onRequestViewportRedraw?()
    }

    func removeLast(editor: DocumentEditorState) {
        session?.removeLast()
        if let pointer, editor.currentPacket?.activeCamera.viewProjMatrix == pointer.lens.viewProjection {
            _ = hover(pointer.point, view: pointer.lens, editor: editor)
        }
        editor.onRequestViewportRedraw?()
    }

    /// Commits the path as one undo step. A refused cut keeps the path, so that it can be changed.
    func apply(editor: DocumentEditorState) {
        guard owns(editor) else { return }
        guard let session, session.canApply, let id = objectID else {
            editor.reportTransientError("Click at least two points to cut between.")
            return
        }
        guard mesh(id, editor) == session.mesh else {
            stop(editor: editor)
            editor.reportTransientError("The mesh changed. Draw the cut again.")
            return
        }
        let before = editor.snapshot.revision
        editor.applyMeshOperation(.cutPath(id, session.segments), label: "Knife")
        if editor.snapshot.revision != before { stop(editor: editor) }
    }

    /// Return, Escape and Delete. Returns whether the key was used.
    func key(_ code: UInt16, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        switch code {
        case 36, 76: apply(editor: editor)
        case 53: stop(editor: editor)
        case 51, 117: removeLast(editor: editor)
        default: return false
        }
        return true
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let session, let objectID, mesh(objectID, editor) == session.mesh,
              let camera = editor.currentPacket?.activeCamera else { return nil }
        let toWorld = matrix(objectID, editor), size = editor.viewportSizePoints
        let view = QuadDrawView(viewProjection: camera.viewProjMatrix, cageToWorld: toWorld,
                                viewport: SIMD2(max(1, Double(size.width)), max(1, Double(size.height))))
        return SketchOverlayState(session, view: view, meshToWorld: toWorld)
    }

    var summary: String {
        if let problem = session?.problem { return problem }
        if isClosed { return "Closed loop, \(pointCount) points" }
        return pointCount == 0 ? "No points yet" : pointCount == 1 ? "1 point" : "\(pointCount) points"
    }
}

/// The live tool's settings and its Apply and Cancel buttons, in the place where every tool shows them.
struct KnifeHUD: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        @Bindable var knife = editor.knife
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 10) {
                Image(systemName: "scissors").foregroundStyle(colors.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("Knife").font(.caption.weight(.bold))
                    Text(knife.summary).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(2)
                        .accessibilityIdentifier("macpoly.knife.summary")
                }
                .frame(minWidth: 130, maxWidth: 260, alignment: .leading)
                Button("Apply") { knife.apply(editor: editor) }
                    .buttonStyle(.studioPrimary)
                    .keyboardShortcut(.return, modifiers: [])
                    .disabled(!knife.canApply)
                    .help(knife.canApply ? "Make the cut (Return)" : "Click at least two points first")
                    .accessibilityIdentifier("macpoly.knife.apply")
                Button("Cancel") { knife.stop(editor: editor) }
                    .buttonStyle(.bordered)
                    .keyboardShortcut(.escape, modifiers: [])
                    .help("Stop without cutting (Escape)")
                    .accessibilityIdentifier("macpoly.knife.cancel")
            }
            HStack(spacing: 12) {
                Toggle("Snap Middles", isOn: $knife.options.snapsToMidpoints)
                    .controlSize(.mini)
                    .help("Jump to the middle of an edge when the pointer is near it. Points always snap.")
                    .accessibilityIdentifier("macpoly.knife.midpoints")
                Toggle("Cut Through", isOn: $knife.options.cutsThrough)
                    .controlSize(.mini)
                    .help("Also cut the side you cannot see")
                    .accessibilityIdentifier("macpoly.knife.through")
                Button("Close Loop") { knife.close(editor: editor) }
                    .disabled(knife.pointCount < 3 || knife.isClosed)
                    .help(knife.isClosed ? "The loop is closed" : knife.pointCount < 3 ? "Needs three points" : "Join the last point to the first. You can also click the first point")
                    .accessibilityIdentifier("macpoly.knife.close")
                Button("Remove Last") { knife.removeLast(editor: editor) }
                    .disabled(knife.pointCount == 0)
                    .help(knife.pointCount == 0 ? "No points yet" : "Take back the last point (Delete)")
                    .accessibilityIdentifier("macpoly.knife.removeLast")
            }
            .toggleStyle(.switch)
            .font(.caption)
            .lineLimit(1)
            .fixedSize()
        }
        .controlSize(.small)
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Knife")
        .accessibilityIdentifier("macpoly.viewport.knifeHUD")
    }
}
