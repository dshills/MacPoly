import Foundation
import PolyCore
import PolyExchange
import PolyStorage
import XCTest
import simd

final class SVGCurveTests: XCTestCase {
    private func scene(_ markup: String, size: String = "width=\"200mm\" height=\"100mm\" viewBox=\"0 0 200 100\"") throws -> DocumentSnapshot {
        let text = "<svg xmlns=\"http://www.w3.org/2000/svg\" \(size)>\(markup)</svg>"
        return try SVGCurveImport.decode(Data(text.utf8)).snapshot
    }

    private func curve(_ scene: DocumentSnapshot, _ index: Int) throws -> CurveSource {
        try XCTUnwrap(scene.curveSource(for:scene.objectOrder[index]))
    }

    private func point(_ p: SIMD3<Double>?, _ x: Double, _ y: Double,
                       file: StaticString = #filePath, line: UInt = #line) throws {
        let p = try XCTUnwrap(p,file:file,line:line)
        XCTAssertEqual(p.x,x/1000,accuracy:1e-12,file:file,line:line)
        XCTAssertEqual(p.y,y/1000,accuracy:1e-12,file:file,line:line)
        XCTAssertEqual(p.z,0,file:file,line:line)
    }

    func testCubicHandlesRelativeSmoothAndMultipartClose() throws {
        let doc = try scene("""
            <g stroke="#fedcba" stroke-opacity=".5" fill="none" transform="translate(10,5) scale(2)">
              <path id="Rail" stroke-width="1.5" d="M 1 2 c 5 0 10 3 15 4 s 8 3 20 3 M 4 13 h 3 v 6 h-3 z"/>
            </g>
            """)
        XCTAssertEqual(doc.objectOrder.count,2)
        let a = try curve(doc,0), b = try curve(doc,1)
        XCTAssertEqual(a.basis,.bezier)
        XCTAssertEqual(a.points.count,3)
        XCTAssertFalse(a.cyclic)
        try point(a.points[0].position,12,91)
        try point(a.points[0].outgoing,22,91)
        try point(a.points[1].incoming,32,85)
        try point(a.points[1].outgoing,52,81)
        try point(a.points[2].incoming,58,77)
        try point(a.points[2].position,82,77)
        XCTAssertEqual(a.bevelRadius,0.0015,accuracy:1e-12)
        XCTAssertEqual(b.points.count,4)
        XCTAssertTrue(b.cyclic)
        XCTAssertFalse(b.fill)
        XCTAssertEqual(doc.materials.count,1)
        let material = try XCTUnwrap(doc.materials.values.first)
        XCTAssertEqual(material.alphaMode,.blend)
        XCTAssertEqual(material.baseColorFactor.w,0.5)
        XCTAssertEqual(material.baseColorFactor.x,Double(ColorService.sRGBToLinear(254/255)),accuracy:1e-6)
    }

    func testExactQuadraticElevationAndReflectedControl() throws {
        let doc = try scene(#"<path stroke="blue" fill="none" d="M 0 30 Q 15 0 30 30 t30 0"/>"#)
        let curve = try curve(doc,0)
        XCTAssertEqual(curve.points.count,3)
        try point(curve.points[0].outgoing,10,90)
        try point(curve.points[1].incoming,20,90)
        try point(curve.points[1].outgoing,40,50)
        try point(curve.points[2].incoming,50,50)
        try point(curve.pointAndTangent(at:0.25).point,15,85)
        try point(curve.pointAndTangent(at:0.75).point,45,55)
    }

    func testFilledCurvesEditableAfterPackageReopen() throws {
        let doc = try scene("""
          <path id="Plate" fill="#527899" d="M10 30 C10 10 40 10 40 30 L40 50 L10 50 C5 45 5 35 10 30 Z M60 10h20v20h-20z"/>
        """)
        XCTAssertEqual(doc.objectOrder.count,2)
        let first = doc.objectOrder[0]
        var editable = try curve(doc,0)
        XCTAssertEqual(editable.points.count,4)
        XCTAssertTrue(editable.fill)
        XCTAssertTrue(editable.cyclic)
        try point(editable.points[0].incoming,5,65)
        try point(editable.points[0].outgoing,10,90)
        let prior = try editable.pointAndTangent(at:0.125).point
        editable.points[0].outgoing = [0.013,0.092,0]
        let outcome = try DocumentReducer.apply(command:.reviseGeometry(objectID:first,source:.curve(editable)),
                                                  to:doc,selection:doc.defaultInitialSelection).get()
        let package = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".macpoly")
        defer { try? FileManager.default.removeItem(at:package) }
        try PackageWriter().publishImport(outcome.snapshot,to:package)
        let reopened = try PackageReader().read(at:package)
        XCTAssertFalse(reopened.requiresRepair)
        let saved = try XCTUnwrap(reopened.snapshot.curveSource(for:first))
        XCTAssertEqual(editable,saved)
        XCTAssertNotEqual(try saved.pointAndTangent(at:0.125).point,prior)
        XCTAssertEqual(outcome.inversePatch.previousSnapshot.curveSource(for:first),doc.curveSource(for:first))
    }

    func testUnitsNonuniformFillAndImplicitClosure() throws {
        let doc = try scene("""
          <g transform="matrix(2 0 0 1 10 0)"><rect x="10" y="10" width="20" height="20" fill="red"/></g>
          <circle cx="80" cy="60" r="12" fill="blue"/>
          <path fill="red" d="M 20 70 L 30 80 L 20 80"/>
          """)
        XCTAssertEqual(doc.objectOrder.count,4)
        try point(curve(doc,0).points[2].position,70,70)
        XCTAssertEqual(try curve(doc,1).points.count,4)
        XCTAssertNotNil(try curve(doc,1).points[0].incoming)
        XCTAssertTrue(try curve(doc,2).fill)
        XCTAssertFalse(try curve(doc,3).cyclic)
        XCTAssertEqual(doc.objects[doc.objectOrder[3]]?.renderVisible,false)
        let px = try scene("<rect width=\"90\" height=\"45\"/>",size:"width=\"90\" height=\"90\"")
        try point(curve(px,0).points[2].position,25.4,12.7)
    }

    func testRotatedTwoPaintContourAndBalancedCorner() throws {
        let doc = try scene("""
            <path transform="translate(60 10) rotate(90)" fill="red" stroke="blue" stroke-width="2"
                  d="M0 0 H 20 V 20 H 0 Z"/>
            <polyline stroke="#666" fill="none" points="20,70 30,80 20,80"/>
            """)
        XCTAssertEqual(doc.objectOrder.count,3)
        let face = try curve(doc,0), outline = try curve(doc,1), open = try curve(doc,2)
        XCTAssertTrue(face.fill)
        XCTAssertTrue(outline.cyclic)
        XCTAssertFalse(outline.fill)
        XCTAssertEqual(face.points.map(\.position),outline.points.map(\.position))
        try point(face.points[2].position,40,70)
        XCTAssertEqual(outline.bevelRadius,0.001,accuracy:1e-12)
        XCTAssertEqual(doc.materials.count,3)
        let a = try XCTUnwrap(open.points[1].incoming)
        let b = try XCTUnwrap(open.points[1].outgoing)
        let corner = open.points[1].position
        XCTAssertEqual(simd_distance(a,corner),simd_distance(b,corner),accuracy:1e-12)
        XCTAssertTrue(try open.generateMesh().validate().isValid)
    }

    func testRejectUnsupportedPaintTopologyAndHostileXML() {
        for markup in [
            "<path d=\"M0 0 L80 0 L80 80 L0 80 Z M20 20h20v20h-20Z\"/>",
            "<path d=\"M0 0 A 3 4 5 1 1 2 2\"/>",
            "<path d=\"M10 0 C 2 0 3 1 Z\"/>",
            "<path stroke=\"red\" transform=\"scale(2,1)\" d=\"M0 0L1 2\"/>",
            "<use href=\"file:///tmp/source.svg\"/>",
            "<path fill=\"url(http://localhost)\" d=\"M0 0L1 2L2 0Z\"/>",
            "<g transform=\"matrix(1 1 1 1 0 0)\"/>",
            "<path d=\"M 0 0 L 1 1 Z 1\"/>",
            "<path d=\"M1 2 " + String(repeating:"L3 4 ",count:4100) + "\"/>"
        ] {
            XCTAssertThrowsError(try scene(markup))
        }
        XCTAssertThrowsError(try SVGCurveImport.decode(Data("<!DOCTYPE svg SYSTEM \"unknown\"><svg/>".utf8)))
    }
}
