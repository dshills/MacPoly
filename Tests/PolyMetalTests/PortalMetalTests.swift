import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest

final class PortalMetalTests: XCTestCase {
    func testMetalRoutesThroughPortalsAndStopsLoops() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware path tracing is unavailable.")
        }
        let renderer = try MetalPathTracer(device: device)
        try RayPortalFixture.compare { scene in
            var tile: PathTraceTile?
            _ = try renderer.renderTiles(packet: RayPortalFixture.packet(scene),
                settings: RayPortalFixture.settings, plan: RayPortalFixture.plan) { tile = $0 }
            return try XCTUnwrap(tile)
        }
    }
}
