import Foundation
import PolyEvaluation
import PolyMetal
import XCTest

final class FluidPreviewTests: XCTestCase {
    func testRestoredPreviewIsLinearAndHasVisibleCoverage() throws {
        let solver = try FluidSimulation(settings: .plume(resolution: 8))
        var state = try solver.initialState()
        try solver.step(&state, clock: SimulationClock(frame: 1))
        let image = try state.preview(width: 64, height: 32)
        let replay = try solver.restore(solver.checkpoint(state))
        XCTAssertEqual(try replay.preview(width: 64, height: 32), image)
        guard case .float(let alpha) = image.channels["ViewLayer.Combined.A"] else { return XCTFail("Missing alpha.") }
        XCTAssertEqual(alpha[0], 0)
        XCTAssertGreaterThan(alpha.max() ?? 0, 0)
        XCTAssertEqual(image.metadata["macpoly/workingSpace"], "Linear Rec.709")
        XCTAssertThrowsError(try state.preview(width: 0, height: 32))
    }
}
