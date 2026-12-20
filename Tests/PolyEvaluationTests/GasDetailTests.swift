import Foundation
import PolyCore
import PolyEvaluation
import PolyGeometry
import XCTest

final class GasDetailTests: XCTestCase {
    private func makeBase(_ quota: Int = 64 << 20) throws -> SimulationCache {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return try SimulationCache(directory: url, diskQuotaBytes: quota)
    }

    func testQuarterMeterPerSecondCarriesThePriorSignalOneVoxel() throws {
        // A 1 m domain, 8³ MAC grid, 2× detail and dt = 0.25 s.
        let m = 16, count = m*m*m
        let prior = (0..<count).map { Float(($0 % 23)-11)/11 }
        var fine = [PGFluidCell](repeating: PGFluidCell(), count: count)
        var signal = [Float](repeating: 0, count: count)
        var gas = PGFluidCell()
        gas.density = 1
        gas.vx = 0.25
        let base = [PGFluidCell](repeating: gas, count: 512)
        var p = PGGasDetail()
        p.resolution = 8
        p.factor = 2
        p.cellSize = 0.125
        p.delta = 0.25
        p.wavelength = 2
        p.strength = 1
        p.renewal = 0
        for z in 0..<8 {
            XCTAssertEqual(pg_gas_detail_plane(base,base.count,prior,count,&fine,&signal,&p,Int32(z)),PG_OK)
        }
        var worst: Float = 0
        for i in 0..<count where i % m > 1 && i % m < m-2 {
            worst = max(worst,abs(signal[i]-prior[i-1]))
        }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertNotEqual(signal[5],prior[5])
        XCTAssertEqual(pg_gas_detail_plane(base,base.count,prior,count-1,&fine,&signal,&p,0),PG_ERR_INVALID_ARGUMENT)
        XCTAssertEqual(pg_gas_detail_plane(base,base.count,prior,count,&fine,&signal,&p,8),PG_ERR_INVALID_ARGUMENT)
    }

    func testModularBehaviorAndCoarseFieldConservation() throws {
        struct Probe: Decodable {
            struct Sample: Decodable {
                struct Grid: Decodable { let pitch: Double }
                let base, detail: Grid
            }
            struct Flags: Decodable, Equatable { let data, noise: Bool }
            let states: [Flags]
            let fields: [Sample]
            let baseUnchanged: Bool
        }
        let reference = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent().appendingPathComponent("Fixtures/Parity/GasDetail/reference.json")
        let oracle = try JSONDecoder().decode(Probe.self, from: Data(contentsOf: reference))
        let base = try makeBase()
        let fluid = try FluidSimulation(settings: .plume(resolution: 16))
        let detail = try GasDetailBake(base: base, fluid: fluid, settings: .init(strength: 1))
        let gas = try base.bake(fluid, through: 4).state.volume()
        let manifest = try base.inspect()
        var flags = [Probe.Flags]()
        func observed() throws -> Probe.Flags {
            try .init(data: base.inspect() != nil, noise: detail.cache.inspect() != nil)
        }
        flags.append(try observed())
        let baked = try detail.bake(through: 4)
        flags.append(try observed())
        XCTAssertEqual(baked.statistics.computedFrames, 5)
        let high = try baked.state.volume()
        let last = try XCTUnwrap(oracle.fields.last)
        XCTAssertEqual(last.base.pitch, gas.spacing)
        XCTAssertEqual(last.detail.pitch, high.spacing)
        XCTAssertEqual(high.resolution, 2*gas.resolution)
        XCTAssertEqual(high.origin - high.spacing*0.5, gas.origin - gas.spacing*0.5)
        XCTAssertEqual(high.grids["velocity"]?.components, 3)
        XCTAssertEqual(try detail.read(frame: 4), baked.state)
        let url = base.directory.appendingPathComponent("fine.mpvolume")
        try high.write(to: url)
        XCTAssertEqual(try SparseVolume.read(from: url), high)
        XCTAssertGreaterThan(try baked.state.surfaceMesh().signedVolume, 0)
        let n = gas.resolution, m = high.resolution
        var worst = 0.0, spread = 0.0
        for name in ["density","temperature","fuel","flame"] {
            let coarse = try gas.scalar(name), fine = try high.scalar(name)
            XCTAssertGreaterThanOrEqual(fine.min() ?? -1, 0)
            for index in coarse.indices {
                let x = index%n, y = index/n%n, z = index/(n*n)
                let lower = 2*(x+m*(y+m*z))
                let values = (0..<8).map { k -> Double in
                    let offset = k%2 + m*(k/2%2) + m*m*(k/4)
                    return Double(fine[lower+offset])
                }
                let expected = Double(coarse[index])
                let error = abs(values.reduce(0,+)/8 - expected) / max(1,expected)
                worst = max(worst,error)
                if name == "density" { spread = max(spread, values.max()! - values.min()!) }
            }
        }
        XCTAssertLessThan(worst, 1e-6)
        XCTAssertGreaterThan(spread, 0.05)
        print("Q26 gas detail maximum block variation \(spread) normalized scalar error \(worst)")
        try detail.cache.clear()
        flags.append(try observed())
        XCTAssertEqual(oracle.states, flags)
        XCTAssertTrue(oracle.baseUnchanged)
        XCTAssertEqual(try base.inspect(), manifest)
        XCTAssertEqual(try base.read(fluid, frame: 4).volume(), gas)
    }

    func testResumeNoiseEditAndMovingColliderInvalidation() throws {
        let base = try makeBase()
        var s = FluidSettings.plume(resolution: 8)
        s.colliderRadius = 0.09
        s.collider = [.init(frame: 0, center: [0.42,0.3,0.45]),
                      .init(frame: 3, center: [0.42,0.3,0.45]),
                      .init(frame: 6, center: [0.44,0.3,0.45])]
        let fluid = try FluidSimulation(settings: s)
        let control = GasDetailSettings(factor: 3, strength: 1.1, wavelength: 1.8, renewal: 2, seed: 51)
        let noise = try GasDetailBake(base: base, fluid: fluid, settings: control)
        XCTAssertThrowsError(try noise.bake(through: 6))
        _ = try base.bake(fluid, through: 6)
        let before = try base.inspect()
        var stop = false
        XCTAssertThrowsError(try noise.bake(through: 6, cancelled: { stop }, progress: { stop = $0.frame == 2 })) {
            XCTAssertTrue($0 is CancellationError)
        }
        XCTAssertEqual(try noise.cache.inspect()?.chunks.last?.frame,2)
        XCTAssertEqual(try base.cachedGasNoiseSettings(),control)
        let resumed = try noise.bake(through: 6)
        XCTAssertEqual(resumed.statistics.restoredFrame,2)
        XCTAssertEqual(resumed.statistics.computedFrames,4)
        try noise.cache.clear()
        XCTAssertThrowsError(try base.cachedGasNoiseSettings())
        XCTAssertEqual(try noise.bake(through: 6).state,resumed.state)
        XCTAssertEqual(try noise.bake(through: 6).statistics.computedFrames,0)
        XCTAssertThrowsError(try noise.read(frame: 6, options: .init(fps: 25)))
        let grid = try resumed.state.volume()
        let density = try grid.scalar("density")
        let m = grid.resolution
        let center = s.colliderCenter(at: 6)
        var covered = 0
        for i in density.indices {
            let pos = (SIMD3(Double(i%m),Double(i/m%m),Double(i/(m*m))) + 0.5)/Double(m)
            if (pos-center).length < s.colliderRadius {
                covered += 1
                XCTAssertEqual(density[i],0)
            }
        }
        XCTAssertGreaterThan(covered, 0)
        var revised = control
        revised.seed += 1
        let newNoise = try GasDetailBake(base: base, fluid: fluid, settings: revised)
        XCTAssertThrowsError(try newNoise.read(frame: 6))
        let changed = try newNoise.bake(through: 6)
        XCTAssertEqual(changed.statistics.invalidatedFrom,0)
        XCTAssertNotEqual(try changed.state.volume().scalar("density"), density)
        XCTAssertEqual(try base.inspect(),before)
        s.collider[2].center.x = 0.56
        let moved = try FluidSimulation(settings: s)
        let final = try GasDetailBake(base: base, fluid: moved, settings: revised)
        XCTAssertThrowsError(try final.read(frame: 6))
        XCTAssertThrowsError(try final.bake(through: 6))
        _ = try base.bake(moved, through: 6)
        XCTAssertThrowsError(try newNoise.read(frame: 6))
        let updated = try final.bake(through: 6)
        XCTAssertEqual(updated.statistics.restoredFrame,3)
        XCTAssertEqual(updated.statistics.invalidatedFrom,4)
        try final.cache.clear()
        XCTAssertEqual(try final.bake(through: 6).state,updated.state)
    }

    func testInvalidGasBudgetAndDamagedCheckpoints() throws {
        let base = try makeBase()
        let gas = try FluidSimulation(settings: .plume(resolution: 8))
        XCTAssertThrowsError(try GasDetailBake(base: base, fluid: .init(settings: .tank())))
        XCTAssertThrowsError(try GasDetailBake(base: base, fluid: .init(settings: .plume(resolution: 49))))
        for invalid in [GasDetailSettings(factor: 1),.init(factor: Int.max),.init(strength: .nan),
                        .init(wavelength: 0),.init(renewal: -2)] {
            XCTAssertThrowsError(try GasDetailBake(base: base, fluid: gas, settings: invalid))
        }
        _ = try base.bake(gas, through: 4)
        let noise = try GasDetailBake(base: base, fluid: gas, settings: .init(factor: 4))
        let original = try noise.bake(through: 4)
        let frame = try XCTUnwrap(try noise.cache.inspect()?.chunks.last)
        try Data([1]).write(to: noise.cache.directory.appendingPathComponent(frame.filename))
        XCTAssertThrowsError(try noise.read(frame: 4))
        let recovered = try noise.bake(through: 4)
        XCTAssertEqual(recovered.statistics.invalidatedFrom,4)
        XCTAssertEqual(recovered.state,original.state)
        let source = try XCTUnwrap(try base.inspect()?.chunks[1])
        try Data([1]).write(to: base.directory.appendingPathComponent(source.filename))
        XCTAssertThrowsError(try noise.read(frame: 4))
        XCTAssertThrowsError(try noise.bake(through: 4))
        _ = try base.bake(gas, through: 4)
        XCTAssertEqual(try noise.read(frame: 4),original.state)
        let limited = try makeBase(64 << 10)
        let insufficient = try GasDetailBake(base: limited, fluid: gas)
        _ = try limited.bake(gas, through: 0)
        XCTAssertThrowsError(try insufficient.bake(through: 0))
        XCTAssertNoThrow(try limited.read(gas,frame: 0))
        _ = try limited.bake(gas, through: 5)
        XCTAssertThrowsError(try insufficient.bake(through: 5))
    }
}
