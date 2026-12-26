import CoreGraphics
import PolyCore
@testable import PolyExchange
import XCTest

final class FigureReferenceTests: XCTestCase {
    private let points: [FigureReference.Mark: SIMD3<Double>] = [
        .nose: [0.5, 0.13, 0.9], .neck: [0.5, 0.19, 0.9], .hips: [0.51, 0.42, 0.9],
        .leftEye: [0.53, 0.11, 0.9], .rightEye: [0.47, 0.11, 0.9],
        .leftShoulder: [0.6, 0.19, 0.9], .rightShoulder: [0.4, 0.19, 0.9],
        .leftHip: [0.58, 0.42, 0.9], .rightHip: [0.42, 0.42, 0.9],
        .leftKnee: [0.63, 0.63, 0.9], .rightKnee: [0.37, 0.63, 0.9],
        .leftAnkle: [0.67, 0.84, 0.9], .rightAnkle: [0.33, 0.84, 0.9]
    ]

    func testMeasurementsUseThePicturesAspectAndFeet() throws {
        let fit = try FigureReference(points: points, aspect: 2.0/3)
        XCTAssertEqual(fit.marks.count, 13)
        XCTAssertEqual(fit.sole, 0.9366, accuracy: 1e-9)
        XCTAssertEqual(fit.span, 0.8866, accuracy: 1e-9)
        XCTAssertEqual(fit.head, 0.12/0.8866, accuracy: 1e-9)
        XCTAssertEqual(fit.legs, 0.5166/0.8866, accuracy: 1e-9)
        XCTAssertEqual(fit.width, 0.2*2/3/0.8866/0.206, accuracy: 1e-9)
        XCTAssertNil(CharacterBody(.realistic, head: fit.head, legs: fit.legs, width: fit.width).problem)
    }

    func testRejectsUnreliablePoses() {
        for key in FigureReference.Mark.allCases {
            var edited = points
            edited[key] = nil
            XCTAssertThrowsError(try FigureReference(points: edited, aspect: 1))
            edited[key] = [0.5, 0.44, 0.3]
            XCTAssertThrowsError(try FigureReference(points: edited, aspect: 1))
        }
        for bad in [Double.nan, -0.1, 1.1, Double.infinity] {
            var edited = points
            edited[.nose]?.x = bad
            XCTAssertThrowsError(try FigureReference(points: edited, aspect: 1))
        }
        XCTAssertThrowsError(try FigureReference(points: points, aspect: .nan))
        XCTAssertThrowsError(try FigureReference(points: points, aspect: 0.2))
        var edited = points
        edited[.hips]?.y = 0.67
        XCTAssertThrowsError(try FigureReference(points: edited, aspect: 1))
        XCTAssertThrowsError(try FigureReference(points: points.mapValues { $0 * [1, 0.45, 1] }, aspect: 1))
    }

    func testVeryLongLegsStillLeaveRoomForTheTorso() throws {
        var edited = points
        edited[.neck]?.y = 0.26
        edited[.hips]?.y = 0.3
        let fit = try FigureReference(points: edited, aspect: 0.75)
        XCTAssertEqual(fit.head + fit.legs, 0.779, accuracy: 1e-9)
        XCTAssertNil(CharacterBody(.realistic, head: fit.head, legs: fit.legs, width: fit.width).problem)
    }

    func testSwatchesRespectImageOrientationAndTransparency() throws {
        let fit = try FigureReference(points: points, aspect: 1)
        let canvas = try XCTUnwrap(CGContext(data: nil, width: 200, height: 200, bitsPerComponent: 8, bytesPerRow: 800,
                                             space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                             bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue))
        canvas.setFillColor(red: 1, green: 0, blue: 0, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 140, width: 200, height: 60))
        canvas.setFillColor(red: 0, green: 0, blue: 1, alpha: 1)
        canvas.fill(CGRect(x: 0, y: 0, width: 200, height: 50))
        // One hot pixel on the face should leave the swatch red.
        canvas.fill(CGRect(x: 100, y: 173, width: 1, height: 1))
        let colors = fit.swatches(try XCTUnwrap(canvas.makeImage()))
        XCTAssertEqual(colors[.skin], [1, 0, 0])
        XCTAssertEqual(colors[.top], [1, 0, 0])
        XCTAssertNil(colors[.bottom])
        XCTAssertEqual(colors[.shoes], [0, 0, 1])
    }
}
