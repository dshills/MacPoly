import Foundation
@testable import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest
import simd

/// A file splits the points of a figure at hard edges and seams. Clothes fit it all the same, and the figure stays as it came.
final class DressImportedTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    /// The same figure twice: straight from MacPoly, and after a trip through a GLB file.
    private func figures(_ build: CharacterBody.Build, _ detail: CharacterBody.Detail, moves: [HumanMove] = []) throws -> (own: (scene: DocumentSnapshot, id: ObjectID), file: (scene: DocumentSnapshot, id: ObjectID)) {
        let empty = DocumentSnapshot.makeEmpty(name: "Hero"), id = ObjectID()
        var own = try run(empty.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: moves)).command, empty)
        // Goals and helper bones do not fit in a GLB file without baking.
        for rig in own.skeletons.keys { own.skeletons[rig]?.ikConstraints = []; own.skeletons[rig]?.rigAuthoring = nil }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString), file = folder.appendingPathComponent("Hero.glb")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        try GLBExporter.exportGLB(snapshot: own, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: own).requiredLossCodes)).data.write(to: file)
        let read = try SceneImportPlan.add([SceneImportSettings().read(file)], to: .makeEmpty(name: "Stage")).snapshot
        return ((own, id), (read, try XCTUnwrap(read.skeletons.keys.first.flatMap { read.wearer(following: $0) })))
    }

    private func holes(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> [Double] {
        let count = try XCTUnwrap(scene.skeletons.values.first).joints.count
        return try XCTUnwrap(OutfitProbe(id, in: scene)).holes([simd_double4x4](repeating: matrix_identity_double4x4, count: count)).map(\.depth)
    }

    private func box(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> (low: SIMD3<Double>, high: SIMD3<Double>) {
        let mesh = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), world = scene.worldMatrix(objectID: id)
        let points = mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
        return (points.reduce(points[0], simd_min), points.reduce(points[0], simd_max))
    }

    func testEveryPieceFitsAFigureFromAFile() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in detail == .lowPoly ? CharacterBody.Build.allCases : [.hero] {
                let (own, file) = try figures(build, detail)
                let body = try XCTUnwrap(file.scene.objects[file.id]?.kind.meshData), mesh = try XCTUnwrap(file.scene.meshes[body.meshID])
                XCTAssertGreaterThan(mesh.vertexCount, own.scene.meshes[own.scene.objects[own.id]!.kind.meshData!.meshID]!.vertexCount, "The file did not split any point.")
                let outfits = Garment.Kind.allCases.map { ("only \($0)", [Garment($0)]) } + Outfit.allCases.map { ("\($0)", $0.pieces) }
                for (name, pieces) in outfits {
                    let title = "\(detail) \(build) \(name)"
                    do {
                        let made = try file.scene.dressCommand(pieces, on: file.id), scene = try run(made.command, file.scene)
                        let same = try own.scene.dressCommand(pieces, on: own.id), native = try run(same.command, own.scene)
                        for (piece, twin) in zip(made.pieces, same.pieces) {
                            // What ends under another piece is cut from what the other covers, a little differently for triangles than for quads.
                            if pieces.count == 1 || piece.kind == .jacket || piece.kind == .hat {
                                let a = try box(piece.id, scene), b = try box(twin.id, native)
                                XCTAssertLessThan(max(simd_distance(a.low, b.low), simd_distance(a.high, b.high)), 0.03, "\(title) \(piece.kind)")
                            }
                            let cloth = try XCTUnwrap(scene.objects[piece.id]?.kind.meshData), binding = try XCTUnwrap(cloth.skinBinding)
                            XCTAssertTrue(binding.weightReport(mesh: try XCTUnwrap(scene.meshes[cloth.meshID]), skeleton: try XCTUnwrap(scene.skeletons[binding.skeletonID])).isValid, title)
                        }
                        let open = try holes(file.id, scene), usual = try holes(own.id, native)
                        print("DRESSED", title, made.pieces.map { "\($0.kind) \($0.triangles)" }, "own", same.pieces.map(\.triangles), "holes", open.count, usual.count)
                        XCTAssertEqual(open.count, 0, "\(title) \((open.max() ?? 0) * 1000) mm, straight from MacPoly \(usual.count)")
                        XCTAssertEqual(try XCTUnwrap(OutfitProbe(file.id, in: scene)).gaps().count, 0, "\(title): one looks through the figure.")
                        // The figure itself is as it came, with its hard edges, seams and weights.
                        let after = try XCTUnwrap(scene.objects[file.id]?.kind.meshData)
                        XCTAssertEqual(scene.meshes[after.meshID]?.contentHashHex, mesh.contentHashHex, title)
                        XCTAssertEqual(after.skinBinding?.vertexWeights, body.skinBinding?.vertexWeights, title)
                        // All points in one place are covered together, so that no face is left half open.
                        let covered = after.vertexGroups.first.map { Set($0.weights.ids) } ?? []
                        XCTAssertFalse(covered.isEmpty && pieces.count > 1, title)
                        var kinds = [SIMD3<Double>: Set<Bool>]()
                        for vertex in mesh.vertices { kinds[SIMD3(pgVec3d: vertex.position), default: []].insert(covered.contains(vertex.id)) }
                        XCTAssertFalse(kinds.values.contains { $0.count > 1 }, title)
                    } catch { XCTFail("\(title): \(error)".prefix(300).description) }
                }
            }
        }
    }

    /// Legs far apart and arms up, at the end of one second.
    private func wideStance(_ scene: DocumentSnapshot) throws -> AnimationClip {
        let rig = try XCTUnwrap(scene.skeletons.values.first), bones = try HumanBones(rig), rest = rig.restWorldMatrices()
        func track(_ id: JointID, _ degrees: Double) throws -> AnimationTrack {
            let bone = try XCTUnwrap(rig.joints.first { $0.id == id }), above = try XCTUnwrap(bone.parentJointID.flatMap { rest[$0] })
            // Around the axis that points forward in the world, whatever way the bone itself lies.
            let axis = simd_normalize(above.inverse.transformDirection(bones.forward)), turn = Quatd(axis: axis, angleDegrees: degrees)
            let keys = [(0, bone.restLocalTransform.rotation), (24, turn * bone.restLocalTransform.rotation)].map { Keyframe(tick: TimeClock.frameToTicks(frame: $0.0, fps: 24), value: .quat($0.1)) }
            return AnimationTrack(target: .jointRotation(rig.id, id), keyframes: keys)
        }
        return AnimationClip(name: "Wide Stance", fps: 24, startFrame: 0, endFrame: 24, tracks: [
            try track(bones.left.thigh, 40), try track(bones.right.thigh, -40), try track(bones.left.upperArm, 60), try track(bones.right.upperArm, -60)])
    }

    /// With the trousers gone, the legs of a figure made of triangles are back, and the shirt still has a closed edge.
    func testSkinComesBackOnAnImportedFigure() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (bare, id) = try figures(.hero, detail).file
            func hidden(_ scene: DocumentSnapshot) throws -> [UInt64: Float] { try XCTUnwrap(scene.objects[id]?.kind.meshData).covered }
            let dress = try bare.dressCommand([Garment(.trousers), Garment(.shirt)], on: id), both = try run(dress.command, bare)
            let shirt = try run(bare.dressCommand([Garment(.shirt)], on: id).command, bare)
            let trousers = try XCTUnwrap(dress.pieces.first { $0.kind == .trousers }?.id)
            var less = try run(.deleteObjects(objectIDs: [trousers], keepChildren: true), both)
            let left = try hidden(less), alone = try hidden(shirt)
            XCTAssertFalse(left.isEmpty, "\(detail): the shirt still covers its part.")
            XCTAssertLessThan(left.count, try hidden(both).count, "\(detail)")
            XCTAssertEqual(left.filter { $0.value > (alone[$0.key] ?? 0) }.count, 0, "\(detail): nothing is hidden that the shirt alone would show.")
            let wide = try wideStance(less)
            less.clips[wide.id] = wide
            let skin = try OutfitCheck.findings(for: id, every: 8, in: less).filter { $0.under == less.objects[id]?.name && $0.bone != "Neck" }
            XCTAssertEqual(skin.map { "\($0.clip): \($0.piece) at \($0.bone)" }, [], "\(detail): no skin comes through the shirt.")
            let naked = try run(.deleteObjects(objectIDs: dress.pieces.filter { $0.kind == .shirt }.map(\.id), keepChildren: true), less)
            XCTAssertNil(naked.objects[id]?.kind.meshData?.coveredBy, "\(detail)")
        }
    }

    /// Clothes stay outside a figure from a file while it moves, just as they do on one that was made here.
    func testClothesCoverAnImportedFigureInMotion() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in detail == .lowPoly ? CharacterBody.Build.allCases : [.hero] {
                let (own, file) = try figures(build, detail, moves: [.idle, .walk, .run, .jump, .attack])
                for pieces in [Garment.Kind.allCases.map { Garment($0) }, Outfit.everyday.pieces] {
                    var shown = [Set<String>]()
                    for (bare, id) in [file, own] {
                        var scene = bare
                        let wide = try wideStance(scene)
                        scene.clips[wide.id] = wide
                        scene = try run(scene.dressCommand(pieces, on: id).command, scene)
                        XCTAssertGreaterThanOrEqual(MotionCheck.clips(of: try XCTUnwrap(scene.skeletons.values.first), in: scene).count, 6, "The moves came along.")
                        let found = try OutfitCheck.findings(for: id, every: detail == .lowPoly ? 3 : 8, in: scene)
                        for f in found { print("POKE", bare.name, detail, build, pieces.count, f.clip, f.under, "through", f.piece, f.bone, "frame \(f.frame)", String(format: "%.1f mm", f.depth * 1000), "\(f.count) of \(f.places)") }
                        // The skin under the chin is bare on purpose, and a collar may touch it.
                        shown.append(Set(found.filter { !($0.bone == "Neck" && $0.under == scene.objects[id]?.name) }.map { "\($0.clip): \($0.under) through \($0.piece)" }))
                    }
                    print("MOTION", detail, build, pieces.count, "from a file", shown[0].count, "own", shown[1].count)
                    // Trousers that show a hair's breadth in the boots of our own small and stocky figures may do so here.
                    XCTAssertEqual(shown[0].subtracting(shown[1]), [], "\(detail) \(build), \(pieces.count) pieces")
                    XCTAssertFalse(shown[0].contains { $0.contains(": \(own.scene.objects[own.id]?.name ?? "") through") }, "No skin.")
                }
            }
        }
    }

    /// A hero whose bones have other names, as other programs give them.
    private func renamed(_ name: (String) -> String?) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        var (scene, id) = try figures(.hero, .lowPoly).file
        let rig = try XCTUnwrap(scene.skeletons.keys.first)
        for i in scene.skeletons[rig]!.joints.indices { scene.skeletons[rig]!.joints[i].name = name(scene.skeletons[rig]!.joints[i].name) ?? "node_\(i)" }
        return (scene, id)
    }

    /// The names in the sample figures of the glTF makers.
    private static let sample = ["Hips": "Skeleton_torso_joint_1", "Spine": "Skeleton_torso_joint_2", "Chest": "torso_joint_3", "Neck": "Skeleton_neck_joint_1", "Head": "Skeleton_neck_joint_2",
                                 "Upper Arm.L": "Skeleton_arm_joint_L__4_", "Forearm.L": "Skeleton_arm_joint_L__3_", "Hand.L": "Skeleton_arm_joint_L__2_",
                                 "Upper Arm.R": "Skeleton_arm_joint_R", "Forearm.R": "Skeleton_arm_joint_R__2_", "Hand.R": "Skeleton_arm_joint_R__3_",
                                 "Thigh.L": "leg_joint_L_1", "Shin.L": "leg_joint_L_2", "Foot.L": "leg_joint_L_3", "Toes.L": "leg_joint_L_5",
                                 "Thigh.R": "leg_joint_R_1", "Shin.R": "leg_joint_R_2", "Foot.R": "leg_joint_R_3", "Toes.R": "leg_joint_R_5"]

    func testClothesAndHairFindABodyByItsShape() throws {
        let plain = try figures(.hero, .lowPoly).file, usual = try run(plain.scene.dressCommand(Outfit.explorer.pieces, on: plain.id).command, plain.scene)
        for (title, names) in [("sample", { Self.sample[$0] }), ("no names", { _ in nil })] as [(String, (String) -> String?)] {
            let (bare, id) = try renamed(names), rig = try XCTUnwrap(bare.skeletons.values.first)
            XCTAssertThrowsError(try HumanBones(rig), "The names alone say nothing.")
            XCTAssertNil(HumanBones.problem(of: rig))
            let dress = try bare.dressCommand(Outfit.explorer.pieces, on: id)
            var scene = try run(dress.command, bare)
            XCTAssertEqual(try holes(id, scene), [], title)
            for (kind, piece, _) in dress.pieces {
                let twin = try XCTUnwrap(usual.garments(on: plain.id).first { usual.objects[$0]?.garment?.kind == kind }), a = try box(piece, scene), b = try box(twin, usual)
                XCTAssertLessThan(max(simd_distance(a.low, b.low), simd_distance(a.high, b.high)), 1e-6, "\(title) \(kind)")
            }
            let hair = try scene.hairCommand(HairStyle(), on: id)
            scene = try run(hair.command, scene)
            XCTAssertGreaterThan(try box(hair.objectID, scene).high.y, try box(id, scene).high.y - 0.02, title)
        }
    }

    func testAPlainReasonWhenABodyCannotBeDressed() throws {
        var (scene, id) = try renamed { Self.sample[$0] }
        let rig = try XCTUnwrap(scene.skeletons.keys.first)
        // A figure whose left arm ends at the elbow.
        var gone = Set(scene.skeletons[rig]!.joints.filter { $0.name == "Skeleton_arm_joint_L__3_" }.map(\.id))
        for _ in 0..<6 { for bone in scene.skeletons[rig]!.joints where bone.parentJointID.map(gone.contains) == true { gone.insert(bone.id) } }
        scene.skeletons[rig]!.joints.removeAll { gone.contains($0.id) }
        let reason = try XCTUnwrap(HumanBones.problem(of: scene.skeletons[rig]!))
        print("REASON", reason)
        XCTAssertTrue(reason.contains("two arms"))
        XCTAssertTrue(reason.contains("Add Human Rig"))
        XCTAssertThrowsError(try scene.dressCommand([Garment(.shirt)], on: id)) { XCTAssertTrue($0.localizedDescription.contains(reason), $0.localizedDescription) }
        // Something with three bones is no person, so nothing is said about clothes until somebody asks for them.
        scene.skeletons[rig]!.joints.removeAll { !["Skeleton_torso_joint_1", "Skeleton_torso_joint_2", "torso_joint_3"].contains($0.name) }
        XCTAssertNil(HumanBones.problem(of: scene.skeletons[rig]!))
        // A body that lies on its belly, like an animal.
        var lying = try renamed { Self.sample[$0] }.scene
        let belly = try XCTUnwrap(lying.skeletons.keys.first), root = try XCTUnwrap(lying.skeletons[belly]?.joints.firstIndex { $0.name == "Skeleton_torso_joint_2" })
        lying.skeletons[belly]!.joints[root].restLocalTransform.rotation = Quatd(axis: [1, 0, 0], angleDegrees: 80) * lying.skeletons[belly]!.joints[root].restLocalTransform.rotation
        XCTAssertThrowsError(try HumanBones.found(in: lying.skeletons[belly]!)) { print("LYING", $0.localizedDescription); XCTAssertTrue($0.localizedDescription.contains("upright")) }
    }

    /// Automatic weights often give the jaw to the neck, and only the crown to the head.
    func testAHeadThatHangsOnItsNeckTakesHatAndHair() throws {
        let plain = try figures(.hero, .lowPoly).file
        var scene = plain.scene
        let rig = try XCTUnwrap(scene.skeletons.values.first), bones = try HumanBones(rig)
        let head = try XCTUnwrap(rig.joints.firstIndex { $0.id == bones.head }), neck = try XCTUnwrap(rig.joints.firstIndex { $0.id == rig.joints[head].parentJointID })
        var data = try XCTUnwrap(scene.objects[plain.id]?.kind.meshData), binding = try XCTUnwrap(data.skinBinding)
        let mesh = try XCTUnwrap(scene.meshes[data.meshID]), start = try XCTUnwrap(rig.restWorldMatrices()[bones.head]).transformPoint(.zero).y, top = mesh.vertices.map(\.position.y).max()!
        for vertex in mesh.vertices where vertex.position.y < start + (top - start) * 0.7 {
            guard var pull = binding.vertexWeights[vertex.id] else { continue }
            for k in 0..<4 where Int(pull.jointIndices[k]) == head { pull.jointIndices[k] = .init(neck) }
            binding.vertexWeights[vertex.id] = pull
        }
        data.skinBinding = binding
        scene.objects[plain.id]?.kind = .mesh(data)
        let usual = try plain.scene.hairHead(of: plain.id), found = try scene.hairHead(of: plain.id)
        XCTAssertEqual(simd_length(found.place.columns.1), simd_length(usual.place.columns.1), accuracy: simd_length(usual.place.columns.1) * 0.2, "As tall a head as before.")
        for pieces in [[Garment(.hat)], Outfit.explorer.pieces] { XCTAssertNoThrow(try run(scene.dressCommand(pieces, on: plain.id).command, scene)) }
        XCTAssertNoThrow(try run(scene.hairCommand(HairStyle(), on: plain.id).command, scene))
    }

    /// On a very coarse body one edge reaches from the chest to the hips, and the distance to a hem is level for most of the way.
    func testACutOnALongEdgeLiesWhereTheHemIs() {
        let hem = { (t: Double) in max(-0.04, (t - 0.8) * 0.5) }, even = 0.04 / (0.04 + 0.1)
        XCTAssertEqual(Garment.crossing(even, within: 0.02, hem), 0.8, accuracy: 1e-5)
        XCTAssertEqual(Garment.crossing(1 - even, within: 0.02) { hem(1 - $0) }, 0.2, accuracy: 1e-5, "The same from the other end.")
        XCTAssertEqual(Garment.crossing(0.79, within: 0.02, hem), 0.79, "A good guess stays.")
    }

    func testTheProbeSeesWhereNothingCoversHiddenSkin() throws {
        let (scene, id) = try figures(.hero, .lowPoly).own
        var dressed = try run(scene.dressCommand(Outfit.everyday.pieces, on: id).command, scene)
        XCTAssertEqual(try XCTUnwrap(OutfitProbe(id, in: dressed)).gaps().count, 0)
        // The shirt goes, and the skin that it hid stays hidden.
        let shirt = try XCTUnwrap(dressed.garments(on: id).first { dressed.objects[$0]?.garment?.kind == .shirt })
        dressed.objects[shirt] = nil
        dressed.objectOrder.removeAll { $0 == shirt }
        XCTAssertGreaterThan(try XCTUnwrap(OutfitProbe(id, in: dressed)).gaps().count, 50)
    }
}
