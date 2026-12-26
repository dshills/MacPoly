// CPU preview and edit latency on a grid. Run via interactive_mesh.sh.
// Two warmups, then nine trials per invocation. The final hashes cover an in-plane
// edit, a warped edit, a single shape key, a dense pose and the sculpt snapshot.
import Foundation
import PolyCore
import PolyEvaluation
import simd

func grid(_ n: Int, _ id: MeshID, curved: Bool, height: Double = 0) throws -> MeshHandle {
    var points: [SIMD3<Double>] = []
    var indices: [UInt32] = []
    var uv: [SIMD2<Float>] = []
    for j in 0...n {
        for i in 0...n {
            let x = 2 * Double(i) / Double(n) - 1
            let z = 2 * Double(j) / Double(n) - 1
            let y = curved ? (x * x / 4 + z * z / 8) : (i == n / 2 && j == n / 2 ? height : 0)
            points.append(SIMD3(2 + x, y, z))
            if i == n || j == n { continue }
            let base = j * (n + 1) + i
            let shift: Float = curved && i >= n / 2 ? 0.125 : 0
            for v in [base, base + n + 1, base + n + 2, base + 1] {
                indices.append(UInt32(v))
                let u = Float(v % (n + 1)) / Float(n)
                uv.append(SIMD2(u + shift, Float(v / (n + 1)) / Float(n)))
            }
        }
    }
    return try MeshHandle.buildFromRaw(
        id: id, positions: points, faceCornerCounts: Array(repeating: 4, count: n * n),
        faceVertexIndices: indices, cornerUVs: uv
    ).get().mesh
}

func took<T>(_ op: String, _ round: Int, _ body: () throws -> T) rethrows -> T {
    let begin = DispatchTime.now().uptimeNanoseconds
    let v = try body()
    print(op, round, DispatchTime.now().uptimeNanoseconds - begin, separator: ",")
    return v
}
let n = Int(CommandLine.arguments[1])!
let id = MeshID(uuidString: "00000000-0000-0000-0000-000000000001")!
let sample = try grid(n, id, curved: false)
let mid = sample.vertices[sample.vertexCount / 2].id
let root = CollectionID()
let obj = SceneObject(name: "Grid", collectionID: root, kind: .mesh(MeshObjectData(meshID: id)))
var doc = DocumentSnapshot(
    rootCollectionID: root, collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [obj.id])],
    objects: [obj.id: obj], objectOrder: [obj.id], meshes: [id: sample])
let shape = SceneEvaluator()
var shapeKey = ShapeKey(name: "Bend", weight: 0, vertexDeltas: [mid: SIMD3(0, 0.01, 0)])
let draw = try SculptStroke(
    .mesh(try sample.commitTriangulate().get().mesh), brush: MultiresBrush(kind: .draw, radius: 0.10, strength: 0.02))
for round in -2..<9 {
    let high = Double(round + 3) / 2048
    var m = matrix_identity_double4x4
    var flat = matrix_identity_double4x4
    flat.columns.3.x = high / 4
    let plane = try took("planar", round) {
        try sample.transformVertices(vertexIDs: [mid], transform: flat, pivot: .zero).get().mesh
    }
    precondition(
        plane.vertexCount == sample.vertexCount
            && abs(plane.vertices[sample.vertexCount / 2].position.x - 2 - high / 4) < 1e-8)
    let planarImage = try took("planarPacket", round) { try plane.triangulateDisplay().get().displayMesh }
    precondition(planarImage.indexCount == 6 * n * n)
    m.columns.3.y = high
    let edited = try took("translate", round) {
        try sample.transformVertices(vertexIDs: [mid], transform: m, pivot: .zero).get().mesh
    }
    let raw = try grid(n, id, curved: false, height: high)
    let digest = took("hash", round) { raw.contentHashHex }
    precondition(
        digest.count == 64 && edited.vertexCount == sample.vertexCount
            && abs(edited.vertices[sample.vertexCount / 2].position.y - high) < 1e-8)
    let display = try took("display", round) { try edited.triangulateDisplay().get().displayMesh }
    precondition(display.indexCount == 6 * n * n)
    shapeKey.weight = Double(round + 3) / 16
    doc.objects[obj.id]?.kind = .mesh(MeshObjectData(meshID: id, shapeKeys: [shapeKey]))
    doc.revision += 1
    let animated = took("animate", round) { shape.evaluate(snapshot: doc, frame: round + 2, quality: .full) }
    precondition(animated.meshes.values.first!.meshHandle.vertexCount == sample.vertexCount)
    let published = animated.meshes.values.first!
    precondition(
        !animated.hasBlockingErrors && published.displayMesh.indexCount == 6 * n * n
            && abs(published.meshHandle.vertices[sample.vertexCount / 2].position.y - Double(round + 3) / 1600) < 1e-8)
    let skin = took("skin", round) {
        SkinningEvaluator.deformMesh(
            baseMesh: sample, meshWorldMatrix: matrix_identity_double4x4, shapeKeys: [shapeKey], skinBinding: nil,
            evaluatedSkeleton: nil, pose: .init())
    }
    let posed = try took("posedDisplay", round) { try skin.triangulateDisplay().get().displayMesh }
    precondition(
        abs(skin.vertices[sample.vertexCount / 2].position.y - Double(round + 3) / 1600) < 1e-8
            && posed.indexCount == 6 * n * n)
    let positions = skin.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }
    let moved = took("deform", round) { sample.deformed(to: positions)! }
    precondition(moved.vertexCount == sample.vertexCount)
    let allMoved = positions.map { $0 + SIMD3(high, 0, 0) }
    let dense = took("densePose", round) { sample.deformed(to: allMoved)! }
    precondition(abs(dense.vertices.last!.position.x - 3 - high) < 1e-8)
    let chosen = SIMD3(2.0 + 0.004 * Double(round), 0, 0)
    try took("sculpt", round) {
        try draw.dab(SculptSample(position: chosen, normal: [0, 1, 0], pressure: 1), view: [0, -1, 0])
    }
    let sculpted = try took("sculptPreview", round) { try draw.snapshot() }
    precondition(sculpted.vertexCount == sample.vertexCount)
    if round == 8 {
        for mesh in [plane, edited, animated.meshes.values.first!.meshHandle, dense, sculpted] {
            FileHandle.standardError.write(Data((mesh.contentHashHex + "\n").utf8))
        }
    }
}
_ = try draw.finish()
