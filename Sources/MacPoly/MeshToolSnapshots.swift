#if DEBUG
import AppKit
import PolyCore
import SwiftUI

/// The mesh tools at work: a preview while dragging, and the panel over a small window.
extension InterfacePicture {
    static let meshTools: [InterfacePicture] = {
        let small = NSSize(width: 1024, height: 700), full = NSSize(width: 1728, height: 1080)
        return [(small, StudioAppearance.dark), (small, .light), (full, .dark), (full, .light)].flatMap { size, look -> [InterfacePicture] in
            let suffix = (size == small ? "-small" : "") + (look == .light ? "-light" : "")
            return [
                InterfacePicture("tool-rip" + suffix, size: size, appearance: look) { try tool($0, .rip, .edge, drag: 90) },
                InterfacePicture("tool-push" + suffix, size: size, appearance: look) { try tool($0, .pushPull, .face, drag: 120) },
                InterfacePicture("tool-round" + suffix, size: size, appearance: look) { try tool($0, .bevelVertices, .vertex, drag: 160, values: ["segments": 6]) },
                InterfacePicture("inset-each" + suffix, size: size, appearance: look) { insetEach($0) },
                InterfacePicture("inset-widest" + suffix, size: size, appearance: look) { insetOne($0, share: 1) },
                InterfacePicture("inset-too-wide" + suffix, size: size, appearance: look) { insetOne($0, share: 1.5) },
                InterfacePicture("bevel-modifier" + suffix, size: size, appearance: look) { try bevelModifier($0) },
                InterfacePicture("bevel-corners" + suffix, size: size, appearance: look) { bevelCorners($0) },
                InterfacePicture("tool-rip-side" + suffix, size: size, appearance: look) { try ripSide($0) },
                InterfacePicture("bevel-note" + suffix, size: size, appearance: look) { bevelNote($0) },
                InterfacePicture("tool-bevel-note" + suffix, size: size, appearance: look) { bevelToolNote($0) },
                InterfacePicture("edge-values" + suffix, size: size, appearance: look) { try edgeValues($0) },
                InterfacePicture("new-shapes" + suffix, size: size, appearance: look) { newShapes($0) },
                InterfacePicture("new-placement" + suffix, size: size, appearance: look) {
                    try checkPlacement($0.macPolyDocument.editorState)
                },
                InterfacePicture("new-in-look" + suffix, size: size, appearance: look, settle: 1500) {
                    BeautifulView.shared.look = .goldenHour
                    let state = $0.macPolyDocument.editorState
                    state.startBeautiful()
                    _ = state.addSurface(.patch) && state.addShape(.geoSphere()) && state.addShape(.cone(capEnds: false))
                    state.frameNewScene()
                },
                InterfacePicture("new-beside" + suffix, size: size, appearance: look) {
                    let state = $0.macPolyDocument.editorState
                    _ = state.addSurface(.patch) && state.addShape(.geoSphere())
                },
                InterfacePicture("surface-editor" + suffix, size: size, appearance: look) { surfaceEditor($0) }
            ]
        }
    }()

    /// Check the real editor path with a look enabled, including an explicit origin.
    private static func checkPlacement(_ state: DocumentEditorState) throws {
        BeautifulView.shared.look = .goldenHour
        let meshes = state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id)
        if !meshes.isEmpty { try holds(state.commit(.deleteObjects(objectIDs: meshes, keepChildren: true)), "clear starter") }
        let center = ObjectID(), patch = ObjectID(), floor = ObjectID()
        try holds(state.commit(.addPrimitive(kind: .cube(), transform: .identity, objectID: center)), "explicit cube")
        try holds(state.snapshot.objects[center]?.transform == .identity, "explicit origin")
        let before = state.history.undoCount
        try holds(state.addShape(.plane(width: 12, depth: 12), name: "Ground", objectID: floor), "ground")
        try holds(state.snapshot.objects[floor]?.transform == .identity, "ground stays centered")
        state.goToHistory(step: before)
        try holds(state.addShape(.plane(), objectID: patch), "plane")
        guard let place = state.snapshot.objects[patch]?.transform else { throw CocoaError(.featureUnsupported) }
        try holds(place.translation.y == 0 && (place.translation.x != 0 || place.translation.z != 0), "plane beside cube")
        try holds(state.history.undoCount == before + 1, "one step")
        state.goToHistory(step: before)
        try holds(state.snapshot.objects[patch] == nil && state.snapshot.objects[center] != nil, "undo just the plane")
        state.goToHistory(step: before + 1)
        try holds(state.snapshot.objects[patch]?.transform == place, "redo at the same place")
        state.frameNewScene()
    }

    /// Every face of a divided cube with a border of its own, sunk into the cube.
    private static func insetEach(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let data = cube.kind.meshData,
              let mesh = try? state.snapshot.meshes[data.meshID]?.subdivideFaces(faceIDs: nil, cuts: 2).get() else { return }
        _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: mesh, label: "Divide"))
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        state.updateSelection { var parts = MeshComponentSelection(); parts.faces = Set(mesh.faces.map(\.id)); $0.setComponents(parts, for: cube.id) }
        state.frameSelection()
        state.beginInsetPreview(initialThickness: 0.07, depth: -0.08)
    }

    /// One face of the cube, with a share of the widest inset that fits.
    private static func insetOne(_ controller: StudioWindowController, share: Double) {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let data = cube.kind.meshData, let mesh = state.snapshot.meshes[data.meshID],
              let top = mesh.faces.max(by: { mesh.faceNormal(faceID: $0.id).y < mesh.faceNormal(faceID: $1.id).y }) else { return }
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        state.setInteractionMode(.edit)
        state.setComponentDomain(.face)
        state.updateSelection { var parts = MeshComponentSelection(); parts.faces = [top.id]; $0.setComponents(parts, for: cube.id) }
        state.beginInsetPreview()
        state.updateInsetPreview(thickness: (state.insetWidest ?? 0) * share, depth: 0.2)
    }

    private static func bevelModifier(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }) else { return }
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        _ = state.commit(.addModifier(objectID: cube.id, modifier: ModifierSpec(kind: .bevel(width: 0.3, segments: 8, filter: .angle, angleDegrees: 30, shape: .init(profile: 0.6)))))
    }

    /// Every corner choice, from a hollow profile to a square one.
    private static func bevelCorners(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.deleteObjects(objectIDs: state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id), keepChildren: true))
        for (row, corner) in MeshBevelCorner.allCases.enumerated() {
            for (column, profile) in [0.1, 0.35, 0.5, 0.7, 0.9].enumerated() {
                guard state.addShape(.cube()), let id = state.snapshot.objectOrder.last else { return }
                _ = state.commit(.setTransform(objectID: id, transform: Transform(translation: [Double(column) * 2.4, Double(2 - row) * 2.4, 0])))
                _ = state.commit(.addModifier(objectID: id, modifier: ModifierSpec(kind: .bevel(width: 0.7, segments: 5, filter: .all, angleDegrees: 30, shape: .init(profile: profile, corner: corner)))))
            }
        }
        state.updateSelection { $0.selectedObjectIDs = state.snapshot.objectOrder }
        state.frameSelection()
        state.updateSelection { $0.selectedObjectIDs = [] }
    }

    /// Corners that are too tight for a square profile, and the note about them.
    private static func bevelNote(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.deleteObjects(objectIDs: state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id), keepChildren: true))
        guard state.addShape(.cone(segments: 3)), let id = state.snapshot.objectOrder.last else { return }
        state.updateSelection { $0.selectedObjectIDs = [id]; $0.activeObjectID = id }
        _ = state.commit(.addModifier(objectID: id, modifier: ModifierSpec(kind: .bevel(width: 0.2, segments: 8, filter: .all, angleDegrees: 30, shape: .init(profile: 0.9)))))
        state.frameSelection()
    }

    private static func holds(_ good: Bool, _ what: String) throws {
        if !good { throw NSError(domain: "MeshToolSnapshots", code: 1, userInfo: [NSLocalizedDescriptionKey: "Not true: \(what)"]) }
    }

    /// A rip shows a plain distance on both sides, and typing keeps the side it was dragged to.
    private static func ripSide(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        try tool(controller, .rip, .edge, drag: 0, values: ["distance": 0.1])
        guard let distance = MeshTool.rip.parameter("distance") else { throw CocoaError(.featureUnsupported) }
        func now() throws -> (stored: Double, shown: Double) {
            guard case .tool(let tool, let values, _)? = state.modalSession else { throw CocoaError(.featureUnsupported) }
            return (values[distance], state.shownValue(tool, distance, values))
        }
        func type(_ text: String) { for key in text { _ = state.meshToolKey(String(key), isDelete: false, isTab: false) } }
        func start(_ value: Double) { state.updateMeshTool(MeshToolValues(["distance": value])) }
        for side in [1.0, -1] {
            start(side * 0.1)
            try holds(try now().shown == 0.1, "side \(side) shows a plain distance")
            type("0.25")
            try holds(abs(try now().stored - side * 0.25) < 1e-9, "typing keeps side \(side)")
            start(side * 0.1)
            type("-0.25")
            try holds(abs(try now().stored + side * 0.25) < 1e-9, "a minus sign opens the side across from \(side)")
            start(side * 0.1)
            state.setMeshToolValue(distance, 0)
            state.setMeshToolValue(distance, 0.3)
            try holds(abs(try now().stored - side * 0.3) < 1e-9, "the slider keeps side \(side) through zero")
        }
    }

    /// The same note while the tool runs, in the line at the bottom.
    private static func bevelToolNote(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.deleteObjects(objectIDs: state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id), keepChildren: true))
        guard state.addShape(.cone(segments: 3)), let id = state.snapshot.objectOrder.last,
              let key = state.snapshot.objects[id]?.kind.meshData?.meshID, let mesh = state.snapshot.meshes[key] else { return }
        state.updateSelection { $0.selectedObjectIDs = [id]; $0.activeObjectID = id }
        state.setInteractionMode(.edit)
        state.setComponentDomain(.edge)
        state.updateSelection { var parts = MeshComponentSelection(); parts.edges = Set(mesh.edges.map(\.id)); $0.setComponents(parts, for: id) }
        state.frameSelection()
        state.beginBevelPreview(initialWidth: 0.2, segments: 8)
        state.updateBevelShape(profile: 0.9)
    }

    private static func surfaceEditor(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.deleteObjects(objectIDs: state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id), keepChildren: true))
        for (index, start) in SurfaceSource.Start.allCases.enumerated() {
            guard state.addSurface(start), let id = state.snapshot.objectOrder.last, let made = state.snapshot.objects[id] else { return }
            _ = state.commit(.setTransform(objectID: id, transform: Transform(translation: [Double(index) * 2.8 - 4.2, made.transform.translation.y, 0])))
            state.updateSelection { $0.selectedObjectIDs = [id]; $0.activeObjectID = id }
        }
        guard let ball = state.snapshot.objects.values.first(where: { $0.name == SurfaceSource.Start.sphere.title }), let mesh = ball.kind.meshData?.meshID,
              let source = state.snapshot.geometrySources[mesh] else { return }
        controller.window?.beginSheet(NSWindow(contentViewController: NSHostingController(rootView: GeometrySourceEditor(editor: state, objectID: ball.id, source: source))))
    }

    /// Shapes as they look right after adding them, with the settings of the last one.
    private static func newShapes(_ controller: StudioWindowController) {
        let state = controller.macPolyDocument.editorState
        _ = state.commit(.deleteObjects(objectIDs: state.snapshot.objects.values.filter { $0.kind.meshData != nil }.map(\.id), keepChildren: true))
        for (index, kind) in [PrimitiveKind.plane(segX: 10, segZ: 10), .cone(capEnds: false), .circle(), .cylinder(capEnds: false), .geoSphere()].enumerated() {
            guard state.addShape(kind), let id = state.snapshot.objectOrder.last, let made = state.snapshot.objects[id] else { return }
            _ = state.commit(.setTransform(objectID: id, transform: Transform(translation: [Double(index % 3) * 2.6 - 2.6, made.transform.translation.y, Double(index / 3) * 2.6])))
            state.updateSelection { $0.selectedObjectIDs = [id]; $0.activeObjectID = id }
        }
    }

    /// Edges of one cube with different weights, and the modifier that uses them.
    private static func edgeValues(_ controller: StudioWindowController) throws {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let mesh = state.snapshot.meshes[cube.kind.meshData!.meshID] else { return }
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        _ = state.commit(.addModifier(objectID: cube.id, modifier: ModifierSpec(kind: .bevel(width: 0.35, segments: 6, filter: .weight, angleDegrees: 30))))
        state.setInteractionMode(.edit)
        state.setComponentDomain(.edge)
        func pick(_ ids: [UInt64]) { state.updateSelection { var parts = MeshComponentSelection(); parts.edges = Set(ids); $0.setComponents(parts, for: cube.id) } }
        let ids = mesh.edges.map(\.id)
        for (index, weight) in [1.0, 0.25, 0.6].enumerated() {
            pick(Array(ids[(index * 4)..<(index * 4 + 4)]))
            state.applyMeshOperation(.edgeValues(.init(bevelWeight: weight)), label: "Set Bevel Weight")
        }
    }

    private static func tool(_ controller: StudioWindowController, _ tool: MeshTool, _ domain: ComponentDomain, drag: Double,
                             values: [String: Double] = [:]) throws {
        let state = controller.macPolyDocument.editorState
        guard let cube = state.snapshot.objects.values.first(where: { $0.kind.meshData != nil }), let data = cube.kind.meshData else { return }
        // Enough faces for the tool to have something to work on.
        guard let mesh = try? state.snapshot.meshes[data.meshID]?.subdivideFaces(faceIDs: nil, cuts: 3).get() else { return }
        _ = state.commit(.replaceMesh(meshID: data.meshID, newMesh: mesh, label: "Divide"))
        state.updateSelection { $0.selectedObjectIDs = [cube.id]; $0.activeObjectID = cube.id }
        state.setInteractionMode(.edit)
        state.setComponentDomain(domain)
        let high = mesh.bounds.max.y
        func isInside(_ id: UInt64) -> Bool {
            mesh.findVertex(id: id).map { $0.position.y > high - 1e-6 && abs($0.position.x) < high * 0.6 && abs($0.position.z) < high * 0.6 } ?? false
        }
        let ids: [UInt64]
        switch domain {
        case .vertex: ids = mesh.vertices.filter { $0.position.y > high - 1e-6 && abs($0.position.x) > high * 0.9 && abs($0.position.z) > high * 0.9 }.map(\.id)
        case .edge: ids = mesh.edges.filter { isInside($0.v0) && isInside($0.v1) && [$0.v0, $0.v1].allSatisfy { abs(mesh.findVertex(id: $0)?.position.z ?? 1) < 1e-6 } }.map(\.id)
        case .face: ids = mesh.faces.filter { mesh.faceNormal(faceID: $0.id).y > 0.9 }.map(\.id)
        }
        state.updateSelection {
            var parts = MeshComponentSelection()
            parts[domain] = Set(ids)
            $0.setComponents(parts, for: cube.id)
        }
        state.frameSelection()
        var start = MeshToolValues()
        for (id, value) in values { if let parameter = tool.parameter(id) { start[parameter] = value } }
        state.beginMeshTool(tool, values: start)
        guard state.modalSession != nil else { throw CocoaError(.featureUnsupported) }
        state.dragMeshTool(from: start, pixels: drag, fine: false)
        state.toolPointer = CGPoint(x: state.viewportSizePoints.width * 0.6, y: state.viewportSizePoints.height * 0.45)
    }
}
#endif
