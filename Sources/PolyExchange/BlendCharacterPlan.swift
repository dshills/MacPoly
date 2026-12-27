import Foundation
import PolyCore
import PolyEvaluation
import simd

extension BlendSavePlan {
    /// Compare the evaluated source with the reopened file before publishing.
    /// Object placement, skinning matrices and shape weights have to agree.
    func verifyCharacters(source: DocumentSnapshot, reopened check: DocumentSnapshot) throws {
        func fail(_ detail: String) -> ExchangeError { .invalidInput("\(detail) changed in Blender verification.") }
        let clip = motion?.clip
        let copy = check.renderSettings.activeClipID.flatMap { check.clips[$0] }
        if let stack = projection?.stack {
            guard let copy, check.clips.count == stack.addresses.count+1,
                  copy.fps == stack.clip.fps, copy.startFrame == stack.clip.startFrame,
                  copy.endFrame == stack.clip.endFrame,
                  copy.action?.layers.map({ $0.strips.count }) == stack.layers.map({ $0.strips.count }) else {
                throw fail("NLA layers or timing")
            }
        } else if let clip, let motion, !motion.isEmpty {
            guard check.clips.count == 1, let copy, copy.fps == clip.fps,
                  copy.startFrame == clip.startFrame, copy.endFrame == clip.endFrame else { throw fail("Animation timing") }
        }
        var objectsByName = [String:SceneObject](), rigs = [String:SkeletonResource]()
        for object in check.objects.values { objectsByName[object.name] = object }
        for rig in check.skeletons.values { rigs[rig.name] = rig }
        guard check.skeletons.count == armatures.count else { throw fail("The armature count") }
        try verifyStructure(objectsByName,rigs,check)
        // A sampled strip can leave and return to rest between every pair
        // of spot checks. Verify its full range even if projection lost all keys.
        let sampledStrips = clip?.action?.layers.contains { !$0.strips.isEmpty } == true
        let frames: AnySequence<Int>
        if let clip, sampledStrips {
            frames = AnySequence(clip.startFrame...clip.endFrame)
        } else {
            frames = AnySequence(Set(clip.map { [$0.startFrame,($0.startFrame+$0.endFrame)/2,$0.endFrame] } ?? [0]))
        }
        for frame in frames {
            try Task.checkCancellation()
            let before = AnimationEvaluator.evaluateWithDiagnostics(snapshot:source,clipID:clip?.id,frame:frame)
            let after = AnimationEvaluator.evaluateWithDiagnostics(snapshot:check,clipID:copy?.id,frame:frame)
            guard !before.hasErrors, let worlds = try? AnimationEvaluator.evaluatedWorldMatrices(snapshot:source,pose:before.pose) else {
                if sampledStrips { throw fail("Source evaluation at frame \(frame)") }
                continue
            }
            guard !after.hasErrors else { throw fail("Evaluation at frame \(frame)") }
            let copies = try AnimationEvaluator.evaluatedWorldMatrices(snapshot:check,pose:after.pose)
            func close(_ a: simd_double4x4, _ b: simd_double4x4) -> Bool {
                let size = (0..<3).map { simd_length(a[$0]) }.max() ?? 1
                // Positions far from the origin only get single-precision slack.
                return (0..<3).allSatisfy { simd_distance(a[$0],b[$0]) <= 2e-4*max(1,size) } &&
                    simd_distance(a[3],b[3]) <= 2e-4*max(1,size)+4e-6*simd_length(a[3])
            }
            for object in source.objects.values {
                guard let a = worlds[object.id], let other = objectsByName[object.name], let b = copies[other.id], close(a,b) else {
                    throw fail("Placement of \(object.name) at frame \(frame)")
                }
                guard sampledStrips else { continue }
                // The file stores exposed power and 36 mm equivalent focal length.
                if let light = object.kind.lightData, let power = before.pose.lightIntensities[object.id] {
                    let expected = power * light.shaping.gain * max(1,light.effectiveColor.max())
                    guard let saved = after.pose.lightIntensities[other.id],
                          abs(saved-expected) <= 1e-6*max(1,expected) else {
                        throw fail("Light power of \(object.name) at frame \(frame)")
                    }
                }
                if let camera = object.kind.cameraData, let mm = before.pose.cameraFocalLengths[object.id] {
                    let expected = camera.optics.fullFrameFocalLengthMM(mm,aspectRatio:source.renderSettings.aspectRatio)
                    guard let saved = after.pose.cameraFocalLengths[other.id],
                          abs(saved-expected) <= 1e-6*max(1,expected) else {
                        throw fail("Focal length of \(object.name) at frame \(frame)")
                    }
                }
            }
            for (rig,_,_) in armatures where rig.exact {
                guard let other = rigs[rig.dataName], let skeleton = source.skeletons[rig.skeleton.id] else { throw fail("Armature \(rig.dataName)") }
                let a = SkinningEvaluator.evaluateSkeleton(skeleton,pose:before.pose,objectWorldMatrices:worlds,curves:source.rigCurves)
                let b = SkinningEvaluator.evaluateSkeleton(other,pose:after.pose,objectWorldMatrices:copies)
                if a.failure != nil { continue }
                let joints = Dictionary(uniqueKeysWithValues:other.joints.map { ($0.name,$0) })
                for (i,joint) in skeleton.joints.enumerated() {
                    guard let twin = joints[rig.bones[i].name], let p = a.jointWorldMatrices[joint.id],
                          let q = b.jointWorldMatrices[twin.id] else { throw fail("Bone \(joint.name)") }
                    // Skinning matrices act on the bound mesh. Compare them at
                    // the bone so that a distant origin does not hide an error.
                    let rest = joint.inverseBindMatrix.inverse
                    guard close(p*joint.inverseBindMatrix*rest,q*twin.inverseBindMatrix*rest) else {
                        throw fail("Bone \(joint.name) at frame \(frame)")
                    }
                }
            }
            for id in shapeOwners.values {
                guard let object = source.objects[id], let mesh = object.kind.meshData,
                      let other = objectsByName[object.name]?.kind.meshData, other.shapeKeys.count == mesh.shapeKeys.count else {
                    throw fail("Shape keys on \(doc.objects[id]?.name ?? "")")
                }
                let rig = mesh.skinBinding.flatMap { source.skeletons[$0.skeletonID] }
                let solved = rig.map { SkinningEvaluator.evaluateSkeleton($0,pose:before.pose,objectWorldMatrices:worlds,curves:source.rigCurves) }
                let a = SkinningEvaluator.correctedWeights(shapeKeys:mesh.shapeKeys,skeleton:rig,evaluated:solved,pose:before.pose)
                for (value,key) in zip(zip(mesh.shapeKeys,a).map({ $0.limited($1) }),other.shapeKeys) {
                    guard abs(value-(after.pose.shapeKeyWeights[key.id] ?? key.weight)) <= 1e-4 else {
                        throw fail("Shape key \(key.name) on \(object.name) at frame \(frame)")
                    }
                }
            }
        }
    }

    /// Names, weights, deltas and constraints, independent of evaluation.
    private func verifyStructure(_ objects: [String:SceneObject], _ rigs: [String:SkeletonResource], _ check: DocumentSnapshot) throws {
        func fail(_ detail: String) -> ExchangeError { .invalidInput("\(detail) changed in Blender verification.") }
        for object in self.objects where projection?.helpers.contains(object.id) != true {
            guard let copy = objects[object.name] else { throw fail("Object \(object.name)") }
            guard copy.constraints.map(\.name) == object.constraints.map(\.name),
                  copy.constraints.map(\.enabled) == object.constraints.map(\.enabled),
                  copy.constraints.map(\.kind.displayName) == object.constraints.map(\.kind.displayName) else {
                throw fail("Constraints on \(object.name)")
            }
            guard let data = object.kind.meshData, let mesh = doc.meshes[data.meshID] else { continue }
            guard let other = copy.kind.meshData, let twin = check.meshes[other.meshID],
                  twin.vertexCount == mesh.vertexCount else { throw fail("The mesh of \(object.name)") }
            guard data.shapeKeys.map(\.name) == other.shapeKeys.map(\.name) else { throw fail("Shape keys on \(object.name)") }
            let origin = mesh.vertices.first.map { abs(SIMD3(pgVec3d:$0.position)).max() } ?? 0
            let ids = Array(zip(mesh.vertices.map(\.id),twin.vertices.map(\.id)))
            for (a,b) in zip(data.shapeKeys,other.shapeKeys) {
                for (p,q) in ids where simd_distance(a.vertexDeltas[p] ?? .zero,b.vertexDeltas[q] ?? .zero) >
                    1e-5*max(1,simd_length(a.vertexDeltas[p] ?? .zero)) + 1e-6*origin {
                    throw fail("Shape key \(a.name) on \(object.name)")
                }
            }
            guard let skin = data.skinBinding else { continue }
            guard let copy = other.skinBinding, let rig = armatures.first(where: { $0.rig.skeleton.id == skin.skeletonID })?.rig,
                  let bones = rigs[rig.dataName], copy.skeletonID == bones.id,
                  copy.useDualQuaternion == skin.useDualQuaternion else { throw fail("Skin on \(object.name)") }
            func named(_ item: VertexSkinInfluence?, _ names: [String]) -> [String:Float] {
                var result = [String:Float]()
                for (bone,share) in item?.shares ?? [] where names.indices.contains(Int(bone)) {
                    result[names[Int(bone)],default:0] += share
                }
                return result
            }
            let before = rig.bones.map(\.name), after = bones.joints.map(\.name)
            for (p,q) in ids {
                let a = named(skin.vertexWeights[p],before), b = named(copy.vertexWeights[q],after)
                guard Set(a.keys).union(b.keys).allSatisfy({ abs((a[$0] ?? 0)-(b[$0] ?? 0)) <= 1e-4 }) else {
                    throw fail("Vertex weights on \(object.name)")
                }
            }
        }
    }
}
