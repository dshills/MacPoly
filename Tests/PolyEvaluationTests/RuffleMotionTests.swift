import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A skirt hides hips and upper thighs in the frames of ready moves, also when it flares and flies as much as it can.
final class RuffleMotionTests: XCTestCase {
    private func check(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail, _ ruffle: Ruffle, moves: [HumanMove], every: Int, isTooShort: Bool = false) throws {
        let id = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
        let made = try scene.ruffleCommand(ruffle, on: id)
        try run(HairMotion.adding(to: made.command, of: XCTUnwrap(scene.skeletons.keys.first), in: scene))
        let rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), rest = rig.restWorldMatrices(), up = simd_normalize(body.up), front = simd_normalize(body.forward)
        let data = try XCTUnwrap(scene.objects[made.id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), pulls = try XCTUnwrap(data.skinBinding).vertexWeights, world = scene.matrix(of: made.id, asSeenBy: rig)
        let points = mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }, bones = mesh.vertices.map { pulls[$0.id]! }, numbers = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) }), corners = mesh.corners
        let triangles = mesh.faces.flatMap { f -> [(Int, Int, Int)] in
            let p = (0..<Int(f.cornerCount)).map { numbers[corners[Int(f.cornerStart) + $0].vertexID]! }
            return (1..<(p.count - 1)).map { (p[0], p[$0], p[$0 + 1]) }
        }
        let hips = try XCTUnwrap(rig.joints.first { $0.id == body.left.thigh }?.parentJointID), top = points.map { simd_dot($0, up) }.max()!
        let seam = points.indices.filter { simd_dot(points[$0], up) > top - 0.03 }
        var looks = 0, missed = [String]()
        for clip in MotionCheck.clips(of: rig, in: scene) {
            for frame in stride(from: clip.startFrame, through: clip.endFrame, by: every) {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves, inOwnSpace: true)
                let skin = rig.joints.map { (solved.jointWorldMatrices[$0.id] ?? matrix_identity_double4x4) * (rest[$0.id] ?? matrix_identity_double4x4).inverse }
                func bone(_ id: JointID) -> simd_double4x4 { skin[rig.joints.firstIndex { $0.id == id }!] }
                let now = points.indices.map { i in (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(bones[i].jointIndices[$1])].transformPoint(points[i]) * Double(bones[i].weights[$1]) } }
                let up1 = simd_normalize(bone(hips).transformDirection(up)), front1 = simd_normalize(bone(hips).transformDirection(front))
                for (leg, other) in [(body.left, body.right), (body.right, body.left)] {
                    let hip = rest[leg.thigh]!.transformPoint(.zero), knee = rest[leg.shin]!.transformPoint(.zero), turn = bone(leg.thigh)
                    let ahead = simd_dot(simd_normalize(turn.transformDirection(knee - hip)), front1)
                    for t in [0.15, 0.3] {
                        let start = turn.transformPoint(hip + (knee - hip) * t)
                        for (name, way) in [("side", hip - rest[other.thigh]!.transformPoint(.zero)), ("front", front), ("back", -front)] where name == "side" || (name == "front") == (ahead >= 0) {
                            let look = simd_normalize(turn.transformDirection(way)), level = look - up1 * simd_dot(look, up1), flat = simd_length(level)
                            // A look that climbs over the seam goes through the belly and tells nothing.
                            let reach = seam.map { simd_dot(now[$0] - start, level / max(flat, 1e-9)) }.max()!, above = seam.map { simd_dot(now[$0] - start, up1) }.min()!
                            guard simd_dot(look, up1) * reach / max(flat, 1e-9) < above else { continue }
                            looks += 1
                            let isCovered = triangles.contains { q in
                                let e1 = now[q.1] - now[q.0], e2 = now[q.2] - now[q.0], h = simd_cross(look, e2), a = simd_dot(e1, h)
                                guard abs(a) > 1e-12 else { return false }
                                let s = start - now[q.0], u = simd_dot(s, h) / a, c = simd_cross(s, e1), v = simd_dot(look, c) / a
                                return u >= 0 && v >= 0 && u + v <= 1 && simd_dot(e2, c) / a > 0
                            }
                            if !isCovered { missed.append("\(clip.name) frame \(frame), \(t) down the thigh, \(name)") }
                        }
                    }
                }
            }
        }
        print("COVER \(build) \(detail) lift \(ruffle.lift): \(missed.count) of \(looks)")
        for miss in missed.prefix(12) { print("  SHOWS", miss) }
        XCTAssertGreaterThan(looks, 40)
        if isTooShort { return XCTAssertGreaterThan(missed.count, 8, "the test sees legs that show") }
        XCTAssertEqual(missed, [], "\(build) \(detail), lift \(ruffle.lift)")
    }

    private let moves: [HumanMove] = [.walk, .run, .jump, .attack, .swordSlash]
    func testAPlainSkirtCoversEveryMove() throws { for build in CharacterBody.Build.allCases { try check(build, .lowPoly, Ruffle(.waist).swinging(0.7, 0.35), moves: moves, every: 3) } }
    /// The same looks find legs below a skirt that ends far too high.
    func testAShortSkirtIsNoticed() throws { try check(.hero, .lowPoly, Ruffle(.waist, length: 0.3).swinging(0.7, 0.35).withoutBloomers, moves: [.run], every: 3, isTooShort: true) }
    func testAFlyingSkirtCoversEveryMove() throws {
        let far = Ruffle(.waist, layers: 5, flare: 1, opening: 0.12, top: 0.46, lift: 1, swirl: 0.5).swinging(1, 0)
        for build in CharacterBody.Build.allCases { try check(build, .lowPoly, far, moves: moves, every: 3) }
        try check(.realistic, .medium, far, moves: moves, every: 8)
    }

    /// Skirts get bones that swing behind the hips in every move, with the front staying down. They keep them through changes and take them along when they go.
    func testASkirtSwingsBehindTheHips() throws {
        let id = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero", objectID: id, moves: .init(moves: [.walk, .run, .jump])).command)
        let bare = scene, rigID = try XCTUnwrap(scene.skeletons.keys.first)
        func put(_ ruffle: Ruffle, _ old: ObjectID? = nil) throws -> ObjectID {
            let made = try scene.ruffleCommand(ruffle, on: id, replacing: old)
            try run(HairMotion.adding(to: made.command, of: rigID, in: scene))
            return made.id
        }
        func bones() -> [JointNode] { scene.skeletons[rigID]!.joints.filter { $0.name.hasPrefix("Cloth ") } }
        /// The greatest angle away from rest of each bone, clip by clip.
        func reach() -> [String: [Double]] {
            var out = [String: [Double]]()
            for clip in scene.clips.values {
                out[clip.name] = bones().map { bone in
                    clip.tracks.filter { $0.target == .jointRotation(rigID, bone.id) }.flatMap(\.keyframes).map { key in if case .quat(let q) = key.value { q.angularDistanceRadians(to: bone.restLocalTransform.rotation) * 180 / .pi } else { 0 } }.max() ?? -1
                }
            }
            return out
        }
        let skirt = try put(Ruffle(.waist).swinging(0.7, 0.35)), first = bones(), soft = reach()
        XCTAssertEqual(first.count, 16)
        print("SWING", soft.mapValues { $0.map { ($0 * 10).rounded() / 10 } })
        for (name, angles) in soft where name.contains("Run") {
            XCTAssertGreaterThan(angles.max()!, 5, name)
            XCTAssertLessThan(angles[0], 50, "\(name): between the legs it rises less than the thighs")
        }
        // Every loop ends as it begins.
        for clip in scene.clips.values where clip.name.contains("Run") || clip.name.contains("Walk") {
            for bone in first {
                let keys = try XCTUnwrap(clip.tracks.first { $0.target == .jointRotation(rigID, bone.id) }).keyframes
                XCTAssertEqual(keys.first?.value, keys.last?.value, "\(clip.name) \(bone.name)")
            }
        }
        // Again the same is no change, and a stiffer skirt keeps its bones.
        XCTAssertNil(try HairMotion.command(for: rigID, in: scene))
        _ = try put(Ruffle(.waist).swinging(0.7, 1), skirt)
        XCTAssertEqual(bones(), first)
        let stiff = reach()
        for (name, angles) in soft where name.contains("Run") { XCTAssertLessThan(stiff[name]![4], angles[4], name) }
        // A piece over it goes with its bones, and the skirt keeps its skin when that goes.
        let before = scene.objects[skirt], over = try put(Ruffle(.waist, layers: 1, length: 0.6, opening: 0.36).swinging(0.7, 0.35))
        XCTAssertEqual(bones(), first)
        func follows(_ ruffle: ObjectID) -> Set<JointID> { scene.ruffleBones(of: ruffle, on: scene.skeletons[rigID]!) }
        XCTAssertFalse(follows(over).isEmpty)
        XCTAssertTrue(follows(over).isSubset(of: follows(skirt)))
        let both = scene
        try run(scene.ruffleRemovalCommand(over))
        XCTAssertEqual(bones(), first)
        XCTAssertEqual(scene.objects[skirt], before)
        // Without the skirt below, it swings by itself.
        scene = both
        try run(HairMotion.adding(to: scene.ruffleRemovalCommand(skirt), of: rigID, in: scene))
        XCTAssertGreaterThanOrEqual(bones().count, 4)
        XCTAssertEqual(follows(over), Set(bones().map(\.id)))
        XCTAssertGreaterThan(reach()["Hero Run"]!.max()!, 5)
        scene = both
        try run(scene.ruffleRemovalCommand(over))
        // Without swing it keeps its bones, which only give way to the legs.
        _ = try put(Ruffle(.waist).swinging(0, 0), skirt)
        XCTAssertEqual(bones(), first)
        for (name, angles) in reach() where name.contains("Run") { XCTAssertLessThan(angles[4], soft[name]![4], "\(name): nothing swings behind") }
        let last = try put(Ruffle(.waist).swinging(1, 0.35), skirt)
        try run(scene.ruffleRemovalCommand(last))
        XCTAssertEqual(scene.skeletons, bare.skeletons)
        XCTAssertEqual(scene.clips, bare.clips)
        XCTAssertNil(scene.objects[last])
    }

    /// In a lunge the visible tiers lie over the leg that comes far forward, down to a strap in the middle of the thigh, from four sides. The hidden lining does not count here.
    func testTiersFollowALegThatComesFarForward() throws { try lunge(.tall, .medium, [(40, -15), (72, -32), (90, -35)]) }
    func testTiersFollowALegOnARealisticBody() throws {
        // The layered skirt can lose coverage mid-stride while both ends still pass.
        let frontLifts: [Double] = [60, 63, 64, 65, 66, 67, 70, 75]
        try lunge(.realistic, .medium, frontLifts.map { ($0, -30) })
    }
    func testTiersFollowALegOnALowPolyBody() throws { try lunge(.hero, .lowPoly, [(40, -15), (65, -30), (75, -30), (90, -35)]) }
    /// The same with the feet moved by their goals, as in the app and by agents: a step, a lunge and a deep one.
    /// Light skirts for games cover as well as full ones.
    func testTiersFollowALegWithFewTriangles() throws { for most in [9000, 6000] { try lunge(.tall, .medium, [(40, -15), (72, -32)], most: most) } }
    /// A fighting stance: both knees forward and far out to the sides.
    func testTiersFollowLegsThatStandWide() throws { try lunge(.tall, .medium, [(30, 15), (45, 30)], wide: 40) }
    func testTiersFollowAFootThatIsMovedByItsGoal() throws { try lunge(.tall, .medium, [(0.5, 0.5), (1, 1), (1.2, 1.2)], byGoals: true) }
    /// The same while a clip plays that has the skirt in it, one foot after the other, with clothes and an overskirt.
    /// The pose is only keys at the first frame of a new clip, written after the skirt was put on.
    func testTiersFollowAPoseInAClip() throws { for end in [0, 24] { try lunge(.tall, .medium, [(72, -32)], keyedUntil: end) } }
    func testTiersFollowAFootInAClip() throws { try lunge(.tall, .medium, [(0.75, 0.75)], byGoals: true, dressed: true, isCovered: true, inTurn: true, moves: HumanMove.basic) }
    func testTiersFollowALegWithoutSwing() throws { try lunge(.tall, .medium, [(40, -15), (72, -32), (90, -35)], swing: 0) }
    /// While its bones stay as they were, the same skirt lets the thigh through.
    func testALegThatComesThroughIsNoticed() throws { try lunge(.tall, .medium, [(72, -32)], isStiff: true) }

    /// A foot that is moved by its goal, as in the app and by agents, takes the skirt along in the same step.
    func testMovingAFootSettlesTheSkirt() throws {
        let id = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(CharacterBody(.tall, detail: .medium), name: "Hero", objectID: id).command)
        let rigID = try XCTUnwrap(scene.skeletons.keys.first)
        try run(HairMotion.adding(to: scene.ruffleCommand(Ruffle(.waist).swinging(0.7, 0.35), on: id).command, of: rigID, in: scene))
        let rig = try XCTUnwrap(scene.skeletons[rigID]), body = try HumanBones(rig), front = simd_normalize(body.forward), up = simd_normalize(body.up)
        let cloth = Set(rig.joints.filter { $0.name.hasPrefix("Cloth ") }.map(\.id))
        let foot = try XCTUnwrap(rig.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(".L") }), goal = try XCTUnwrap(foot.targetObjectID)
        XCTAssertFalse(cloth.isEmpty)
        /// How far the thigh came forward, and how far the cloth in front of it did.
        func angles() throws -> (leg: Double, cloth: Double) {
            let now = try XCTUnwrap(scene.skeletons[rigID]), pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: nil, tick: 0).pose
            let worlds = SkinningEvaluator.evaluateSkeleton(now, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves, inOwnSpace: true).jointWorldMatrices, rest = rig.restWorldMatrices()
            func ahead(_ way: SIMD3<Double>) -> Double { atan2(simd_dot(way, front), -simd_dot(way, up)) * 180 / .pi }
            let leg = ahead(worlds[body.left.shin]!.transformPoint(.zero) - worlds[body.left.thigh]!.transformPoint(.zero))
            let most = cloth.map { bone in ahead((worlds[bone]! * rest[bone]!.inverse).transformDirection(-up)) }.max()!
            return (leg, most)
        }
        let before = try angles()
        for step in 1...2 {
            var place = try XCTUnwrap(scene.objects[goal]).transform
            place.translation += (front * 0.3 + up * 0.17)
            try run(HairMotion.settling(.setTransform(objectID: goal, transform: place), in: scene))
            let now = try angles()
            print("FOOT", step, now)
            XCTAssertGreaterThan(now.leg, before.leg + 15 * Double(step), "the leg follows its goal")
            // Whether the leg is covered then is measured in the lunges.
            XCTAssertGreaterThan(now.cloth, before.cloth + 15 * Double(step), "the skirt follows the leg")
        }
    }

    /// Hardly anything of a tiered skirt comes through the overskirt on top of it, at rest and in a lunge.
    func testAnOverskirtStaysOnTop() throws {
        let cream = Ruffle(.waist, layers: 5, length: 1, fullness: 3, depth: 0.5, evenness: 0.1, flare: 0.4, rise: 0.05, spread: 1, top: 0.45, lift: 0.45, swirl: 0.15, gathers: 0.8, waves: 0.6).swinging(0.7, 0.35)
        var short = RuffleStyle.heavyCloth.ruffle
        (short.length, short.lift) = (0.8, 0.5)
        for (name, red) in [("cascade", RuffleStyle.overskirt.ruffle), ("heavy", RuffleStyle.heavyCloth.ruffle), ("short", short)] {
            let id = ObjectID()
            var scene = DocumentSnapshot.makeEmpty()
            func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
            try run(scene.characterCommand(CharacterBody(.tall, detail: .medium), name: "Hero", objectID: id).command)
            let rigID = try XCTUnwrap(scene.skeletons.keys.first), below = try scene.ruffleCommand(cream, on: id)
            try run(HairMotion.adding(to: below.command, of: rigID, in: scene))
            let above = try scene.ruffleCommand(red, on: id)
            try run(HairMotion.adding(to: above.command, of: rigID, in: scene))
            scene.skeletons[rigID]?.ikConstraints = []
            for (pose, legs) in [("rest", [(0.0, 0.0, 0.0), (0, 0, 0)]), ("lunge", [(72, 55, 0), (-32, 20, 0)]), ("wide", [(35, 40, 40), (10, 40, 40)])] {
                var next = scene
                let bare = try XCTUnwrap(scene.skeletons[rigID]), body = try HumanBones(bare), rest = bare.restWorldMatrices(), front = simd_normalize(body.forward), up = simd_normalize(body.up), side = simd_cross(up, front)
                var commands = [DocumentCommand]()
                for (leg, (ahead, knee, wide)) in zip([body.left, body.right], legs) where ahead != 0 {
                    for (bone, turn) in [(leg.thigh, -ahead), (leg.shin, knee)] {
                        let joint = try XCTUnwrap(bare.joints.first { $0.id == bone }), out = simd_dot(rest[leg.thigh]!.transformPoint(.zero) - rest[body.hips]!.transformPoint(.zero), side) > 0 ? 1.0 : -1
                        var place = joint.restLocalTransform
                        func axis(_ way: SIMD3<Double>, _ degrees: Double) -> Quatd { Quatd(axis: simd_normalize(rest[bone]!.inverse.transformDirection(way)), angleRadians: degrees * .pi / 180) }
                        place.rotation = place.rotation * axis(front, bone == leg.thigh ? wide * out : 0) * axis(side, turn)
                        commands.append(.poseJoint(skeletonID: rigID, jointID: bone, transform: place))
                    }
                }
                if !commands.isEmpty { next = try DocumentReducer.apply(command: HairMotion.settling(.batch(commands: commands, label: "Pose"), in: scene), to: scene, selection: .init()).get().snapshot }
                let rig = try XCTUnwrap(next.skeletons[rigID]), still = AnimationEvaluator.evaluateWithDiagnostics(snapshot: next, clipID: nil, tick: 0).pose
                let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: still, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: next, pose: still), curves: next.rigCurves, inOwnSpace: true).jointWorldMatrices
                let skin = rig.joints.map { worlds[$0.id]! * rest[$0.id]!.inverse }
                func cloth(_ object: ObjectID) throws -> [[SIMD3<Double>]] {
                    let data = try XCTUnwrap(next.objects[object]?.kind.meshData), mesh = try XCTUnwrap(next.meshes[data.meshID]), pulls = try XCTUnwrap(data.skinBinding).vertexWeights, world = next.matrix(of: object, asSeenBy: rig), corners = mesh.corners
                    let points = Dictionary(uniqueKeysWithValues: mesh.vertices.map { vertex in
                        let p = world.transformPoint(SIMD3<Double>(pgVec3d: vertex.position)), pull = pulls[vertex.id]!
                        return (vertex.id, (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(pull.jointIndices[$1])].transformPoint(p) * Double(pull.weights[$1]) })
                    })
                    return mesh.faces.flatMap { f in let p = (0..<Int(f.cornerCount)).map { points[corners[Int(f.cornerStart) + $0].vertexID]! }; return (1..<(p.count - 1)).map { [p[0], p[$0], p[$0 + 1]] } }
                }
                let lower = try cloth(below.id), upper = try cloth(above.id), step = 0.005
                var through = 0, seen = 0, places = [String]()
                for degrees in [110.0, 145, 180, 215, 250] {
                    let a = degrees * .pi / 180, flat = front * cos(a) + side * sin(a), look = simd_normalize(flat + up * 0.12), wide = simd_normalize(simd_cross(up, look)), high = simd_cross(look, wide)
                    func seenBy(_ triangles: [[SIMD3<Double>]]) -> [SIMD2<Int>: Double] {
                        var near = [SIMD2<Int>: Double]()
                        for t in triangles {
                            let q = t.map { SIMD2(simd_dot($0, wide), simd_dot($0, high)) / step }, z = t.map { simd_dot($0, look) }, area = (q[1].x - q[0].x) * (q[2].y - q[0].y) - (q[2].x - q[0].x) * (q[1].y - q[0].y)
                            guard abs(area) > 1e-9 else { continue }
                            let x0 = Int(q.map(\.x).min()!.rounded(.up)), x1 = Int(q.map(\.x).max()!.rounded(.down)), y0 = Int(q.map(\.y).min()!.rounded(.up)), y1 = Int(q.map(\.y).max()!.rounded(.down))
                            guard x0 <= x1, y0 <= y1 else { continue }
                            for x in x0...x1 { for y in y0...y1 {
                                let p = SIMD2(Double(x), Double(y)), u = ((p.x - q[0].x) * (q[2].y - q[0].y) - (q[2].x - q[0].x) * (p.y - q[0].y)) / area, v = ((q[1].x - q[0].x) * (p.y - q[0].y) - (p.x - q[0].x) * (q[1].y - q[0].y)) / area
                                guard u >= 0, v >= 0, u + v <= 1 else { continue }
                                near[[x, y]] = max(near[[x, y]] ?? -.infinity, z[0] + (z[1] - z[0]) * u + (z[2] - z[0]) * v)
                            } }
                        }
                        return near
                    }
                    let red = seenBy(upper), white = seenBy(lower)
                    seen += red.count
                    let bad = red.filter { place, far in white[place].map { $0 > far && $0 < far + 0.12 } ?? false }
                    through += bad.count
                    places.append("\(Int(degrees)): \(bad.count), \(Int((bad.map { white[$0.key]! - $0.value }.max() ?? 0) * 1000)) mm")
                }
                XCTAssertGreaterThan(seen, 10_000)
                XCTAssertLessThan(Double(through), Double(seen) * 0.015, "\(name) \(pose)")
                print("OVER", name, pose, through, "of", seen, places.joined(separator: "; "))
            }
        }
    }

    private func lunge(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail, _ steps: [(Double, Double)], isStiff: Bool = false, byGoals: Bool = false, dressed: Bool = false, isCovered: Bool = false, inTurn: Bool = false, moves: [HumanMove] = [], wide: Double = 0, keyedUntil: Int? = nil, most: Int? = nil, swing: Double = 0.7) throws {
        let alice = Ruffle(.waist, layers: 5, length: 1, fullness: 3, depth: 0.5, evenness: 0.1, flare: 0.4, rise: 0.05, spread: 1, top: 0.45, lift: 0.45, swirl: 0.15, gathers: 0.8, waves: 0.6).swinging(0.7, 0.35)
        var shown = 0
        do {
            for (name, ruffle) in [("plain", Ruffle(.waist).swinging(0.7, 0.35)), ("swing", alice)].map({ name, ruffle in var ruffle = ruffle.swinging(swing, 0.35); if let most { ruffle.triangles = most }; return (name, ruffle) }) {
                for (wanted, behind) in steps {
                    var ahead = wanted
                    let id = ObjectID()
                    var scene = DocumentSnapshot.makeEmpty()
                    func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
                    try run(scene.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
                    if dressed { try run(scene.dressCommand([Garment(.shirt), Garment(.boots)], on: id).command) }
                    let rigID = try XCTUnwrap(scene.skeletons.keys.first), made = try scene.ruffleCommand(isStiff ? ruffle.swinging(0, 0).withoutBloomers : ruffle, on: id)
                    try run(HairMotion.adding(to: made.command, of: rigID, in: scene))
                    if isCovered { try run(HairMotion.adding(to: scene.ruffleCommand(Ruffle(.waist, layers: 1, length: 1.7, fullness: 3.4, depth: 0.8, evenness: 0.3, flare: 0, rise: 0.8, opening: 0.26, facing: 10, spread: 0.8, gathers: 1, waves: 0.15, edge: .plain), on: id).command, of: rigID, in: scene)) }
                    // Goals would hold the feet where they are.
                    if !byGoals { scene.skeletons[rigID]?.ikConstraints = [] }
                    let bare = try XCTUnwrap(scene.skeletons[rigID]), body = try HumanBones(bare), rest = bare.restWorldMatrices(), front = simd_normalize(body.forward), up = simd_normalize(body.up)
                    var commands = [DocumentCommand]()
                    let keyed = keyedUntil.map { AnimationClip(name: "Match", startFrame: 0, endFrame: $0) }
                    if let keyed { commands.append(.createClip(clip: keyed)) }
                    if byGoals {
                        var both = PoseChange()
                        let left = simd_cross(up, front) * (simd_dot(rest[body.left.thigh]!.transformPoint(.zero) - rest[body.right.thigh]!.transformPoint(.zero), simd_cross(up, front)) > 0 ? 1 : -1)
                        for (mark, way) in [(".L", left * 0.04 + up * 0.36 + front * 0.55), (".R", left * -0.04 + up * 0.30 - front * 0.55)] {
                            let goal = try XCTUnwrap(bare.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(mark) }), from = try XCTUnwrap(scene.goalPositions(of: rigID)[goal.id])
                            both.goals[goal.id] = from + way * wanted
                            if inTurn { try run(HairMotion.settling(scene.poseCommand(PoseChange(goals: both.goals.filter { $0.key == goal.id }), skeletonID: rigID, label: "Move Foot"), in: scene)) }
                        }
                        if !inTurn { try commands.append(scene.poseCommand(both, skeletonID: rigID, label: "Move Feet")) }
                    }
                    for (leg, angle, knee) in byGoals ? [] : [(body.left, ahead, 55.0), (body.right, behind, 20)] {
                        for (bone, turn) in [(leg.thigh, -angle), (leg.shin, knee)] {
                            let joint = try XCTUnwrap(bare.joints.first { $0.id == bone }), axis = simd_normalize(rest[bone]!.inverse.transformDirection(simd_cross(up, front)))
                            var place = joint.restLocalTransform
                            let out = simd_dot(rest[leg.thigh]!.transformPoint(.zero) - rest[body.hips]!.transformPoint(.zero), simd_cross(up, front)) > 0 ? 1.0 : -1
                            let aside = Quatd(axis: simd_normalize(rest[bone]!.inverse.transformDirection(front)), angleRadians: (bone == leg.thigh ? wide * out : 0) * .pi / 180)
                            place.rotation = place.rotation * aside * Quatd(axis: axis, angleRadians: turn * .pi / 180)
                            commands.append(keyed.map { .insertKeyframe(clipID: $0.id, target: .jointRotation(rigID, bone), keyframe: Keyframe(tick: 0, value: .quat(place.rotation))) } ?? .poseJoint(skeletonID: rigID, jointID: bone, transform: place))
                        }
                    }
                    if !commands.isEmpty { try run(HairMotion.settling(.batch(commands: commands, label: "Lunge"), in: scene)) }
                    if isStiff { for bone in scene.skeletons[rigID]!.joints where bone.name.hasPrefix("Cloth ") { scene.skeletons[rigID]!.poseOverrides[bone.id] = nil } }
                    let clip = keyed?.id ?? scene.clips.values.first { $0.name.contains("Idle") }?.id
                    XCTAssertEqual(clip == nil, moves.isEmpty && keyed == nil)
                    if let keyed { XCTAssertTrue(scene.clips[keyed.id]!.tracks.contains(where: \.isSwing), "the skirt is keyed along") }
                    let rig = try XCTUnwrap(scene.skeletons[rigID]), pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip, tick: 0).pose
                    let worlds = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves, inOwnSpace: true).jointWorldMatrices
                    let skin = rig.joints.map { worlds[$0.id]! * rest[$0.id]!.inverse }
                    func moved(_ object: ObjectID) throws -> (points: [SIMD3<Double>], still: [SIMD3<Double>], pulls: [VertexSkinInfluence], faces: [[Int]]) {
                        let data = try XCTUnwrap(scene.objects[object]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), all = try XCTUnwrap(data.skinBinding).vertexWeights, world = scene.matrix(of: object, asSeenBy: rig), corners = mesh.corners
                        let still = mesh.vertices.map { world.transformPoint(SIMD3<Double>(pgVec3d: $0.position)) }, pulls = mesh.vertices.map { all[$0.id]! }, places = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
                        return (still.indices.map { i in (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(pulls[i].jointIndices[$1])].transformPoint(still[i]) * Double(pulls[i].weights[$1]) } }, still, pulls,
                                mesh.faces.map { f in (0..<Int(f.cornerCount)).map { places[corners[Int(f.cornerStart) + $0].vertexID]! } })
                    }
                    let shin = skin[rig.joints.firstIndex { $0.id == body.left.thigh }!].transformPoint(rest[body.left.shin]!.transformPoint(.zero)) - worlds[body.left.thigh]!.transformPoint(.zero)
                    let angle = atan2(simd_dot(shin, front), -simd_dot(shin, up)) * 180 / .pi
                    if byGoals { ahead = angle; XCTAssertGreaterThan(angle, 30, "the leg follows its goal") } else { XCTAssertEqual(angle, ahead, accuracy: wide > 0 ? 25 : 12, "the leg comes forward") }
                    if wide > 0 { XCTAssertGreaterThan(abs(simd_dot(shin, simd_cross(up, front))), simd_length(shin) * 0.4, "and out to the side") }
                    let man = try moved(id), cloth = try moved(made.id), own = Set(rig.joints.indices.filter { rig.joints[$0].name.hasPrefix("Cloth ") })
                    XCTAssertFalse(own.isEmpty)
                    let lined = Ruffle.liningPoints(of: scene.meshes[scene.objects[made.id]!.kind.meshData!.meshID]!)
                    let layers = isStiff ? cloth.faces[...] : cloth.faces.prefix { $0.max()! < cloth.points.count - lined }
                    let outer = Array(layers)
                    // In a high kick the lining may help, and the hem comes farther up. Up to there the tiers do it alone.
                    func cut(_ faces: [[Int]]) -> [(SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)] { faces.flatMap { f in (1..<(f.count - 1)).map { (cloth.points[f[0]], cloth.points[f[$0]], cloth.points[f[$0 + 1]]) } } }
                    let triangles = cut(ahead > 75 && !isStiff ? cloth.faces : outer), every = cut(cloth.faces)
                    let number = rig.joints.firstIndex { $0.id == body.left.thigh }!, hip = rest[body.left.thigh]!.transformPoint(.zero), knee = rest[body.left.shin]!.transformPoint(.zero)
                    var normals = [SIMD3<Double>](repeating: .zero, count: man.points.count)
                    for f in man.faces { let n = simd_cross(man.points[f[1]] - man.points[f[0]], man.points[f[2]] - man.points[f[0]]); for i in f { normals[i] += n } }
                    if !isStiff {
                        // Prints and lace must not be pulled long. How much the visible cloth grows, area by area.
                        func area(_ p: [SIMD3<Double>], _ f: [Int]) -> Double { (1..<(f.count - 1)).reduce(0) { $0 + simd_length(simd_cross(p[f[$1]] - p[f[0]], p[f[$1 + 1]] - p[f[0]])) } }
                        let grown = outer.map { (area(cloth.points, $0) / max(area(cloth.still, $0), 1e-12), area(cloth.still, $0)) }.sorted { $0.0 < $1.0 }, whole = grown.reduce(0) { $0 + $1.1 }
                        var sum = 0.0
                        let most = grown.first { sum += $0.1; return sum > whole * 0.9 }?.0 ?? 0
                        print("STRETCH", build, detail, name, ahead, (most * 100).rounded() / 100)
                        XCTAssertLessThan(most, 2, "\(build) \(detail) \(name) \(ahead)")
                    }
                    let side = simd_cross(up, front)
                    if !isStiff {
                        // Hips and the upper part of both thighs, inside too, are never seen: not from the front, the sides or low in front. What the body hides itself does not count.
                        let right = rig.joints.firstIndex { $0.id == body.right.thigh }!, pelvis = rig.joints.firstIndex { $0.id == body.hips }!, legs = [(number, hip, knee), (right, rest[body.right.thigh]!.transformPoint(.zero), rest[body.right.shin]!.transformPoint(.zero))]
                        let belt = cloth.still.map { simd_dot($0, up) }.max()! - simd_distance(hip, knee) * 0.1
                        // The body as it is drawn, without what the bloomers replace.
                        let data = scene.objects[id]!.kind.meshData!, ids = scene.meshes[data.meshID]!.vertices.map(\.id), covered = data.hiddenBelowClothes
                        func isDrawn(_ f: [Int]) -> Bool { 2 * f.count { covered.contains(ids[$0]) } < f.count }
                        XCTAssertFalse(covered.isEmpty)
                        let skins = man.faces.filter(isDrawn).flatMap { f in (1..<(f.count - 1)).map { (man.points[f[0]], man.points[f[$0]], man.points[f[$0 + 1]]) } }
                        func isHidden(_ start: SIMD3<Double>, _ look: SIMD3<Double>, _ q: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>)) -> Bool {
                            let e1 = q.1 - q.0, e2 = q.2 - q.0, h = simd_cross(look, e2), a = simd_dot(e1, h)
                            guard abs(a) > 1e-14 else { return false }
                            let s = start - q.0, u = simd_dot(s, h) / a, c = simd_cross(s, e1), v = simd_dot(look, c) / a
                            return u >= 0 && v >= 0 && u + v <= 1 && simd_dot(e2, c) / a > 0
                        }
                        let zone = man.points.indices.filter { i in
                            guard simd_dot(man.still[i], up) < belt, simd_length(normals[i]) > 0 else { return false }
                            return (0..<4).contains { k in
                                guard man.pulls[i].weights[k] > 0.5 else { return false }
                                let bone = Int(man.pulls[i].jointIndices[k])
                                return bone == pelvis || legs.contains { $0.0 == bone && simd_dot(man.still[i] - $0.1, $0.2 - $0.1) / simd_length_squared($0.2 - $0.1) < 0.3 }
                            }
                        }
                        // Places inside of every triangle there, near each corner and in the middle.
                        let inZone = Set(zone), inside = man.faces.filter { $0.allSatisfy(inZone.contains) }, spots = inside.filter(isDrawn).flatMap { f in
                            (1..<(f.count - 1)).flatMap { k -> [(SIMD3<Double>, SIMD3<Double>)] in
                                let p = [f[0], f[k], f[k + 1]].map { man.points[$0] }, n = simd_cross(p[1] - p[0], p[2] - p[0]), center = (p[0] + p[1] + p[2]) / 3
                                return simd_length(n) > 1e-12 ? ([center] + p.map { $0 + (center - $0) * 0.25 }).map { ($0, simd_normalize(n)) } : []
                            }
                        }
                        XCTAssertGreaterThan(inside.count, detail == .lowPoly ? 6 : 60)
                        for (view, look) in [("front", front), ("left", side), ("right", -side), ("low", simd_normalize(front - up * 0.4))] {
                            let bare = spots.filter { spot, way in
                                let start = spot + way * 0.0015
                                return simd_dot(way, look) > 0.1 && !every.contains { isHidden(start, look, $0) } && !skins.contains { isHidden(start, look, $0) }
                            }
                            // Even without the skirt nothing shows: what could be bare below the bloomers is not there.
                            let short = cloth.faces.filter { $0.min()! >= cloth.points.count - lined }.flatMap { f in (1..<(f.count - 1)).map { (cloth.points[f[0]], cloth.points[f[$0]], cloth.points[f[$0 + 1]]) } }
                            let alone = spots.filter { spot, way in
                                let start = spot + way * 0.0015
                                return simd_dot(way, look) > 0.1 && !short.contains { isHidden(start, look, $0) } && !skins.contains { isHidden(start, look, $0) }
                            }.count
                            print("ALONE", build, detail, name, Int(ahead), view, alone, "of", spots.count)
                            XCTAssertEqual(alone, 0, "\(build) \(detail) \(name) \(ahead) \(view), without the skirt")
                            print("MODEST", build, detail, name, Int(ahead), view, bare.count, "of", spots.count)
                            XCTAssertEqual(bare.count, 0, "\(build) \(detail) \(name) \(ahead) \(view), hips and upper thighs")
                        }
                    }
                    // A leg that is raised so far shows from below. Then the eye is a little higher, as cameras are.
                    let tilt = up * (ahead > 70 ? 0.5 : 0)
                    for (view, look) in [("front", front), ("left", side), ("right", -side), ("half", simd_normalize(front + side))].map({ ($0.0, simd_normalize($0.1 + tilt)) }) {
                        var seen = 0, bareSpots = 0, naked = 0, tops = 0, over = 0, most = 0.0
                        for i in man.points.indices {
                            let t = simd_dot(man.still[i] - hip, knee - hip) / simd_length_squared(knee - hip)
                            // The top and the outside of the thigh. From below, everybody sees a leg.
                            guard t > 0.05, t < (ahead > 75 ? 0.35 : 0.5), (0..<4).contains(where: { Int(man.pulls[i].jointIndices[$0]) == number && man.pulls[i].weights[$0] > 0.5 }), simd_length(normals[i]) > 0, simd_dot(simd_normalize(normals[i]), look) > 0.2, simd_dot(simd_normalize(normals[i]), up) > -0.2 else { continue }
                            seen += 1
                            let start = man.points[i] + look * 0.0005
                            func hides(_ q: (SIMD3<Double>, SIMD3<Double>, SIMD3<Double>), _ look: SIMD3<Double>) -> Bool {
                                let e1 = q.1 - q.0, e2 = q.2 - q.0, h = simd_cross(look, e2), a = simd_dot(e1, h)
                                guard abs(a) > 1e-14 else { return false }
                                let s = start - q.0, u = simd_dot(s, h) / a, c = simd_cross(s, e1), v = simd_dot(look, c) / a
                                return u >= 0 && v >= 0 && u + v <= 1 && simd_dot(e2, c) / a > 0
                            }
                            if !triangles.contains(where: { hides($0, look) }) { bareSpots += 1; if !every.contains(where: { hides($0, look) }) { naked += 1 }; most = max(most, t) }
                            // Between the legs the eye gets in below a raised hem, as with any skirt. A leg that lies on the cloth, as seen from above in front, is what must not be.
                            if simd_dot(simd_normalize(normals[i]), up) > 0.5 {
                                tops += 1
                                if !triangles.contains(where: { hides($0, simd_normalize(up + front)) }) { over += 1 }
                            }
                        }
                        print("LUNGE", build, detail, name, ahead, view, bareSpots, "of", seen, "down to", (most * 100).rounded() / 100, "with the lining", naked, "over the cloth", over, "of", tops)
                        shown += bareSpots
                        if byGoals { XCTAssertLessThanOrEqual(Double(over), Double(tops) * 0.07, "\(build) \(name) \(ahead) \(view), over the cloth") }
                        if !isStiff, view == "half", ahead <= 75 { XCTAssertGreaterThan(seen, 2) }
                        if !isStiff { XCTAssertLessThanOrEqual(Double(bareSpots), Double(seen) * (byGoals ? 0.35 : ahead > 75 ? 0.15 : 0.1), "\(build) \(detail) \(name) \(ahead) \(view)") }
                    }
                }
            }
        }
        if isStiff { XCTAssertGreaterThan(shown, 3, "the test sees a thigh that comes through") }
    }

    /// Where an overskirt covers the skirt below at rest, seen from outside, the skirt stays hidden in every move.
    func testASkirtStaysBelowItsOverskirtInMotion() throws { try over(.tall, [.walk, .run, .jump, .swordSlash]) }
    /// The same on a dressed figure while a clip plays, as pictures are made.
    func testASkirtStaysBelowItsOverskirtOnADressedFigure() throws { try over(.hero, HumanMove.basic, dressed: true) }

    func testASmallOverskirtKeepsItsBeltOnBothLeads() throws {
        // The upper 20 mm reaches farther into a small waistband, even with a shorter step.
        let scale = CharacterBody(.small).height / CharacterBody(.tall).height
        let steps = [0.5, 0.625, 0.75, 0.875, 1.0].flatMap { [($0, true), ($0, false)] }
        try over(.small, [], lunges: steps + steps.map { ($0.0 * scale, $0.1) })
    }

    private func over(_ build: CharacterBody.Build, _ moves: [HumanMove], dressed: Bool = false,
                      lunges: [(size: Double, left: Bool)] = [(0.5, true), (0.75, true), (1.0, true)]) throws {
        let id = ObjectID()
        var scene = DocumentSnapshot.makeEmpty()
        func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        try run(scene.characterCommand(CharacterBody(build, detail: .medium), name: "Hero", objectID: id, moves: .init(moves: moves)).command)
        let rigID = try XCTUnwrap(scene.skeletons.keys.first)
        if dressed { try run(scene.dressCommand([Garment(.shirt), Garment(.boots)], on: id).command) }
        var made = [ObjectID]()
        for ruffle in [Ruffle(.waist, layers: 5, fullness: 3, evenness: 0.1, flare: 0.4, rise: 0.05, spread: 1, top: 0.45, lift: 0.45, swirl: 0.15, gathers: 0.8, waves: 0.6).swinging(0.7, 0.35),
                       Ruffle(.waist, layers: 1, length: 1.7, fullness: 3.4, depth: 0.8, evenness: 0.3, flare: 0, rise: 0.8, opening: 0.26, facing: 10, spread: 0.8, gathers: 1, waves: 0.15, edge: .plain)] {
            let next = try scene.ruffleCommand(ruffle, on: id)
            made.append(next.id)
            try run(HairMotion.adding(to: next.command, of: rigID, in: scene))
        }
        let rig = try XCTUnwrap(scene.skeletons[rigID]), body = try HumanBones(rig), rest = rig.restWorldMatrices(), up = simd_normalize(body.up), middle = rest[body.hips]!.transformPoint(.zero)
        struct Part { var points: [SIMD3<Double>], pulls: [VertexSkinInfluence], triangles: [(Int, Int, Int)] }
        let parts = try made.map { object -> Part in
            let data = try XCTUnwrap(scene.objects[object]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), all = try XCTUnwrap(data.skinBinding).vertexWeights, world = scene.matrix(of: object, asSeenBy: rig), corners = mesh.corners
            let places = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
            return Part(points: mesh.vertices.map { world.transformPoint(SIMD3<Double>(pgVec3d: $0.position)) }, pulls: mesh.vertices.map { all[$0.id]! }, triangles: mesh.faces.flatMap { f -> [(Int, Int, Int)] in
                let p = (0..<Int(f.cornerCount)).map { places[corners[Int(f.cornerStart) + $0].vertexID]! }
                return (1..<(p.count - 1)).map { (p[0], p[$0], p[$0 + 1]) }
            })
        }
        // A nearby moving fold must not pull the top seam away from the hips.
        let outer = parts[1], waist = outer.points.map { simd_dot($0, up) }.max()!
        let seam = outer.points.indices.filter { abs(simd_dot(outer.points[$0], up) - waist) < 1e-6 }
        XCTAssertGreaterThan(seam.count, 1)
        XCTAssertTrue(seam.allSatisfy { i in
            outer.pulls[i].shares.allSatisfy { rig.joints[Int($0.bone)].id == body.hips }
        }, "the overskirt seam follows only the hips")
        /// The points of the skirt that have the overskirt outside of them, and how far.
        func covered(_ skirt: [SIMD3<Double>], _ over: [SIMD3<Double>], _ center: SIMD3<Double>, _ up: SIMD3<Double>, _ wanted: [Int]) -> Set<Int> {
            let boxes = parts[1].triangles.map { t in (simd_min(simd_min(over[t.0], over[t.1]), over[t.2]), simd_max(simd_max(over[t.0], over[t.1]), over[t.2])) }
            return Set(wanted.filter { i in
                let p = skirt[i], away = p - center, look = simd_normalize(away - up * simd_dot(away, up)), end = p + look * 0.8, low = simd_min(p, end), high = simd_max(p, end)
                return parts[1].triangles.indices.contains { k in
                    guard all(boxes[k].0 .<= high), all(boxes[k].1 .>= low) else { return false }
                    let t = parts[1].triangles[k], a = over[t.0], e1 = over[t.1] - a, e2 = over[t.2] - a, h = simd_cross(look, e2), d = simd_dot(e1, h)
                    guard abs(d) > 1e-14 else { return false }
                    let s = p - a, u = simd_dot(s, h) / d, c = simd_cross(s, e1), v = simd_dot(look, c) / d
                    return u >= 0 && v >= 0 && u + v <= 1 && simd_dot(e2, c) / d > 0
                }
            })
        }
        // Behind, where the overskirt hangs far down.
        let behind = parts[0].points.indices.filter { simd_dot(parts[0].points[$0] - middle, body.forward) < -0.05 && $0 % 6 == 0 }
        let still = covered(parts[0].points, parts[1].points, middle, up, behind).sorted()
        XCTAssertGreaterThan(still.count, 200)
        XCTAssertGreaterThan(Double(still.count), Double(behind.count) * 0.96, "it is wide enough to lie over the whole skirt")
        for clip in dressed ? [] : MotionCheck.clips(of: rig, in: scene) {
            var worst = (0.0, 0), sum = 0.0, count = 0.0
            for frame in stride(from: clip.startFrame, through: clip.endFrame, by: 6) {
                let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: scene, clipID: clip.id, tick: clip.tick(atFrame: frame)).pose
                let solved = SkinningEvaluator.evaluateSkeleton(rig, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose), curves: scene.rigCurves, inOwnSpace: true).jointWorldMatrices
                let skin = rig.joints.map { solved[$0.id]! * rest[$0.id]!.inverse }, hips = skin[rig.joints.firstIndex { $0.id == body.hips }!]
                let now = parts.map { part in part.points.indices.map { i in (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(part.pulls[i].jointIndices[$1])].transformPoint(part.points[i]) * Double(part.pulls[i].weights[$1]) } } }
                let kept = covered(now[0], now[1], hips.transformPoint(middle), simd_normalize(hips.transformDirection(up)), still), share = 1 - Double(kept.count) / Double(still.count)
                if share > worst.0 { worst = (share, frame) }
                sum += share
                count += 1
            }
            print("OVER", clip.name, "worst", (worst.0 * 1000).rounded() / 10, "% at", worst.1, "mean", (sum / count * 1000).rounded() / 10, "% of", still.count, "of", behind.count)
            XCTAssertLessThan(worst.0, 0.03, clip.name)
        }
        // A lunge with the feet on their goals, and the belt of every piece at its place in it.
        let front = simd_normalize(body.forward), out = simd_cross(up, front) * (simd_dot(rest[body.left.thigh]!.transformPoint(.zero) - rest[body.right.thigh]!.transformPoint(.zero), simd_cross(up, front)) > 0 ? 1 : -1)
        for (size, left) in lunges {
            var both = PoseChange()
            let side = left ? out : -out
            for (mark, way) in [(left ? ".L" : ".R", side * 0.04 + up * 0.36 + front * 0.55), (left ? ".R" : ".L", side * -0.04 + up * 0.30 - front * 0.55)] {
                let goal = try XCTUnwrap(rig.ikConstraints.first { $0.name.contains("Foot") && $0.name.hasSuffix(mark) }), from = try XCTUnwrap(scene.goalPositions(of: rigID)[goal.id])
                both.goals[goal.id] = from + way * size
            }
            let posed = try DocumentReducer.apply(command: HairMotion.settling(scene.poseCommand(both, skeletonID: rigID, label: "Move Feet"), in: scene), to: scene, selection: .init()).get().snapshot, now0 = try XCTUnwrap(posed.skeletons[rigID])
            let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: posed, clipID: dressed ? posed.clips.values.first { $0.name.contains("Idle") }?.id : nil, tick: 0).pose
            let solved = SkinningEvaluator.evaluateSkeleton(now0, pose: pose, objectWorldMatrices: try AnimationEvaluator.evaluatedWorldMatrices(snapshot: posed, pose: pose), curves: posed.rigCurves, inOwnSpace: true).jointWorldMatrices
            let skin = rig.joints.map { solved[$0.id]! * rest[$0.id]!.inverse }, hips = skin[rig.joints.firstIndex { $0.id == body.hips }!]
            let now = parts.map { part in part.points.indices.map { i in (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(part.pulls[i].jointIndices[$1])].transformPoint(part.points[i]) * Double(part.pulls[i].weights[$1]) } } }
            let kept = covered(now[0], now[1], hips.transformPoint(middle), simd_normalize(hips.transformDirection(up)), still), share = 1 - Double(kept.count) / Double(still.count)
            XCTAssertTrue(seam.allSatisfy { now[1][$0] == hips.transformPoint(outer.points[$0]) }, "the seam stays on the hips")
            print("OVER lunge", build, left ? "L" : "R", size, (share * 1000).rounded() / 10, "% of", still.count)
            XCTAssertLessThan(share, 0.03, "lunge \(size)")
            for (k, part) in parts.enumerated() {
                let top = part.points.map { simd_dot($0, up) }.max()!, high = part.points.indices.filter { simd_dot(part.points[$0], up) > top - 0.02 }
                let most = high.map { i in simd_distance(now[k][i], hips.transformPoint(part.points[i])) }.max()!
                print("BELT", build, left ? "L" : "R", size, k == 0 ? "skirt" : "overskirt", most * 1000, "mm of", high.count)
                XCTAssertLessThan(most, 0.01, "the belt stays, lunge \(size)")
            }
        }
    }
}

private extension Ruffle {
    /// The same skirt with nothing under it, to see that the tests notice what shows.
    var withoutBloomers: Ruffle { var next = self; next.hasBloomers = false; return next }
}
