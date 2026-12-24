import PolyCore
import PolyEvaluation
import PolyMetal
import XCTest

/// ANIM-03. A movie with motion blur opens the shutter once per frame. Each shutter keeps the camera it opened with.
/// Traced on the CPU at 16x16.
final class ShutterCameraTests: XCTestCase {
    private struct Movie {
        var doc = DocumentSnapshot.makeDefault()
        let wide: ObjectID, close = ObjectID(), top = ObjectID(), clip = ClipID()

        /// Wide, then Close from the middle of frame 2, then Top from frame 5.
        init() throws {
            let start = doc
            wide = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.cameraData != nil })
            let source = try XCTUnwrap(doc.objects[wide])
            for (id, name, eye) in [(close, "Close", SIMD3<Double>(0, 1, 3)), (top, "Top", SIMD3<Double>(0.1, 6, 0.1))] {
                doc.objects[id] = SceneObject(id: id, name: name, collectionID: source.collectionID,
                                              transform: CameraMath.cameraWorldTransform(eye: eye, target: .zero), kind: source.kind)
                doc.objectOrder.append(id)
                doc.collections[source.collectionID]?.objectIDs.append(id)
            }
            func tick(_ frame: Int) -> Int64 { TimeClock.frameToTicks(frame: frame, fps: 24) }
            doc.renderSettings = RenderSettings(width: 16, height: 16, samplesPerPixel: 4, activeCameraID: wide, activeClipID: clip)
            doc.clips[clip] = AnimationClip(id: clip, name: "Shot", fps: 24, startFrame: 0, endFrame: 7)
            doc = try DocumentReducer.apply(command: .setMarkers(clipID: clip, markers: [
                .init(name: "Inside a shutter", tick: (tick(2) + tick(3)) / 2, camera: close),
                .init(name: "As a shutter closes", tick: tick(5), camera: top)]), to: doc, selection: .init()).get().snapshot
        }
    }

    /// The camera of every subframe, and the longest motion vector: nothing moves in this scene, so only a change of camera makes one.
    private func shoot(_ movie: Movie, frame: Int, camera: ObjectID? = nil) throws -> (cameras: [ObjectID?], motion: Float) {
        let cpu = CPUPathTracer(), plan = PathTraceTilePlan(width: 16, height: 16, tileSize: 16)
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 1, enableDenoiser: false, enableAOVExport: true, motionBlurShutter: 1)
        var cameras = [ObjectID?](), film: PathTraceTile?
        _ = try TemporalTransport.render(snapshot: movie.doc, clipID: movie.clip, frame: frame, cameraObjectID: camera, settings: settings,
                                         plan: plan, backend: "cpu", strata: 4, consume: { film = $0 }) { packet, batch, crop, deliver in
            cameras.append(packet.activeCamera.objectID)
            _ = try cpu.renderTiles(packet: packet, settings: batch, plan: crop, consume: deliver)
        }
        let tile = try XCTUnwrap(film), ids = try XCTUnwrap(tile.passes["ObjectID"])
        XCTAssertTrue(ids.contains { $0.x.bitPattern != 0 }, "The cube is in the picture")
        let vectors = try XCTUnwrap(tile.passes["Vector"])
        return (cameras, vectors.map { max(abs($0.x), abs($0.y), abs($0.z), abs($0.w)) }.max() ?? 0)
    }

    func testEverySubframeOfAMovieUsesTheCameraOfItsShot() throws {
        let movie = try Movie()
        let shots = [movie.wide, movie.wide, movie.wide, movie.close, movie.close, movie.top, movie.top]
        for (frame, camera) in shots.enumerated() {
            let shot = try shoot(movie, frame: frame)
            XCTAssertEqual(shot.cameras, Array(repeating: camera, count: 4), "Frame \(frame)")
            XCTAssertLessThan(shot.motion, 0.01, "Frame \(frame) closes on the camera it opened with")
        }
    }

    func testAChosenCameraStaysForEveryShutter() throws {
        let movie = try Movie()
        for frame in [2, 4, 5] {
            let shot = try shoot(movie, frame: frame, camera: movie.top)
            XCTAssertEqual(shot.cameras, Array(repeating: movie.top, count: 4), "Frame \(frame)")
            XCTAssertLessThan(shot.motion, 0.01, "Frame \(frame)")
        }
    }
}
