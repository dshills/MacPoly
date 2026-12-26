import CoreImage
import PolyCore
import PolyEvaluation
@testable import PolyMCP
import XCTest

final class MatchedOverlayTests: XCTestCase {
    private let context = CIContext()
    private let canvas = CGRect(x: 0, y: 0, width: 160, height: 160)

    private func layer(_ fields: String) throws -> MatchedOverlay {
        let args = try XCTUnwrap(JSONDecoder().decode(JSONValue.self, from: Data(fields.utf8)).objectValue)
        let project = TrackingProject(camera: TrackingCamera(width: 80, height: 80, focal: 80), rate: try RationalRate(30))
        return try MatchedOverlay(args, tracking: project)
    }

    private func red(_ image: CIImage, x: Int, y: Int) -> UInt8 {
        var pixel = [UInt8](repeating: 0, count: 4)
        let point = CGRect(x: x, y: Int(canvas.height)-1-y, width: 1, height: 1)
        context.render(image, toBitmap: &pixel, rowBytes: 4, bounds: point, format: .RGBA8, colorSpace: CGColorSpaceCreateDeviceRGB())
        return pixel[0]
    }

    func testMaskFollowsOriginalFrameNumbersAndSourcePixels() throws {
        let layer = try layer(#"{"backgroundVideo":"Walk.mp4","foregroundMask":[{"frame":10,"vertices":[0,0,20,0,20,20,0,20],"feather":0},{"frame":20,"vertices":[60,0,80,0,80,20,60,20],"feather":0}]}"#)
        for (frame, x) in [(0, 20), (10, 20), (15, 80), (20, 140), (31, 140)] {
            let image = try layer.composite(background: CIImage(color: .white).cropped(to: canvas),
                                            subject: CIImage(color: .black).cropped(to: canvas), frame: frame, packet: nil)
            XCTAssertEqual(red(image, x: x, y: 20), 255)
            XCTAssertEqual(red(image, x: x, y: 140), 0, "The top-left origin matters.")
            XCTAssertEqual(red(image, x: x == 20 ? 140 : 20, y: 20), 0)
        }
    }

    func testCasterFollowsTheMeshAndKeepsTheFloorTransparent() throws {
        let layer = try layer(#"{"backgroundVideo":"Walk.mp4","shadowCatcher":true,"shadowDirection":[0,-1,0],"shadowStrength":0.95}"#)
        var scene = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        func image(_ x: Double, _ y: Double) throws -> CIImage {
            scene.objects[box]?.transform.translation = [x, y, 0]
            let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, frame: 0, quality: .full, aspectRatio: 1)
            return try layer.composite(background: CIImage(color: .white).cropped(to: canvas),
                                       subject: CIImage(color: .clear).cropped(to: canvas), frame: 0, packet: packet)
        }
        let centered = try image(0, 1)
        XCTAssertLessThan(red(centered, x: 80, y: 80), 160)
        XCTAssertEqual(red(centered, x: 1, y: 1), 255)
        XCTAssertEqual(red(try image(3, 1), x: 80, y: 80), 255)
        XCTAssertEqual(red(try image(0, -3), x: 80, y: 80), 255)
    }

    func testRestoringThePlateCoversTheObjectAndTheShadow() throws {
        let overlay = try layer(#"{"backgroundVideo":"x","shadowCatcher":true,"foregroundMask":[{"frame":0,"vertices":[0,0,80,0,80,80,0,80],"feather":0}]}"#)
        let packet = SceneEvaluator().evaluate(snapshot: .makeDefault(), clipID: nil, frame: 0, quality: .full, aspectRatio: 1)
        for color in [CIColor.black, .clear] {
            let result = try overlay.composite(background: CIImage(color: .white).cropped(to: canvas),
                                               subject: CIImage(color: color).cropped(to: canvas), frame: 0, packet: packet)
            XCTAssertEqual(red(result, x: 80, y: 80), 255)
        }
    }

    func testZeroStrengthPreservesAnOrdinaryMovie() throws {
        let layer = try layer(#"{"backgroundVideo":"x","shadowCatcher":true,"shadowStrength":0}"#)
        let subject = CIImage(color: .black).cropped(to: canvas)
        let result = try layer.composite(background: CIImage(color: .white).cropped(to: canvas), subject: subject, frame: 0, packet: nil)
        XCTAssertEqual(red(result, x: 80, y: 80), 0)
    }

    func testBadLayersCannotSilentlyChangeARender() throws {
        for fields in [
            #"{"shadowCatcher":true}"#,
            #"{"backgroundVideo":"x","shadowStrength":0.5}"#,
            #"{"backgroundVideo":"x","shadowCatcher":true,"shadowDirection":[1,0,0]}"#,
            #"{"backgroundVideo":"x","shadowCatcher":true,"shadowStrength":-1}"#,
            #"{"backgroundVideo":"x","foregroundMask":[]}"#,
            #"{"backgroundVideo":"x","foregroundMask":[{"frame":1,"vertices":[1,2,3,4,5,6,7]}]}"#,
            #"{"backgroundVideo":"x","foregroundMask":[{"frame":1,"vertices":[1,2,3,4,5,6]},{"frame":1,"vertices":[1,2,3,4,5,6]}]}"#
        ] { XCTAssertThrowsError(try layer(fields), fields) }
    }
}
