import AppKit
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import MacPoly

@main @MainActor
struct ObjectInfoSurfaces {
    struct Capture: Encodable {
        let output: [[Double]]
        let outputFaces: [[Int]]
        let edges, corners: Int
    }

    static func graph(_ source: ObjectID, shared: Bool, cycle: Bool = false) -> GeometryNodeGraph {
        let read = GeometryNode(name: "Read", kind: .objectInfo, parameters: [
            "object": .string(source.uuidString), "space": .string("relative"), "asInstance": .bool(shared)])
        let end = GeometryNode(name: "Group Output", kind: .groupOutput)
        let realize = GeometryNode(name: "Realize", kind: .realizeInstances)
        let nodes = shared ? [read, realize, end] : [read, end]
        let links = zip(nodes, nodes.dropFirst()).map { a, b in
            NodeLink(fromNodeID: cycle && b.id == realize.id ? realize.id : a.id,
                     fromSocket: "Geometry", toNodeID: b.id, toSocket: "Geometry")
        }
        return GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
    }

    static func create(_ root: URL) throws {
        precondition(ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1")
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let base = DocumentSnapshot.makeDefault()
        let mesh = try MeshHandle.buildFromRaw(
            positions: [[0, 0, 0], [1, 0, 0], [0, 2, 0], [0.25, 0.25, 3]],
            faceCornerCounts: [3, 3, 3, 3], faceVertexIndices: [0, 2, 1, 0, 1, 3, 0, 3, 2, 1, 2, 3]).get().mesh
        let source = SceneObject(name: "Mirror", collectionID: base.rootCollectionID,
                                 transform: Transform(translation: [3, -2, 4], scale: [-1.5, 0.75, 2]),
                                 kind: .mesh(.init(meshID: mesh.meshID)))
        let scene = try DocumentReducer.apply(command: .addObject(object: source, mesh: mesh), to: base, selection: .init()).get().snapshot
        guard let host = scene.objects.values.first(where: { $0.name == "Cube" }) else {
            throw PolyCoreError.invalidOperation("Missing default Cube")
        }
        _ = try PackageWriter().write(snapshot: scene, to: root.appendingPathComponent("source.macpoly"))
        let editor = DocumentEditorState(initialSnapshot: scene)
        editor.changeGeometryGraph(graph(source.id, shared: true, cycle: true), for: host.id, moving: false)
        guard !editor.canUndo, editor.snapshot == scene, editor.statusBannerMessage?.lowercased().contains("cycle") == true else {
            throw PolyCoreError.invalidOperation("Expected a refused graph cycle without history")
        }
        for (mode, shared) in [("direct", false), ("realized", true)] {
            editor.changeGeometryGraph(graph(source.id, shared: shared), for: host.id, moving: false)
            guard editor.canUndo else { throw PolyCoreError.invalidOperation("Graph did not commit") }
            _ = try PackageWriter().write(snapshot: editor.snapshot, to: root.appendingPathComponent("native-\(mode).macpoly"))
            _ = try editor.performUndoThrowing()
            guard editor.snapshot == scene, !editor.canUndo else { throw PolyCoreError.invalidOperation("Undo changed the source") }
        }
    }

    static func capture(_ url: URL, shared: Bool) throws -> Capture {
        let scene = try PackageReader().read(at: url).snapshot
        guard let host = scene.objects.values.first(where: { $0.name == "Cube" }),
              let source = scene.objects.values.first(where: { $0.name == "Mirror" }),
              let graph = host.kind.meshData?.geometryGraph,
              let read = graph.nodes.first(where: { $0.kind == .objectInfo }),
              read.setting("object") == .string(source.id.uuidString), read.setting("space") == .string("relative"),
              read.setting("asInstance") == .bool(shared),
              graph.nodes.filter({ $0.kind == .realizeInstances }).count == (shared ? 1 : 0) else {
            throw PolyCoreError.invalidOperation("Saved graph changed in \(url.lastPathComponent)")
        }
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0)
        guard !packet.hasBlockingErrors, !packet.instanceBatches.contains(where: { $0.prototype.objectID == host.id }),
              let item = packet.instances.first(where: { $0.objectID == host.id }),
              let mesh = packet.meshes[item.contentKey]?.meshHandle else {
            throw PolyCoreError.invalidOperation("Missing evaluated host in \(url.lastPathComponent)")
        }
        let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        let faces = mesh.faces.map { face in
            (0..<face.cornerCount).map { indices[mesh.corners[Int(face.cornerStart + $0)].vertexID] ?? -1 }
        }
        return Capture(output: mesh.vertices.map { [$0.position.x, $0.position.y, $0.position.z] },
                       outputFaces: faces, edges: mesh.edgeCount, corners: mesh.cornerCount)
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        if CommandLine.arguments[2] == "create" { return try create(root) }
        var rows: [String: Capture] = [:]
        for surface in ["native", "mcp", "python"] {
            for mode in ["direct", "realized"] {
                let key = "\(surface)-\(mode)"
                rows[key] = try capture(root.appendingPathComponent("\(key).macpoly"), shared: mode == "realized")
            }
        }
        try JSONEncoder().encode(rows).write(to: root.appendingPathComponent("captures.json"), options: .withoutOverwriting)
    }
}
