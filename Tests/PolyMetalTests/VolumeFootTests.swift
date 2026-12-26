import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// A small flame stands on a round foot. Every other fire keeps the edge it has.
final class VolumeFootTests: XCTestCase {
    /// Still flames as cones that begin at a tenth of the height of a 1.8 × 2.6 × 1.8 m box. `at` gives their middles in each frame, `wide` their radius in the box.
    private func bake(wide: Double, burns: Bool = true, at middles: @escaping @Sendable (Int) -> [SIMD2<Double>]) throws -> VolumeBake {
        try VolumeBake.synthetic(dimensions: [72, 104, 72], frameCount: 4) { frame, q in
            let up = (q.y - 0.1) / 0.3
            guard up >= 0, up < 1 else { return (0, 0, 0) }
            let core = middles(frame).reduce(0.0) { max($0, 1 - simd_length_squared(SIMD2(q.x, q.z) - $1) / (wide * wide * (1 - 0.6 * up))) }
            return (0.2 * core, core * (1 - 0.4 * up), burns ? min(1, 2 * core) : 0)
        }
    }

    private func medium(_ bake: VolumeBake, detail: Double = 1, kind: SceneVolume.Kind = .fire) throws -> VolumeMedium {
        var look = VolumeLook(for: kind)
        look.flameDetail = detail
        let volume = EvaluatedVolume(objectID: ObjectID(), world: matrix_identity_double4x4, volume: SceneVolume(kind: kind, size: [1.8, 2.6, 1.8], look: look), bake: bake)
        return try XCTUnwrap(volume.medium(origin: .zero))
    }

    func testASmallFlameHasItsFootWhereItBegins() throws {
        let foot = try medium(bake(wide: 0.045) { _ in [[0.6, 0.4]] }).foot
        XCTAssertEqual(foot.x, 0.6, accuracy: 0.02)
        XCTAssertEqual(foot.y, 0.1, accuracy: 0.03)
        XCTAssertEqual(foot.z, 0.4, accuracy: 0.02)
        XCTAssertGreaterThan(foot.w, 0.5, "Its radius, counted in tongues.")
        XCTAssertLessThan(foot.w, VolumeFoot.widest)
    }

    func testOtherFiresKeepTheirEdge() throws {
        XCTAssertEqual(try medium(bake(wide: 0.3) { _ in [[0.5, 0.5]] }).foot, .zero, "A campfire.")
        XCTAssertEqual(try medium(bake(wide: 0.045) { _ in [[0.3, 0.5], [0.7, 0.5]] }).foot, .zero, "Two candles in one box.")
        XCTAssertEqual(try medium(bake(wide: 0.045) { [[0.2 + 0.2 * Double($0), 0.5]] }).foot, .zero, "A torch that is carried about.")
        XCTAssertEqual(try medium(bake(wide: 0.045) { _ in [[0.5, 0.5]] }, detail: 0).foot, .zero, "Without tongues there is no comb.")
        XCTAssertEqual(try medium(bake(wide: 0.045, burns: false) { _ in [[0.5, 0.5]] }, kind: .smoke).foot, .zero, "Smoke.")
    }

    func testTheFootIsNarrowAtTheBottomAndWidestALittleAbove() throws {
        let v = try medium(bake(wide: 0.045) { _ in [[0.5, 0.5]] })
        /// How far from the middle half of the flame is left, in tongues.
        func reach(_ height: Float) -> Float {
            let y = v.foot.y + height * v.foot.w * 1.3 / (v.noiseScale.y * 6.6)
            return (0..<400).map { Float($0) * 0.02 }.last { CPUVolumeTracer.rim(v, [v.foot.x + $0 / v.noiseScale.x, y, v.foot.z]) > 0.5 } ?? 0
        }
        XCTAssertLessThan(reach(0.05), 0.6 * reach(1))
        XCTAssertLessThan(reach(0.4), reach(1))
        XCTAssertGreaterThan(reach(1), 0.8 * v.foot.w)
        XCTAssertGreaterThan(reach(2), 2 * reach(1), "Further up nothing holds the flame together.")
        for step in 0..<40 where step > 0 { XCTAssertGreaterThanOrEqual(reach(Float(step) * 0.05), reach(Float(step - 1) * 0.05) - 0.021, "No step in its outline.") }
    }

    func testTonguesAreEvenAtTheFootAndFreeAbove() throws {
        let small = try medium(bake(wide: 0.045) { _ in [[0.5, 0.5]] })
        var plain = small
        plain.foot = .zero
        func spread(_ v: VolumeMedium, _ height: Float) -> Float {
            let y = small.foot.y + height * small.foot.w * 1.3 / (small.noiseScale.y * 6.6)
            let gaps = (0..<200).map { CPUVolumeTracer.gaps(v, [0.4 + Float($0) * 0.001, y, 0.5]).y }
            return (gaps.max() ?? 0) - (gaps.min() ?? 0)
        }
        XCTAssertGreaterThan(spread(plain, 0.1), 0.05, "Without a foot there are tongues to even out.")
        XCTAssertLessThan(spread(small, 0.1), 0.35 * spread(plain, 0.1))
        XCTAssertGreaterThan(spread(plain, 1.5), 0.05, "There are tongues further up.")
        XCTAssertEqual(spread(small, 1.5), spread(plain, 1.5), accuracy: 1e-5)
    }
}
