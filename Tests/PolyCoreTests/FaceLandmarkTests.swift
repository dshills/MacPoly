import XCTest
import simd
@testable import PolyCore

final class FaceLandmarkTests: XCTestCase {
    private let settings: [FaceShape.Setting: Double] = [
        .faceLength: 0.39, .eyeSpacing: -0.57, .faceWidth: -0.23, .jaw: 0.36, .cheeks: -0.46,
        .eyeWidth: -0.51, .eyeHeight: 0.21, .eyeTilt: 0.53, .mouthWidth: 0.79, .mouthLevel: -0.44,
        .noseLevel: 0.24, .lips: 0.80
    ]

    func testFitReducesReprojectionErrorForBothHeadModels() throws {
        for style in FaceShape.Style.allCases {
            let original = FaceShape(style), goal = FaceShape(style, settings)
            let marks = FaceLandmarks.project(goal, height: 400)
            let matched = try marks.fitted(to: original)
            XCTAssertEqual(matched.style, original.style)
            XCTAssertNil(matched.problem)
            func distance(_ face: FaceShape) throws -> Double {
                func points(_ p: FaceLandmarks) -> [SIMD2<Double>?] {
                    [p.leftEye, p.rightEye, p.chin, p.nose, p.mouthLeft, p.mouthRight, p.cheek,
                     p.jaw, p.innerEye, p.outerEye, p.upperLid, p.lowerLid, p.upperLip, p.lowerLip]
                }
                let projection = FaceLandmarks.project(face, height: 400)
                let a = (marks.leftEye + marks.rightEye) / 2, b = (projection.leftEye + projection.rightEye) / 2
                let scale = simd_distance(marks.chin, a) / simd_distance(projection.chin, b)
                var total = 0.0
                for (left, right) in zip(points(marks), points(projection)) {
                    let p = try XCTUnwrap(left), q = try XCTUnwrap(right)
                    total += simd_distance(p - a, (q - b) * scale)
                }
                return total
            }
            XCTAssertLessThan(try distance(matched), try distance(original) * 0.35)
        }
    }

    func testScaleTranslationAndCameraRollDoNotChangeTheFit() throws {
        var p = FaceLandmarks.project(FaceShape(.anime, settings), height: 200)
        p.cheek = nil
        p.jaw = nil
        p.upperLid = nil
        p.lowerLid = nil
        p.innerEye = nil
        p.outerEye = nil
        p.lowerLip = nil
        p.upperLip = nil
        func turn(_ v: SIMD2<Double>) -> SIMD2<Double> { [123 + v.x * 3 - v.y, 56 + v.y * 3 + v.x] }
        let turned = FaceLandmarks(leftEye: turn(p.leftEye), rightEye: turn(p.rightEye), chin: turn(p.chin),
                                   nose: turn(p.nose), mouthLeft: turn(p.mouthLeft), mouthRight: turn(p.mouthRight))
        let base = FaceShape.Preset.atelier.face
        let fitted = try p.fitted(to: base)
        XCTAssertEqual(fitted, try turned.fitted(to: base))
        for setting in [FaceShape.Setting.jaw, .eyeWidth, .lips, .lipColor, .browTilt, .lashes] {
            XCTAssertEqual(fitted[setting], base[setting])
        }
    }

    func testInvalidMeasurementsFailBeforeGeometryIsMade() {
        var marks = FaceLandmarks.project(.init(.anime), height: 200)
        marks.upperLip = [.nan, 23]
        XCTAssertThrowsError(try marks.fitted(to: .init()))
        marks.upperLip = nil
        marks.nose = marks.chin
        XCTAssertThrowsError(try marks.fitted(to: .init()))
        marks.leftEye = marks.rightEye
        XCTAssertThrowsError(try marks.fitted(to: .init()))
    }

    func testNaturalFitChangesTheMeshAndExpressionsWhileKeepingTheRig() throws {
        let before = CharacterBody(.realistic, detail: .medium)
        var after = before
        after.face = try FaceLandmarks.project(FaceShape(.natural, settings), height: 400).fitted(to: before.face)
        let a = try before.make(name: "Base"), b = try after.make(name: "Fitted")
        XCTAssertEqual(a.skeleton.joints.map(\.name), b.skeleton.joints.map(\.name))
        XCTAssertEqual(a.mesh.vertexCount, b.mesh.vertexCount)
        XCTAssertEqual(a.expressions.map(\.expression), b.expressions.map(\.expression))
        let blink = try XCTUnwrap(b.expressions.first { $0.expression == .eyeBlinkRight })
        XCTAssertFalse(blink.deltas.isEmpty)
        XCTAssertNotEqual(blink.deltas, a.expressions.first { $0.expression == .eyeBlinkRight }?.deltas)
        var changed = 0
        withExtendedLifetime((a.mesh, b.mesh)) {
            for (v, w) in zip(a.mesh.vertices, b.mesh.vertices) {
                let p = SIMD3(pgVec3d: v.position), q = SIMD3(pgVec3d: w.position)
                if p.y < 1.3 { XCTAssertEqual(p, q) }
                if simd_distance(p, q) > 0.0001 { changed += 1 }
            }
        }
        XCTAssertGreaterThan(changed, 100)
        let scene = DocumentSnapshot.makeEmpty(name: "Head"), id = ObjectID()
        let add = try scene.characterCommand(after, name: "Reference", objectID: id, moves: .init(moves: []))
        let fitted = try DocumentReducer.apply(command: add.command, to: scene, selection: .init()).get().snapshot
        XCTAssertEqual(fitted.objects[id]?.figure?.face, after.face)
        let command = try fitted.faceCommand(FaceShape(.natural), on: id)
        let reset = try DocumentReducer.apply(command: command, to: fitted, selection: .init()).get().snapshot
        XCTAssertEqual(reset.objects[id]?.figure?.face, before.face)
    }
}
