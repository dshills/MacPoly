import Foundation
import simd

/// Keys for whole objects at the playhead. Recording joins them with the move that they remember, so both are one step.
extension DocumentSnapshot {
    /// The clip that plays: the chosen one, or the first.
    public var playingClip: AnimationClip? {
        renderSettings.activeClipID.flatMap { clips[$0] } ?? clips.values.min { $0.id < $1.id }
    }

    /// Commands that key these transforms at a frame, in the strip being tweaked if there is one.
    /// - Parameter newClip: Added first when the scene has no clip yet.
    public func keyCommands(_ transforms: [ObjectID: Transform], frame: Int, only: RecordedKeys? = nil, newClip: @autoclosure () -> AnimationClip) throws -> [DocumentCommand] {
        var commands = [DocumentCommand]()
        let clip: AnimationClip
        if let playing = playingClip { clip = playing } else {
            clip = newClip()
            commands.append(.createClip(clip: clip))
        }
        var clipID = clip.id, tick = clip.tick(atFrame: frame)
        let strip = clip.action?.tweakStripID == nil ? nil : clip.actionSamples(at: tick).first
        if clip.action?.tweakStripID != nil {
            guard let strip else { throw PolyCoreError.invalidOperation("Move the playhead inside the strip before editing its source.") }
            (clipID, tick) = (strip.clipID, strip.tick)
        }
        for id in transforms.keys.sorted() {
            // A strip for one object holds no keys for others.
            if let slot = strip?.slot, slot.target != id { continue }
            let target = strip?.slot?.source ?? id, place = transforms[id]!
            let own = [TrackTarget.objectTranslation(id), .objectRotation(id), .objectScale(id)]
            for (shown, (track, value)) in zip(own, [(TrackTarget.objectTranslation(target), KeyframeValue.vec3(place.translation)),
                                   (.objectRotation(target), .quat(place.rotation)), (.objectScale(target), .vec3(place.scale))]) where only?.targets.contains(shown) ?? true {
                commands.append(.insertKeyframe(clipID: clipID, target: track, keyframe: Keyframe(tick: tick, value: value, interpolation: .linear),
                                                replaceExisting: true))
            }
        }
        return commands
    }

    /// The same with a picked key set: what the set does not hold is stored without a key, unless its old keys would take it back.
    /// - Parameter shown: The scene with the objects where the canvas shows them before the move.
    public func recordedMove(_ transforms: [ObjectID: Transform], from shown: DocumentSnapshot, label: String, frame: Int, only: RecordedKeys, newClip: @autoclosure () -> AnimationClip) throws -> DocumentCommand {
        let animated = playingClip?.actionTargets(in: self) ?? []
        for (id, place) in transforms.sorted(by: { $0.key < $1.key }) {
            guard let object = shown.objects[id] else { throw PolyCoreError.objectNotFound(id) }
            let old = object.transform
            for (target, changes) in [(TrackTarget.objectTranslation(id), simd_distance(old.translation, place.translation) > 1e-9),
                                      (.objectRotation(id), old.rotation.angularDistanceRadians(to: place.rotation) > 1e-7), (.objectScale(id), simd_distance(old.scale, place.scale) > 1e-9)]
                where changes && !only.targets.contains(target) && animated.contains(target) { throw only.refusal(object.name) }
        }
        let keys = try keyCommands(transforms, frame: frame, only: only, newClip: newClip())
        let isKeyed = keys.contains { if case .insertKeyframe = $0 { true } else { false } }
        return .batch(commands: [.transformObjects(transforms: transforms, label: label)] + (isKeyed ? keys : []), label: label)
    }

    /// For the canvas only: these objects stand where they are stored, whatever their keys say. A move without a key would
    /// jump back at once otherwise.
    public func showingMoves(of ids: Set<ObjectID>) -> DocumentSnapshot {
        guard !ids.isEmpty else { return self }
        var scene = self
        for (id, clip) in clips {
            var shown = clip
            shown.tracks.removeAll { $0.target.isTransformChannel && ids.contains($0.target.objectID) }
            for layer in clip.action?.layers.indices ?? 0..<0 {
                // This strip moves one of them with keys made for another object.
                shown.action?.layers[layer].strips.removeAll { strip in
                    strip.slot.map { slot in ids.contains(slot.target) && clips[strip.clipID]?.tracks.contains { slot.remap($0.target)?.isTransformChannel == true } == true } ?? false
                }
            }
            if shown != clip { scene.clips[id] = shown }
        }
        return scene
    }

    /// Moves objects and keys where they end up. Without the keys, an object that has some would stay where they put it.
    public func recordedMove(_ transforms: [ObjectID: Transform], label: String, frame: Int, newClip: @autoclosure () -> AnimationClip) throws -> DocumentCommand {
        .batch(commands: [.transformObjects(transforms: transforms, label: label)] + (try keyCommands(transforms, frame: frame, newClip: newClip())), label: label)
    }
}
