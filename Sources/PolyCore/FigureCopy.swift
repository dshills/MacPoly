import Foundation
import simd

// A second figure from the first one.
//
// Two figures on one armature cannot stand apart, so a copy of an object that carries its armature gets an armature of its own,
// with the moves and the goals of hands and feet, and with everything that the figure wears and holds.
// Other objects on the same bones, such as clothes, share them on purpose: copied alone they stay on the armature they had.
struct FigureCopies {
    struct Rig {
        var id: SkeletonID
        /// The first figure and its copy.
        var figure: ObjectID, copy: ObjectID
        var bones: [JointID: JointID]
    }
    /// The shapes and sliders of a mesh on copied bones: the body itself, or a head of its own.
    struct Face {
        var copy: ObjectID
        var shapes: [ShapeKeyID: ShapeKeyID], sliders: [UUID: UUID]

        /// A slider or shape of the first face, on the copy.
        func path(_ old: AnimatedPath) -> AnimatedPath? {
            let element = old.channel.isFaceControl ? old.element.flatMap { sliders[$0] }
                : old.channel == .shapeWeight ? old.element.flatMap { shapes[ShapeKeyID(rawValue: $0)]?.rawValue } : nil
            return element.map { AnimatedPath(copy.rawValue, old.channel, element: $0, key: old.key) }
        }
    }
    var rigs = [SkeletonID: Rig]()
    var faces = [ObjectID: Face]()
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
    /// The armatures whose own figure is among the chosen objects.
    func figures(among chosen: Set<ObjectID>) -> [SkeletonID: ObjectID] {
        skeletons.compactMapValues { rig in
            rig.carrier.map(\.objectID).flatMap { chosen.contains($0) && objects[$0]?.kind.meshData?.skinBinding?.skeletonID == rig.id ? $0 : nil }
        }
    }

    /// What goes along when these objects are copied, and which of them it belongs to: all that hangs from a figure, all that
    /// bends with its bones, such as clothes and hair, and what is attached to them, such as a sword or a rider with a sword.
    /// What also goes to the hand of somebody who is not copied stays with both.
    func companions(of chosen: [ObjectID]) -> [ObjectID: ObjectID] {
        var leaders = Dictionary(chosen.filter { objects[$0] != nil }.map { ($0, $0) }) { a, _ in a }
        guard !figures(among: Set(leaders.keys)).isEmpty else { return [:] }
        var children = [ObjectID: [ObjectID]](), skins = [SkeletonID: [ObjectID]](), held = [(id: ObjectID, by: Set<ObjectID>)]()
        for id in objectOrder {
            guard let object = objects[id] else { continue }
            if let parent = object.parentID { children[parent, default: []].append(id) }
            if let rig = object.kind.meshData?.skinBinding?.skeletonID { skins[rig, default: []].append(id) }
            let holders = object.constraints.compactMap(\.kind.attachment).map { $0.bone.characterID ?? skeletons[$0.bone.skeletonID]?.carrier?.objectID }
            if !holders.isEmpty, !holders.contains(nil) { held.append((id, Set(holders.compactMap { $0 }))) }
        }
        let rigs = figures(among: Set(objects.keys)).reduce(into: [ObjectID: SkeletonID]()) { $0[$1.value] = $1.key }
        var open = chosen.filter { rigs[$0] != nil }
        func add(_ id: ObjectID, _ leader: ObjectID?) {
            guard leaders[id] == nil, let leader else { return }
            leaders[id] = leader
            open.append(id)
        }
        while true {
            while let id = open.popLast() {
                for child in children[id] ?? [] { add(child, leaders[id]) }
                for skin in rigs[id].flatMap({ skins[$0] }) ?? [] { add(skin, leaders[id]) }
            }
            for thing in held where thing.by.allSatisfy({ leaders[$0] != nil }) { add(thing.id, thing.by.min().flatMap { leaders[$0] }) }
            if open.isEmpty { break }
        }
        return leaders.filter { $0.key != $0.value }
    }

    /// The chosen objects, and after them what goes along with the figures among them.
    public func withCompanions(_ chosen: [ObjectID]) -> [ObjectID] {
        let more = companions(of: chosen)
        return more.isEmpty ? chosen : chosen + objectOrder.filter { more[$0] != nil }
    }

    /// Adds the armature of a copied figure, whose objects are already here. `ns` knows every old and new identity,
    /// also those of bones and shapes, because a pose names these by nothing else.
    mutating func copyRig(_ old: SkeletonID, of figure: ObjectID, through ns: LibraryNamespace, from scene: DocumentSnapshot) throws -> FigureCopies.Rig? {
        let copy = ns.map(figure)
        guard let source = scene.skeletons[old], let carrier = source.carrier, let name = objects[copy]?.name, let before = scene.objects[figure]?.name else { return nil }
        let bones = Dictionary(uniqueKeysWithValues: source.joints.map { ($0.id, ns.map($0.id)) })
        var rig = try ns.remap(source)
        rig.name = Self.renamed(rig.name, from: before, to: name) ?? "\(name) \(rig.name)"
        rig.carrier = RigCarrier(objectID: copy, inverse: carrier.inverse)
        skeletons[rig.id] = rig
        return .init(id: rig.id, figure: figure, copy: copy, bones: bones)
    }

    /// "Hero Walk" becomes "Hero.001 Walk".
    private static func renamed(_ title: String, from before: String, to name: String) -> String? {
        title == before || title.hasPrefix(before + " ") ? name + title.dropFirst(before.count) : nil
    }

    /// Adds the moves of the copied figures. A clip that moves several of them, such as a horse and its rider, stays one clip.
    mutating func copyMoves(of figures: inout FigureCopies, objects copies: [ObjectID: ObjectID], from source: DocumentSnapshot) {
        guard !figures.rigs.isEmpty else { return }
        let rigs = figures.rigs, firsts = Set(rigs.values.map(\.figure))
        // The copies have shapes and sliders of their own already, in the same order.
        for (old, new) in copies {
            guard let first = source.objects[old]?.kind.meshData, let rig = first.skinBinding?.skeletonID, rigs[rig] != nil, let second = objects[new]?.kind.meshData,
                  !first.shapeKeys.isEmpty || !first.faceControls.isEmpty else { continue }
            figures.faces[old] = .init(copy: new, shapes: Dictionary(uniqueKeysWithValues: zip(first.shapeKeys, second.shapeKeys).map { ($0.id, $1.id) }),
                                       sliders: Dictionary(uniqueKeysWithValues: zip(first.faceControls, second.faceControls).map { ($0.id, $1.id) }))
        }
        let faces = figures.faces
        let talking = Set((source.propertyAnimation?.curves ?? []).filter { faces[ObjectID(rawValue: $0.target.owner)]?.path($0.target) != nil }.map(\.clipID))
        // The way of a figure itself stays with the first one. Otherwise both would walk in the same place.
        // On a bone, its keys say how it sits there and where it got off, so they go along.
        let ways = figures.ways(in: source)
        func target(_ target: TrackTarget) -> TrackTarget? {
            switch target {
            case .jointTranslation(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointTranslation(new.id, $0) } }
            case .jointRotation(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointRotation(new.id, $0) } }
            case .jointScale(let rig, let joint): rigs[rig].flatMap { new in new.bones[joint].map { .jointScale(new.id, $0) } }
            case .shapeKeyWeight(let id, let key): faces[id].flatMap { new in new.shapes[key].map { .shapeKeyWeight(new.copy, $0) } }
            case .objectTranslation(let id) where !ways.contains(id): copies[id].map { .objectTranslation($0) }
            case .objectRotation(let id) where !ways.contains(id): copies[id].map { .objectRotation($0) }
            case .objectScale(let id) where !ways.contains(id): copies[id].map { .objectScale($0) }
            default: nil
            }
        }
        let names = objectOrder.compactMap { id -> (String, String)? in
            guard firsts.contains(id), let old = source.objects[id]?.name, let new = copies[id].flatMap({ objects[$0]?.name }) else { return nil }
            return (old, new)
        }
        var titles = Set(clips.values.map(\.name))
        for clip in source.clips.values.sorted(by: { ($0.name, $0.id) < ($1.name, $1.id) }) {
            // A clip made of strips plays other clips, which are copied themselves.
            guard clip.action?.layers.isEmpty ?? true, talking.contains(clip.id) || clip.tracks.contains(where: { track in
                switch track.target {
                case .jointTranslation(let rig, _), .jointRotation(let rig, _), .jointScale(let rig, _): rigs[rig] != nil
                case .shapeKeyWeight(let id, _): faces[id] != nil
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
            let title = NumberedName.unused(base, among: titles)
            titles.insert(title)
            var made = AnimationClip(name: title, fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame, tracks: tracks, action: action)
            // The copied keys have new identities, at the same times.
            var twins = [KeyID: Keyframe]()
            for track in clip.tracks {
                guard let place = target(track.target), let copy = tracks.first(where: { $0.target == place }) else { continue }
                for (old, new) in zip(track.keyframes, copy.keyframes) where old.tick == new.tick { twins[old.id] = new }
            }
            made.setBlockHeels((clip.blockHeels ?? []).compactMap { heel in
                guard case .jointRotation(let rig, let foot)? = target(.jointRotation(heel.rig, heel.foot)), case .objectTranslation(let goal)? = target(.objectTranslation(heel.goal)) else { return nil }
                func copied(_ shifts: [BlockHeel.Shift]) -> [BlockHeel.Shift] { shifts.map { shift in twins[shift.key].map { .init(key: $0.id, tick: shift.tick, change: shift.change, slope: shift.slope) } ?? shift } }
                return BlockHeel(rig: rig, foot: foot, goal: goal, ways: copied(heel.ways), turns: copied(heel.turns))
            })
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

    /// The keys of sliders and shapes go into the clips of the copies. Pasting brings them along by itself, see `following`.
    mutating func copyFaceMotion(of figures: FigureCopies, from source: DocumentSnapshot) {
        for curve in source.propertyAnimation?.curves ?? [] {
            guard let clip = figures.clips[curve.clipID], let target = figures.faces[ObjectID(rawValue: curve.target.owner)]?.path(curve.target) else { continue }
            var ids = [KeyID: KeyID]()
            let keys = curve.keys.map { key in
                let next = Keyframe(tick: key.tick, value: key.value, interpolation: key.interpolation, inTangent: key.inTangent, outTangent: key.outTangent)
                ids[key.id] = next.id
                return next
            }
            let id = TrackID()
            propertyAnimation?.curves.append(PropertyCurve(id: id, clipID: clip, target: target, keys: keys, extrapolation: curve.extrapolation,
                                                           channel: curve.channel?.copied(to: id, keys: ids)))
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
        var track = AnimationTrack(target: target, keyframes: keys, extrapolation: extrapolation)
        if isSwing {
            // The swing of copied hair goes on following the settings of the copy.
            let marked = track.markedAsSwing(), new = Dictionary(uniqueKeysWithValues: zip(track.keyframes.map(\.id), marked.keyframes.map(\.id)))
            ids = ids.mapValues { new[$0] ?? $0 }
            track = marked
        }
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
    /// The curves of second figures belong in their own clips.
    func following(_ figures: FigureCopies) -> PropertyAnimation {
        var result = self
        let owners = Set(figures.rigs.values.flatMap { [$0.id.rawValue, $0.copy.rawValue] }).union(figures.faces.values.map(\.copy.rawValue))
        result.curves = result.curves.map { curve in
            guard owners.contains(curve.target.owner), let clip = figures.clips[curve.clipID] else { return curve }
            return PropertyCurve(id: curve.id, clipID: clip, target: curve.target, keys: curve.keys, extrapolation: curve.extrapolation, channel: curve.channel)
        }
        return result
    }
}
