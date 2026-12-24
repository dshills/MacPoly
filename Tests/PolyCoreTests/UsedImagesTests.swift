@testable import PolyCore
import XCTest

final class UsedImagesTests: XCTestCase {
    /// A painted map may also be the background of a camera, and has to outlive its paint layers there.
    func testRemovingPaintKeepsAPictureThatACameraShows() throws {
        for shown in [false, true] {
            var f = try PaintFixture()
            let start = try f.start()
            var brush = PaintBrush()
            brush.sizing = .scene; brush.radius = 0.2; brush.hardness = 1; brush.pressureSizes = false
            brush.values = PaintValues(color: [1, 0, 0])
            let stroke = try PaintStroke(stack: start, layer: start.layers[0].id, surface: f.surface(start), slot: 0,
                                         compositor: PaintCompositor(images: f.doc.images), brush: brush, view: f.view)
            try stroke.move(to: PaintFixture.at(-0.5, 0))
            try f.commit(stroke.result())
            let map = try XCTUnwrap(f.doc.materials[f.material]?.baseColorTexture?.imageID)
            XCTAssertNotNil(f.doc.images[map])
            if shown {
                var data = CameraData()
                data.viewfinder.backdrops = [CameraBackdrop(name: "Board", source: .picture(map))]
                let camera = SceneObject(name: "Camera", collectionID: f.doc.rootCollectionID, kind: .camera(data))
                f.doc = try DocumentReducer.apply(command: .addObject(object: camera), to: f.doc, selection: .init()).get().snapshot
                XCTAssertTrue(f.doc.usedImageIDs.contains(map))
            }
            try f.apply(.remove(XCTUnwrap(f.stack), from: f.material, keepingMaps: false))
            XCTAssertEqual(f.doc.images[map] != nil, shown)
        }
    }
}
