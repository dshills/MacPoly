let url = file("Saltwind.macpoly")
_ = try PackageWriter().write(snapshot: doc, to: url)
let reopened = try PackageReader().read(at: url).snapshot
print("Reopened", reopened.objects.count, reopened.meshCaches.count, reopened.clips[cid]!.tracks.count)
precondition(reopened.renderSettings.activeCameraID == cam && reopened.renderSettings.activeClipID == cid)
precondition(reopened.clips[cid]!.endFrame == end && reopened.clips[cid]!.fps == fps)
precondition(reopened.meshCaches.count == 8 && reopened.skeletons[rig.id] != nil)
for (id, cache) in reopened.meshCaches {
    precondition(cache.span.lowerBound == 0 && cache.span.upperBound >= Double(end) / Double(fps))
    precondition(cache.motion.digest == doc.meshCaches[id]?.motion.digest)
}
// Check the stored geometry in head space, including full-frame cache quantization.
func checkHair() throws {
    guard let cap = reopened.objects.values.first(where: { $0.name == "Iona Hair" }),
        !cap.renderVisible, !cap.viewportVisible, let cache = reopened.meshCaches[hairID]
    else { throw PolyCoreError.invalidOperation("Unexpected Saltwind hair layers after reopening.") }
    let motion = cache.motion
    let stride = (scalpSegments + windSegments + 1) * 2
    precondition(motion.frameCount == end + 1 && motion.fps == Double(fps))
    precondition(motion.vertexCount % stride == 0)
    var roots = [V]()
    var tips = [V]()
    var rootError = 0.0
    var swing = 0.0
    for f in 0...end {
        let pose = AnimationEvaluator.evaluate(snapshot: reopened, clipID: cid, frame: f)
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: reopened, pose: pose)
        let bones = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: worlds)
            .jointWorldMatrices
        let inverse = (bones[human.head]! * bind[human.head]!.inverse).inverse
        let p = motion.positions(at: Double(f))
        func center(_ start: Int) -> V {
            let v = inverse * SIMD4(0.5 * (p[start] + p[start + 1]), 1)
            return V(v.x, v.y, v.z)
        }
        for i in 0..<(motion.vertexCount / stride) {
            let root = center(i * stride)
            let tip = center((i + 1) * stride - 2)
            if f == 0 {
                roots.append(root)
                tips.append(tip)
            }
            rootError = max(rootError, simd_distance(roots[i], root))
            swing = max(swing, simd_distance(tips[i], tip))
        }
    }
    print("Maximum root drift and tip travel from opening pose in meters", rootError, swing)
    precondition(rootError < 0.00005 && swing > 0.1)
}
try checkHair()
