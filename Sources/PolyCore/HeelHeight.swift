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

    /// The records of block heels whose foot is still here.
    func standing(_ heels: [BlockHeel]) -> [BlockHeel] {
        let feet = Dictionary(uniqueKeysWithValues: Set(heels.map(\.rig)).map { rig in (rig, Set(skeletons[rig]?.joints.map(\.id) ?? [])) })
        return heels.filter { feet[$0.rig]?.contains($0.foot) == true }
    }

    /// A foot that was just removed takes its record along. One that was missing before, as an older version can leave it, stays as it is.
    internal mutating func forgetHeels(ofFeetGoneFrom before: [SkeletonID: SkeletonResource]) {
        var gone = [SkeletonID: Set<JointID>]()
        for (id, old) in before {
            guard let now = skeletons[id] else { continue }
            let lost = Set(old.joints.map(\.id)).subtracting(now.joints.map(\.id))
            if !lost.isEmpty { gone[id] = lost }
        }
        guard !gone.isEmpty else { return }
        for id in clips.keys {
            guard let heels = clips[id]?.blockHeels else { continue }
            let kept = heels.filter { gone[$0.rig]?.contains($0.foot) != true }
            if kept.count < heels.count { clips[id]?.setBlockHeels(kept) }
        }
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
        return try? heelHeightCommand(wants ? min(tall * 0.022, stand.highest) * meter : 0, on: wearer, withBoots: true)
    }

    /// Lets a figure stand on heels of this height, in one undo step. Everything that follows its bones goes along, and so do its poses and moves: a foot that stood flat stands on its ball and its heel.
    func heelHeightCommand(_ meters: Double, on wearer: ObjectID) throws -> DocumentCommand { try heelHeightCommand(meters, on: wearer, withBoots: false) }

    /// `withBoots` says that boots with a block heel go on or come off with it. Then the block below the raised heel stands on the ground, not the skin.
    private func heelHeightCommand(_ meters: Double, on wearer: ObjectID, withBoots: Bool) throws -> DocumentCommand {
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

        // Check for hand edits against the original head and mesh. Even a rigid
        // lift changes the last bits of vertex positions, and longer locks may
        // meet the shoulders differently when laid out on the raised body.
        let locks = hair(on: wearer).filter { objects[$0]?.hair?.layers == nil }
        if !locks.isEmpty, let before = try? dressedHead(of: wearer) {
            // Measure the new head without applying the command early. A locked
            // mesh must still refuse the entire dress operation at commit time.
            var raised = self
            raised.skeletons[rig.id] = next
            for case .replaceMesh(let meshID, let mesh, _, _) in commands { raised.meshes[meshID] = mesh }
            if let after = try? raised.dressedHead(of: wearer) {
                for id in locks {
                    commands += try layingHair(id, from: before, to: after, isShort: true)
                }
            }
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
                soles[target] = SoleReach(foot: side.foot, toes: toes, from: rig, to: next, flat: lowering ? 1 : 0, up: stand.up, forward: stand.body.forward, skin: mesh.vertices.compactMap { vertex in
                    skin.vertexWeights[vertex.id].map { (matrix(of: wearer, asSeenBy: rig).transformPoint(SIMD3(pgVec3d: vertex.position)), $0) }
                })
            }
        }
        let moves = clips.values.sorted { $0.id < $1.id }
        // The feet that can stand on a block, by their bone. One with several goals, or that shares its goal, is led only in part or by a longer chain, or whose knee
        // points at something that hangs on a goal, keeps the skin on the ground. Once a clip stands on the block, only its goal counts, whatever led the foot meanwhile.
        var leaders = [JointID: LegReach](), feetOfGoals = [ObjectID: Set<JointID>]()
        for goal in rig.ikConstraints { if let id = goal.targetObjectID { feetOfGoals[id, default: []].insert(goal.endEffectorJointID) } }
        if abs(lift) > 1e-12 {
            for side in [stand.body.left, stand.body.right] {
                let own = rig.ikConstraints.filter { $0.endEffectorJointID == side.foot }
                // A goal that was added on heels comes after the one that was there.
                guard let goal = own.first, let id = goal.targetObjectID, let sole = soles[id] else { continue }
                func seat(_ id: ObjectID) -> simd_double4x4 { place.inverse * (objects[id]?.parentID.map { worldMatrix(objectID: $0) } ?? matrix_identity_double4x4) }
                let pole = goal.poleObjectID.flatMap { pole in objects[pole].map { (id: pole, seat: seat(pole), rest: $0.transform.translation) } }
                let isFree = own.count == 1 && feetOfGoals[id]?.count == 1 && goal.poleObjectID.map { !ancestors(of: $0).contains(where: legs.contains) } ?? true
                leaders[side.foot] = LegReach(sole: sole, side: side, body: stand.body, goal: goal, isFree: isFree, target: id, seat: seat(id), pole: pole, rise: rise)
            }
        }
        for clip in moves {
            let keys = ClipKeys(clip)
            // Boots that go on bring the block. What it adds to each foot is written down, and exactly that comes off again once the feet are flat.
            // Without that note the skin stays on the ground, as it did before there was one. A clip changes as a whole, so both feet need a goal that leads them.
            // An older version does not know the note. One that is left on flat feet says nothing any more.
            let known = stand.height > stand.length * 1e-4 ? (clip.blockHeels ?? []).filter { $0.rig == rig.id } : [], wasOnBlock = !known.isEmpty, comesOff = wasOnBlock && meters == 0
            let led = Set(rig.ikConstraints.filter { $0.targetObjectID.map { soles[$0] != nil && keys.span(.objectTranslation($0)) != nil } ?? false }.map(\.endEffectorJointID))
            var stands = wasOnBlock || withBoots && !lowering ? leaders.filter { $0.value.reads(keys, any: wasOnBlock) } : [:], after = keys
            if !wasOnBlock, !led.isSubset(of: stands.keys) { stands = [:] }
            func inside(_ id: ObjectID, _ way: SIMD3<Double>) -> SIMD3<Double> { (objects[id]?.parentID.map { worldMatrix(objectID: $0) } ?? matrix_identity_double4x4).inverse.transformDirection(place.transformDirection(way)) }
            /// What the tangents get when the keys go these ways.
            func slopes(_ ways: [SIMD3<Double>], _ keys: [Keyframe]) -> [SIMD3<Double>] {
                ways.indices.map { i in
                    let a = max(0, i - 1), b = min(ways.count - 1, i + 1), seconds = ClipKeys.seconds(keys[a].tick, keys[b].tick)
                    return seconds > 0 ? (ways[b] - ways[a]) / seconds : .zero
                }
            }
            /// The keys of a foot goal afterwards, moved by these ways.
            func raised(_ keys: [Keyframe], by ways: [SIMD3<Double>], _ slopes: [SIMD3<Double>]) -> [Keyframe] {
                keys.indices.map { i in
                    var key = keys[i]
                    if case .vec3(let v) = key.value { key.value = .vec3(v + ways[i]) }
                    func more(_ t: [Double]) -> [Double] { t.count == 3 ? [t[0] + slopes[i].x, t[1] + slopes[i].y, t[2] + slopes[i].z] : t }
                    (key.inTangent, key.outTangent) = (key.inTangent.map(more), key.outTangent.map(more))
                    return key
                }
            }
            /// The keys of a foot afterwards. The knee bends a little differently below the new ankle, the foot keeps its own turn.
            func footed(_ keys: [Keyframe], _ foot: JointID, by stills: [Quatd]) -> [Keyframe] {
                zip(keys, stills).map { old, still in
                    var key = old
                    func held(_ t: [Double]) -> [Double] {
                        guard t.count == 4 else { return t }
                        let q = still * turned(Quatd(x: t[0], y: t[1], z: t[2], w: t[3]), foot)
                        return [q.x, q.y, q.z, q.w]
                    }
                    if case .quat(let q) = key.value { key.value = .quat(still * turned(q, foot)) }
                    (key.inTangent, key.outTangent) = (key.inTangent.map(held), key.outTangent.map(held))
                    return key
                }
            }
            var done = [TrackTarget: [Keyframe]](), written = [BlockHeel](), trails = [JointID: HeelTrail]()
            for foot in [stand.body.left.foot, stand.body.right.foot] {
                var note = known.first { $0.foot == foot }
                let leg = stands[foot]
                // The goal was deleted and another one leads the foot now. Only keys that came along have their record, the time alone says nothing about others.
                if let lost = note, keys.track(.objectTranslation(lost.goal)) == nil, let target = leaders[foot]?.target, let track = keys.track(.objectTranslation(target)) {
                    let here = Set(track.keyframes.map(\.id)), ways = lost.ways.filter { here.contains($0.key) }
                    if leg != nil || !ways.isEmpty { note = BlockHeel(rig: lost.rig, foot: foot, goal: target, ways: ways, turns: lost.turns) }
                }
                guard let goal = note?.goal ?? leg?.target else { continue }
                // Keys that are gone for now keep what is known about them.
                var heel = BlockHeel(rig: rig.id, foot: foot, goal: goal, ways: note?.ways ?? [], turns: note?.turns ?? [])
                /// Nobody knows how much of a key made on heels is due to them. What this change adds is not all of it, so nothing is written down and the leg tells later.
                func isOpen(_ trail: HeelTrail, _ i: Int) -> Bool { wasOnBlock && leg != nil && !trail.isKnown(i) }
                if let track = keys.track(.objectTranslation(goal)) {
                    let all = track.keyframes, old = HeelTrail(note?.ways ?? [], on: all)
                    func more(_ key: Keyframe) -> SIMD3<Double> {
                        if let leg { return leg.way(in: keys, at: key.tick) }
                        // A goal that leads no foot any more stays where it is until the boots come off.
                        guard let sole = soles[goal], abs(lift) > 1e-12 else { return .zero }
                        return rise * (sole.lift(in: keys, at: key.tick) / lift)
                    }
                    let ways = all.indices.map { i in comesOff && (old.isKnown(i) || leg == nil) ? -old.way(i) : more(all[i]) }
                    var tilts = slopes(ways, all)
                    if comesOff { for i in all.indices { if let slope = old.slope(i) { tilts[i] = -slope } } }
                    let moved = raised(all, by: ways.map { inside(goal, $0) }, tilts.map { inside(goal, $0) })
                    done[track.target] = moved
                    after.replace(track, with: moved)
                    trails[foot] = HeelTrail(ways, on: all)
                    heel.ways = all.indices.compactMap { i in
                        if isOpen(old, i) { return nil }
                        let way = old.way(i) + ways[i], slope = (old.slope(i) ?? .zero) + tilts[i], isBent = all[i].inTangent != nil || all[i].outTangent != nil
                        return .init(key: all[i].id, tick: all[i].tick, change: [way.x, way.y, way.z], slope: isBent ? [slope.x, slope.y, slope.z] : nil)
                    }
                }
                // Keys that a foot got on heels, by hand or from a file, were never turned for them.
                if let track = keys.track(.jointRotation(rig.id, foot)), note.map({ !$0.turns.isEmpty }) ?? true {
                    // A foot key between two keys of its goal has to know how the goal moves there afterwards.
                    let all = track.keyframes, old = HeelTrail(note?.turns ?? [], on: all)
                    func more(_ key: Keyframe) -> Quatd { leg?.still(in: keys, after: after, at: key.tick) ?? .identity }
                    let stills = all.indices.map { i in comesOff && (old.isKnown(i) || leg == nil) ? old.turn(i).inverse : more(all[i]) }
                    done[track.target] = footed(all, foot, by: stills)
                    let shifts = all.indices.compactMap { i -> BlockHeel.Shift? in
                        if isOpen(old, i) { return nil }
                        let q = (stills[i] * old.turn(i)).normalized() ?? .identity
                        return .init(key: all[i].id, tick: all[i].tick, change: [q.x, q.y, q.z, q.w])
                    }
                    // No turns at all would say that this foot was never turned.
                    if !shifts.isEmpty { heel.turns = shifts }
                }
                // The same goes for a foot without any record beside one that has its own.
                if note != nil || !wasOnBlock { written.append(heel) }
            }
            if clip.blockHeels?.contains(where: { $0.rig == rig.id }) == true || meters > 0 && !written.isEmpty {
                // Records of other armatures are not touched, nor those of a foot that this one does not have, as long as it stands on heels.
                let others = (clip.blockHeels ?? []).filter { $0.rig != rig.id }, strange = known.filter { !feet.contains($0.foot) }
                commands.append(.updateClipRange(clipID: clip.id, blockHeels: others + (meters > 0 ? strange + written : [])))
            }
            for track in clip.tracks {
                func change(_ value: (KeyframeValue) -> KeyframeValue, slope: ([Double]) -> [Double] = { $0 }) {
                    for var key in track.keyframes {
                        key.value = value(key.value)
                        (key.inTangent, key.outTangent) = (key.inTangent.map(slope), key.outTangent.map(slope))
                        commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key))
                    }
                }
                if let moved = done[track.target] {
                    for key in moved { commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key)) }
                    continue
                }
                func higher(_ way: SIMD3<Double>) { change { if case .vec3(let v) = $0 { .vec3(v + way) } else { $0 } } }
                switch track.target {
                case .jointTranslation(rig.id, let joint) where roots.contains(joint): higher(rise)
                case .objectTranslation(let id):
                    guard let way = rises[id] else { break }
                    guard let sole = soles[id], abs(lift) > 1e-12 else { higher(way); break }
                    // The other goals of a foot go along with the one that leads it.
                    let trail = trails[sole.ends.foot], all = track.keyframes, ways = all.map { key in trail.map { inside(id, $0.way(at: key.tick)) } ?? way * (sole.lift(in: keys, at: key.tick) / lift) }
                    for key in raised(all, by: ways, slopes(ways, all)) { commands.append(.insertKeyframe(clipID: clip.id, target: track.target, keyframe: key)) }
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
    let rig: SkeletonResource, up: V, forward: V, chain: [Int], ends: (foot: JointID, toes: JointID)
    private let rest: [JointID: Quatd]
    /// Points of the foot from its ankle and of the toes from their joint, and the way from the ankle to that joint, before and after.
    private var foot = [[V]](), toes = [[V]](), ball = [V]()
    /// The same foot in a shoe: the corners of a heel that reaches down to the ground, the last one, and nothing in front of the toe joint, where the sole follows the toes.
    private var shod = [[V]](), corner = [V]()

    init(foot: JointID, toes: JointID, from old: SkeletonResource, to new: SkeletonResource, flat: Int, up: V, forward: V, skin: [(V, VertexSkinInfluence)]) {
        (rig, self.up, self.forward, ends) = (old, up, forward, (foot, toes))
        let index = Dictionary(uniqueKeysWithValues: old.joints.enumerated().map { ($1.id, $0) }), before = old.restWorldMatrices(), after = new.restWorldMatrices()
        rest = before.compactMapValues { try? Transform.decompose(matrix: $0).rotation }
        var path = [Int](), at: JointID? = toes
        while let id = at, let i = index[id], !path.contains(i) { path.append(i); at = old.joints[i].parentJointID }
        chain = path.reversed()
        let ankle = simd_dot(before[foot]?.transformPoint(.zero) ?? .zero, up), tall = before.values.map { simd_dot($0.transformPoint(.zero), up) - ankle }.max() ?? 0
        // The same points count for both shapes, whichever comes first.
        let level = [before, after][flat], bend = level[toes]?.transformPoint(.zero) ?? .zero
        for worlds in [before, after] {
            func points(_ bone: JointID, _ counts: (V) -> Bool = { _ in true }) -> [V] {
                guard let i = index[bone], let was = before[bone], let now = worlds[bone], let even = level[bone] else { return [] }
                let move = now * was.inverse, joint = now.transformPoint(.zero), flatten = even * was.inverse
                return skin.filter { pull in (0..<4).contains { pull.1.weights[$0] >= 0.5 && Int(pull.1.jointIndices[$0]) == i } && counts(flatten.transformPoint(pull.0)) }.map { move.transformPoint($0.0) - joint }
            }
            // Only the outermost points can ever touch the ground.
            func outer(_ all: [V]) -> [V] {
                let side = (0..<3).map { k -> V in var v = V.zero; v[k] = 1; return v }.min { abs(simd_dot($0, up)) < abs(simd_dot($1, up)) }!, a = simd_normalize(simd_cross(up, side)), b = simd_cross(up, a)
                return (0..<16).flatMap { k -> [V] in
                    let t = Double(k) * .pi / 8, level = a * cos(t) + b * sin(t)
                    return [0.0, 0.5, 1.2].compactMap { steep in all.max { simd_dot($0, level * steep - up) < simd_dot($1, level * steep - up) } }
                }
            }
            let sole = points(foot), front = points(toes), joint = (worlds[toes]?.transformPoint(.zero) ?? .zero) - (worlds[foot]?.transformPoint(.zero) ?? .zero)
            self.foot.append(outer(sole))
            self.toes.append(outer(front))
            ball.append(joint)
            // Like `BodyMeasure`, whose corner of the heel a walk rolls over.
            let ground = (sole.map { simd_dot($0, up) } + front.map { simd_dot($0 + joint, up) }).min() ?? 0, ways = sole.map { simd_dot($0, forward) }
            let edge = (ways.min() ?? 0) * 0.7 + (ways.max() ?? 0) * 0.3
            let heel = sole.filter { simd_dot($0, forward) <= edge && simd_dot($0, up) < ground + tall * 0.035 }.map { $0 + up * (ground - simd_dot($0, up)) }
            shod.append(outer(heel) + outer(points(foot) { simd_dot($0 - bend, forward) <= 0 }))
            corner.append(heel.min { simd_dot($0, forward) < simd_dot($1, forward) } ?? joint)
        }
    }

    /// How much higher the ankle has to be at this moment, so that the skin stays on the ground.
    func lift(in clip: ClipKeys, at tick: Int64) -> Double {
        var turn = Quatd.identity, turns = [JointID: Quatd]()
        for i in chain {
            turn = turn * (clip.blended(rig.joints[i].id, in: rig.id, at: tick) ?? rig.joints[i].restLocalTransform.rotation)
            turns[rig.joints[i].id] = turn
        }
        guard let f = turns[ends.foot], let t = turns[ends.toes], let (own, tip) = fromRest(f, t), let a = low(foot[0], 0, own, tip), let b = low(foot[1], 1, own, tip) else { return 0 }
        return a - b
    }

    /// Where the ankle has to go when the foot turns on the heel or the ball of a shoe, and that place stays where it was. `f` and `t` are the turns of foot and toes.
    /// A foot with its sole up, as in a flip, stands on nothing. It goes along with the body.
    func way(_ f: Quatd, _ t: Quatd, body rise: V) -> V {
        guard let (own, tip) = fromRest(f, t), let a = low(shod[0], 0, own, tip), let b = low(shod[1], 1, own, tip) else { return .zero }
        // With its toes up a foot turns on the heel, with its heel up on the ball. A flat foot stays where it is.
        let ahead = own.rotate(forward), part = min(1, max(0, simd_dot(ahead, up) / 0.3 + 0.5)), onHeel = part * part * (3 - 2 * part)
        var change = (corner[0] - corner[1]) * onHeel + (ball[0] - ball[1]) * (1 - onHeel)
        change = up * simd_dot(change, up) + forward * simd_dot(change, forward)
        func level(_ v: V) -> V { v - up * simd_dot(v, up) }
        let still = level(ahead) * (simd_dot(change, forward) / max(simd_length(level(ahead)), 0.3))
        let over = min(1, max(0, simd_dot(own.rotate(up), up) / 0.3)), stands = over * over * (3 - 2 * over)
        return (up * (a - b) + level(own.rotate(change)) - still) * stands + rise * (1 - stands)
    }

    func own(_ i: Int, in clip: ClipKeys, at tick: Int64) -> Quatd { clip.rotation(of: rig.joints[i].id, in: rig.id, at: tick) ?? rig.joints[i].restLocalTransform.rotation }

    /// Turned from rest, which is the same for both shapes.
    private func fromRest(_ f: Quatd, _ t: Quatd) -> (foot: Quatd, toes: Quatd)? {
        guard let f0 = rest[ends.foot], let t0 = rest[ends.toes] else { return nil }
        return (f * f0.inverse, t * t0.inverse)
    }

    /// The lowest place of the sole, seen from the ankle, before or after the change.
    private func low(_ sole: [V], _ k: Int, _ own: Quatd, _ tip: Quatd) -> Double? {
        let joint = simd_dot(own.rotate(ball[k]), up)
        return (sole.map { simd_dot(own.rotate($0), up) } + toes[k].map { joint + simd_dot(tip.rotate($0), up) }).min()
    }
}

/// One leg in a clip where its foot follows a goal, before and after the heel changes. The knee bends the way the armature bends it.
private struct LegReach {
    typealias V = SIMD3<Double>
    let sole: SoleReach
    private let rest: [JointID: simd_double4x4], thigh: JointID, shin: JointID, solver: LimbSolver, bends: Bool, leads: Bool
    let target: ObjectID
    private let seat: simd_double4x4, pole: (id: ObjectID, seat: simd_double4x4, rest: V)?, aim: V?, rise: V

    init(sole: SoleReach, side: HumanBones.Side, body: HumanBones, goal: IKConstraint, isFree: Bool, target: ObjectID, seat: simd_double4x4, pole: (id: ObjectID, seat: simd_double4x4, rest: V)?, rise: V) {
        (self.sole, self.target, self.seat, self.pole, self.rise) = (sole, target, seat, pole, rise)
        (rest, thigh, shin, aim) = (sole.rig.restWorldMatrices(), side.thigh, side.shin, goal.poleTargetPosition)
        let places = [side.thigh, side.shin, side.foot].map { [rest] in rest[$0]?.transformPoint(.zero) ?? .zero }
        solver = LimbSolver(root: places[0], middle: places[1], end: places[2], side: body.side, up: body.up, forward: body.forward)
        func parent(_ id: JointID) -> JointID? { sole.rig.joints.first { $0.id == id }?.parentJointID }
        bends = (aim != nil || pole != nil) && parent(side.foot) == side.shin && parent(side.shin) == side.thigh
        leads = isFree && goal.chainLength == 2 && goal.weight == 1 && goal.flatTurn == nil
    }

    /// Whether this leg can stand on a block in a clip, or, if it does already, still be found there. Modifiers and repeats come on top of the keys before and after.
    func reads(_ clip: ClipKeys, any: Bool) -> Bool { bends && (leads || any) && clip.span(.objectTranslation(target)) != nil && (any || clip.isSingle(.objectTranslation(target)) && clip.isSingle(.jointRotation(sole.rig.id, sole.ends.foot))) }

    private func ankle(in clip: ClipKeys, at tick: Int64) -> V { seat.transformPoint(clip.place(of: target, at: tick) ?? .zero) }

    /// Where a joint of the leg is by the keys of the bones alone.
    private func joint(_ id: JointID, in clip: ClipKeys, at tick: Int64) -> V {
        var world = matrix_identity_double4x4
        for i in sole.chain {
            let bone = sole.rig.joints[i]
            var local = bone.restLocalTransform
            local.rotation = sole.own(i, in: clip, at: tick)
            local.translation = clip.place(at: .jointTranslation(sole.rig.id, bone.id), tick) ?? local.translation
            world = world * local.matrix
            if bone.id == id { break }
        }
        return world.transformPoint(.zero)
    }

    /// How the shin stands in the armature when the ankle and the whole body move by these ways, or by nothing at all.
    private func shin(in clip: ClipKeys, at tick: Int64, ankle more: V = .zero, body all: V = .zero) -> Quatd? {
        guard bends, let home = rest[shin].flatMap({ try? Transform.decompose(matrix: $0).rotation }) else { return nil }
        let now = pole.map { $0.seat.transformPoint(clip.place(of: $0.id, at: tick) ?? $0.rest) } ?? aim ?? .zero
        return solver.solve(from: joint(thigh, in: clip, at: tick) + all, to: ankle(in: clip, at: tick) + more, pole: (aim ?? now, now + all)).lower * home
    }

    /// How foot and toes stand in the armature. Between two keys of the foot that is worked out from those, where it stays the same on heels: in between, the shin leads it a little differently then.
    private func turns(in clip: ClipKeys, at tick: Int64) -> (foot: Quatd, toes: Quatd) {
        func foot(_ tick: Int64) -> Quatd {
            var turn = Quatd.identity
            for i in sole.chain {
                turn = turn * sole.own(i, in: clip, at: tick)
                // The goal decides how the shin stands, whatever its own keys say.
                if sole.rig.joints[i].id == shin, let bent = shin(in: clip, at: tick) { turn = bent }
                if sole.rig.joints[i].id == sole.ends.foot { break }
            }
            return turn
        }
        let turn = clip.turn(.jointRotation(sole.rig.id, sole.ends.foot), at: tick, foot) ?? foot(tick)
        // Every bone from the foot on, also when the toes do not hang on it directly.
        let front = sole.chain.drop { sole.rig.joints[$0].id != sole.ends.foot }.dropFirst()
        return (turn, front.reduce(turn) { $0 * sole.own($1, in: clip, at: tick) })
    }

    func way(in clip: ClipKeys, at tick: Int64) -> V { let t = turns(in: clip, at: tick); return sole.way(t.foot, t.toes, body: rise) }

    /// What the foot turns back below its shin, so that it stands in the armature as it did.
    func still(in clip: ClipKeys, after: ClipKeys, at tick: Int64) -> Quatd {
        guard let a = shin(in: clip, at: tick), let b = shin(in: clip, at: tick, ankle: ankle(in: after, at: tick) - ankle(in: clip, at: tick), body: rise) else { return .identity }
        return (b.inverse * a).normalized() ?? .identity
    }
}

/// What a block heel added to the keys of one track, found again after they were changed: by the key itself, or by its time. A new key lies between its neighbors.
private struct HeelTrail {
    typealias V = SIMD3<Double>
    private let ticks: [Int64], changes: [[Double]], slopes: [V?], known: [Bool]

    init(_ ways: [V], on keys: [Keyframe]) { (ticks, changes, slopes, known) = (keys.map(\.tick), ways.map { [$0.x, $0.y, $0.z] }, keys.map { _ in nil }, keys.map { _ in true }) }

    init(_ shifts: [BlockHeel.Shift], on keys: [Keyframe]) {
        let present = Set(keys.map(\.id)), own = Dictionary(shifts.map { ($0.key, $0) }) { a, _ in a }, left = Dictionary(shifts.filter { !present.contains($0.key) }.map { ($0.tick, $0) }) { a, _ in a }
        let found = keys.map { own[$0.id] ?? left[$0.tick] }, places = keys.indices.filter { found[$0] != nil }
        var changes = [[Double]](), slopes = [V?](), known = [Bool](), next = 0
        // Keys that were all stretched in time have flatter tangents.
        let paces = zip(places, places.dropFirst()).map { a, b in ClipKeys.seconds(found[a]!.tick, found[b]!.tick) / ClipKeys.seconds(keys[a].tick, keys[b].tick) }
        let pace = paces.first.flatMap { first in first > 0 && paces.allSatisfy { abs($0 / first - 1) < 1e-4 } ? first : nil } ?? 1
        for i in keys.indices {
            while next < places.count, places[next] < i { next += 1 }
            if let shift = found[i] {
                changes.append(shift.change)
                slopes.append(shift.slope.map { V($0[0], $0[1], $0[2]) * pace })
                known.append(true)
                continue
            }
            slopes.append(nil)
            guard next > 0, next < places.count, let a = found[places[next - 1]], let b = found[places[next]] else {
                // Beyond the first and the last one nothing is known. The nearest one is a guess.
                changes.append((next > 0 ? found[places[next - 1]] : places.first.flatMap { found[$0] })?.change ?? [])
                known.append(false)
                continue
            }
            let from = keys[places[next - 1]], to = keys[places[next]]
            let share = from.interpolation == .step ? 0 : ClipKeys.seconds(from.tick, keys[i].tick) / ClipKeys.seconds(from.tick, to.tick)
            changes.append(Self.between(a.change, b.change, share))
            known.append(true)
        }
        (ticks, self.changes, self.slopes, self.known) = (keys.map(\.tick), changes, slopes, known)
    }

    private static func quat(_ q: [Double]) -> Quatd { q.count == 4 ? Quatd(x: q[0], y: q[1], z: q[2], w: q[3]) : .identity }
    private static func between(_ a: [Double], _ b: [Double], _ t: Double) -> [Double] {
        guard a.count == 4 else { return zip(a, b).map { $0 + ($1 - $0) * t } }
        let q = Quatd.slerp(quat(a), quat(b).ensuredSignContinuity(relativeTo: quat(a)), t: t)
        return [q.x, q.y, q.z, q.w]
    }

    func isKnown(_ i: Int) -> Bool { known[i] }
    func way(_ i: Int) -> V { changes[i].count == 3 ? V(changes[i][0], changes[i][1], changes[i][2]) : .zero }
    func turn(_ i: Int) -> Quatd { Self.quat(changes[i]) }
    func slope(_ i: Int) -> V? { slopes[i] }

    /// The way at any time, for a track with keys of its own.
    func way(at tick: Int64) -> V {
        guard let next = ticks.firstIndex(where: { $0 >= tick }) else { return ticks.isEmpty ? .zero : way(ticks.count - 1) }
        guard next > 0, ticks[next] > tick else { return way(next) }
        return way(next - 1) + (way(next) - way(next - 1)) * (ClipKeys.seconds(ticks[next - 1], tick) / ClipKeys.seconds(ticks[next - 1], ticks[next]))
    }
}

/// The keys of a clip, read as `AnimationEvaluator` shows them. It lives in another module, and long clips need each key found quickly.
private struct ClipKeys {
    typealias V = SIMD3<Double>
    private var tracks = [TrackTarget: AnimationTrack](), doubled = Set<TrackTarget>(), eases = [KeyID: KeyEaseCurve](), handles = [KeyID: ActionHandle]()

    init(_ clip: AnimationClip) {
        for track in clip.tracks where !track.keyframes.isEmpty {
            if tracks[track.target] == nil { tracks[track.target] = track } else { doubled.insert(track.target) }
            // Nothing can be written down about one of two keys with the same name or time.
            if Set(track.keyframes.map(\.id)).count < track.keyframes.count || Set(track.keyframes.map(\.tick)).count < track.keyframes.count { doubled.insert(track.target) }
        }
        var seen = Set<TrackID>()
        for channel in clip.action?.channels ?? [] where seen.insert(channel.trackID).inserted {
            for ease in channel.eases ?? [] where eases[ease.keyID] == nil { eases[ease.keyID] = ease.curve }
            for handle in channel.handles where handles[handle.keyID] == nil { handles[handle.keyID] = handle }
        }
    }

    /// Keys may lie further apart than a tick can count.
    private static func ticks(_ a: Int64, _ b: Int64) -> Double { Double(Int128(b) - Int128(a)) }
    static func seconds(_ a: Int64, _ b: Int64) -> Double { ticks(a, b) / Double(TimeClock.ticksPerSecond) }

    func track(_ target: TrackTarget) -> AnimationTrack? { tracks[target] }
    mutating func replace(_ track: AnimationTrack, with keys: [Keyframe]) { tracks[track.target]?.keyframes = keys }
    func span(_ target: TrackTarget) -> ClosedRange<Int64>? { tracks[target].map { $0.keyframes[0].tick...$0.keyframes[$0.keyframes.count - 1].tick } }

    func isSingle(_ target: TrackTarget) -> Bool { !doubled.contains(target) }

    /// The keys around a moment, and how far it lies between them.
    private func around(_ target: TrackTarget, _ tick: Int64) -> (a: Keyframe, b: Keyframe, t: Double)? {
        guard let track = tracks[target] else { return nil }
        let keys = track.keyframes
        var low = 0, high = keys.count - 1
        while low < high { let mid = (low + high) / 2; if keys[mid].tick < tick { low = mid + 1 } else { high = mid } }
        guard low > 0, keys[low].tick > tick else { return (keys[low], keys[low], 0) }
        return (keys[low - 1], keys[low], Self.ticks(keys[low - 1].tick, tick) / Self.ticks(keys[low - 1].tick, keys[low].tick))
    }

    /// The turn of a bone at a moment, from its own keys.
    func rotation(of bone: JointID, in rig: SkeletonID, at tick: Int64) -> Quatd? {
        let target = TrackTarget.jointRotation(rig, bone)
        return turn(target, at: tick) { tick in if let key = around(target, tick)?.a, case .quat(let q) = key.value { q } else { .identity } }
    }

    /// Goes from what holds at one key to what holds at the next, in the way of this curve.
    func turn(_ target: TrackTarget, at tick: Int64, _ value: (Int64) -> Quatd) -> Quatd? {
        guard let near = around(target, tick) else { return nil }
        let a = value(near.a.tick)
        guard near.t > 0, near.a.interpolation != .step else { return a }
        let b = value(near.b.tick)
        if near.a.interpolation == .linear, let ease = eases[near.a.id] { return .turning(a, b, share: ease.value(at: near.t)) }
        return Quatd.slerp(a, b.ensuredSignContinuity(relativeTo: a), t: near.t)
    }

    /// The same turn as earlier versions read it, also between keys that hold. What they added has to come off again.
    func blended(_ bone: JointID, in rig: SkeletonID, at tick: Int64) -> Quatd? {
        guard let near = around(.jointRotation(rig, bone), tick), case .quat(let a) = near.a.value, case .quat(let b) = near.b.value else { return nil }
        return near.t > 0 ? Quatd.slerp(a, b, t: near.t) : a
    }

    func place(of object: ObjectID, at tick: Int64) -> V? { place(at: .objectTranslation(object), tick) }

    func place(at target: TrackTarget, _ tick: Int64) -> V? {
        guard let near = around(target, tick), case .vec3(let a) = near.a.value, case .vec3(let b) = near.b.value else { return nil }
        guard near.t > 0 else { return a }
        switch near.a.interpolation {
        case .step: return a
        case .linear: return a + (b - a) * (eases[near.a.id]?.value(at: near.t) ?? near.t)
        case .cubicHermite:
            func curve(_ a: V, _ b: V, _ from: V, _ to: V, _ t: Double) -> V {
                let t2 = t * t, t3 = t2 * t
                return a * (2 * t3 - 3 * t2 + 1) + b * (3 * t2 - 2 * t3) + from * (t3 - 2 * t2 + t) + to * (t3 - t2)
            }
            func slope(_ t: [Double]?) -> V { if let t, t.count == 3 { [t[0], t[1], t[2]] } else { .zero } }
            let out = handles[near.a.id]?.outgoing ?? 1.0 / 3, into = handles[near.b.id]?.incoming ?? 1.0 / 3
            var t = near.t
            if out != 1.0 / 3 || into != 1.0 / 3 {
                // Weighted handles bend time as well.
                var low = 0.0, high = 1.0
                for _ in 0..<48 { t = (low + high) / 2; if curve(.zero, V(repeating: 1), V(repeating: 3 * out), V(repeating: 3 * into), t).x < near.t { low = t } else { high = t } }
                t = (low + high) / 2
            }
            let seconds = Self.seconds(near.a.tick, near.b.tick)
            return curve(a, b, slope(near.a.outTangent) * (seconds * 3 * out), slope(near.b.inTangent) * (seconds * 3 * into), t)
        }
    }
}
