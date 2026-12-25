import PolyCore
@testable import PolyExchange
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

    /// A made-up person in a picture, `x` pixels from the left. Large ones are 300 pixels high.
    private func person(_ x: Double, _ time: Double, high: Double = 300, isMixed: Bool = false, trust: Double = 0.8) -> SeenBody {
        let shape: [BodyPoint: SIMD2<Double>] = [.head: [0, 1], .neck: [0, 0.85], .hips: [0, 0.5], .leftShoulder: [0.12, 0.84], .leftElbow: [0.16, 0.66], .leftWrist: [0.17, 0.5], .leftHip: [0.07, 0.5], .leftKnee: [0.08, 0.27], .leftAnkle: [0.08, 0]]
        var spots = [BodyPoint: SeenBody.Spot]()
        for (point, place) in shape {
            spots[isMixed ? point.mirrored : point] = .init([x, 100] + place * high, trust: trust)
            if point.mirrored != point { spots[isMixed ? point : point.mirrored] = .init([x, 100] + SIMD2(-place.x, place.y) * high, trust: trust) }
        }
        return SeenBody(time: time, body: [:], picture: spots)
    }

    /// Somebody stands, and somebody else walks through the picture in front of them. While they overlap only one is seen.
    func testSomebodyWhoWalksPastDoesNotTakeOver() {
        for walksFirst in [false, true] {
            var people = PeopleSeen()
            for f in 0..<90 {
                let time = Double(f) / 30, walker = 40 + Double(f) * 11, stands = person(500 + sin(Double(f)) * 4, time), passes = person(walker, time, high: 290)
                let isHidden = abs(walker - 500) < 70, isIn = f > 5 && walker < 950
                _ = people.add(isHidden ? [passes] : !isIn ? [stands] : walksFirst ? [passes, stands] : [stands, passes])
            }
            XCTAssertTrue(people.hasOthers)
            XCTAssertGreaterThan(people.main.count, 65)
            for body in people.main { XCTAssertEqual(body.picture[.neck]!.place.x, 500, accuracy: 80, "at \(body.time)") }
        }
    }

    /// While two people overlap, one body with the hips of the one and the neck of the other is nobody's.
    func testAMixtureOfTwoPeopleIsLeftOut() {
        var people = PeopleSeen()
        for f in 0..<90 {
            let time = Double(f) / 30, walker = 40 + Double(f) * 11, stands = person(500, time), passes = person(walker, time)
            if abs(walker - 500) < 100 {
                var mixed = stands
                mixed.picture[.hips]!.place = [500 + 180, 150]
                _ = people.add([mixed])
            } else { _ = people.add([stands, passes]) }
        }
        for body in people.main {
            let way = body.picture[.neck]!.place - body.picture[.hips]!.place
            XCTAssertGreaterThan(way.y, abs(way.x), "at \(body.time)")
        }
        XCTAssertGreaterThan(people.main.count, 65)
    }

    func testOnePersonStaysOnePerson() {
        var people = PeopleSeen()
        for f in 0..<60 {
            let time = Double(f) / 30
            // Mixed up sides, a picture that tells nothing, and a long time out of view.
            if (40..<58).contains(f) { continue }
            _ = people.add([f == 12 ? person(300, time, trust: 0) : person(300 + Double(f) * 2, time, isMixed: (20..<26).contains(f))])
        }
        XCTAssertFalse(people.hasOthers)
        XCTAssertEqual(people.main.count, 42)
    }

    func testAdviceIsGivenWhenTheLegsAreOutOfThePicture() {
        func take(_ change: (inout SeenBody) -> Void) -> VideoTake {
            VideoTake(name: "A", start: 0, end: 1, rate: 30, size: [1000, 800], pictures: 30, seen: (0..<30).map { var body = person(500, Double($0) / 30); change(&body); return body }, previews: [])
        }
        XCTAssertNil(take { _ in }.advice)
        XCTAssertTrue(take { body in for point in [BodyPoint.leftKnee, .leftAnkle, .rightKnee, .rightAnkle] { body.picture[point] = nil } }.advice?.contains("legs") == true)
        XCTAssertTrue(take { body in for point in [BodyPoint.leftAnkle, .rightAnkle] { body.picture[point] = nil } }.advice?.contains("feet") == true)
        XCTAssertTrue(take { $0 = self.person(500, $0.time, high: 60) }.advice?.contains("small") == true)
        // Somebody far away whose legs are not found has to come closer, not step back.
        XCTAssertTrue(take { body in body = self.person(500, body.time, high: 60); for point in [BodyPoint.leftKnee, .leftAnkle, .rightKnee, .rightAnkle] { body.picture[point] = nil } }.advice?.contains("closer") == true)
    }

    /// The whole body is in view but far away, and is found only now and then.
    func testSomebodyTooSmallIsToldToStepCloser() {
        func words(high: Double) -> String {
            let take = VideoTake(name: "A", start: 0, end: 3, rate: 30, size: [1000, 800], pictures: 90, seen: [0, 30, 60].map { person(500, Double($0) / 30, high: high) }, previews: [])
            do { _ = try take.motion(0...3); return "" } catch { return error.localizedDescription }
        }
        XCTAssertTrue(words(high: 80).contains("Step closer"), words(high: 80))
        XCTAssertTrue(words(high: 500).contains("whole body"), words(high: 500))
    }
}
