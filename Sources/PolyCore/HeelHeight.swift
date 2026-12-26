import Foundation
import simd

/// How high the heels of a figure stand. The feet tilt over their balls, the toes stay flat, and everything above rises with the ankles.
struct HeelStand {
    typealias V = SIMD3<Double>
    let body: HumanBones, up: V
    /// Heel above the ball of the foot now, and the way between both along the sole. Lengths are in the space of the armature.
    let height: Double, length: Double, ballAboveHeel: Double
    private typealias Sample = (up: Double, forward: Double, weight: Double)
    private let heelSamples, toeSamples: [Sample]

    init(_ figure: SceneObject, _ mesh: MeshHandle, rig: SkeletonResource, seen: simd_double4x4) throws {
        let body = try HumanBones(rig), up = body.up
        (self.body, self.up) = (body, up)
        guard body.left.toes != nil, body.right.toes != nil, let skin = figure.kind.meshData?.skinBinding else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” has no toe bones, so its feet cannot bend. Heels need a figure with toes.")
        }
        let side = body.left, rest = rig.restWorldMatrices(), index = Dictionary(uniqueKeysWithValues: rig.joints.enumerated().map { ($1.id, $0) })
        let ball = rest[side.toes!]!.transformPoint(.zero), foot = index[side.foot]!, toes = index[side.toes!]!
        var own = [V](), front = [V](), rear = [Sample](), tip = [Sample]()
        for vertex in mesh.vertices {
            guard let pull = skin.vertexWeights[vertex.id] else { continue }
            let most = Int(pull.jointIndices[(0..<4).max { pull.weights[$0] < pull.weights[$1] } ?? 0]), p = seen.transformPoint(V(pgVec3d: vertex.position))
            guard most == foot || most == toes else { continue }
            let weight = (0..<4).reduce(0.0) { $0 + (Int(pull.jointIndices[$1]) == foot ? Double(pull.weights[$1]) : 0) }
            let sample = (simd_dot(p - ball, up), simd_dot(p - ball, body.forward), weight)
            if most == foot { own.append(p); rear.append(sample) } else { front.append(p); tip.append(sample) }
        }
        let ways = own.map { simd_dot($0, body.forward) }
        guard let back = ways.min(), let ahead = ways.max(), ahead > back, let floor = front.map({ simd_dot($0, up) }).min() else {
            throw PolyCoreError.invalidOperation("“\(figure.name)” has no skin that follows its feet and toes.")
        }
        guard let heel = own.filter({ simd_dot($0, body.forward) <= back + (ahead - back) * 0.3 }).min(by: { simd_dot($0, up) < simd_dot($1, up) }) else {
            throw PolyCoreError.invalidOperation("The back of the foot has no measurable heel.")
        }
        let border = back + (ahead - back) * 0.3 - simd_dot(ball, body.forward)
        heelSamples = rear.filter { $0.forward <= border + 1e-10 }
        toeSamples = tip
        let way = simd_dot(ball - heel, body.forward), high = max(0, simd_dot(heel, up) - floor)
        guard way.isFinite, way > 1e-9 else {
            throw PolyCoreError.invalidOperation("The heel must sit behind the ball of the foot.")
        }
        // Less than a thousandth of a leg is a flat foot.
        let stands = high < simd_distance(rest[side.thigh]!.transformPoint(.zero), ball) * 0.001 ? 0 : high
        ballAboveHeel = simd_dot(ball - heel, up)
        (height, length) = (stands, hypot(way, ballAboveHeel))
    }

    /// The steepest foot that still stands.
    static let steepest = 50.0
    var highest: Double { max(0, height + ballAboveHeel + length * sin(Self.steepest * .pi / 180)) }

    /// Degrees that a foot tilts further to reach a height.
    func tilt(to goal: Double) -> Double {
        // On a curved heel a different point touches first at each tilt. Undo
        // the weighted turn around the ball and find where the two soles meet.
        if goal < height {
            var lower = 0.0, upper = Self.steepest * .pi / 180
            for _ in 0..<32 {
                let mid = (lower + upper) * 0.5, c = cos(mid), s = sin(mid)
                func low(_ end: [Sample]) -> Double {
                    end.reduce(Double.infinity) { best, p in
                        let a = 1 + p.weight * (c - 1), b = p.weight * s
                        return min(best, (a * p.up + b * p.forward) / (a * a + b * b))
                    }
                }
                if low(heelSamples) - low(toeSamples) > goal { lower = mid } else { upper = mid }
            }
            return -upper * 180 / .pi
        }
        // The toe joint is above the sole. Preserve its actual vertical offset
        // when tilting and reversing the same foot about that pivot.
        func angle(_ h: Double) -> Double { asin(min(1, max(-1, h / length))) }
        return (angle(ballAboveHeel) - angle(ballAboveHeel + height - goal)) * 180 / .pi
    }
}

public extension DocumentSnapshot {
    /// The rig and the measured feet of a figure.
    private func heelStand(of wearer: ObjectID) throws -> (stand: HeelStand, rig: SkeletonResource, meter: Double) {
        guard let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID] else { throw PolyCoreError.invalidOperation("Choose a character.") }
        guard let binding = data.skinBinding, let rig = skeletons[binding.skeletonID] else { throw PolyCoreError.invalidOperation("“\(figure.name)” follows no armature. Heels need a character with bones.") }
        let place = rigPlace(of: rig) ?? matrix_identity_double4x4, stand = try HeelStand(figure, mesh, rig: rig, seen: matrix(of: wearer, asSeenBy: rig))
        let meter = simd_length(place.transformDirection(stand.up))
        guard meter.isFinite, meter > 1e-9 else { throw PolyCoreError.invalidOperation("The armature has no height.") }
        return (stand, rig, meter)
    }

    /// Meters from the floor to the heel of a figure, and the most its feet allow.
    func heelHeight(of wearer: ObjectID) throws -> (height: Double, most: Double) {
        let (stand, _, meter) = try heelStand(of: wearer)
        return (stand.height * meter, stand.highest * meter)
    }

    /// Clips in which layers move this figure. Their own keys do not follow a new heel height yet.
    func layeredClips(of wearer: ObjectID) -> [String] {
        guard let id = objects[wearer]?.kind.meshData?.skinBinding?.skeletonID, let rig = skeletons[id] else { return [] }
        let bones = Set(rig.joints.map { TrackTarget.jointRotation(id, $0.id) })
        return clips.values.filter { clip in clip.action?.layers.isEmpty == false && !bones.isDisjoint(with: clip.actionTargets(in: self)) }.map(\.name).sorted()
    }

    /// What has to happen to the feet before a figure puts on or takes off boots with a block heel. A heel height of its own stays, and so do feet that cannot bend.
    internal func heelsCommand(for pieces: [Garment], on wearer: ObjectID) -> DocumentCommand? {
        let wants = pieces.contains(where: \.isHeeled), had = wardrobe(on: wearer).contains(where: \.isHeeled)
        guard wants != had, let (stand, rig, meter) = try? heelStand(of: wearer), wants == (stand.height == 0) else { return nil }
        let heights = rig.restWorldMatrices().values.map { simd_dot($0.transformPoint(.zero), stand.up) }, tall = (heights.max() ?? 0) - (heights.min() ?? 0)
        return try? heelHeightCommand(wants ? min(tall * 0.022, stand.highest) * meter : 0, on: wearer)
    }

    /// Lets a figure stand on heels of this height, in one undo step. Everything that follows its bones goes along, and so do its poses and moves: a foot that stood flat stands on its ball and its heel.
    func heelHeightCommand(_ meters: Double, on wearer: ObjectID) throws -> DocumentCommand {
        let (stand, rig, meter) = try heelStand(of: wearer)
        guard meters.isFinite, meters >= 0, meters <= stand.highest * meter else {
            throw PolyCoreError.invalidOperation("The heels of this figure go from 0 to \(String(format: "%.3f", stand.highest * meter)) meters.")
        }
        // Nothing is touched when the figure stands that high already.
        guard abs(meters / meter - stand.height) > stand.length * 1e-4 else { return .batch(commands: [], label: "Heel Height") }
        let old = rig.restWorldMatrices(), tilt = Quatd(axis: stand.body.side, angleDegrees: stand.tilt(to: meters / meter))
        var next = rig, lift = 0.0, turns = [JointID: Quatd]()
        for isLeft in [true, false] {
            let side = stand.body.side(isLeft: isLeft), toes = side.toes!, foot = old[side.foot]!
            let reach = old[toes]!.transformPoint(.zero) - foot.transformPoint(.zero)
            lift += simd_dot(reach - tilt.rotate(reach), stand.up) / 2
            // The same tilt, as the foot itself sees it.
            let own = (try Transform.decompose(matrix: foot)).rotation, turn = own.inverse * tilt * own
            turns[side.foot] = turn
            for bone in rig.joints where bone.parentJointID == side.foot { turns[bone.id] = turn.inverse }
        }
        let rise = stand.up * lift, feet = Set([stand.body.left.foot, stand.body.right.foot]), roots = Set(rig.joints.filter { $0.parentJointID == nil }.map(\.id))
        /// A foot tilts after its own turn, and what hangs on it tilts back before its own.
        func turned(_ q: Quatd, _ id: JointID) -> Quatd { turns[id].map { feet.contains(id) ? q * $0 : $0 * q } ?? q }
        func moved(_ t: Transform, _ id: JointID) -> Transform {
            var t = t
            t.rotation = turned(t.rotation, id).normalized() ?? t.rotation
            if roots.contains(id) { t.translation += rise }
            return t
        }
        for i in next.joints.indices { next.joints[i].restLocalTransform = moved(next.joints[i].restLocalTransform, next.joints[i].id) }
        for (id, pose) in next.poseOverrides { next.poseOverrides[id] = moved(pose, id) }
        for i in next.ikConstraints.indices {
            next.ikConstraints[i].targetWorldPosition += rise
            next.ikConstraints[i].poleTargetPosition = next.ikConstraints[i].poleTargetPosition.map { $0 + rise }
        }
        if var settings = next.rigAuthoring {
            // Saved poses count from rest. What hangs on a foot needs nothing, a foot turns about its own new axes.
            for foot in feet {
                guard let before = rig.joints.first(where: { $0.id == foot }), let after = next.joints.first(where: { $0.id == foot }) else { continue }
                for p in settings.poses.indices { settings.poses[p].joints = settings.poses[p].joints.map { $0.jointID == foot ? RigJointPose(moved($0.applied(to: before), foot), relativeTo: after) : $0 } }
            }
            for i in settings.correctives.indices { settings.correctives[i].rotation = turned(settings.correctives[i].rotation, settings.correctives[i].jointID) }
            next.rigAuthoring = settings
        }
        next.recomputeInverseBindMatrices()
        var commands: [DocumentCommand] = [.updateSkeleton(skeleton: next)]

        // Skin and clothes take on the new rest shape, each point with the bones that it follows.
        let now = next.restWorldMatrices(), change = rig.joints.map { now[$0.id]! * old[$0.id]!.inverse }
        // Undo the blend used to raise the heel. Blending inverse bone transforms
        // instead leaves a permanent dent where ankle and toe weights overlap.
        let lowering = meters / meter < stand.height
        let reverse = lowering ? change.map { $0.inverse } : []
        var done = Set<MeshID>()
        for id in objectOrder {
            guard let data = objects[id]?.kind.meshData, let skin = data.skinBinding, skin.skeletonID == rig.id, let mesh = meshes[data.meshID], done.insert(data.meshID).inserted else { continue }
            let seen = matrix(of: id, asSeenBy: rig), back = seen.inverse
            let points = mesh.vertices.map { vertex -> SIMD3<Double> in
                let p = SIMD3<Double>(pgVec3d: vertex.position)
                guard let pull = skin.vertexWeights[vertex.id] else { return p }
                let q = seen.transformPoint(p), total = (0..<4).reduce(0.0) { $0 + Double(pull.weights[$1]) }
                guard total > 0 else { return p }
                if lowering {
                    var blend = simd_double4x4(0)
                    for i in 0..<4 where pull.weights[i] > 0 {
                        blend += reverse[Int(pull.jointIndices[i])] * (Double(pull.weights[i]) / total)
                    }
                    if abs(simd_determinant(blend)) > 1e-12 {
                        return back.transformPoint(blend.inverse.transformPoint(q))
                    }
                }
                return back.transformPoint((0..<4).reduce(SIMD3<Double>.zero) { $0 + (pull.weights[$1] > 0 ? change[Int(pull.jointIndices[$1])].transformPoint(q) * (Double(pull.weights[$1]) / total) : .zero) })
            }
            guard let shaped = mesh.bent(to: points) else { throw PolyCoreError.invalidOperation("“\(objects[id]?.name ?? "This mesh")” cannot take on the new shape of the feet.") }
            commands.append(.replaceMesh(meshID: data.meshID, newMesh: shaped, label: "Heel Height"))
        }

        // Goals of feet, hands, knees and elbows rise with the body. A thing that a hand reaches for stays where it is.
        let legs = Set(rig.ikConstraints.flatMap(\.objectIDs).filter { if case .empty = objects[$0]?.kind { true } else { false } }), place = rigPlace(of: rig) ?? matrix_identity_double4x4
        var rises = [ObjectID: SIMD3<Double>](), places = [ObjectID: Transform]()
        for id in legs {
            // One that hangs on another goal goes along with it.
            guard var spot = objects[id]?.transform, !ancestors(of: id).contains(where: legs.contains) else { continue }
            let above = objects[id]?.parentID.map { worldMatrix(objectID: $0) } ?? matrix_identity_double4x4, own = above.inverse.transformDirection(place.transformDirection(rise))
            spot.translation += own
            (rises[id], places[id]) = (own, spot)
        }
        if !places.isEmpty { commands.append(.transformObjects(transforms: places, label: "Heel Height")) }

        // The goal of each foot, for clips in which the foot rolls.
        var soles = [ObjectID: SoleReach]()
        if let figure = objects[wearer], let data = figure.kind.meshData, let mesh = meshes[data.meshID], let skin = data.skinBinding {
            for goal in rig.ikConstraints {
                guard let target = goal.targetObjectID, rises[target] != nil, let side = [stand.body.left, stand.body.right].first(where: { $0.foot == goal.endEffectorJointID }), let toes = side.toes else { continue }
                soles[target] = SoleReach(foot: side.foot, toes: toes, from: rig, to: next, up: stand.up, skin: mesh.vertices.compactMap { vertex in
                    skin.vertexWeights[vertex.id].map { (matrix(of: wearer, asSeenBy: rig).transformPoint(SIMD3(pgVec3d: vertex.position)), $0) }
                })
            }
        }
        for clip in clips.values.sorted(by: { $0.id < $1.id }) {
            for track in clip.tracks {
                func change(_ value: (KeyframeValue) -> KeyframeValue, slope: ([Double]) -> [Double] = { $0 }) {
                    for var key in track.keyframes {
                        key.value = value(key.value)
                        (key.inTangent, key.outTangent) = (key.inTangent.map(slope), key.outTangent.map(slope))
                        commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key))
                    }
                }
                func higher(_ way: SIMD3<Double>) { change { if case .vec3(let v) = $0 { .vec3(v + way) } else { $0 } } }
                switch track.target {
                case .jointTranslation(rig.id, let joint) where roots.contains(joint): higher(rise)
                case .objectTranslation(let id):
                    guard let way = rises[id] else { break }
                    guard let sole = soles[id], abs(lift) > 1e-12 else { higher(way); break }
                    // A foot that rolls needs less or more than one that stands flat, so that its lowest point stays where it was.
                    let ticks = track.keyframes.map(\.tick), shares = ticks.map { sole.lift(in: clip, at: $0) / lift }
                    for (i, old) in track.keyframes.enumerated() {
                        var key = old
                        if case .vec3(let v) = key.value { key.value = .vec3(v + way * shares[i]) }
                        let a = max(0, i - 1), b = min(ticks.count - 1, i + 1), seconds = TimeClock.ticksToSeconds(ticks[b] - ticks[a])
                        let slope = seconds > 0 ? way * ((shares[b] - shares[a]) / seconds) : .zero
                        func more(_ t: [Double]) -> [Double] { t.count == 3 ? [t[0] + slope.x, t[1] + slope.y, t[2] + slope.z] : t }
                        (key.inTangent, key.outTangent) = (key.inTangent.map(more), key.outTangent.map(more))
                        commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key))
                    }
                case .jointRotation(rig.id, let joint) where turns[joint] != nil:
                    change({ if case .quat(let q) = $0 { .quat(turned(q, joint)) } else { $0 } }, slope: {
                        guard $0.count == 4 else { return $0 }
                        let q = turned(Quatd(x: $0[0], y: $0[1], z: $0[2], w: $0[3]), joint)
                        return [q.x, q.y, q.z, q.w]
                    })
                default: break
                }
            }
        }
        return .batch(commands: commands, label: "Heel Height")
    }

    private func ancestors(of id: ObjectID) -> [ObjectID] {
        var all = [ObjectID](), next = objects[id]?.parentID
        while let one = next, !all.contains(one) { all.append(one); next = objects[one]?.parentID }
        return all
    }
}

/// How low the sole of one foot reaches as it turns, before and after a change of its rest shape.
private struct SoleReach {
    typealias V = SIMD3<Double>
    private let rig: SkeletonResource, up: V, chain: [Int], ends: (foot: JointID, toes: JointID), rest: [JointID: Quatd]
    /// Points of the foot from its ankle and of the toes from their joint, and the way from the ankle to that joint, before and after.
    private var foot = [[V]](), toes = [[V]](), ball = [V]()

    init(foot: JointID, toes: JointID, from old: SkeletonResource, to new: SkeletonResource, up: V, skin: [(V, VertexSkinInfluence)]) {
        (rig, self.up, ends) = (old, up, (foot, toes))
        let index = Dictionary(uniqueKeysWithValues: old.joints.enumerated().map { ($1.id, $0) }), before = old.restWorldMatrices(), after = new.restWorldMatrices()
        rest = before.compactMapValues { try? Transform.decompose(matrix: $0).rotation }
        var path = [Int](), at: JointID? = toes
        while let id = at, let i = index[id], !path.contains(i) { path.append(i); at = old.joints[i].parentJointID }
        chain = path.reversed()
        for worlds in [before, after] {
            func points(_ bone: JointID) -> [V] {
                guard let i = index[bone], let was = before[bone], let now = worlds[bone] else { return [] }
                let move = now * was.inverse, joint = now.transformPoint(.zero)
                let all = skin.filter { pull in (0..<4).contains { pull.1.weights[$0] >= 0.5 && Int(pull.1.jointIndices[$0]) == i } }.map { move.transformPoint($0.0) - joint }
                // Only the outermost points can ever touch the ground.
                let side = (0..<3).map { k -> V in var v = V.zero; v[k] = 1; return v }.min { abs(simd_dot($0, up)) < abs(simd_dot($1, up)) }!, a = simd_normalize(simd_cross(up, side)), b = simd_cross(up, a)
                return (0..<16).flatMap { k -> [V] in
                    let t = Double(k) * .pi / 8, level = a * cos(t) + b * sin(t)
                    return [0.0, 0.5, 1.2].compactMap { steep in all.max { simd_dot($0, level * steep - up) < simd_dot($1, level * steep - up) } }
                }
            }
            self.foot.append(points(foot))
            self.toes.append(points(toes))
            ball.append((worlds[toes]?.transformPoint(.zero) ?? .zero) - (worlds[foot]?.transformPoint(.zero) ?? .zero))
        }
    }

    /// How much higher the ankle has to be at this moment.
    func lift(in clip: AnimationClip, at tick: Int64) -> Double {
        var turn = Quatd.identity, turns = [JointID: Quatd]()
        for i in chain {
            let bone = rig.joints[i]
            turn = turn * (clip.rotation(of: bone.id, in: rig.id, at: tick) ?? bone.restLocalTransform.rotation)
            turns[bone.id] = turn
        }
        // Turned from rest, which is the same for both shapes.
        guard let f = turns[ends.foot], let t = turns[ends.toes], let f0 = rest[ends.foot], let t0 = rest[ends.toes] else { return 0 }
        let own = f * f0.inverse, tip = t * t0.inverse
        func low(_ k: Int) -> Double? {
            let joint = simd_dot(own.rotate(ball[k]), up)
            return (foot[k].map { simd_dot(own.rotate($0), up) } + toes[k].map { joint + simd_dot(tip.rotate($0), up) }).min()
        }
        guard let a = low(0), let b = low(1) else { return 0 }
        return a - b
    }
}

private extension AnimationClip {
    /// The turn of a bone at a moment, from its own keys.
    func rotation(of bone: JointID, in rig: SkeletonID, at tick: Int64) -> Quatd? {
        guard let keys = tracks.first(where: { $0.target == .jointRotation(rig, bone) })?.keyframes, let after = keys.firstIndex(where: { $0.tick >= tick }) ?? keys.indices.last else { return nil }
        func turn(_ i: Int) -> Quatd? { if case .quat(let q) = keys[i].value { q } else { nil } }
        guard after > 0, keys[after].tick > tick, let a = turn(after - 1), let b = turn(after) else { return turn(after) }
        return Quatd.slerp(a, b, t: Double(tick - keys[after - 1].tick) / Double(keys[after].tick - keys[after - 1].tick))
    }
}
