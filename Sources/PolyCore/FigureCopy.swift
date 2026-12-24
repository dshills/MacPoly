import Foundation
import simd

// A second figure from the first one.
//
// Two figures on one armature cannot stand apart, so a copy of an object that carries its armature gets an armature of its own,
// with the moves and the goals of hands and feet. Other objects on the same bones, such as clothes, share them on purpose:
// copied alone they stay on the armature they had, and copied together with the figure they go to the new one.
struct FigureCopies {
    struct Rig {
        var id: SkeletonID
        /// The first figure and its copy.
        var figure: ObjectID, copy: ObjectID
        var bones: [JointID: JointID], shapes: [ShapeKeyID: ShapeKeyID]
    }
    var rigs = [SkeletonID: Rig]()
    /// From the clips that move the first figures to those that move the copies.
    var clips = [ClipID: ClipID]()

    /// The figures whose own way is not copied.
    func ways(in source: DocumentSnapshot) -> Set<ObjectID> {
        Set(rigs.values.map(\.figure).filter { source.objects[$0]?.isAttachedToBone != true })
    }

    /// A bone of a copied figure becomes the same bone of the copy. Only the figure copied, or only what it holds, changes nothing.
    func link(_ old: BoneLink, objects copies: [ObjectID: ObjectID]) -> BoneLink? {
        let character = old.characterID.map { copies[$0] }
        if case .some(.none) = character { return nil }
        guard let rig = rigs[old.skeletonID], let joint = rig.bones[old.jointID] else {
            return character.map { BoneLink(skeletonID: old.skeletonID, jointID: old.jointID, characterID: $0) }
        }
        return BoneLink(skeletonID: rig.id, jointID: joint, characterID: character ?? nil)
    }
}

extension DocumentSnapshot {
    /// The armatures whose own figure is among the chosen objects, and the goals below those figures.
    func figures(among chosen: Set<ObjectID>) -> (rigs: [SkeletonID: ObjectID], goals: [ObjectID]) {
        var rigs = [SkeletonID: ObjectID](), goals = Set<ObjectID>()
        for (id, rig) in skeletons {
            guard let figure = rig.carrier?.objectID, chosen.contains(figure), objects[figure]?.kind.meshData?.skinBinding?.skeletonID == id else { continue }
            rigs[id] = figure
            goals.formUnion((rig.ikConstraints.flatMap(\.objectIDs) + rig.relations.compactMap(\.kind.objectID)).filter { objects[$0]?.parentID == figure })
        }
        return (rigs, objectOrder.filter(goals.contains))
    }

    /// Adds the armature of a copied figure. `copies` leads from the old objects to the new ones, which are already here.
    mutating func copyRig(_ old: SkeletonID, as new: SkeletonID, of figure: ObjectID, objects copies: [ObjectID: ObjectID], from scene: DocumentSnapshot) throws -> FigureCopies.Rig? {
        guard let source = scene.skeletons[old], let carrier = source.carrier, let copy = copies[figure], let name = objects[copy]?.name, let before = scene.objects[figure]?.name else { return nil }
        // A pose names bones and shapes by their own ids only, so two figures with the same ids would move together.
        let bones = Dictionary(uniqueKeysWithValues: source.joints.map { ($0.id, JointID()) })
        var shapes = [ShapeKeyID: ShapeKeyID]()
        if case .mesh(var data) = objects[copy]?.kind {
            data.shapeKeys = data.shapeKeys.map { key in
                let next = ShapeKey(name: key.name, weight: key.weight, vertexDeltas: key.vertexDeltas)
                shapes[key.id] = next.id
                return next
            }
            objects[copy]?.kind = .mesh(data)
        }
        var rig = try source.renaming(Dictionary(uniqueKeysWithValues: bones.map { ($0.key.rawValue, $0.value.rawValue) } + shapes.map { ($0.key.rawValue, $0.value.rawValue) })).copy(id: new)
        rig.name = Self.renamed(rig.name, from: before, to: name) ?? "\(name) \(rig.name)"
        rig.carrier = RigCarrier(objectID: copy, inverse: carrier.inverse)
        for i in rig.ikConstraints.indices {
            rig.ikConstraints[i].targetObjectID = rig.ikConstraints[i].targetObjectID.map { copies[$0] ?? $0 }
            rig.ikConstraints[i].poleObjectID = rig.ikConstraints[i].poleObjectID.map { copies[$0] ?? $0 }
        }
        if let relations = rig.rigAuthoring?.relations {
            rig.rigAuthoring?.relations = relations.map { relation in
                var next = relation
                switch relation.kind {
                case .dampedTrack(.object(let id), let axis): next.kind = .dampedTrack(target: .object(copies[id] ?? id), axis: axis)
                case .stretchTo(.object(let id), let keep): next.kind = .stretchTo(target: .object(copies[id] ?? id), keepVolume: keep)
                case .splineIK(let id, let length, let stretch, let twist): next.kind = .splineIK(curve: copies[id] ?? id, chainLength: length, stretch: stretch, twistDegrees: twist)
                default: break
                }
                return next
            }
        }
        skeletons[new] = rig
        return .init(id: new, figure: figure, copy: copy, bones: bones, shapes: shapes)
    }

    /// "Hero Walk" becomes "Hero.001 Walk".
    private static func renamed(_ title: String, from before: String, to name: String) -> String? {
        title == before || title.hasPrefix(before + " ") ? name + title.dropFirst(before.count) : nil
    }

    /// Adds the moves of the copied figures. A clip that moves several of them, such as a horse and its rider, stays one clip.
    mutating func copyMoves(of figures: inout FigureCopies, objects copies: [ObjectID: ObjectID], from source: DocumentSnapshot) {
        guard !figures.rigs.isEmpty else { return }
        let rigs = figures.rigs, shapes = Dictionary(rigs.values.map { ($0.figure, $0) }) { a, _ in a }
        // The way of a figure itself stays with the first one. Otherwise both would walk in the same place.
        // On a bone, its keys say how it sits there and where it got off, so they go along.
        let ways = figures.ways(in: source)
        func target(_ target: TrackTarget) -> TrackTarget? {
            switch target {
            case .jointTranslation(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointTranslation(new.id, $0) } }
            case .jointRotation(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointRotation(new.id, $0) } }
            case .jointScale(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointScale(new.id, $0) } }
            case .shapeKeyWeight(let id, let key): shapes[id].flatMap { new in new.shapes[key].map { .shapeKeyWeight(new.copy, $0) } }
            case .objectTranslation(let id) where !ways.contains(id): copies[id].map { .objectTranslation($0) }
            case .objectRotation(let id) where !ways.contains(id): copies[id].map { .objectRotation($0) }
            case .objectScale(let id) where !ways.contains(id): copies[id].map { .objectScale($0) }
            default: nil
            }
        }
        let names = objectOrder.compactMap { id -> (String, String)? in
            guard shapes[id] != nil, let old = source.objects[id]?.name, let new = copies[id].flatMap({ objects[$0]?.name }) else { return nil }
            return (old, new)
        }
        var titles = Set(clips.values.map(\.name))
        for clip in source.clips.values.sorted(by: { ($0.name, $0.id) < ($1.name, $1.id) }) {
            // A clip made of strips plays other clips, which are copied themselves.
            guard clip.action?.layers.isEmpty ?? true, clip.tracks.contains(where: { track in
                switch track.target {
                case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): rigs[rig] != nil
                case .shapeKeyWeight(let id, _): shapes[id] != nil
                default: false
                }
            }) else { continue }
            var tracks = [AnimationTrack](), channels = [ActionChannel]()
            for track in clip.tracks {
                guard let place = target(track.target) else { continue }
                // What stands beside the first one also keeps its keys beside it.
                let step = track.target.isTransformChannel ? copyStep(track.target.objectID, copies, from: source) : .zero
                let next = track.copied(to: place, channel: clip.action?.channels.first { $0.trackID == track.id }) { _ in step }
                tracks.append(next.track)
                if let channel = next.channel { channels.append(channel) }
            }
            var action = clip.action
            action?.tweakStripID = nil
            action?.channels = channels
            let base = names.lazy.compactMap { Self.renamed(clip.name, from: $0.0, to: $0.1) }.first ?? "\(names.first?.1 ?? "Copy") \(clip.name)"
            var title = base, number = 1
            while titles.contains(title) { title = base + String(format: ".%03d", number); number += 1 }
            titles.insert(title)
            let made = AnimationClip(name: title, fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame, tracks: tracks, action: action)
            clips[made.id] = made
            figures.clips[clip.id] = made.id
        }
        // Each copy goes on with what its first one is playing. Several that play one clip together get the one new clip.
        let shown = source.renderSettings.activeClipID.flatMap { source.clips[$0] }
        for (old, rig) in rigs {
            let playing = shown?.moves(old, in: source) == true ? shown?.id : source.skeletons[old]?.carrier?.clipID
            skeletons[rig.id]?.carrier?.clipID = playing.flatMap { figures.clips[$0] }
        }
    }

    /// How far a copy was moved from the first one, in the space of its parent.
    func copyStep(_ id: ObjectID, _ copies: [ObjectID: ObjectID], from source: DocumentSnapshot) -> SIMD3<Double> {
        guard let old = source.objects[id], let new = copies[id].flatMap({ objects[$0] }) else { return .zero }
        return new.transform.translation - old.transform.translation
    }
}

extension AnimationTrack {
    /// The same keys for another object, with ids of their own.
    func copied(to target: TrackTarget, channel: ActionChannel?, moved: (Int64) -> SIMD3<Double>) -> (track: AnimationTrack, channel: ActionChannel?) {
        var ids = [KeyID: KeyID]()
        let isPlace = if case .objectTranslation = target { true } else { false }
        let keys = keyframes.map { key in
            var value = key.value
            if isPlace, case .vec3(let place) = value { value = .vec3(place + moved(key.tick)) }
            let next = Keyframe(tick: key.tick, value: value, interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
            ids[key.id] = next.id
            return next
        }
        let track = AnimationTrack(target: target, keyframes: keys, extrapolation: extrapolation)
        return (track, channel?.copied(to: track.id, keys: ids))
    }
}

extension ActionChannel {
    func copied(to track: TrackID, keys ids: [KeyID: KeyID]) -> ActionChannel {
        var next = self
        next.trackID = track
        next.handles = handles.compactMap { handle in ids[handle.keyID].map { ActionHandle(keyID: $0, incoming: handle.incoming, outgoing: handle.outgoing) } }
        next.eases = eases?.compactMap { ease in
            var copy = ease
            guard let id = ids[ease.keyID] else { return nil }
            copy.keyID = id
            return copy
        }
        return next
    }
}

extension DocumentSnapshot {
    /// A copied scene whose figures have bones and shapes of their own. A pose names both by their ids alone, so a figure
    /// that comes to another project for the second time would move together with the first.
    func withNewBones(of figures: [SkeletonID: ObjectID]) throws -> DocumentSnapshot {
        var ids = [UUID: UUID](), result = self
        for (rig, figure) in figures {
            for joint in skeletons[rig]?.joints ?? [] { ids[joint.id.rawValue] = UUID() }
            for key in objects[figure]?.kind.meshData?.shapeKeys ?? [] { ids[key.id.rawValue] = UUID() }
        }
        for rig in figures.keys { result.skeletons[rig] = try skeletons[rig]?.renaming(ids) }
        for (id, object) in objects {
            if case .mesh(var data) = object.kind, figures.values.contains(id) {
                data.shapeKeys = data.shapeKeys.map { ShapeKey(id: ShapeKeyID(rawValue: ids[$0.id.rawValue] ?? $0.id.rawValue), name: $0.name, weight: $0.weight, vertexDeltas: $0.vertexDeltas) }
                result.objects[id]?.kind = .mesh(data)
            }
            if object.followsBone { result.objects[id]?.constraints = try JSONDecoder().decode([ObjectConstraint].self, from: LibraryCoding.data(object.constraints).renaming(ids)) }
        }
        for (id, clip) in clips { result.clips[id] = try JSONDecoder().decode(AnimationClip.self, from: LibraryCoding.data(clip).renaming(ids)) }
        result.propertyAnimation = try propertyAnimation.map { try JSONDecoder().decode(PropertyAnimation.self, from: LibraryCoding.data($0).renaming(ids)) }
        return result
    }

    /// A copy that got another place of its own still sits in the hand as the first one does.
    mutating func keepGrips(copies: [ObjectID: ObjectID], from source: DocumentSnapshot) throws {
        for (old, new) in copies {
            guard let original = source.objects[old], original.isAttachedToBone, let copy = objects[new], copy.transform != original.transform else { continue }
            let change: simd_double4x4 = original.transform.matrix * copy.transform.matrix.inverse
            for index in original.constraints.indices {
                guard var attachment = copy.constraints[index].kind.attachment else { continue }
                attachment.offset = try ChildOfInverse(affine: attachment.offset.matrix * change)
                objects[new]?.constraints[index].kind = .attachToBone(attachment)
            }
        }
    }
}

extension AnimatedChannel {
    var isPlace: Bool {
        switch self {
        case .locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ: true
        default: false
        }
    }
}

extension PropertyAnimation {
    /// The curves of second figures belong in their own clips, and name their own bones and shapes.
    func following(_ figures: FigureCopies) throws -> PropertyAnimation {
        var ids = [UUID: UUID]()
        for rig in figures.rigs.values {
            for (old, new) in rig.bones { ids[old.rawValue] = new.rawValue }
            for (old, new) in rig.shapes { ids[old.rawValue] = new.rawValue }
        }
        var result = try JSONDecoder().decode(PropertyAnimation.self, from: LibraryCoding.data(self).renaming(ids))
        let owners = Set(figures.rigs.values.flatMap { [$0.id.rawValue, $0.copy.rawValue] })
        result.curves = result.curves.map { curve in
            guard owners.contains(curve.target.owner), let clip = figures.clips[curve.clipID] else { return curve }
            return PropertyCurve(id: curve.id, clipID: clip, target: curve.target, keys: curve.keys, extrapolation: curve.extrapolation, channel: curve.channel)
        }
        return result
    }
}

private extension Data {
    /// Exchanges identities in coded values, in one pass.
    func renaming(_ ids: [UUID: UUID]) -> Data {
        guard !ids.isEmpty else { return self }
        var bytes = [UInt8](self), i = 8
        let dash = UInt8(ascii: "-")
        while i + 28 <= bytes.count {
            guard bytes[i] == dash, bytes[i + 5] == dash, bytes[i + 10] == dash, bytes[i + 15] == dash,
                  let id = UUID(uuidString: String(decoding: bytes[(i - 8)..<(i + 28)], as: UTF8.self)) else { i += 1; continue }
            if let new = ids[id] { bytes.replaceSubrange((i - 8)..<(i + 28), with: new.uuidString.utf8) }
            i += 28
        }
        return Data(bytes)
    }
}

private extension SkeletonResource {
    /// The same armature with other ids for its bones and the shapes they drive, wherever its settings name them.
    func renaming(_ ids: [UUID: UUID]) throws -> SkeletonResource {
        try JSONDecoder().decode(SkeletonResource.self, from: LibraryCoding.data(self).renaming(ids))
    }
}
