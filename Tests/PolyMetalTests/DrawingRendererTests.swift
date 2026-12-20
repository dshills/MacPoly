import Foundation
import PolyCore
import PolyMetal
import XCTest

final class DrawingRendererTests: XCTestCase {
    private func value(_ film: LinearFilm, _ x: Int, _ y: Int, _ channel: String = "Combined.A") throws -> Float {
        guard case .float(let samples) = film.channels["ViewLayer." + channel] else { throw DrawingError("Missing channel.") }
        return samples[y * film.width + x]
    }

    func testPressureOcclusionAndTrackedMatte() throws {
        var drawing = DrawingProject(width: 64, height: 48, rate: try .init(24))
        drawing.materials[0].width = 12
        let stroke = DrawingStroke(material: drawing.materials[0].id, space: .world, points: [
            .init([-1,0,-2],pressure: 0.1), .init([1,0,-2])
        ])
        drawing.layers[0].exposures = [.init(frame: 0, strokes: [stroke])]
        let camera = TrackingCamera(width: 64, height: 48, focal: 48)
        let project: DrawingProjection = { try camera.project($0, pose: .identity) }
        XCTAssertThrowsError(try DrawingRenderer.render(drawing, frame: 0))
        let plain = try DrawingRenderer.render(drawing, frame: 0, project: project)
        XCTAssertEqual(try value(plain,9,27), 0)
        XCTAssertEqual(try value(plain,52,27), 1)
        var depth = LinearFilm(width: 64,height: 48)
        depth.channels["ViewLayer.Depth.Z"] = .float((0..<3072).map { $0%64 >= 48 ? 1 : 3 })
        var mask = LinearFilm(width: 64,height: 48)
        mask.channels["ViewLayer.Combined.A"] = .float(Array(repeating: 0.35, count: 3072))
        drawing.layers[0].mask = .inside
        XCTAssertThrowsError(try DrawingRenderer.render(drawing, frame: 0, project: project))
        let clipped = try DrawingRenderer.render(drawing, frame: 0, matte: mask, depth: depth, project: project)
        XCTAssertEqual(try value(clipped,50,24), 0)
        XCTAssertEqual(try value(clipped,32,24,"Drawing.A"), 0.35, accuracy: 1e-6)
    }

    func testFillLayerIsolationOnionAndPreservedPasses() throws {
        var drawing = DrawingProject(width: 32, height: 32, rate: try .init(24))
        drawing.materials[0].fill = [1,0,0,1]
        let triangle = DrawingStroke(material: drawing.materials[0].id, points: [
            .init([2,2,0]),.init([30,2,0]),.init([16,27,0])
        ], closed: true)
        drawing.layers[0].opacity = 0.5
        drawing.layers[0].exposures = [.init(frame: 2, strokes: [triangle]), .init(frame: 8)]
        var plate = LinearFilm(width: 32, height: 32)
        plate.setRGBA("ViewLayer.Combined", Array(repeating: [0,0,1,1], count: 1024))
        plate.channels["ViewLayer.Object.ID"] = .uint(Array(repeating: 153, count: 1024))
        let result = try DrawingRenderer.render(drawing, frame: 7, plate: plate)
        XCTAssertEqual(try value(result,16,11,"Combined.R"),0.5)
        XCTAssertEqual(try value(result,16,11,"Combined.B"),0.5)
        XCTAssertEqual(try value(result,16,11,"Drawing.A"),0.5)
        XCTAssertEqual(result.channels["ViewLayer.Object.ID"], plate.channels["ViewLayer.Object.ID"])
        let blank = try DrawingRenderer.render(drawing, frame: 8)
        XCTAssertEqual(try value(blank,16,11),0)
        let onion = try DrawingRenderer.render(drawing, frame: 8, onion: true)
        XCTAssertGreaterThan(try value(onion,16,11),0)
        drawing.layers[0].effects.trim = 0.5
        XCTAssertEqual(try value(DrawingRenderer.render(drawing,frame: 3),16,11),0)
    }
}
