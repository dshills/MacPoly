import AppKit
import PolyCore
import PolyEvaluation
import simd
import SwiftUI

/// Remembers the visible part of the meshes being edited, so that a still scene does not cut it again.
@MainActor
final class VisiblePartCache {
    private var shown: [MeshID: (source: MeshHandle, result: MeshHandle?)] = [:]

    /// Hidden faces leave the view, never the document.
    func hideParts(in scene: inout DocumentSnapshot, selection: SelectionState) {
        guard selection.mode == .edit else { shown = [:]; return }
        var next: [MeshID: (source: MeshHandle, result: MeshHandle?)] = [:]
        for object in selection.selectedObjectIDs {
            guard let id = scene.objects[object]?.kind.meshData?.meshID, scene.sculpts[id] == nil, let mesh = scene.meshes[id] else { continue }
            let known = shown[id]
            let part = known?.source === mesh ? known?.result : (mesh.hasHiddenFaces ? try? mesh.hidingSculptedFaces() : nil)
            next[id] = (mesh, part)
            if let part { scene.meshes[id] = part }
        }
        shown = next
    }
}

extension DocumentEditorState {
    func changeVisibility(_ action: VisibilityAction) {
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if curve.refusesMeshTools(self) { return }
        let isolated = snapshot.isolatedObjectIDs != nil
        do {
            guard commit(try snapshot.visibilityCommand(action, selection: selection)) else { return }
            let isIsolated = snapshot.isolatedObjectIDs != nil
            if action == .isolate, !isolated {
                let before = editorCamera
                frameSelection()
                isolatedView = (before, editorCamera)
            } else if isolated, !isIsolated {
                // Someone who moved the view since then keeps it.
                if let view = isolatedView, editorCamera == view.chosen {
                    editorCamera = view.before
                    persistEditorCamera()
                    reevaluateScene()
                }
                isolatedView = nil
            }
        } catch { reportTransientError(error.localizedDescription) }
    }

    /// Whether the whole selection is in a canvas of this size, as the editor's own camera sees it.
    private func isInView(_ bounds: BoundingBox3d, _ size: CGSize) -> Bool {
        let matrix = editorCamera.projectionMatrix(aspectRatio: Double(size.width / size.height)) * editorCamera.viewMatrix
        return VolumeBox(world: Transform(translation: bounds.center).matrix, size: bounds.max - bounds.min).corners.allSatisfy { corner in
            guard let point = CameraMath.project(worldPoint: corner, viewProjection: matrix, viewportSize: SIMD2(Double(size.width), Double(size.height))) else { return false }
            return point.x >= 0 && point.y >= 0 && point.x <= size.width && point.y <= size.height
        }
    }

    /// The canvas got another size, for example because the timeline opened. What is selected and was fully in view stays in view:
    /// the camera steps back as far as it takes, without turning or moving to the side.
    func resizeCanvas(to size: CGSize, from old: CGSize?) {
        viewportSizePoints = size
        viewportAspectRatio = Double(size.width / size.height)
        if let old, old.width > 1, old.height > 1, workspace != .render, editorCamera.activeSceneCameraID == nil, !selection.selectedObjectIDs.isEmpty {
            let bounds = evaluatedBounds(selection.selectedObjectIDs)
            // The timeline often opens with a move that just began to play. Its highest pose has to fit too.
            if bounds.isValid, isInView(bounds, old) { stepBack(to: boundsInMotion(selection.selectedObjectIDs), size) }
        }
        reevaluateScene()
    }

    private func stepBack(to bounds: BoundingBox3d, _ size: CGSize) {
        guard !isInView(bounds, size) else { return }
        let before = editorCamera
        for _ in 0..<60 where !isInView(bounds, size) {
            editorCamera.distance = min(editorCamera.distance * 1.04, EditorCameraState.maxDistance)
            editorCamera.orthoWidth = min(editorCamera.orthoWidth * 1.04, EditorCameraState.maxDistance)
        }
        if isInView(bounds, size) { persistEditorCamera() } else { editorCamera = before }
    }

    /// The bounds of objects as they are now, and while a clip plays, with room for the highest and widest pose of each figure in it.
    func boundsInMotion(_ ids: [ObjectID]) -> BoundingBox3d {
        var bounds = evaluatedBounds(ids)
        guard isPlaying, let clip = activeClip else { return bounds }
        for id in ids {
            guard let rig = snapshot.objects[id]?.kind.meshData?.skinBinding?.skeletonID,
                  let reach = MotionReach.bones(of: rig, clip: clip.id, at: currentFrame, in: snapshot) else { continue }
            // Skin and hair reach a little further than the bones, in every pose about as far as in this one.
            let skin = evaluatedBounds([id]), size = reach.now.max - reach.now.min
            guard skin.isValid, size.max() > 0 else { continue }
            let more = min(max((reach.now.min - skin.min).max(), (skin.max - reach.now.max).max(), 0), size.max() * 0.5)
            // A move that leads far away is not worth a tiny figure.
            guard (reach.whole.max - reach.whole.min).max() < size.max() * 4 else { continue }
            bounds = bounds.union(BoundingBox3d(min: reach.whole.min - more, max: reach.whole.max + more))
        }
        return bounds
    }

    /// Steps back when a move that was just added would leave the canvas. A figure that was not fully in view stays as it is.
    func makeRoomForMove(of ids: [ObjectID], wasInView: Bool) {
        let bounds = boundsInMotion(ids)
        guard wasInView, bounds.isValid, workspace != .render, editorCamera.activeSceneCameraID == nil, viewportSizePoints.height > 1 else { return }
        stepBack(to: bounds, viewportSizePoints)
        reevaluateScene()
    }

    func isInView(_ ids: [ObjectID], inMotion: Bool = false) -> Bool {
        let bounds = inMotion ? boundsInMotion(ids) : evaluatedBounds(ids)
        return bounds.isValid && viewportSizePoints.height > 1 && isInView(bounds, viewportSizePoints)
    }

    /// Moves the view to objects that are not fully in it, and never closer than it was. A look through a scene camera stays.
    func bringIntoView(_ ids: [ObjectID]) {
        let shown = ids.filter { snapshot.effectiveViewportVisible(objectID: $0) }, bounds = evaluatedBounds(shown)
        guard !shown.isEmpty, bounds.isValid, workspace != .render, editorCamera.activeSceneCameraID == nil else { return }
        guard let matrix = currentPacket?.activeCamera.viewProjMatrix else { return }
        let size = SIMD2(Double(viewportSizePoints.width), Double(viewportSizePoints.height))
        let isInside = VolumeBox(world: Transform(translation: bounds.center).matrix, size: bounds.max - bounds.min).corners.allSatisfy { corner in
            guard let point = CameraMath.project(worldPoint: corner, viewProjection: matrix, viewportSize: size) else { return false }
            return point.x >= 0 && point.y >= 0 && point.x <= size.x && point.y <= size.y
        }
        guard !isInside else { return }
        let before = editorCamera
        editorCamera.frame(bounds: bounds, marginFraction: 0.10, aspectRatio: viewportAspectRatio)
        editorCamera.distance = max(editorCamera.distance, before.distance)
        editorCamera.orthoWidth = max(editorCamera.orthoWidth, before.orthoWidth)
        persistEditorCamera()
        reevaluateScene()
    }

    /// A click or a box works on the visible part, where a point can have a copy. The document knows the real one.
    func realComponents(_ ids: Set<UInt64>, of object: ObjectID) -> Set<UInt64> {
        guard let id = snapshot.objects[object]?.kind.meshData?.meshID, let mesh = snapshot.meshes[id] else { return ids }
        return mesh.originalComponents(ids, in: selection.domain)
    }

    /// What Reveal Hidden would bring back, for the note on the canvas. Nil when nothing is hidden.
    var hiddenCountText: String? {
        switch selection.mode {
        case .object:
            // Lights and cameras are named apart, because nobody misses them in the picture.
            var objects = 0, lights = 0, cameras = 0
            for object in snapshot.objects.values where !object.viewportVisible {
                switch object.kind {
                case .light: lights += 1
                case .camera: cameras += 1
                default: objects += 1
                }
            }
            let parts = [(objects, "object"), (lights, "light"), (cameras, "camera")].filter { $0.0 > 0 }.map { "\($0.0) \($0.1)\($0.0 == 1 ? "" : "s")" }
            return parts.isEmpty ? nil : "\(parts.formatted(.list(type: .and, width: .standard).locale(Locale(identifier: "en_US")))) hidden"
        case .edit:
            let ids = Set(selection.selectedObjectIDs.compactMap { snapshot.objects[$0]?.kind.meshData?.meshID })
            let count = ids.reduce(0) { sum, id in
                guard let mesh = snapshot.meshes[id], mesh.hasHiddenFaces else { return sum }
                return sum + mesh.hiddenFaceCount
            }
            return count == 0 ? nil : count == 1 ? "1 face hidden" : "\(count) faces hidden"
        default: return nil
        }
    }
}

extension StudioWindowController {
    @objc func changeVisibilityAction(_ sender: NSMenuItem) {
        (sender.representedObject as? String).flatMap(VisibilityAction.init).map(state.changeVisibility)
    }

    func validateVisibilityItem(_ item: NSMenuItem) -> Bool {
        guard let id = item.representedObject as? String, let action = VisibilityAction(rawValue: id) else { return false }
        if action == .isolate { item.state = state.snapshot.isolatedObjectIDs == nil ? .off : .on }
        return state.preferences.commandRegistry.evaluateAvailability(commandID: id, context: state.currentCommandContext).isEnabled
    }
}

extension MainMenuBuilder {
    static func addVisibilityItems(to menu: NSMenu) {
        let hints: [VisibilityAction: String] = [.hide: "H", .hideOthers: "⇧H", .reveal: "⌥H", .isolate: "/"]
        for action in VisibilityAction.allCases {
            let item = menu.addItem(withTitle: "\(action.title) (\(hints[action]!))", action: #selector(StudioWindowController.changeVisibilityAction(_:)), keyEquivalent: "")
            item.representedObject = action.rawValue
        }
    }
}
