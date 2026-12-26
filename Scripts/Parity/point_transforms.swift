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
var copies = GeometryNode(name: "Copies", kind: .instanceOnPoints, parameters: ["alignNormal": .bool(false)])
let output = GeometryNode(name: "Output", kind: .groupOutput)
func link(_ a: GeometryNode, _ b: GeometryNode, _ port: String, _ from: String = "Geometry") -> NodeLink {
    NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: port)
}

let baseline = CommandLine.arguments.contains("--separate")
var chain = [copies]
if baseline {
    let field = GeometryFieldProgram(nodes: [
        .init("i", .index), .init("step", .constant, value: .float(15)),
        .init("twist", .multiply, inputs: ["a": "i", "b": "step"]),
        .init("zero", .constant, value: .float(0)),
        .init("turn", .combine, inputs: ["x": "twist", "y": "zero", "z": "zero"])
    ], outputs: ["rotation": "turn"])
    chain.append(GeometryNode(name: "Twist", kind: .rotateInstances, fields: field))
    chain.append(GeometryNode(name: "Scale", kind: .scaleInstances, parameters: ["scale": .vec3([0.35,2,0.6])]))
} else {
    chain[0].fields = GeometryNodeKind.instanceOnPoints.fieldStarters.first { $0.title == "Twisting Blades" }!.program
}
chain.append(output)
let graph = GeometryNodeGraph(nodes: [line, points, cube] + chain, links: [
    link(line, points, "Curve", "Curve"), link(points, copies, "Points", "Points"), link(cube, copies, "Instance")
] + zip(chain, chain.dropFirst()).map { link($0, $1, "Geometry") }, formatVersion: 2)
var times = [Double]()
var maxError: Float = 0
for i in 0...11 {
    let start = DispatchTime.now().uptimeNanoseconds
    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get()
    let end = DispatchTime.now().uptimeNanoseconds
    if i > 0 { times.append(Double(end - start) / 1e6) }
    let kept = result.instanceSets.flatMap(\.placements)
    precondition(kept.count == n && result.mesh.faceCount == 0 && Set(kept.map(\.stableID)).count == n)
    for (index, p) in kept.enumerated() {
        let m = p.localMatrix
        let angle = Float(Double(index) * .pi / 12)
        let expected = [
            SIMD4<Float>(0.35,0,0,0), SIMD4<Float>(0,2*cos(angle),2*sin(angle),0),
            SIMD4<Float>(0,-0.6*sin(angle),0.6*cos(angle),0), SIMD4<Float>(Float(index*2),0,0,1)
        ]
        for col in 0..<4 {
            for row in 0..<4 {
                maxError = max(maxError, abs(m[col][row] - expected[col][row]))
                precondition(maxError < 0.0002)
            }
        }
    }
}
print(baseline ? "separate" : "direct", times, "median ms", times.sorted()[5])
print("Max matrix error", maxError)
