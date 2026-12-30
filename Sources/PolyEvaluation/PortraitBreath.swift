import Foundation
import PolyCore

/// Prepare additive motion for a separate take. The fitted body and clothing
/// keep their original weights in every other clip, including the source.
public enum PortraitBreath {
    public static func isManaged(_ key: ShapeKeyID, on owner: ObjectID) -> Bool {
        key == PortraitCut.breathID(on: owner)
    }

    public static func prepare(in scene: DocumentSnapshot, portrait: ObjectID, clip: AnimationClip,
                               strength: Double) throws -> (commands: [DocumentCommand], tracks: [AnimationTrack]) {
        guard (0...1).contains(strength) else {
            throw PolyCoreError.invalidOperation("Set breathing between 0 and 1.")
        }
        guard strength > 0 else { return ([], []) }
        guard !scene.isReadOnly else { throw PolyCoreError.readOnlyDocument }
        guard PortraitProportions(in: scene, portrait: portrait) != nil,
              let body = scene.objects[portrait]?.parentID else {
            throw PolyCoreError.invalidOperation("Choose a portrait attached to its original Studio body.")
        }
        if scene.effectiveLocked(objectID: portrait) { throw PolyCoreError.objectLocked(portrait) }

        let last = clip.terminalKeyFrame ?? clip.endFrame
        guard (TimeClock.minFPS...TimeClock.maxFPS).contains(clip.fps),
              clip.action?.layers.isEmpty != false, (1...240).contains(clip.preciseFPS),
              clip.frameCount <= 10_001, clip.startFrame < last,
              clip.terminalKeyFrame == nil || Int128(last) == Int128(clip.endFrame) + 1,
              clip.startTick > .min, clip.tick(atFrame: last) < .max else {
            throw PolyCoreError.invalidOperation("Choose a Studio motion with a valid breathing interval.")
        }
        let cut = try PortraitCut(in: scene, wearer: body)
        var commands = [DocumentCommand](), tracks = [AnimationTrack]()
        for owner in [body] + scene.garments(on: body) {
            try Task.checkCancellation()
            let shapes = try cut.checkedShapes(on: owner, in: scene)
            guard let key = PortraitCut.breathShape(on: owner, from: shapes) else { continue }
            if scene.effectiveLocked(objectID: owner) { throw PolyCoreError.objectLocked(owner) }
            let target = TrackTarget.shapeKeyWeight(owner, key.id)
            let path = AnimatedPath(owner.rawValue, .shapeWeight, element: key.id.rawValue)
            guard let data = scene.objects[owner]?.kind.meshData,
                  !clip.tracks.contains(where: { $0.target == target }),
                  scene.propertyAnimation?.curves.contains(where: { $0.target == path }) != true,
                  scene.propertyAnimation?.drivers.contains(where: { $0.target == path }) != true,
                  !data.faceControls.contains(where: { $0.links.contains { $0.shapeKeyID == key.id } }),
                  data.blinking?.keys.contains(key.id) != true,
                  !scene.skeletons.values.contains(where: { $0.rigAuthoring?.correctives.contains { $0.shapeKeyID == key.id } == true }) else {
                throw PolyCoreError.invalidOperation("Another control already drives breathing on the portrait or its clothing.")
            }
            let existing = data.shapeKeys.filter { $0.id == key.id || $0.name == key.name }
            if existing.isEmpty {
                try (data.shapeKeys + [key]).validateShapeKeys()
                commands.append(.addShapeKey(objectID: owner, shapeKey: key))
            } else if existing != [key] {
                throw PolyCoreError.invalidOperation("Restore the original Portrait breath shape on the body and its clothing.")
            }
            tracks.append(AnimationTrack(target: target, keyframes: keys(in: clip, last: last, strength: strength)))
        }
        return (commands, tracks)
    }

    // One inhale and a longer release. Use whole cycles, including the terminal
    // key, so both value and velocity match at the loop boundary. Each track
    // gets independent key IDs, even where the value and timing are identical.
    private static func keys(in clip: AnimationClip, last: Int, strength: Double) -> [Keyframe] {
        let start = clip.startTick, duration = clip.tick(atFrame: last) - start
        let count = max(1, Int((TimeClock.ticksToSeconds(duration) / 3.2).rounded()))
        func key(_ tick: Int64, _ weight: Double) -> Keyframe {
            Keyframe(tick: tick, value: .scalar(weight), interpolation: .cubicHermite, inTangent: [0], outTangent: [0])
        }
        var result = [key(start, 0)]
        for cycle in 0..<count {
            let peak = duration * Int64(5 * cycle + 2) / Int64(count * 5)
            let end = duration * Int64(cycle + 1) / Int64(count)
            result.append(key(start + peak, strength))
            result.append(key(start + end, 0))
        }
        return result
    }
}
