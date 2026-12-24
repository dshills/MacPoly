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
    public var clipID: ClipID?
    public var frame: Int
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

    /// A model that leaves without its character stands on its own, at the place it had when it was attached.
    mutating func releaseFromCharacters(outside target: AssetTarget) -> [String] {
        guard usesBoneAttachments else { return [] }
        let own: Set<ObjectID>
        switch target.kind {
        case .object: own = objectSubtrees(rootedAt: [ObjectID(target.id)])
        case .collection: own = Set(objects.values.filter { isCollection($0.collectionID, inside: CollectionID(target.id)) }.map(\.id))
        case .material, .world: return []
        }
        var notes = [String](), gone = Set<UUID>()
        for id in objects.keys.sorted() {
            guard let object = objects[id] else { continue }
            let lost = object.constraints.filter { constraint in
                constraint.bone.map { !($0.characterID.map(own.contains) ?? false) } == true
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
    /// character, which already carries the distance between the two.
    mutating func linkAttachments(copies: [ObjectID: ObjectID], from source: DocumentSnapshot) throws {
        for (old, new) in copies {
            guard let original = source.objects[old], original.followsBone else { continue }
            for index in original.constraints.indices {
                if let character = original.constraints[index].targetBone?.characterID.flatMap({ copies[$0] }) { objects[new]?.constraints[index].targetBone?.characterID = character }
            }
            guard let placed = objects[new]?.transform.matrix else { continue }
            for index in original.constraints.indices {
                guard var attachment = original.constraints[index].kind.attachment,
                      let character = attachment.bone.characterID.flatMap({ copies[$0] }) else { continue }
                attachment.bone.characterID = character
                attachment.offset = try ChildOfInverse(affine: attachment.offset.matrix * original.transform.matrix * placed.inverse)
                objects[new]?.constraints[index].kind = .attachToBone(attachment)
            }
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
