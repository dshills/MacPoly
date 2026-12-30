import Foundation
import PolyCore
import simd

/// One editable gust on the wearer. Only the fitted hair emitters opt in.
/// The guide paths, carrier mesh and other takes retain their rest state.
public enum PortraitBreeze {
    private static let wind = "studio.portrait.breeze.v1"
    private static let response = "studio.portrait.breezeResponse.v1"

    public static func command(in scene: DocumentSnapshot, portrait: ObjectID, strength: Double) throws
        -> (command: DocumentCommand, clip: AnimationClip) {
        guard (-1...1).contains(strength), strength != 0 else {
            throw PolyCoreError.invalidOperation("Set a nonzero breeze from −1 (left) to 1 (right).")
        }
        guard let body = scene.objects[portrait]?.parentID,
              let hosts = PortraitHair(in: scene, portrait: portrait)?.hosts, !hosts.isEmpty,
              let id = scene.renderSettings.activeClipID, let source = scene.clips[id],
              scene.keyEditRefusal(clipID: id) == nil, source.action?.layers.isEmpty != false,
              (2...10_000).contains(source.frameCount),
              source.startFrame >= -1_000_000, source.endFrame <= 1_000_000,
              source.terminalKeyFrame == nil || source.terminalKeyFrame == source.endFrame + 1,
              source.startTick < source.endTick else {
            throw PolyCoreError.invalidOperation("Choose an editable fitted portrait with hair and a direct motion take.")
        }
        for owner in [portrait, body] + hosts where scene.effectiveLocked(objectID: owner) {
            throw PolyCoreError.objectLocked(owner)
        }

        for host in hosts {
            try Task.checkCancellation()
            guard let groom = scene.grooms[host], let id = scene.objects[host]?.kind.meshData?.meshID,
                  let mesh = scene.meshes[id] else { throw GroomError.noSurface }
            _ = try groom.deformed(on: mesh, includeChildren: false)
        }

        // Preserve the copied clip's property curves as well as its direct
        // tracks. A second gust replaces only the curve on the new copy.
        let copy = try scene.editableCopyCommand(of: source.id)
        let copied = try DocumentReducer.apply(command: copy.command, to: scene, selection: .init()).get().snapshot
        var animation = copied.propertyAnimation ?? .init()
        let slider = CustomProperty(objectID: body, key: wind, value: 0)
        let controls = [slider] + hosts.map { CustomProperty(objectID: $0, key: response, value: 1) }
        for control in controls {
            guard !animation.drivers.contains(where: { $0.target == control.path }),
                  control.path == slider.path || !animation.curves.contains(where: { $0.target == control.path }) else {
                throw PolyCoreError.invalidOperation("Disconnect other animation from the breeze controls first.")
            }
            if let existing = animation.custom.first(where: { $0.path == control.path }) {
                guard existing.value == control.value else {
                    throw PolyCoreError.invalidOperation("Restore the original breeze controls first.")
                }
            } else {
                animation.custom.append(control)
            }
        }
        animation.curves.removeAll { $0.clipID == copy.clip.id && $0.target == slider.path }
        // Zero velocity at the loop seam, two lighter gusts after the peak.
        let timing: [(Double, Double)] = [(0, 0), (0.3, 1), (0.43, 0.56), (0.54, 0.78),
                                          (0.67, 0.26), (0.79, 0.45), (1, 0)]
        let duration = Double((source.terminalKeyTick ?? source.endTick) - source.startTick)
        let keys = timing.map { phase, value in
            Keyframe(tick: source.startTick + Int64((phase * duration).rounded()), value: .scalar(strength * value),
                     interpolation: .cubicHermite, inTangent: [0], outTangent: [0])
        }
        animation.curves.append(.init(clipID: copy.clip.id, target: slider.path, keys: keys))
        try animation.validate(in: copied)
        var clip = copy.clip
        let names = Set(scene.clips.values.map(\.name))
        clip.name = "Portrait breeze"
        var suffix = 2
        while names.contains(clip.name) {
            clip.name = "Portrait breeze \(suffix)"
            suffix += 1
        }
        return (.batch(commands: [copy.command, .updateClipRange(clipID: clip.id, name: clip.name),
                                  .setPropertyAnimation(animation)], label: "Add portrait breeze"), clip)
    }

    /// Calm frames still need the same preview sampling as the gust.
    static func isMarked(_ host: SceneObject, pose: EvaluatedPose) -> Bool {
        guard let body = host.parentID else { return false }
        return pose.propertyValues[.init(host.id.rawValue, .custom, key: response)] != nil
            && pose.propertyValues[.init(body.rawValue, .custom, key: wind)] != nil
    }

    /// The wind blows in world space, regardless of the emitter's transform.
    /// No dependence on previous frames, so reverse and fractional seeks agree.
    static func localWind(on host: SceneObject, pose: EvaluatedPose, world: simd_double4x4) -> SIMD3<Double> {
        guard let body = host.parentID, !pose.propertyValues.isEmpty,
              let value = pose.propertyValues[.init(body.rawValue, .custom, key: wind)], value != 0,
              let weight = pose.propertyValues[.init(host.id.rawValue, .custom, key: response)] else { return .zero }
        let side = max(-1, min(1, value)) * max(0, min(1, weight))
        let direction = SIMD3(side, 0.20 * abs(side), -0.24 * abs(side))
        guard let axis = world.inverse.transformDirection(direction).normalized() else { return .zero }
        return axis * abs(side)
    }

    /// Turn consecutive segments rather than displacing individual points.
    /// Integrate from the barycentric pin and retain each segment's length.
    static func bent(_ strand: GroomStrand, wind: SIMD3<Double>) -> [SIMD3<Double>] {
        let path = strand.points
        guard wind != .zero, path.count > 1 else { return path }
        var length = 0.0
        for i in 1..<path.count { length += simd_distance(path[i], path[i - 1]) }
        guard length > 1e-10 else { return path }
        // Short hairs move less. Children of a guide travel together, with
        // modest variation across locks that survives viewport thinning.
        let hash = strand.guideID &* 0x9E3779B97F4A7C15
        let softness = (0.42 + 0.12 * Double(hash >> 48) / 65535) * min(1, length / 0.095)
        var result = path, distance = 0.0
        for i in 1..<path.count {
            let difference = path[i] - path[i - 1]
            let span = simd_length(difference)
            let t = (distance + span * 0.5) / length
            let pull = softness * t * t * (3 - 2 * t)
            let bent = difference + wind * (pull * span)
            result[i] = result[i - 1] + (span > 0 ? simd_normalize(bent) * span : .zero)
            distance += span
        }
        return result
    }
}
