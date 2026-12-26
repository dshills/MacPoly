import Foundation
import PolyCore
@testable import PolyEvaluation
import XCTest
import simd

/// A made-up room and a handheld camera whose true path is known.
final class FootageSolverTests: XCTestCase {
    private typealias V3 = SIMD3<Double>
    private struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E3779B97F4A7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
            z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
            return z ^ (z >> 31)
        }
    }

    private struct Shot {
        let camera: TrackingCamera, poses: [Transform], tracks: [FootageTrack]
    }

    /// - Parameter step: How far the camera walks sideways, in meters.
    private func shot(step: Double = 2.4, frames: Int = 60, noise: Double = 0.3, wrong: Double = 0.03, flat: Bool = false) throws -> Shot {
        var dice = Dice(state: 7)
        func random(_ range: ClosedRange<Double>) -> Double { Double.random(in: range, using: &dice) }
        func shake() -> Double { (-2 * log(random(1e-9...1))).squareRoot() * cos(random(0...(2 * .pi))) }
        let camera = TrackingCamera(width: 1920, height: 1080, focal: 1500)
        let poses = (0..<frames).map { f -> Transform in
            let t = Double(f) / Double(frames - 1), d = Double(f), hand = V3(sin(d * 0.31), sin(d * 0.23 + 1), sin(d * 0.17 + 2)) * 0.012
            return CameraMath.cameraWorldTransform(eye: V3(step * (t - 0.5), 1.6, 3.5 - 0.2 * step * t) + hand, target: V3(0, 0.4, -1.5) + hand * 2)
        }
        var tracks = [FootageTrack]()
        for i in 0..<240 {
            let p: V3 = flat || i % 2 == 0 ? [random(-4...4), 0, random(-6...3)] : i % 4 == 1 ? [random(-4...4), random(0...3), -6] : [random(-2...2), random(0...1), random(-3...0)]
            var run = [SIMD2<Double>](), first = 0, drift = SIMD2<Double>.zero
            let isWrong = random(0...1) < wrong
            func close() {
                if run.count >= 5 { tracks.append(FootageTrack(id: tracks.count, first: first, places: run)) }
                run = []
            }
            for f in 0..<frames {
                guard let q = try? camera.project(p, pose: poses[f]), q.x > 10, q.y > 10, q.x < 1910, q.y < 1070 else { close(); continue }
                if run.isEmpty { (first, drift) = (f, .zero) }
                if isWrong { drift += SIMD2(shake(), shake()) }
                run.append(SIMD2(q.x + shake() * noise, q.y + shake() * noise) + drift)
            }
            close()
        }
        return Shot(camera: camera, poses: poses, tracks: tracks)
    }

    /// The farthest that the found path is from the true one, in meters, after both have the same size and place.
    private func miss(_ found: FootageSolution, _ shot: Shot) -> Double {
        let turn = shot.poses[0].rotation * found.poses[0].rotation.conjugate, count = Double(shot.poses.count)
        let a = found.poses.map { turn.rotate($0.translation) }, b = shot.poses.map(\.translation), ma = a.reduce(.zero, +) / count, mb = b.reduce(.zero, +) / count
        let size = zip(a, b).reduce(0.0) { $0 + simd_dot($1.0 - ma, $1.1 - mb) } / a.reduce(0.0) { $0 + simd_length_squared($1 - ma) }
        return zip(a, b).map { simd_distance(($0 - ma) * size + mb, $1) }.max() ?? .infinity
    }

    /// How far places on the true floor slide over the clip, once they are put on the found floor in one picture.
    private func slide(_ found: FootageSolution, _ shot: Shot) throws -> Double {
        var most = 0.0
        for p: V3 in [[0, 0, -1], [-1, 0, 0], [1, 0, -3], [0.5, 0, 0.3]] {
            let at = try shot.camera.project(p, pose: shot.poses[30]), on = try found.floor(at: SIMD2(at.x, at.y), frame: 30)
            for f in stride(from: 0, to: shot.poses.count, by: 6) {
                let a = try shot.camera.project(p, pose: shot.poses[f]), b = try found.camera.project(on, pose: XCTUnwrap(found.pose(at: f)))
                most = max(most, hypot(a.x - b.x, a.y - b.y))
            }
        }
        return most
    }

    func testAWalkIsFoundWithItsLensAndFloor() throws {
        let shot = try shot(), found = try FootageSolver.solve(shot.tracks, width: 1920, height: 1080)
        XCTAssertEqual(found.quality.grade, .good)
        XCTAssertEqual(found.poses.count, shot.poses.count)
        XCTAssertEqual(found.camera.focal / shot.camera.focal, 1, accuracy: 0.01)
        XCTAssertLessThan(miss(found, shot), 0.01)
        XCTAssertLessThan(found.quality.checkError, 0.6)

        let alone = try found.standing()
        XCTAssertLessThan(try slide(alone, shot), 6, "The floor is found without help.")
        let at = try shot.camera.project([0.5, 0, 0], pose: shot.poses[20]), clicked = try found.standing(at: (SIMD2(at.x, at.y), 20))
        XCTAssertLessThan(try slide(clicked, shot), 6)
        XCTAssertLessThan(simd_length(try clicked.floor(at: SIMD2(at.x, at.y), frame: 20)), 1e-6, "The place that was clicked is the middle.")

        // One known meter gives everything its true size, also after the floor is chosen anew.
        let a = try shot.camera.project([0, 0, -1], pose: shot.poses[30]), b = try shot.camera.project([1, 0, -1], pose: shot.poses[30])
        let sized = try clicked.sized(from: SIMD2(a.x, a.y), to: SIMD2(b.x, b.y), frame: 30, meters: 1)
        XCTAssertEqual(try XCTUnwrap(sized.pose(at: 30)).translation.y, shot.poses[30].translation.y, accuracy: 0.03)
        let again = try found.standing(at: nil, scale: sized.scale(over: found))
        XCTAssertEqual(try XCTUnwrap(again.pose(at: 30)).translation.y, shot.poses[30].translation.y, accuracy: 0.03)
    }

    func testAFlatFloorAloneIsEnough() throws {
        let shot = try shot(flat: true), found = try FootageSolver.solve(shot.tracks, width: 1920, height: 1080)
        XCTAssertLessThan(miss(found, shot), 0.03)
        XCTAssertEqual(found.camera.focal / shot.camera.focal, 1, accuracy: 0.02)
    }

    func testAWeakClipSaysWhatWouldHelp() throws {
        // So small a step is either refused or graded poor. Both say what to film instead.
        let shot = try shot(step: 0.15), words: String
        do {
            let found = try FootageSolver.solve(shot.tracks, width: 1920, height: 1080)
            XCTAssertEqual(found.quality.grade, .poor)
            words = found.quality.advice
        } catch let error as TrackingError { words = error.localizedDescription }
        XCTAssertTrue(words.contains("sideways"), words)
        XCTAssertThrowsError(try FootageSolver.solve(Array(shot.tracks.prefix(4)), width: 1920, height: 1080))
    }

    func testAWallIsNoFloor() throws {
        let shot = try shot(), found = try FootageSolver.solve(shot.tracks, width: 1920, height: 1080), at = try shot.camera.project([-1.5, 2, -6], pose: shot.poses[30])
        XCTAssertThrowsError(try found.standing(at: (SIMD2(at.x, at.y), 30))) { XCTAssertTrue($0.localizedDescription.contains("wall"), $0.localizedDescription) }
    }

    func testTheSceneGetsTheCameraInOneStep() throws {
        let shot = try shot(), found = try FootageSolver.solve(shot.tracks, width: 1920, height: 1080).standing()
        let clip = FootageClip(url: URL(fileURLWithPath: "/tmp/Garden.mov"), rate: try RationalRate(30000, 1001))
        let history = TransactionHistory(initialSnapshot: .makeEmpty()), made = try found.command(for: clip, tracks: shot.tracks, in: history.currentSnapshot)
        XCTAssertTrue(history.commit(command: made.command).isCommitted)
        var scene = history.currentSnapshot
        XCTAssertEqual(scene.renderSettings.activeCameraID, made.camera)
        XCTAssertEqual(scene.renderSettings.width, 1920)
        guard case .camera(let camera)? = scene.objects[made.camera]?.kind else { return XCTFail("No camera") }
        XCTAssertEqual(camera.viewfinder.backdrops.first?.source, .movie(path: "/tmp/Garden.mov"))
        XCTAssertFalse(scene.tracking?.markers.isEmpty ?? true)
        // What the scene draws lies where the solution says.
        for frame in [0, 31, 59] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: frame), at = packet.activeCamera.viewProjMatrix * SIMD4(0.5, 0, 0, 1)
            let q = try found.camera.normalized(found.camera.project([0.5, 0, 0], pose: XCTUnwrap(found.pose(at: frame))).xy)
            XCTAssertEqual(at.x / at.w * 960, q.x * found.camera.focal, accuracy: 0.05)
            XCTAssertEqual(-at.y / at.w * 540, q.y * found.camera.focal, accuracy: 0.05)
        }

        // A scene that moves already keeps its moves, also when they loop, and takes over the pace.
        let clipID = try XCTUnwrap(scene.renderSettings.activeClipID)
        XCTAssertTrue(history.commit(command: .updateClipRange(clipID: clipID, fps: 24, endFrame: 20, terminalKeyFrame: .some(21))).isCommitted)
        scene = history.currentSnapshot
        let second = try found.command(for: clip, tracks: shot.tracks, in: scene), result = history.commit(command: second.command)
        XCTAssertTrue(result.isCommitted, "\(result)")
        let moved = try XCTUnwrap(history.currentSnapshot.clips[clipID])
        XCTAssertEqual(moved.tracks.count, 4)
        XCTAssertEqual(moved.endFrame, 59)
        XCTAssertEqual(moved.action?.frameRate, clip.rate)
        _ = history.undo()
        XCTAssertNil(history.currentSnapshot.objects[second.camera])
        XCTAssertEqual(history.currentSnapshot.clips[clipID]?.tracks.count, 2)
    }
}

private extension SIMD3<Double> {
    var xy: SIMD2<Double> { SIMD2(x, y) }
}
