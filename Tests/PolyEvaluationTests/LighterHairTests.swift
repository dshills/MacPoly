import XCTest
import simd
@testable import PolyCore
import PolyAutomation
@testable import PolyEvaluation

/// Hair that was made lighter for a game stays so when it changes.
final class LighterHairTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private struct Hero { var scene: DocumentSnapshot, id: ObjectID, rig: SkeletonID, hair: ObjectID }

    private func braided(_ cut: LayeredCut = .twinBraids) throws -> Hero {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), rig = SkeletonID()
        let start = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, skeletonID: rig, moves: .init(moves: [.walk])).command, empty)
        let made = try start.drawnHairCommand(cut, on: id)
        return Hero(scene: try run(HairMotion.adding(to: made.command, of: rig, in: start), start), id: id, rig: rig, hair: made.objectID)
    }

    private func bones(_ hero: Hero) -> [JointNode] { hero.scene.skeletons[hero.rig]!.joints.filter { HairSwing.isHairBone($0.name) } }

    private func without(_ gone: [JointNode], _ hero: Hero) throws -> Hero {
        var next = hero
        next.scene = try run(BoneReducer(hero.rig, in: hero.scene).reduce(BoneReduction(remove: Set(gone.map(\.id)))).command, hero.scene)
        XCTAssertEqual(bones(next).count, bones(hero).count - gone.count)
        return next
    }

    private func change(_ hero: Hero, _ edit: (HairStyle) throws -> HairStyle) throws -> (hero: Hero, new: NewHairBones) {
        let style = try edit(XCTUnwrap(hero.scene.objects[hero.hair]?.hair)), made = try hero.scene.hairCommand(style, on: hero.id, replacing: hero.hair)
        var next = hero
        next.scene = try run(HairMotion.adding(to: made.command, of: hero.rig, in: hero.scene), hero.scene)
        let rig = next.scene.skeletons[hero.rig]!, data = next.scene.objects[hero.hair]!.kind.meshData!
        try rig.validateRig()
        for vertex in next.scene.meshes[data.meshID]!.vertices {
            let pull = try XCTUnwrap(data.skinBinding?.vertexWeights[vertex.id])
            XCTAssertEqual((0..<4).reduce(Float(0)) { $0 + pull.weights[$1] }, 1, accuracy: 0.01)
            XCTAssertTrue((0..<4).allSatisfy { pull.weights[$0] == 0 || Int(pull.jointIndices[$0]) < rig.joints.count })
        }
        return (next, made.newBones)
    }

    /// Second bones of braids: the ones after them hang on the first ones then.
    private func middles(_ hero: Hero) throws -> [JointNode] { try XCTUnwrap(hero.scene.hangingHair(on: hero.rig)).chains.filter { $0.line > 2 }.map { $0.bones[1] } }

    func testAColorAndAnotherSwingLeaveBonesAndWeightsAlone() throws {
        let whole = try braided(), light = try without(middles(whole), whole)
        func binding(_ hero: Hero) -> MeshSkinBinding? { hero.scene.objects[hero.hair]?.kind.meshData?.skinBinding }
        let red = try change(light) { var next = $0; next.color = [0.5, 0.02, 0.02]; return next }
        XCTAssertEqual(red.hero.scene.skeletons[light.rig], light.scene.skeletons[light.rig])
        XCTAssertEqual(binding(red.hero), binding(light))
        XCTAssertEqual(red.hero.scene.clips, light.scene.clips)
        XCTAssertEqual(red.new, NewHairBones())
        XCTAssertEqual(try change(light) { try $0.tied(with: [0, 0.1, 0.6]) }.hero.scene.skeletons[light.rig], light.scene.skeletons[light.rig])
        // Keys of the swing are still known as such, so that another swing reaches them.
        XCTAssertTrue(light.scene.clips.values.contains { $0.tracks.contains(where: \.isSwing) })
        let loose = try change(light) { try $0.swinging(1, 0.1) }
        XCTAssertEqual(loose.hero.scene.skeletons[light.rig]?.joints, light.scene.skeletons[light.rig]?.joints)
        XCTAssertEqual(binding(loose.hero), binding(light))
        XCTAssertNotEqual(loose.hero.scene.clips, light.scene.clips)
    }

    func testAChangeOfFormKeepsTheBonesThatAreLeft() throws {
        let whole = try braided(), light = try without(middles(whole), whole), names = Set(bones(light).map(\.name))
        let long = try change(light) { style in
            var next = style
            next.layers = style.layers?.map { var layer = $0; if layer.kind == .braid { layer.width *= 1.15 }; return layer }
            return next
        }
        XCTAssertEqual(Set(bones(long.hero).map(\.name)), names)
        XCTAssertEqual(long.new, NewHairBones(count: 0, wasLighter: true))
        XCTAssertNil(long.new.note)
        // Each bone reaches to the next one, and nothing keys their places any more.
        let hanging = try XCTUnwrap(long.hero.scene.hangingHair(on: light.rig)), worlds = long.hero.scene.skeletons[light.rig]!.restWorldMatrices()
        for chain in hanging.chains {
            XCTAssertTrue(chain.aims.isEmpty)
            for i in 0..<chain.line { XCTAssertLessThan(simd_distance(worlds[chain.bones[i].id]!.transformPoint([0, chain.bones[i].boneLength, 0]), chain.points[i + 1]), 1e-6) }
        }
        let mine = hanging.bones
        for clip in long.hero.scene.clips.values {
            for track in clip.tracks { if case .jointTranslation(light.rig, let bone) = track.target { XCTAssertFalse(mine.contains(bone)) } }
        }
        // All bones come back on request.
        let still = try change(light) { try $0.swinging(0, nil) }
        XCTAssertTrue(bones(still.hero).isEmpty)
        XCTAssertEqual(bones(try change(still.hero) { try $0.swinging(0.7, nil) }.hero).count, bones(whole).count)
    }

    func testANewLockBringsItsBonesAndSaysSo() throws {
        let whole = try braided(), light = try without(middles(whole), whole), before = bones(light).count
        let lock: [SIMD3<Double>] = [[0.1, 0.3, -0.45], [0.12, -0.3, -0.5], [0.12, -1.0, -0.5]]
        let drawn = try change(light) { try $0.drawing(lock) }
        XCTAssertGreaterThan(drawn.new.count, 0)
        XCTAssertEqual(bones(drawn.hero).count, before + drawn.new.count)
        XCTAssertTrue(drawn.new.note?.contains("not there before") == true)
        // On hair with all its bones, a new lock needs no word.
        XCTAssertNil(try change(whole) { try $0.drawing(lock) }.new.note)
    }

    func testABraidWithoutItsMiddleBonesStaysStillOnAStillHead() throws {
        let whole = try braided(), light = try without(middles(whole), whole), hanging = try XCTUnwrap(light.scene.hangingHair(on: light.rig))
        let rest = light.scene.skeletons[light.rig]!.restWorldMatrices()
        XCTAssertTrue(hanging.chains.contains { $0.line > 1 })
        for chain in hanging.chains {
            let moved = hanging.swing.motion(of: chain, head: hanging.head, frames: Array(repeating: rest, count: 6), fps: 24, loops: false, rest: rest, obstacles: hanging.obstacles)
            for row in moved.turns { for (turn, bone) in zip(row, chain.bones) { XCTAssertLessThan(turn.angularDistanceRadians(to: bone.restLocalTransform.rotation), 0.02, bone.name) } }
        }
    }
}
