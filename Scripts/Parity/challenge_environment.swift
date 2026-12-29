// CPU production challenge. See docs/CHALLENGE_ENVIRONMENT.md.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage

private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ reason: String) { description = reason }
}

private func require(_ condition: Bool, _ reason: String) throws {
    if !condition { throw Failure(reason) }
}

private func measure<T>(_ label: String, _ work: () throws -> T) rethrows -> T {
    let start = DispatchTime.now().uptimeNanoseconds
    let value = try work()
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    print(String(format: "%@ %.3f ms", label, ms))
    return value
}

// Use the saved terrain triangles directly. Recover the ground elevation from
// XZ barycentric coordinates without invoking the scatterer or the pick path.
private struct Ground {
    typealias V = SIMD3<Double>
    let a, b, c: V
    func supports(_ p: V) -> Bool {
        let u = b - a, v = c - a, d = p - a
        let det = u.x * v.z - u.z * v.x
        let x = (d.x * v.z - d.z * v.x) / det
        let y = (u.x * d.z - u.z * d.x) / det
        return x >= -1e-5 && y >= -1e-5 && x+y <= 1.00001 && abs(u.y*x + v.y*y - d.y) < 1e-5
    }
    static func woodland(_ mesh: MeshHandle) throws -> [Ground] {
        let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map {
            ($0.id, V($0.position.x, $0.position.y, $0.position.z))
        })
        let corners = mesh.corners
        return try mesh.faces.filter { $0.materialSlot == 1 }.map { face in
            try require(face.cornerCount == 3, "Expected a triangulated woodland")
            let i = Int(face.cornerStart)
            let p = (i...i+2).compactMap { points[corners[$0].vertexID] }
            try require(p.count == 3, "Missing vertex")
            return Ground(a: p[0], b: p[1], c: p[2])
        }
    }
}

@main private enum Environment {
    static func main() {
        do { try run() } catch {
            FileHandle.standardError.write(Data("Environment failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        guard CommandLine.arguments.count == 2 else { throw Failure("Pass a new output.macpoly path") }
        let target = URL(fileURLWithPath: CommandLine.arguments[1])
        try require(!FileManager.default.fileExists(atPath: target.path), "Choose a fresh output path")
        let source = URL(fileURLWithPath: "docs/milestones/P06-AutumnIsland.macpoly")
        let base = try measure("Open") { try PackageReader().read(at: source).snapshot }
        guard let host = base.objects.values.first(where: { $0.name == "Autumn Island" }),
              let data = host.kind.meshData, let terrain = base.meshes[data.meshID],
              let original = data.geometryGraph,
              let crown = original.nodes.firstIndex(where: { $0.name == "Crown" }),
              let scatter = original.nodes.firstIndex(where: { $0.name == "Scatter" }),
              data.materialSlots.count == 5, let barkID = data.materialSlots[4],
              var bark = base.materials[barkID], bark.name == "Bark" else {
            throw Failure("Autumn Island fixture changed")
        }
        let woodland = try Ground.woodland(terrain)
        let live = SceneEvaluator()
        func solve(_ label: String, _ scene: DocumentSnapshot, _ frame: Int, _ count: Int,
                   _ radius: Double, reference: Bool = false) throws -> [RenderPlacement] {
            let evaluator = reference ? SceneEvaluator(mode: .reference) : live
            let packet = measure(label) { evaluator.evaluate(snapshot: scene, frame: frame, quality: .full) }
            guard !packet.hasBlockingErrors, packet.instanceBatches.count == 1,
                  let batch = packet.instanceBatches.first, batch.prototype.objectID == host.id,
                  let mesh = packet.meshes[batch.prototype.contentKey]?.meshHandle else {
                throw Failure("\(label) invalid instance batch \(packet.diagnostics.prefix(2))")
            }
            let trees = batch.placements
            print("\(label) \(trees.count) instances, \(mesh.faceCount) prototype faces")
            try require(trees.count == count && Set(trees.map(\.stableID)).count == count, "\(label) count or IDs")
            try require(batch.prototype.materialSlots == data.materialSlots &&
                        packet.materials[barkID] == scene.materials[barkID] &&
                        Set(mesh.faces.map(\.materialSlot)) == [0,4], "\(label) material routing")
            let width = mesh.vertices.map { hypot($0.position.x, $0.position.z) }.max() ?? 0
            try require(abs(width-radius) < 1e-5, "\(label) expected radius \(radius), saw \(width)")
            return trees
        }

        let originalTrees = try solve("Cold", base, 0, 860, 0.43)
        try require(Set(originalTrees.map(\.color)).count == 733, "Tint stream changed")
        for tree in originalTrees {
            let m = tree.localMatrix.columns
            let root = SIMD3<Double>(Double(m.3.x), Double(m.3.y), Double(m.3.z))
            try require(woodland.contains { $0.supports(root) }, "Root off woodland at \(root)")
        }
        var graph = original
        graph.nodes[crown].parameters["radius"] = .float(0.62)
        func apply(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
            try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
        }
        let wider = try apply(.setGeometryGraph(objectID: host.id, graph: graph), to: base)
        let changed = try solve("Widen crowns", wider, 0, 860, 0.62)
        try require(changed == originalTrees, "Widening changed placements")
        bark.baseColorFactor = [0.4, 0.14, 0.05, 1]
        let painted = try apply(.updateMaterial(material: bark), to: wider)
        try require(painted.materials[barkID] == bark && bark != base.materials[barkID], "Bark edit was lost")
        let tinted = try solve("Change bark", painted, 0, 860, 0.62)
        try require(tinted == changed, "Bark changed placements")
        try graph.nodes[scatter].fields?.editSocket(id: "density", value: .float(0.73))
        let thinned = try apply(.setGeometryGraph(objectID: host.id, graph: graph), to: painted)
        // 860 attempts × (.73 + two .01 repeat steps + frame × .01).
        let thin = try solve("Thin", thinned, 0, 645, 0.62)
        let grown = try solve("Frame 10", thinned, 10, 731, 0.62)
        try require(originalTrees.starts(with: thin) && grown.starts(with: thin), "Existing trees changed")
        try measure("Save") { _ = try PackageWriter().write(snapshot: thinned, to: target) }
        let reopened = try measure("Reopen") { try PackageReader().read(at: target).snapshot }
        try require(!reopened.isReadOnly && reopened.semanticHash() == thinned.semanticHash(), "Round trip changed scene")
        let replay = try solve("Reopened frame 10", reopened, 10, 731, 0.62, reference: true)
        try require(replay == grown, "Fresh solve after reopen differs")

        // Select three consecutive trees, preserving every untouched identity.
        var few = graph
        try few.insertRealization(start: 2, count: 3)
        let selected = try measure("Realize three") {
            try GeometryNodeEvaluator.evaluate(graph: few, inputMesh: terrain).get()
        }
        guard selected.instanceSets.count == 1, let kept = selected.instanceSets.first else {
            throw Failure("Expected one shared tree after partial realization")
        }
        let survivors = Array(thin[..<2] + thin[5...])
        try require(kept.placements.map(\.stableID) == survivors.map(\.stableID) &&
                    selected.realizedSources.map(\.stableID) == thin[2..<5].map(\.stableID) &&
                    selected.mesh.faceCount == terrain.faceCount + 3 * 26, "Wrong trees realized")
        let transaction = try DocumentReducer.apply(command: .setGeometryGraph(objectID: host.id, graph: few),
                                                    to: reopened, selection: .init()).get()
        let partial = try solve("Edited graph", transaction.snapshot, 0, 642, 0.62)
        try require(partial.map(\.stableID) == survivors.map(\.stableID), "Edited graph changed survivors")
        let undone = transaction.inversePatch.previousSnapshot
        try require(undone.semanticHash() == reopened.semanticHash(), "Inverse changed scene")
        let recovered = try solve("Undo graph edit", undone, 0, 645, 0.62)
        try require(recovered == thin, "Undo did not restore the original set")

        // A separate stress variant puts a patch of tiny seedlings at each
        // outer location. Never bake or save a million trees into the artwork.
        guard let forest = original.nodes.first(where: { $0.name == "Forest" }),
              let edge = original.links.firstIndex(where: { $0.toNodeID == forest.id && $0.toSocket == "Instance" })
        else { throw Failure("Missing tree input") }
        var stress = original
        stress.nodes[scatter].parameters["count"] = .int(1000)
        let anchors = try apply(.setGeometryGraph(objectID: host.id, graph: stress), to: base)
        let parents = try solve("Seedling patches", anchors, 0, 1000, 0.43)
        func role(_ code: UInt8) -> NodeID {
            NodeID(rawValue: UUID(uuid: (65,85,84,85,77,78,64,0,128,0,0,0,0,0,0,code)))
        }
        let patch = GeometryNode(id: role(1), name: "Patch", kind: .primitiveCube, parameters: ["size": .vec3([0.4,0.001,0.4])])
        let points = GeometryNode(id: role(2), name: "Roots", kind: .distributePointsOnFaces, parameters: ["seed": .int(647)])
        let saplings = GeometryNode(id: role(3), name: "Seedlings", kind: .instanceOnPoints, parameters: [
            "minScale": .float(0.02), "maxScale": .float(0.02), "alignNormal": .bool(false)])
        let tree = stress.links[edge].fromNodeID
        stress.links[edge].fromNodeID = saplings.id
        stress.links += [
            NodeLink(fromNodeID: patch.id, fromSocket: "Geometry", toNodeID: points.id, toSocket: "Geometry"),
            NodeLink(fromNodeID: points.id, fromSocket: "Points", toNodeID: saplings.id, toSocket: "Points"),
            NodeLink(fromNodeID: tree, fromSocket: "Geometry", toNodeID: saplings.id, toSocket: "Instance")
        ]
        let roots = stress.nodes.count + 1
        stress.nodes += [patch, points, saplings]
        for n in [100, 1000] {
            stress.nodes[roots].parameters["count"] = .int(n)
            let scene = try apply(.setGeometryGraph(objectID: host.id, graph: stress), to: base)
            let copies = try solve("Nested \(n)", scene, 0, parents.count * n, 0.43)
            for (i, child) in copies.enumerated() {
                let parent = parents[i / n]
                let scale = simd_length(parent.localMatrix.columns.1)
                let radius = simd_distance(child.localMatrix.columns.3, parent.localMatrix.columns.3)
                try require(radius <= 0.283 * scale && child.color == parent.color &&
                            abs(simd_length(child.localMatrix.columns.1) - 0.02 * scale) < 1e-5,
                            "Incorrect parent, tint or scale for seedling \(i)")
            }
            if n == 100 {
                var revision = stress
                revision.nodes[crown].parameters["radius"] = .float(0.62)
                let wide = try apply(.setGeometryGraph(objectID: host.id, graph: revision), to: scene)
                let changed = try solve("100k prototype edit", wide, 0, copies.count, 0.62)
                let paint = try apply(.updateMaterial(material: bark), to: wide)
                let recolored = try solve("100k bark edit", paint, 0, copies.count, 0.62)
                try require(copies == changed && changed == recolored, "Nested placements changed on edit")
            }
        }
        stress.nodes[roots].parameters["count"] = .int(1001)
        guard case .failure(.geometryFailure(status: .limitExceeded, message: _, diagnostics: _)) =
                GeometryNodeEvaluator.evaluate(graph: stress, inputMesh: terrain) else {
            throw Failure("Expected limit refusal for 1,001,000 seedlings")
        }
        print("Refused 1,001,000 nested placements")
        var usage = rusage()
        try require(getrusage(RUSAGE_SELF, &usage) == 0, "Process memory unavailable")
        print("Peak resident bytes \(usage.ru_maxrss)")
    }
}
