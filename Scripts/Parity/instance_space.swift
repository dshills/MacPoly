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

// A translated step is stretched and tilted only on local rows.
let rotate = GeometryNode(name: "Lean", kind: .rotateInstances, parameters: ["rotation": .vec3([0,0,-30])])
let scale = GeometryNode(name: "Stretch", kind: .scaleInstances, parameters: ["scale": .vec3([1,2,1])])
var chain = [copies, rotate, scale]
let baseline = CommandLine.arguments.contains("--masks")
let move = NodeValue.vec3([0,0.625,0])
if baseline {
    for parity in 0...1 {
        let mask = GeometryFieldProgram(nodes: [
            .init("i", .index), .init("period", .constant, value: .int(2)),
            .init("step", .modulo, inputs: ["a": "i", "b": "period"]),
            .init("target", .constant, value: .float(Double(parity))),
            .init("take", .equal, inputs: ["a": "step", "b": "target"])
        ], outputs: ["selection": "take"])
        chain.append(GeometryNode(name: "Move \(parity)", kind: .translateInstances,
            parameters: ["translation": move, "local": .bool(parity == 0)], fields: mask))
    }
} else {
    let mixed = GeometryNodeKind.translateInstances.fieldStarters.first { $0.title == "Alternate Local Space" }!
    chain.append(GeometryNode(name: "Move", kind: .translateInstances,
        parameters: ["translation": move], fields: mixed.program))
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

        let local = index.isMultiple(of: 2)
        let x = Float(index * 2) + (local ? 0.625 : 0)
        let y: Float = local ? sqrt(3) * 0.625 : 0.625
        precondition(abs(m.columns.3.x - x) < 0.001 && abs(m.columns.3.y - y) < 0.001)
        precondition(abs(m.columns.1.y - sqrt(3)) < 0.001 && abs(m.columns.1.x - 1) < 0.001)
    }
}
print(baseline ? "masks" : "field", times, "median ms", times.sorted()[5])
