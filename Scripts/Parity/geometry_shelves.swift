import AppKit
import simd
import PolyCore
import PolyStorage
@testable import PolyEvaluation
@testable import MacPoly

/// Exercise the native graph controller with the authored, serialized graph.
/// Each route starts with the same disposable, unmodified Cube.
@main @MainActor
struct ShelvesProbe {
    struct Capture: Encodable {
        let sources: Int
        let edges: Int
        let faces: Int
        let rows: [[Double]]
    }

    static func read(_ url: URL) throws -> (GeometryNodeGraph, MeshHandle) {
        let scene = try PackageReader().read(at: url).snapshot
        guard let data = scene.objects.values.first(where: { $0.name == "Cube" })?.kind.meshData,
              let graph = data.geometryGraph, let mesh = scene.meshes[data.meshID] else {
            throw PolyCoreError.invalidOperation("Missing shelf graph in \(url.lastPathComponent)")
        }
        return (graph, mesh)
    }

    static func capture(_ url: URL, names: [String]) throws -> Capture {
        let (graph, input) = try read(url)
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input).get()
        let mesh = result.mesh
        let positions = Dictionary(uniqueKeysWithValues: mesh.vertices.map { v in
            (v.id, SIMD3(v.position.x, v.position.y, v.position.z))
        })
        var volume = 0.0
        for face in mesh.faces {
            let quad = (0..<face.cornerCount).compactMap { positions[mesh.corners[Int(face.cornerStart + $0)].vertexID] }
            guard quad.count == 4 else { throw PolyCoreError.invalidOperation("Expected shelf quads") }
            volume += simd_dot(quad[0], simd_cross(quad[1], quad[2]) + simd_cross(quad[2], quad[3])) / 6
        }
        let sources = Set(result.realizedSources.map(\.stableID)).count
        guard result.instanceSets.isEmpty, sources == result.realizedSources.count, abs(volume - 8) < 1e-10 else {
            throw PolyCoreError.invalidOperation("Expected distinct sources and eight realized unit boxes")
        }
        guard result.held?.mesh?.layers["Orphan"] == nil else {
            throw PolyCoreError.invalidOperation("Empty branch contributed an attribute")
        }
        let labels = try names.map { name in
            guard let layer = result.held?.mesh?.layers[name], layer.domain == .vertex,
                  layer.column.count == mesh.vertexCount else {
                throw PolyCoreError.invalidOperation("Missing vertex values for \(name)")
            }
            if name == "Level" && layer.column.type != .float {
                throw PolyCoreError.invalidOperation("Expected a floating-point Level attribute")
            }
            if name == "Axis" && layer.column.type != .vec3 {
                throw PolyCoreError.invalidOperation("Expected a vector Axis attribute")
            }
            if name == "Coat" && layer.column.type != .color {
                throw PolyCoreError.invalidOperation("Expected a color Coat attribute")
            }
            return layer.column
        }
        let rows = try mesh.vertices.enumerated().map { i, v in
            var row = [v.position.x, v.position.y, v.position.z]
            for label in labels {
                if let c = label[i].colorValue { row += [c.x, c.y, c.z, c.w] }
                else if let axis = label[i].vec3Value { row += [axis.x, axis.y, axis.z] }
                else if let value = label[i].floatValue { row.append(value) }
                else { throw PolyCoreError.invalidOperation("Expected a numeric, vector or color shelf tag") }
            }
            return row
        }
        return Capture(sources: sources, edges: mesh.edgeCount, faces: mesh.faceCount, rows: rows)
    }

    /// Measure evaluation alone. Realization would hide the cost of rejecting whole banks.
    static func measureSparseBanks(count: Int, kept: Int) throws {
        let index = GeometryFieldProgram(nodes: [.init("i", .index)], outputs: ["value": "i"])
        let selection = GeometryFieldProgram(nodes: [
            .init("i", .index), .init("cut", .constant, value: .int(count - 1 - kept)),
            .init("take", .greaterThan, inputs: ["a": "i", "b": "cut"])
        ], outputs: ["selection": "take"])
        let span = Double(count - 1)
        let line = GeometryNode(name: "Line", kind: .curveLine, parameters: ["end": .vec3([2 * span, 0, 0])])
        let sites = GeometryNode(name: "Sites", kind: .curveToPoints, parameters: ["count": .int(count)])
        let cube = GeometryNode(name: "Unit", kind: .primitiveCube, parameters: ["size": .float(1)])
        let inner = GeometryNode(name: "Inner", kind: .instanceOnPoints, parameters: ["alignNormal": .bool(false)])
        let slot = GeometryNode(name: "Slot", kind: .storeValue,
                                parameters: ["on": .string("instance"), "name": .string("Slot")], fields: index)
        let path = GeometryNode(name: "Path", kind: .curveLine, parameters: ["end": .vec3([0, 4 * span, 0])])
        let rows = GeometryNode(name: "Rows", kind: .curveToPoints, parameters: ["count": .int(count)])
        let bank = GeometryNode(name: "Bank", kind: .storeOnPoints, parameters: ["name": .string("Bank")], fields: index)
        let outer = GeometryNode(name: "Outer", kind: .instanceOnPoints,
                                 parameters: ["alignNormal": .bool(false)], fields: selection)
        let output = GeometryNode(name: "Output", kind: .groupOutput)
        func link(_ a: GeometryNode, _ b: GeometryNode, _ port: String, _ from: String = "Geometry") -> NodeLink {
            NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: port)
        }
        let graph = GeometryNodeGraph(nodes: [line, sites, cube, inner, slot, path, rows, bank, outer, output], links: [
            link(line, sites, "Curve", "Curve"), link(sites, inner, "Points", "Points"), link(cube, inner, "Instance"),
            link(inner, slot, "Geometry"), link(path, rows, "Curve", "Curve"), link(rows, bank, "Points", "Points"),
            link(slot, outer, "Instance"), link(bank, outer, "Points", "Points"), link(outer, output, "Geometry")
        ], formatVersion: 2)
        try graph.validateForEvaluation()
        let host = MeshHandle.plane(width: 1, depth: 1)
        var times: [Double] = []
        for iteration in 0...5 {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get()
            let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
            if iteration > 0 { times.append(elapsed) }
            let copies = result.instanceSets.flatMap(\.placements)
            guard copies.count == count * kept, let tags = result.held?.rows.layers,
                  tags["Bank"]?.column.count == copies.count, tags["Slot"]?.column.count == copies.count else {
                throw PolyCoreError.invalidOperation("Unexpected sparse bank sizes")
            }
            for (i, copy) in copies.enumerated() {
                let p = copy.localMatrix.columns.3
                guard p.x == Float(2 * i), p.y == Float(4 * (count - 1)), p.z == 0,
                      tags["Slot"]?.value(copy.stableID) == .int(i), tags["Bank"]?.value(copy.stableID) == .int(count - 1) else {
                    throw PolyCoreError.invalidOperation("Unexpected sparse bank position or tag")
                }
            }
        }
        print("Slots and banks", count, "banks kept", kept, "median ms", times.sorted()[2], times)
    }

    static func main() throws {
        if CommandLine.arguments[1] == "--measure-sparse" {
            for count in [128, 512, 1024] {
                for kept in [0, 1] { try measureSparseBanks(count: count, kept: kept) }
            }
            return
        }
        let folder = URL(fileURLWithPath: CommandLine.arguments[1])
        let scene = DocumentSnapshot.makeDefault()
        if CommandLine.arguments[2] == "source" {
            _ = try PackageWriter().write(snapshot: scene, to: folder.appendingPathComponent("source.macpoly"))
            return
        }
        precondition(ProcessInfo.processInfo.environment["MACPOLY_ISOLATED_DEFAULTS"] == "1")
        NSApplication.shared.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let editor = DocumentEditorState(initialSnapshot: scene)
        guard let host = scene.objects.values.first(where: { $0.name == "Cube" })?.id else {
            throw PolyCoreError.invalidOperation("No source Cube")
        }
        let labels = try JSONDecoder().decode([[String]].self, from: Data(contentsOf: folder.appendingPathComponent("labels.json")))
        for i in labels.indices {
            let (graph, _) = try read(folder.appendingPathComponent("mcp-\(i).macpoly"))
            editor.changeGeometryGraph(graph, for: host, moving: false)
            guard editor.canUndo else { throw PolyCoreError.invalidOperation("Graph edit failed") }
            _ = try PackageWriter().write(snapshot: editor.snapshot, to: folder.appendingPathComponent("editor-\(i).macpoly"))
            _ = try editor.performUndoThrowing()
            guard editor.snapshot == scene, !editor.canUndo else {
                throw PolyCoreError.invalidOperation("Undo changed the source")
            }
        }
        for route in ["editor", "mcp", "python"] {
            let rows = try labels.indices.map { i in
                try capture(folder.appendingPathComponent("\(route)-\(i).macpoly"), names: labels[i])
            }
            try JSONEncoder().encode(rows).write(to: folder.appendingPathComponent("\(route).json"), options: .withoutOverwriting)
        }
    }
}
