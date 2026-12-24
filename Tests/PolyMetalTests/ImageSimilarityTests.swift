import XCTest
import PolyMetal

final class ImageSimilarityTests: XCTestCase {
    private let width = 96, height = 64

    private func picture(_ value: (Int, Int) -> Int) -> [UInt8] {
        var out: [UInt8] = []
        for y in 0..<height { for x in 0..<width {
            let v = UInt8(max(0, min(255, value(x, y))))
            out += [v, v, v, 255]
        } }
        return out
    }

    private func pattern(_ x: Int, _ y: Int) -> Int { (x / 6 + y / 6).isMultiple(of: 2) ? 60 : 180 }
    private func grain(_ x: Int, _ y: Int, _ size: Int) -> Int { ((x &* 73 ^ y &* 151) &* 2_654_435 >> 7) % (2 * size + 1) - size }

    func testIdenticalPicturesScoreOne() throws {
        let a = picture(pattern)
        XCTAssertEqual(try XCTUnwrap(ImageSimilarity.score(a, a, width: width, height: height)), 1, accuracy: 1e-5)
    }

    func testMoreGrainScoresLowerAndIsNotClean() throws {
        let a = picture(pattern)
        func score(_ size: Int) throws -> Double {
            try XCTUnwrap(ImageSimilarity.score(a, picture { self.pattern($0, $1) + self.grain($0, $1, size) }, width: width, height: height))
        }
        let slight = try score(4), strong = try score(40)
        XCTAssertGreaterThan(slight, strong)
        XCTAssertLessThan(strong, ImageSimilarity.clean)
    }

    func testLostTextureIsNotClean() throws {
        let textured = picture { self.pattern($0, $1) + (($0 + $1).isMultiple(of: 2) ? 12 : -12) }
        XCTAssertLessThan(try XCTUnwrap(ImageSimilarity.score(textured, picture(pattern), width: width, height: height)), ImageSimilarity.clean)
    }

    func testReductionForgivesGrainButNotChangedLight() throws {
        let a = picture(pattern), noisy = picture { self.pattern($0, $1) + self.grain($0, $1, 30) }
        let darker = picture { self.pattern($0, $1) / 2 }
        let full = try XCTUnwrap(ImageSimilarity.score(a, noisy, width: width, height: height))
        let reduced = try XCTUnwrap(ImageSimilarity.score(a, noisy, width: width, height: height, reduction: 4))
        XCTAssertGreaterThan(reduced, full)
        XCTAssertLessThan(try XCTUnwrap(ImageSimilarity.score(a, darker, width: width, height: height, reduction: 4)), 0.9)
    }

    func testWrongSizesAreRefused() {
        let a = picture(pattern)
        XCTAssertNil(ImageSimilarity.score(a, a, width: width + 1, height: height))
        XCTAssertNil(ImageSimilarity.score(a, Array(a.dropLast(4)), width: width, height: height))
        XCTAssertNil(ImageSimilarity.score(a, a, width: width, height: height, reduction: 10))
    }
}
