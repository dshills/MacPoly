import AppKit
@testable import MacPoly
import PolyAutomation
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
                for frontFirst in [false, true] {
                    try await checkOverlap(scale: scale, reflected: reflected, frontFirst: frontFirst)
                }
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

    /// One host has both a regular mesh and retained copies. Their object ID
    /// is identical, so object-level checks alone cannot detect a wrong hit.
    static func checkOverlap(scale: Int, reflected: Bool, frontFirst: Bool) async throws {
        let label = "scale=\(scale) reflected=\(reflected) frontFirst=\(frontFirst) partial realization"
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let end = SIMD3<Double>(0.75, 0, frontFirst ? -2 : 2)
        let line = GeometryNode(name: "Line", kind: .curveLine, parameters: ["start": .vec3(-end), "end": .vec3(end)])
        let points = GeometryNode(name: "Places", kind: .curveToPoints, parameters: [
            "mode": .string("count"), "count": .int(3), "upright": .bool(false)])
        let box = GeometryNode(name: "Box", kind: .primitiveCube, parameters: ["size": .vec3([1.2, 2, 1])])
        let copies = GeometryNode(name: "Boxes", kind: .instanceOnPoints, parameters: ["alignNormal": .bool(false)])
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        var graph = GeometryNodeGraph(nodes: [line, points, box, copies, output], links: [
            NodeLink(fromNodeID: line.id, fromSocket: "Curve", toNodeID: points.id, toSocket: "Curve"),
            NodeLink(fromNodeID: points.id, fromSocket: "Points", toNodeID: copies.id, toSocket: "Points"),
            NodeLink(fromNodeID: box.id, fromSocket: "Geometry", toNodeID: copies.id, toSocket: "Instance"),
            NodeLink(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")
        ], formatVersion: 2)
        let sign = reflected ? -1.0 : 1.0
        let cube = MeshHandle.cube(size: .one)
        let folder = CollectionNode(name: "Folder", parentID: root)
        let group = CollectionNode(name: "Display", parentID: folder.id)
        let sibling = CollectionNode(name: "Other", parentID: root, viewportVisible: false)
        let host = SceneObject(name: "Boxes", collectionID: group.id, transform: Transform(scale: [sign * 1.5, 0.5, 1]),
                               kind: .mesh(.init(meshID: cube.meshID, geometryGraph: graph)))
        scene.meshes[cube.meshID] = cube
        scene.objects[host.id] = host
        scene.objectOrder = [host.id]
        scene.collections[root]?.childCollectionIDs = [folder.id, sibling.id]
        scene.collections[folder.id] = folder
        scene.collections[folder.id]?.childCollectionIDs = [group.id]
        scene.collections[group.id] = group
        scene.collections[group.id]?.objectIDs = [host.id]
        scene.collections[sibling.id] = sibling
        let camera = EditorCameraState(yaw: 0, pitch: 0, distance: 8, isOrthographic: true, orthoWidth: 8)
        // The selection belongs to Reader. Editing only Boxes can change
        // which row Reader realizes. Object Info brings mesh before copies.
        do {
            var linked = scene
            linked.objects[host.id]?.viewportVisible = false
            let read = GeometryNode(name: "Read Boxes", kind: .objectInfo, parameters: [
                "object": .string(host.id.uuidString), "space": .string("original"), "asInstance": .bool(true)])
            let sink = GeometryNode(name: "Output", kind: .groupOutput)
            var nested = GeometryNodeGraph(nodes: [read, sink], links: [
                NodeLink(fromNodeID: read.id, fromSocket: "Geometry", toNodeID: sink.id, toSocket: "Geometry")
            ], formatVersion: 2)
            try nested.insertRealization(start: 1, count: 1, depth: 2)
            let reader = SceneObject(name: "Reader", collectionID: root, transform: host.transform,
                                     kind: .mesh(.init(meshID: cube.meshID, geometryGraph: nested)))
            linked.objects[reader.id] = reader
            linked.objectOrder.append(reader.id)
            linked.collections[root]?.objectIDs = [reader.id]
            let pointer = try await Pointer(scene: linked, camera: camera, scale: scale, label: label)
            let editor = pointer.editor
            defer { editor.closeEvaluation() }
            let rows = editor.currentPacket?.instanceBatches.filter { $0.prototype.objectID == reader.id }
                .flatMap(\.placements) ?? []
            try require(rows.count == 2 && editor.currentPacket?.realizedSources[reader.id]?.count == 1,
                        "\(label) expected A and C shared with B realized")
            try pointer.click(NSPoint(x: 400 - sign * 150, y: 300), reader.id, placement: rows[0].stableID)
            let first = editor.selection
            var whole = first
            whole.activePlacementID = nil
            var changed = graph
            try changed.insertRealization(start: 2, count: 1)
            // C now precedes A and B. Reader still realizes row 1, now A.
            let result = try editor.executeCommand(.setGeometryGraph(objectID: host.id, graph: changed))
            try require(result.selection == whole, "\(label) stale referenced copy in response")
            editor.setSelectionDirectly(first)
            for redo in [false, true] {
                if redo { editor.performRedo() }
                try require(editor.currentPacket?.realizedSources[reader.id]?.map(\.stableID) == [rows[0].stableID],
                            "\(label) Reader did not realize A")
                try require(editor.selection == whole && editor.canMoveSelection && editor.history.undoCount == 1,
                            "\(label) stale referenced copy")
                editor.performUndo()
                try require(editor.selection == first && editor.committedSnapshot.semanticHash() == linked.semanticHash(),
                            "\(label) undo lost referenced copy")
            }
        }

        let pointer = try await Pointer(scene: scene, camera: camera, scale: scale, label: label)
        let editor = pointer.editor
        defer { editor.closeEvaluation() }
        func placements() throws -> [RenderPlacement] {
            guard let packet = editor.currentPacket, !packet.hasBlockingErrors else {
                throw PolyCoreError.invalidOperation("\(label) missing placement packet")
            }
            return packet.instanceBatches.filter { $0.prototype.objectID == host.id }.flatMap(\.placements)
        }

        // Pin the opaque stable IDs once by their authored positions. Never
        // use the live pick table to derive expected visibility after edits.
        let initial = try placements()
        let ids = initial.map(\.stableID)
        try require(ids.count == 3 && Set(ids).count == 3, "\(label) expected three distinct placements")
        for (placement, center) in zip(initial, [-end, .zero, end]) {
            let p = placement.localMatrix.columns.3
            try require(simd_distance(SIMD3<Double>(Double(p.x), Double(p.y), Double(p.z)), center) < 1e-6,
                        "\(label) wrong placement order")
        }

        // At 100 points per unit, box centers are 112.5 points apart
        // and each half-width is 90. Both ±55 samples hit two boxes.
        func picks(partial: Bool, moved: Bool = false) throws {
            let current = try placements().map(\.stableID)
            try require(current == (partial ? [ids[0], ids[2]] : ids), "\(label) changed placement IDs")
            let middle = partial ? nil : ids[1]
            let x = moved ? 500.0 : 400.0, y = moved ? 150.0 : 300.0
            func click(_ offset: Double, _ placement: UInt64?) throws {
                try pointer.click(NSPoint(x: x + sign * offset, y: y), host.id, placement: placement)
            }
            try pointer.click(NSPoint(x: x + sign * 215, y: y), nil)
            try click(-150, ids[0])
            try click(-55, frontFirst ? ids[0] : middle)
            try click(55, frontFirst ? middle : ids[2])
            try click(150, ids[2])
            try click(0, middle)
        }
        let original = editor.snapshot.semanticHash()
        let wasDirty = editor.isDirty
        try picks(partial: false)
        let selected = editor.selection
        var meshSelection = selected
        meshSelection.activePlacementID = nil
        let query = "print(bpy.context.active_object.name)"
        try require(!editor.canMoveSelection && (try? PythonConsole.prepare(query, snapshot: editor.snapshot,
                     selection: selected)) == nil, "\(label) expected copy restrictions")

        // Reducing the count keeps row 1 but moves it from the middle to
        // the last position. Selection follows the row, never the position.
        var shorter = graph
        shorter.nodes[1].parameters["count"] = .int(2)
        if reflected { shorter.nodes[1].parameters["mode"] = nil } // Count is the default.
        let reduce = DocumentCommand.setGeometryGraph(objectID: host.id, graph: shorter)
        editor.setGeometryGraph(shorter, for: host.id)
        let two = try placements()
        try require(two.map(\.stableID) == Array(ids.prefix(2)) && editor.selection == selected &&
                    two.map(\.isSelected) == [false, true], "\(label) dropped a surviving row")
        for (placement, center) in zip(two, [-end, end]) {
            let p = placement.localMatrix.columns.3
            try require(simd_distance(SIMD3<Double>(Double(p.x), Double(p.y), Double(p.z)), center) < 1e-6,
                        "\(label) wrong position after reducing count")
        }
        editor.performUndo()
        try pointer.click(NSPoint(x: 400 + sign * 150, y: 300), host.id, placement: ids[2])
        let last = editor.selection

        var single = shorter
        single.nodes[1].parameters["count"] = .int(1)
        editor.setGeometryGraph(single, for: host.id)
        try require(try placements().map(\.stableID) == [ids[0]] && editor.selection == meshSelection,
                    "\(label) stale copy after reducing to one")
        editor.performUndo()
        try require(editor.selection == last, "\(label) lost selection after single-copy undo")

        // Local scale followed by a quarter turn swaps the projected half-extents.
        // With the host scale, each box now covers ±75 by ±15 points about y=275.
        let scaleCopies = GeometryNode(name: "Shrink", kind: .scaleInstances, parameters: ["scale": .vec3([0.5, 0.5, 1])])
        let turn = GeometryNode(name: "Turn", kind: .rotateInstances, parameters: ["rotation": .vec3([0, 0, 90])])
        let lift = GeometryNode(name: "Lift", kind: .translateInstances, parameters: [
            "translation": .vec3([0, 0.5, 0]), "local": .bool(false)])
        var transformed = graph
        transformed.nodes += [scaleCopies, turn, lift]
        transformed.links.removeAll { $0.toNodeID == output.id }
        let chain = [copies, scaleCopies, turn, lift, output]
        transformed.links += zip(chain, chain.dropFirst()).map {
            NodeLink(fromNodeID: $0.id, fromSocket: "Geometry", toNodeID: $1.id, toSocket: "Geometry")
        }
        editor.setGeometryGraph(transformed, for: host.id)
        let endpoint = NSPoint(x: 400 + sign * 112.5, y: 275)
        try require(try placements().map(\.stableID) == ids && editor.selection == last, "\(label) transform lost a row")
        try pointer.click(NSPoint(x: endpoint.x + sign * 76, y: 275), nil)
        try pointer.click(NSPoint(x: endpoint.x, y: 291), nil)
        try pointer.click(NSPoint(x: endpoint.x + sign * 74, y: 289), host.id, placement: ids[2])
        let beforeReduction = editor.committedSnapshot.semanticHash()
        transformed.nodes[1].parameters["count"] = .int(2)
        editor.changeGeometryGraph(transformed, for: host.id, moving: true)
        try require(try placements().count == 2 && editor.selection == last && editor.hasActivePreview,
                    "\(label) transform preview lost the selection")
        // A rejected final graph must discard the two-row preview.
        var invalid = transformed
        invalid.links.append(invalid.links[0])
        editor.changeGeometryGraph(invalid, for: host.id, moving: false)
        try require(try placements().map(\.stableID) == ids && editor.selection == last && !editor.hasActivePreview &&
                    editor.committedSnapshot.semanticHash() == beforeReduction && editor.history.undoCount == 1 &&
                    editor.history.redoCount == 0, "\(label) rejected graph changed selection or history")
        editor.changeGeometryGraph(transformed, for: host.id, moving: true)
        editor.changeGeometryGraph(transformed, for: host.id, moving: false)
        for redo in [false, true] {
            if redo { editor.performRedo() }
            let rows = try placements()
            try require(rows.map(\.stableID) == Array(ids.prefix(2)) && rows.allSatisfy(\.isSelected) &&
                        editor.selection == meshSelection && editor.history.currentSelection == meshSelection &&
                        editor.canMoveSelection && editor.history.undoCount == 2,
                        "\(label) stale transformed copy, redo=\(redo)")
            for (row, center) in zip(rows, [-end, end]) {
                let p = row.localMatrix.columns.3
                try require(simd_distance(SIMD3<Double>(Double(p.x), Double(p.y), Double(p.z)),
                                          center + [0, 0.5, 0]) < 1e-6, "\(label) wrong transformed center")
            }
            try pointer.click(endpoint, host.id, placement: ids[1])
            editor.performUndo()
            try require(try placements().map(\.stableID) == ids && editor.selection == last &&
                        editor.committedSnapshot.semanticHash() == beforeReduction && editor.history.undoCount == 1,
                        "\(label) undo lost the transformed row")
        }
        editor.performUndo()

        // On reflected hosts also check the spline source through an intermediate node.
        func routedCurve(_ source: GeometryNodeGraph) -> GeometryNodeGraph {
            guard reflected else { return source }
            var result = source
            let resample = GeometryNode(name: "Resample", kind: .resampleCurve, parameters: ["count": .int(4)])
            result.nodes.append(resample)
            result.links.removeAll { $0.toNodeID == points.id }
            result.links += [
                NodeLink(fromNodeID: line.id, fromSocket: "Curve", toNodeID: resample.id, toSocket: "Curve"),
                NodeLink(fromNodeID: resample.id, fromSocket: "Curve", toNodeID: points.id, toSocket: "Curve")
            ]
            return result
        }

        // Muting an instance transform bypasses it, while Transform moves
        // the entire geometry. Both pass every placement ID through.
        var bypass = lift
        bypass.muted = true
        let moveAll = GeometryNode(name: "Move All", kind: .transform, parameters: ["translation": .vec3([0, 0.5, 0])])
        for operation in [bypass, moveAll] {
            var routed = routedCurve(graph)
            routed.nodes.append(operation)
            routed.links.removeAll { $0.toNodeID == output.id }
            routed.links += [
                NodeLink(fromNodeID: copies.id, fromSocket: "Geometry", toNodeID: operation.id, toSocket: "Geometry"),
                NodeLink(fromNodeID: operation.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry")
            ]
            editor.setGeometryGraph(routed, for: host.id)
            let prior = editor.committedSnapshot.semanticHash()
            let target = NSPoint(x: endpoint.x, y: operation.muted ? 300 : 275)
            try pointer.click(target, host.id, placement: ids[2])
            routed.nodes[1].parameters["count"] = .int(2)
            editor.setGeometryGraph(routed, for: host.id)
            for redo in [false, true] {
                if redo { editor.performRedo() }
                let rows = try placements()
                let y: Float = operation.muted ? 0 : 0.5
                try require(rows.map(\.stableID) == Array(ids.prefix(2)) && rows.allSatisfy { $0.localMatrix.columns.3.y == y },
                            "\(label) wrong rows through \(operation.name)")
                try require(editor.selection == meshSelection && editor.canMoveSelection && editor.history.undoCount == 2,
                            "\(label) stale copy through \(operation.name)")
                try pointer.click(target, host.id, placement: ids[1])
                editor.performUndo()
                try require(editor.selection == last && editor.committedSnapshot.semanticHash() == prior,
                            "\(label) undo lost selection through \(operation.name)")
            }
            editor.performUndo()
        }

        // Storing values and scaling copies never filters a row. Reverse
        // graph storage order and cancel two translations to isolate IDs.
        for kind in [GeometryNodeKind.instanceOnPoints, .storeOnPoints, .storeValue] {
            var decorated = graph
            let lower = GeometryNode(name: "Lower", kind: .translateInstances, parameters: [
                "translation": .vec3([0, -0.5, 0]), "local": .bool(false)])
            func insert(_ node: GeometryNode, before target: NodeID, socket: String) throws {
                guard let i = decorated.links.firstIndex(where: { $0.toNodeID == target && $0.toSocket == socket }) else {
                    throw PolyCoreError.invalidOperation("Missing input for \(node.name)")
                }
                decorated.nodes.append(node)
                decorated.links[i].toNodeID = node.id
                decorated.links.append(NodeLink(fromNodeID: node.id, fromSocket: socket, toNodeID: target, toSocket: socket))
            }
            if kind == .instanceOnPoints {
                decorated.nodes[3].fields = .init(nodes: [.init("half", .constant, value: .float(0.5))],
                                                  outputs: ["scale": "half"])
            } else if kind == .storeOnPoints {
                try insert(GeometryNode(name: "On Points", kind: kind), before: copies.id, socket: "Points")
            } else {
                try insert(GeometryNode(name: "On Copies", kind: kind, parameters: ["on": .string("instance")]),
                           before: output.id, socket: "Geometry")
            }
            try insert(lift, before: output.id, socket: "Geometry")
            try insert(lower, before: output.id, socket: "Geometry")
            decorated.nodes.reverse()
            decorated.links.reverse()
            editor.setGeometryGraph(decorated, for: host.id)
            let before = editor.committedSnapshot.semanticHash()
            try require(try placements().map(\.stableID) == ids && editor.selection == last && editor.history.undoCount == 1,
                        "\(label) reordered \(kind) changed selection")
            let target = NSPoint(x: endpoint.x, y: 300)
            try pointer.click(target, host.id, placement: ids[2])
            // The same two IDs can also be the visible subset of three rows.
            var filtered = decorated
            guard let index = filtered.nodes.firstIndex(where: { $0.id == copies.id }) else {
                throw PolyCoreError.invalidOperation("Missing emitter")
            }
            filtered.nodes[index].fields = .init(nodes: [
                .init("row", .index), .init("limit", .constant, value: .int(2)),
                .init("keep", .lessThan, inputs: ["a": "row", "b": "limit"]),
                .init("half", .constant, value: .float(0.5))
            ], outputs: ["selection": "keep", "scale": "half"])
            editor.setGeometryGraph(filtered, for: host.id)
            try require(try placements().map(\.stableID) == Array(ids.prefix(2)) && editor.selection == last,
                        "\(label) filtered \(kind) lost a selected row")
            editor.performUndo()
            let fewer = decorated.setting(.int(2), for: .init(points.id, key: "count"))
            editor.changeGeometryGraph(fewer, for: host.id, moving: true)
            var duplicate = fewer
            duplicate.links.append(duplicate.links[0])
            editor.changeGeometryGraph(duplicate, for: host.id, moving: false)
            try require(!editor.hasActivePreview && editor.selection == last && editor.history.undoCount == 1 &&
                        editor.history.redoCount == 1 && editor.committedSnapshot.semanticHash() == before,
                        "\(label) rejected \(kind) edit changed selection or history")
            editor.setGeometryGraph(fewer, for: host.id)
            for redo in [false, true] {
                if redo { editor.performRedo() }
                let rows = try placements()
                let scale: Float = kind == .instanceOnPoints ? 0.5 : 1
                try require(rows.map(\.stableID) == Array(ids.prefix(2)) && rows.allSatisfy {
                    $0.localMatrix.columns.3.y == 0 && $0.localMatrix.columns.0.x == scale
                }, "\(label) incorrect rows through \(kind)")
                try require(editor.selection == meshSelection && editor.canMoveSelection && editor.history.undoCount == 2,
                            "\(label) stale copy after \(kind)")
                try pointer.click(target, host.id, placement: ids[1])
                editor.performUndo()
                try require(editor.selection == last && editor.committedSnapshot.semanticHash() == before,
                            "\(label) undo lost row through \(kind)")
            }
            editor.performUndo()
        }

        // Count is per spline. All twelve edges on a cube meet at degree-three
        // corners, giving twelve splines. One selected edge gives just one.
        var edges = routedCurve(shorter)
        let cage = GeometryNode(name: "Cage", kind: .primitiveCube)
        edges.nodes[0] = GeometryNode(id: line.id, name: "Edges", kind: .meshEdgesToCurve, fields: .init(
            sockets: [.init(id: "limit", name: "Edge Limit", value: .int(12))], nodes: [
                .init("row", .index), .init("limit", .input, key: "limit"),
                .init("keep", .lessThan, inputs: ["a": "row", "b": "limit"])
            ], outputs: ["selection": "keep"]))
        edges.nodes.append(cage)
        edges.links.append(NodeLink(fromNodeID: cage.id, fromSocket: "Geometry", toNodeID: line.id, toSocket: "Geometry"))
        try edges.expose(.init(line.id, .field, key: "limit"), name: "Edge Limit")
        let edgeClip = AnimationClip(name: "Edges", endFrame: 10)
        let edgePath = AnimatedPath(host.id.rawValue, .geometryInput, element: edges.id.rawValue, key: "limit")
        _ = try editor.executeCommand(.batch(commands: [
            .setGeometryGraph(objectID: host.id, graph: edges), .createClip(clip: edgeClip),
            .setPropertyAnimation(.init(curves: [.init(clipID: edgeClip.id, target: edgePath, keys: [
                .init(tick: edgeClip.tick(atFrame: 0), value: .scalar(12)),
                .init(tick: edgeClip.tick(atFrame: 1), value: .scalar(1))
            ])]))
        ], label: "Animate edge selection"))
        let edgeIDs = try placements().map(\.stableID)
        try require(edgeIDs.count == 24 && Set(edgeIDs).count == 24, "\(label) expected 24 edge placements")
        editor.updateSelection { $0.activePlacementID = edgeIDs[23] }
        let edgeSelection = editor.selection
        try require(try placements().filter(\.isSelected).map(\.stableID) == [edgeIDs[23]], "\(label) wrong edge row")
        editor.currentFrame = 1
        try require(try placements().map(\.stableID) == Array(edgeIDs.prefix(2)) &&
                    editor.selection == edgeSelection, "\(label) wrong one-edge frame")
        let priorEdges = editor.committedSnapshot.semanticHash()
        edges.nodes[2].parameters["size"] = .float(1)
        editor.changeGeometryGraph(edges, for: host.id, moving: true)
        var refused = edges
        refused.links.append(refused.links[0])
        editor.changeGeometryGraph(refused, for: host.id, moving: false)
        try require(editor.selection == edgeSelection && !editor.hasActivePreview && editor.history.undoCount == 1 &&
                    editor.committedSnapshot.semanticHash() == priorEdges, "\(label) refused edge edit changed selection")
        editor.setGeometryGraph(edges, for: host.id)
        for redo in [false, true] {
            if redo { editor.performRedo() }
            try require(try placements().count == 2 && editor.history.undoCount == 2, "\(label) prototype edit failed")
            try require(editor.selection == edgeSelection && editor.history.currentSelection == edgeSelection,
                        "\(label) dropped a temporarily absent spline")
            editor.currentFrame = 0
            try require(try placements().filter(\.isSelected).map(\.stableID) == [edgeIDs[23]], "\(label) spline did not return")
            editor.currentFrame = 1
            editor.performUndo()
            try require(editor.selection == edgeSelection && editor.history.undoCount == 1 &&
                        editor.committedSnapshot.semanticHash() == priorEdges, "\(label) spline undo failed")
        }
        editor.currentFrame = 0
        editor.performUndo()
        try require(editor.selection == last && editor.snapshot.semanticHash() == original, "\(label) edge setup undo failed")

        func checkRemoval(_ event: String, previous: String, cleared: Bool = false, steps: Int = 2) throws {
            for redo in [false, true] {
                if redo { editor.performRedo() }
                let visible = try placements()
                try require(visible.map(\.stableID) == (cleared ? [] : Array(ids.prefix(2))) && visible.allSatisfy(\.isSelected) &&
                            editor.selection == meshSelection && editor.history.currentSelection == meshSelection &&
                            editor.canMoveSelection && editor.history.undoCount == steps, "\(label) stale copy after \(event)")
                editor.performUndo()
                try require(editor.selection == last && editor.committedSnapshot.semanticHash() == previous,
                            "\(label) undo lost selection after \(event)")
            }
        }
        let collection = frontFirst ? group.id : root
        func visibility(_ visible: Bool, viaCollection: Bool) -> DocumentCommand {
            viaCollection ? .setCollectionFlags(collectionID: collection, viewportVisible: visible)
                          : .setVisibility(objectIDs: [host.id], viewportVisible: visible)
        }

        // A client may restore a spreadsheet selection after a command.
        // Renames, render toggles, sibling reveals and moves between
        // visible collections cannot remove it.
        editor.setGeometryGraph(shorter, for: host.id)
        for command in [DocumentCommand.renameCollection(collectionID: group.id, name: "Renamed"),
                        .setCollectionFlags(collectionID: collection, renderVisible: false),
                        .setCollectionFlags(collectionID: sibling.id, viewportVisible: true),
                        .setRenderIncluded(objectIDs: [host.id], renderVisible: false),
                        .moveObjectToCollection(objectIDs: [host.id], targetCollectionID: root),
                        .reparentCollection(collectionID: group.id, parentID: root)] {
            _ = try editor.executeCommand(command)
            editor.setSelectionDirectly(last)
            try require(editor.selection == last, "\(label) unrelated edit cleared a restored selection: \(command.undoLabel)")
            editor.performUndo()
        }
        // Leaving local view reveals ancestors of Display, but Boxes
        // has been visible the whole time.
        let shownLayout = scene.editableSceneLayout()
        var local = shownLayout
        local.updateScene { $0.updateLayer { $0.isolatedCollectionID = group.id } }
        _ = try editor.executeCommand(.setSceneLayout(local))
        _ = try editor.executeCommand(.setSceneLayout(shownLayout))
        editor.setSelectionDirectly(last)
        try require(editor.selection == last, "\(label) leaving local view cleared an unrelated row")
        for _ in 0..<3 { editor.performUndo() }

        // Explicit layouts intentionally prune hidden selections on a
        // collection change. A reveal must not reconstruct that selection.
        _ = try editor.executeCommand(.setSceneLayout(scene.editableSceneLayout()))
        _ = try editor.executeCommand(visibility(false, viaCollection: true))
        try require(editor.selection.activeObjectID == nil, "\(label) layout kept a hidden selection")
        _ = try editor.executeCommand(visibility(true, viaCollection: true))
        try require(editor.selection.activeObjectID == nil, "\(label) layout restored a pruned selection")
        for _ in 0..<3 { editor.performUndo() }
        try require(editor.selection == last && editor.committedSnapshot.semanticHash() == original,
                    "\(label) layout undo did not restore the original row")

        for reduced in [shorter, transformed] {
            // The same visible rows can result from a filter. Preserve the
            // selection when row 2 is filtered, or the entire host is hidden.
            var filtered = reduced
            filtered.nodes[1].parameters["count"] = .int(3)
            filtered.nodes[3].fields = .init(nodes: [
                .init("row", .index), .init("limit", .constant, value: .int(2)),
                .init("keep", .lessThan, inputs: ["a": "row", "b": "limit"])
            ], outputs: ["selection": "keep"])
            editor.setGeometryGraph(filtered, for: host.id)
            try require(try placements().map(\.stableID) == Array(ids.prefix(2)) && editor.selection == last,
                        "\(label) filter lost a selected copy")
            _ = try editor.executeCommand(.setVisibility(objectIDs: [host.id], viewportVisible: false))
            _ = try editor.executeCommand(.setVisibility(objectIDs: [host.id], viewportVisible: true))
            try require(editor.selection == last, "\(label) revealing a filtered host lost selection")
            editor.performUndo()
            editor.performUndo()
            // Same visible IDs, but reducing Count now deletes the filtered row.
            let filteredBefore = editor.committedSnapshot.semanticHash()
            let fewer = filtered.setting(.int(2), for: .init(points.id, key: "count"))
            editor.changeGeometryGraph(fewer, for: host.id, moving: true)
            var invalid = fewer
            invalid.links.append(invalid.links[0])
            editor.changeGeometryGraph(invalid, for: host.id, moving: false)
            try require(!editor.hasActivePreview && editor.selection == last && editor.history.undoCount == 1 &&
                        editor.committedSnapshot.semanticHash() == filteredBefore, "\(label) rejected filter edit")
            editor.setGeometryGraph(fewer, for: host.id)
            try checkRemoval("filtered reduction", previous: filteredBefore)
            editor.performUndo()

            // A client can restore the spreadsheet row while the layer
            // still hides its host. The next layout edit reveals it.
            var hiddenLayout = shownLayout
            hiddenLayout.updateScene { scene in
                scene.updateLayer { layer in
                    if frontFirst { layer.collections[folder.id] = .init(viewportVisible: false) }
                    else { layer.isolatedCollectionID = sibling.id }
                }
            }
            for edited in [reduced, nil, filtered] {
                _ = try editor.executeCommand(.setSceneLayout(hiddenLayout))
                try require(editor.selection.activeObjectID == nil, "\(label) layer kept a hidden selection")
                editor.setSelectionDirectly(last)
                _ = try editor.executeCommand(.setGeometryGraph(objectID: host.id, graph: edited))
                try require(!editor.snapshot.effectiveViewportVisible(objectID: host.id) && editor.selection == last,
                            "\(label) lost a restored row while hidden")
                let hidden = editor.committedSnapshot.semanticHash()
                let shown = try editor.executeCommand(.setSceneLayout(shownLayout))
                try require(shown.selection == (edited == filtered ? last : meshSelection), "\(label) stale layer response")
                if edited == filtered {
                    try require(try placements().map(\.stableID) == Array(ids.prefix(2)) && editor.selection == last,
                                "\(label) layer lost a filtered row")
                    editor.performUndo()
                } else {
                    try checkRemoval("layer reveal", previous: hidden, cleared: edited == nil, steps: 3)
                }
                editor.performUndo()
                editor.performUndo()
                try require(try placements().filter(\.isSelected).map(\.stableID) == [ids[2]] && editor.selection == last &&
                            editor.committedSnapshot.semanticHash() == original,
                            "\(label) layer undo lost the original pick")
            }

            for viaCollection in [false, true] {
                for clear in [false, true] {
                    _ = try editor.executeCommand(.batch(commands: [
                        visibility(false, viaCollection: viaCollection),
                        .setGeometryGraph(objectID: host.id, graph: clear ? nil : reduced)
                    ], label: "Hide and edit"))
                    try require(!editor.snapshot.effectiveViewportVisible(objectID: host.id) && editor.selection == last,
                                "\(label) hidden host lost selection")
                    let hiddenBefore = editor.committedSnapshot.semanticHash()
                    let shown = try editor.executeCommand(visibility(true, viaCollection: viaCollection))
                    try require(shown.selection == meshSelection, "\(label) stale show response, collection=\(viaCollection)")
                    try checkRemoval("reveal, collection=\(viaCollection)", previous: hiddenBefore, cleared: clear)
                    editor.performUndo()
                }
            }

            // Moving the host, its collection or an ancestor out of a hidden
            // branch can reveal it without changing a single eye button.
            let branch = frontFirst ? group.id : folder.id
            for moveBranch in [false, true] {
                for edited in [reduced, nil, filtered] {
                    _ = try editor.executeCommand(.batch(commands: [
                        .reparentCollection(collectionID: branch, parentID: sibling.id),
                        .setGeometryGraph(objectID: host.id, graph: edited)
                    ], label: "Move under hidden collection and edit"))
                    try require(!editor.snapshot.effectiveViewportVisible(objectID: host.id) && editor.selection == last,
                                "\(label) hidden move lost selection")
                    let hidden = editor.committedSnapshot.semanticHash()
                    if moveBranch {
                        _ = try editor.executeCommand(.reparentCollection(collectionID: branch, parentID: root))
                    } else {
                        editor.beginCollectionMove()
                        guard let move = editor.collectionMove else { throw PolyCoreError.invalidOperation("Missing move") }
                        try require(try editor.applyCollectionMove(move, destination: root, newName: nil), "\(label) move failed")
                        editor.collectionMove = nil
                    }
                    let event = moveBranch ? "collection move" : "object move"
                    try require(editor.snapshot.effectiveViewportVisible(objectID: host.id), "\(label) \(event) failed to reveal")
                    if edited == filtered {
                        try require(try placements().map(\.stableID) == Array(ids.prefix(2)) && editor.selection == last,
                                    "\(label) \(event) lost a filtered row")
                        editor.performUndo()
                    } else {
                        try checkRemoval(event, previous: hidden, cleared: edited == nil)
                    }
                    editor.performUndo()
                    try require(try placements().filter(\.isSelected).map(\.stableID) == [ids[2]] &&
                                editor.committedSnapshot.semanticHash() == original, "\(label) \(event) lost the original pick")
                }
            }

            // An exposed count may match the stored node setting on just one
            // frame. Editing the prototype there must preserve the missing row.
            var keyed = reduced
            try keyed.expose(.init(points.id, key: "count"), name: "Count")
            let clip = AnimationClip(name: "Copies", endFrame: 10)
            let path = AnimatedPath(host.id.rawValue, .geometryInput, element: keyed.id.rawValue, key: "count")
            _ = try editor.executeCommand(.batch(commands: [
                .setGeometryGraph(objectID: host.id, graph: keyed), .createClip(clip: clip),
                .setPropertyAnimation(.init(curves: [.init(clipID: clip.id, target: path, keys: [
                    .init(tick: clip.tick(atFrame: 0), value: .scalar(3)),
                    .init(tick: clip.tick(atFrame: 1), value: .scalar(2))
                ])]))
            ], label: "Animate count"))
            try require(try placements().map(\.stableID) == ids && editor.selection == last, "\(label) keyed setup")
            editor.currentFrame = 1
            keyed.nodes[2].parameters["size"] = .vec3([1, 1, 1])
            editor.setGeometryGraph(keyed, for: host.id)
            try require(try placements().map(\.stableID) == Array(ids.prefix(2)) && editor.selection == last &&
                        editor.history.undoCount == 2, "\(label) lost a temporarily absent keyed row")
            _ = try editor.executeCommand(visibility(false, viaCollection: true))
            _ = try editor.executeCommand(visibility(true, viaCollection: true))
            try require(editor.selection == last, "\(label) revealing a collection lost a keyed row")
            editor.performUndo()
            editor.performUndo()
            editor.currentFrame = 0
            try require(try placements().filter(\.isSelected).map(\.stableID) == [ids[2]], "\(label) keyed row did not return")
            editor.performUndo()
            editor.performUndo()
        }

        for clear in [false, true] {
            let command: DocumentCommand = clear ? .setGeometryGraph(objectID: host.id, graph: nil) : reduce
            if frontFirst {
                let result = try editor.executeCommand(command, author: "Probe")
                try require(result.selection == meshSelection, "\(label) stale command response, clear=\(clear)")
                editor.setSelectionDirectly(last)
            } else if clear {
                editor.setGeometryGraph(nil, for: host.id)
            } else {
                editor.changeGeometryGraph(shorter, for: host.id, moving: true)
                try require(try placements().count == 2 && editor.hasActivePreview && editor.selection == last,
                            "\(label) preview lost a selected copy")
                editor.changeGeometryGraph(shorter, for: host.id, moving: false)
            }
            for redo in [false, true] {
                if redo { editor.performRedo() }
                let remaining = try placements()
                try require(remaining.map(\.stableID) == (clear ? [] : Array(ids.prefix(2))) &&
                            remaining.allSatisfy(\.isSelected) && editor.selection == meshSelection &&
                            editor.history.currentSelection == meshSelection && editor.canMoveSelection &&
                            editor.history.undoCount == 1, "\(label) stale removed copy, clear=\(clear) redo=\(redo)")
                let console = try PythonConsole.prepare(query, snapshot: editor.snapshot, selection: editor.selection)
                try require(console.output == "Boxes\n" && console.edits.isEmpty, "\(label) stale console selection")
                editor.performUndo()
                try require(try placements().map(\.stableID) == ids && editor.selection == last &&
                            editor.snapshot.semanticHash() == original && editor.isDirty == wasDirty &&
                            editor.history.undoCount == 0, "\(label) failed copy undo, clear=\(clear)")
            }
        }
        try pointer.click(NSPoint(x: 400, y: 300), host.id, placement: ids[1])
        try graph.insertRealization(start: 1, count: 1)
        let edit = DocumentCommand.setGeometryGraph(objectID: host.id, graph: graph)
        // During a preview, leaving the frame or cancelling must not discard
        // the placement that belongs to the committed graph.
        try editor.history.beginPreview(label: "Realize middle box").get()
        _ = try editor.history.updatePreview(command: edit).get()
        editor.reevaluateScene()
        editor.currentFrame = 1
        try require(editor.selection == selected && editor.history.currentSelection == selected &&
                    editor.currentPacket?.realizedSources[host.id]?.first?.stableID == ids[1],
                    "\(label) preview lost the selection or did not realize the middle box")
        editor.history.cancelPreview()
        editor.currentFrame = 0
        try require(editor.selection == selected && editor.snapshot.semanticHash() == original &&
                    editor.isDirty == wasDirty && editor.history.undoCount == 0,
                    "\(label) cancelling the graph preview left a change")

        // The last copy survives this edit even though it changes array index.
        try pointer.click(NSPoint(x: 400 + sign * 150, y: 300), host.id, placement: ids[2])
        let other = editor.selection
        editor.setGeometryGraph(graph, for: host.id)
        try require(editor.selection == other && editor.history.undoCount == 1, "\(label) lost a surviving copy")
        editor.performUndo()
        try pointer.click(NSPoint(x: 400, y: 300), host.id, placement: ids[1])
        if frontFirst {
            let result = try editor.executeCommand(edit, author: "Probe")
            try require(result.selection == meshSelection, "\(label) automated edit returned a stale placement")
            // Build Together restores the person's prior selection after an agent edit.
            editor.setSelectionDirectly(selected)
        } else {
            editor.setGeometryGraph(graph, for: host.id)
        }
        let partial = editor.committedSnapshot
        func checkMeshSelection() throws {
            try require(editor.selection == meshSelection && editor.history.currentSelection == meshSelection &&
                        editor.canMoveSelection && editor.history.undoCount == 1, "\(label) stale placement after realization")
            let remaining = try placements()
            try require(remaining.count == 2 && remaining.allSatisfy(\.isSelected) &&
                        editor.currentPacket?.realizedSources[host.id]?.map(\.stableID) == [ids[1]],
                        "\(label) stale selection overlay or wrong realized box")
            let console = try PythonConsole.prepare(query, snapshot: editor.snapshot, selection: editor.selection)
            try require(console.output == "Boxes\n" && console.edits.isEmpty, "\(label) incorrect console selection")
        }
        try checkMeshSelection()
        try picks(partial: true)

        // Escape a move with the middle mesh selected, then commit it.
        for cancel in [true, false] {
            editor.setActiveGizmoTool(.translate)
            try pointer.mouse(.leftMouseDown, NSPoint(x: 435, y: 265))
            try require(editor.activeGizmoDrag?.handle == .xyPlane, "\(label) missed XY handle")
            let target = NSPoint(x: 535, y: 115)
            try pointer.mouse(.leftMouseDragged, target)
            try require(editor.hasActivePreview && editor.snapshot.objects[host.id].map {
                simd_distance($0.transform.translation, [1, 1.5, 0]) < 1e-6
            } == true && editor.committedSnapshot.semanticHash() == partial.semanticHash(), "\(label) incorrect preview")
            if cancel { try pointer.escape() }
            try pointer.mouse(.leftMouseUp, target)
            try require(!editor.hasActivePreview && editor.history.undoCount == (cancel ? 1 : 2), "\(label) wrong history")
            if cancel {
                try require(editor.snapshot.semanticHash() == partial.semanticHash(), "\(label) Escape changed scene")
                try picks(partial: true)
            }
        }
        let moved = editor.committedSnapshot.semanticHash()
        try require(editor.committedSnapshot.objects[host.id].map {
            simd_distance($0.transform.translation, [1, 1.5, 0]) < 1e-6
        } == true, "\(label) wrong committed translation")
        try pointer.click(NSPoint(x: 400, y: 300), nil)
        try picks(partial: true, moved: true)
        editor.performUndo()
        try require(editor.snapshot.semanticHash() == partial.semanticHash(), "\(label) failed move undo")
        try picks(partial: true)
        editor.performUndo()
        try require(editor.snapshot.semanticHash() == original && editor.selection == selected &&
                    editor.isDirty == wasDirty && editor.history.undoCount == 0 && editor.history.redoCount == 2,
                    "\(label) failed graph undo")
        try picks(partial: false)
        editor.performRedo()
        try require(editor.snapshot.semanticHash() == partial.semanticHash(), "\(label) failed graph redo")
        try checkMeshSelection()
        try picks(partial: true)
        editor.performRedo()
        try require(editor.snapshot.semanticHash() == moved, "\(label) failed move redo")
        try picks(partial: true, moved: true)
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
