import Foundation
import PolyCore
import PolyStorage
import XCTest

final class DrawingStorageTests: XCTestCase {
    func testEditableDrawingRoundTrip() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: folder) }
        var scene = DocumentSnapshot.makeDefault()
        var drawing = DrawingProject(width: 240, height: 168, rate: try .init(24000, 1001))
        drawing.layers[0].exposures = [.init(frame: 12, strokes: [
            .init(material: drawing.materials[0].id, space: .world,
                  points: [.init([1,2,-2],pressure: 0.125),.init([2,3,-2])])
        ])]
        scene.drawing = drawing
        _ = try PackageWriter().write(snapshot: scene, to: folder)
        let opened = try PackageReader().read(at: folder).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.drawing, drawing)
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
    }
}
