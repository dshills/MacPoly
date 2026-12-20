// W05. Stress nested prototype sharing, branch invalidation and bounded realization.
// Evaluation timing includes packet assembly. GPU presentation is measured separately.
import Foundation
import simd
import PolyCore
import PolyStorage
import PolyEvaluation

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

@main enum InstanceCampaign {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("W05 unverified: \(error)\n".utf8))
            exit(2)
        }
    }

    static func run() throws {
        guard CommandLine.arguments.count == 3, let count = Int(CommandLine.arguments[1]),
              [100_000, 1_000_000].contains(count) else { throw Failure("Expected count and fresh output directory") }
        let out = URL(fileURLWithPath: CommandLine.arguments[2])
        try FileManager.default.createDirectory(at: out, withIntermediateDirectories: false)
        var metrics: [String: Any] = ["seed": 421, "count": count]
        func measure<T>(_ key: String, _ body: () throws -> T) rethrows -> T {
            let start = DispatchTime.now().uptimeNanoseconds
            let result = try body()
            metrics[key + "Ms"] = Double(DispatchTime.now().uptimeNanoseconds - start) / 1_000_000
            return result
        }
        let host = ObjectID()
        let terrain = MeshHandle.sinusoidGrid(quadsX: 32, quadsZ: 32, sizeX: 200, sizeZ: 200, amplitude: 1, seed: 421)
        var scene = DocumentSnapshot.makeEmpty(name: "Nested terrain")
        let root = scene.rootCollectionID
        let material = MaterialResource(name: "Canopy")
        scene.materials[material.id] = material
        scene.meshes[terrain.meshID] = terrain
        scene.meshNames[terrain.meshID] = "Terrain"
        scene.collections[root]?.objectIDs = [host]
        scene.objectOrder = [host]

        var graph = GeometryNodeGraph.makeForestPreset(seed: 421, count: 10, coverage: 1)
        guard let input = graph.nodes.first(where: { $0.kind == .groupInput }),
              let inner = graph.nodes.first(where: { $0.kind == .instanceOnPoints }),
              let edge = graph.links.firstIndex(where: { $0.fromNodeID == inner.id }) else { throw Failure("Preset changed") }
        // Ten trees per stand, 10k or 100k stands. Keep a single shared tree.
        let plane = GeometryNode(name: "Plot", kind: .primitiveGrid, parameters: ["width": .float(1.7), "depth": .float(1.7)])
        guard let toInner = graph.links.firstIndex(where: { $0.fromNodeID == input.id &&
            graph.nodes.first(where: { node in node.kind == .distributePointsOnFaces })?.id == $0.toNodeID }) else {
            throw Failure("Missing terrain input")
        }
        graph.links[toInner].fromNodeID = plane.id
        let scatter = GeometryNode(name: "Plots", kind: .distributePointsOnFaces,
            parameters: ["seed": .int(421), "count": .int(count/10)], fields: .scatter(seed: 421, coverage: 1))
        let outer = GeometryNode(name: "Stands", kind: .instanceOnPoints)
        let reflect = GeometryNode(name: "Reflect", kind: .transform, parameters: ["scale": .vec3(SIMD3(-1,1,1))])
        graph.nodes += [plane, scatter, outer, reflect]
        graph.links[edge].fromNodeID = outer.id
        graph.links += [
            .init(fromNodeID: input.id, fromSocket: "Geometry", toNodeID: scatter.id, toSocket: "Geometry"),
            .init(fromNodeID: scatter.id, fromSocket: "Points", toNodeID: outer.id, toSocket: "Points"),
            .init(fromNodeID: inner.id, fromSocket: "Geometry", toNodeID: reflect.id, toSocket: "Geometry"),
            .init(fromNodeID: reflect.id, fromSocket: "Geometry", toNodeID: outer.id, toSocket: "Instance")
        ]
        func publish() {
            let data = MeshObjectData(meshID: terrain.meshID, materialSlots: [material.id], geometryGraph: graph)
            scene.objects[host] = SceneObject(id: host, name: "Grove", collectionID: root, kind: .mesh(data))
            scene.revision += 1
        }
        publish()
        let url = out.appendingPathComponent("Terrain.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        scene = try PackageReader().read(at: url).snapshot
        let evaluator = SceneEvaluator()
        func solve(_ label: String, _ expected: Int) throws -> RenderPacket {
            let packet = measure(label) { evaluator.evaluate(snapshot: scene, frame: 0, quality: .full) }
            guard !packet.hasBlockingErrors, packet.stats.placementCount == expected,
                  packet.instanceBatches.count == 1, packet.meshes.count == 2 else {
                throw Failure("\(label) expected \(expected) placements, found \(packet.stats.placementCount). \(packet.diagnostics.prefix(2))")
            }
            return packet
        }
        var sampleID: UInt64 = 0
        var prototypeHash = ""
        do {
            let initial = try solve("initial", count)
            let batch = initial.instanceBatches[0]
            let pick = batch.placements[count/2]
            guard simd_determinant(pick.localMatrix) < 0, initial.placement(forPickID: pick.pickID) == pick,
                  Set(batch.placements.map(\.stableID)).count == count else { throw Failure("Placement identity mismatch") }
            sampleID = pick.stableID
            prototypeHash = batch.prototype.contentKey
            metrics["prototypeBytes"] = initial.stats.prototypeBytes
            metrics["placementBytes"] = initial.stats.placementBytes
            metrics["triangleCount"] = initial.stats.visibleTriangleCount
            metrics["sampleID"] = String(sampleID)
            metrics["samplePosition"] = [pick.localMatrix.columns.3.x, pick.localMatrix.columns.3.y, pick.localMatrix.columns.3.z]
        }
        scene.materials[material.id]?.metallicFactor = 0.3
        scene.revision += 1
        let shaded = try solve("material", count)
        guard shaded.stats.meshEvaluations == 0, shaded.stats.displayTriangulations == 0 else { throw Failure("Material rebuilt geometry") }
        try graph.editNode(scatter.id) { $0.fields = .scatter(seed: 421, coverage: 1, density: 0.75) }
        publish()
        let sparse = try solve("density", count * 3 / 4)
        guard sparse.instanceBatches[0].prototype.contentKey == prototypeHash,
              sparse.instanceBatches[0].placements[count/2].stableID == sampleID else { throw Failure("Density changed prototype or ID") }
        guard let crown = graph.nodes.first(where: { $0.name == "Crown height" }) else { throw Failure("Missing prototype driver") }
        try graph.editNode(crown.id) { $0.parameters["translation"] = .vec3(SIMD3(0,1.3,0)) }
        publish()
        let moved = try solve("prototype", count * 3 / 4)
        guard moved.instanceBatches[0].prototype.contentKey != prototypeHash,
              moved.instanceBatches[0].placements[count/2].stableID == sampleID else { throw Failure("Prototype edit invalidation") }
        try graph.insertRealization(start: 2, count: 16)
        publish()
        let partial = try solve("realize16", count * 3 / 4 - 16)
        guard let mapping = partial.realizedSources[host],
              mapping.map(\.stableID) == moved.instanceBatches[0].placements[2..<18].map(\.stableID) else {
            throw Failure("Identity mapping changed during realization")
        }
        metrics["peakBytes"] = BenchmarkFixtures.currentPeakFootprintBytes()
        let data = try JSONSerialization.data(withJSONObject: metrics, options: [.sortedKeys, .prettyPrinted])
        try data.write(to: out.appendingPathComponent("summary.json"), options: .withoutOverwriting)
        print(String(decoding: data, as: UTF8.self))
    }
}
