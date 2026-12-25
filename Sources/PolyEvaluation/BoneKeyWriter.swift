import Foundation
import PolyCore
import simd

/// Rewrites the keys of bones whose parent is gone, so that they move through the world as before.
struct BoneKeyWriter {
    let before: SkeletonResource, after: SkeletonResource, gone: Set<JointID>, height: Double
    private let old: [JointID: JointNode], new: [JointID: JointNode], bridged: [JointID: [JointID]], connected: Set<JointID>

    init(before: SkeletonResource, after: SkeletonResource, gone: Set<JointID>, height: Double) {
        self.before = before
        self.after = after
        self.gone = gone
        self.height = height
        old = Dictionary(uniqueKeysWithValues: before.joints.map { ($0.id, $0) })
        new = Dictionary(uniqueKeysWithValues: after.joints.map { ($0.id, $0) })
        bridged = before.bonesBridged(without: gone)
        connected = Set(before.rigAuthoring?.connectedJoints ?? [])
    }

    private enum Channel: CaseIterable { case place, turn, size }
    private typealias Lane = (track: AnimationTrack, channel: ActionChannel?)

    private func lane(_ target: TrackTarget) -> (bone: JointID, channel: Channel)? {
        switch target {
        case .jointTranslation(before.id, let bone): (bone, .place)
        case .jointRotation(before.id, let bone): (bone, .turn)
        case .jointScale(before.id, let bone): (bone, .size)
        default: nil
        }
    }

    private func target(_ bone: JointID, _ channel: Channel) -> TrackTarget {
        switch channel {
        case .place: .jointTranslation(before.id, bone)
        case .turn: .jointRotation(before.id, bone)
        case .size: .jointScale(before.id, bone)
        }
    }

    /// Nil when nothing in the clip has to change.
    func rewritten(_ clip: AnimationClip) throws -> AnimationClip? {
        var lanes = [JointID: [Channel: Lane]]()
        for track in clip.tracks where !track.keyframes.isEmpty {
            guard let (bone, channel) = lane(track.target), old[bone] != nil else { continue }
            lanes[bone, default: [:]][channel] = (track, clip.action?.channels.first { $0.trackID == track.id })
        }
        guard lanes.keys.contains(where: { gone.contains($0) || bridged[$0] != nil }) else { return nil }
        var next = clip, dropped = Set<TrackID>()
        for track in clip.tracks { if let (bone, _) = lane(track.target), gone.contains(bone) { dropped.insert(track.id) } }
        for joint in before.joints {
            guard let between = bridged[joint.id], (between + [joint.id]).contains(where: { lanes[$0] != nil }) else { continue }
            let own = lanes[joint.id] ?? [:]
            var made = between.contains { lanes[$0] != nil } ? try sampled(joint.id, between, lanes, clip) : try carried(joint.id, between, own, lanes, clip)
            // What came from the swing of hair and skirts still does, so that it can be worked out anew.
            if (between + [joint.id]).allSatisfy({ (lanes[$0] ?? [:]).values.allSatisfy(\.track.isSwing) }) { for i in made.indices { made[i].lane.track = made[i].lane.track.markedAsSwing() } }
            for channel in Channel.allCases {
                let track = made.first { $0.channel == channel }?.lane, was = own[channel]?.track.id
                if let was, let i = next.tracks.firstIndex(where: { $0.id == was }) {
                    if let track {
                        next.tracks[i] = track.track
                        if let k = next.action?.channels.firstIndex(where: { $0.trackID == was }) { if let channel = track.channel { next.action?.channels[k] = channel } }
                    } else { dropped.insert(was) }
                } else if let track { next.tracks.append(track.track) }
            }
        }
        next.tracks.removeAll { dropped.contains($0.id) }
        next.action?.channels.removeAll { dropped.contains($0.trackID) }
        return next
    }

    // MARK: - One bone

    private func still(_ bone: JointID) -> Transform { before.poseOverrides[bone] ?? old[bone]?.restLocalTransform ?? .identity }

    /// Where a bone is below its parent, as the evaluator sees it.
    private func local(_ bone: JointID, _ lanes: [Channel: Lane]?, at tick: Int64) -> Transform {
        var result = still(bone)
        if connected.contains(bone) { result.translation = old[bone]?.restLocalTransform.translation ?? .zero }
        guard let lanes else { return result }
        if let lane = lanes[.place], !connected.contains(bone) { result.translation = AnimationEvaluator.sampleVec3(track: lane.track, at: tick, defaultValue: result.translation, channel: lane.channel) }
        if let lane = lanes[.turn] { result.rotation = AnimationEvaluator.sampleQuaternion(track: lane.track, at: tick, defaultValue: result.rotation, channel: lane.channel).normalized() ?? result.rotation }
        if let lane = lanes[.size] {
            let size = AnimationEvaluator.sampleVec3(track: lane.track, at: tick, defaultValue: result.scale, channel: lane.channel)
            if size.isFinite, simd_abs(size).min() >= Transform.minScaleMagnitude { result.scale = size }
        }
        return result
    }

    private func joined(_ bones: [JointID], _ lanes: [JointID: [Channel: Lane]], at tick: Int64) throws -> Transform {
        do { return try Transform.decompose(matrix: bones.reduce(matrix_identity_double4x4) { $0 * local($1, lanes[$1], at: tick).matrix }) } catch {
            throw PolyCoreError.invalidOperation("“\(old[bones.last ?? JointID()]?.name ?? "")” cannot do without the bones above it, because a clip stretches them in one direction.")
        }
    }

    private typealias Made = [(channel: Channel, lane: Lane)]

    /// The bones that go do not move in this clip. The keys keep their times, curves and names, and only stand in the axes of another bone.
    private func carried(_ bone: JointID, _ between: [JointID], _ own: [Channel: Lane], _ lanes: [JointID: [Channel: Lane]], _ clip: AnimationClip) throws -> Made {
        let base = try joined(between, [:], at: 0), even = abs(base.scale.x - base.scale.y) < 1e-9 && abs(base.scale.x - base.scale.z) < 1e-9 && base.scale.x > 0
        // Modifiers and bends of single axes do not survive a turn.
        guard even, own.values.allSatisfy({ $0.channel?.modifiers.isEmpty ?? true }), own[.place]?.track.extrapolation.worksOnRotation ?? true else { return try sampled(bone, between, lanes, clip) }
        let matrix = base.matrix
        func turned(_ slope: [Double]?) -> [Double]? {
            guard let slope, slope.count == 3 else { return slope }
            let v = matrix.transformDirection([slope[0], slope[1], slope[2]])
            return [v.x, v.y, v.z]
        }
        return Channel.allCases.compactMap { channel in
            guard var lane = own[channel] else { return nil }
            lane.track.target = target(bone, channel)
            for i in lane.track.keyframes.indices {
                switch (channel, lane.track.keyframes[i].value) {
                case (.place, .vec3(let v)):
                    lane.track.keyframes[i].value = .vec3(matrix.transformPoint(v))
                    lane.track.keyframes[i].inTangent = turned(lane.track.keyframes[i].inTangent)
                    lane.track.keyframes[i].outTangent = turned(lane.track.keyframes[i].outTangent)
                case (.turn, .quat(let q)): lane.track.keyframes[i].value = .quat((base.rotation * q).normalized() ?? q)
                case (.size, .vec3(let v)):
                    lane.track.keyframes[i].value = .vec3(v * base.scale.x)
                    lane.track.keyframes[i].inTangent = lane.track.keyframes[i].inTangent?.map { $0 * base.scale.x }
                    lane.track.keyframes[i].outTangent = lane.track.keyframes[i].outTangent?.map { $0 * base.scale.x }
                default: break
                }
            }
            return (channel, lane)
        }
    }

    /// Several bones move, and their motion becomes that of one. Keys go where one of them had a key, and in between only where the way bends.
    private func sampled(_ bone: JointID, _ between: [JointID], _ lanes: [JointID: [Channel: Lane]], _ clip: AnimationClip) throws -> Made {
        let bones = between + [bone], tracks = bones.flatMap { id in Channel.allCases.compactMap { lanes[id]?[$0]?.track } }
        var ticks = Set(tracks.flatMap { $0.keyframes.map(\.tick) })
        guard var first = ticks.min(), var last = ticks.max() else { return [] }
        // Repeats go on when all of them repeat together. Otherwise they are written out as far as the clip goes.
        var beyond = tracks.first?.extrapolation ?? .constant
        let isTogether = beyond.worksOnRotation && tracks.allSatisfy { $0.extrapolation == beyond && $0.keyframes.first?.tick == first && $0.keyframes.last?.tick == last }
        if !isTogether {
            let isOpen = tracks.contains { $0.extrapolation != .constant } || lanes.contains { id, all in bones.contains(id) && all.values.contains { !($0.channel?.modifiers.isEmpty ?? true) } }
            if isOpen {
                first = min(first, clip.startTick)
                last = max(last, clip.terminalKeyTick ?? clip.endTick)
                ticks.formUnion([first, last])
            }
            beyond = .constant
        }
        let holds = tracks.allSatisfy { $0.keyframes.allSatisfy { $0.interpolation == .step } }
        var grid = ticks
        if !holds {
            let from = Int((clip.frame(atTick: first)).rounded(.up)), to = Int(clip.frame(atTick: last).rounded(.down))
            if from <= to, to - from <= 100_000 { for frame in from...to { grid.insert(clip.tick(atFrame: frame)) } }
        }
        let times = grid.filter { (first...last).contains($0) }.sorted()
        var values = [Transform]()
        for tick in times {
            var one = try joined(bones, lanes, at: tick)
            if let before = values.last, Quatd.dot(before.rotation, one.rotation) < 0 { one.rotation = Quatd(x: -one.rotation.x, y: -one.rotation.y, z: -one.rotation.z, w: -one.rotation.w) }
            values.append(one)
        }

        let base = after.poseOverrides[bone] ?? new[bone]?.restLocalTransform ?? .identity
        let small = height * 1e-7
        let moves = values.contains { simd_distance($0.translation, base.translation) > small }, turns = tracks.contains { lane($0.target)?.channel == .turn } || values.contains { $0.rotation.angularDistanceRadians(to: base.rotation) > 1e-7 }
        let grows = values.contains { simd_distance($0.scale, base.scale) > 1e-7 }
        return Channel.allCases.compactMap { channel in
            guard channel == .place ? moves : channel == .turn ? turns : grows else { return nil }
            func value(_ i: Int) -> KeyframeValue { channel == .place ? .vec3(values[i].translation) : channel == .turn ? .quat(values[i].rotation) : .vec3(values[i].scale) }
            func gap(_ i: Int, _ a: Int, _ b: Int) -> Double {
                let t = Double(times[i] - times[a]) / Double(times[b] - times[a])
                switch channel {
                case .place: return simd_distance(values[i].translation, simd_mix(values[a].translation, values[b].translation, V3(repeating: t))) / (height * 1e-5)
                case .turn: return values[i].rotation.angularDistanceRadians(to: Quatd.slerp(values[a].rotation, values[b].rotation, t: t)) / 2e-5
                case .size: return simd_distance(values[i].scale, simd_mix(values[a].scale, values[b].scale, V3(repeating: t))) / 1e-5
                }
            }
            var stay = times.indices.filter { ticks.contains(times[$0]) }
            if !holds {
                var open = zip(stay, stay.dropFirst()).map { ($0, $1) }
                while let (a, b) = open.popLast() {
                    guard b - a > 1, let worst = ((a + 1)..<b).map({ ($0, gap($0, a, b)) }).max(by: { $0.1 < $1.1 }), worst.1 > 1 else { continue }
                    stay.append(worst.0)
                    open += [(a, worst.0), (worst.0, b)]
                }
                stay.sort()
            }
            let was = lanes[bone]?[channel]
            let keys = stay.map { Keyframe(tick: times[$0], value: value($0), interpolation: holds ? .step : .linear) }
            let track = AnimationTrack(id: was?.track.id ?? TrackID(), target: target(bone, channel), keyframes: keys, extrapolation: beyond)
            return (channel, (track, was?.channel.map { ActionChannel(trackID: $0.trackID, group: $0.group) }))
        }
    }

    private typealias V3 = SIMD3<Double>
}
