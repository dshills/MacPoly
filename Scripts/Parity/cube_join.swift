import AppKit
import PolyCore
import PolyEvaluation
import PolyStorage
@testable import MacPoly

/// The editor accepts the graph as a single edit. Reopen each entry point's
/// saved project and inspect its evaluated topology, independently of display.
@main @MainActor
struct CubeJoinProbe {
    struct Box: Decodable {
        struct Size: Decodable {
            let value: NodeValue
            init(from decoder: Decoder) throws {
                let container = try decoder.singleValueContainer()
                if let side = try? container.decode(Double.self) {
                    value = .float(side)
                } else {
                    let xyz = try container.decode([Double].self)
                    guard xyz.count == 3 else { throw PolyCoreError.invalidOperation("Expected three dimensions") }
                    value = .vec3(SIMD3(xyz))
                }
            }
        }
        let size: Size
        let x: Double
        let useDefault: Bool?
    }
    struct Sample: Decodable {
        let boxes: [Box]
        let dropFirst: Bool
        let copies: Bool?
        let loose: Int?
        let copyLoose: Bool?
    }
    static let firstSix = GeometryFieldProgram(nodes: [
        .init("i", .index), .init("limit", .constant, value: .int(6)),
        .init("remove", .lessThan, inputs: ["a": "i", "b": "limit"])
    ], outputs: ["selection": "remove"])

    struct Capture: Encodable {
        let vertices: [[Double]]
        let faces: [[Int]]
        let sizes: [[Double]]
        let edges: Int
    }

    static func graph(_ sample: Sample) -> GeometryNodeGraph {
        let output = GeometryNode(name: "Group Output", kind: .groupOutput)
        var nodes = [output], links = [NodeLink]()
        func connect(_ from: GeometryNode, _ to: GeometryNode, _ port: String = "Geometry", from socket: String = "Geometry") {
            links.append(NodeLink(fromNodeID: from.id, fromSocket: socket, toNodeID: to.id, toSocket: port))
        }
        var branches = sample.boxes.enumerated().map { i, box in
            var cube = GeometryNode.fresh(.primitiveCube)
            cube.name = "Box \(i)"
            nodes.append(cube)
            if box.x == 0 { return cube }
            let move = GeometryNode(name: "Move \(i)", kind: .transform,
                                    parameters: ["translation": .vec3([box.x, 0, 0])])
            nodes.append(move)
            connect(cube, move)
            return move
        }
        if let slot = sample.loose {
            let input = GeometryNode(name: "Group Input", kind: .groupInput)
            nodes.append(input)
            branches.insert(input, at: slot)
        }
        if branches.count == 2 {
            let join = GeometryNode(name: "Join", kind: .joinGeometry)
            nodes.append(join)
            var joined = join
            if sample.copies == true || sample.copyLoose == true {
                let line = GeometryNode(name: "Line", kind: .curveLine, parameters: ["end": .vec3([1, 0, 0])])
                let origin = GeometryNode(name: "Origin", kind: .curveToPoints, parameters: ["count": .int(1)])
                nodes += [line, origin]
                connect(line, origin, "Curve", from: "Curve")
                for i in [1, 0] {
                    let port = i == 0 ? "GeometryA" : "GeometryB"
                    guard (sample.loose == i ? sample.copyLoose : sample.copies) == true else {
                        connect(branches[i], join, port)
                        continue
                    }
                    let copy = GeometryNode(name: "Copy \(i)", kind: .instanceOnPoints)
                    nodes.append(copy)
                    connect(origin, copy, "Points", from: "Points")
                    connect(branches[i], copy, "Instance")
                    connect(copy, join, port)
                }
                joined = GeometryNode(name: "Realize", kind: .realizeInstances)
                nodes.append(joined)
                connect(join, joined)
            } else {
                connect(branches[0], join, "GeometryA")
                connect(branches[1], join, "GeometryB")
            }
            if sample.dropFirst {
                var cut = GeometryNode(name: "Cut", kind: .deleteGeometry, parameters: ["domain": .string("face")])
                cut.fields = firstSix
                nodes.append(cut)
                connect(joined, cut)
                connect(cut, output)
            } else {
                connect(joined, output)
            }
        } else {
            connect(branches[0], output)
        }
        var graph = GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
        for (box, cube) in zip(sample.boxes, nodes.filter({ $0.kind == .primitiveCube })) {
            if box.useDefault == true { continue }
            graph = graph.setting(box.size.value, for: .init(cube.id, key: "size"))
        }
        return graph
    }

    static func capture(_ url: URL) throws -> Capture {
        let scene = try PackageReader().read(at: url).snapshot
        guard let data = scene.objects.values.first(where: { $0.name == "Cube" })?.kind.meshData,
              let graph = data.geometryGraph, let input = scene.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("No graph on the saved Cube in \(url.lastPathComponent)")
        }
        let mesh = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get().mesh
        let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        let faces = mesh.faces.map { face in
            (0..<face.cornerCount).map { indices[mesh.corners[Int(face.cornerStart + $0)].vertexID]! }
        }
        let sizes = try graph.nodes.filter { $0.kind == .primitiveCube }.map { node -> [Double] in
            let stored = node.setting("size")
            if let v = stored.vec3Value { return [v.x, v.y, v.z] }
            guard let side = stored.floatValue else { throw PolyCoreError.invalidOperation("Missing size") }
            return [side, side, side]
        }
        return Capture(vertices: mesh.vertices.map { [$0.position.x, $0.position.y, $0.position.z] }, faces: faces, sizes: sizes, edges: mesh.edgeCount)
    }

    static func makeSource() throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeDefault()
        guard let id = scene.objects.values.first(where: { $0.name == "Cube" })?.kind.meshData?.meshID else {
            throw PolyCoreError.invalidOperation("Missing default Cube mesh")
        }
        scene.meshes[id] = try MeshHandle.buildFromRaw(id: id, positions: [[-4,0,0], [-5,2,1], [-6,-1,3]],
                                                       faceCornerCounts: [], faceVertexIndices: []).get().mesh
        return scene
    }

    static func main() throws {
        let root = URL(fileURLWithPath: CommandLine.arguments[1])
        let cases = try JSONDecoder().decode([Sample].self, from: Data(contentsOf: root.appendingPathComponent("cases.json")))
        if CommandLine.arguments[2] == "create" {
            precondition(ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1")
            NSApplication.shared.setActivationPolicy(.prohibited)
            NSApp.finishLaunching()
            let scene = try makeSource()
            let editor = DocumentEditorState(initialSnapshot: scene)
            _ = try PackageWriter().write(snapshot: scene, to: root.appendingPathComponent("source.macpoly"))
            try JSONEncoder().encode(firstSix).write(to: root.appendingPathComponent("index.json"), options: .withoutOverwriting)
            guard let host = scene.objects.values.first(where: { $0.name == "Cube" })?.id else {
                throw PolyCoreError.invalidOperation("Missing default Cube")
            }
            for (i, sample) in cases.enumerated() {
                editor.changeGeometryGraph(graph(sample), for: host, moving: false)
                guard editor.canUndo else { throw PolyCoreError.invalidOperation("Graph did not commit") }
                _ = try PackageWriter().write(snapshot: editor.snapshot, to: root.appendingPathComponent("native-\(i).macpoly"))
                _ = try editor.performUndoThrowing()
                guard editor.snapshot == scene, !editor.canUndo else { throw PolyCoreError.invalidOperation("Undo changed the source") }
            }
        } else {
            for surface in ["native", "mcp", "python"] {
                let rows = try cases.indices.map { try capture(root.appendingPathComponent("\(surface)-\($0).macpoly")) }
                try JSONEncoder().encode(rows).write(to: root.appendingPathComponent("\(surface).json"), options: .withoutOverwriting)
            }
        }
    }
}
