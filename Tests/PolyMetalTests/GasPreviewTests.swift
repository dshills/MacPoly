import Foundation
import PolyEvaluation
import PolyMetal
import XCTest

final class GasPreviewTests: XCTestCase {
    func testNoiseReachesLinearPreviewAndIsReproducible() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: url) }
        let base = try SimulationCache(directory: url)
        let gas = try FluidSimulation(settings: .plume(resolution: 8))
        _ = try base.bake(gas, through: 4)
        let smooth = try GasDetailBake(base: base, fluid: gas, settings: .init(strength: 0))
        let baseline = try smooth.bake(through: 4).state.volume().preview(width: 64, height: 64)
        let detail = try GasDetailBake(base: base, fluid: gas)
        let result = try detail.bake(through: 4).state.volume().preview(width: 64, height: 64)
        XCTAssertEqual(try detail.read(frame: 4).volume().preview(width: 64, height: 64),result)
        guard case .float(let alpha) = result.channels["ViewLayer.Combined.A"],
              case .float(let original) = baseline.channels["ViewLayer.Combined.A"] else {
            return XCTFail("Missing noise alpha.")
        }
        XCTAssertNotEqual(alpha,original)
        XCTAssertGreaterThan(alpha.max() ?? 0, 0)
        XCTAssertEqual(result.metadata["macpoly/workingSpace"],"Linear Rec.709")
    }
}
