// Materialized scene evaluation including the display packet and a full downstream read.
import Foundation
import PolyCore
import PolyEvaluation

func grid(_ n: Int, _ id: MeshID, curved: Bool, height: Double = 0) throws -> MeshHandle {
    var points: [SIMD3<Double>] = []
    var indices: [UInt32] = []
    var uv: [SIMD2<Float>] = []
    for j in 0...n {
        for i in 0...n {
            let x = 2 * Double(i) / Double(n) - 1, z = 2 * Double(j) / Double(n) - 1
            let y = curved ? (x * x / 4 + z * z / 8) : (i == n/2 && j == n/2 ? height : 0)
            points.append(SIMD3(2 + x, y, z))
            if i == n || j == n { continue }
            let base = j * (n + 1) + i
            let shift: Float = curved && i >= n/2 ? 0.125 : 0
            for v in [base, base+n+1, base+n+2, base+1] {
                indices.append(UInt32(v))
                let u = Float(v % (n+1)) / Float(n)
                uv.append(SIMD2(u + shift, Float(v / (n+1)) / Float(n)))
            }
        }
    }
    return try MeshHandle.buildFromRaw(
        id: id, positions: points, faceCornerCounts: Array(repeating: 4, count: n*n),
        faceVertexIndices: indices, cornerUVs: uv
    ).get().mesh
}

func array(_ count: Int, _ step: Double) -> ModifierKind {
    .array(count: count, offset: SIMD3(step, 0, 0), rotationDegrees: .zero, scale: SIMD3(repeating: 1))
}

@inline(never) func read(_ mesh: MeshHandle) -> [Double] {
    var x = 0.0, y = 0.0, z = 0.0, squared = 0.0, u = 0.0, v = 0.0, squaredUV = 0.0
    for vertex in mesh.vertices {
        let p = vertex.position
        x += p.x; y += p.y; z += p.z
        squared += p.x*p.x + p.y*p.y + p.z*p.z
    }
    for corner in mesh.corners {
        let s = Double(corner.uv.x), t = Double(corner.uv.y)
        u += s; v += t; squaredUV += s*s + t*t
    }
    return [x, y, z, squared, u, v, squaredUV]
}

func run(_ n: Int, _ op: String, _ profile: String) throws {
    let curved = op == "STACK"
    let root = CollectionID(), id = MeshID()
    let sub = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true))
    var stack: [ModifierSpec]
    switch op {
    case "MIRROR": stack = [ModifierSpec(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false))]
    case "ARRAY": stack = [ModifierSpec(kind: array(4, 3))]
    case "SUBSURF": stack = [sub]
    default: stack = [ModifierSpec(kind: array(2, 3)), sub]
    }
    let object = SceneObject(name: "Grid", collectionID: root, kind: .mesh(MeshObjectData(meshID: id, modifiers: stack)))
    var scene = DocumentSnapshot(
        rootCollectionID: root,
        collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [object.id])],
        objects: [object.id: object], objectOrder: [object.id],
        meshes: [id: try grid(n, id, curved: curved)]
    )
    let evaluator = SceneEvaluator(mode: profile == "disabled" ? .reference : .incremental)
    let mid = scene.meshes[id]!.vertices[(n + 1) * (n + 1) / 2].id
    let lift = curved && ProcessInfo.processInfo.environment["W01_FOLD"] == "1" ? 0.125 : 1.0 / 64
    var shape = ShapeKey(name: "Lift", weight: 0, vertexDeltas: [mid: SIMD3(0, lift, 0)])
    for trial in -2..<9 {
        let edit = Double(trial + 3)
        let parameter = profile == "dirty" && curved
        let height = profile == "dirty" ? edit / 2048 : 0
        let replace = profile != "resident" && profile != "pose" && !parameter
        let candidate = replace ? try grid(n, id, curved: curved, height: height) : nil
        let start = DispatchTime.now().uptimeNanoseconds
        if profile == "pose" {
            shape.weight = edit / 16
            scene.objects[object.id]?.kind = .mesh(MeshObjectData(meshID: id, modifiers: stack, shapeKeys: [shape]))
            scene.revision += 1
        } else if let candidate {
            scene.meshes[id] = candidate
            scene.revision += 1
        } else if parameter {
            stack[0].kind = array(2, 3 + edit / 64)
            scene.objects[object.id]?.kind = .mesh(MeshObjectData(meshID: id, modifiers: stack))
            scene.revision += 1
        }
        let packet = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
        precondition(!packet.hasBlockingErrors && packet.meshes.count == 1)
        let published = packet.meshes.values.first!
        let result = published.meshHandle
        let triangles = published.displayMesh.indexCount / 3
        let ready = DispatchTime.now().uptimeNanoseconds
        let moments = read(result)
        let done = DispatchTime.now().uptimeNanoseconds
        let stats = packet.stats
        let counters = [stats.meshCacheHits, stats.displayCacheHits, stats.meshEvaluations, stats.displayTriangulations]
        print(n, op, profile, trial, ready-start, done-ready, result.vertexCount, result.faceCount, result.cornerCount, triangles,
              moments.map { String($0) }.joined(separator: ","), counters.map(String.init).joined(separator: ","), separator: ",")
    }
}

for size in CommandLine.arguments.dropFirst() {
    for op in ["MIRROR", "ARRAY", "SUBSURF", "STACK"] {
        for profile in (ProcessInfo.processInfo.environment["W01_POSE"] == "1" ? ["pose"] : ["disabled", "dirty", "resident"]) { try run(Int(size)!, op, profile) }
    }
}
