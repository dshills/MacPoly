import PolyCore
import PolyExchange
import XCTest
import simd

final class VideoFileTests: XCTestCase {
    func testAFileThatIsNoVideoIsRefused() async throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("\(UUID().uuidString).mp4")
        try Data("not a video".utf8).write(to: url)
        defer { try? FileManager.default.removeItem(at: url) }
        do {
            _ = try await VideoFile.read(url)
            XCTFail("A text file was read as a video.")
        } catch {}
    }

    /// A character made in MacPoly jumps in this movie. No real person is in it.
    static let jump = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("Fixtures/JumpingHero.mp4")

    func testAMovieBecomesAMove() async throws {
        var shares = [Double](), pictures = 0
        let take = try await VideoFile.read(Self.jump, previews: true, progress: { share, preview, _ in shares.append(share); if preview != nil { pictures += 1 } })
        XCTAssertEqual(take.name, "JumpingHero")
        XCTAssertGreaterThan(take.share, 0.9)
        XCTAssertEqual(shares, shares.sorted())
        XCTAssertEqual(pictures, take.previews.count)
        XCTAssertGreaterThan(pictures, 5)
        let look = try XCTUnwrap(take.look(at: (take.start + take.end) / 2)), body = try XCTUnwrap(look.body)
        for spot in body.picture.values where spot.trust > 0.5 {
            XCTAssertTrue(spot.place.x >= 0 && spot.place.x <= look.preview.size.x && spot.place.y >= 0 && spot.place.y <= look.preview.size.y)
        }
        let whole = try take.motion(), hips = whole.poses.map { $0.places[0].y }
        XCTAssertGreaterThan(hips.max()! - hips.min()!, 0.15, "a jump")
        // Corrections to bones hold when another part is chosen.
        let middle = (take.best.lowerBound + take.best.upperBound) / 2, half = try take.motion(take.best.lowerBound...middle)
        XCTAssertEqual(half.skeleton.joints.map(\.id), whole.skeleton.joints.map(\.id))
        XCTAssertLessThan(half.seconds, whole.seconds * 0.7)
    }

    func testOnlyAPartIsRead() async throws {
        let part = try await VideoFile.part(of: Self.jump, from: 6, to: 20), take = try await VideoFile.read(Self.jump, between: part)
        XCTAssertEqual(Double(take.pictures), 15, accuracy: 1)
        XCTAssertTrue(take.previews.isEmpty)
        XCTAssertGreaterThanOrEqual(take.seen.first?.time ?? 0, part.lowerBound - 0.001)
        do { _ = try await VideoFile.part(of: Self.jump, from: 5000, to: nil); XCTFail("There is no picture 5000.") } catch {}
    }

    func testItCanBeStopped() async throws {
        do {
            _ = try await VideoFile.read(Self.jump, cancelled: { true })
            XCTFail("It went on.")
        } catch is CancellationError {}
    }

    /// The move starts with the longest part in which the person is seen.
    func testGapsAreFound() {
        let seen = [0, 0.1, 0.2, 1.4, 1.5, 1.6, 1.7, 2.0].map { SeenBody(time: $0, body: [:], picture: [:]) }
        let take = VideoTake(name: "Gap", start: 0, end: 2, rate: 10, size: [100, 100], pictures: 20, seen: seen, previews: [])
        XCTAssertEqual(take.stretches, [0...0.2, 1.4...2.0])
        XCTAssertEqual(take.best, 1.4...2.0)
        XCTAssertEqual(take.share, 0.4, accuracy: 1e-9)
    }
}
