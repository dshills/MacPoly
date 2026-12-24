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
                case .volume: box.distance(to: point, view) <= VolumeBox.outlineReach
                case .model: true
                case .joint, .force, .picture: false
                }
            }
        }
        let edge = try XCTUnwrap(box.edges.first { $0.sides == [.right, .front] })
        XCTAssertEqual(hit(try XCTUnwrap(view.point(edge.a + (edge.b - edge.a) * 0.8))), .volume)
        XCTAssertEqual(hit(try XCTUnwrap(view.point(.zero))), .model)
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
