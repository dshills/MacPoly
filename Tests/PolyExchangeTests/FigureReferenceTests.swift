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

    func testOptionalArmsRespectImageAspectAndNeverBlockTheStarter() throws {
        XCTAssertNil(try FigureReference(points: points, aspect: 1).pose)
        var pose = points
        pose[.leftElbow] = [0.70, 0.27, 0.8]
        pose[.leftWrist] = [0.65, 0.34, 0.8]
        pose[.rightElbow] = [0.29, 0.28, 0.7]
        pose[.rightWrist] = [0.19, 0.21, 0.7]
        pose[.leftEye]?.y -= 0.01
        let fit = try FigureReference(points: pose, aspect: 2.0/3)
        let read = try XCTUnwrap(fit.pose)
        XCTAssertEqual(read.left.upper.x, 0.10 * 2 / 3 / fit.span, accuracy: 1e-8)
        XCTAssertEqual(read.right.lower.y, 0.07 / fit.span, accuracy: 1e-8)
        XCTAssertEqual(read.stanceWidth, 0.34 * 2 / 3 / fit.span, accuracy: 1e-8)
        XCTAssertEqual(read.tiltDegrees, atan(0.25) * 180 / .pi, accuracy: 1e-8)
        let adjusted = try XCTUnwrap(fit.pose(moving: [.leftWrist: [0.58, 0.33]]))
        XCTAssertEqual(adjusted.right, read.right)
        XCTAssertEqual(adjusted.left.upper, read.left.upper)
        XCTAssertLessThan(adjusted.left.lower.x, read.left.lower.x)
        XCTAssertEqual(fit.pose, read)
        XCTAssertNil(fit.pose(moving: [.nose: [0.5, 0.2]]))
        XCTAssertNil(fit.pose(moving: [.leftWrist: [.nan, 0.31]]))
        XCTAssertNil(fit.pose(moving: [.leftWrist: [0.7, 0.27]]))
        for key in FigureReference.Mark.allCases where !key.required {
            for invalid: SIMD3<Double>? in [nil, [0.35, 0.32, 0.3], [.nan, 0.31, 0.9], [0.1, 0.99, 1]] {
                var edited = pose
                edited[key] = invalid
                XCTAssertNil(try FigureReference(points: edited, aspect: 1).pose)
            }
        }
        pose[.leftWrist] = pose[.leftElbow]
        XCTAssertNil(try FigureReference(points: pose, aspect: 1).pose)
    }

    func testRejectsUnreliablePoses() {
        for key in FigureReference.Mark.allCases where key.required {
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
        let palette = try XCTUnwrap(FigureReference.Palette(try XCTUnwrap(canvas.makeImage())))
        let colors = fit.swatches(palette)
        XCTAssertEqual(palette.sample([0.5, 0.13]), [1, 0, 0])
        XCTAssertEqual(palette.sample([0.5, 0.95]), [0, 0, 1])
        XCTAssertNil(palette.sample([0.5, 0.30]))
        XCTAssertNil(palette.sample([0.5, 0.6]))
        for p: SIMD2<Double> in [[-0.0001, 0], [0, 1], [1, 0.5], [.nan, 0], [0.2, .infinity]] {
            XCTAssertNil(palette.sample(p))
        }
        XCTAssertEqual(colors[.skin], [1, 0, 0])
        XCTAssertEqual(colors[.top], [1, 0, 0])
        XCTAssertNil(colors[.bottom])
        XCTAssertEqual(colors[.shoes], [0, 0, 1])
    }
}

extension FigureReferenceTests {
    func testTurnaroundRejectsMissingOrOverlappingPanels() throws {
        var columns = Array(repeating:0,count:1024)
        for x in 0..<1024 where (36...190).contains(x%256) { columns[x] = 340 }
        XCTAssertEqual(try FigureReference.dividers(columns,height:600), [0,256,512,768,1024])
        XCTAssertThrowsError(try FigureReference.dividers(Array(repeating:400,count:1024),height:600))
        XCTAssertThrowsError(try FigureReference.dividers(Array(repeating:0,count:1024),height:600))
    }

    func testTurnaroundUsesProfileForLegsButNotForBreadth() throws {
        let front = try FigureReference(points:points,aspect:1)
        var side = front.marks
        side[.hips]?.y += 0.03
        side[.leftShoulder]?.x = 0.41
        let (fit,used) = front.consensus([.init(view:1,marks:side,aspect:1),
                                         .init(view:2,marks:[.neck:[0.5,0]],aspect:1)])
        XCTAssertEqual(used,[0,1])
        XCTAssertLessThan(fit.legs,front.legs)
        XCTAssertEqual(fit.width,front.width)
        XCTAssertEqual(fit.marks,front.marks)
        XCTAssertEqual(front.consensus([]).0.legs,front.legs)
    }
}
