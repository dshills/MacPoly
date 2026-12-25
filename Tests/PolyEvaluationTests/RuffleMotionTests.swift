import PolyCore
import XCTest
import simd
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
    func testAPlainSkirtCoversEveryMove() throws { for build in CharacterBody.Build.allCases { try check(build, .lowPoly, Ruffle(.waist), moves: moves, every: 3) } }
    /// The same looks find legs below a skirt that ends far too high.
    func testAShortSkirtIsNoticed() throws { try check(.hero, .lowPoly, Ruffle(.waist, length: 0.3), moves: [.run], every: 3, isTooShort: true) }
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
        let skirt = try put(Ruffle(.waist)), first = bones(), soft = reach()
        XCTAssertEqual(first.count, 8)
        print("SWING", soft.mapValues { $0.map { ($0 * 10).rounded() / 10 } })
        for (name, angles) in soft where name.contains("Run") {
            XCTAssertGreaterThan(angles.max()!, 5, name)
            XCTAssertLessThan(angles[0], 14, "\(name): the front stays down")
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
        for (name, angles) in soft where name.contains("Run") { XCTAssertLessThan(stiff[name]!.max()!, angles.max()!, name) }
        // A second piece has bones of its own, and the first keeps its skin when it goes.
        let before = scene.objects[skirt], over = try put(Ruffle(.waist, layers: 1, length: 0.6, opening: 0.36))
        XCTAssertGreaterThan(bones().count, first.count)
        try run(scene.ruffleRemovalCommand(over))
        XCTAssertEqual(bones(), first)
        XCTAssertEqual(scene.objects[skirt], before)
        // Without swing there are no bones, and nothing is left behind.
        _ = try put(Ruffle(.waist).swinging(0, 0), skirt)
        XCTAssertEqual(scene.skeletons, bare.skeletons)
        XCTAssertEqual(scene.clips, bare.clips)
        let last = try put(Ruffle(.waist).swinging(1, 0.35), skirt)
        try run(scene.ruffleRemovalCommand(last))
        XCTAssertEqual(scene.skeletons, bare.skeletons)
        XCTAssertEqual(scene.clips, bare.clips)
        XCTAssertNil(scene.objects[last])
    }
}
