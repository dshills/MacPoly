import XCTest
import simd
@testable import PolyMetal

final class SelectionRibbonTests: XCTestCase {
    private let height: Float = 1000, scale: Float = 1.5
    private var lens: simd_float4x4 {
        simd_float4x4(columns: (SIMD4(scale, 0, 0, 0), SIMD4(0, scale, 0, 0), SIMD4(0, 0, -1, -1), SIMD4(0, 0, -0.1, 0)))
    }
    private let orange = SIMD4<Float>(1, 0.6, 0, 1)

    private func points(_ position: SIMD4<Float>, _ matrix: simd_float4x4) -> SIMD2<Float> {
        let clip = matrix * SIMD4(position.x, position.y, position.z, 1)
        return SIMD2(clip.x, clip.y) / clip.w * height / 2
    }

    func testRibbonHasTheSameWidthNearAndFar() {
        let ribbon = SelectionRibbon(viewProjection: lens, verticalScale: scale, heightInPoints: height)
        let edge = SelectionRibbon.Edge(from: SIMD3(-0.2, 0.3, -2), to: SIMD3(1, -0.4, -30), color: orange)
        let solid = ribbon.triangles([edge]).filter { $0.color == orange }.map { points($0.position, lens) }
        let a = points(SIMD4(edge.from, 1), lens), b = points(SIMD4(edge.to, 1), lens), along = simd_normalize(b - a)
        let away = solid.map { simd_dot($0 - a, SIMD2(-along.y, along.x)) }
        XCTAssertEqual(away.min()!, -SelectionRibbon.width / 2, accuracy: 0.05)
        XCTAssertEqual(away.max()!, SelectionRibbon.width / 2, accuracy: 0.05)
    }

    func testRibbonWorksWithoutPerspectiveAndPastTheEye() {
        let flat = simd_float4x4(diagonal: SIMD4(scale, scale, -0.01, 1))
        let ribbon = SelectionRibbon(viewProjection: flat, verticalScale: scale, heightInPoints: height, forward: SIMD3(0, 0, -1))
        let level = ribbon.triangles([.init(from: SIMD3(-0.3, 0, -5), to: SIMD3(0.3, 0, -5), color: orange)]).filter { $0.color == orange }
        XCTAssertEqual(level.map { points($0.position, flat).y }.max()!, SelectionRibbon.width / 2, accuracy: 0.01)

        let deep = SelectionRibbon(viewProjection: lens, verticalScale: scale, heightInPoints: height)
        let crossing = deep.triangles([.init(from: SIMD3(0.1, 0, 3), to: SIMD3(0.4, 0.2, -3), color: orange)])
        XCTAssertFalse(crossing.isEmpty)
        XCTAssertTrue(crossing.allSatisfy { (lens * SIMD4($0.position.x, $0.position.y, $0.position.z, 1)).w > 0 })
        XCTAssertTrue(deep.triangles([.init(from: SIMD3(0, 0, 3), to: SIMD3(1, 0, 4), color: orange)]).isEmpty)
    }

    func testAxesAreThinnerThanASelection() {
        var ribbon = SelectionRibbon(viewProjection: lens, verticalScale: scale, heightInPoints: height)
        (ribbon.width, ribbon.border) = (1.5, 0.75)
        let level = ribbon.triangles([.init(from: SIMD3(-0.3, 0, -5), to: SIMD3(0.3, 0, -5), color: orange)])
        XCTAssertEqual(level.filter { $0.color == orange }.map { points($0.position, lens).y }.max()!, 0.75, accuracy: 0.01)
        XCTAssertEqual(level.map { points($0.position, lens).y }.max()!, 0.75 + 0.75 + SelectionRibbon.soft, accuracy: 0.01)
        XCTAssertEqual(Set(SceneRenderEncoder.axisEdges(cameraPos: .zero).map(\.color)).count, 5, "each half has a color of its own")
    }

    func testNeighborsShareOneOutline() {
        let sides = SelectionRibbon.outline(of: [[1, 2, 3, 4], [2, 5, 6, 3]])
        XCTAssertEqual(sides.count, 6)
        XCTAssertFalse(sides.contains(SIMD2(2, 3)))
    }

    func testHugeSelectionsStayQuick() {
        let ribbon = SelectionRibbon(viewProjection: lens, verticalScale: scale, heightInPoints: height)
        let edge = SelectionRibbon.Edge(from: SIMD3(0, 0, -2), to: SIMD3(1, 0, -3), color: orange)
        XCTAssertEqual(ribbon.triangles(Array(repeating: edge, count: 10)).count, 360)
        XCTAssertEqual(ribbon.triangles(Array(repeating: edge, count: SelectionRibbon.borderLimit + 1)).count, 6 * (SelectionRibbon.borderLimit + 1))
        XCTAssertTrue(ribbon.triangles(Array(repeating: edge, count: SelectionRibbon.limit + 1)).isEmpty)
    }
}
