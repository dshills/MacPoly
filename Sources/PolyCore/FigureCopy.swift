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
    mutating func copyRig(_ old: SkeletonID, as new: SkeletonID, of figure: ObjectID, objects copies: [ObjectID: ObjectID]) {
        guard var rig = skeletons[old]?.copy(id: new), let carrier = rig.carrier, let copy = copies[figure], let name = objects[copy]?.name, let before = objects[figure]?.name else { return }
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

        // The way of the figure itself stays with the first one. Otherwise both would walk in the same place.
        func target(_ target: TrackTarget) -> TrackTarget? {
            switch target {
            case .jointTranslation(old, let joint): .jointTranslation(new, joint)
            case .jointRotation(old, let joint): .jointRotation(new, joint)
            case .jointScale(old, let joint): .jointScale(new, joint)
            case .shapeKeyWeight(figure, let key): .shapeKeyWeight(copy, key)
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
        }
    }
}
