import PolyCore
import PolyEvaluation
@testable import PolyExchange
import XCTest

final class PictureWardrobeFitTests: XCTestCase {
    private func sample(aspect: Double = 1) throws -> FigureReference {
        try FigureReference(points: [
            .nose: [0.5, 0.13, 1], .neck: [0.5, 0.19, 1], .hips: [0.5, 0.42, 1],
            .leftEye: [0.53, 0.11, 1], .rightEye: [0.47, 0.11, 1],
            .leftShoulder: [0.6, 0.19, 1], .rightShoulder: [0.4, 0.19, 1],
            .leftHip: [0.58, 0.42, 1], .rightHip: [0.42, 0.42, 1],
            .leftKnee: [0.63, 0.63, 1], .rightKnee: [0.37, 0.63, 1],
            .leftAnkle: [0.67, 0.84, 1], .rightAnkle: [0.33, 0.84, 1]
        ], aspect: aspect)
    }

    func testMeasurementsRespectAspectAndEitherSide() throws {
        let fit = try sample()
        let a = try fit.wardrobe(hairTip: [0.57, 0.35], hem: [0.70, 0.71])
        let b = try sample(aspect: 0.5).wardrobe(hairTip: [0.36, 0.35], hem: [0.10, 0.71])
        let locks = try XCTUnwrap(a.locks), skirt = try XCTUnwrap(a.skirt)
        XCTAssertEqual(locks.y, 2, accuracy: 1e-9)
        XCTAssertEqual(locks.x, try XCTUnwrap(b.locks).x, accuracy: 1e-9)
        XCTAssertEqual(skirt.x, try XCTUnwrap(b.skirt).x, accuracy: 1e-9)
        XCTAssertEqual(skirt.y * fit.span, fit.sole - 0.71, accuracy: 1e-9)
        XCTAssertEqual(a.hair, .flowing)
        XCTAssertTrue(a.colors.isEmpty, "No bitmap must leave existing swatches untouched")
        XCTAssertEqual(try fit.wardrobe(hairTip: [0.56, 0.18]).hair, .layered)
        XCTAssertNil(try fit.wardrobe(hem: [0.70, 0.71]).locks)
        XCTAssertNil(try fit.wardrobe(hairTip: [0.56, 0.18]).skirt)
    }

    func testSingleHighlightDoesNotRepaintTheGarment() throws {
        let fit = try sample()
        let gold = SIMD3(0.72, 0.45, 0.12), blue = SIMD3(0.08, 0.09, 0.50)
        let measured = try fit.measuringWardrobe(hairTip: [0.57, 0.21], hem: [0.70, 0.71], curl: 0) { point in
            if point.y < 0.25 { return gold }
            if point.y < 0.60 { return nil }
            return point.y > 0.70 ? .one : blue
        }
        XCTAssertEqual(measured.colors[.hair], gold)
        XCTAssertEqual(measured.colors[.bottom], blue)
        XCTAssertNil(measured.colors[.top])
    }

    func testCenterButtonsDoNotDyeTheShirt() throws {
        let cloth = SIMD3(0.0, 0.4, 0.2)
        let measured = try sample().measuringWardrobe(hairTip:nil, hem:[0.7,0.71], curl:0) { point in
            abs(point.x-0.5) < 0.015 ? SIMD3(0.8,0.6,0.1) : cloth
        }
        XCTAssertEqual(measured.colors[.top],cloth)
    }

    func testBadOrUnmarkedSilhouettesAreRejected() throws {
        let fit = try sample()
        XCTAssertThrowsError(try fit.wardrobe())
        XCTAssertThrowsError(try fit.wardrobe(hem: [0.50, 0.56]))
        XCTAssertThrowsError(try fit.wardrobe(hem: [0.75, 0.99]))
        XCTAssertThrowsError(try fit.wardrobe(hem: [0.75, 0.4]))
        XCTAssertThrowsError(try fit.wardrobe(hairTip: [0.68, 0.05]))
        XCTAssertThrowsError(try fit.wardrobe(hairTip: [0.68, 0.38], curl: .nan))
        XCTAssertThrowsError(try fit.wardrobe(hairTip: [.infinity, 0.38]))
    }
}
