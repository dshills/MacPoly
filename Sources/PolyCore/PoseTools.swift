import Foundation
import simd

/// New local transforms for some bones, and new places for some IK goals.
/// Nothing here touches rest transforms or bind matrices.
public struct PoseChange: Sendable, Equatable {
    public var bones: [JointID: Transform]
    /// Positions by IK constraint, in the armature's own space.
    public var goals: [UUID: SIMD3<Double>]
    /// Positions of the points that elbows and knees aim at, by IK constraint.
    public var poles: [UUID: SIMD3<Double>]
    public init(bones: [JointID: Transform] = [:], goals: [UUID: SIMD3<Double>] = [:], poles: [UUID: SIMD3<Double>] = [:]) {
        self.bones = bones
        self.goals = goals
        self.poles = poles
    }
    public var isEmpty: Bool { bones.isEmpty && goals.isEmpty && poles.isEmpty }
}

/// The pose is already what was asked for.
public struct PoseUnchanged: LocalizedError {
    public init() {}
    public var errorDescription: String? { "The bones are already in this pose." }
}

/// Where keys go when Auto Key is on.
public struct PoseKeyTarget: Sendable, Equatable {
    public let clipID: ClipID
    public let tick: Int64
    /// Nil keys all that changes.
    public var only: RecordedKeys?
    public init(clipID: ClipID, tick: Int64, only: RecordedKeys? = nil) {
        self.clipID = clipID
        self.tick = tick
        self.only = only
    }

    func records(_ target: TrackTarget) -> Bool { only?.targets.contains(target) ?? true }
}

extension RigJointPose {
    /// This pose for a bone on the other side. `source` and `target` are the rest matrices of both bones.
    fileprivate func mirrored(to target: JointNode, sourceRest: simd_double4x4, targetRest: simd_double4x4) -> RigJointPose {
        let a = Self.rotation(sourceRest), b = Self.rotation(targetRest)
        // Conjugate into armature space, reflect across X, and read it in the axes of the other bone.
        let world = a * rotation * a.inverse
        let flipped = b.inverse * Quatd(x: world.x, y: -world.y, z: -world.z, w: world.w) * b
        var move = a.rotate(translation)
        move.x = -move.x
        let axes = b.toMatrix3x3().transpose * simd_double3x3(diagonal: [-1, 1, 1]) * a.toMatrix3x3()
        let size = axes * simd_double3x3(diagonal: scale) * axes.transpose
        return RigJointPose(id: target.id, translation: b.inverse.rotate(move), rotation: flipped.normalized() ?? .identity,
                            scale: [size[0][0], size[1][1], size[2][2]])
    }

    private init(id: JointID, translation: SIMD3<Double>, rotation: Quatd, scale: SIMD3<Double>) {
        jointID = id
        self.translation = translation
        self.rotation = rotation
        self.scale = scale
    }

    private static func rotation(_ m: simd_double4x4) -> Quatd {
        let axis = { (k: Int) in SIMD3(m[k].x, m[k].y, m[k].z).normalized() ?? [k == 0 ? 1 : 0, k == 1 ? 1 : 0, k == 2 ? 1 : 0] }
        return Quatd.fromRotationMatrix(simd_double3x3(columns: (axis(0), axis(1), axis(2)))).normalized() ?? .identity
    }
}

public extension SkeletonResource {
    /// The working goal of each bone that has one. The last one listed decides, as in the solver.
    internal var activeGoals: [JointID: IKConstraint] {
        Dictionary(ikConstraints.filter { $0.weight > 0 }.map { ($0.endEffectorJointID, $0) }, uniquingKeysWith: { $1 })
    }

    /// Copies the pose of these bones, or of all bones. `current` holds what the artist sees when a clip is playing,
    /// and `goals` where the IK goals are then. A goal that follows an object is copied only when `goals` has it.
    func copiedPose(_ bones: Set<JointID>? = nil, current: [JointID: Transform] = [:], goals: [UUID: SIMD3<Double>] = [:],
                    name: String = "Copied Pose") throws -> RigPose {
        let chosen = joints.filter { bones?.contains($0.id) ?? true }
        guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation("Select the bones to copy.") }
        let active = activeGoals, rest = active.isEmpty ? [:] : restWorldMatrices()
        let places = chosen.compactMap { bone -> RigGoalPose? in
            guard let goal = active[bone.id], let home = rest[bone.id]?.transformPoint(.zero),
                  let point = goals[goal.id] ?? (goal.targetObjectID == nil ? goal.targetWorldPosition : nil) else { return nil }
            return RigGoalPose(jointID: bone.id, offset: point - home)
        }
        return RigPose(id: UUID(), name: name, joints: chosen.map {
            RigJointPose(current[$0.id] ?? poseOverrides[$0.id] ?? $0.restLocalTransform, relativeTo: $0)
        }, goals: places.isEmpty ? nil : places)
    }

    /// Positions for the goals of this armature that a pose of it holds.
    internal func goalPlaces(of pose: RigPose) -> [UUID: SIMD3<Double>] {
        guard let goals = pose.goals, !goals.isEmpty else { return [:] }
        let active = activeGoals, rest = restWorldMatrices()
        var result = [UUID: SIMD3<Double>]()
        for item in goals {
            if let goal = active[item.jointID], let home = rest[item.jointID]?.transformPoint(.zero) { result[goal.id] = home + item.offset }
        }
        return result
    }

    /// A pose for these bones, or for all bones it holds. A pose from another armature is matched by the names in `names`.
    /// `mirrored` swaps left and right. Bones on the center line are turned to the other side in place.
    func pasting(_ pose: RigPose, mirrored: Bool = false, bones: Set<JointID>? = nil,
                 names: [JointID: String] = [:]) throws -> PoseChange {
        let table = Dictionary(uniqueKeysWithValues: joints.map { ($0.id, $0) })
        let byName = Dictionary(grouping: joints, by: \.name)
        let pairs = mirrored ? mirroredBones() : [:]
        let worlds = restWorldMatrices(), active = activeGoals
        var change = PoseChange(), unpaired = [String]()
        func own(_ id: JointID) -> JointNode? {
            table[id] ?? names[id].flatMap { byName[$0] }.flatMap { $0.count == 1 ? $0[0] : nil }
        }
        for item in pose.goals ?? [] {
            guard let source = own(item.jointID), let id = mirrored ? pairs[source.id] : source.id, let goal = active[id],
                  bones.map({ $0.contains(source.id) || mirrored && $0.contains(id) }) ?? true,
                  let home = worlds[id]?.transformPoint(.zero) else { continue }
            change.goals[goal.id] = home + (mirrored ? [-item.offset.x, item.offset.y, item.offset.z] : item.offset)
        }
        for item in pose.joints {
            guard let source = own(item.jointID) else { continue }
            guard mirrored else {
                if bones?.contains(source.id) ?? true { change.bones[source.id] = item.applied(to: source) }
                continue
            }
            guard let id = pairs[source.id], let target = table[id], let a = worlds[source.id], let b = worlds[id] else {
                unpaired.append(source.name)
                continue
            }
            // Selecting either side names the pair.
            guard bones.map({ $0.contains(source.id) || $0.contains(id) }) ?? true else { continue }
            change.bones[id] = item.mirrored(to: target, sourceRest: a, targetRest: b).applied(to: target)
        }
        guard !change.bones.isEmpty else {
            throw PolyCoreError.invalidOperation(unpaired.isEmpty ? "The copied pose has none of these bones."
                : "No bone on the other side was found for \(unpaired.prefix(3).joined(separator: ", ")). Name the sides like “Hand.L” and “Hand.R”.")
        }
        return pinned(change)
    }

    /// Back to rest, for these bones or for all of them. Their IK goals return to where the bones rest.
    func resetting(_ bones: Set<JointID>? = nil) -> PoseChange {
        let active = activeGoals, rest = active.isEmpty ? [:] : restWorldMatrices()
        var change = PoseChange()
        for bone in joints where bones?.contains(bone.id) ?? true {
            change.bones[bone.id] = bone.restLocalTransform
            if let goal = active[bone.id] { change.goals[goal.id] = rest[bone.id]?.transformPoint(.zero) }
        }
        return change
    }

    /// Part of the way from `current` to a library pose.
    func blending(toward poseID: UUID, amount: Double, current: [JointID: Transform] = [:], goals: [UUID: SIMD3<Double>] = [:],
                  bones: Set<JointID>? = nil) throws -> PoseChange {
        guard let pose = rigAuthoring?.poses.first(where: { $0.id == poseID }) else { throw PolyCoreError.invalidOperation("Choose a saved pose.") }
        guard (0...1).contains(amount) else { throw PolyCoreError.invalidOperation("Blend between 0 and 1.") }
        let table = Dictionary(uniqueKeysWithValues: joints.map { ($0.id, $0) })
        var change = PoseChange()
        for item in pose.joints where bones?.contains(item.jointID) ?? true {
            guard let bone = table[item.jointID] else { continue }
            let from = current[bone.id] ?? poseOverrides[bone.id] ?? bone.restLocalTransform, to = item.applied(to: bone)
            change.bones[bone.id] = amount == 1 ? to : Transform(
                translation: from.translation + (to.translation - from.translation) * amount,
                rotation: Quatd.slerp(from.rotation, to.rotation, t: amount),
                scale: from.scale + (to.scale - from.scale) * amount)
        }
        let places = goalPlaces(of: pose)
        for goal in activeGoals.values where bones?.contains(goal.endEffectorJointID) ?? true {
            guard let to = places[goal.id], let from = goals[goal.id] ?? (goal.targetObjectID == nil ? goal.targetWorldPosition : nil) else { continue }
            change.goals[goal.id] = amount == 1 ? to : from + (to - from) * amount
        }
        guard !change.bones.isEmpty else { throw PolyCoreError.invalidOperation("The library pose has none of the selected bones.") }
        return pinned(change)
    }

    /// Connected heads stay on their parent's tail whatever a pose says.
    internal func pinned(_ change: PoseChange) -> PoseChange {
        var result = change
        for bone in joints where isConnected(bone.id) { result.bones[bone.id]?.translation = bone.restLocalTransform.translation }
        return result
    }
}

public extension DocumentSnapshot {
    /// Where the IK goals of an armature are now, in its own space. `objects` holds the evaluated world matrices of what is on screen.
    func goalPositions(of skeletonID: SkeletonID, objects: [ObjectID: simd_double4x4] = [:]) -> [UUID: SIMD3<Double>] {
        var result = [UUID: SIMD3<Double>]()
        let toRig = skeletons[skeletonID].flatMap { rigPlace(of: $0, objects: objects) }?.inverse
        for goal in skeletons[skeletonID]?.ikConstraints ?? [] {
            if let id = goal.targetObjectID {
                if self.objects[id] != nil { 
                    let point = (objects[id] ?? worldMatrix(objectID: id)).transformPoint(.zero)
                    result[goal.id] = toRig?.transformPoint(point) ?? point
                }
            } else { result[goal.id] = goal.targetWorldPosition }
        }
        return result
    }

    /// One undo step that applies a pose change and, with `keys`, records it.
    /// `current` holds the pose on screen, so only channels that really moved get keys, and `objects` the world
    /// matrices on screen before the change. With `keysUnchanged`, a bone that is already in place gets its key too. A keyed channel belongs to its clip: the pose without a clip stays.
    func poseCommand(_ change: PoseChange, skeletonID: SkeletonID, current: [JointID: Transform] = [:], objects placed: [ObjectID: simd_double4x4] = [:],
                     keys: PoseKeyTarget? = nil, keysUnchanged: Bool = false, activeClip: ClipID? = nil, label: String) throws -> DocumentCommand {
        guard let rig = skeletons[skeletonID] else { throw PolyCoreError.invalidOperation("Choose an armature.") }
        guard !change.isEmpty else { throw PolyCoreError.invalidOperation("Nothing changes in this pose.") }
        guard change.poles.isEmpty else { throw PolyCoreError.invalidOperation("The aim of an elbow or knee is keyed with whole poses.") }
        // A pose of the body lets hair and cloth go on swinging. Keys of their own would stop that, so only a pose of nothing else gives them any.
        var change = change
        if let keys, change.bones.count > 1 {
            let swinging = swingingBones(of: skeletonID, clipID: keys.clipID)
            if !swinging.isEmpty, !swinging.isSuperset(of: change.bones.keys) { change.bones = change.bones.filter { !swinging.contains($0.key) } }
        }
        let table = Dictionary(uniqueKeysWithValues: rig.joints.map { ($0.id, $0) })
        let animated = (activeClip ?? keys?.clipID).flatMap { clips[$0] }?.actionTargets(in: self) ?? []
        var next = rig, commands = [DocumentCommand](), inserts = [DocumentCommand]()
        func key(_ target: TrackTarget, _ value: KeyframeValue) {
            guard let keys, keys.records(target) else { return }
            inserts.append(.insertKeyframe(clipID: keys.clipID, target: target,
                                           keyframe: Keyframe(tick: keys.tick, value: value, interpolation: .linear), replaceExisting: true))
        }
        func refuseKeyed(_ target: TrackTarget, _ name: String) throws {
            guard keys?.records(target) != true, animated.contains(target) else { return }
            if let only = keys?.only { throw only.refusal(name) }
            throw PolyCoreError.invalidOperation("“\(name)” already has keys in this clip, so a pose without a key would not show. Turn on Auto Key.")
        }
        for (id, wanted) in change.bones.sorted(by: { $0.key < $1.key }) {
            guard let bone = table[id] else { throw PolyCoreError.invalidOperation("The pose refers to a missing bone.") }
            var value = try wanted.normalized()
            if rig.isConnected(id) { value.translation = bone.restLocalTransform.translation }
            let old = current[id] ?? rig.poseOverrides[id] ?? bone.restLocalTransform
            let turned = value.rotation.angularDistanceRadians(to: old.rotation) > 1e-9
            let moved = simd_distance(value.translation, old.translation) > 1e-12, sized = simd_distance(value.scale, old.scale) > 1e-12
            func wantsKey(_ target: TrackTarget) -> Bool { keysUnchanged && keys?.records(target) == true && animated.contains(target) }
            if turned || keysUnchanged && keys?.records(.jointRotation(rig.id, id)) == true { try refuseKeyed(.jointRotation(rig.id, id), bone.name); key(.jointRotation(rig.id, id), .quat(value.rotation)) }
            if moved || !rig.isConnected(id) && wantsKey(.jointTranslation(rig.id, id)) { try refuseKeyed(.jointTranslation(rig.id, id), bone.name); key(.jointTranslation(rig.id, id), .vec3(value.translation)) }
            if sized || wantsKey(.jointScale(rig.id, id)) { try refuseKeyed(.jointScale(rig.id, id), bone.name); key(.jointScale(rig.id, id), .vec3(value.scale)) }
            func stores(_ target: TrackTarget) -> Bool { keys?.records(target) != true }
            let turns = turned && stores(.jointRotation(rig.id, id)), moves = moved && stores(.jointTranslation(rig.id, id)), sizes = sized && stores(.jointScale(rig.id, id))
            guard turns || moves || sizes else { continue }
            var stored = rig.poseOverrides[id] ?? bone.restLocalTransform
            if turns { stored.rotation = value.rotation }
            if moves { stored.translation = value.translation }
            if sizes { stored.scale = value.scale }
            // A bone at rest needs no override, and resetting leaves no residue in the file.
            next.poseOverrides[id] = stored == (try? bone.restLocalTransform.normalized()) || stored == bone.restLocalTransform ? nil : stored
        }
        let before = goalPositions(of: skeletonID, objects: placed)
        let place = rigPlace(of: rig, objects: placed), carrier = rig.carrier.flatMap { objects[$0.objectID] == nil ? nil : $0 }
        for (id, point) in change.goals.sorted(by: { $0.key.uuidString < $1.key.uuidString }) {
            guard let index = next.ikConstraints.firstIndex(where: { $0.id == id }), point.isFinite else {
                throw PolyCoreError.invalidOperation("The IK goal is missing.")
            }
            let goal = next.ikConstraints[index]
            let holds = keysUnchanged && goal.targetObjectID.map { keys?.records(.objectTranslation($0)) == true } ?? false
            if let old = before[id], simd_distance(old, point) <= 1e-9, !holds { continue }
            if goal.targetObjectID == nil, let keys, keys.only?.newGoals ?? true {
                // A plain point cannot be keyed. Give the goal an object, as an animator would.
                let taken = Set(objects.values.map(\.name) + commands.compactMap { if case .addObject(let object, _, _) = $0 { return object.name }; return nil })
                let base = "\(goal.name) Goal"
                var name = base, number = 2
                while taken.contains(name) { name = "\(base) \(number)"; number += 1 }
                let object = SceneObject(name: name, collectionID: carrier.flatMap { objects[$0.objectID]?.collectionID } ?? rootCollectionID, parentID: carrier?.objectID,
                                         transform: Transform(translation: carrier.map { $0.inverse.matrix.transformPoint(goal.targetWorldPosition) } ?? goal.targetWorldPosition), renderVisible: false, kind: .empty)
                commands.append(.addObject(object: object))
                next.ikConstraints[index].targetObjectID = object.id
                inserts.append(.insertKeyframe(clipID: keys.clipID, target: .objectTranslation(object.id),
                                               keyframe: Keyframe(tick: keys.tick, value: .vec3(carrier.map { $0.inverse.matrix.transformPoint(point) } ?? point), interpolation: .linear), replaceExisting: true))
                continue
            }
            if let id = goal.targetObjectID {
                guard let object = objects[id] else { throw PolyCoreError.invalidOperation("The IK goal object is missing.") }
                try refuseKeyed(.objectTranslation(id), object.name)
                let parent = object.parentID.map { placed[$0] ?? worldMatrix(objectID: $0) } ?? matrix_identity_double4x4
                var transform = object.transform
                transform.translation = parent.inverse.transformPoint(place?.transformPoint(point) ?? point)
                if keys?.records(.objectTranslation(id)) != true { commands.append(.setTransform(objectID: id, transform: transform)) }
                key(.objectTranslation(id), .vec3(transform.translation))
            } else {
                next.ikConstraints[index].targetWorldPosition = point
            }
        }
        if next != rig { commands.append(.updateSkeleton(skeleton: next)) }
        commands += inserts
        guard !commands.isEmpty else { throw PoseUnchanged() }
        return .batch(commands: commands, label: label)
    }

    /// Keys at `tick` part of the way between the keys on both sides, for every track in `targets`.
    /// Zero repeats the key before, one repeats the key after.
    func inBetweenCommand(clipID: ClipID, tick: Int64, targets: Set<TrackTarget>, amount: Double) throws -> DocumentCommand {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        guard (0...1).contains(amount) else { throw PolyCoreError.invalidOperation("Set the in-between from 0 to 1.") }
        var commands = [DocumentCommand]()
        // What swings by itself follows the pose. A key by hand would stop it.
        for track in clip.tracks where targets.contains(track.target) && !track.isSwing {
            guard let before = track.keyframes.filter({ $0.tick < tick }).max(by: { $0.tick < $1.tick }),
                  let after = track.keyframes.filter({ $0.tick > tick }).min(by: { $0.tick < $1.tick }) else { continue }
            let value: KeyframeValue
            switch (before.value, after.value) {
            case (.scalar(let a), .scalar(let b)): value = .scalar(a + (b - a) * amount)
            case (.vec3(let a), .vec3(let b)): value = .vec3(a + (b - a) * amount)
            case (.quat(let a), .quat(let b)): value = .quat(Quatd.slerp(a, b, t: amount))
            default: continue
            }
            commands.append(.insertKeyframe(clipID: clipID, target: track.target,
                keyframe: Keyframe(tick: tick, value: value, interpolation: before.interpolation == .step ? .step : .linear), replaceExisting: true))
        }
        guard !commands.isEmpty else {
            throw PolyCoreError.invalidOperation("Move the playhead between two keys of the selected bones.")
        }
        return .batch(commands: commands, label: "Set In-Between")
    }
}
