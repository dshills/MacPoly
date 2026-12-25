import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI

extension DocumentEditorState: VolumeHost {
    var volumeDocument: DocumentSnapshot { committedSnapshot }
    var isVolumeBlocked: Bool { hasActivePreview || activePaintStroke != nil }

    var mayStoreVolume: Bool { agent?.personMayEdit != false }
    func applyVolume(_ command: DocumentCommand) -> Bool { commit(command) }

    var volumeFrame: Int { currentFrame }

    func isWatchingVolume(_ id: ObjectID) -> Bool { workspace != .render && activeVolume?.id == id }

    func playVolume(from frame: Int) {
        stopPlayback()
        currentFrame = frame
        startPlayback()
    }

    /// The selected volume, also while its box is dragged.
    var activeVolume: (id: ObjectID, object: SceneObject, volume: SceneVolume)? {
        guard selection.mode == .object, selection.selectedObjectIDs.count == 1, let object = activeObject, let volume = object.volume else { return nil }
        return (object.id, object, volume)
    }

    @discardableResult
    func editVolume(_ id: ObjectID, _ change: (inout SceneVolume) -> Void) -> Bool {
        guard let old = committedSnapshot.objects[id]?.volume else { return false }
        var next = old
        change(&next)
        return next == old ? true : commit(.setVolume(objectID: id, next))
    }

    /// A typed length. Smoke stands on its floor, so its box grows upwards. The other sides move together.
    func setVolumeSize(_ id: ObjectID, axis: Int, to length: Double) {
        if let command = VolumeResize.command(id, axis: axis, to: length, moving: axis == 1 ? .top : nil, in: committedSnapshot) { commit(command) }
    }

    func addVolume(_ kind: SceneVolume.Kind) {
        guard !isVolumeBlocked else { return reportTransientError("Apply or cancel the active tool first.") }
        if selection.mode != .object { setInteractionMode(.object) }
        let meshes = snapshot.objectOrder.filter { snapshot.objects[$0]?.kind.meshData != nil && snapshot.effectiveViewportVisible(objectID: $0) }
        let bounds = Dictionary(uniqueKeysWithValues: meshes.map { ($0, evaluatedBounds([$0])) })
        let addition = VolumeAddition(kind, selected: selection.selectedObjectIDs, bounds: bounds, in: snapshot) { makeUniqueName($0) }
        guard commit(addition.command) else { return }
        showInspector = true
        frameSelection()
        statusBannerMessage = addition.message
        statusBannerOffer = addition.fullLength.map { full in
            StatusOffer(message: addition.message, title: "Use Full Length", help: full.message + " Your keys stay where they are.") { editor in
                guard editor.committedSnapshot.objects[addition.id]?.volume == addition.fittedVolume else {
                    return editor.reportTransientError("The \(kind.title.lowercased()) has changed since. Set its last frame in the inspector.")
                }
                if editor.commit(full.command) { editor.statusBannerMessage = full.message }
            }
        }
    }

    func clearVolumeBake(_ id: ObjectID) { _ = commit(.setVolumeBake(objectID: id, nil)) }

    /// Says what was left out of a project that opened. Damaged smoke costs the bake, never the scene.
    func showLoadWarnings(_ items: [DiagnosticItem]) {
        let warnings = items.filter { $0.code == "STORAGE_VOLUME_DAMAGED" }
        guard let first = warnings.first else { return }
        statusBannerMessage = first.message + (warnings.count > 1 ? " \(warnings.count - 1) more had the same problem." : "")
    }

    /// Commands from the palette, without the "volume." in front.
    func runVolumeCommand(_ name: String) {
        if let kind = SceneVolume.Kind(rawValue: name) { return addVolume(kind) }
        if name == "fromMesh" { return beginMeshFog() }
        guard let active = activeVolume else { return reportTransientError("Select smoke or fire first. Click the outline of its box.") }
        guard active.volume.needsBake || name == "mesh" else { return reportTransientError("Fog needs no bake. It shows its changes at once.") }
        switch name {
        case "bake":
            showInspector = true
            volumes.bake(active.id, in: self)
        case "clear":
            guard snapshot.volumeBakes[active.id] != nil else { return reportTransientError("There is no bake to clear.") }
            clearVolumeBake(active.id)
        case "mesh": beginVolumeMesh(active.id)
        default: break
        }
    }

    // MARK: - The canvas

    var showsVolumeBoxes: Bool { workspace != .render && selection.mode == .object && shownOverlays.showOutlines }

    /// Boxes as they are on the canvas now.
    var volumeBoxes: [(id: ObjectID, box: VolumeBox)] {
        guard showsVolumeBoxes, let packet = currentPacket else { return [] }
        return packet.volumes.filter(\.viewportVisible).map { ($0.objectID, VolumeBox(world: $0.world, size: $0.volume.size)) }
    }

    private var activeVolumeBox: (id: ObjectID, box: VolumeBox)? {
        guard let id = activeVolume?.id, !snapshot.effectiveLocked(objectID: id) else { return nil }
        return volumeBoxes.first { $0.id == id }
    }

    func volumeHandlePlaces(_ view: VolumeView) -> [(GasSettings.Side, SIMD2<Double>)] {
        guard volumeCanvas.picking == nil, let box = activeVolumeBox?.box else { return [] }
        return GasSettings.Side.allCases.compactMap { side in view.point(box.handle(side)).map { (side, $0) } }
    }

    func hoverVolume(_ point: SIMD2<Double>?, _ view: VolumeView?) {
        let box = hasActivePreview || volumeCanvas.picking != nil ? nil : activeVolumeBox?.box
        if volumeCanvas.hover(point, box: box, view) { onRequestViewportRedraw?() }
    }

    func isOnClearVolumeHandle(_ point: SIMD2<Double>, _ view: VolumeView) -> Bool {
        !hasActivePreview && volumeCanvas.picking == nil && activeVolumeBox?.box.isOnClearHandle(point, view) == true
    }

    func pressVolume(at point: SIMD2<Double>, _ view: VolumeView) -> Bool {
        guard let (id, box) = activeVolumeBox else { return false }
        return volumeCanvas.press(at: point, on: id, box: box, view, in: self)
    }

    /// Selects the volume whose outline is under a point.
    func pickVolume(at point: SIMD2<Double>, _ view: VolumeView, toggle: Bool, solid: () -> SIMD3<Double>?) -> Bool {
        guard !hasActivePreview else { return false }
        // Boxes that share an outline there ask for the same object, so one search is enough.
        var wall: SIMD3<Double>??
        func found() -> SIMD3<Double>? {
            if let wall { return wall }
            let place = solid()
            wall = .some(place)
            return place
        }
        let near = volumeBoxes.compactMap { item in item.box.click(at: point, view, solid: found).map { (id: item.id, away: $0) } }
        guard let id = near.min(by: { $0.away < $1.away })?.id else { return false }
        updateSelection {
            guard toggle else { return $0.selectSingleObject(id) }
            if $0.selectedObjectIDs.contains(id) { $0.selectedObjectIDs.removeAll { $0 == id } } else { $0.selectedObjectIDs.append(id) }
            $0.activeObjectID = $0.selectedObjectIDs.last
        }
        return true
    }

    var isPickingVolumeSource: Bool { volumeCanvas.picking != nil && selection.mode == .object && workspace != .render && !hasActivePreview }

    func pickVolumeSource(_ object: ObjectID?) {
        if let message = volumeCanvas.pick(object, in: self) { reportTransientError(message) }
        onRequestViewportRedraw?()
    }

    /// Outlines of every volume, and the handles of the selected one.
    func volumeOverlay() -> SketchOverlayState? {
        guard let packet = currentPacket else { return nil }
        let boxes = volumeBoxes
        guard !boxes.isEmpty else { return nil }
        let view = VolumeView(viewProjection: packet.activeCamera.viewProjMatrix,
                              size: SIMD2(Double(max(viewportSizePoints.width, 1)), Double(max(viewportSizePoints.height, 1))))
        var overlay = SketchOverlayState()
        overlay.isOnTop = true
        let chosen = Set(selection.selectedObjectIDs)
        for (id, box) in boxes {
            let isChosen = chosen.contains(id)
            let color: SIMD3<Float> = isChosen ? [1, 0.62, 0.1] : Self.tint(of: snapshot.objects[id]?.volume?.kind ?? .smoke)
            for edge in box.edges {
                // The far side is fainter, so that the box reads as a solid.
                let isNear = edge.sides.contains { box.faces($0, view) }
                overlay.lines.append(.init([edge.a, edge.b], color: SIMD4(color, isNear ? (isChosen ? 1 : 0.7) : (isChosen ? 0.35 : 0.2))))
            }
        }
        if volumeCanvas.picking == nil, !hasActivePreview || volumeCanvas.isDragging, let (_, box) = activeVolumeBox {
            for side in GasSettings.Side.allCases where !volumeCanvas.isDragging || side == volumeCanvas.hovered {
                let isHot = side == volumeCanvas.hovered, isNear = box.faces(side, view)
                overlay.points.append(.init([box.handle(side)], color: [0.05, 0.06, 0.08, isNear || isHot ? 0.9 : 0.4], size: isHot ? 19 : 15))
                overlay.points.append(.init([box.handle(side)], color: isHot ? [1, 1, 1, 1] : [1, 0.62, 0.1, isNear ? 1 : 0.5], size: isHot ? 14 : 10))
            }
        }
        return overlay
    }

    private static func tint(of kind: SceneVolume.Kind) -> SIMD3<Float> {
        switch kind {
        case .smoke: [0.62, 0.7, 0.8]
        case .fire: [1, 0.45, 0.25]
        case .fog: [0.45, 0.75, 0.95]
        }
    }
}
