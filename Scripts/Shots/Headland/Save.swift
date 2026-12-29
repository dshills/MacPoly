let url = file("Saltwind.macpoly")
_ = try PackageWriter().write(snapshot: doc, to: url)
let reopened = try PackageReader().read(at: url).snapshot
print("Reopened", reopened.objects.count, reopened.meshCaches.count, reopened.clips[cid]!.tracks.count)
precondition(reopened.renderSettings.activeCameraID == cam && reopened.renderSettings.activeClipID == cid)
precondition(reopened.clips[cid]!.endFrame == end && reopened.clips[cid]!.fps == fps)
precondition(reopened.meshCaches.count == 7 && reopened.skeletons[rig.id] != nil)
for (id, cache) in reopened.meshCaches {
    precondition(cache.span.lowerBound == 0 && cache.span.upperBound >= Double(end) / Double(fps))
    precondition(cache.motion.digest == doc.meshCaches[id]?.motion.digest)
}
// Measure the native skin at the roots and tips in the head's frame.
func checkHair() throws {
    guard let hair = reopened.strandHair(on: bodyID), let data = reopened.objects[hair]?.kind.meshData,
        let mesh = reopened.meshes[data.meshID], let skin = data.skinBinding,
        let skeleton = reopened.skeletons[skin.skeletonID], reopened.meshCaches[hair] == nil,
        reopened.hair(on: bodyID).isEmpty else { throw PolyCoreError.invalidOperation("Missing native hair.") }
    let stride = 72
    let vertices = mesh.vertices
    precondition(vertices.count % stride == 0)
    var roots = [V](), tips = [V]()
    var rootError = 0.0, swing = 0.0
    for f in 0...end {
        let pose = AnimationEvaluator.evaluate(snapshot: reopened, clipID: cid, frame: f)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: reopened, pose: pose)
        let bones = SkinningEvaluator.evaluateSkeleton(skeleton, pose: pose, objectWorldMatrices: worlds)
        let inverse = (bones.jointWorldMatrices[human.head]! * bind[human.head]!.inverse).inverse
        let mats = skeleton.joints.map { inverse * bones.jointWorldMatrices[$0.id]! * $0.inverseBindMatrix }
        func sample(_ i: Int) -> V {
            let v = vertices[i]
            let p = V(pgVec3d: v.position)
            let w = skin.vertexWeights[v.id]!
            let a = mats[Int(w.jointIndices.x)].transformPoint(p)
            let b = mats[Int(w.jointIndices.y)].transformPoint(p)
            return a + (b-a) * Double(w.weights.y)
        }
        for i in 0..<(vertices.count / stride) {
            let root = sample(i * stride)
            let tip = sample((i + 1) * stride - 1)
            if f == 0 { roots.append(root); tips.append(tip) }
            rootError = max(rootError, simd_distance(roots[i], root))
            swing = max(swing, simd_distance(tips[i], tip))
        }
    }
    print("Strands", vertices.count / stride, "max root drift and tip travel in meters", rootError, swing)
    precondition(rootError < 1e-6)
}
try checkHair()
