import Foundation
import PolyCore
import PolyEvaluation

let host = MeshHandle.plane(width: 6, depth: 6)
let input = GeometryNode(name: "Surface", kind: .groupInput)
let cube = GeometryNode(name: "Cube", kind: .primitiveCube)
let children = GeometryNode(name: "Children", kind: .distributePointsOnFaces, parameters: ["count": .int(3)])
let parents = GeometryNode(name: "Parents", kind: .distributePointsOnFaces, parameters: ["count": .int(2)])
let inner = GeometryNode(name: "Inner", kind: .instanceOnPoints)
let outer = GeometryNode(name: "Outer", kind: .instanceOnPoints)
let mixed = GeometryNode(name: "Direct and nested", kind: .joinGeometry)
let final = GeometryNode(name: "Keep base", kind: .joinGeometry)
let output = GeometryNode(name: "Output", kind: .groupOutput)

func link(_ a: GeometryNode, _ b: GeometryNode, _ socket: String = "Geometry") -> NodeLink {
    NodeLink(fromNodeID: a.id, fromSocket: socket == "Points" ? socket : "Geometry",
             toNodeID: b.id, toSocket: socket)
}
let source = GeometryNodeGraph(nodes: [input,cube,children,parents,inner,outer,mixed,final,output], links: [
    link(input, children), link(input, parents), link(children, inner, "Points"), link(cube, inner, "Instance"),
    link(cube, mixed, "GeometryA"), link(inner, mixed, "GeometryB"),
    link(mixed, outer, "Instance"), link(parents, outer, "Points"),
    link(input, final, "GeometryA"), link(outer, final, "GeometryB"), link(final, output)
])
var faces = [String: Int]()
for key in ["0","1","2","3","1,0","1,1","all"] {
    var graph = source
    for value in key.split(separator: ",") { try graph.insertRealization(depth: Int(value)) }
    faces[key] = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get().mesh.faceCount
}
var samples = [String: [[Double]]]()
for (seed, distance) in [(421, 0.0), (421, 0.35), (422, 0.35), (421, 0.35)] {
    var graph = GeometryNodeGraph.makeForestPreset(seed: seed, count: 1800, coverage: 1)
    graph.nodes[1].parameters["distanceMin"] = .float(distance)
    let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host).get()
    let points = result.distributedPoints.map { [$0.position.x, $0.position.z, $0.position.y] }
    let key = "\(seed)/\(distance)"
    if let previous = samples[key], previous != points { throw PolyCoreError.invalidOperation("Unstable scatter.") }
    samples[key] = points
}
let data = try JSONSerialization.data(withJSONObject: ["samples": samples, "faces": faces], options: [.sortedKeys])
try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
