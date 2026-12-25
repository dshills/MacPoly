import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// A drawn clip of 48 pictures whose camera is known. See `eye(_:)` for the walk it was drawn with.
final class FootageMovieTests: XCTestCase {
    private var walk: URL { URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/Walk.mp4") }

    private func eye(_ frame: Int) -> SIMD3<Double> {
        let f = Double(frame), t = f / 47
        return SIMD3(-1 + 2 * t, 1.6, 3.5 - 0.4 * t) + SIMD3(sin(f * 0.31), sin(f * 0.23 + 1), sin(f * 0.17 + 2)) * 0.012
    }

    func testTheCameraOfARealMovieIsFound() async throws {
        let match = try await FootageMovie.match(walk)
        XCTAssertEqual(match.width, 480)
        XCTAssertEqual(match.height, 270)
        XCTAssertEqual(match.clip.rate.value, 30, accuracy: 1e-6)
        XCTAssertEqual(match.solution.firstFrame, 0)
        XCTAssertEqual(match.solution.poses.count, 48)
        XCTAssertNotEqual(match.solution.quality.grade, .poor, match.solution.quality.advice)
        XCTAssertEqual(match.solution.camera.focal / 384, 1, accuracy: 0.04)
        // On its floor and in its true size, the camera walks as far as it did.
        let placed = try match.solution.standing(), heights = placed.poses.map(\.translation.y).sorted(), size = 1.6 / heights[24]
        for (a, b) in [(0, 47), (0, 24), (12, 40)] {
            let found = simd_distance(placed.poses[a].translation, placed.poses[b].translation) * size
            XCTAssertEqual(found, simd_distance(eye(a), eye(b)), accuracy: 0.06, "\(a) to \(b)")
        }
    }

    func testAPartKeepsItsPlaceInTheMovie() async throws {
        let match = try await FootageMovie.match(walk, part: 0.5...1.4)
        XCTAssertEqual(Double(match.solution.firstFrame), 15, accuracy: 1)
        XCTAssertEqual(Double(match.solution.poses.count), 27, accuracy: 2)
    }

    func testWhatCannotWorkIsSaid() async throws {
        func refusal(_ url: URL, part: ClosedRange<Double>? = nil, lens: Double? = nil) async -> String {
            do { _ = try await FootageMovie.match(url, part: part, lens: lens) } catch { return error.localizedDescription }
            return ""
        }
        let gone = await refusal(URL(fileURLWithPath: "/nowhere/Clip.mp4")), short = await refusal(walk, part: 0.2...0.3), lens = await refusal(walk, lens: 1), text = await refusal(URL(fileURLWithPath: #filePath))
        XCTAssertTrue(gone.contains("was not found"), gone)
        XCTAssertTrue(short.contains("lasts longer"), short)
        XCTAssertTrue(lens.contains("4 to 2000"), lens)
        XCTAssertTrue(text.contains("holds no video"), text)
    }

    func testItCanBeStopped() async throws {
        let url = walk, work = Task { try await FootageMovie.match(url) }
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("It went on")
        } catch is CancellationError {}
    }
}
