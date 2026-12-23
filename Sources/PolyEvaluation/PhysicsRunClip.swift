import CryptoKit
import Foundation
import PolyCore
import simd

/// Turns solved poses into a clip that plays them together with the rest of the source clip.
struct PhysicsClipWriter {
    let snapshot: DocumentSnapshot
    let source: AnimationClip?
    let world: PhysicsWorld
    /// Seeds every identifier, so that the same document gives the same clip.
    let inputs: String

    struct Motion {
        var object: ObjectID
        /// From the object's origin to its farthest point.
        var radius: Double
        var ticks: [Int64]
        var translations: [SIMD3<Double>]
        var rotations: [Quatd]
    }

    func clip(_ motions: [Motion]) -> AnimationClip {
        let previous = snapshot.physics?.result.flatMap { snapshot.clips[$0.clipID] }
        let id = previous?.id ?? freeClipID()
        var clip = AnimationClip(id: id, name: previous?.name ?? "Physics", fps: source?.fps ?? 24,
                                 startFrame: min(world.startFrame, source?.startFrame ?? world.startFrame),
                                 endFrame: max(world.endFrame, source?.endFrame ?? world.endFrame))
        for motion in motions {
            // A tenth of a millimetre, or less for something small.
            let limit = min(1e-4, motion.radius * 1e-4)
            let translation = Self.thinned(motion.ticks, motion.translations, limit: limit, blend: { $0 + ($1 - $0) * $2 }, distance: { simd_distance($0, $1) })
            let rotation = Self.thinned(motion.ticks, motion.rotations, limit: 1e-4, blend: { .slerp($0, $1, t: $2) },
                                        distance: { $0.angularDistanceRadians(to: $1) })
            clip.tracks.append(track(.objectTranslation(motion.object), "translation", motion, translation) { .vec3(motion.translations[$0]) })
            clip.tracks.append(track(.objectRotation(motion.object), "rotation", motion, rotation) { .quat(motion.rotations[$0]) })
        }
        guard let source else { return clip }
        // Strips and property curves belong to their clip, so the result plays the source clip underneath instead of copying it.
        let hasCurves = snapshot.propertyAnimation?.curves.contains { $0.clipID == source.id } ?? false
        if hasCurves || source.action?.layers.isEmpty == false {
            var layers = source.action?.layers ?? []
            if layers.isEmpty { layers = [ActionLayer(id: identifier("source layer"), name: source.name, strips: [strip(source, "source strip")])] }
            let isSolo = layers.contains { $0.solo && !$0.muted }
            layers.append(ActionLayer(id: identifier("physics layer"), name: clip.name, solo: isSolo, strips: [strip(clip, "physics strip")]))
            clip.action = ActionSettings(frameRate: source.action?.frameRate, layers: layers, markers: source.action?.markers ?? [])
            return clip
        }
        let solved = Set(clip.tracks.map(\.target)), kept = source.tracks.filter { !solved.contains($0.target) }
        clip.tracks += kept
        if var action = source.action {
            let ids = Set(kept.map(\.id))
            action.channels.removeAll { !ids.contains($0.trackID) }
            action.tweakStripID = nil
            clip.action = action
        }
        return clip
    }

    /// Shows a clip at its own times, also beyond its ends, where its tracks hold or repeat.
    private func strip(_ clip: AnimationClip, _ name: String) -> ActionStrip {
        let margin = 3600 * TimeClock.ticksPerSecond
        let first = min(clip.startTick, clip.tick(atFrame: world.startFrame)) - margin
        let last = max(clip.endTick, clip.tick(atFrame: world.endFrame)) + margin
        var strip = ActionStrip(id: identifier(name), clip: clip, start: first, end: last)
        (strip.sourceStart, strip.sourceEnd) = (first, last)
        return strip
    }

    private func track(_ target: TrackTarget, _ channel: String, _ motion: Motion, _ kept: [Int], value: (Int) -> KeyframeValue) -> AnimationTrack {
        let id = identifier(channel + motion.object.uuidString)
        return AnimationTrack(id: TrackID(id), target: target, keyframes: kept.map {
            Keyframe(id: KeyID(Self.numbered(id, $0)), tick: motion.ticks[$0], value: value($0), interpolation: .linear)
        })
    }

    private func freeClipID() -> ClipID {
        var number = 0
        while true {
            let id = ClipID(identifier("clip \(number)"))
            if snapshot.clips[id] == nil { return id }
            number += 1
        }
    }

    private func identifier(_ name: String) -> UUID {
        let bytes = Array(SHA256.hash(data: Data((snapshot.documentID.uuidString + inputs + name).utf8)).prefix(16))
        return ClipID(bytes16: bytes).rawValue
    }

    private static func numbered(_ id: UUID, _ index: Int) -> UUID {
        var bytes = withUnsafeBytes(of: id.uuid) { Array($0) }
        withUnsafeBytes(of: UInt32(truncatingIfNeeded: index + 1).bigEndian) { for i in 0..<4 { bytes[12 + i] ^= $0[i] } }
        return KeyID(bytes16: bytes).rawValue
    }

    /// Leaves out keys that playback reproduces from their neighbours. Splits at the worst key until all are within `limit`.
    static func thinned<Value>(_ ticks: [Int64], _ values: [Value], limit: Double, blend: (Value, Value, Double) -> Value,
                               distance: (Value, Value) -> Double) -> [Int] {
        guard values.count > 2 else { return Array(values.indices) }
        var keep = [Bool](repeating: false, count: values.count), pending = [(0, values.count - 1)]
        keep[0] = true
        keep[values.count - 1] = true
        while let (first, last) = pending.popLast() {
            guard last - first > 1 else { continue }
            var worst = first, error = limit
            for index in first + 1..<last {
                let t = Double(ticks[index] - ticks[first]) / Double(ticks[last] - ticks[first])
                let miss = distance(blend(values[first], values[last], t), values[index])
                if !(miss <= error) { (worst, error) = (index, miss) }
            }
            guard worst != first else { continue }
            keep[worst] = true
            pending.append((first, worst))
            pending.append((worst, last))
        }
        return values.indices.filter { keep[$0] }
    }
}
