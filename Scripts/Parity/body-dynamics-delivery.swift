// Use the Debug testable modules to compare the actual posed surfaces in a
// native Studio export and its GLB, including duplicated seam points.
import Foundation
import PolyCore
@testable import PolyEvaluation
import PolyExchange
import PolyStorage
import simd

let native = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
let glb = try GLBImporter.importGLB(data: Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))).snapshot
let rig = native.skeletons.values.first!
let driven = Set(rig.bodyDynamics!.map(\.joint))
let indices = rig.joints.indices.filter { driven.contains(rig.joints[$0].id) }.map { UInt16($0) }
typealias Point = SIMD3<Double>
typealias Match = (name: String, a: ObjectID, b: ObjectID, pairs: [(Int, Int)])
var matched = [Match]()
for id in native.objectOrder {
    guard let obj = native.objects[id], let data = obj.kind.meshData, let skin = data.skinBinding,
          let rest = native.meshes[data.meshID] else { continue }
    var lookup = [SIMD3<Float>: Int]()
    for (index, v) in rest.vertices.enumerated() {
        guard let pull = skin.vertexWeights[v.id], indices.contains(where: { pull.total(of: $0) > 0 }) else { continue }
        lookup[SIMD3<Float>(Point(pgVec3d: v.position))] = index
    }
    guard !lookup.isEmpty else { continue }
    let other = glb.objects.values.first { $0.name == obj.name && $0.kind.meshData != nil }!
    let mesh = glb.meshes[other.kind.meshData!.meshID]!
    var pairs = [(Int, Int)]()
    for (i, v) in mesh.vertices.enumerated() {
        if let j = lookup[SIMD3<Float>(Point(pgVec3d: v.position))] { pairs.append((j, i)) }
    }
    print(obj.name, "mobile", lookup.count, "visible matches including seams", pairs.count)
    if !pairs.isEmpty { matched.append((obj.name, id, other.id, pairs)) }
}
precondition(!matched.isEmpty)
@MainActor func surfaces(_ s: DocumentSnapshot, _ clip: AnimationClip, _ i: Int, copy: Bool) throws -> [[Point]] {
    let f = clip.startFrame + i / 2
    var tick = clip.tick(atFrame: f)
    if i % 2 != 0 { tick += (clip.tick(atFrame: f + 1) - tick) / 2 }
    let pose = AnimationEvaluator.evaluate(snapshot: s, clipID: clip.id, tick: tick)
    let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: s, pose: pose)
    let sk = s.skeletons.values.first!
    let bones = SkinningEvaluator.evaluateSkeleton(sk, pose: pose, objectWorldMatrices: worlds, curves: s.rigCurves)
    return matched.map { item in
        let id = copy ? item.b : item.a
        let mesh = SceneEvaluator.posedMesh(id, snapshot: s, pose: pose, quality: .full, matrices: worlds, skeletons: [sk.id: bones])!
        defer { withExtendedLifetime(mesh) {} }
        let vertices = mesh.vertices
        return item.pairs.map { pair in worlds[id]!.transformPoint(Point(pgVec3d: vertices[copy ? pair.1 : pair.0].position)) }
    }
}
var checked = 0
for clip in native.clips.values where clip.moves(rig.id, in: native) {
    let imported = glb.clips.values.first { $0.name == clip.name }!
    let last = ((clip.terminalKeyFrame ?? clip.endFrame) - clip.startFrame) * 2
    var worst = Array(repeating: 0.0, count: matched.count)
    for i in 0...last {
        let a = try surfaces(native, clip, i, copy: false)
        let b = try surfaces(glb, imported, i, copy: true)
        for j in matched.indices {
            for (p, q) in zip(a[j], b[j]) {
                worst[j] = max(worst[j], simd_distance(p,q) * 1000)
                checked += 1
            }
        }
    }
    print(clip.name, last + 1, "samples, maximum error (mm)", worst)
    precondition(worst.allSatisfy { $0 < 1 })
}
precondition(checked > 0)
print(checked, "point comparisons")
