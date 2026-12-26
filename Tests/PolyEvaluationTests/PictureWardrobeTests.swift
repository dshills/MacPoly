import PolyCore
import PolyEvaluation
import XCTest

final class PictureWardrobeTests: XCTestCase {
    func testFittedLayersSurvivePoseAndRemainEditable() throws {
        let fit = try NewFigure.Wardrobe(hairTip: [0.7, 0.26], locks: [0.71, 1.9], hem: [0.8, 0.78],
                                         skirt: [0.185, 0.24], colors: [.bottom: [0.01, 0.12, 0.30]], curl: 0.35)
        var body = CharacterBody(.realistic, height: 1.75, head: 0.139, legs: 0.52, width: 0.90,
                                 detail: .medium, face: .init(.natural), colors: fit.colors)
        body.bareLegs = true
        let base = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let made = try NewFigure.add(body, name: "Pia", objectID: id, expressions: false, blinks: false,
                                     moves: .init(moves: [.walk]), hair: fit.hair, skirt: .layeredSkirt,
                                     wardrobe: fit, to: base)
        let scene = try DocumentReducer.apply(command: made.command, to: base, selection: .init()).get().snapshot
        let hair = try XCTUnwrap(made.hairID.flatMap { scene.objects[$0] })
        let skirt = try XCTUnwrap(scene.ruffles(on: id).first.flatMap { scene.objects[$0] })
        XCTAssertEqual(hair.hair?.drawn, .flowing)
        XCTAssertTrue(try XCTUnwrap(hair.hair?.layers).contains { $0.curl == fit.curl })
        XCTAssertEqual(skirt.ruffle?.color, fit.colors[.bottom])
        XCTAssertEqual(skirt.ruffle?.edge, .folded)
        XCTAssertGreaterThan(try XCTUnwrap(skirt.ruffle?.layers), 1)
        XCTAssertNotEqual(skirt.ruffle?.length, 1)
        for part in [hair, skirt] {
            XCTAssertEqual(part.kind.meshData?.skinBinding?.skeletonID, made.skeletonID)
        }
        let meshID = try XCTUnwrap(skirt.kind.meshData?.meshID)
        let vertices = try XCTUnwrap(scene.meshes[meshID]).vertices
        let y = try XCTUnwrap(vertices.map { $0.position.y }.min())
        XCTAssertEqual(y / body.height, 0.24, accuracy: 0.03)
        let walk = try XCTUnwrap(scene.clips.values.first)
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        for prefix in ["Hair ", "Cloth "] {
            let joints = rig.joints.filter { $0.name.hasPrefix(prefix) }
            XCTAssertTrue(joints.contains { joint in
                walk.tracks.contains { $0.target == .jointRotation(rig.id, joint.id) && $0.keyframes.count > 1 }
            })
        }
        XCTAssertEqual(made.command.undoLabel, "Add Pia")
    }
}
