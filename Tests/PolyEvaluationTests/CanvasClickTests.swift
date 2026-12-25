import Foundation
import PolyCore
import PolyEvaluation
import simd
import XCTest

/// What a click on the canvas hits, without drawing anything. The checks "physics-canvas-check" and "volumes-check" of the interface
/// pictures click the real canvas, but no test bundle runs them.
final class CanvasClickTests: XCTestCase {
    func testAClickHitsWhatIsDrawnOverTheModelFirst() {
        /// What takes a click when all of these are under it.
        func hit(_ under: [CanvasClick], adding: Bool = false) -> CanvasClick? { CanvasClick.hit(adding: adding) { under.contains($0) } }
        XCTAssertEqual(hit([.model, .volume, .force, .joint, .picture]), .joint)
        XCTAssertEqual(hit([.model, .volume, .force]), .force)
        XCTAssertEqual(hit([.model, .volume, .picture]), .volume)
        XCTAssertEqual(hit([.model, .picture]), .picture)
        XCTAssertEqual(hit([.model]), .model)
        XCTAssertNil(hit([]))
        // With Shift, a click adds to the selection, and joints and pictures cannot be added.
        XCTAssertEqual(hit([.model, .joint, .picture], adding: true), .model)
        XCTAssertEqual(hit([.model, .volume, .joint], adding: true), .volume)
        XCTAssertEqual(hit([.model, .force, .joint], adding: true), .force)
        XCTAssertNil(hit([.joint, .picture], adding: true))
    }

    func testTheOutlineOfSmokeIsHitAndItsInsideIsNot() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let eye = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 0, 10]), kind: .camera(CameraData()))
        scene = try DocumentReducer.apply(command: .addObject(object: eye), to: scene, selection: SelectionState()).get().snapshot
        scene.renderSettings.activeCameraID = eye.id
        let camera = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0).activeCamera
        let view = VolumeView(viewProjection: camera.viewProjMatrix, size: [800, 600]), box = VolumeBox(world: matrix_identity_double4x4, size: [2, 2, 2])
        func hit(_ point: SIMD2<Double>) -> CanvasClick? {
            CanvasClick.hit(adding: false) {
                switch $0 {
                case .volume: box.click(at: point, view) { nil } != nil
                case .model: true
                case .joint, .force, .picture: false
                }
            }
        }
        let edge = try XCTUnwrap(box.edges.first { $0.sides == [.right, .front] })
        XCTAssertEqual(hit(try XCTUnwrap(view.point(edge.a + (edge.b - edge.a) * 0.8))), .volume)
        XCTAssertEqual(hit(try XCTUnwrap(view.point(.zero))), .model)
    }

    /// An outline is drawn over everything, but a click goes to what is nearer.
    func testAnObjectInFrontOfTheOutlineTakesTheClick() throws {
        for perspective in [true, false] {
            var scene = DocumentSnapshot.makeEmpty()
            // From the side and above, so that no edge covers another.
            let eye = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: CameraMath.cameraWorldTransform(eye: [4, 3, 9], target: .zero),
                                  kind: .camera(perspective ? CameraData() : CameraData(projection: .orthographic(width: 6))))
            scene = try DocumentReducer.apply(command: .addObject(object: eye), to: scene, selection: SelectionState()).get().snapshot
            scene.renderSettings.activeCameraID = eye.id
            let camera = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0).activeCamera
            let view = VolumeView(viewProjection: camera.viewProjMatrix, size: [800, 600]), box = VolumeBox(world: matrix_identity_double4x4, size: [2, 2, 2])
            func edge(_ sides: [GasSettings.Side], _ share: Double) throws -> SIMD3<Double> {
                let edge = try XCTUnwrap(box.edges.first { Set($0.sides) == Set(sides) })
                return edge.a + (edge.b - edge.a) * share
            }
            // An edge at the front, one at the back, and one that runs into the picture.
            for place in [try edge([.right, .front], 0.3), try edge([.top, .back], 0.7), try edge([.right, .top], 0.4)] {
                let point = try XCTUnwrap(view.point(place)), ray = try XCTUnwrap(view.ray(point)), deep = simd_dot(place - ray.origin, ray.direction)
                func click(_ wall: Double?) -> Double? { box.click(at: point, view) { wall.map { ray.origin + ray.direction * $0 } } }
                XCTAssertNotNil(click(nil), "Nothing is there but the outline.")
                XCTAssertNotNil(click(deep + 0.05), "A wall behind it.")
                XCTAssertNil(click(deep - 0.05), "A wall in front of it.")
                XCTAssertNil(click(deep), "In doubt the wall.")
            }
            var asked = false
            XCTAssertNil(box.click(at: try XCTUnwrap(view.point([0.2, 0.3, 0])), view) { asked = true; return nil })
            XCTAssertFalse(asked, "Far from the outline nobody looks for objects.")
        }
    }

    /// Seen flat and straight on, the front edges cover the back ones. A wall inside the box is in front of the back edge, but behind the front one.
    func testTheNearestOfTwoEdgesCounts() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let eye = SceneObject(name: "Camera", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 0, 10]), kind: .camera(CameraData(projection: .orthographic(width: 6))))
        scene = try DocumentReducer.apply(command: .addObject(object: eye), to: scene, selection: SelectionState()).get().snapshot
        scene.renderSettings.activeCameraID = eye.id
        let camera = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0).activeCamera
        let view = VolumeView(viewProjection: camera.viewProjMatrix, size: [800, 600]), box = VolumeBox(world: matrix_identity_double4x4, size: [2, 2, 2])
        let point = try XCTUnwrap(view.point([1, 0.3, -1]))
        XCTAssertNotNil(box.click(at: point, view) { [1, 0.3, 0] }, "The front edge is nearer than the wall.")
        XCTAssertNil(box.click(at: point, view) { [1, 0.3, 1.1] }, "The wall is nearer than both.")
    }

    /// The Select tool once had a click of its own that knew only the model, so joints and smoke could not be selected with it.
    func testEveryToolClicksThroughTheSameFunction() throws {
        let file = URL(filePath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appending(path: "Sources/MacPoly/ViewportNSView.swift")
        let text = try String(contentsOf: file, encoding: .utf8)
        func count(_ part: String) -> Int { text.components(separatedBy: part).count - 1 }
        XCTAssertEqual(count("performClickPick("), 2, "Its definition and the one use in click(at:toggle:token:). Call click instead.")
        XCTAssertEqual(count("physicsCanvas.pick("), 1, "Only click(at:toggle:token:) looks for joints.")
        XCTAssertEqual(count("effectsCanvas.pick("), 1, "Only click(at:toggle:token:) looks for forces.")
        XCTAssertEqual(count(".pickVolume("), 1, "Only click(at:toggle:token:) looks for smoke, fire and fog.")
        XCTAssertEqual(count("!click(at: "), 2, "A press with the gizmo tools, and the end of a press with the Select tool.")
    }
}
