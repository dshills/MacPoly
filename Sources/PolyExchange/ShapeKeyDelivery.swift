import Foundation
import PolyCore

extension DocumentSnapshot {
    /// The shape keys as other programs can hold them: names, order and weights that already include muting, showing a
    /// key alone and face sliders that stand still. Sliders that move are sampled with the rest of the animation.
    func deliveringShapeKeys() -> DocumentSnapshot {
        // Other programs get each shape as it shows, with its area and soft edge worked in.
        if objects.values.contains(where: { $0.kind.meshData?.shapeKeys.contains { $0.area != nil } == true }) {
            var scene = self
            for (id, object) in objects {
                guard var data = object.kind.meshData else { continue }
                data.shapeKeys = data.shownShapeKeys()
                scene.objects[id]?.kind = .mesh(data)
            }
            return scene.deliveringShapeKeys()
        }
        guard objects.values.contains(where: { object in
            guard let data = object.kind.meshData else { return false }
            return !data.faceControls.isEmpty || data.shapeKeys.contains { $0.isMuted || $0.isSolo }
        }) else { return self }
        var scene = self
        for (id, object) in objects {
            guard var data = object.kind.meshData, !data.shapeKeys.isEmpty else { continue }
            let solo = data.shapeKeys.first(where: \.isSolo)?.id
            let still = Set(data.shapeKeys.filter { solo != nil || $0.isMuted }.map(\.id))
            if !still.isEmpty {
                func isStill(_ path: AnimatedPath) -> Bool {
                    path.channel == .shapeWeight && path.owner == id.rawValue && path.element.map { still.contains(ShapeKeyID(rawValue: $0)) } == true
                }
                for clip in scene.clips.keys {
                    scene.clips[clip]?.tracks.removeAll { if case .shapeKeyWeight(id, let key) = $0.target { return still.contains(key) }; return false }
                }
                scene.propertyAnimation?.curves.removeAll { isStill($0.target) }
                scene.propertyAnimation?.drivers.removeAll { isStill($0.target) }
                for rig in scene.skeletons.keys { scene.skeletons[rig]?.rigAuthoring?.correctives.removeAll { still.contains($0.shapeKeyID) } }
                for i in data.shapeKeys.indices where still.contains(data.shapeKeys[i].id) {
                    let shown = data.shapeKeys[i].id == solo ? 1.0 : 0
                    data.shapeKeys[i].widen(toInclude: shown)
                    data.shapeKeys[i].weight = shown
                    data.shapeKeys[i].isMuted = false
                    data.shapeKeys[i].isSolo = false
                }
                for i in data.faceControls.indices { data.faceControls[i].links.removeAll { still.contains($0.shapeKeyID) } }
            }
            let targets = (scene.propertyAnimation?.curves.map(\.target) ?? []) + (scene.propertyAnimation?.drivers.map(\.target) ?? [])
            let drivers = Set(scene.propertyAnimation?.drivers.compactMap(\.target.element) ?? [])
            var added = [ShapeKeyID: Double]()
            for control in data.faceControls {
                for link in control.links { added[link.shapeKeyID, default: 0] += link.direction.amount(control.value) * link.amount }
            }
            added = added.filter { $0.value != 0 }
            // A slider or key that a curve or driver moves needs every frame. The samples hold the sum then.
            if !data.faceControls.contains(where: { control in targets.contains { $0.channel.isFaceControl && $0.element == control.id } }),
               !added.keys.contains(where: { drivers.contains($0.rawValue) }) {
                for i in data.shapeKeys.indices {
                    let key = data.shapeKeys[i]
                    guard let extra = added[key.id] else { continue }
                    data.shapeKeys[i].weight = key.limited(key.weight + extra)
                    func shift(_ frames: inout [Keyframe]) {
                        for k in frames.indices { if case .scalar(let v) = frames[k].value { frames[k].value = .scalar(key.limited(v + extra)) } }
                    }
                    for clip in scene.clips.keys {
                        for t in scene.clips[clip]!.tracks.indices where scene.clips[clip]!.tracks[t].target == .shapeKeyWeight(id, key.id) {
                            shift(&scene.clips[clip]!.tracks[t].keyframes)
                        }
                    }
                    for c in scene.propertyAnimation?.curves.indices ?? 0..<0 {
                        let target = scene.propertyAnimation!.curves[c].target
                        if target.channel == .shapeWeight, target.element == key.id.rawValue { shift(&scene.propertyAnimation!.curves[c].keys) }
                    }
                }
                data.faceControls = []
            }
            scene.objects[id]?.kind = .mesh(data)
        }
        if scene.propertyAnimation?.isEmpty == true { scene.propertyAnimation = nil }
        return scene
    }
}

extension DocumentSnapshot {
    /// Makes room for motion from another program that goes below 0 or above 1.
    mutating func widenShapeKeysToMotion() {
        var ends = [ObjectID: [ShapeKeyID: (low: Double, high: Double)]]()
        for track in clips.values.lazy.flatMap(\.tracks) {
            guard case .shapeKeyWeight(let id, let key) = track.target else { continue }
            for frame in track.keyframes {
                guard case .scalar(let v) = frame.value, v < -1e-4 || v > 1 + 1e-4 else { continue }
                let known = ends[id]?[key] ?? (0, 1)
                ends[id, default: [:]][key] = (min(known.low, v), max(known.high, v))
            }
        }
        for (id, keys) in ends {
            guard var data = objects[id]?.kind.meshData else { continue }
            for i in data.shapeKeys.indices {
                guard let (low, high) = keys[data.shapeKeys[i].id] else { continue }
                data.shapeKeys[i].widen(toInclude: low)
                data.shapeKeys[i].widen(toInclude: high)
            }
            objects[id]?.kind = .mesh(data)
        }
    }
}

extension ShapeKey {
    /// A weight from another program. Rounding just past 0 or 1 is not a wider range.
    static func arriving(_ weight: Double) -> Double {
        if abs(weight) <= 1e-4 { return max(0, weight) }
        if abs(weight - 1) <= 1e-4 { return min(1, weight) }
        return min(max(weight, limits.lowerBound), limits.upperBound)
    }
}
