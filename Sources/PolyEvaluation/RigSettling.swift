import Foundation
import PolyCore
import simd

public extension DocumentSnapshot {
    /// The same scene with every carried armature written where it stands now, for files whose bones know no carrier.
    ///
    /// Rest pose, bind matrices, goals and the keys of root bones move to the place of the armature. Nothing looks different.
    /// Armatures that stand where they were made stay untouched, so scenes without a moved figure come back as they are.
    func settlingRigs() throws -> DocumentSnapshot {
        var result = self, places = [SkeletonID: simd_double4x4]()
        for (id, rig) in skeletons.sorted(by: { $0.key < $1.key }) {
            guard let carrier = rig.carrier, let matrix = rigPlace(of: rig) else { continue }
            let name = objects[carrier.objectID]?.name ?? rig.name
            guard let place = try? Transform.decompose(matrix: matrix), place.scale.min() > 0,
                  place.scale.max() - place.scale.min() < 1e-6 * place.scale.max() else {
                throw PolyCoreError.invalidOperation("‘\(name)’ is stretched or mirrored, and bones in a file cannot follow that. Give it the same size on all three axes.")
            }
            let size = place.scale.x, back = matrix.inverse
            func moved(_ t: Transform) -> Transform {
                Transform(translation: matrix.transformPoint(t.translation), rotation: (place.rotation * t.rotation).normalized() ?? t.rotation, scale: t.scale * size)
            }
            let roots = Set(rig.joints.filter { $0.parentJointID == nil }.map(\.id))
            var next = rig
            for i in next.joints.indices {
                if roots.contains(next.joints[i].id) { next.joints[i].restLocalTransform = moved(next.joints[i].restLocalTransform) }
                next.joints[i].inverseBindMatrix = next.joints[i].inverseBindMatrix * back
            }
            for joint in roots { next.poseOverrides[joint] = next.poseOverrides[joint].map(moved) }
            for i in next.ikConstraints.indices {
                next.ikConstraints[i].targetWorldPosition = matrix.transformPoint(next.ikConstraints[i].targetWorldPosition)
                next.ikConstraints[i].poleTargetPosition = next.ikConstraints[i].poleTargetPosition.map(matrix.transformPoint)
                next.ikConstraints[i].flatTurn = next.ikConstraints[i].flatTurn.map { (place.rotation * $0).normalized() ?? $0 }
            }
            if var settings = next.rigAuthoring {
                for i in settings.constraints.indices where settings.constraints[i].space == .world || settings.constraints[i].space == .parent && roots.contains(settings.constraints[i].jointID) {
                    settings.constraints[i].target = moved(settings.constraints[i].target)
                }
                for i in settings.correctives.indices where roots.contains(settings.correctives[i].jointID) {
                    settings.correctives[i].rotation = place.rotation * settings.correctives[i].rotation
                }
                next.rigAuthoring = settings
            }
            next.carrier?.inverse = try ChildOfInverse(targetWorld: worldMatrix(objectID: carrier.objectID))
            result.skeletons[id] = next
            places[id] = matrix

            for (clipID, clip) in clips {
                let targets = clip.actionTargets(in: self)
                guard roots.contains(where: { targets.contains(.jointTranslation(id, $0)) || targets.contains(.jointRotation(id, $0)) || targets.contains(.jointScale(id, $0)) }) else { continue }
                // Layers and curve effects cannot be moved key by key, so such a clip is sampled first.
                if clip.requiresActionBake, let still = result.clips[clipID], still == clip {
                    let baked = try AnimationEvaluator.bakedAction(snapshot: self, clipID: clipID)
                    var copy = clip
                    copy.tracks = baked.tracks
                    copy.action = baked.action
                    copy.setBlockHeels(baked.blockHeels ?? [])
                    result.clips[clipID] = copy
                }
                guard var tracks = result.clips[clipID]?.tracks else { continue }
                for t in tracks.indices {
                    func change(_ value: (KeyframeValue) -> KeyframeValue, slope: ([Double]) -> [Double]) {
                        for k in tracks[t].keyframes.indices {
                            tracks[t].keyframes[k].value = value(tracks[t].keyframes[k].value)
                            tracks[t].keyframes[k].inTangent = tracks[t].keyframes[k].inTangent.map(slope)
                            tracks[t].keyframes[k].outTangent = tracks[t].keyframes[k].outTangent.map(slope)
                        }
                    }
                    switch tracks[t].target {
                    case .jointTranslation(id, let joint) where roots.contains(joint):
                        change({ if case .vec3(let v) = $0 { .vec3(matrix.transformPoint(v)) } else { $0 } }, slope: {
                            guard $0.count == 3 else { return $0 }
                            let v = matrix.transformDirection([$0[0], $0[1], $0[2]])
                            return [v.x, v.y, v.z]
                        })
                    case .jointRotation(id, let joint) where roots.contains(joint):
                        change({ if case .quat(let q) = $0 { .quat(place.rotation * q) } else { $0 } }, slope: {
                            guard $0.count == 4 else { return $0 }
                            let q = place.rotation * Quatd(x: $0[0], y: $0[1], z: $0[2], w: $0[3])
                            return [q.x, q.y, q.z, q.w]
                        })
                    case .jointScale(id, let joint) where roots.contains(joint):
                        change({ if case .vec3(let v) = $0 { .vec3(v * size) } else { $0 } }, slope: { $0.map { $0 * size } })
                    default: break
                    }
                }
                result.clips[clipID]?.tracks = tracks
            }
        }
        // What block heels added to a goal is written in the space of the armature, which is the scene from now on. A foot below its shin turns as before.
        for (clipID, clip) in result.clips {
            guard var heels = clip.blockHeels, heels.contains(where: { places[$0.rig] != nil }) else { continue }
            for h in heels.indices {
                guard let matrix = places[heels[h].rig] else { continue }
                func moved(_ way: [Double]) -> [Double] {
                    guard way.count == 3 else { return way }
                    let v = matrix.transformDirection([way[0], way[1], way[2]])
                    return [v.x, v.y, v.z]
                }
                for i in heels[h].ways.indices {
                    heels[h].ways[i].change = moved(heels[h].ways[i].change)
                    heels[h].ways[i].slope = heels[h].ways[i].slope.map(moved)
                }
            }
            result.clips[clipID]?.setBlockHeels(heels)
        }
        return result
    }
}
