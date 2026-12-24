import Foundation

// A second figure from the first one.
//
// Two figures on one armature cannot stand apart, so a copy of an object that carries its armature gets an armature of its own,
// with the moves and the goals of hands and feet. Other objects on the same bones, such as clothes, share them on purpose:
// copied alone they stay on the armature they had, and copied together with the figure they go to the new one.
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

    /// Adds the armature and the moves of a copied figure. `copies` leads from the old objects to the new ones, which are already here.
    mutating func copyRig(_ old: SkeletonID, as new: SkeletonID, of figure: ObjectID, objects copies: [ObjectID: ObjectID]) throws {
        guard let source = skeletons[old], let carrier = source.carrier, let copy = copies[figure], let name = objects[copy]?.name, let before = objects[figure]?.name else { return }
        // A pose names bones and shapes by their own ids only, so two figures with the same ids would move together.
        let bones = Dictionary(uniqueKeysWithValues: source.joints.map { ($0.id, JointID()) })
        // The copied mesh has new keys and sliders already, in the same order.
        let first = objects[figure]?.kind.meshData, second = objects[copy]?.kind.meshData
        let shapes = Dictionary(uniqueKeysWithValues: zip(first?.shapeKeys ?? [], second?.shapeKeys ?? []).map { ($0.id, $1.id) })
        let sliders = Dictionary(uniqueKeysWithValues: zip(first?.faceControls ?? [], second?.faceControls ?? []).map { ($0.id, $1.id) })
        var rig = try source.renaming(Dictionary(uniqueKeysWithValues: bones.map { ($0.key.rawValue, $0.value.rawValue) } + shapes.map { ($0.key.rawValue, $0.value.rawValue) })).copy(id: new)
        /// "Hero Walk" becomes "Hero.001 Walk".
        func renamed(_ title: String) -> String { title == before || title.hasPrefix(before + " ") ? name + title.dropFirst(before.count) : "\(name) \(title)" }
        rig.name = renamed(rig.name)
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
        let shown = renderSettings.activeClipID.flatMap { clips[$0] }, playing = shown?.moves(old, in: self) == true ? shown?.id : carrier.clipID

        // The way of the figure itself stays with the first one. Otherwise both would walk in the same place.
        func target(_ target: TrackTarget) -> TrackTarget? {
            switch target {
            case .jointTranslation(old, let joint): bones[joint].map { .jointTranslation(new, $0) }
            case .jointRotation(old, let joint): bones[joint].map { .jointRotation(new, $0) }
            case .jointScale(old, let joint): bones[joint].map { .jointScale(new, $0) }
            case .shapeKeyWeight(figure, let key): shapes[key].map { .shapeKeyWeight(copy, $0) }
            case .objectTranslation(let id) where id != figure: copies[id].map { .objectTranslation($0) }
            case .objectRotation(let id) where id != figure: copies[id].map { .objectRotation($0) }
            case .objectScale(let id) where id != figure: copies[id].map { .objectScale($0) }
            default: nil
            }
        }
        var titles = Set(clips.values.map(\.name))
        for clip in clips.values.sorted(by: { ($0.name, $0.id) < ($1.name, $1.id) }) {
            // A clip made of strips plays other clips, which are copied themselves.
            guard clip.action?.layers.isEmpty ?? true, clip.tracks.contains(where: { track in
                switch track.target {
                case .jointTranslation(old, _), .jointRotation(old, _), .jointScale(old, _): true
                default: false
                }
            }) else { continue }
            var tracks = [AnimationTrack](), ids = [TrackID: TrackID]()
            for track in clip.tracks {
                guard let place = target(track.target) else { continue }
                let next = AnimationTrack(target: place, keyframes: track.keyframes, extrapolation: track.extrapolation)
                ids[track.id] = next.id
                tracks.append(next)
            }
            var action = clip.action
            action?.tweakStripID = nil
            action?.channels = (clip.action?.channels ?? []).compactMap { channel in
                guard let id = ids[channel.trackID] else { return nil }
                var next = channel
                next.trackID = id
                return next
            }
            let base = renamed(clip.name)
            var title = base, number = 1
            while titles.contains(title) { title = base + String(format: ".%03d", number); number += 1 }
            titles.insert(title)
            let made = AnimationClip(name: title, fps: clip.fps, startFrame: clip.startFrame, endFrame: clip.endFrame, terminalKeyFrame: clip.terminalKeyFrame, tracks: tracks, action: action)
            clips[made.id] = made
            for curve in propertyAnimation?.curves ?? [] where curve.clipID == clip.id && curve.target.owner == figure.rawValue {
                let channel = curve.target.channel, old = curve.target.element
                guard let element = channel.isFaceControl ? old.flatMap({ sliders[$0] }) : channel == .shapeWeight ? old.flatMap({ shapes[ShapeKeyID(rawValue: $0)]?.rawValue }) : nil else { continue }
                let id = TrackID()
                var settings = curve.channel
                settings?.trackID = id
                propertyAnimation?.curves.append(PropertyCurve(id: id, clipID: made.id, target: AnimatedPath(copy.rawValue, channel, element: element), keys: curve.keys,
                                                               extrapolation: curve.extrapolation, channel: settings))
            }
            // The copy goes on with what the first one is playing.
            if clip.id == playing { skeletons[new]?.carrier?.clipID = made.id }
        }
    }
}

private extension SkeletonResource {
    /// The same armature with other ids for its bones and the shapes they drive, wherever its settings name them.
    func renaming(_ ids: [UUID: UUID]) throws -> SkeletonResource {
        var text = String(decoding: try JSONEncoder().encode(self), as: UTF8.self)
        for (old, new) in ids { text = text.replacingOccurrences(of: old.uuidString, with: new.uuidString, options: .caseInsensitive) }
        return try JSONDecoder().decode(SkeletonResource.self, from: Data(text.utf8))
    }
}
