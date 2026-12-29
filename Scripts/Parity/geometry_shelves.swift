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

    static func main() throws {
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
