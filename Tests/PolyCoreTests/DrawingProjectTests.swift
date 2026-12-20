import Foundation
import PolyCore
import XCTest

final class DrawingProjectTests: XCTestCase {
    func testExposuresInterpolationBlankHoldAndValidation() throws {
        var project = DrawingProject(width: 192, height: 108, rate: try RationalRate(24000,1001))
        let pen = project.materials[0].id
        let stroke = DrawingStroke(material: pen, points: [.init([10,10,0], pressure: 0.25),.init([12,12,0])])
        var layer = DrawingLayer(exposures: [.init(frame: 1, strokes: [stroke])])
        let next = try layer.expose(at: 9)
        layer.exposures[next].strokes[0].points[0] = .init([18,14,0],pressure: 0.75)
        XCTAssertEqual(layer.strokes(at: 0), [])
        XCTAssertEqual(layer.strokes(at: 8), [stroke])
        layer.exposures[0].interpolation = .linear
        XCTAssertEqual(layer.strokes(at: 5)[0].points[0], .init([14,12,0], pressure: 0.5))
        layer.exposures[0].interpolation = .ease
        XCTAssertLessThan(layer.strokes(at: 3)[0].points[0].position.x, 12)
        try layer.expose(at: 14, blank: true)
        XCTAssertTrue(layer.strokes(at: 14).isEmpty)
        layer.locked = true
        XCTAssertThrowsError(try layer.expose(at: 4))
        project.layers = [layer]
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".mpdraw")
        defer { try? FileManager.default.removeItem(at: url) }
        try project.encoded().write(to: url)
        XCTAssertEqual(try DrawingProject.load(url), project)
        project.layers[0].exposures[0].strokes[0].points[0].pressure = .nan
        XCTAssertThrowsError(try project.encoded())
        project.layers = [layer,layer]
        XCTAssertThrowsError(try project.validate())
    }

    func testDocumentDrawingUndoHashAndInvalidation() throws {
        let doc = DocumentSnapshot.makeDefault()
        let history = TransactionHistory(initialSnapshot: doc)
        let project = DrawingProject(width: 100, height: 50, rate: try RationalRate(24))
        XCTAssertTrue(history.commit(command: .setDrawing(project)).isCommitted)
        XCTAssertTrue(history.lastChanges?.domains.contains(.time) == true)
        XCTAssertTrue(history.lastChanges?.domains.contains(.settings) == true)
        XCTAssertNotEqual(history.committedSnapshot.semanticHash(), doc.semanticHash())
        _ = try history.undo().get()
        XCTAssertNil(history.committedSnapshot.drawing)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot.drawing, project)
        var invalid = project
        invalid.layers[0].exposures = [.init(frame: 0, strokes: [.init(material: UUID(), points: [])])]
        XCTAssertFalse(history.commit(command: .setDrawing(invalid)).isCommitted)
        XCTAssertEqual(history.committedSnapshot.drawing, project)
    }
}
