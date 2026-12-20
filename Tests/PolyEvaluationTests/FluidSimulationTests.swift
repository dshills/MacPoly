import simd
import Foundation
import PolyCore
import PolyEvaluation
import XCTest

final class FluidSimulationTests: XCTestCase {
    func testConservativeTankAndMovingObstacle() throws {
        let settings = FluidSettings.tank(resolution: 10)
        let solver = try FluidSimulation(settings: settings)
        var state = try solver.initialState()
        let initial = state
        for i in 1...12 {
            try solver.step(&state, clock: SimulationClock(frame: i))
            XCTAssertEqual(state.metrics.liquidVolumeM3, initial.metrics.liquidVolumeM3, accuracy: 0.00001)
            XCTAssertTrue(state.metrics.maxDivergence.isFinite)
        }
        XCTAssertGreaterThan(state.metrics.maxSpeed, 0)
        XCTAssertNotEqual(try state.volume().grids["density"], try initial.volume().grids["density"])
        XCTAssertGreaterThan(try state.surfaceMesh().signedVolume, 0)
        let field = try state.volume()
        let density = try field.scalar("density")
        let c = settings.colliderCenter(at: 12)
        let n = settings.resolution
        for i in density.indices {
            let pos = (SIMD3<Double>(Double(i%n),Double(i/n%n),Double(i/(n*n))) + 0.5) / Double(n)
            if simd_distance(c, pos) < settings.colliderRadius { XCTAssertEqual(density[i], 0) }
            XCTAssertTrue((0...1).contains(density[i]))
        }
    }

    func testHeatBurnBuoyancyAndSparseRoundTrip() throws {
        let solver = try FluidSimulation(settings: .plume(resolution: 12))
        var state = try solver.initialState()
        let initial = state.metrics.smokeCentroidY
        for i in 1...20 { try solver.step(&state, clock: SimulationClock(frame: i)) }
        XCTAssertGreaterThan(state.metrics.smokeCentroidY, initial)
        let volume = try state.volume()
        XCTAssertGreaterThan(try volume.scalar("temperature").max() ?? 0, 0)
        XCTAssertGreaterThan(try volume.scalar("flame").max() ?? 0, 0)
        XCTAssertEqual(volume.grids["velocity"]?.components, 3)
        XCTAssertEqual(volume.origin.y, 1.0/12, accuracy: 1e-12)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString+".mpvolume")
        defer { try? FileManager.default.removeItem(at: file) }
        try volume.write(to: file)
        XCTAssertEqual(try SparseVolume.read(from: file), volume)
        var invalid = volume
        invalid.grids["density"]?.indices[0] = -1
        XCTAssertThrowsError(try invalid.write(to: file))
        XCTAssertThrowsError(try invalid.scalar("density"))
        XCTAssertEqual(try SparseVolume.read(from: file), volume)
    }

    func testSourceDrainBudgetAndTransactionalFailure() throws {
        var settings = FluidSettings.tank(resolution: 8)
        settings.collider = []
        settings.source = .init(center: SIMD3(0.5, 0.8, 0.5), radius: 0.2, rate: 4)
        let source = try FluidSimulation(settings: settings)
        var inFlow = try source.initialState()
        let initial = inFlow.metrics.liquidVolumeM3
        try source.step(&inFlow, clock: SimulationClock(frame: 1))
        XCTAssertGreaterThan(inFlow.metrics.liquidVolumeM3, initial)
        settings.source = nil
        settings.outflow = .init(center: SIMD3(0.5, 0.2, 0.5), radius: 0.2, rate: 4)
        let drain = try FluidSimulation(settings: settings)
        var outFlow = try drain.initialState()
        try drain.step(&outFlow, clock: SimulationClock(frame: 1))
        XCTAssertLessThan(outFlow.metrics.liquidVolumeM3, initial)
        let old = outFlow
        XCTAssertThrowsError(try drain.step(&outFlow, clock: SimulationClock(frame: 3)))
        XCTAssertEqual(outFlow, old)
        let limited = try FluidSimulation(settings: settings, resourceBroker: ResourceBroker(limits: .init(cpuScratchBytes: 1)))
        XCTAssertThrowsError(try limited.initialState())
        XCTAssertThrowsError(try FluidSimulation(settings: .tank(resolution: 0)))
    }

    func testColliderRevisionReusesOnlyUnaffectedFrames() throws {
        var settings = FluidSettings.tank(resolution: 8)
        settings.collider[1].frame = 3
        settings.collider[2].frame = 7
        let original = try FluidSimulation(settings: settings)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let cache = try SimulationCache(directory: directory)
        let first = try cache.bake(original, through: 7)
        XCTAssertEqual(try cache.read(original, frame: 7), first.state)
        settings.collider[2].center.z += 0.15
        let changed = try FluidSimulation(settings: settings)
        XCTAssertThrowsError(try cache.read(changed, frame: 4))
        XCTAssertEqual(try cache.read(changed, frame: 3).settings, settings)
        let revision = try cache.bake(changed, through: 7)
        XCTAssertEqual(revision.statistics.invalidatedFrom, 4)
        XCTAssertNotEqual(revision.state.metrics, first.state.metrics)
    }
}
