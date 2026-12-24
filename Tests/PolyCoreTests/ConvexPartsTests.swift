@testable import PolyCore
import XCTest
import simd

final class ConvexPartsTests: XCTestCase {
    private struct Solid {
        var points = [SIMD3<Double>](), triangles = [SIMD3<Int>]()

        /// One closed skin around the solid cells of a grid.
        init(_ xs: [Double], _ ys: [Double], _ zs: [Double], where solid: (SIMD3<Double>) -> Bool) {
            func filled(_ i: Int, _ j: Int, _ k: Int) -> Bool {
                i >= 0 && j >= 0 && k >= 0 && i < xs.count - 1 && j < ys.count - 1 && k < zs.count - 1
                    && solid([(xs[i] + xs[i + 1]) / 2, (ys[j] + ys[j + 1]) / 2, (zs[k] + zs[k + 1]) / 2])
            }
            let sides: [(SIMD3<Int>, [Int])] = [([-1, 0, 0], [0, 4, 6, 2]), ([1, 0, 0], [1, 3, 7, 5]), ([0, -1, 0], [0, 1, 5, 4]),
                                                ([0, 1, 0], [2, 6, 7, 3]), ([0, 0, -1], [0, 2, 3, 1]), ([0, 0, 1], [4, 5, 7, 6])]
            for i in 0..<xs.count - 1 { for j in 0..<ys.count - 1 { for k in 0..<zs.count - 1 where filled(i, j, k) {
                for (step, ring) in sides where !filled(i + step.x, j + step.y, k + step.z) {
                    let n = points.count
                    points += ring.map { [xs[i + $0 & 1], ys[j + ($0 >> 1) & 1], zs[k + ($0 >> 2) & 1]] }
                    triangles += [[n, n + 1, n + 2], [n, n + 2, n + 3]]
                }
            } } }
        }

        func turned() -> Solid {
            var copy = self
            let q = simd_quatd(angle: 0.6, axis: simd_normalize([0.3, 1, 0.2]))
            copy.points = points.map(q.act)
            return copy
        }

        func parts(_ options: ConvexParts.Options = .init()) throws -> ConvexParts { try ConvexParts(points: points, triangles: triangles, options: options) }
    }

    private static let turn = simd_quatd(angle: 0.6, axis: simd_normalize([0.3, 1, 0.2]))

    private func holds(_ parts: ConvexParts, _ p: SIMD3<Double>, slack: Double = 1e-9) -> Bool {
        parts.hulls.contains { ConvexParts.Part.planes($0).allSatisfy { $0.distance(p) <= slack } }
    }

    private let doorway = Solid([-1.5, -0.5, 0.5, 1.5], [0, 2, 3], [-0.2, 0.2]) { $0.y > 2 || abs($0.x) > 0.5 }

    func testABoxIsOneHullAndADoorwayThree() throws {
        let box = try Solid([0, 1], [0, 2], [0, 3]) { _ in true }.parts()
        XCTAssertEqual(box.hulls.count, 1)
        XCTAssertEqual(box.blocked, 0)
        for solid in [doorway, doorway.turned()] {
            let parts = try solid.parts()
            XCTAssertEqual(parts.hulls.count, 3)
            XCTAssertEqual(parts.hulls.reduce(0) { $0 + $1.volume }, 2.8, accuracy: 1e-6, "exactly the solid part")
        }
        let parts = try doorway.parts()
        for x in stride(from: -0.45, through: 0.45, by: 0.1) { for y in stride(from: 0.05, to: 2, by: 0.1) {
            XCTAssertFalse(holds(parts, [x, y, 0]), "the way through is blocked at \(x), \(y)")
        } }
    }

    func testStairsBecomeBlocksWithoutLosingACorner() throws {
        let steps = (0...8).map(Double.init)
        let stairs = Solid(steps.map { $0 * 0.3 }, steps.map { $0 * 0.2 }, [0, 1]) { $0.y < (($0.x / 0.3).rounded(.down) + 1) * 0.2 }
        let parts = try stairs.parts()
        XCTAssertLessThanOrEqual(parts.hulls.count, 9)
        XCTAssertEqual(parts.hulls.reduce(0) { $0 + $1.volume }, 2.16, accuracy: 0.02)
        for p in stairs.points { XCTAssertTrue(holds(parts, p, slack: 1e-7)) }
    }

    func testAHutCanBeEnteredFromItsDoorOnly() throws {
        let hut = Solid([-2, -1.8, -0.5, 0.5, 1.8, 2], [0, 2, 2.8, 3], [-2, -1.8, 1.8, 2]) { p in
            p.y > 2.8 || abs(p.x) > 1.8 || p.z < -1.8 || (p.z > 1.8 && !(abs(p.x) < 0.5 && p.y < 2))
        }
        for (solid, place) in [(hut, { $0 }), (hut.turned(), { Self.turn.act($0) })] as [(Solid, (SIMD3<Double>) -> SIMD3<Double>)] {
            let parts = try solid.parts()
            XCTAssertLessThanOrEqual(parts.hulls.count, 10)
            for z in stride(from: -1.6, through: 2.4, by: 0.2) { XCTAssertFalse(holds(parts, place([0, 1, z])), "blocked at \(z)") }
            for p in [[1.9, 1, 0], [-1.9, 1, 0], [0, 1, -1.9], [1, 1, 1.9], [0, 2.9, 0], [0, 2.4, 1.9]] as [SIMD3<Double>] {
                XCTAssertTrue(holds(parts, place(p), slack: 1e-7), "a wall is missing at \(p)")
            }
        }
    }

    func testARingStaysOpenAndInsideOutMeshesWorkToo() throws {
        func ring(_ flipped: Bool) -> Solid {
            var solid = Solid([], [], []) { _ in false }
            let around = 48, across = 16
            for i in 0..<around { for j in 0..<across {
                let a = 2 * Double.pi * Double(i) / Double(around), b = 2 * Double.pi * Double(j) / Double(across), r = 1 + 0.2 * cos(b)
                solid.points.append([r * cos(a), 0.2 * sin(b), r * sin(a)])
                let c = (i + 1) % around, d = (j + 1) % across
                let ids = [i * across + j, i * across + d, c * across + d, c * across + j]
                solid.triangles += flipped ? [[ids[0], ids[2], ids[1]], [ids[0], ids[3], ids[2]]] : [[ids[0], ids[1], ids[2]], [ids[0], ids[2], ids[3]]]
            } }
            return solid
        }
        for flipped in [false, true] {
            let parts = try ring(flipped).parts()
            XCTAssertLessThan(parts.blocked, 0.1)
            for r in [0, 0.3, 0.6] { for a in stride(from: 0.0, to: 6.2, by: 0.3) { XCTAssertFalse(holds(parts, [r * cos(a), 0, r * sin(a)])) } }
        }
    }

    func testTheLimitHoldsAndTheResultRepeats() throws {
        for limit in [1, 2, 5] { XCTAssertLessThanOrEqual(try doorway.parts(.init(limit: limit)).hulls.count, limit) }
        XCTAssertEqual(try doorway.turned().parts().hulls, try doorway.turned().parts().hulls)
        XCTAssertThrowsError(try doorway.parts(.init(limit: 0)))
        XCTAssertThrowsError(try ConvexParts(points: [.zero, [1, 0, 0]], triangles: []))
        XCTAssertThrowsError(try ConvexParts(points: [.zero, [1, 0, 0], [0, 1, 0]], triangles: [[0, 1, 3]]))
    }

    func testAFlatSheetGetsAThinHull() throws {
        let sheet = try ConvexParts(points: [[0, 0, 0], [1, 0, 0], [1, 0, 1], [0, 0, 1]], triangles: [[0, 2, 1], [0, 3, 2]])
        XCTAssertEqual(sheet.hulls.count, 1)
        XCTAssertEqual(sheet.hulls[0].volume, 0.001, accuracy: 1e-6)
    }

    func testHullsGrowAroundTheFinerShape() throws {
        let parts = try ConvexParts(points: doorway.points, triangles: doorway.triangles, covering: [[0, 3.05, 0], [1, 1, 0]])
        XCTAssertTrue(holds(parts, [0, 3.05, 0], slack: 1e-7))
        XCTAssertFalse(holds(parts, [0, 1, 0]))
    }
}
