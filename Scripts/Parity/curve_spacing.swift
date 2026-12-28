import Foundation
import simd
import PolyCore
import PolyEvaluation

struct Case: Decodable {
    let label: String
    let source, positions: [[Double]]
    let cyclic, resample: Bool
    let spacing: Double
    let mode: String
}

let args = CommandLine.arguments
let cases = try JSONDecoder().decode([Case].self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
let baseline = args.contains("--baseline")
let host = MeshHandle.plane(width: 1, depth: 1)
var report = [[String: Any]]()
func link(_ a: GeometryNode, _ b: GeometryNode, _ port: String, _ from: String = "Geometry") -> NodeLink {
    NodeLink(fromNodeID: a.id, fromSocket: from, toNodeID: b.id, toSocket: port)
}
for sample in cases {
    var scene = GeometryNodeScene()
    scene.ownCurve = CurveSource(points: sample.source.map { CurvePoint(SIMD3<Double>($0)) }, cyclic: sample.cyclic)
    let path = GeometryNode(name: "Path", kind: .objectCurve)
    let byLength = sample.mode == "LENGTH"
    let mode = byLength ? (baseline ? "length" : "blenderLength") : (baseline ? "count" : "evaluated")
    let sampling: [String: NodeValue] = ["mode": .string(mode), "length": .float(sample.spacing), "count": .int(sample.source.count)]
    let change = GeometryNode(name: "Resample", kind: .resampleCurve, parameters: sampling)
    let follow: [String: NodeValue] = baseline ? ["count": .int(sample.positions.count)] : ["mode": .string("evaluated")]
    var pointOptions = sample.resample ? follow : sampling
    pointOptions["upright"] = .bool(false)
    let points = GeometryNode(name: "Locations", kind: .curveToPoints, parameters: pointOptions)
    let cube = GeometryNode(name: "Cube", kind: .primitiveCube, parameters: ["size": .float(0.1)])
    let copies = GeometryNode(name: "Copies", kind: .instanceOnPoints, parameters: ["alignNormal": .bool(true)])
    let output = GeometryNode(name: "Output", kind: .groupOutput)
    var nodes = [path, points, cube, copies, output]
    var links = [link(points, copies, "Points", "Points"), link(cube, copies, "Instance"), link(copies, output, "Geometry")]
    if sample.resample {
        nodes.append(change)
        links += [link(path, change, "Curve", "Curve"), link(change, points, "Curve", "Curve")]
    } else {
        links.append(link(path, points, "Curve", "Curve"))
    }
    let graph = GeometryNodeGraph(nodes: nodes, links: links, formatVersion: 2)
    var times = [Double](), positions = [[Double]](), directions = [[Double]]()
    for i in 0...11 {
        let start = DispatchTime.now().uptimeNanoseconds
        let result = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: host, scene: scene).get()
        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if i > 0 { times.append(Double(elapsed)/1e6) }
        let kept = result.instanceSets.flatMap(\.placements)
        precondition(Set(kept.map(\.stableID)).count == kept.count)
        // MacPoly places local X along the tangent when Keep Upright is off.
        directions = kept.map { p in
            let v = p.localMatrix.columns.0
            return [Double(v.x), Double(v.y), Double(v.z)]
        }
        positions = kept.map { p in
            let v = p.localMatrix.columns.3
            return [Double(v.x), Double(v.y), Double(v.z)]
        }
    }
    let peak = zip(positions, sample.positions).map { simd_distance(SIMD3<Double>($0), SIMD3<Double>($1)) }.max() ?? 0
    print(sample.label, sample.mode, sample.resample, positions.count, sample.positions.count, peak, times.sorted()[5])
    report.append(["label": sample.label, "mode": sample.mode, "resample": sample.resample, "positions": positions,
                   "directions": directions, "peak": peak, "ms": times])
}
try JSONSerialization.data(withJSONObject: report, options: .sortedKeys).write(to: URL(fileURLWithPath: args[2]))
