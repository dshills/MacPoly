import AppKit
import SwiftUI
import simd
import PolyCore
import PolyEvaluation
import PolyMetal

/// Connects the viewport to `QuadDrawSession`. It resolves the objects, commits
/// each returned action and draws the preview. The rules live in PolyCore.
@MainActor @Observable
final class QuadDrawTool {
    struct Lens {
        let viewProjection: simd_double4x4
        let size: SIMD2<Double>
    }

    private struct Source: Equatable {
        let content: String
        let targetToCage: simd_double4x4
    }

    private(set) var binding: QuadDrawBinding?
    @ObservationIgnored private var session: QuadDrawSession?
    @ObservationIgnored private var source: Source?
    @ObservationIgnored private var indexing: Task<Void, Never>?
    @ObservationIgnored private var pointer: (point: NSPoint, lens: Lens)?
    /// The last problem, so that a hover does not repeat it on every move.
    @ObservationIgnored private var reported: String?

    var isActive: Bool { binding != nil }
    var isDragging: Bool { session?.isDragging ?? false }

    func toggle(editor: DocumentEditorState) {
        if isActive { stop(editor: editor); return }
        do {
            let binding = try QuadDrawBinding(selection: editor.selection, in: editor.snapshot)
            if editor.selection.mode != .object { editor.setInteractionMode(.object) }
            guard editor.selection.mode == .object else { return }
            editor.groomTool.activeHost = nil
            editor.setTexturePaintMode(false)
            self.binding = binding
            editor.statusBannerMessage = Self.help
            editor.onRequestViewportRedraw?()
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    static let help = "Quad Draw: click to place points, Shift-click to fill, drag an edge to extend, drag a point to move or weld, Command-click to delete, Esc to stop."

    static let preparing = "Quad Draw: preparing the surface…"

    func stop(editor: DocumentEditorState) {
        indexing?.cancel()
        indexing = nil
        binding = nil
        session = nil
        source = nil
        pointer = nil
        reported = nil
        if [Self.help, Self.preparing].contains(editor.statusBannerMessage) { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    func escape(editor: DocumentEditorState) {
        if isDragging { session?.cancel(); editor.onRequestViewportRedraw?() } else { stop(editor: editor) }
    }

    /// True while the tool owns plain pointer input.
    func owns(_ editor: DocumentEditorState) -> Bool {
        isActive && editor.selection.mode == .object && editor.workspace != .render && !editor.hasActivePreview
    }

    /// Follow the document and return the projection. Nil while there is nothing to draw on.
    private func sync(_ lens: Lens?, _ editor: DocumentEditorState) -> QuadDrawView? {
        guard let lens, let binding, let packet = editor.currentPacket else { return nil }
        let scene = editor.snapshot
        guard scene.objects[binding.targetID] != nil else { stop(editor: editor); return nil }
        guard let instance = packet.instances.first(where: { $0.objectID == binding.targetID }), instance.viewportVisible,
              let target = packet.meshes[instance.contentKey]?.meshHandle else {
            report("Show the object you are drawing on.", editor)
            return nil
        }
        let cage = binding.cage(in: scene), toWorld = binding.cageToWorld(in: scene)
        let next = Source(content: instance.contentKey, targetToCage: toWorld.inverse * instance.worldMatrix)
        // Keep the full surface while a reduced one is on screen for navigation.
        if editor.isNavigatingAtReducedDetail {
            guard source?.targetToCage == next.targetToCage else { return nil }
        } else if session == nil || source != next {
            // A failed source is not tried again until it changes.
            if source != next { prepare(target, as: next, editor) }
            return nil
        }
        guard session != nil else { return nil }
        session?.update(cage: cage)
        reported = nil
        return QuadDrawView(viewProjection: lens.viewProjection, cageToWorld: toWorld, viewport: lens.size)
    }

    /// Index the sculpt off the main thread. A million triangles can take seconds.
    private func prepare(_ target: MeshHandle, as next: Source, _ editor: DocumentEditorState) {
        indexing?.cancel()
        session = nil
        source = next
        editor.statusBannerMessage = Self.preparing
        let work = Task.detached(priority: .userInitiated) { try QuadDrawSurface(target, targetToCage: next.targetToCage) }
        indexing = Task { [weak self, weak editor] in
            let result = await work.result
            guard let self, let editor, !Task.isCancelled, let binding = self.binding, self.source == next else { return }
            self.indexing = nil
            switch result {
            case .success(let surface):
                self.session = QuadDrawSession(surface: surface, cage: binding.cage(in: editor.snapshot))
                if editor.statusBannerMessage == Self.preparing { editor.statusBannerMessage = Self.help }
                editor.onRequestViewportRedraw?()
            case .failure(let error): self.report(error.localizedDescription, editor)
            }
        }
    }

    private func report(_ message: String, _ editor: DocumentEditorState) {
        guard reported != message else { return }
        reported = message
        editor.reportTransientError(message)
    }

    private func point(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }

    private func intent(_ flags: NSEvent.ModifierFlags) -> QuadDrawSession.Intent {
        flags.contains(.command) ? .delete : flags.contains(.shift) ? .fill : .draw
    }

    /// The pointer methods return whether the tool consumed the event.
    func hover(_ p: NSPoint, _ flags: NSEvent.ModifierFlags, view: Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        pointer = view.map { (p, $0) }
        guard let view = sync(view, editor) else { return true }
        session?.hover(point(p), intent: intent(flags), in: view)
        editor.onRequestViewportRedraw?()
        return true
    }

    /// The Delete key and menu item. Ignored when the view turned since the pointer last moved.
    func deleteHovered(editor: DocumentEditorState) {
        guard !isDragging, let pointer,
              editor.currentPacket?.activeCamera.viewProjMatrix == pointer.lens.viewProjection else { return }
        _ = press(pointer.point, .command, view: pointer.lens, editor: editor)
    }

    func leave(editor: DocumentEditorState) {
        pointer = nil
        guard isActive, !isDragging else { return }
        session?.cancel()
        editor.onRequestViewportRedraw?()
    }

    func press(_ p: NSPoint, _ flags: NSEvent.ModifierFlags, view: Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        pointer = view.map { (p, $0) }
        guard let view = sync(view, editor) else { return true }
        let action = session?.press(point(p), intent: intent(flags), in: view)
        commit(action, editor)
        editor.onRequestViewportRedraw?()
        return true
    }

    func drag(_ p: NSPoint, view: Lens?, editor: DocumentEditorState) {
        pointer = view.map { (p, $0) }
        guard owns(editor), let view = sync(view, editor) else { return }
        session?.drag(point(p), in: view)
        editor.onRequestViewportRedraw?()
    }

    func release(_ p: NSPoint, view: Lens?, editor: DocumentEditorState) {
        pointer = view.map { (p, $0) }
        guard owns(editor), let view = sync(view, editor) else { session?.cancel(); return }
        let action = session?.release(point(p), in: view)
        commit(action, editor)
        editor.onRequestViewportRedraw?()
    }

    private func commit(_ action: QuadDrawAction?, _ editor: DocumentEditorState) {
        guard let action, let binding else { return }
        do {
            editor.commit(try binding.command(for: action, in: editor.snapshot))
            session?.update(cage: binding.cage(in: editor.snapshot))
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let binding, let camera = editor.currentPacket?.activeCamera else { return nil }
        // Undo changes the cage without a pointer event.
        session?.update(cage: binding.cage(in: editor.snapshot))
        guard let session else { return nil }
        let toWorld = binding.cageToWorld(in: editor.snapshot)
        let size = editor.viewportSizePoints
        let view = QuadDrawView(viewProjection: camera.viewProjMatrix, cageToWorld: toWorld,
                                viewport: SIMD2(max(1, Double(size.width)), max(1, Double(size.height))))
        return SketchOverlayState(session, view: view, cageToWorld: toWorld)
    }
}
