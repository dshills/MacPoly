import PolyCore
import PolyEvaluation
import simd
import XCTest

final class CameraViewfinderTests: XCTestCase {
    private func evaluated(_ data: CameraData, aspect: Double) throws -> EvaluatedCamera {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }?.id)
        scene.objects[id]?.kind = .camera(data)
        scene.renderSettings.activeCameraID = id
        return SceneEvaluator().evaluate(snapshot: scene, tick: 0, quality: .viewport, aspectRatio: aspect).activeCamera
    }

    /// Whatever the lens and the window, the picture that renders is exactly what stands inside the frame.
    func testTheFrameHoldsTheWholePicture() throws {
        let optics = [CameraOptics.standard, CameraOptics(sensorWidthMM: 20, sensorHeightMM: 30, fit: .vertical, shiftX: 0.2, shiftY: -0.3),
                      CameraOptics(sensorWidthMM: 24, sensorHeightMM: 16, fit: .automatic, shiftX: -0.1, shiftY: 0.4)]
        for lens in optics {
            for projection in [CameraProjection.perspective(focalLengthMM: 50), .orthographic(width: 6)] {
                for picture in [16.0 / 9, 1, 0.6] {
                    let camera = try evaluated(CameraData(projection: projection, optics: lens), aspect: picture)
                    for window in [2.4, 1.2, 0.5] {
                        let view = camera.viewfinder(pictureAspect: picture, viewAspect: window)
                        let frame = CameraOptics.viewfinderFrame(pictureAspect: picture, viewAspect: window)
                        XCTAssertLessThan(max(frame.x, frame.y), 1)
                        for corner in [SIMD2(1.0, 1.0), SIMD2(-1, 0.5), SIMD2(0, -1), SIMD2(0, 0)] {
                            var world = camera.viewProjMatrix.inverse * SIMD4(corner.x, corner.y, 0.5, 1)
                            world /= world.w
                            let seen = view.viewProjMatrix * world
                            XCTAssertEqual(seen.x / seen.w, corner.x * frame.x, accuracy: 1e-6)
                            XCTAssertEqual(seen.y / seen.w, corner.y * frame.y, accuracy: 1e-6)
                        }
                    }
                }
            }
        }
    }

    func testABackgroundLandsExactlyOnThePicture() throws {
        let optics = CameraOptics(sensorWidthMM: 24, sensorHeightMM: 16, fit: .automatic, shiftX: -0.1, shiftY: 0.4)
        for projection in [CameraProjection.perspective(focalLengthMM: 35), .orthographic(width: 6)] {
            let view = try evaluated(CameraData(projection: projection, optics: optics), aspect: 1.5).viewfinder(pictureAspect: 1.5, viewAspect: 2)
            let card = CameraBackdrop(name: "Plate", source: .movie(path: "/plate.mov")).card(extent: SIMD2(1, 1), pictureAspect: 1.5, camera: view)
            let frame = CameraOptics.viewfinderFrame(pictureAspect: 1.5, viewAspect: 2)
            for (point, place) in [(SIMD2(0.0, 0.0), SIMD2(-frame.x, frame.y)), (SIMD2(1, 1), SIMD2(frame.x, -frame.y))] {
                let seen = view.viewProjMatrix * SIMD4(card.worldPoint(point), 1)
                XCTAssertEqual(seen.x / seen.w, place.x, accuracy: 1e-6)
                XCTAssertEqual(seen.y / seen.w, place.y, accuracy: 1e-6)
            }
        }
    }

    func testBackgroundSizesAndMovieTime() {
        var item = CameraBackdrop(name: "Plate", source: .movie(path: "/plate.mov"), fit: .fill, startFrame: 24)
        XCTAssertEqual(item.extent(aspectRatio: 2, pictureAspect: 1), SIMD2(2, 1))
        XCTAssertEqual(item.extent(aspectRatio: 1, pictureAspect: 2), SIMD2(1, 2))
        item.fit = .fit
        XCTAssertEqual(item.extent(aspectRatio: 2, pictureAspect: 1), SIMD2(1, 0.5))
        XCTAssertEqual(item.extent(aspectRatio: 1, pictureAspect: 2), SIMD2(0.5, 1))
        XCTAssertEqual(item.movieTime(frame: 0, framesPerSecond: 24, duration: 5), 0)
        XCTAssertEqual(item.movieTime(frame: 48, framesPerSecond: 24, duration: 5), 1)
        XCTAssertEqual(item.movieTime(frame: 900, framesPerSecond: 24, duration: 5), 5)
    }

    /// A 50 mm lens at f/2 focused at 2 m: published tables give about 1.93 m to 2.08 m for full frame.
    func testSharpRangeMatchesDepthOfFieldTables() throws {
        let lens = CameraOptics(focus: CameraFocus(distance: 2, fStop: 2))
        let range = try XCTUnwrap(lens.sharpRange(focalLengthMM: 50, aspectRatio: 1.5))
        XCTAssertEqual(range.lowerBound, 1.915, accuracy: 0.02)
        XCTAssertEqual(range.upperBound, 2.095, accuracy: 0.02)
        XCTAssertEqual(CameraOptics(focus: CameraFocus(distance: 10, fStop: 16)).sharpRange(focalLengthMM: 24, aspectRatio: 1.5)?.upperBound, .infinity)
    }
}
