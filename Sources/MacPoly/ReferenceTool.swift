import AppKit
import PolyCore
import PolyMetal
import PolyStorage
import simd

/// Selects, moves and scales reference pictures in the editor. The rules live in `ReferencePicture`; every change is one
/// document command. A picture and an object are never selected together.
@MainActor @Observable
final class ReferenceTool {
    private var selectedID: UUID?
    /// The picture as a drag or slider shows it before it is applied.
    private var live: ReferencePicture?
    @ObservationIgnored private var dragStart: ReferencePicture?
    /// Points marked for a real distance, from the top left of the picture. Nil when marking is off.
    private(set) var points: [SIMD2<Double>]?
    private(set) var isLoading = false

    static let help = "Click two points on the picture that you know the distance between. Esc to stop."

    // MARK: - Selection

    func selected(in editor: DocumentEditorState) -> ReferencePicture? {
        guard let selectedID, editor.selection.mode == .object, editor.selection.selectedObjectIDs.isEmpty,
              editor.workspace != .render else { return nil }
        if let live, live.id == selectedID { return live }
        return editor.snapshot.referencePictures.first { $0.id == selectedID }
    }

    func select(_ id: UUID, in editor: DocumentEditorState) {
        guard !editor.hasActivePreview else {
            editor.reportTransientError("Apply (Return) or Cancel (Escape) the active preview before changing selection.")
            return
        }
        if editor.selection.mode != .object { editor.setInteractionMode(.object) }
        guard editor.selection.mode == .object else { return }
        editor.clearSelection()
        selectedID = id
        editor.onRequestViewportRedraw?()
    }

    func deselect() {
        selectedID = nil
        live = nil
        points = nil
    }

    func pivot(of picture: ReferencePicture) -> SIMD3<Double>? {
        picture.isLocked || !picture.isVisible || points != nil ? nil : picture.position
    }

    // MARK: - Drawing

    func overlays(in editor: DocumentEditorState) -> [ReferenceOverlay] {
        let chosen = selected(in: editor)
        return editor.snapshot.referencePictures.compactMap { picture in
            guard let image = editor.snapshot.images[picture.imageID] else { return nil }
            let isSelected = picture.id == chosen?.id
            var overlay = ReferenceOverlay(picture: isSelected ? chosen ?? picture : picture, image: image, isSelected: isSelected)
            if isSelected, points != nil {
                overlay.isOnTop = true
                overlay.picture.opacity = max(overlay.picture.opacity, 0.9)
            }
            return overlay
        }
    }

    func marks(in editor: DocumentEditorState) -> SketchOverlayState? {
        guard let points, !points.isEmpty, let picture = selected(in: editor) else { return nil }
        let ends = points.map(picture.worldPoint)
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        if ends.count == 2 { overlay.lines = [.init(ends, color: SIMD4(1, 0.62, 0.1, 1))] }
        overlay.points = [.init(ends, color: SIMD4(1, 0.62, 0.1, 1), size: 10)]
        return overlay
    }

    // MARK: - Changes

    @discardableResult
    func edit(_ id: UUID, in editor: DocumentEditorState, _ change: (inout ReferencePicture) throws -> Void) -> Bool {
        let document = editor.committedSnapshot
        guard var next = document.referencePictures.first(where: { $0.id == id }) else { return false }
        let old = next
        do {
            try change(&next)
            guard next != old else { return false }
            return editor.commit(try ReferencePicture.edit(id, in: document) { $0 = next })
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    /// Shows a change without applying it, for a slider that is still moving.
    func preview(_ id: UUID, in editor: DocumentEditorState, _ change: (inout ReferencePicture) -> Void) {
        guard var picture = live ?? editor.snapshot.referencePictures.first(where: { $0.id == id }), picture.id == id else { return }
        change(&picture)
        live = picture
        editor.onRequestViewportRedraw?()
    }

    @discardableResult
    func applyPreview(in editor: DocumentEditorState) -> Bool {
        guard let picture = live else { return false }
        live = nil
        let applied = edit(picture.id, in: editor) { $0 = picture }
        editor.onRequestViewportRedraw?()
        return applied
    }

    func remove(_ id: UUID, in editor: DocumentEditorState) {
        do {
            let command = try ReferencePicture.remove(id, in: editor.committedSnapshot)
            if editor.commit(command), selectedID == id { deselect() }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// False when no picture is selected, so that the caller can duplicate objects instead.
    func duplicateSelected(in editor: DocumentEditorState) -> Bool {
        guard let picture = selected(in: editor) else { return false }
        do {
            let id = UUID()
            if editor.commit(try ReferencePicture.duplicate(picture.id, newID: id, in: editor.committedSnapshot)) {
                select(id, in: editor)
            }
        } catch { editor.reportTransientError(error.localizedDescription) }
        return true
    }

    // MARK: - Dragging the handles

    var isDragging: Bool { dragStart != nil }

    func beginDrag(in editor: DocumentEditorState) -> Bool {
        guard let picture = selected(in: editor), !picture.isLocked else { return false }
        dragStart = picture
        live = picture
        return true
    }

    func drag(_ delta: GizmoDragDelta, session: GizmoDragSession, in editor: DocumentEditorState) {
        guard let start = dragStart else { return }
        var picture = start
        switch session.tool {
        case .translate: picture.position += delta.translationDelta
        case .rotate: picture.turn(axis: delta.rotationAxis, radians: delta.rotationAngleRadians, around: session.pivotWorld)
        case .scale:
            // Every handle keeps the shape of the picture. Follow the one that moved.
            let factors = delta.scaleFactor
            picture.resize(by: [factors.x, factors.y, factors.z].max { abs($0 - 1) < abs($1 - 1) } ?? 1)
        case .select: break
        }
        live = picture
        editor.onRequestViewportRedraw?()
    }

    func endDrag(in editor: DocumentEditorState) -> Bool {
        dragStart = nil
        return applyPreview(in: editor)
    }

    func cancelDrag() {
        guard dragStart != nil else { return }
        dragStart = nil
        live = nil
    }

    // MARK: - View

    /// Turns the picture square to the view and moves it to the middle.
    func matchView(_ id: UUID, in editor: DocumentEditorState) {
        guard let camera = editor.currentPacket?.activeCamera else { return }
        edit(id, in: editor) {
            $0.face(eye: camera.position, right: simd_normalize(simd_cross(camera.forward, camera.up)), up: camera.up,
                    distance: editor.editorCamera.distance)
        }
    }

    func lookStraightAt(_ picture: ReferencePicture, in editor: DocumentEditorState) {
        editor.stopTurntable()
        let normal = picture.normal
        editor.editorCamera.activeSceneCameraID = nil
        editor.editorCamera.yaw = abs(normal.y) > 0.999 ? 0 : atan2(normal.x, normal.z)
        editor.editorCamera.pitch = min(max(asin(min(max(normal.y, -1), 1)), -.pi * 0.495), .pi * 0.495)
        editor.editorCamera.frame(bounds: BoundingBox3d(points: picture.corners), aspectRatio: editor.viewportAspectRatio)
        editor.persistEditorCamera()
        editor.reevaluateScene()
    }

    // MARK: - Real size from two points

    func isMarking(in editor: DocumentEditorState) -> Bool { points != nil && selected(in: editor) != nil }

    func startMarking(in editor: DocumentEditorState) {
        guard let picture = selected(in: editor), !picture.isLocked, !editor.hasActivePreview else { return }
        points = []
        editor.statusBannerMessage = Self.help
        if let forward = editor.currentPacket?.activeCamera.forward, !picture.isStraightOn(forward: forward) {
            lookStraightAt(picture, in: editor)
        }
        editor.onRequestViewportRedraw?()
    }

    func stopMarking(in editor: DocumentEditorState) {
        points = nil
        if editor.statusBannerMessage == Self.help { editor.statusBannerMessage = nil }
        editor.onRequestViewportRedraw?()
    }

    func mark(_ ray: (origin: SIMD3<Double>, direction: SIMD3<Double>), in editor: DocumentEditorState) {
        guard let picture = selected(in: editor), let points else { return }
        guard let hit = picture.hit(origin: ray.origin, direction: ray.direction) else {
            editor.reportTransientError("Click on the picture to mark a point.")
            return
        }
        // A third click starts over.
        self.points = points.count == 2 ? [hit.point] : points + [hit.point]
        editor.onRequestViewportRedraw?()
    }

    func markedDistance(in picture: ReferencePicture) -> Double? {
        guard let points, points.count == 2 else { return nil }
        return simd_distance(picture.worldPoint(points[0]), picture.worldPoint(points[1]))
    }

    func setDistance(_ meters: Double, in editor: DocumentEditorState) {
        guard let picture = selected(in: editor), let points, points.count == 2 else { return }
        if edit(picture.id, in: editor, { $0 = try $0.calibrated(from: points[0], to: points[1], distance: meters) }) {
            stopMarking(in: editor)
        }
    }

    // MARK: - Adding

    func chooseFiles(in editor: DocumentEditorState) {
        let panel = NSOpenPanel()
        panel.title = "Add Reference Pictures"
        panel.message = "Pictures to model from. They never appear in renders or exported files."
        panel.prompt = "Add"
        panel.allowedContentTypes = ReferenceImageFile.types
        panel.allowsMultipleSelection = true
        guard panel.runModal() == .OK else { return }
        add(panel.urls, in: editor)
    }

    /// Reads the files in the background and adds them in one step, side by side. `note` is added to the final message.
    @discardableResult
    func add(_ urls: [URL], note: String? = nil, in editor: DocumentEditorState) -> Task<Void, Never>? {
        guard !urls.isEmpty else { return nil }
        guard !isLoading else {
            editor.reportTransientError("Wait for the pictures that are still loading.")
            return nil
        }
        isLoading = true
        editor.statusBannerMessage = urls.count == 1 ? "Adding “\(urls[0].lastPathComponent)”…" : "Adding \(urls.count) pictures…"
        return Task { [weak self, weak editor] in
            let results = await Task.detached(priority: .userInitiated) {
                urls.map { url in Result { try ReferenceImageFile.load(from: url) } }
            }.value
            guard let self else { return }
            isLoading = false
            guard let editor else { return }
            place(zip(urls, results).map { ($0, $1) }, note: note, in: editor)
        }
    }

    private func place(_ results: [(url: URL, image: Result<PolyCore.ImageResource, any Error>)], note: String?, in editor: DocumentEditorState) {
        var problems: [String] = []
        var added: [(picture: ReferencePicture, image: PolyCore.ImageResource)] = []
        let facing = ReferencePicture.facing(forward: editor.currentPacket?.activeCamera.forward ?? SIMD3(0, 0, -1))
        let bounds = editor.currentPacket?.sceneBounds ?? .empty
        for (url, result) in results {
            switch result {
            case .failure(let error): problems.append(error.localizedDescription)
            case .success(let image):
                let picture = ReferencePicture.placed(name: String(url.deletingPathExtension().lastPathComponent.prefix(40)),
                                                      image: image, facing: facing, around: bounds)
                    .beside(editor.committedSnapshot.referencePictures + added.map(\.picture))
                added.append((picture, image))
            }
        }
        if let note { problems.append(note) }
        var parts = problems
        if !added.isEmpty {
            do {
                guard editor.commit(try ReferencePicture.add(added, in: editor.committedSnapshot)) else { return }
                if let last = added.last { select(last.picture.id, in: editor) }
                parts.insert(added.count == 1 ? "Added “\(added[0].picture.name)”." : "Added \(added.count) pictures.", at: 0)
            } catch { parts.append(error.localizedDescription) }
        }
        let message = parts.joined(separator: " ")
        if problems.isEmpty, !added.isEmpty { editor.statusBannerMessage = message } else { editor.reportTransientError(message) }
    }
}
