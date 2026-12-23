import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CurveModifierRenderTests: XCTestCase {
    func testCopiesAppearAroundTheCurve() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        var doc = DocumentSnapshot.makeEmpty()
        let root = doc.rootCollectionID, cube = MeshHandle.cube(size: .one)
        let path = SceneObject(name: "Path", collectionID: root, viewportVisible: false, renderVisible: false, kind: .mesh(.init(meshID: MeshID())))
        let host = SceneObject(name: "Ring", collectionID: root, kind: .mesh(.init(meshID: cube.meshID)))
        let camera = SceneObject(name: "Camera", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: [0, 0, 6], target: .zero),
                                 kind: .camera(CameraData(projection: .orthographic(width: 8))))
        let ring = ModifierSpec(kind: .surface(.curveArray(.init(target: path.id, count: 4))))
        doc = try DocumentReducer.apply(command: .batch(commands: [
            .addObject(object: host, mesh: cube), .addGeometry(object: path, source: .curve(.circle(radius: 2.5))),
            .addObject(object: camera), .addModifier(objectID: host.id, modifier: ring)], label: "Set up"), to: doc, selection: .init()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: doc, cameraObjectID: camera.id, aspectRatio: 1)
        XCTAssertFalse(packet.hasBlockingErrors)
        let viewport = ViewportMetrics(boundsWidth: 128, boundsHeight: 128, drawableWidth: 128, drawableHeight: 128)
        let buffer = try OffscreenRenderer(device: device).renderObjectPickIDBuffer(packet: packet, viewport: viewport)
        // 16 pixels to a meter. A cube sits at each quarter turn and none stays at the middle.
        for (x, y, filled) in [(104, 64, true), (24, 64, true), (64, 104, true), (64, 24, true), (64, 64, false), (96, 96, false)] {
            let hit = PickService.visibleObjectSelection(at: SIMD2(Double(x), Double(y)), viewport: viewport, packet: packet, buffer: buffer)
            if case .hit = hit { XCTAssertTrue(filled, "\(x) \(y)") } else { XCTAssertFalse(filled, "\(x) \(y)") }
        }
    }
}
