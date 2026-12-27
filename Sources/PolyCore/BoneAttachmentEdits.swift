import Foundation
import simd

/// What a script asks of objects and bones.
public struct BoneAttachmentRequest: Sendable {
    public enum Action: String, Sendable, CaseIterable {
        case attach = "object.attachToBone", pickUp = "object.pickUp", letGo = "object.letGo", detach = "object.detachFromBone"
    }
    public var action: Action
    public var objectIDs: [ObjectID]
    public var skeletonID: SkeletonID?
    public var jointID: JointID?
    /// Moves the object onto the bone instead of leaving it where it is.
    public var movesOntoBone: Bool
    /// Lays the handle of the object into the closed hand.
    public var movesIntoHand = false
    public var clipID: ClipID?
    public var frame: Int

    @_spi(Automation) public init(action: Action, objectIDs: [ObjectID], skeletonID: SkeletonID? = nil,
                                  jointID: JointID? = nil, movesOntoBone: Bool, movesIntoHand: Bool = false,
                                  clipID: ClipID? = nil, frame: Int) {
        self.action = action
        self.objectIDs = objectIDs
        self.skeletonID = skeletonID
        self.jointID = jointID
        self.movesOntoBone = movesOntoBone
        self.movesIntoHand = movesIntoHand
        self.clipID = clipID
        self.frame = frame
    }
}

/// The finished result of attaching, detaching, picking up or letting go: everything that changes on the objects, in one step.
/// `BoneAttachmentMotion` works it out from the evaluated pose, and the reducer only checks and stores it.
public struct BoneAttachmentChange: Sendable, Hashable {
    public struct Placement: Sendable, Hashable {
        public var objectID: ObjectID
        public var constraints: [ObjectConstraint]
        public var transform: Transform
        public var parentID: ObjectID?

        public init(objectID: ObjectID, constraints: [ObjectConstraint], transform: Transform, parentID: ObjectID?) {
            self.objectID = objectID
            self.constraints = constraints
            self.transform = transform
            self.parentID = parentID
        }

        public init(_ object: SceneObject) {
            self.init(objectID: object.id, constraints: object.constraints, transform: object.transform, parentID: object.parentID)
        }
    }

    public var label: String
    public var placements: [Placement]
    /// Position, rotation and scale tracks of these objects, by clip. A track with a known ID is replaced, others are added.
    public var tracks: [ClipID: [AnimationTrack]] = [:]
    /// What a person should know about the result, such as an object that let go because its bone was deleted.
    public var notes: [String] = []
    /// All influence curves these objects have afterwards.
    public var influence: [PropertyCurve]

    public init(label: String, placements: [Placement], in scene: DocumentSnapshot) {
        self.label = label
        self.placements = placements
        influence = scene.influenceCurves(of: Set(placements.map(\.objectID)))
    }
}

extension DocumentSnapshot {
    func influenceCurves(of ids: Set<ObjectID>) -> [PropertyCurve] {
        propertyAnimation?.curves.filter { $0.target.channel == .constraintInfluence && ids.contains(ObjectID(rawValue: $0.target.owner)) } ?? []
    }

    mutating func apply(_ change: BoneAttachmentChange) throws {
        let ids = Set(change.placements.map(\.objectID))
        guard !ids.isEmpty, ids.count == change.placements.count else {
            throw PolyCoreError.invalidOperation("Choose an object to attach or detach.")
        }
        for placement in change.placements {
            guard var object = objects[placement.objectID] else { throw PolyCoreError.objectNotFound(placement.objectID) }
            guard !effectiveLocked(objectID: object.id) else { throw PolyCoreError.objectLocked(object.id) }
            if let parent = placement.parentID, parent != object.parentID {
                guard objects[parent] != nil else { throw PolyCoreError.objectNotFound(parent) }
                guard !isAncestor(object.id, of: parent) else { throw PolyCoreError.hierarchyCycle(objectID: object.id, proposedParentID: parent) }
            }
            do { try placement.transform.validate() } catch let error as TransformError { throw PolyCoreError.invalidTransform(error) }
            object.constraints = placement.constraints
            object.transform = placement.transform
            object.parentID = placement.parentID
            objects[object.id] = object
        }
        for (clipID, tracks) in change.tracks {
            guard var clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
            if let reason = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(reason) }
            for track in tracks {
                guard track.target.isTransformChannel, ids.contains(track.target.objectID),
                      track.keyframes.allSatisfy({ $0.value.isFinite && $0.value.matches(target: track.target) }) else {
                    throw PolyCoreError.invalidAnimationParameter("These keys do not belong to the attached object.")
                }
                if let at = clip.tracks.firstIndex(where: { $0.id == track.id }) { clip.tracks[at] = track } else { clip.tracks.append(track) }
                // Handles and eases belong to keys that may be gone now.
                if let at = clip.action?.channels.firstIndex(where: { $0.trackID == track.id }) { clip.action?.channels[at].prune(to: track.keyframes) }
            }
            clips[clipID] = clip
        }
        guard change.influence.allSatisfy({ $0.target.channel == .constraintInfluence && ids.contains(ObjectID(rawValue: $0.target.owner)) }) else {
            throw PolyCoreError.invalidAnimationParameter("These influence keys do not belong to the attached object.")
        }
        for curve in change.influence {
            if let reason = keyEditRefusal(clipID: curve.clipID) { throw PolyCoreError.invalidOperation(reason) }
        }
        if propertyAnimation != nil || !change.influence.isEmpty {
            var animation = propertyAnimation ?? PropertyAnimation()
            let known = Set(change.placements.flatMap { $0.constraints.map(\.id) })
            func isOurs(_ path: AnimatedPath) -> Bool { path.channel == .constraintInfluence && ids.contains(ObjectID(rawValue: path.owner)) }
            animation.curves = animation.curves.filter { !isOurs($0.target) } + change.influence
            animation.drivers.removeAll { isOurs($0.target) && !($0.target.element.map(known.contains) ?? false) }
            propertyAnimation = animation.isEmpty ? nil : animation
        }
    }

    /// What a copy of these objects would be missing: the constraints on bones of characters that are not copied, and those characters.
    /// Clothes without the figure that carries their bones miss it too.
    public func leftBehind(by ids: [ObjectID]) -> (lost: [ObjectID: Set<UUID>], characters: [ObjectID]) {
        let copied = objectSubtrees(rootedAt: Set(ids.filter { objects[$0] != nil }))
        var lost = [ObjectID: Set<UUID>](), characters = Set<ObjectID>()
        for id in copied {
            guard let object = objects[id] else { continue }
            for constraint in object.constraints {
                for link in constraint.links {
                    guard let character = link.characterID ?? skeletons[link.skeletonID]?.carrier?.objectID, !copied.contains(character) else { continue }
                    lost[id, default: []].insert(constraint.id)
                    characters.insert(character)
                }
            }
            if let figure = object.kind.meshData?.skinBinding.flatMap({ skeletons[$0.skeletonID]?.carrier?.objectID }), !copied.contains(figure), objects[figure] != nil {
                characters.insert(figure)
            }
        }
        return (lost, characters.sorted())
    }

    /// A model that leaves without its character stands on its own, at the place it had when it was attached.
    mutating func releaseFromCharacters(outside target: AssetTarget) -> [String] {
        guard usesBoneAttachments else { return [] }
        let own: Set<ObjectID>
        switch target.kind {
        case .object: own = objectSubtrees(rootedAt: [ObjectID(target.id)])
        case .collection: own = Set(objects.values.filter { isCollection($0.collectionID, inside: CollectionID(target.id)) }.map(\.id))
        case .nodes:
            // Only what the nodes read comes along. The object that wears them stays behind, so nothing can hold on to it.
            let host = geometryGraphHost(NodeGraphID(rawValue: target.id))
            let read = host.flatMap { objects[$0]?.kind.meshData?.geometryGraph }.map { geometryDependencies(of: $0) } ?? []
            own = read.filter { $0 != host }
        case .group:
            let groups = GeometryNodeGraph(groups: geometryGroupSource()).groupsNeeded(by: NodeGroupID(rawValue: target.id))
            own = geometryDependencies(of: GeometryNodeGraph(using: groups))
        case .pose:
            let rig = savedPose(target.id)?.rig.id
            own = Set(objects.values.filter { rig != nil && $0.kind.meshData?.skinBinding?.skeletonID == rig }.map(\.id))
        case .material, .world: return []
        }
        var notes = [String](), gone = Set<UUID>()
        for id in objects.keys.sorted() {
            guard let object = objects[id] else { continue }
            let lost = object.constraints.filter { constraint in
                constraint.links.contains { !($0.characterID.map(own.contains) ?? false) }
            }
            guard !lost.isEmpty else { continue }
            gone.formUnion(lost.map(\.id))
            objects[id]?.constraints.removeAll { constraint in lost.contains { $0.id == constraint.id } }
            if own.contains(id) { notes.append("“\(object.name)” comes without its character, so it no longer follows a bone.") }
        }
        func isGone(_ path: AnimatedPath) -> Bool { path.channel == .constraintInfluence && path.element.map(gone.contains) == true }
        propertyAnimation?.curves.removeAll { isGone($0.target) }
        propertyAnimation?.drivers.removeAll { driver in isGone(driver.target) || driver.variables.values.contains(where: isGone) }
        if propertyAnimation?.isEmpty == true { propertyAnimation = nil }
        return notes
    }

    /// Copies of an attached object and its character belong to each other. The copy keeps the place it had on the
    /// character, which already carries the distance between the two. A copy without the character stays on the bone it had.
    mutating func linkAttachments(copies: [ObjectID: ObjectID], figures: FigureCopies, from source: DocumentSnapshot) throws {
        for old in source.objectOrder {
            guard let new = copies[old], let original = source.objects[old], original.followsBone, let placed = objects[new]?.transform.matrix else { continue }
            var joins = false, rules = [UUID: UUID]()
            for (index, constraint) in original.constraints.enumerated() {
                guard !constraint.links.isEmpty else { continue }
                rules[constraint.id] = objects[new]?.constraints[index].id
                guard let bone = constraint.bone else {
                    // Each part of a mix goes to the copy when its character was copied too.
                    guard constraint.links.contains(where: { figures.link($0, objects: copies) != nil }) else { continue }
                    joins = true
                    if let moved = objects[new]?.constraints[index].mappingBones({ figures.link($0, objects: copies) ?? $0 }) { objects[new]?.constraints[index] = moved }
                    continue
                }
                guard let link = figures.link(bone, objects: copies) else { continue }
                joins = true
                if var attachment = constraint.kind.attachment {
                    attachment.bone = link
                    attachment.offset = try ChildOfInverse(affine: attachment.offset.matrix * original.transform.matrix * placed.inverse)
                    objects[new]?.constraints[index].kind = .attachToBone(attachment)
                } else {
                    objects[new]?.constraints[index].targetBone = link
                }
            }
            copyCues(of: original, to: new, rules: rules, clips: joins ? figures.clips : [:], step: copyStep(old, copies, from: source), joins: joins, from: source)
        }
    }

    /// Picking up and letting go are keys. Without them, a copy would be held always or never.
    private mutating func copyCues(of old: SceneObject, to new: ObjectID, rules: [UUID: UUID], clips own: [ClipID: ClipID], step: SIMD3<Double>, joins: Bool,
                                   from source: DocumentSnapshot) {
        let cues = source.influenceCurves(of: [old.id]).filter { $0.target.element.map { rules[$0] != nil } == true }
        guard !cues.isEmpty else { return }
        for cue in cues {
            guard let element = cue.target.element.flatMap({ rules[$0] }) else { continue }
            var ids = [KeyID: KeyID]()
            let keys = cue.keys.map { key in
                let next = Keyframe(tick: key.tick, value: key.value, interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
                ids[key.id] = next.id
                return next
            }
            let id = TrackID()
            propertyAnimation?.curves.append(PropertyCurve(id: id, clipID: own[cue.clipID] ?? cue.clipID, target: AnimatedPath(new.rawValue, .constraintInfluence, element: element),
                                                           keys: keys, extrapolation: cue.extrapolation, channel: cue.channel?.copied(to: id, keys: ids)))
        }
        // A clip of the copies has the object's own keys already. In a clip that both share, they are added beside the first ones.
        for id in Set(cues.map(\.clipID)).sorted() where own[id] == nil {
            guard let clip = source.clips[id] else { continue }
            let tracks = clip.tracks.filter { $0.target.isTransformChannel && $0.target.objectID == old.id && !$0.keyframes.isEmpty }
            let steps = joins ? [] : Self.dropSteps(step, of: old, tracks: tracks, cues: cues.filter { $0.clipID == id })
            for track in tracks {
                let target: TrackTarget = switch track.target {
                case .objectTranslation: .objectTranslation(new)
                case .objectRotation: .objectRotation(new)
                default: .objectScale(new)
                }
                let next = track.copied(to: target, channel: clip.action?.channels.first { $0.trackID == track.id }) { tick in steps.last { $0.tick <= tick }?.step ?? step }
                clips[id]?.tracks.append(next.track)
                if let channel = next.channel { clips[id]?.action?.channels.append(channel) }
            }
        }
    }

    /// Beside the first one in the same hand, a copy lies in the direction that the hand has turned to when both are let go.
    /// The keys before and after the drop tell that turn.
    private static func dropSteps(_ step: SIMD3<Double>, of object: SceneObject, tracks: [AnimationTrack], cues: [PropertyCurve]) -> [(tick: Int64, step: SIMD3<Double>)] {
        let holds = Set(object.constraints.filter { $0.kind.attachment != nil }.map(\.id))
        let drops = Set(cues.filter { $0.target.element.map(holds.contains) == true }.flatMap { cue in
            zip(cue.keys, cue.keys.dropFirst()).filter { $0.value != .scalar(0) && $1.value == .scalar(0) }.map { $1.tick }
        }).sorted()
        func place(_ isBefore: (Int64) -> Bool) -> simd_double4x4 {
            var result = object.transform
            for track in tracks {
                guard let value = track.keyframes.filter({ isBefore($0.tick) }).max(by: { $0.tick < $1.tick })?.value else { continue }
                switch (track.target, value) {
                case (.objectTranslation, .vec3(let v)): result.translation = v
                case (.objectScale, .vec3(let v)): result.scale = v
                case (.objectRotation, .quat(let q)): result.rotation = q
                default: break
                }
            }
            return result.matrix
        }
        var step = step
        return drops.map { tick in
            step = (place { $0 <= tick } * place { $0 < tick }.inverse).transformDirection(step)
            return (tick, step)
        }
    }
}

public extension ChildOfInverse {
    /// The matrix itself, not its inverse. Only rounding is taken off the last row.
    init(affine m: simd_double4x4) throws {
        guard m.isFinite, abs(m[0].w) < 1e-9, abs(m[1].w) < 1e-9, abs(m[2].w) < 1e-9, abs(m[3].w - 1) < 1e-9 else {
            throw PolyCoreError.invalidOperation("The bone or the object has no usable size here. Check that neither is flattened to nothing.")
        }
        try self.init(values: (0..<4).flatMap { [m[$0].x, m[$0].y, m[$0].z, $0 == 3 ? 1 : 0] })
    }
}

extension SceneObject {
    /// The object's place relative to another parent. Every bone that holds it gets the difference, so its grip stays exactly as it was.
    mutating func rebase(to next: Transform) throws {
        guard next != transform else { return }
        let change = transform.matrix * next.matrix.inverse
        for index in constraints.indices {
            guard var attachment = constraints[index].kind.attachment else { continue }
            attachment.offset = try ChildOfInverse(affine: attachment.offset.matrix * change)
            constraints[index].kind = .attachToBone(attachment)
        }
        transform = next
    }

    /// Why it cannot go under another parent while its place has keys.
    var keyedParentProblem: PolyCoreError {
        guard isAttachedToBone else { return .animatedReparentNotSupported(id) }
        return .invalidOperation("“\(name)” has keys for its place, because it is picked up or let go. Under another object it would jump. Remove those keys first, or leave it where it is in the list.")
    }
}

extension DocumentSnapshot {
    /// Says that a character cannot go under what it holds, before anything about shapes that would slant.
    func checkParents(_ parents: [ObjectID: ObjectID]) throws {
        guard usesBoneAttachments else { return }
        var trial = self
        for (id, parent) in parents { trial.objects[id]?.parentID = parent }
        try trial.validateBoneAttachments()
    }
}
