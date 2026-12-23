import AppKit
import SwiftUI
import UniformTypeIdentifiers
import simd
import PolyCore
import PolyMetal

/// Outlines drawn over the sculpt, and edits that run beside the interface. The rules live in PolyCore.
@MainActor @Observable
final class SculptTool {
    struct Gesture: Equatable {
        enum Purpose { case mask, trim }
        var purpose: Purpose
        var isLasso = false
        var erases = false
        var fills = false
        var frontOnly = true
        var result: String {
            switch purpose {
            case .mask: erases ? "free the area" : "protect the area"
            case .trim: fills ? "fill it" : "cut it away"
            }
        }
    }
    /// An outline tool that owns the pointer until it is stopped.
    private(set) var gesture: Gesture?
    private(set) var isBusy = false
    private(set) var isLoadingPicture = false
    @ObservationIgnored private var path: [NSPoint] = []
    @ObservationIgnored private var lens: QuadDrawTool.Lens?
    @ObservationIgnored private var job: Task<DocumentCommand, any Error>?
    @ObservationIgnored private var serial = 0
    @ObservationIgnored private var sets: (key: Key, list: [FaceSetSummary], hides: Bool)?
    @ObservationIgnored private var shown: (source: MeshHandle, result: MeshHandle)?
    @ObservationIgnored private var marked: (source: MeshHandle, value: Bool)?

    private struct Key: Equatable { let mesh: MeshID, revision: UInt64, generation: UInt64 }

    // MARK: - What the viewport shows

    /// Face sets of the active sculpt. Counting them takes a pass over the surface, so the list is kept until the document changes.
    func faceSets(in editor: DocumentEditorState) -> [FaceSetSummary] {
        guard let id = editor.activeMeshObjectData?.meshID else { return [] }
        let key = Key(mesh: id, revision: editor.snapshot.revision, generation: editor.snapshot.generation)
        if let sets, sets.key == key { return sets.list }
        let surface = try? editor.committedSnapshot.sculptSurface(id), list = surface?.faceSets ?? []
        sets = (key, list, surface?.hasHiddenFaces ?? false)
        return list
    }

    func hidesFaces(in editor: DocumentEditorState) -> Bool {
        _ = faceSets(in: editor)
        return sets?.hides ?? false
    }

    /// Hidden faces leave the view, never the document.
    func hidingFaces(_ mesh: MeshHandle, inStroke: Bool) -> MeshHandle? {
        if let shown, shown.source === mesh { return shown.result }
        guard mesh.hasHiddenFaces, let result = try? mesh.hidingSculptedFaces(after: inStroke ? shown?.result : nil) else { return nil }
        shown = (mesh, result)
        return result
    }

    func tint(in editor: DocumentEditorState) -> SIMD2<Float>? {
        guard editor.selection.mode == .sculpt, editor.shadingMode != .wireframe, let mesh = editor.activeMeshHandle else { return nil }
        if marked?.source !== mesh { marked = (mesh, mesh.hasFaceSets) }
        // Solid shading darkens the mask by itself.
        let mask: Float = editor.shadingMode == .solid ? 0 : 0.6
        return SIMD2(mask, marked?.value == true ? 0.45 : 0)
    }

    // MARK: - Outlines

    func owns(_ editor: DocumentEditorState) -> Bool {
        gesture != nil && editor.selection.mode == .sculpt && editor.workspace != .render && !editor.hasActivePreview
    }

    func start(_ next: Gesture, editor: DocumentEditorState) {
        if editor.selection.mode != .sculpt { editor.setInteractionMode(.sculpt) }
        guard editor.selection.mode == .sculpt else { return }
        path = []
        gesture = next
        editor.updateBrushCursor(worldPoint: nil, worldNormal: nil)
    }

    func change(_ edit: (inout Gesture) -> Void) {
        guard var next = gesture else { return }
        edit(&next)
        gesture = next
    }

    func stop(editor: DocumentEditorState) {
        guard gesture != nil else { return }
        gesture = nil
        path = []
        editor.onRequestViewportRedraw?()
    }

    /// Escape first drops the outline in progress, then a running edit, then the tool.
    func escape(editor: DocumentEditorState) {
        if !path.isEmpty { path = []; editor.onRequestViewportRedraw?() }
        else if isBusy { cancel() }
        else { stop(editor: editor) }
    }

    func press(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        guard !isBusy, let view else { return true }
        lens = view
        path = [p]
        return true
    }

    func drag(_ p: NSPoint, editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        guard let last = path.last, let gesture else { return true }
        if !gesture.isLasso { path = [path[0], p] }
        else if hypot(p.x - last.x, p.y - last.y) >= 2, path.count < 20_000 { path.append(p) }
        editor.onRequestViewportRedraw?()
        return true
    }

    func release(editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        defer { path = []; editor.onRequestViewportRedraw?() }
        guard let gesture, let lens, path.count >= 2, let camera = editor.currentPacket?.activeCamera, let id = editor.selection.activeObjectID,
              let meshID = editor.activeMeshObjectData?.meshID else { return true }
        let ends = path.reduce(NSRect(origin: path[0], size: .zero)) { $0.union(NSRect(origin: $1, size: .zero)) }
        guard max(ends.width, ends.height) >= 4 else { return true }
        // Through the lens of the press, whichever way up its points count.
        let view = QuadDrawView(viewProjection: lens.viewProjection, viewport: lens.size)
        let points = path.compactMap { p -> SIMD2<Double>? in
            guard let ray = view.ray(SIMD2(Double(p.x), Double(p.y))) else { return nil }
            let clip = lens.viewProjection * SIMD4(ray.origin, 1)
            return SIMD2(clip.x, clip.y) / clip.w
        }
        guard points.count == path.count else { return true }
        let world = editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id), inverse = world.inverse
        let isFlat = if case .orthographic = camera.projection { true } else { false }
        let eye = isFlat ? inverse * SIMD4(-camera.forward, 0) : inverse * SIMD4(camera.position, 1)
        let outline = ScreenOutline(points: gesture.isLasso ? points : ScreenOutline.box(points[0], points[1]),
                                    toClip: lens.viewProjection * world, eye: eye, symmetryX: editor.sculptSettings.symmetryX)
        switch gesture.purpose {
        case .mask:
            perform(in: editor) { scene in
                let surface = try scene.sculptSurface(meshID)
                return try surface.replacing(try surface.mesh.masking(outline, frontOnly: gesture.frontOnly, erase: gesture.erases),
                                             label: gesture.erases ? "Unmask Outline" : "Mask Outline")
            }
        case .trim:
            // A detail copy may still have the four-sided faces of its source. Its brushes split them too.
            let splits = editor.dynamicSculptID == meshID
            perform(in: editor) { try $0.trimmingSculpt(meshID, outline, fill: gesture.fills, splitsFaces: splits) }
        }
        return true
    }

    /// Why the outline cannot cut this sculpt, in the order the artist can fix it.
    func trimObstacle(in editor: DocumentEditorState) -> String? {
        guard let id = editor.activeMeshObjectData?.meshID else { return "Select a shape first." }
        if editor.snapshot.isBoundToPoints(id) { return DocumentSnapshot.boundTrimMessage }
        if editor.snapshot.sculpts[id] != nil { return "Detail levels keep their four-sided faces, so they cannot be cut. Make a Detail Copy under Detail and trim that." }
        if editor.activeMeshNeedsTriangulationForSculpt { return "Prepare this shape for sculpting first." }
        if hidesFaces(in: editor) { return "Show all face sets first. Hidden parts would be left with holes." }
        return nil
    }

    // MARK: - Edits beside the interface

    func cancel() {
        serial += 1
        job?.cancel()
        job = nil
        isBusy = false
    }

    /// Works on a copy of the document and commits one undo step, unless the document changed in the meantime.
    @discardableResult
    func perform(in editor: DocumentEditorState, message: String? = nil,
                 _ work: @escaping @Sendable (DocumentSnapshot) throws -> DocumentCommand) -> Task<Void, Never>? {
        guard !isBusy, !editor.hasActivePreview, !editor.isSculpting else { return nil }
        cancel()
        let serial = serial, scene = editor.committedSnapshot
        isBusy = true
        let job = Task.detached(priority: .userInitiated) { try work(scene) }
        self.job = job
        return Task { [weak self, weak editor] in
            let result = await job.result
            guard let self, let editor, self.serial == serial else { return }
            self.job = nil
            self.isBusy = false
            let now = editor.committedSnapshot
            guard now.revision == scene.revision, now.generation == scene.generation, !editor.hasActivePreview, !editor.isSculpting else {
                editor.reportTransientError("The document changed meanwhile. Nothing was applied. Try again.")
                return
            }
            do {
                if editor.commit(try result.get()), let message { editor.statusBannerMessage = message }
            } catch is CancellationError {
            } catch { editor.reportTransientError(error.localizedDescription) }
        }
    }

    func edit(_ action: FaceSetAction, in editor: DocumentEditorState) {
        guard let id = editor.activeMeshObjectData?.meshID else { return }
        perform(in: editor) { try $0.sculptSurface(id).editing(action) }
    }

    func editMask(_ edit: SculptMaskEdit, in editor: DocumentEditorState) {
        guard let id = editor.activeMeshObjectData?.meshID else { return }
        perform(in: editor) {
            let surface = try $0.sculptSurface(id)
            return try surface.replacing(try surface.mesh.editingMask(edit), label: edit.label)
        }
    }

    func extractMask(thickness: Double, in editor: DocumentEditorState) {
        guard let id = editor.selection.activeObjectID else { return }
        perform(in: editor, message: "The masked part is now an object of its own.") { try $0.extractMask(objectID: id, thickness: thickness).command }
    }

    // MARK: - Stamp pictures

    func choosePicture(in editor: DocumentEditorState) {
        let panel = NSOpenPanel()
        panel.title = "Choose a Stamp"
        panel.message = "White raises the surface most, black leaves it alone."
        panel.prompt = "Choose"
        panel.allowedContentTypes = [.image]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        usePicture(at: url, in: editor)
    }

    @discardableResult
    func usePicture(at url: URL, in editor: DocumentEditorState) -> Task<Void, Never>? {
        guard !isLoadingPicture else { return nil }
        isLoadingPicture = true
        return Task { [weak self, weak editor] in
            let result = await Task.detached(priority: .userInitiated) { Result { try StampPicture(contentsOf: url) } }.value
            guard let self else { return }
            self.isLoadingPicture = false
            guard let editor else { return }
            switch result {
            case .success(let picture):
                editor.sculptSettings.useStamp(editor.sculptSettings.options.stamp?.pattern ?? .pores)
                editor.sculptSettings.stampPicture = picture
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            }
        }
    }

    // MARK: - Drawing

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard owns(editor), let gesture, let lens, path.count >= 2 else { return nil }
        let view = QuadDrawView(viewProjection: lens.viewProjection, viewport: lens.size)
        let outline: [NSPoint] = gesture.isLasso ? path : [path[0], NSPoint(x: path[1].x, y: path[0].y), path[1], NSPoint(x: path[0].x, y: path[1].y)]
        let near = max(editor.currentPacket?.activeCamera.near ?? 0.01, 1e-4)
        let points = outline.compactMap { p in view.ray(SIMD2(Double(p.x), Double(p.y))).map { $0.origin + $0.direction * near } }
        guard points.count == outline.count else { return nil }
        let removes = gesture.erases || (gesture.purpose == .trim && !gesture.fills)
        let color = removes ? SIMD4<Float>(1, 0.42, 0.34, 1) : SIMD4<Float>(1, 0.74, 0.22, 1)
        var state = SketchOverlayState()
        state.isOnTop = true
        state.lines = [.init(points.indices.flatMap { [points[$0], points[($0 + 1) % points.count]] }, color: color)]
        if !gesture.isLasso {
            state.triangles = [.init([points[0], points[1], points[2], points[0], points[2], points[3]], color: SIMD4(color.x, color.y, color.z, 0.14))]
        }
        return state
    }
}

extension SculptBrushSettings {
    /// The options as the chosen brush uses them. Without any, the stroke is exactly an ordinary one.
    var activeOptions: SculptBrushOptions? {
        var used = options
        if !brush.takesAutoMask { used.autoMask = [] }
        if !brush.takesStamp || (options.stamp?.placement == .drag && brush.needsMotion) { used.stamp = nil }
        if brush.needsMotion || used.stamp == nil { used.spacing = nil }
        let own = brush == .layer || brush == .multiplaneScrape
        return used.autoMask.isEmpty && used.stamp == nil && !own ? nil : used
    }

    mutating func useStamp(_ pattern: SculptStampPattern?) {
        stampPicture = nil
        guard let pattern else {
            options.stamp = nil
            options.spacing = nil
            return
        }
        var stamp = options.stamp ?? SculptStamp()
        stamp.pattern = pattern
        options.stamp = stamp
        placeStamp(stamp.placement)
    }

    mutating func placeStamp(_ placement: SculptStamp.Placement) {
        options.stamp?.placement = placement
        // Separate prints stay readable. A roller needs the brush's own close spacing.
        options.spacing = placement == .upright || placement == .along ? options.spacing ?? 1 : nil
    }
}

/// The outline tool's settings, in the place where every canvas tool shows them.
struct SculptOutlineHUD: View {
    @Bindable var editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    var body: some View {
        if let gesture = editor.sculptTool.gesture {
            let tool = editor.sculptTool, masks = gesture.purpose == .mask
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 10) {
                    Image(systemName: gesture.isLasso ? "lasso" : "rectangle.dashed").foregroundStyle(colors.accent)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(masks ? "Mask an Area" : "Trim").font(.caption.weight(.bold))
                        Text(hint(gesture)).font(.caption2).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            .accessibilityIdentifier("macpoly.sculpt.outline.hint")
                    }
                    .frame(width: 210, alignment: .leading)
                    if tool.isBusy {
                        ProgressView().controlSize(.small).accessibilityLabel("Working")
                    }
                    Button("Done") { tool.stop(editor: editor) }
                        .buttonStyle(.studioPrimary)
                        .help("Go back to the brush (Escape)")
                        .accessibilityIdentifier("macpoly.sculpt.outline.done")
                }
                VStack(alignment: .leading, spacing: 7) {
                    StudioSegments(items: [
                        .init(value: false, title: "Box", systemImage: "rectangle.dashed", help: "Drag from corner to corner", identifier: "macpoly.sculpt.outline.box"),
                        .init(value: true, title: "Lasso", systemImage: "lasso", help: "Draw around an area", identifier: "macpoly.sculpt.outline.lasso")
                    ], selection: gesture.isLasso, height: 22) { value in tool.change { $0.isLasso = value } }
                    if masks {
                        Toggle("Only the Side Facing Me", isOn: .init(get: { gesture.frontOnly }, set: { value in tool.change { $0.frontOnly = value } }))
                            .controlSize(.mini)
                            .help("Leave the far side alone")
                            .accessibilityIdentifier("macpoly.sculpt.outline.front")
                        Toggle("Remove Mask", isOn: .init(get: { gesture.erases }, set: { value in tool.change { $0.erases = value } }))
                            .controlSize(.mini)
                            .help("Take the mask away instead of adding it")
                            .accessibilityIdentifier("macpoly.sculpt.outline.erase")
                    } else {
                        StudioSegments(items: [
                            .init(value: false, title: "Cut Away", systemImage: nil, help: "Remove what is inside the outline", identifier: "macpoly.sculpt.outline.cut"),
                            .init(value: true, title: "Fill", systemImage: nil, help: "Add a solid piece inside the outline", identifier: "macpoly.sculpt.outline.fill")
                        ], selection: gesture.fills, height: 22) { value in tool.change { $0.fills = value } }
                    }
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
            .accessibilityLabel(masks ? "Mask an Area" : "Trim")
            .accessibilityIdentifier("macpoly.viewport.sculptOutlineHUD")
        }
    }

    private func hint(_ gesture: SculptTool.Gesture) -> String {
        let how = gesture.isLasso ? "Draw around the part" : "Drag a box over the part"
        if gesture.purpose == .mask { return gesture.erases ? "\(how) to free it again." : "\(how) to protect it from brushes." }
        return gesture.fills ? "\(how) to fill it with a solid piece." : "\(how) to cut it away, all the way through."
    }
}
