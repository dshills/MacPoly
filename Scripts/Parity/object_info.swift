import Foundation
import PolyCore
import PolyEvaluation
import simd

struct Fixture: Decodable {
    let label, space: String
    let vertices, output, host, source: [[Double]]
    let faces: [[UInt32]]
    let shared: Bool
}

func matrix(_ columns: [[Double]]) -> simd_double4x4 {
    simd_double4x4(SIMD4(columns[0]), SIMD4(columns[1]), SIMD4(columns[2]), SIMD4(columns[3]))
}

func point(_ matrix: simd_double4x4, _ position: SIMD3<Double>) -> SIMD3<Double> {
    let p = matrix * SIMD4(position, 1)
    return [p.x, p.y, p.z]
}

let args = CommandLine.arguments
let cases = try JSONDecoder().decode([Fixture].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let object = ObjectID()
let input = MeshHandle.plane(width: 1, depth: 1)
var rows = [[String: Any]]()
for sample in cases {
    let host = matrix(sample.host), source = matrix(sample.source)
    let vertices = sample.vertices.map { SIMD3<Double>($0) }
    let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: sample.faces.map { UInt32($0.count) },
                                           faceVertexIndices: sample.faces.flatMap { $0 }).get().mesh
    var scene = GeometryNodeScene(hostWorld: host)
    scene.objects[object] = .init(name: "Source", mesh: mesh, world: source)
    let read = GeometryNode(name: "Object Info", kind: .objectInfo, parameters: [
        "object": .string(object.uuidString), "space": .string(sample.space), "asInstance": .bool(sample.shared)])
    let end = GeometryNode(name: "Output", kind: .groupOutput)
    var nodes = [read], links = [NodeLink]()
    if sample.shared { nodes.append(GeometryNode(name: "Realize", kind: .realizeInstances)) }
    nodes.append(end)
    for (a, b) in zip(nodes, nodes.dropFirst()) {
        links.append(NodeLink(fromNodeID: a.id, fromSocket: "Geometry", toNodeID: b.id, toSocket: "Geometry"))
    }
    let graph = GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, scene: scene).get()
    let positions = result.mesh.vertices.map { SIMD3<Double>($0.position.x, $0.position.y, $0.position.z) }
    let reference = sample.output.map { SIMD3<Double>($0) }
    // Relative geometry stays fixed in the source's world space. Original
    // geometry moves with the host. Neither check needs an inverse matrix.
    let world = sample.space == "relative" ? source : host
    let expected = vertices.map { point(world, $0) }
    func worldError(_ actual: [SIMD3<Double>]) -> Double {
        zip(expected, actual).map { simd_distance($0, point(host, $1)) }.max() ?? 0
    }
    let drift = zip(reference, positions).map { simd_distance($0, $1) }.max() ?? 0
    let counts = result.instanceSets.isEmpty && result.mesh.faceCount == sample.faces.count
        && positions.count == reference.count && positions.count == vertices.count
    // Read the returned corner order. Applying the input faces to the new
    // positions would hide any reversal performed during transformation.
    let indices = Dictionary(uniqueKeysWithValues: result.mesh.vertices.enumerated().map { ($0.element.id, $0.offset) })
    let faces = result.mesh.faces.map { face -> [Int] in
        let start = Int(face.cornerStart)
        return (start..<(start + Int(face.cornerCount))).map { indices[result.mesh.corners[$0].vertexID] ?? -1 }
    }
    rows.append(["label": sample.label, "space": sample.space, "shared": sample.shared,
                 "faces": sample.faces.count, "vertices": positions.count, "counts": counts,
                 "output": positions.map { [$0.x, $0.y, $0.z] }, "outputFaces": faces,
                 "edges": result.mesh.edgeCount, "corners": result.mesh.cornerCount,
                 "localError": drift, "worldError": worldError(positions), "blenderWorldError": worldError(reference)])
}
try JSONSerialization.data(withJSONObject: rows, options: [.sortedKeys, .prettyPrinted]).write(to: URL(fileURLWithPath: args[2]))
