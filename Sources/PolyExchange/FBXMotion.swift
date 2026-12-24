import Foundation
import PolyCore
import simd

/// Turns animation stacks into clips. FBX animates Euler angles and pivots; documents
/// animate quaternions, so every frame is sampled and redundant keys are removed.
extension FBXImporter {
    struct Channel {
        /// Curves for X, Y and Z, and the value each axis has without one.
        var curves: [FBXCurve?] = [nil, nil, nil]
        var fixed: SIMD3<Double>

        func value(at time: Int64) -> SIMD3<Double> {
            SIMD3((0..<3).map { curves[$0]?.value(at: time, rest: fixed[$0]) ?? fixed[$0] })
        }

        func holds(at time: Int64) -> Bool { curves.allSatisfy { $0?.holds(at: time) ?? true } }
    }

    struct Channels {
        var translation: Channel?
        var rotation: Channel?
        var scale: Channel?

        func apply(to rest: FBXTransform, at time: Int64) -> FBXTransform {
            var result = rest
            if let translation { result.translation = translation.value(at: time) }
            if let rotation { result.rotation = rotation.value(at: time) }
            if let scale { result.scale = scale.value(at: time) }
            return result
        }

        func holds(at time: Int64) -> Bool {
            (translation?.holds(at: time) ?? true) && (rotation?.holds(at: time) ?? true) && (scale?.holds(at: time) ?? true)
        }
    }

    struct Motion {
        var name: String
        var start: Int64
        var stop: Int64
        /// By node.
        var channels = [Int: Channels]()
        /// Strengths by blend shape channel.
        var shapes = [Int64: FBXCurve]()
        /// Every key inside the clip.
        var times = Set<Int64>()
    }

    private static let maximumSamples = 4_000_000

    // MARK: - Reading

    mutating func readMotions() throws -> [Motion] {
        let shapeNames = Set(file.all("Deformer").filter { $0.type == "BlendShapeChannel" }.map(\.name))
        var total = 0
        var result = [Motion](), curves = [Int64: FBXCurve](), ignored = Set<String>(), approximate = false
        for stack in file.all("AnimationStack") {
            try Task.checkCancellation()
            var motion = Motion(name: stack.name, start: 0, stop: 0), taken = Set<String>(), extra = false
            for layer in file.linked(to: stack.id, kind: "AnimationLayer") {
                if layer.number("Mute") == 1 { continue }
                for group in file.linked(to: layer.id, kind: "AnimationCurveNode") {
                    var parts = [String: FBXCurve]()
                    for link in file.children[group.id] ?? [] {
                        guard let object = file.objects[link.id], object.kind == "AnimationCurve", let property = link.property else { continue }
                        if curves[link.id] == nil {
                            let curve = try FBXCurve(object, ticksPerSecond: file.ticksPerSecond)
                            total += curve.keys.count
                            guard total <= 2 * FBXCurve.maximumKeys else { throw ExchangeError.invalidInput("The FBX file has too many animation keys.") }
                            curves[link.id] = curve
                        }
                        guard let curve = curves[link.id], !curve.keys.isEmpty else { continue }
                        approximate = approximate || curve.approximate
                        parts[property] = curve
                    }
                    for link in file.parents[group.id] ?? [] {
                        guard let property = link.property, let target = file.objects[link.id] else { continue }
                        guard !parts.isEmpty else { continue }
                        let known: Bool
                        if let node = nodeIndex[target.id], ["Lcl Translation", "Lcl Rotation", "Lcl Scaling"].contains(property) {
                            known = true
                            guard taken.insert("\(target.id) \(property)").inserted else { extra = true; continue }
                            let rest = nodes[node].rest
                            let base = property == "Lcl Translation" ? rest.translation : property == "Lcl Rotation" ? rest.rotation : rest.scale
                            var channel = Channel(fixed: base)
                            for (axis, letter) in ["X", "Y", "Z"].enumerated() {
                                channel.curves[axis] = parts["d|" + letter]
                                if channel.curves[axis] == nil, let value = group.number("d|" + letter) { channel.fixed[axis] = value }
                            }
                            // Curves are stored in single precision, so a still value can look slightly off.
                            let moves = (0..<3).contains { axis in
                                let slack = 1e-6 * max(1, abs(base[axis]))
                                return channel.curves[axis]?.varies(from: base[axis], tolerance: slack) ?? (abs(channel.fixed[axis] - base[axis]) > slack)
                            }
                            guard moves else { continue }
                            switch property {
                            case "Lcl Translation": motion.channels[node, default: .init()].translation = channel
                            case "Lcl Rotation": motion.channels[node, default: .init()].rotation = channel
                            default: motion.channels[node, default: .init()].scale = channel
                            }
                        } else if target.type == "BlendShapeChannel", property == "DeformPercent", let curve = parts["d|DeformPercent"] ?? parts.values.first {
                            known = true
                            guard taken.insert("\(target.id)").inserted else { extra = true; continue }
                            motion.shapes[target.id] = curve
                        } else {
                            // Blender repeats each shape key as a property of the mesh.
                            known = target.kind == "Geometry" && shapeNames.contains(property)
                        }
                        if !known, parts.values.contains(where: { $0.varies(from: $0.keys[0].value, tolerance: 1e-9) }) { ignored.insert(property) }
                    }
                    for curve in parts.values { motion.times.formUnion(curve.keys.map(\.time)) }
                }
            }
            if extra { note("‘\(stack.name)’ blends several animation layers. The first layer that moves each value was read.") }
            func time(_ key: String) -> Int64? { stack.property(key)?.first?.integer }
            let span = file.takes[stack.name]
            motion.start = time("LocalStart") ?? span?.lowerBound ?? 0
            motion.stop = time("LocalStop") ?? span?.upperBound ?? 0
            if motion.stop <= motion.start, let first = motion.times.min(), let last = motion.times.max() { (motion.start, motion.stop) = (first, last) }
            motion.times = motion.times.filter { $0 >= motion.start && $0 <= motion.stop }
            result.append(motion)
        }
        if !ignored.isEmpty { note("Animation of \(ignored.sorted().joined(separator: ", ")) was left out.") }
        if approximate { note("Some curves use automatic tangents. Their shape between keys may differ slightly from the original program.") }
        return result
    }

    // MARK: - Clips

    private func rate() -> (fps: Int, exact: RationalRate?, value: Double) {
        guard let rate = file.frameRate, rate >= 1, rate <= Double(TimeClock.maxFPS) else { return (30, nil, 30) }
        let whole = rate.rounded()
        if abs(rate - whole) < 1e-4 { return (Int(whole), nil, whole) }
        let broadcast = (rate * 1001).rounded()
        let exact = abs(broadcast / 1001 - rate) < 1e-4 && broadcast.truncatingRemainder(dividingBy: 1000) == 0
            ? try? RationalRate(Int(broadcast), 1001) : try? RationalRate(Int((rate * 1000).rounded()), 1000)
        return (max(1, Int(whole)), exact, exact?.value ?? whole)
    }

    mutating func addClip(_ motion: Motion) throws {
        let rate = rate(), perSecond = file.ticksPerSecond
        func seconds(_ time: Int64) -> Double { Double(time) / perSecond }
        if let requested = file.frameRate, requested > Double(TimeClock.maxFPS) || requested < 1 { note("The file runs at \(requested) frames per second. Its clips now use 30, at the same speed.") }
        let first = (seconds(motion.start) * rate.value + 1e-4).rounded(.down), last = (seconds(motion.stop) * rate.value - 1e-4).rounded(.up)
        guard abs(first) < 1e7, abs(last) < 1e7, last - first <= 100_000 else {
            throw ExchangeError.invalidInput("‘\(motion.name)’ is longer than 100,000 frames. Shorten it, or import the file without animation.")
        }
        var clip = AnimationClip(name: motion.name.isEmpty ? "Animation" : motion.name, fps: rate.fps, startFrame: Int(first), endFrame: Int(max(first, last)),
                                 action: rate.exact.map { ActionSettings(frameRate: $0) })
        var samples = [(time: Int64, tick: Int64)]()
        for frame in clip.startFrame...clip.endFrame {
            samples.append((Int64((Double(frame) / rate.value * file.ticksPerSecond).rounded()), clip.tick(atFrame: frame)))
        }
        // Keys between frames keep corners and jumps where they belong.
        let grid = samples.map(\.time), slack = Int64(file.ticksPerSecond / 100_000)
        for time in motion.times.sorted() {
            var low = 0, high = grid.count
            while low < high { let mid = (low + high) / 2; if grid[mid] < time - slack { low = mid + 1 } else { high = mid } }
            if low < grid.count, grid[low] <= time + slack { continue }
            samples.append((time, TimeClock.secondsToTicks(seconds(time))))
        }
        samples.sort { $0.tick < $1.tick }
        samples = samples.enumerated().filter { $0.offset == 0 || samples[$0.offset - 1].tick < $0.element.tick }.map(\.element)

        // What needs a track, and which file nodes that depends on.
        var above = Set<Int>()
        for index in nodes.indices where motion.channels[index] != nil || nodes[index].parent.map(above.contains) == true { above.insert(index) }
        let objects = nodes.indices.filter { i in
            guard objectIDs[i] != nil, follows(i) else { return false }
            return motion.channels[i] != nil || nodes[i].rest.inheritance != 1 && above.contains(i)
        }
        let joints = nodes.indices.filter { armatureOf[$0] != nil && above.contains($0) }
        let shapes = motion.shapes.filter { shapeTargets[$0.key] != nil }.sorted { $0.key < $1.key }
        guard samples.count * (objects.count + joints.count + shapes.count) <= Self.maximumSamples else {
            throw ExchangeError.invalidInput("‘\(motion.name)’ has too much animation to open. Import the file without animation, or export a shorter part.")
        }
        var needed = Set<Int>()
        for start in joints + objects.filter({ nodes[$0].rest.inheritance != 1 }) {
            var current: Int? = start
            while let index = current, needed.insert(index).inserted { current = nodes[index].parent }
        }
        let chain = needed.sorted()
        var objectSamples = [Int: [Transform]](), jointSamples = [Int: [Transform]](), objectHolds = [Int: [Bool]](), jointHolds = [Int: [Bool]]()
        var stretched = Set<Int>(), slanted = Set<Int>()
        var restScale = [Int: simd_double3x3]()
        for joint in joints {
            let world = placed(nodes[joint].world)
            restScale[joint] = world.rigid.upperLeft3x3.transpose * world.upperLeft3x3
        }
        for (time, _) in samples {
            try Task.checkCancellation()
            var pose = [Int: FBXTransform](), worlds = [Int: simd_double4x4]()
            for (index, channels) in motion.channels { pose[index] = channels.apply(to: nodes[index].rest, at: time) }
            for index in chain {
                let node = nodes[index], transform = pose[index] ?? node.rest
                guard above.contains(index) else { worlds[index] = node.world; continue }
                worlds[index] = transform.world(parent: node.parent.flatMap { worlds[$0] }, parentScale: node.parent.map { (pose[$0] ?? nodes[$0].rest).scale } ?? .one)
            }
            for index in objects {
                let value = objectTransform(index, pose[index] ?? nodes[index].rest) { worlds[$0] ?? nodes[$0].world }
                if value.sheared { slanted.insert(index) }
                objectSamples[index, default: []].append(value.transform)
                objectHolds[index, default: []].append(motion.channels[index]?.holds(at: time) ?? false)
            }
            var rigid = [Int: simd_double4x4]()
            for index in joints {
                let world = placed(worlds[index]!)
                guard world.isFinite else { throw ExchangeError.invalidInput("‘\(nodes[index].model.name)’ has an invalid animated transform.") }
                let still = world.rigid
                rigid[index] = still
                let scale = still.upperLeft3x3.transpose * world.upperLeft3x3 - restScale[index]!
                if max(simd_reduce_max(abs(scale.columns.0)), simd_reduce_max(abs(scale.columns.1)), simd_reduce_max(abs(scale.columns.2))) > 1e-3 { stretched.insert(index) }
                let parent = jointParent(index).map { rigid[$0] ?? placed(nodes[$0].world).rigid }
                jointSamples[index, default: []].append(Self.parts((parent?.inverse ?? matrix_identity_double4x4) * still).transform)
                var holds = motion.channels[index]?.holds(at: time) ?? true, current = nodes[index].parent
                while holds, let ancestor = current {
                    holds = motion.channels[ancestor]?.holds(at: time) ?? true
                    current = nodes[ancestor].parent
                }
                jointHolds[index, default: []].append(holds)
            }
        }

        let ticks = samples.map(\.tick)
        func vectors(_ target: TrackTarget, _ values: [SIMD3<Double>], _ holds: [Bool], rest: SIMD3<Double>) {
            let tolerance = 1e-6
            let keys = Self.reduce(values.count, holds: holds, same: { simd_distance(values[$0], values[$1]) <= tolerance * 1e-3 }) { a, b, m in
                let u = Double(ticks[m] - ticks[a]) / Double(ticks[b] - ticks[a])
                return simd_distance(values[a] + (values[b] - values[a]) * u, values[m]) <= tolerance
            }
            if keys.count == 1, simd_distance(values[0], rest) <= tolerance { return }
            clip.tracks.append(.init(target: target, keyframes: keys.map { .init(tick: ticks[$0.index], value: .vec3(values[$0.index]), interpolation: $0.step ? .step : .linear) }))
        }
        func turns(_ target: TrackTarget, _ raw: [Quatd], _ holds: [Bool], rest: Quatd) {
            // The same rotation has two signs. Stay on one side so that nothing flips.
            var values = raw
            for i in values.indices { values[i] = values[i].ensuredSignContinuity(relativeTo: i == 0 ? rest : values[i - 1]) }
            func gap(_ a: Quatd, _ b: Quatd) -> Double { min(simd_distance(a.xyzw, b.xyzw), simd_distance(a.xyzw, -b.xyzw)) }
            let keys = Self.reduce(values.count, holds: holds, same: { gap(values[$0], values[$1]) <= 1e-9 }) { a, b, m in
                // Long arcs between two keys would take the short way round.
                guard simd_dot(values[a].xyzw, values[b].xyzw) > 0.5 else { return false }
                return gap(Quatd.slerp(values[a], values[b], t: Double(ticks[m] - ticks[a]) / Double(ticks[b] - ticks[a])), values[m]) <= 1e-6
            }
            if keys.count == 1, gap(values[0], rest) <= 1e-7 { return }
            clip.tracks.append(.init(target: target, keyframes: keys.map { .init(tick: ticks[$0.index], value: .quat(values[$0.index]), interpolation: $0.step ? .step : .linear) }))
        }
        for index in objects {
            guard let id = objectIDs[index], let rest = snapshot.objects[id]?.transform, let values = objectSamples[index], let holds = objectHolds[index] else { continue }
            vectors(.objectTranslation(id), values.map(\.translation), holds, rest: rest.translation)
            turns(.objectRotation(id), values.map(\.rotation), holds, rest: rest.rotation)
            vectors(.objectScale(id), values.map(\.scale), holds, rest: rest.scale)
        }
        let rests = Dictionary(snapshot.skeletons.values.flatMap(\.joints).map { ($0.id, $0.restLocalTransform) }, uniquingKeysWith: { a, _ in a })
        for index in joints {
            guard let values = jointSamples[index], let holds = jointHolds[index], let armature = armatureOf[index] else { continue }
            for rig in armatures[armature].rigs {
                guard let id = rig.joints[index], let rest = rests[id] else { continue }
                vectors(.jointTranslation(rig.id, id), values.map(\.translation), holds, rest: rest.translation)
                turns(.jointRotation(rig.id, id), values.map(\.rotation), holds, rest: rest.rotation)
            }
        }
        var outside = false
        for (channel, curve) in shapes {
            let holds = samples.map { curve.holds(at: $0.time) }
            for target in shapeTargets[channel] ?? [] {
                let values = samples.map { curve.value(at: $0.time, rest: 0) / target.full }
                outside = outside || values.contains { !ShapeKey.limits.contains($0) }
                // Rounding just past either end is not a wider range.
                let limited = values.map { abs($0) <= 1e-4 ? max(0, $0) : abs($0 - 1) <= 1e-4 ? min(1, $0) : max(ShapeKey.limits.lowerBound, min(ShapeKey.limits.upperBound, $0)) }
                let keys = Self.reduce(limited.count, holds: holds, same: { abs(limited[$0] - limited[$1]) <= 1e-9 }) { a, b, m in
                    let u = Double(ticks[m] - ticks[a]) / Double(ticks[b] - ticks[a])
                    return abs(limited[a] + (limited[b] - limited[a]) * u - limited[m]) <= 1e-6
                }
                let rest = snapshot.objects[target.object]?.kind.meshData?.shapeKeys.first { $0.id == target.key }?.weight ?? 0
                if keys.count == 1, abs(limited[0] - rest) <= 1e-6 { continue }
                clip.tracks.append(.init(target: .shapeKeyWeight(target.object, target.key), keyframes: keys.map {
                    .init(tick: ticks[$0.index], value: .scalar(limited[$0.index]), interpolation: $0.step ? .step : .linear)
                }))
            }
        }
        if outside { note("Shape keys work from -1000 to 1000 percent. Values beyond that in ‘\(motion.name)’ were limited.") }
        if !stretched.isEmpty { note("Bones cannot change size over time. Scaling of \(Self.list(stretched.map { nodes[$0].model.name })) in ‘\(motion.name)’ was left out.") }
        if !slanted.isEmpty { note("Slanted scale cannot be kept on \(Self.list(slanted.map { nodes[$0].model.name })) in ‘\(motion.name)’.") }
        guard !clip.tracks.isEmpty else {
            note("The clip ‘\(motion.name)’ moves nothing that was imported, so it was left out.")
            return
        }
        snapshot.clips[clip.id] = clip
        snapshot.widenShapeKeysToMotion()
        if snapshot.renderSettings.activeClipID == nil { snapshot.renderSettings.activeClipID = clip.id }
    }

    /// Picks the samples that have to stay keys. A held stretch becomes a step.
    static func reduce(_ count: Int, holds: [Bool], same: (Int, Int) -> Bool, fits: (_ from: Int, _ to: Int, _ middle: Int) -> Bool) -> [(index: Int, step: Bool)] {
        guard count > 1, (1..<count).contains(where: { !same(0, $0) }) else { return count > 0 ? [(0, false)] : [] }
        var result = [(index: Int, step: Bool)](), i = 0
        while i < count - 1 {
            var j = i + 1
            if holds[i] {
                while j < count - 1, holds[j], same(i, j) { j += 1 }
                // A stretch that ends where it began needs no jump.
                result.append((i, !same(i, j)))
            } else {
                while j + 1 < count, !holds[j], j - i < 512, (i + 1...j).allSatisfy({ fits(i, j + 1, $0) }) { j += 1 }
                result.append((i, false))
            }
            i = j
        }
        result.append((count - 1, false))
        return result
    }
}
