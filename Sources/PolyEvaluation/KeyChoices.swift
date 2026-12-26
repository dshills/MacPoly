import Foundation
import PolyCore
import simd

/// What Insert Keyframe works on: objects, or bones while an armature is posed.
public struct KeySelection: Sendable, Equatable {
    public var objects: [ObjectID]
    /// The armature whose bones are being posed. Nil while objects are selected.
    public var rig: SkeletonID?
    public var bones: Set<JointID>
    public init(objects: [ObjectID] = [], rig: SkeletonID? = nil, bones: Set<JointID> = []) { (self.objects, self.rig, self.bones) = (objects, rig, bones) }
}

public struct KeyChoiceResult: Sendable {
    public let command: DocumentCommand
    public let targets: [TrackTarget]
    /// Sliders and other properties that got a key as well.
    public var properties: [AnimatedPath] = []
    public var count: Int { targets.count + properties.count }
}

public extension DocumentSnapshot {
    /// The rotation, position and size of these bones, and the goals that pull them.
    func poseTargets(of rig: SkeletonResource, bones: Set<JointID>) -> [TrackTarget] {
        rig.joints.filter { bones.contains($0.id) }.flatMap { bone -> [TrackTarget] in
            [.jointRotation(rig.id, bone.id)] + (rig.isConnected(bone.id) ? [] : [.jointTranslation(rig.id, bone.id)]) + [.jointScale(rig.id, bone.id)]
        } + goalTargets(of: rig, bones: bones)
    }

    private func goalTargets(of rig: SkeletonResource, bones: Set<JointID>) -> [TrackTarget] {
        var seen = Set<ObjectID>()
        return rig.ikConstraints.filter { bones.contains($0.endEffectorJointID) }.flatMap(\.objectIDs).filter { objects[$0] != nil && seen.insert($0).inserted }.map { .objectTranslation($0) }
    }

    /// What every target holds in `pose`, before goals and constraints act on it. Targets that are gone are left out.
    func keyValues(of targets: some Sequence<TrackTarget>, in pose: EvaluatedPose) -> [TrackTarget: KeyframeValue] {
        var bones = [SkeletonID: [JointID: Transform]](), result = [TrackTarget: KeyframeValue]()
        func place(_ id: ObjectID) -> Transform? { pose.objectTransforms[id] ?? objects[id]?.transform }
        func bone(_ rig: SkeletonID, _ id: JointID) -> Transform? {
            if bones[rig] == nil { bones[rig] = skeletons[rig].map { PoseDrag.locals(of: $0, pose: pose) } ?? [:] }
            return bones[rig]?[id]
        }
        for target in targets {
            switch target {
            case .objectTranslation(let id): result[target] = place(id).map { .vec3($0.translation) }
            case .objectRotation(let id): result[target] = place(id).map { .quat($0.rotation) }
            case .objectScale(let id): result[target] = place(id).map { .vec3($0.scale) }
            case .jointTranslation(let rig, let id): result[target] = bone(rig, id).map { .vec3($0.translation) }
            case .jointRotation(let rig, let id): result[target] = bone(rig, id).map { .quat($0.rotation) }
            case .jointScale(let rig, let id): result[target] = bone(rig, id).map { .vec3($0.scale) }
            case .shapeKeyWeight(let object, let id):
                guard let key = objects[object]?.kind.meshData?.shapeKeys.first(where: { $0.id == id }) else { continue }
                // Face sliders add their part again when the keys play.
                result[target] = .scalar(pose.ownShapeWeights[id] ?? pose.shapeKeyWeights[id] ?? key.weight)
            case .lightIntensity(let id):
                guard let light = objects[id]?.kind.lightData else { continue }
                result[target] = .scalar(pose.lightIntensities[id] ?? light.intensity)
            case .cameraFocalLength(let id):
                guard objects[id]?.kind.cameraData != nil, let own = try? AnimatedPath(id.rawValue, .cameraFocalLength).defaultValue(in: self, custom: []) else { continue }
                result[target] = .scalar(pose.cameraFocalLengths[id] ?? own)
            }
        }
        return result
    }

    /// The armature that a choice about bones means: the one being posed, or the one of the first selected character.
    private func rig(for selection: KeySelection) -> SkeletonResource? {
        if let id = selection.rig { return skeletons[id] }
        return selection.objects.lazy.compactMap { self.objects[$0]?.kind.meshData?.skinBinding?.skeletonID }.first.flatMap { skeletons[$0] }
    }

    /// The meshes that a choice about shapes means.
    private func faces(for selection: KeySelection) -> [SceneObject] {
        let ids = selection.rig == nil ? selection.objects : objectOrder.filter { objects[$0]?.kind.meshData?.skinBinding?.skeletonID == selection.rig }
        return ids.compactMap { objects[$0] }.filter { $0.kind.meshData?.shapeKeys.isEmpty == false }
    }

    /// What a choice records for this selection. Refuses with what to do when that is nothing.
    func keyTargets(for choice: KeyChoice, selection: KeySelection, clipID: ClipID?, slot: ActionSlot? = nil) throws -> [TrackTarget] {
        func refuse(_ text: String) -> PolyCoreError { .invalidOperation(text) }
        let posed = selection.rig.flatMap { skeletons[$0] }
        guard selection.rig == nil || posed != nil else { throw refuse("The armature is no longer in the project.") }
        /// The chosen bones or objects, or the reason why there are none.
        func chosen(_ bones: (SkeletonResource, JointNode) -> TrackTarget?, _ object: (ObjectID) -> TrackTarget, goals: Bool, nothing: String) throws -> [TrackTarget] {
            if let posed {
                guard !selection.bones.isEmpty else { throw refuse("Click a bone to key it.") }
                let found = posed.joints.filter { selection.bones.contains($0.id) }.compactMap { bones(posed, $0) } + (goals ? goalTargets(of: posed, bones: selection.bones) : [])
                guard !found.isEmpty else { throw refuse(nothing) }
                return found
            }
            guard !selection.objects.isEmpty else { throw refuse("Select an object to insert a keyframe.") }
            return selection.objects.map(object)
        }
        switch choice {
        case .standard:
            if let posed {
                guard !selection.bones.isEmpty else { throw refuse("Click a bone to key it.") }
                return poseTargets(of: posed, bones: selection.bones)
            }
            guard !selection.objects.isEmpty else { throw refuse("Select an object to insert a keyframe.") }
            return selection.objects.flatMap { [.objectTranslation($0), .objectRotation($0), .objectScale($0)] }
        case .position:
            return try chosen({ $0.isConnected($1.id) ? nil : .jointTranslation($0.id, $1.id) }, { .objectTranslation($0) }, goals: true,
                              nothing: "These bones are connected to the ones above, so they only turn. Key Rotation instead.")
        case .rotation: return try chosen({ .jointRotation($0.id, $1.id) }, { .objectRotation($0) }, goals: false, nothing: "")
        case .scale: return try chosen({ .jointScale($0.id, $1.id) }, { .objectScale($0) }, goals: false, nothing: "")
        case .wholePose:
            guard let rig = rig(for: selection) else { throw refuse("Whole Pose needs a character. Select one, or start posing its bones.") }
            return poseTargets(of: rig, bones: Set(rig.joints.map(\.id)).subtracting(swingingBones(of: rig.id, clipID: clipID)))
        case .face:
            let found = faces(for: selection)
            guard !found.isEmpty else { throw refuse("Face needs an object with shape keys. Select one first.") }
            return found.flatMap { object in (object.kind.meshData?.shapeKeys ?? []).map { .shapeKeyWeight(object.id, $0.id) } }
        case .onlyKeyed:
            guard selection.rig != nil || !selection.objects.isEmpty else { throw refuse("Select an object to insert a keyframe.") }
            var wanted = Set<TrackTarget>(), owners = Set(selection.objects)
            if let posed {
                owners = []
                wanted = Set(poseTargets(of: posed, bones: selection.bones.isEmpty ? Set(posed.joints.map(\.id)) : selection.bones))
            } else if let rig = rig(for: selection) { wanted = Set(poseTargets(of: rig, bones: Set(rig.joints.map(\.id)))) }
            let keyed = (clipID.flatMap { clips[$0] }?.tracks ?? []).filter { !$0.keyframes.isEmpty && !$0.isSwing }.compactMap { slot == nil ? $0.target : slot?.remap($0.target) }
            let found = keyed.filter { target in
                guard holds(target) else { return false }
                switch target {
                case .jointTranslation, .jointRotation, .jointScale: return wanted.contains(target)
                default: return owners.contains(target.objectID) || wanted.contains(target)
                }
            }
            guard !found.isEmpty else { throw refuse("Nothing selected has keys in this animation yet. Pick another set for the first key.") }
            return found
        case .own(let id):
            guard let set = keySets.first(where: { $0.id == id }) else { throw refuse("That key set is no longer in the project. Pick another one.") }
            return set.targets
        }
    }

    /// Keys what a choice stands for, as it is in `pose`. A key that is there already keeps its easing and handles.
    /// `slot` is the object that a strip in hand drives, if it drives one.
    func keyCommand(for choice: KeyChoice, selection: KeySelection, clipID: ClipID, tick: Int64, pose: EvaluatedPose, slot: ActionSlot? = nil, except written: Set<TrackTarget> = []) throws -> KeyChoiceResult {
        if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
        // While something is being moved, a curve of its place would hold the old one.
        let properties = choice == .onlyKeyed && slot == nil ? keyedProperties(for: selection, clipID: clipID).filter { written.isEmpty || !$0.channel.isPlace } : []
        var targets: [TrackTarget]
        do { targets = try keyTargets(for: choice, selection: selection, clipID: clipID, slot: slot) } catch { if properties.isEmpty { throw error } else { targets = [] } }
        if let slot {
            guard targets.contains(where: { slot.source(of: $0) != nil }) else { throw PolyCoreError.invalidOperation("This strip drives one object. Select that object, or choose a strip without a target.") }
            targets.removeAll { slot.source(of: $0) == nil }
        }
        let values = keyValues(of: targets, in: pose), tracks = Dictionary((clips[clipID]?.tracks ?? []).map { ($0.target, $0) }) { first, _ in first }
        var keyed = [TrackTarget](), commands = [DocumentCommand]()
        for target in targets {
            guard let value = values[target] else { continue }
            let track = slot?.source(of: target) ?? target
            if written.contains(track) { continue }
            // Bones at their own size need no keys for it, unless size is what was asked for.
            if case .jointScale(let rig, let bone) = target, choice == .standard || choice == .wholePose, tracks[track] == nil, case .vec3(let size) = value,
               let rest = skeletons[rig]?.joints.first(where: { $0.id == bone })?.restLocalTransform.scale, simd_distance(size, rest) <= 1e-9 { continue }
            var key = tracks[track]?.keyframes.first { $0.tick == tick } ?? Keyframe(tick: tick, value: value, interpolation: .linear)
            key.value = value
            commands.append(.insertKeyframe(clipID: clipID, target: track, keyframe: key, replaceExisting: true))
            keyed.append(target)
        }
        if let more = try keying(properties, clipID: clipID, tick: tick, pose: pose) { commands.append(more) }
        guard !commands.isEmpty else { throw PolyCoreError.invalidOperation("There is nothing to key here.") }
        return KeyChoiceResult(command: .batch(commands: commands, label: choice == .standard ? "Insert Keyframe" : "Key \(name(of: choice))"), targets: keyed, properties: properties)
    }

    /// The name a person sees.
    func name(of choice: KeyChoice) -> String {
        if case .own(let id) = choice { return keySets.first { $0.id == id }?.name ?? "Missing Set" }
        return choice.title ?? "Whole Selection"
    }

    /// What a new set of this name would hold: exactly what `choice` records for the selection now.
    func keySet(named name: String, from choice: KeyChoice, selection: KeySelection, clipID: ClipID?, replacing id: UUID? = nil) throws -> KeySet {
        KeySet(id: id ?? UUID(), name: name, targets: try keyTargets(for: choice, selection: selection, clipID: clipID))
    }
}

private extension ActionSlot {
    /// Where the strip's own animation keeps what it plays on `channel`.
    func source(of channel: TrackTarget) -> TrackTarget? {
        guard channel.objectID == target else { return nil }
        switch channel {
        case .objectTranslation: return .objectTranslation(source)
        case .objectRotation: return .objectRotation(source)
        case .objectScale: return .objectScale(source)
        case .lightIntensity: return .lightIntensity(source)
        case .cameraFocalLength: return .cameraFocalLength(source)
        default: return nil
        }
    }
}
