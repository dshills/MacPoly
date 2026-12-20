import CoreGraphics
import Foundation
import PolyCore
import PolyExchange
import XCTest

final class DrawingVectorTests: XCTestCase {
    private func artwork(_ body: String) throws -> DrawingProject {
        try DrawingVectors.decodeSVG(Data(("<svg viewBox=\"0 0 100 80\">"+body+"</svg>").utf8))
    }

    func testLayersColoursPlacementAndEditableSave() throws {
        let original = try artwork("""
        <g id="Panel" transform="translate(2,4) scale(2)" opacity=".6">
          <path fill="#305" style="stroke:#00FFCC;stroke-width:2" d="m 5 10h 20v10H5z"/>
        </g>
        <g id="Needle"><polyline points="2,8 10,9 18,4" stroke="red" fill="none"/></g>
        """)
        XCTAssertEqual(original.layers.map(\.name), ["Panel","Needle"])
        XCTAssertEqual(original.layers[0].opacity, 0.6)
        XCTAssertEqual(original.materials[0].color.z, ColorService.sRGBToLinear(0.8),accuracy:1e-6)
        XCTAssertEqual(original.materials[0].fill?.x, ColorService.sRGBToLinear(0.2))
        XCTAssertEqual(original.materials[0].width,4)
        let base = DrawingProject(width:300,height:160,rate:try RationalRate(30))
        var edited = try DrawingVectors.adding(original,to:base,at:19)
        XCTAssertEqual(base.layers.count,1)
        XCTAssertEqual(edited.layers.count,3)
        XCTAssertTrue(edited.layers[1].strokes(at:18).isEmpty)
        XCTAssertEqual(edited.layers[1].strokes(at:19)[0].points[0].position, [74,48,0])
        XCTAssertEqual(edited.materials[1].width,8)
        edited.layers[1].name = "Panel & \"line\" <v2>"
        edited.layers[1].exposures[0].strokes[0].points[1].position.x = 179
        let restored = try JSONDecoder().decode(DrawingProject.self,from:edited.encoded())
        let exported = try DrawingVectors.svg(restored,frame:19)
        let result = try DrawingVectors.decodeSVG(exported)
        XCTAssertEqual(result.layers[0].name,edited.layers[1].name)
        XCTAssertEqual(result.layers[0].strokes(at:0)[0].points[1].position.x,179)
        XCTAssertTrue(result.layers[0].strokes(at:0)[0].closed)
        XCTAssertFalse(result.layers[1].strokes(at:0)[0].closed)
        XCTAssertEqual(result.materials[0].width,8)
    }

    func testCurveFlatteningViewBoxAndBlenderWrappers() throws {
        let data = Data("""
        <?xml version="1.0" encoding="UTF-8"?>
        <!-- Generator: Blender, SVG Export for Grease Pencil - v2.1 -->
        <!DOCTYPE svg PUBLIC "-//W3C//DTD SVG 1.1//EN" "http://www.w3.org/Graphics/SVG/1.1/DTD/svg11.dtd">
        <svg xmlns="http://www.w3.org/2000/svg" width="100px" height="100px" viewBox="-10 0 100 80">
          <g id="blender_frame.1"><g id="blender_object.asset.1.uuid_0x0"><g id="layer.Edge.uuid_0x1">
            <path d="M-1e1,5 C -10,25 30,25 30,5 q 5-4 10,0" stroke="#000" fill="none"/>
          </g></g></g>
        </svg>
        """.utf8)
        let p = try DrawingVectors.decodeSVG(data)
        XCTAssertEqual(p.layers.map(\.name),["Edge"])
        let stroke = p.layers[0].strokes(at:0)[0]
        XCTAssertGreaterThan(stroke.points.count,8)
        XCTAssertEqual(stroke.points[0].position,[0,15,0])
        XCTAssertTrue(stroke.points.contains { $0.position == [20,30,0] })
        XCTAssertEqual(stroke.points.last?.position,[50,15,0])
    }

    func testEvaluatedFramePressureAndPDFPages() throws {
        var p = try artwork(#"<line x1="0" y1="0" x2="40" y2="40" stroke="blue" stroke-width="8"/>"#)
        p.end = 2
        var key = p.layers[0].exposures[0]
        p.layers[0].exposures[0].interpolation = .linear
        key.frame = 2
        key.strokes[0].points[1].position = [80,40,0]
        p.layers[0].exposures.append(key)
        p.layers[0].effects.trim = 0.5
        p.layers[0].effects.offset = [3,2]
        let imported = try DrawingVectors.decodeSVG(DrawingVectors.svg(p,frame:1))
        let stroke = imported.layers[0].strokes(at:0)[0]
        XCTAssertEqual(stroke.points.last?.position,[33,22,0])
        p.layers[0].exposures[0].strokes[0].points[0].pressure = 0.25
        p.materials[0].color.w = 0.8
        let pressure = try DrawingVectors.decodeSVG(DrawingVectors.svg(p,frame:0))
        XCTAssertGreaterThan(pressure.materials.count,1)
        XCTAssertEqual(pressure.layers[0].opacity,0.8)
        XCTAssertLessThan(pressure.materials.first!.width,pressure.materials.last!.width)
        let pdf = try DrawingVectors.pdf(p,frames:[0,1,2])
        let doc = try XCTUnwrap(CGPDFDocument(try XCTUnwrap(CGDataProvider(data:pdf as CFData))))
        XCTAssertEqual(doc.numberOfPages,3)
        XCTAssertEqual(doc.page(at:1)?.getBoxRect(.mediaBox), CGRect(x:0,y:0,width:75,height:60))
        XCTAssertThrowsError(try DrawingVectors.pdf(p,frames:[3]))
        XCTAssertThrowsError(try DrawingVectors.pdf(p,frames:Array(repeating:1,count:241)))
    }

    func testWorldProjectionMasksAndNoOverwrite() throws {
        var p = try artwork(#"<rect x="1" y="2" width="4" height="6"/>"#)
        p.layers[0].exposures[0].strokes[0].space = .world
        XCTAssertThrowsError(try DrawingVectors.svg(p,frame:0))
        let svg = try DrawingVectors.svg(p,frame:0) { _, v in v + [10,20,1] }
        XCTAssertEqual(try DrawingVectors.decodeSVG(svg).layers[0].strokes(at:0)[0].points[0].position,[11,22,0])
        p.layers[0].mask = .inside
        XCTAssertThrowsError(try DrawingVectors.pdf(p,frames:[0]))
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".svg")
        defer { try? FileManager.default.removeItem(at:file) }
        try DrawingVectors.publish(svg,to:file)
        XCTAssertThrowsError(try DrawingVectors.publish(Data("overwrite".utf8),to:file))
        XCTAssertEqual(try DrawingVectors.readSVG(file).layers.count,1)
        XCTAssertEqual(try Data(contentsOf:file),svg)
    }

    func testOpenFillsAndPressureLimits() throws {
        var p = try artwork("""
        <g id="App" transform="matrix(0 1 -1 0 80 0)" stroke="red" fill="blue">
          <polyline points="1,2 5,6 8,1" />
          <ellipse rx="2" ry="3" cx="10" cy="10" />
        </g>
        """)
        let items = p.layers[0].strokes(at:0)
        XCTAssertEqual(items.map(\.closed),[true,false,true])
        XCTAssertEqual(items[0].points[0].position,[78,1,0])
        XCTAssertEqual(items[0].points,items[1].points)
        XCTAssertEqual(p.materials[0].width,0)
        XCTAssertNil(p.materials[1].fill)
        p.materials[1].width = 4096
        p.layers[0].effects.thickness = 32
        p.layers[0].exposures[0].strokes[1].points[0].pressure = 0
        XCTAssertThrowsError(try DrawingVectors.svg(p,frame:0))
        XCTAssertThrowsError(try artwork("<g style=\"" + String(repeating:" ",count:5000) + "\"/>"))
    }

    func testRejectUnsafeOrAmbiguousInput() throws {
        let items = [
            "<script>run()</script>", "<use href=\"file:///etc/passwd\"/>",
            "<g onload=\"bad()\"/>", "<g fill=\"url(http://localhost)\"/>",
            "<g transform=\"scale(1,2)\"/>", "<g transform=\")(\"/>",
            "<g transform=\"scale(1e999)\"/>", "<g style=\"filter:url(#x)\"/>",
            "<image/>", "<rect width=\"1\" height=\"2\" rx=\"1\"/>",
            "<path d=\"M 0 0 Z\"/>", "<path d=\"M10 0 Q 30,2\"/>",
            "<path d=\"M 0 0 L 10 NaN\"/>", "<path d=\"M0 0 L1 2 L3 2 Z1\"/>",
            "<path d=\"M1,1 L1,4 L2,4 Z M6 6\"/>", "<path d=\"M1 2 A2 2 0 1 0 3 3\"/>",
            "<polyline points=\"0,0 1\"/>", "<svg/>", "<g>",
            String(repeating:"<g>",count:65)+String(repeating:"</g>",count:65)
        ]
        for xml in items {
            XCTAssertThrowsError(try artwork("<circle r=\"1\"/>"+xml),xml)
        }
        let dtd = #"<!DOCTYPE svg [<!ENTITY x SYSTEM "file:///etc/hosts">]><svg width="10" height="10"><g id="&x;"><circle r="1"/></g></svg>"#
        XCTAssertThrowsError(try DrawingVectors.decodeSVG(Data(dtd.utf8)))
        XCTAssertThrowsError(try DrawingVectors.decodeSVG(Data(repeating:65,count:(8<<20)+1)))
        XCTAssertThrowsError(try DrawingVectors.decodeSVG(Data([255,254,0])))
    }
}
