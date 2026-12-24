import AppKit
import PolyCore
import PolyMetal
import SwiftUI

extension DocumentEditorState {
    func perform(_ action: PrecisionAction) {
        if action == .toggleSnapping { snapSettings.enabled.toggle(); return }
        guard !hasActivePreview else { reportTransientError("Apply or cancel the active preview first."); return }
        if let space = action.space {
            guard space != .custom || hasCustomOrientation else { reportTransientError("Keep the directions of a selection first."); return }
            transformSpace = space
        } else if let pivot = action.pivot {
            pivotMode = pivot
        } else {
            switch action {
            case .keepDirections: captureOrientation()
            case .placeAnchor:
                isPlacingAnchor = true
                statusBannerMessage = "Click a point or a surface to put the anchor there. Press Esc to stop."
            case .anchorToSelection:
                guard let point = snapshot.transformPivot(pivotMode == .cursor3D ? .median : pivotMode, selection: selection,
                                                          worldMatrices: currentPacket?.worldMatrices ?? [:]) else {
                    reportTransientError("Select something first.")
                    return
                }
                setAnchor(point, axes: axes(.normal))
            case .anchorToCenter: setAnchor(.zero, axes: nil)
            case .selectionToAnchor: moveSelectionToAnchor()
            default: break
            }
        }
        reevaluateScene()
    }

    func axes(_ space: TransformSpace) -> simd_double3x3 {
        let right = editorCamera.rightVector, up = editorCamera.upVector
        return snapshot.transformAxes(space, selection: selection, worldMatrices: currentPacket?.worldMatrices ?? [:],
                                      view: simd_double3x3(columns: (right, up, simd_cross(right, up))), custom: customBasis)
    }

    func setAnchor(_ point: SIMD3<Double>, axes: simd_double3x3?) {
        var next = selection
        next.cursor3D = point
        next.cursorRotation = axes.map { Quatd.fromRotationMatrix($0) }
        history.updateSelection(next)
        selection = next
        reevaluateScene()
    }

    /// Puts the anchor on the exact point, edge middle or surface under the pointer, or on the ground.
    func placeAnchor(at cursor: SIMD2<Double>, viewport: SIMD2<Double>) {
        isPlacingAnchor = false
        statusBannerMessage = nil
        guard let packet = currentPacket, !hasActivePreview else { return }
        let camera = packet.activeCamera.viewProjMatrix
        let settings = SnapSettings(enabled: true, targets: [.vertex, .edgeMidpoint, .faceCenter, .faceSurface])
        do {
            let found = try SnapScene(snapshot: snapshot, evaluated: snapTargets(packet), excluding: [], settings: settings)
                .snap(raw: .zero, pivot: .zero, cursor: cursor, viewProjection: camera, viewport: viewport)
            if let found {
                setAnchor(found.snappedPosition, axes: found.snappedNormal.flatMap { .frame(normal: $0) })
            } else if let ray = CameraMath.screenRay(screenPoint: cursor, inverseViewProjection: camera.inverse, viewportSize: viewport),
                      abs(ray.direction.y) > 1e-6, case let distance = -ray.origin.y / ray.direction.y, distance > 0 {
                setAnchor(ray.origin + ray.direction * distance, axes: nil)
            } else {
                reportTransientError("Point at an object or at the ground.")
            }
        } catch { reportTransientError(error.localizedDescription) }
    }

    private func moveSelectionToAnchor() {
        guard let from = snapshot.transformPivot(pivotMode == .cursor3D ? .median : pivotMode, selection: selection,
                                                 worldMatrices: currentPacket?.worldMatrices ?? [:]) else {
            reportTransientError("Select something first.")
            return
        }
        do {
            let request = MeshEditTransform(.move(selection.cursor3D - from), pivot: from), label = "Move to Anchor"
            let action = selection.mode == .edit
                ? try LastAction(.transform(request), label: label, worldMatrices: currentPacket?.worldMatrices ?? [:])
                : try LastAction(request, objects: selection.selectedObjectIDs, label: label)
            if commit(try action.command(in: snapshot, selection: selection)) { lastAction.remember(action, step: history.newestStep) }
        } catch { reportTransientError(error.localizedDescription) }
    }
}

extension StudioWindowController {
    @objc func precisionMenuAction(_ sender: NSMenuItem) {
        (sender.representedObject as? String).flatMap(PrecisionAction.init).map(state.perform)
    }

    func validatePrecisionItem(_ item: NSMenuItem) -> Bool {
        guard let action = (item.representedObject as? String).flatMap(PrecisionAction.init) else { return false }
        item.state = action == .toggleSnapping ? (state.snapSettings.enabled ? .on : .off)
            : action.space.map { $0 == state.transformSpace } ?? action.pivot.map { $0 == state.pivotMode } ?? false ? .on : .off
        if action == .directionsKept && !state.hasCustomOrientation { return false }
        return state.preferences.commandRegistry.evaluateAvailability(commandID: action.rawValue, context: state.currentCommandContext).isEnabled
    }
}

extension MainMenuBuilder {
    static func addPrecisionItems(to menu: NSMenu) {
        let item = NSMenuItem(title: "Snapping and Directions", action: nil, keyEquivalent: ""), submenu = NSMenu(title: item.title)
        for action in PrecisionAction.allCases {
            if [.directionsWorld, .turnMiddle, .placeAnchor].contains(action) { submenu.addItem(.separator()) }
            let hint = action == .toggleSnapping ? " (⇧Tab)" : ""
            submenu.addItem(withTitle: action.title + hint, action: #selector(StudioWindowController.precisionMenuAction(_:)), keyEquivalent: "")
                .representedObject = action.rawValue
        }
        item.submenu = submenu
        menu.addItem(item)
    }
}

// MARK: - Panel

struct SnappingPanel: View {
    @Bindable var editor: DocumentEditorState

    private static let targets: [(String, SnapTargetKind)] = [
        ("Grid", .grid), ("Points", .vertex), ("Edges", .edge), ("Edge middles", .edgeMidpoint),
        ("Surfaces", .faceSurface), ("Face centers", .faceCenter), ("Right angles", .perpendicular)
    ]

    var body: some View {
        StudioPanelFrame("Snapping", subtitle: "Things jump into place as you move them.", width: 320) {
            Toggle("Snapping", isOn: $editor.snapSettings.enabled).toggleStyle(.switch).labelsHidden()
                .accessibilityIdentifier("macpoly.snap.enabled")
        } content: {
            VStack(alignment: .leading, spacing: 7) {
                StudioCaption("Snap To")
                LazyVGrid(columns: [GridItem(.flexible(), alignment: .leading), GridItem(.flexible(), alignment: .leading)], alignment: .leading, spacing: 6) {
                    ForEach(Self.targets, id: \.1) { title, kind in target(title, kind) }
                }
                Picker("On", selection: $editor.snapSettings.targetObjectID) {
                    Text("Any visible object").tag(ObjectID?.none)
                    ForEach(editor.snapshot.objectOrder, id: \.self) { id in
                        if let object = editor.snapshot.objects[id], object.kind.meshData != nil,
                           !editor.selection.selectedObjectIDs.contains(id),
                           editor.snapshot.effectiveViewportVisible(objectID: id) {
                            Text(object.name).tag(Optional(id))
                        }
                    }
                }
                .accessibilityIdentifier("macpoly.snap.target")
                if !editor.snapSettings.targets.isDisjoint(with: [.faceSurface, .faceCenter]) {
                    step("offset", "Gap to the surface", .length, editor.snapSettings.surfaceOffsetMeters ?? 0, -1000...1000) {
                        editor.snapSettings.surfaceOffsetMeters = $0
                    }
                    if editor.selection.mode == .object {
                        Toggle("Tilt to match the surface", isOn: $editor.snapSettings.alignToSurfaceNormal)
                    }
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                StudioCaption("Steps")
                step("grid", "Move", .length, editor.snapSettings.gridIncrementMeters, 0.0001...1000) { editor.snapSettings.gridIncrementMeters = $0 }
                step("angle", "Rotate", .angle, editor.snapSettings.rotationIncrementDegrees, 0.1...180) { editor.snapSettings.rotationIncrementDegrees = $0 }
                step("scale", "Scale", .number, editor.snapSettings.scaleIncrement, 0.001...10) { editor.snapSettings.scaleIncrement = $0 }
                Toggle("Count from where it started", isOn: $editor.snapSettings.stepsFromStart)
                    .disabled(!editor.snapSettings.targets.contains(.grid))
                    .help("Moves by whole steps. Otherwise things land on the lines of the grid.")
                    .accessibilityIdentifier("macpoly.snap.fromStart")
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                StudioCaption("Directions")
                Picker("Follow", selection: $editor.transformSpace) {
                    Text("World").tag(TransformSpace.world)
                    Text("Object").tag(TransformSpace.local)
                    Text("Parent").tag(TransformSpace.parent)
                    Text("Selected surface").tag(TransformSpace.normal)
                    Text("View").tag(TransformSpace.view)
                    Text("Anchor").tag(TransformSpace.cursor)
                    if editor.hasCustomOrientation { Text("Kept directions").tag(TransformSpace.custom) }
                }
                .accessibilityIdentifier("macpoly.snap.directions")
                Picker("Turn around", selection: $editor.pivotMode) {
                    Text("Middle of selection").tag(PivotMode.median)
                    Text("Middle of its box").tag(PivotMode.bounds)
                    Text("Each object’s center").tag(PivotMode.individualOrigins)
                    Text("Last selected").tag(PivotMode.activeElement)
                    Text("Anchor").tag(PivotMode.cursor3D)
                }
                .accessibilityIdentifier("macpoly.snap.pivot")
                HStack(spacing: 8) {
                    Button("Keep These Directions") { editor.perform(.keepDirections) }
                        .help(PrecisionAction.keepDirections.tooltip).disabled(editor.selection.selectedObjectIDs.isEmpty)
                        .accessibilityIdentifier("macpoly.snap.keep")
                    Menu("Anchor") {
                        ForEach([PrecisionAction.placeAnchor, .anchorToSelection, .anchorToCenter, .selectionToAnchor], id: \.self) { action in
                            Button(action.title) { editor.perform(action) }
                        }
                    }
                    .fixedSize().help("The anchor is a point that you place. Press P to put it under the pointer.")
                    .accessibilityIdentifier("macpoly.snap.anchor")
                }
                .disabled(editor.hasActivePreview)
            }
        }
        .font(.system(size: 12))
    }

    private func target(_ title: String, _ kind: SnapTargetKind) -> some View {
        Toggle(title, isOn: Binding(get: { editor.snapSettings.targets.contains(kind) }, set: { on in
            if on { editor.snapSettings.targets.insert(kind) } else { editor.snapSettings.targets.remove(kind) }
        }))
        .help(kind == .perpendicular ? "Where a line from the start meets an edge at a right angle" : "")
        .accessibilityIdentifier("macpoly.snap.to.\(kind.rawValue)")
    }

    private func step(_ id: String, _ title: String, _ kind: ActionField.Kind, _ value: Double, _ range: ClosedRange<Double>,
                      change: @escaping @MainActor (Double) -> Void) -> some View {
        ActionFieldRow(field: ActionField(id, title, kind, value, range), unit: editor.snapshot.displayUnit, prefix: "macpoly.snap") {
            change(min(max($0, range.lowerBound), range.upperBound))
        }
    }
}
