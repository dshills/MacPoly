import Foundation
import PolyCore
import PolyEvaluation

// 256 unit cubes spaced two meters apart. Time fresh evaluations, not graph authoring.
let n = 256
let host = MeshHandle.plane(width: 1, depth: 1)
let line = GeometryNode(name: "Line", kind: .curveLine,
    parameters: ["end": .vec3(SIMD3(Double((n - 1) * 2), 0, 0))])
let points = GeometryNode(name: "Points", kind: .curveToPoints, parameters: ["count": .int(n)])
let cube = GeometryNode(name: "Cube", kind: .primitiveCube, parameters: ["size": .float(1)])
let copies = GeometryNode(name: "Copies", kind: .instanceOnPoints)
let output = GeometryNode(name: "Output", kind: .groupOutput)
func link(_ a: GeometryNode, _ b: GeometryNode, _ port: String, _ from: String = "Geometry") -> NodeLink {
    NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: port)
}
var graph = GeometryNodeGraph(nodes: [line, points, cube, copies, output], links: [
    link(line, points, "Curve", "Curve"), link(points, copies, "Points", "Points"),
    link(cube, copies, "Instance"), link(copies, output, "Geometry")
], formatVersion: 2)
let baseline = CommandLine.arguments.contains("--ranges")
if baseline {
    for i in 0..<(n / 4) { try graph.insertRealization(start: 3 * i, count: 1) }
} else {
    try graph.insertRealization()
    graph.nodes[graph.nodes.count - 1].fields = .init(nodes: [
        .init("i", .index), .init("step", .constant, value: .int(4)), .init("one", .constant, value: .int(1)),
        .init("r", .modulo, inputs: ["a": "i", "b": "step"]),
        .init("take", .lessThan, inputs: ["a": "r", "b": "one"])
    ], outputs: ["selection": "take"])
}
var times = [Double]()
for i in 0...11 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get()
    let end = DispatchTime.now().uptimeNanoseconds
    if i > 0 { times.append(Double(end - start) / 1e6) }
    let kept = result.instanceSets.flatMap(\.placements)
    precondition(kept.count == 192 && result.mesh.faceCount == 384 && result.mesh.vertexCount == 512)
    let shared = kept.map { Double($0.localMatrix.columns.3.x) }.sorted()
    for (index, x) in shared.enumerated() {
        precondition(abs(x - Double(2 * (1 + index + index / 3))) < 0.001)
    }
    let xs = result.mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position).x }.sorted()
    for index in 0..<64 {
        let x = xs[index * 8..<(index + 1) * 8].reduce(0, +) / 8
        precondition(abs(x - Double(index * 8)) < 0.001)
    }
}
print(baseline ? "ranges" : "field", times, "median ms", times.sorted()[5])
