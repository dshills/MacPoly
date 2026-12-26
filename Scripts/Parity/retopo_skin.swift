/// Compare weight transfer on a fixed guided elbow. Build with -DBEFORE for the
/// manual Bind + Transfer workflow on a version without live Quad Remesh.
import Foundation
import simd
import PolyCore
import PolyEvaluation

func positions(_ m: MeshHandle) -> [SIMD3<Double>] {
    m.vertices.map { [$0.position.x, $0.position.y, $0.position.z] }
}
func polygons(_ m: MeshHandle) -> [[Int]] {
    let ids = Dictionary(uniqueKeysWithValues: m.vertices.enumerated().map { ($1.id, $0) })
    let corners = m.corners
    return m.faces.map { face in
        corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].map { ids[$0.vertexID]! }
    }
}
func measure<T>(_ action: () throws -> T) rethrows -> (T, Double) {
    let start = ContinuousClock.now
    let result = try action()
    let elapsed = (ContinuousClock.now - start).components
    return (result, Double(elapsed.seconds) * 1e3 + Double(elapsed.attoseconds) / 1e15)
}

guard CommandLine.arguments.count == 2 else {
    print("Usage  retopo_skin FOLDER")
    exit(2)
}
let output = URL(fileURLWithPath: CommandLine.arguments[1], isDirectory: true)
try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
let sides = 48, rows = 64, radius = 0.12
var points = [SIMD3<Double>](), corners = [UInt32]()
for row in 0...rows {
    for i in 0..<sides {
        let a = 2 * Double.pi * Double(i) / Double(sides)
        points.append([radius * cos(a), 2 * Double(row) / Double(rows), radius * sin(a)])
        if row == rows { continue }
        let v = row * sides + i, next = row * sides + (i + 1) % sides
        corners += [v, v + sides, next + sides, next].map { UInt32($0) }
    }
}
let sleeve = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: sides * rows),
                                         faceVertexIndices: corners).get().mesh
let source = sleeve.withMask(sleeve.vertices.map { abs($0.position.y - 1) < 0.25 ? 1 : 0 })!
var settings = QuadRemeshSettings(targetFaces: 1200)
settings.maskStrength = 1
settings.flowGuide = Array(points[(rows / 2 * sides)..<(rows / 2 * sides + sides)])
settings.flowGuide.append(settings.flowGuide[0])
let (mesh, remeshMS) = try measure { try source.quadRemesh(settings).mesh }
var rig = SkeletonResource.makeTwoBoneRig()
var skin = MeshSkinBinding(skeletonID: rig.id, useDualQuaternion: true)
for v in source.vertices {
    let t = Float(min(1, max(0, (v.position.y - 0.65) / 0.70)))
    skin.vertexWeights[v.id] = VertexSkinInfluence(jointIndices: [0, 1, 0, 0], weights: [1 - t, t, 0, 0])
}
var scene = DocumentSnapshot.makeEmpty()
let id = ObjectID()
scene.objects[id] = SceneObject(id: id, name: "Sleeve", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: source.meshID, skinBinding: skin)))
scene.objectOrder = [id]
scene.collections[scene.rootCollectionID]?.objectIDs = [id]
scene.meshes[source.meshID] = source
scene.skeletons[rig.id] = rig
let world = matrix_identity_double4x4

#if BEFORE
let mode = "manual"
@MainActor func bind() throws -> MeshSkinBinding {
    try MeshSkinBinding.computeAutomaticWeights(mesh: mesh, meshWorldMatrix: world, skeleton: rig, useDualQuaternion: true)
        .transferringWeights(from: skin, sourceMesh: source, sourceWorld: world, to: mesh, world: world, skeleton: rig)
}
#else
let mode = "auto"
@MainActor func bind() throws -> MeshSkinBinding {
    try QuadRemeshDestination.newObject.publication(for: mesh, objectID: id, in: scene).rig!.data.skinBinding!
}
#endif

var bound = try bind()
var times = [Double]()
for _ in 0..<9 {
    let (next, ms) = try measure { try bind() }
    precondition(next == bound)
    bound = next
    times.append(ms)
}
precondition(bound.weightReport(mesh: mesh, skeleton: rig).isValid)
var samples = [String: [[Double]]]()
var gaps = [String: Double]()
for angle in [30, 60, 90] {
    rig.poseOverrides[rig.joints[1].id] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [0, 0, 1], angleDegrees: Double(angle)))
    let solved = SkinningEvaluator.evaluateSkeleton(rig)
    @MainActor func bent(_ flat: MeshHandle, _ binding: MeshSkinBinding) -> MeshHandle {
        SkinningEvaluator.deformMesh(baseMesh: flat, meshWorldMatrix: world, shapeKeys: [],
            skinBinding: binding, evaluatedSkeleton: solved, pose: .init(), skeleton: rig)
    }
    let reference = try bent(source, skin).makeSurfaceIndex().get()
    let posed = bent(mesh, bound)
    precondition(posed.validate().isValid && posed.vertexCount == mesh.vertexCount)
    let p = positions(posed)
    gaps[String(angle)] = p.map { reference.nearest(to: $0)!.distance * 1000 }.max()!
    precondition(gaps[String(angle)]! < 5)
    samples[String(angle)] = p.map { [$0.x, $0.y, $0.z] }
}
let record: [String: Any] = [
    "source": positions(source).map { [$0.x, $0.y, $0.z] }, "sourceFaces": polygons(source),
    "weights": source.vertices.map { skin.vertexWeights[$0.id]!.weights.y },
    "cage": positions(mesh).map { [$0.x, $0.y, $0.z] }, "faces": polygons(mesh),
    "samples": samples, "mode": mode, "milliseconds": times, "medianMS": times.sorted()[4],
    "remeshMS": remeshMS, "referenceGapMM": gaps
]
try JSONSerialization.data(withJSONObject: record, options: .sortedKeys).write(to: output.appendingPathComponent(mode + ".json"))
print("\(mode) \(source.faceCount) → \(mesh.faceCount) faces · \(mesh.vertexCount) vertices · median \(times.sorted()[4]) ms · maximum gap in mm \(gaps)")
