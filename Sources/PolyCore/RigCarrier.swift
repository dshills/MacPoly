import Foundation
import simd

// Where an armature stands.
//
// The bones of an armature, the fixed points of its IK goals and the keys of its clips are written in the armature's own space.
// Without a carrier that space is the world, and the armature stays where it was made. With one, it goes along wherever the
// carrying object is moved, turned, resized or animated. Every armature solves in its own space and is placed in the world last.

/// The object that takes an armature along.
public struct RigCarrier: Sendable, Hashable, Codable {
    public var objectID: ObjectID
    /// The inverse of the object's world matrix at the moment it took the armature.
    public var inverse: ChildOfInverse
    /// The clip that the figure plays by itself, over and over, while the scene shows a clip without a part for its bones.
    /// It is the last one that was shown for this figure.
    public var clipID: ClipID?
    /// Ticks that this clip is ahead of the one on show, because that one has started again since Play was pressed. Never saved.
    var ahead: Int64 = 0

    private enum CodingKeys: String, CodingKey { case objectID, inverse, clipID }

    public init(objectID: ObjectID, inverse: ChildOfInverse = .identity, clipID: ClipID? = nil) {
        self.objectID = objectID
        self.inverse = inverse
        self.clipID = clipID
    }
}

extension ChildOfInverse {
    /// An affine matrix, with the last row that rounding may have disturbed set exactly.
    init(affine m: simd_double4x4) throws {
        try self.init(values: (0..<4).flatMap { [m[$0].x, m[$0].y, m[$0].z, $0 == 3 ? 1 : 0] })
    }
}

public extension SkeletonResource {
    /// From the armature's own space to the world, with the world matrices of the objects.
    /// Nil where both are the same: without a carrier, and while the carrier stands where it took the armature.
    func place(in objects: [ObjectID: simd_double4x4]) -> simd_double4x4? {
        guard let carrier, let world = objects[carrier.objectID] else { return nil }
        let place = world * carrier.inverse.matrix
        let off = (0..<4).map { simd_reduce_max(simd_abs(place[$0] - matrix_identity_double4x4[$0])) }.max() ?? 0
        return off < 1e-12 ? nil : place
    }
}

public extension AnimationClip {
    /// Whether the clip has keys for a bone of this armature. Clips made of strips play the keys of others.
    func moves(_ rig: SkeletonID, in scene: DocumentSnapshot) -> Bool {
        func isBone(_ target: TrackTarget) -> Bool {
            switch target {
            case .jointTranslation(rig, _), .jointRotation(rig, _), .jointScale(rig, _): true
            default: false
            }
        }
        guard action?.layers.isEmpty ?? true else { return actionTargets(in: scene).contains(where: isBone) }
        return tracks.contains { !$0.keyframes.isEmpty && isBone($0.target) }
    }
}

public extension DocumentSnapshot {
    /// What the other figures play by themselves while `shown` is on: every figure that it leaves alone, with its own last clip.
    func companions(of shown: AnimationClip) -> [(rig: SkeletonResource, clip: AnimationClip, ahead: Int64)] {
        var found = [(rig: SkeletonResource, clip: AnimationClip, ahead: Int64)]()
        for rig in skeletons.values {
            guard let carrier = rig.carrier, objects[carrier.objectID] != nil, let id = carrier.clipID, id != shown.id, let clip = clips[id],
                  !shown.moves(rig.id, in: self) else { continue }
            found.append((rig, clip, carrier.ahead))
        }
        return found.sorted { $0.rig.id < $1.rig.id }
    }

    /// The scene for one moment of playback. When the clip on show starts again after `ticks`, the other figures just go on.
    func goingOn(for ticks: Int64) -> DocumentSnapshot {
        guard ticks > 0, skeletons.values.contains(where: { $0.carrier?.clipID != nil }) else { return self }
        var result = self
        for id in skeletons.keys { result.skeletons[id]?.carrier?.ahead = ticks }
        return result
    }

    /// The scene as in the first pass of the clip on show, for everything that is worked out once and shown in every pass.
    func inFirstPass() -> DocumentSnapshot {
        guard skeletons.values.contains(where: { $0.carrier.map { $0.ahead != 0 } == true }) else { return self }
        var result = self
        for id in skeletons.keys { result.skeletons[id]?.carrier?.ahead = 0 }
        return result
    }

    /// The same scene where every clip moves only what it has keys for. Files hold their clips this way.
    func withoutCompanions() -> DocumentSnapshot {
        guard skeletons.values.contains(where: { $0.carrier?.clipID != nil }) else { return self }
        var result = self
        for id in skeletons.keys { result.skeletons[id]?.carrier?.clipID = nil }
        return result
    }

    /// Figures remember the clip that is shown for them.
    internal mutating func rememberClip(_ id: ClipID?) {
        guard let clip = id.flatMap({ clips[$0] }) else { return }
        for (key, rig) in skeletons where rig.carrier != nil && rig.carrier?.clipID != clip.id && clip.moves(key, in: self) { skeletons[key]?.carrier?.clipID = clip.id }
    }

    /// The first clip with keys for a figure is its own until another one is shown.
    internal mutating func offerClip(_ clip: AnimationClip, to rig: SkeletonID) {
        guard let carrier = skeletons[rig]?.carrier, carrier.clipID.flatMap({ clips[$0] }) == nil else { return }
        skeletons[rig]?.carrier?.clipID = clip.id
    }

    /// From the armature's own space to the world. `objects` holds the evaluated world matrices, where they are known.
    func rigPlace(of rig: SkeletonResource, objects placed: [ObjectID: simd_double4x4] = [:]) -> simd_double4x4? {
        guard let id = rig.carrier?.objectID, objects[id] != nil else { return nil }
        return rig.place(in: [id: placed[id] ?? worldMatrix(objectID: id)])
    }

    /// The world matrix of an object as the armature sees it, for comparing a mesh with bones at rest.
    func matrix(of id: ObjectID, asSeenBy rig: SkeletonResource, objects placed: [ObjectID: simd_double4x4] = [:]) -> simd_double4x4 {
        let world = placed[id] ?? worldMatrix(objectID: id)
        return rigPlace(of: rig, objects: placed).map { $0.inverse * world } ?? world
    }

    /// Keeps armatures where they are after an edit gave their carrier new axes without moving anything, such as Set Origin.
    internal mutating func keepRigs(on id: ObjectID, from old: simd_double4x4) throws {
        let change = worldMatrix(objectID: id).inverse * old
        var goals = Set<ObjectID>()
        for (key, rig) in skeletons {
            guard let carrier = rig.carrier, carrier.objectID == id else { continue }
            let inverse = try ChildOfInverse(affine: change * carrier.inverse.matrix)
            skeletons[key]?.carrier?.inverse = inverse
            goals.formUnion(rig.ikConstraints.flatMap(\.objectIDs).filter { objects[$0]?.parentID == id })
        }
        guard !goals.isEmpty else { return }
        // The keys of goals below the figure are measured from its axes.
        func slope(_ values: [Double]) -> [Double] {
            guard values.count == 3 else { return values }
            let v = change.transformDirection([values[0], values[1], values[2]])
            return [v.x, v.y, v.z]
        }
        for (key, clip) in clips {
            var tracks = clip.tracks, found = false
            for t in tracks.indices {
                guard case .objectTranslation(let goal) = tracks[t].target, goals.contains(goal) else { continue }
                found = true
                for k in tracks[t].keyframes.indices {
                    guard case .vec3(let v) = tracks[t].keyframes[k].value else { continue }
                    tracks[t].keyframes[k].value = .vec3(change.transformPoint(v))
                    tracks[t].keyframes[k].inTangent = tracks[t].keyframes[k].inTangent.map(slope)
                    tracks[t].keyframes[k].outTangent = tracks[t].keyframes[k].outTangent.map(slope)
                }
            }
            if found { clips[key]?.tracks = tracks }
        }
    }

    /// After objects were deleted, another mesh on the same bones takes over an armature they carried,
    /// and goals that went with the figure become fixed points where they were. `before` still has the objects.
    internal mutating func releaseRigs(from deleted: Set<ObjectID>, before: DocumentSnapshot) {
        for (key, rig) in skeletons {
            guard let carrier = rig.carrier else { continue }
            let place = before.rigPlace(of: rig) ?? matrix_identity_double4x4, own = place.inverse
            func spot(_ id: ObjectID) -> SIMD3<Double> { (own * before.worldMatrix(objectID: id)).transformPoint(.zero) }
            for i in rig.ikConstraints.indices {
                if let id = rig.ikConstraints[i].targetObjectID, deleted.contains(id) {
                    skeletons[key]?.ikConstraints[i].targetObjectID = nil
                    skeletons[key]?.ikConstraints[i].targetWorldPosition = spot(id)
                }
                if let id = rig.ikConstraints[i].poleObjectID, deleted.contains(id) {
                    skeletons[key]?.ikConstraints[i].poleObjectID = nil
                    skeletons[key]?.ikConstraints[i].poleTargetPosition = spot(id)
                }
            }
            guard deleted.contains(carrier.objectID) else { continue }
            let next = objects.values.filter { $0.kind.meshData?.skinBinding?.skeletonID == key }.map(\.id).min()
            let heir = next.flatMap { id in
                (try? ChildOfInverse(affine: worldMatrix(objectID: id).inverse * place)).map { RigCarrier(objectID: id, inverse: $0, clipID: carrier.clipID) }
            }
            skeletons[key]?.carrier = heir
        }
    }
}
