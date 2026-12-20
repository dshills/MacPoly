import Foundation
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

final class RayPortalTests: XCTestCase {
    private typealias Fixture = RayPortalFixture

    private func render(_ doc: DocumentSnapshot, plan: PathTraceTilePlan = Fixture.plan,
                        checkpoint: URL? = nil) throws -> (PathTraceTile,PathTraceTileMetrics) {
        var result: PathTraceTile?
        let metrics = try CPUPathTracer().renderTiles(packet: Fixture.packet(doc), settings: Fixture.settings,
            plan: plan, checkpointDirectory: checkpoint) { result = $0 }
        return (try XCTUnwrap(result),metrics)
    }

    func testCPURoutesThroughPortalsAndStopsLoops() throws {
        try Fixture.compare { try render($0).0 }
    }

    func testCropResumeAndRedirection() throws {
        let sample = try XCTUnwrap(try Fixture.reference().cases.first { $0.name == "fixed" })
        var scene = try Fixture.scene(sample)
        let full = try render(scene).0
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: dir) }
        let plan = PathTraceTilePlan(width:32,height:32,tileSize:16,cropX:5,cropY:6,cropWidth:12,cropHeight:13,
                                     transparentBackground:true,sourceIdentity:"unchanged")
        let first = try render(scene,plan:plan,checkpoint:dir)
        XCTAssertEqual(first.1.resumedTiles,0)
        let crop = first.0.beauty
        XCTAssertTrue(crop.indices.allSatisfy { crop[$0] == full.beauty[($0/12+6)*32+5+$0%12] })
        let resumed = try render(scene,plan:plan,checkpoint:dir)
        XCTAssertEqual(resumed.1.resumedTiles,1)
        XCTAssertEqual(first.0.film(),resumed.0.film())
        let id = try XCTUnwrap(scene.materials.first { $0.value.name == "Portal" }?.key)
        scene.materials[id]?.shaderGraph = RayPortal.graph(scale: .zero, offset: [4,0,0], direction: [0,0,1])
        let edited = try render(scene,plan:plan,checkpoint:dir)
        XCTAssertEqual(edited.1.resumedTiles,0)
        XCTAssertNotEqual(edited.0.beauty,crop)
    }
}
