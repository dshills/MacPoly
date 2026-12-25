import XCTest
import simd
@testable import PolyCore
@testable import PolyEvaluation

/// A sword goes into the fist by one choice, on any body, in any pose and at any place, and stays there in every move.
final class HandPlacementTests: XCTestCase {
    private struct Stage { var scene: DocumentSnapshot; let hero, sword: ObjectID; let rig: SkeletonID; var body: HumanBones }

    /// A figure and a box as a sword. The origin of the box is the middle of its handle, `below` its end and above it the blade.
    private func stage(_ body: CharacterBody, at place: SIMD3<Double> = .zero, turn: Double = 0, sword size: SIMD3<Double> = [0.05, 0.9, 0.015], below: Double = 0.1, scale: SIMD3<Double> = [1, 1, 1]) throws -> Stage {
        let empty = DocumentSnapshot.makeEmpty(), hero = ObjectID(), rig = SkeletonID()
        let made = try empty.characterCommand(body, name: "Hero", objectID: hero, skeletonID: rig, at: place, turn: turn, moves: .init(moves: [.idle, .walk, .swordReady, .swordSlash]))
        var scene = try DocumentReducer.apply(command: made.command, to: empty, selection: .init()).get().snapshot
        let half = size / 2, points = (0..<8).map { SIMD3<Double>($0 & 1 == 0 ? -half.x : half.x, $0 & 2 == 0 ? -below : size.y - below, $0 & 4 == 0 ? -half.z : half.z) }
        let sides: [[UInt32]] = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]]
        let blade = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 4, count: 6), faceVertexIndices: sides.flatMap { $0 }).get().mesh
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: [3, 2, 1], rotation: .fromEulerXYZDegrees([10, 50, 80]), scale: scale),
                                kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
        scene.meshes[blade.meshID] = blade
        scene.objects[sword.id] = sword
        scene.objectOrder.append(sword.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(sword.id)
        return Stage(scene: scene, hero: hero, sword: sword.id, rig: rig, body: try HumanBones(try XCTUnwrap(scene.skeletons[rig])))
    }

    private func attach(_ stage: inout Stage, to hand: JointID, clip: String?, frame: Int, place: BoneAttachmentMotion.Place = .hand) throws -> [String] {
        let id = try clip.map { name in try XCTUnwrap(stage.scene.clips.values.first { $0.name == name }).id }, link = try BoneAttachmentMotion.link(stage.rig, hand, in: stage.scene)
        let change = try BoneAttachmentMotion.attach([stage.sword], to: link, place: place, in: stage.scene, at: .init(clipID: id, frame: frame))
        stage.scene = try DocumentReducer.apply(command: .changeAttachments(change), to: stage.scene, selection: .init()).get().snapshot
        return change.notes
    }

    /// How far the handle is from the middle of the fist, and the angle between the blade and the way the fist holds one, at a frame of a clip.
    /// The fist comes from the hand bone alone: its place at rest, carried by the bone.
    private func miss(_ stage: Stage, _ hand: JointID, clip: AnimationClip, frame: Int) throws -> (distance: Double, angle: Double) {
        let link = try BoneAttachmentMotion.link(stage.rig, hand, in: stage.scene), isLeft = hand == stage.body.left.hand
        let shown = try BoneAttachmentMotion.Shown(stage.scene, .init(clipID: clip.id, frame: frame))
        let rest = try BoneAttachmentMotion.Shown(BoneAttachmentMotion.atRest(stage.scene, stage.rig), clipID: nil, tick: 0).bone(link)
        let grip = try XCTUnwrap(try stage.scene.weaponGrip(skeletonID: stage.rig, isBow: isLeft)), carry = try shown.bone(link) * rest.inverse, sword = try shown.world(stage.sword)
        let blade = simd_normalize(sword.transformDirection([0, 1, 0])), want = simd_normalize(carry.transformDirection(grip.direction))
        return (simd_distance(sword.transformPoint(.zero), carry.transformPoint(grip.position)), acos(min(1, simd_dot(blade, want))) * 180 / .pi)
    }

    func testASwordGoesIntoTheHandOnEveryBodyInEveryPose() throws {
        for build in CharacterBody.Build.allCases {
            for (clip, frame) in [("Hero Idle", 0), ("Hero Walk", 7), ("Hero Sword Slash", 13)] {
                var stage = try stage(CharacterBody(build), at: [2, 0.5, -1], turn: 130)
                let hand = stage.body.right.hand
                XCTAssertEqual(try attach(&stage, to: hand, clip: clip, frame: frame), [])
                for other in stage.scene.clips.values { for at in [0, 5, 12, 20] {
                    let miss = try miss(stage, hand, clip: other, frame: at)
                    XCTAssertLessThan(miss.distance, 0.001, "\(build), attached in \(clip): \(other.name) at \(at)")
                    XCTAssertLessThan(miss.angle, 0.1, "\(build), attached in \(clip): \(other.name) at \(at)")
                } }
                // The hand itself is there too, not only a place that is worked out: the wrist is less than a hand away.
                let shown = try BoneAttachmentMotion.Shown(stage.scene, .init(clipID: stage.scene.clips.values.first { $0.name == "Hero Idle" }?.id, frame: 0))
                let wrist = try shown.bone(try BoneAttachmentMotion.link(stage.rig, hand, in: stage.scene)).transformPoint(.zero), size = BodyMeasure(stage.body, in: stage.scene).hand
                XCTAssertLessThan(simd_distance(try shown.world(stage.sword).transformPoint(.zero), wrist), size, "\(build)")
            }
        }
    }

    /// The mistake that this place is made for: numbers for the pose at rest, used at a frame of a move.
    func testTheNumbersAtRestMissTheHandInAMove() throws {
        var stage = try stage(CharacterBody())
        let hand = stage.body.right.hand, grip = try XCTUnwrap(try stage.scene.weaponGrip(skeletonID: stage.rig))
        stage.scene.objects[stage.sword]?.transform = Transform(translation: grip.position)
        _ = try attach(&stage, to: hand, clip: "Hero Idle", frame: 0, place: .keep)
        let idle = try XCTUnwrap(stage.scene.clips.values.first { $0.name == "Hero Idle" })
        XCTAssertGreaterThan(try miss(stage, hand, clip: idle, frame: 0).distance, 0.3)
        _ = try attach(&stage, to: hand, clip: "Hero Idle", frame: 0)
        XCTAssertLessThan(try miss(stage, hand, clip: idle, frame: 0).distance, 0.001)
    }

    func testTheLeftHandSizesAndPickingUp() throws {
        var left = try stage(CharacterBody(), scale: [2, 1.5, 0.5])
        XCTAssertEqual(try attach(&left, to: left.body.left.hand, clip: "Hero Walk", frame: 3), [])
        let walk = try XCTUnwrap(left.scene.clips.values.first { $0.name == "Hero Walk" }), now = try BoneAttachmentMotion.Shown(left.scene, .init(clipID: walk.id, frame: 9)).world(left.sword)
        XCTAssertLessThan(try miss(left, left.body.left.hand, clip: walk, frame: 9).distance, 0.001)
        for (i, size) in [2, 1.5, 0.5].enumerated() { XCTAssertEqual(simd_length(SIMD3(now[i].x, now[i].y, now[i].z)), size, accuracy: 1e-6, "It keeps its size.") }

        var later = try stage(CharacterBody())
        let hand = later.body.right.hand
        let slash = try XCTUnwrap(later.scene.clips.values.first { $0.name == "Hero Sword Slash" }), link = try BoneAttachmentMotion.link(later.rig, hand, in: later.scene)
        let change = try BoneAttachmentMotion.pickUp([later.sword], with: link, place: .hand, in: later.scene, at: .init(clipID: slash.id, frame: 8))
        later.scene = try DocumentReducer.apply(command: .changeAttachments(change), to: later.scene, selection: .init()).get().snapshot
        XCTAssertLessThan(try miss(later, hand, clip: slash, frame: 14).distance, 0.001)
        XCTAssertGreaterThan(try miss(later, hand, clip: slash, frame: 4).distance, 1, "It lies where it was until then.")
    }

    func testAHandleWithoutAGoodOriginAndABoneThatIsNoHandSaySo() throws {
        var middle = try stage(CharacterBody(), below: 0.45)
        XCTAssertTrue(try attach(&middle, to: middle.body.right.hand, clip: nil, frame: 0).contains { $0.contains("holds the middle") })
        var outside = try stage(CharacterBody(), below: -0.5)
        XCTAssertTrue(try attach(&outside, to: outside.body.right.hand, clip: nil, frame: 0).contains { $0.contains("lies outside") })
        var foot = try stage(CharacterBody())
        XCTAssertThrowsError(try attach(&foot, to: foot.body.left.foot, clip: nil, frame: 0)) { XCTAssertTrue("\($0.localizedDescription)".contains("is not a hand. Choose “Hand.R” or “Hand.L”"), $0.localizedDescription) }
    }
}
