// Build with -D BEFORE on the old revision to replay the manually supplied field graph.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

@main struct RadialBenchmark {
    static func main() throws {
        let dir = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
        let file = dir.appendingPathComponent("graph.json")
        #if BEFORE
        var graph = try JSONDecoder().decode(GeometryNodeGraph.self, from: Data(contentsOf: file))
        precondition(!GeometryStarter.allCases.contains { $0.rawValue == "radial" })
        #else
        var graph = GeometryStarter.radial.graph()
        try JSONEncoder().encode(graph).write(to: file)
        #endif
        let mesh = MeshHandle.cube(size: SIMD3(1.6, 0.075, 0.18))
        func placements() throws -> [RenderPlacement] {
            try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: mesh).get().instanceSets.flatMap(\.placements)
        }
        for count in [1, 4, 16, 256, 4096] {
            graph.inputValues["count"] = .int(count)
            let positions = try placements()
            precondition(positions.count == count)
        }
        graph.inputValues = ["count": .int(256), "radius": .float(0.55), "sweep": .float(1440), "spread": .float(0.006),
                             "rise": .float(0.013), "size": .float(1), "facing": .bool(true)]
        var times: [Double] = []
        for i in 0..<35 {
            graph.inputValues["start"] = .float(Double(i % 2) * 10)
            let start = ProcessInfo.processInfo.systemUptime
            let points = try placements()
            let duration = (ProcessInfo.processInfo.systemUptime - start) * 1000
            precondition(points.count == 256)
            if i >= 4 { times.append(duration) }
        }
        let out = try placements().map { point -> [Float] in
            let c = point.localMatrix.columns
            return [c.3.x, -c.3.z, c.3.y, c.0.x, -c.0.z, c.0.y]
        }
        print("RADIAL copies=256 trials=31 median_ms=\(times.sorted()[15])")
        try JSONEncoder().encode(out).write(to: dir.appendingPathComponent("points.json"))
        let start = DocumentSnapshot.makeDefault()
        let host = start.objectOrder.first { start.objects[$0]?.kind.meshData != nil }!
        let snap = try DocumentReducer.apply(command: .setGeometryGraph(objectID: host, graph: graph), to: start, selection: .init()).get().snapshot
        let url = dir.appendingPathComponent("Radial.macpoly")
        let saved = try PackageWriter().write(snapshot: snap, to: url)
        print("Version", saved.manifest.minimumReaderVersion, saved.manifest.requiredFeatures)
        let opened = try PackageReader().read(at: url).snapshot
        precondition(opened.objects[host]?.kind.meshData?.geometryGraph == graph)
    }
}
