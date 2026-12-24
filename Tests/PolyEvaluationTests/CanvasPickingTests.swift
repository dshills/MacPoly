import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class CanvasPickingTests: XCTestCase {
    /// Looks down -Z. One unit is 50 points and the middle of the view is the origin.
    private let view = simd_double4x4(diagonal: [0.1, 0.1, -0.01, 1])
    private let size = SIMD2<Double>(1000, 1000)

    private func bone(_ name: String, _ head: SIMD3<Double>, _ tail: SIMD3<Double>) -> EvaluatedBoneSegment {
        .init(jointID: JointID(), name: name, headWorld: head, tailWorld: tail, isEndEffector: false)
    }

    func testClickTakesTheNearestBoneAndTheOneInFront() {
        let upper = bone("Upper", [0, 0, 0], [0, 2, 0]), lower = bone("Lower", [0, 2, 0], [0, 4, 0]), front = bone("Front", [3, 0, 5], [3, 2, 5]), back = bone("Back", [3, 0, -5], [3, 2, -5])
        let picker = BonePicker(bones: [upper, lower, back, front], viewProjection: view, viewport: size)
        XCTAssertEqual(picker.bone(at: [505, 450]), upper.jointID)
        XCTAssertEqual(picker.bone(at: [505, 350]), lower.jointID)
        // Just past the shared joint, each side gives its own bone.
        XCTAssertEqual(picker.bone(at: [500, 404]), upper.jointID)
        XCTAssertEqual(picker.bone(at: [500, 396]), lower.jointID)
        XCTAssertEqual(picker.bone(at: [650, 450]), front.jointID)
        XCTAssertNil(picker.bone(at: [560, 450]))
    }

    func testBoxTakesBonesByTheirMiddle() {
        let a = bone("A", [0, 0, 0], [0, 2, 0]), b = bone("B", [0, 2, 0], [0, 4, 0])
        let picker = BonePicker(bones: [a, b], viewProjection: view, viewport: size)
        XCTAssertEqual(picker.bones(in: ScreenRegion(rect: CGRect(x: 480, y: 420, width: 40, height: 60))), [a.jointID])
        XCTAssertEqual(picker.bones(in: ScreenRegion(rect: CGRect(x: 0, y: 0, width: 1000, height: 1000))), [a.jointID, b.jointID])
        XCTAssertTrue(picker.bones(in: ScreenRegion(rect: CGRect(x: 0, y: 0, width: 100, height: 100))).isEmpty)
    }

    /// Only the canvas leaves hidden faces out. Pictures and renders use the scene as it is.
    func testHiddenFacesAreStillInARender() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        let id = try XCTUnwrap(scene.objects[object]?.kind.meshData?.meshID), face = try XCTUnwrap(scene.meshes[id]?.faces.first?.id)
        var selection = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: [object], activeObjectID: object)
        var parts = MeshComponentSelection()
        parts.faces = [face]
        selection.setComponents(parts, for: object)
        let hidden = try DocumentReducer.apply(command: scene.visibilityCommand(.hide, selection: selection), to: scene, selection: selection).get().snapshot
        XCTAssertEqual(hidden.meshes[id]?.hiddenFaceCount, 1)
        func triangles(_ scene: DocumentSnapshot) -> Int { SceneEvaluator().evaluate(snapshot: scene).meshes.values.reduce(0) { $0 + $1.triangleCount } }
        XCTAssertGreaterThan(triangles(scene), 0)
        XCTAssertEqual(triangles(hidden), triangles(scene))
    }

    func testMarkerLandsInTheMiddleOfTheFirstPart() throws {
        let place = Transform(translation: [2, 0, 1]).matrix
        let probe = try BodyProbe(mesh: .uvSphere(radius: 0.5, segments: 32, rings: 16), world: place)
        let middle = try XCTUnwrap(probe.middle(origin: [2.1, 0.1, 9], direction: [0, 0, -1]))
        XCTAssertLessThan(simd_distance(middle, [2.1, 0.1, 1]), 0.01)
        XCTAssertNil(probe.middle(origin: [0, 0, 9], direction: [0, 0, -1]))
    }
}
