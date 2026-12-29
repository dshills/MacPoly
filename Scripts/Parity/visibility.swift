import AppKit
import MacPoly
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage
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
        try require(CommandLine.arguments.count == 2, "Missing Hypercar Studio Reveal package")
        let package = URL(fileURLWithPath: CommandLine.arguments[1])
        let hypercar = try PackageReader().read(at: package).snapshot
        for scale in [1, 2] {
            try await checkWheel(hypercar, scale: scale)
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

        let camera = EditorCameraState(yaw: 0, pitch: 0, distance: 8, isOrthographic: true, orthoWidth: 8)
        let pointer = try await Pointer(scene: scene, camera: camera, scale: scale, label: label)
        let editor = pointer.editor
        defer { editor.closeEvaluation() }
        let mouse = pointer.mouse
        guard let packet = editor.currentPacket else { throw PolyCoreError.invalidOperation("Missing packet") }
        let copies = packet.instanceBatches.filter { $0.prototype.objectID == host.id }.flatMap(\.placements)
        try require(copies.count == (realize ? 0 : 1), "Unexpected copy count")
        let stableID = copies.first?.stableID

        func click(_ point: NSPoint, _ expected: ObjectID?) throws {
            try pointer.click(point, expected, placement: expected == host.id ? stableID : nil)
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
            if cancel { try pointer.escape() }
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

    @MainActor
    final class Pointer {
        let label: String
        let scale: Int
        let editor: DocumentEditorState
        let view: ViewportMTKView
        let window: NSWindow

        init(scene: DocumentSnapshot, camera: EditorCameraState, scale: Int, label: String) async throws {
            self.label = label
            self.scale = scale
            editor = DocumentEditorState(initialSnapshot: scene)
            editor.editorCamera = camera
            editor.viewportAspectRatio = 4.0 / 3
            editor.snapSettings.enabled = false
            editor.transformSpace = .world
            editor.setSelectionDirectly(.init())
            view = ViewportMTKView(editorState: editor)
            window = NSWindow(contentRect: view.bounds, styleMask: .borderless, backing: .buffered, defer: false)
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
        }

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

        func escape() throws {
            guard let escape = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0,
                windowNumber: window.windowNumber, context: nil, characters: "\u{1b}", charactersIgnoringModifiers: "\u{1b}",
                isARepeat: false, keyCode: 53) else { throw PolyCoreError.invalidOperation("Missing key event") }
            view.keyDown(with: escape)
        }

        func click(_ point: NSPoint, _ expected: ObjectID?, placement: UInt64? = nil) throws {
            editor.setActiveGizmoTool(.select)
            try mouse(.leftMouseDown, point)
            try mouse(.leftMouseUp, point)
            let selection = editor.selection
            try require(selection.activeObjectID == expected &&
                        selection.selectedObjectIDs == (expected.map { [$0] } ?? []) &&
                        selection.activePlacementID == placement,
                        "\(label) wrong selection at \(point): \(selection)")
        }
    }

    /// Cast four explicit perspective rays against the saved positions. This
    /// fixture has static, unparented mesh objects. No evaluated geometry, ID
    /// buffer, editor camera matrices or renderer intersection routines enter
    /// the expected answers. The sampled surfaces are triangles or convex quads.
    static func probeIDs(in scene: DocumentSnapshot, wheel: ObjectID, shift: SIMD3<Double>,
                         points: [NSPoint]) throws -> [ObjectID?] {
        let eye = SIMD3<Double>(2.85, 0.49, -1.32)
        let rays = points.map { SIMD3<Double>(-1, (300 - $0.y) / 600, (400 - $0.x) / 600) }
        var depths = Array(repeating: Double.infinity, count: rays.count)
        var ids = Array<ObjectID?>(repeating: nil, count: rays.count)
        for object in scene.objects.values where object.viewportVisible {
            guard case .mesh(let data) = object.kind else { continue }
            guard let mesh = scene.meshes[data.meshID], object.parentID == nil,
                  data.modifiers.isEmpty, data.geometryGraph == nil else {
                throw PolyCoreError.invalidOperation("Expected a static mesh for \(object.name)")
            }
            let transform = object.transform, q = transform.rotation
            let rotation = simd_quatd(ix: q.x, iy: q.y, iz: q.z, r: q.w)
            let origin = transform.translation + (object.id == wheel ? shift : .zero) - eye
            let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { vertex in
                let p = vertex.position
                let local = SIMD3<Double>(p.x, p.y, p.z) * transform.scale
                return (vertex.id, origin + rotation.act(local))
            })
            let corners = try mesh.corners.map { corner in
                guard let p = positions[corner.vertexID] else { throw PolyCoreError.invalidOperation("Missing corner") }
                return p
            }
            for face in mesh.faces where face.cornerCount >= 3 {
                let start = Int(face.cornerStart)
                let a = corners[start]
                for j in (start + 1)..<(start + Int(face.cornerCount) - 1) {
                    let ab = corners[j] - a, ac = corners[j + 1] - a
                    let offset = simd_cross(-a, ab)
                    for i in rays.indices {
                        let h = simd_cross(rays[i], ac)
                        let det = simd_dot(ab, h)
                        guard abs(det) > 1e-12 else { continue }
                        let u = simd_dot(-a, h) / det, v = simd_dot(rays[i], offset) / det
                        guard u >= 0, v >= 0, u + v <= 1 else { continue }
                        let depth = simd_dot(ac, offset) / det
                        if depth >= 0.05 && depth < depths[i] {
                            depths[i] = depth
                            ids[i] = object.id
                        }
                    }
                }
            }
        }
        return ids
    }

    static func checkWheel(_ scene: DocumentSnapshot, scale: Int) async throws {
        let label = "scale=\(scale) HypercarStudioReveal perspective"
        func object(_ name: String) throws -> SceneObject {
            guard let found = scene.objects.values.first(where: { $0.name == name }) else {
                throw PolyCoreError.invalidOperation("Missing \(name)")
            }
            return found
        }
        let wheel = try object("Wheel_RL"), brake = try object("Brake_RL")
        let body = try object("ApexV12Hypercar"), wall = try object("StudioWall")
        let pivot = SIMD3<Double>(0.85, 0.49, -1.32)
        try require(wheel.transform.translation == pivot, "Rear wheel origin changed")
        // Eye at (2.85, 0.49, -1.32) looking down -X. The 27 mm lens gives a focal
        // distance of 800 * 27 / 36 = 600 logical points. At the pivot depth of
        // 2 m the screen axes are -Z and -Y, with 300 points per metre.
        let camera = EditorCameraState(target: pivot, yaw: .pi/2, pitch: 0, distance: 2, focalLengthMM: 27)
        let delta = SIMD3<Double>(0, 0.44, -0.74)
        let hub = NSPoint(x: 405, y: 296), destination = NSPoint(x: 622, y: 168)
        let tread = NSPoint(x: 744, y: 158), beyond = NSPoint(x: 760, y: 158)
        let points = [beyond, tread, destination, hub]
        let before = try probeIDs(in: scene, wheel: wheel.id, shift: .zero, points: points)
        let after = try probeIDs(in: scene, wheel: wheel.id, shift: delta, points: points)
        try require(before == [wall.id, wall.id, body.id, wheel.id] &&
                    after == [wall.id, wheel.id, wheel.id, brake.id], "Hypercar occlusion fixture changed")
        // Direct triangle depths along -X in metres, from the authored mesh
        // positions and rays (-1, (300-y)/600, (400-x)/600). This side view
        // makes the near sidewall extend beyond the projected pivot-plane radius.
        // Point            before                    after
        // hub              wheel 1.8683              brake 1.9406
        // destination      body  1.9641              wheel 1.9012
        // tread            wall  9.8003              wheel 1.8934
        // beyond           wall  9.6197              wall  9.6197
        let pointer = try await Pointer(scene: scene, camera: camera, scale: scale, label: label)
        let editor = pointer.editor
        defer { editor.closeEvaluation() }
        let original = editor.committedSnapshot
        func verifyPicks(moved: Bool) throws {
            for (point, id) in zip(points, moved ? after : before) {
                try pointer.click(point, id)
            }
        }
        func drag(fraction: Double, cancel: Bool, redoCount: Int) throws {
            let selected = editor.selection
            let baseline = editor.committedSnapshot
            let hash = baseline.semanticHash()
            let wasDirty = editor.isDirty
            try require(selected.activeObjectID == wheel.id && editor.history.undoCount == 0 &&
                        editor.history.redoCount == redoCount, "\(label) wrong drag starting state")
            editor.setActiveGizmoTool(.translate)
            let start = NSPoint(x: 365, y: 265)
            let end = NSPoint(x: start.x + 222 * fraction, y: start.y - 132 * fraction)
            try pointer.mouse(.leftMouseDown, start)
            try require(editor.activeGizmoDrag?.handle == .yzPlane, "\(label) missed YZ handle")
            try pointer.mouse(.leftMouseDragged, end)
            try require(editor.snapshot.objects[wheel.id].map {
                simd_distance($0.transform.translation, pivot + delta * fraction) < 1e-6
            } == true && editor.hasActivePreview && editor.committedSnapshot.semanticHash() == hash &&
                        editor.history.undoCount == 0 && editor.history.redoCount == redoCount,
                        "\(label) incorrect preview")
            func checkRollback(_ event: String) throws {
                try require(!editor.hasActivePreview && editor.selection == selected && editor.isDirty == wasDirty &&
                            editor.snapshot.semanticHash() == hash && editor.committedSnapshot.semanticHash() == hash &&
                            editor.committedSnapshot.revision == baseline.revision &&
                            editor.history.undoCount == 0 && editor.history.redoCount == redoCount,
                            "\(label) \(event) changed the scene, selection or history")
            }
            if cancel {
                try pointer.escape()
                try checkRollback("Escape")
            }
            try pointer.mouse(.leftMouseUp, end)
            if cancel {
                try checkRollback("mouse-up after Escape")
                try verifyPicks(moved: false)
            }
        }

        try verifyPicks(moved: false)
        try drag(fraction: 1, cancel: true, redoCount: 0)
        try drag(fraction: 1, cancel: false, redoCount: 0)
        let moved = editor.committedSnapshot
        guard let result = moved.objects[wheel.id] else { throw PolyCoreError.invalidOperation("Missing wheel") }
        var expected = original
        expected.objects[wheel.id]?.transform.translation = result.transform.translation
        try require(simd_distance(result.transform.translation, pivot + delta) < 1e-6 &&
                    moved.semanticHash() == expected.semanticHash() && editor.history.undoCount == 1 &&
                    editor.history.redoCount == 0 && !editor.hasActivePreview,
                    "\(label) incorrect wheel transform or extra edits")
        try verifyPicks(moved: true)
        editor.performUndo()
        try require(editor.committedSnapshot.semanticHash() == original.semanticHash(), "\(label) undo changed scene")
        try verifyPicks(moved: false)
        // Cancel a different edit with the full move still on the redo stack.
        try drag(fraction: 0.5, cancel: true, redoCount: 1)
        editor.performRedo()
        try require(editor.history.undoCount == 1 && editor.history.redoCount == 0 &&
                    editor.committedSnapshot.semanticHash() == moved.semanticHash(), "\(label) redo changed scene")
        try verifyPicks(moved: true)
        print("PASS \(label)")
    }
}
