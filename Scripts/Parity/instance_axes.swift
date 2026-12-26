import Foundation
import PolyCore
import PolyEvaluation

// 1024 unit cubes spaced two meters apart. Time fresh evaluations, not graph authoring.
let n = 1024
let host = MeshHandle.plane(width: 1, depth: 1)
let line = GeometryNode(name: "Line", kind: .curveLine,
    parameters: ["end": .vec3(SIMD3(Double((n - 1) * 2), 0, 0))])
let points = GeometryNode(name: "Points", kind: .curveToPoints, parameters: ["count": .int(n)])
let cube = GeometryNode(name: "Cube", kind: .primitiveCube, parameters: ["size": .float(1)])
let copies = GeometryNode(name: "Copies", kind: .instanceOnPoints, parameters: ["alignNormal": .bool(false)])
let output = GeometryNode(name: "Output", kind: .groupOutput)
func link(_ a: GeometryNode, _ b: GeometryNode, _ port: String, _ from: String = "Geometry") -> NodeLink {
    NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: port)
}
var chain = [copies]
let baseline = CommandLine.arguments.contains("--masks")
if baseline {
    // The previous graph needs a selected scale for every distinct height,
    // followed by a vertical correction in host space for the moving bases.
    let pattern: [GeometryFieldNode] = [
        .init("i", .index), .init("period", .constant, value: .int(8)),
        .init("step", .modulo, inputs: ["a": "i", "b": "period"])
    ]
    for step in 1...7 {
        let field = GeometryFieldProgram(nodes: pattern + [
            .init("wanted", .constant, value: .float(Double(step))),
            .init("take", .equal, inputs: ["a": "step", "b": "wanted"])
        ], outputs: ["selection": "take"])
        chain.append(GeometryNode(name: "Height \(step)", kind: .scaleInstances,
            parameters: ["scale": .vec3([1, 1 + 0.5 * Double(step), 1])], fields: field))
    }
    let lift = GeometryFieldProgram(nodes: pattern + [
        .init("zero", .constant, value: .float(0)), .init("quarter", .constant, value: .float(0.25)),
        .init("up", .multiply, inputs: ["a": "step", "b": "quarter"]),
        .init("lift", .combine, inputs: ["x": "zero", "y": "up", "z": "zero"])
    ], outputs: ["translation": "lift"])
    chain.append(GeometryNode(name: "Raise", kind: .translateInstances, parameters: ["local": .bool(false)], fields: lift))
} else {
    let stepped = GeometryNodeKind.scaleInstances.fieldStarters.first { $0.title == "Stepped Heights" }!
    chain.append(GeometryNode(name: "Rise", kind: .scaleInstances, fields: stepped.program))
}
chain.append(output)
let graph = GeometryNodeGraph(nodes: [line, points, cube] + chain, links: [
    link(line, points, "Curve", "Curve"), link(points, copies, "Points", "Points"), link(cube, copies, "Instance")
] + zip(chain, chain.dropFirst()).map { link($0, $1, "Geometry") }, formatVersion: 2)
var times = [Double]()
for i in 0...11 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get()
    let end = DispatchTime.now().uptimeNanoseconds
    if i > 0 { times.append(Double(end - start) / 1e6) }
    let kept = result.instanceSets.flatMap(\.placements)
    precondition(kept.count == n && result.mesh.faceCount == 0 && Set(kept.map(\.stableID)).count == n)
    for (index, p) in kept.enumerated() {
        let m = p.localMatrix
        let expected = Float(index % 8) * 0.5 + 1
        precondition(abs(m.columns.3.x - Float(index * 2)) < 0.001)
        precondition(abs(m.columns.3.y - (expected - 1) * 0.5) < 0.001)
        precondition(abs(m.columns.1.y - expected) < 0.001 && m.columns.0.x == 1 && m.columns.2.z == 1)
    }
}
print(baseline ? "masks" : "axes", times, "median ms", times.sorted()[5])
