import AppKit
import MacPoly
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Send AppKit events only to this probe's hidden Debug viewport.
@main @MainActor
struct Visibility {
    static func require(_ ok: Bool, _ message: String) throws {
        if !ok { throw PolyCoreError.invalidOperation(message) }
    }

    static func main() async throws {
        try require(ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1", "Use visibility.py")
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        for scale in [1, 2] {
            for reflected in [false, true] {
                for realize in [false, true] {
                    try await check(scale: scale, reflected: reflected, realize: realize)
                }
            }
        }
    }

    static func check(scale: Int, reflected: Bool, realize: Bool) async throws {
        let label = "scale=\(scale) reflected=\(reflected) realized=\(realize)"
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let tetra = try MeshHandle.buildFromRaw(
            positions: [[0,0,0], [1,0,0], [0,2,0], [0.25,0.25,3]],
            faceCornerCounts: [3,3,3,3], faceVertexIndices: [0,2,1, 0,1,3, 0,3,2, 1,2,3]).get().mesh
        let source = SceneObject(name: "Source", collectionID: root, viewportVisible: false, renderVisible: false,
                                 kind: .mesh(.init(meshID: tetra.meshID)))
        let read = GeometryNode(name: "Read", kind: .objectInfo, parameters: [
            "object": .string(source.id.uuidString), "space": .string("original"), "asInstance": .bool(true)])
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        let nodes = realize ? [read, GeometryNode(name: "Realize", kind: .realizeInstances), output] : [read, output]
        let links = zip(nodes, nodes.dropFirst()).map {
            NodeLink(fromNodeID: $0.id, fromSocket: "Geometry", toNodeID: $1.id, toSocket: "Geometry")
        }
        let graph = GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
        let sign = reflected ? -1.0 : 1.0
        let base = Transform(translation: [-1,0.5,0], rotation: Quatd(axis: [0,0,1], angleRadians: .pi/2),
                             scale: [sign * 1.5,0.75,1])
        let cube = MeshHandle.cube(size: [0.25,0.25,0.25])
        let host = SceneObject(name: "Host", collectionID: root, transform: base,
                               kind: .mesh(.init(meshID: cube.meshID, geometryGraph: graph)))
        // The projected triangle extends left 1.5 and up or down 1.5 from
        // the host origin. Put a smaller cube behind its (1/4, 1/4) point.
        let rear = SceneObject(name: "Rear", collectionID: root,
            transform: Transform(translation: [-1.375,0.5 + sign * 0.375,-1]), kind: .mesh(.init(meshID: cube.meshID)))
        scene.meshes = [tetra.meshID: tetra, cube.meshID: cube]
        for object in [rear, host, source] {
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
        }
        scene.collections[root]?.objectIDs = scene.objectOrder

        let editor = DocumentEditorState(initialSnapshot: scene)
        defer { editor.closeEvaluation() }
        editor.editorCamera = EditorCameraState(yaw: 0, pitch: 0, distance: 8, isOrthographic: true, orthoWidth: 8)
        editor.viewportAspectRatio = 4.0 / 3
        editor.snapSettings.enabled = false
        editor.transformSpace = .world
        editor.setSelectionDirectly(.init())
        let view = ViewportMTKView(editorState: editor)
        let window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = view
        view.autoResizeDrawable = false
        view.drawableSize = CGSize(width: 800 * scale, height: 600 * scale)
        for _ in 0..<500 where !view.renderer.isDeviceAvailable {
            try await Task.sleep(for: .milliseconds(20))
        }
        try require(view.renderer.isDeviceAvailable && editor.isMetalAvailable, "Metal unavailable")
        guard let packet = editor.currentPacket, !packet.hasBlockingErrors else {
            throw PolyCoreError.invalidOperation("Invalid scene")
        }
        let copies = packet.instanceBatches.filter { $0.prototype.objectID == host.id }.flatMap(\.placements)
        try require(copies.count == (realize ? 0 : 1), "Unexpected copy count")
        let stableID = copies.first?.stableID

        func mouse(_ type: NSEvent.EventType, _ point: NSPoint) throws {
            if type == .leftMouseDown {
                // Debug hook for an unordered window. Selection still uses the real Metal ID pass.
                view.renderer.treatCurrentFrameAsDisplayed()
                let context = view.renderer.selectableContext()
                try require(context?.viewport?.drawableWidth == 800 * scale &&
                            context?.viewport?.drawableHeight == 600 * scale, "Unexpected drawable size")
            }
            guard let event = NSEvent.mouseEvent(with: type, location: view.convert(point, to: nil),
                modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber,
                context: nil, eventNumber: 0, clickCount: 1, pressure: 1) else {
                throw PolyCoreError.invalidOperation("Missing mouse event")
            }
            switch type {
            case .leftMouseDown: view.mouseDown(with: event)
            case .leftMouseDragged: view.mouseDragged(with: event)
            default: view.mouseUp(with: event)
            }
        }
        func click(_ point: NSPoint, _ expected: ObjectID?) throws {
            editor.setActiveGizmoTool(.select)
            try mouse(.leftMouseDown, point)
            try mouse(.leftMouseUp, point)
            let selection = editor.selection
            try require(selection.activeObjectID == expected &&
                        selection.selectedObjectIDs == (expected.map { [$0] } ?? []) &&
                        selection.activePlacementID == (expected == host.id ? stableID : nil),
                        "\(label) wrong selection at \(point): \(selection)")
        }

        // The 8-unit camera covers 800 logical points. +Y points up.
        let before = NSPoint(x: 262.5, y: 250 - sign * 37.5)
        let after = NSPoint(x: before.x + 200, y: before.y - 50)
        try click(before, host.id)
        try click(NSPoint(x: 180, y: 250 - sign * 120), nil) // Inside the bounds, outside the triangle.
        try click(after, nil)
        try click(before, host.id)
        let original = editor.committedSnapshot.semanticHash()
        for cancel in [true, false] {
            editor.setActiveGizmoTool(.translate)
            // The world XY handle is 35 points right and above the projected pivot (300, 250).
            try mouse(.leftMouseDown, NSPoint(x: 335, y: 215))
            try require(editor.activeGizmoDrag?.handle == .xyPlane, "\(label) missed XY handle")
            for step in 1...2 {
                try mouse(.leftMouseDragged, NSPoint(x: 335 + 100 * step, y: 215 - 25 * step))
                let expected = base.translation + SIMD3(Double(step), Double(step) / 4, 0)
                let live = editor.snapshot.objects[host.id]?.transform.translation
                try require(live.map { simd_distance($0, expected) < 1e-6 } == true &&
                            editor.committedSnapshot.semanticHash() == original && editor.history.undoCount == 0,
                            "\(label) wrong preview at step \(step): \(String(describing: live))")
            }
            if cancel {
                guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                    isARepeat: false, keyCode: 53) else { throw PolyCoreError.invalidOperation("Missing key event") }
                view.keyDown(with: escape)
            }
            try mouse(.leftMouseUp, NSPoint(x: 535, y: 165))
            try require(!editor.hasActivePreview && editor.history.undoCount == (cancel ? 0 : 1), "\(label) wrong history")
            if cancel {
                try require(editor.snapshot.semanticHash() == original, "\(label) Escape left an edit")
                try click(after, nil)
                try click(before, host.id)
            }
        }
        let moved = editor.committedSnapshot
        try require(moved.objects[host.id].map { simd_distance($0.transform.translation, [1,1,0]) < 1e-6 } == true &&
                    moved.objects[source.id] == source && moved.objects[rear.id] == rear, "\(label) wrong object moved")
        try click(before, rear.id)
        try click(after, host.id)
        editor.performUndo()
        try require(editor.committedSnapshot.semanticHash() == original, "\(label) undo changed scene")
        try click(after, nil)
        try click(before, host.id)
        editor.performRedo()
        try require(editor.committedSnapshot.semanticHash() == moved.semanticHash(), "\(label) redo changed scene")
        try click(before, rear.id)
        try click(after, host.id)
        print("PASS \(label)")
    }
}
