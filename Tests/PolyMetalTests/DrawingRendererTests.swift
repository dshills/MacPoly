import Foundation
import PolyCore
import PolyMetal
import XCTest

final class DrawingRendererTests: XCTestCase {
    private func value(_ film: LinearFilm, _ x: Int, _ y: Int, _ channel: String = "Combined.A") throws -> Float {
        guard case .float(let samples) = film.channels["ViewLayer." + channel] else { throw DrawingError("Missing channel.") }
        return samples[y * film.width + x]
    }

    private func ink(_ points: [DrawingPoint], depth: LinearFilm? = nil) throws -> [Float] {
        var drawing = DrawingProject(width: 67, height: 49, rate: try .init(24))
        drawing.materials[0].width = 8.5
        drawing.materials[0].color = [1, 0, 0, 0.375]
        drawing.layers[0].exposures = [.init(frame: 0, strokes: [
            .init(material: drawing.materials[0].id, points: points)
        ])]
        let film = try DrawingRenderer.render(drawing, frame: 0, depth: depth)
        guard case .float(let alpha) = film.channels["ViewLayer.Drawing.A"] else {
            throw DrawingError("Missing ink pass.")
        }
        return alpha
    }

    func testStationaryAndShortPressureRampsContainTheWholeWiderDab() throws {
        let a = DrawingPoint([33.25, 25.125, 0], pressure: 0.12)
        for dx in [0.0, 0.125, 3.5] {
            let b = DrawingPoint([a.position.x + dx, 25.125, 0], pressure: 0.95)
            let dab = try ink([b])
            XCTAssertEqual(dab.max(), 0.375)
            for points in [[a,b], [b,a], [a,b,b], [b,b,a], [a,b,a]] {
                let actual = try ink(points)
                XCTAssertEqual(zip(actual, dab).filter { $0 != $1 }.count, 0, "dx = \(dx), \(points)")
            }
        }
    }

    func testPressureRampIsIndependentOfSubdivisionAndDoesNotDarkenJoins() throws {
        for pressure in [0.25, 1.0] {
            let a = DrawingPoint([18, 17, 0], pressure: 0.25)
            let b = DrawingPoint([30, 26, 0], pressure: pressure)
            let mid = DrawingPoint((a.position + b.position) / 2, pressure: (a.pressure + pressure) / 2)
            let alpha = try ink([a,b])
            XCTAssertEqual(alpha.max(), 0.375)
            for points in [[b,a], [a,a,b,b], [a,mid,mid,b], [a,b,a]] {
                let actual = try ink(points)
                XCTAssertLessThan(zip(alpha, actual).map { abs($0 - $1) }.max()!, 1e-6)
            }
        }
    }

    func testTangentPixelGetsHalfInkOnATaper() throws {
        // Radii 1 and 4 over 5 pixels. At the midpoint the pixel center
        // (19.5, 19.5) is exactly 2.5 pixels away, on the common tangent.
        let a = DrawingPoint([18.5, 17.5, 0], pressure: 1 / 4.25)
        let b = DrawingPoint([23.5, 17.5, 0], pressure: 4 / 4.25)
        for points in [[a,b], [b,a]] {
            let alpha = try ink(points)
            XCTAssertEqual(alpha[19 * 67 + 19], 0.375 / 2, accuracy: 1e-6)
        }
    }

    func testOccludedWideDabDoesNotHideVisiblePressureRamp() throws {
        var depth = LinearFilm(width: 67, height: 49)
        depth.channels["ViewLayer.Depth.Z"] = .float(Array(repeating: 2, count: 67 * 49))
        let a = DrawingPoint([33.25, 25.125, 1], pressure: 0.25)
        let b = DrawingPoint([33.25, 25.125, 3], pressure: 0.75)
        let cut = DrawingPoint([33.25, 25.125, 2.00001], pressure: 0.5000025)
        let expected = try ink([cut])
        for points in [[a,b], [b,a]] {
            let actual = try ink(points, depth: depth)
            XCTAssertLessThan(zip(expected, actual).map { abs($0 - $1) }.max()!, 1e-6)
        }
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

    private func notch(shift: Double = 0, reversed: Bool = false, alpha: Float = 1,
                       depth: LinearFilm? = nil) throws -> LinearFilm {
        var drawing = DrawingProject(width: 49, height: 35, rate: try .init(24))
        drawing.materials[0].width = 0
        drawing.materials[0].fill = [1, 0, 0, alpha]
        // Two arms occupy 3/8 of the same pixel each, at different depths.
        let vertices: [SIMD3<Double>] = [
            [6.25, 6, 1], [24.375, 6, 1], [24.375, 25, 1], [24.625, 25, 3],
            [24.625, 6, 3], [41.75, 6, 3], [41.75, 30, 3], [6.25, 30, 1]
        ]
        var points = vertices.map { DrawingPoint($0 + SIMD3(shift, 0, 0)) }
        if reversed { points.reverse() }
        let stroke = DrawingStroke(material: drawing.materials[0].id, points: points, closed: true)
        drawing.layers[0].exposures = [.init(frame: 0, strokes: [stroke])]
        return try DrawingRenderer.render(drawing, frame: 0, depth: depth)
    }

    func testDisjointFillSpansPreserveAreaAcrossPixelBoundaries() throws {
        for reversed in [false, true] {
            for shift in [0.0, 0.5] {
                let film = try notch(shift: shift, reversed: reversed)
                guard case .float(let alpha) = film.channels["ViewLayer.Drawing.A"] else {
                    return XCTFail("Missing fill pass.")
                }
                XCTAssertEqual(alpha[(6 * 49)..<(25 * 49)].reduce(0, +), 669.75)
                XCTAssertEqual(try value(film, 24, 10), shift == 0 ? 0.75 : 0.875)
                XCTAssertEqual(try value(film, 24, 25), 1)
            }
        }
        let clipped = try notch(shift: -24)
        XCTAssertEqual(try value(clipped, 0, 10), 0.75)
    }

    func testDisjointFillTestsDepthPerSpanAndAppliesOpacityOnce() throws {
        let both = try notch(alpha: 0.5)
        XCTAssertEqual(try value(both, 24, 10, "Drawing.R"), 0.375)
        XCTAssertEqual(try value(both, 24, 10), 0.375)
        var depth = LinearFilm(width: 49, height: 35)
        depth.channels["ViewLayer.Depth.Z"] = .float(Array(repeating: 2, count: 49 * 35))
        let front = try notch(alpha: 0.5, depth: depth)
        XCTAssertEqual(try value(front, 24, 10), 0.1875)
        XCTAssertEqual(try value(front, 25, 10), 0)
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
