import XCTest
import Foundation
import PolyCore
import PolyEvaluation

private struct ReplayProbe: SimulationSolver {
    struct State: Codable, Sendable, Equatable {
        var position = 0.0
        var velocity = 0.0
        var step = 0
        var payload = Data()
    }
    var firstChange = Int.max
    var seed: UInt64 = 17
    var reversed = false
    var bytes = 0
    var identity: SimulationIdentity {
        .init(solver: "test.gravity", seed: seed, topology: "particle", settings: "gravity/\(bytes)")
    }

    func dependencies(at frame: Int) -> [SimulationDependency] {
        let entries: [SimulationDependency] = [.init(id:"gravity",digest:"-9.81"),
            .init(id:"collider",digest: frame >= firstChange ? "moved" : "rest")]
        return reversed ? Array(entries.reversed()) : entries
    }

    func initialState() -> State { State(payload: Data(repeating: 76, count: bytes)) }
    func step(_ state: inout State, clock: SimulationClock) throws {
        guard clock.frame == state.step + 1, clock.seed == seed else { throw SimulationCacheError("Bad clock") }
        for _ in 0..<clock.substeps {
            let a = clock.frame >= firstChange ? 2.0 : -9.81
            state.position += (state.velocity + 0.5 * a * clock.dt) * clock.dt
            state.velocity += a * clock.dt
        }
        state.step += 1
    }
}

final class SimulationCacheTests: XCTestCase {
    private func directory() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testDependencyPrefixAndIndependentRead() throws {
        let root = try directory()
        let settings = SimulationBakeOptions(fps: 24_000 / 1001.0,substeps: 4,timeScale: 0.5,checkpointInterval: 10)
        let cache = try SimulationCache(directory: root)
        let replay = ReplayProbe()
        let original = try cache.bake(replay,through: 240,options: settings)
        XCTAssertEqual(original.statistics.computedFrames,241)
        let t = 240 * 0.5 / settings.fps
        XCTAssertEqual(original.state.position,-4.905*t*t,accuracy:1e-8)
        let old = try XCTUnwrap(cache.inspect())
        let second = try SimulationCache(directory: root)
        XCTAssertEqual(try second.read(ReplayProbe(reversed: true),frame:240,options:settings),original.state)
        let changed = ReplayProbe(firstChange: 119)
        XCTAssertThrowsError(try second.read(changed,frame: 240,options:settings))
        XCTAssertEqual(try second.read(changed,frame:118,options:settings).step,118)
        let recomputed = try second.bake(changed,through:240,options:settings)
        XCTAssertEqual(recomputed.statistics.invalidatedFrom,119)
        XCTAssertEqual(recomputed.statistics.restoredFrame,118)
        XCTAssertEqual(recomputed.statistics.computedFrames,122)
        XCTAssertEqual(try XCTUnwrap(second.inspect()).chunks.prefix(119),old.chunks.prefix(119))
        var reference = changed.initialState()
        for f in 1...240 {
            try changed.step(&reference,clock: .init(frame:f,fps:settings.fps,substeps:4,timeScale:0.5,seed:17))
        }
        XCTAssertEqual(recomputed.state,reference)
        XCTAssertThrowsError(try second.read(changed,frame:240))
        XCTAssertThrowsError(try second.read(ReplayProbe(seed:29),frame:240,options:settings))
        try second.invalidate(from:119)
        XCTAssertEqual(try second.inspect()?.chunks.last?.frame,118)
        XCTAssertThrowsError(try second.read(changed,frame:119,options:settings))
    }

    func testCorruptFrameRecoveryAndCancellation() throws {
        let root = try directory()
        let cache = try SimulationCache(directory: root)
        let probe = ReplayProbe()
        var stop = false
        XCTAssertThrowsError(try cache.bake(probe,through: 36,cancelled:{ stop }) { step in
            if step.frame == 17 { stop = true }
        }) { XCTAssertTrue($0 is CancellationError) }
        XCTAssertEqual(try cache.read(probe,frame:17).step,17)
        XCTAssertThrowsError(try cache.read(probe,frame:18))
        let complete = try cache.bake(probe,through:36)
        XCTAssertEqual(complete.statistics.restoredFrame,17)
        let chunk = try XCTUnwrap(cache.inspect()?.chunks[7])
        try Data(repeating: 65,count:chunk.byteCount).write(to: root.appending(path:chunk.filename))
        XCTAssertThrowsError(try cache.read(probe,frame:7))
        XCTAssertEqual(try cache.read(probe,frame:36),complete.state)
        let repaired = try cache.bake(probe,through:36)
        XCTAssertEqual(repaired.statistics.invalidatedFrom,7)
        XCTAssertEqual(repaired.statistics.restoredFrame,6)
        XCTAssertEqual(repaired.state,complete.state)
        XCTAssertEqual(try cache.inspect()?.chunks[7],chunk)
    }

    func testQuotaCheckpointEvictionAndSafeClear() throws {
        let root = try directory()
        let other = root.appending(path:"important.txt")
        try Data([1,2,3]).write(to: other)
        let broker = ResourceBroker()
        let cache = try SimulationCache(directory: root,diskQuotaBytes: 6500,resourceBroker:broker)
        let probe = ReplayProbe(bytes:1024)
        let result = try cache.bake(probe,through:25)
        XCTAssertGreaterThan(result.statistics.evictedFrames,0)
        let index = try XCTUnwrap(cache.inspect())
        XCTAssertEqual(index.chunks.last?.frame,25)
        XCTAssertTrue(index.chunks.contains { $0.isCheckpoint })
        let bytes = try FileManager.default.contentsOfDirectory(at: root,includingPropertiesForKeys:nil)
            .filter { $0.lastPathComponent.hasPrefix("simulation-") }
            .reduce(0) { try $0 + Data(contentsOf:$1).count }
        XCTAssertEqual(result.statistics.diskBytes,bytes)
        XCTAssertLessThanOrEqual(bytes,cache.diskQuotaBytes)
        XCTAssertThrowsError(try cache.read(probe,frame:1))
        XCTAssertEqual(try cache.read(probe,frame:25),result.state)
        let smaller = try SimulationCache(directory: root,diskQuotaBytes: 2400,resourceBroker:broker)
        let resized = try smaller.bake(probe,through:25)
        XCTAssertEqual(resized.statistics.computedFrames,0)
        XCTAssertLessThanOrEqual(resized.statistics.diskBytes,2400)
        XCTAssertGreaterThan(resized.statistics.evictedFrames,0)
        XCTAssertEqual(try smaller.read(probe,frame:25),result.state)
        XCTAssertEqual(try cache.bake(probe,through:1).state.step,1)
        XCTAssertEqual(broker.snapshot.activeLeases,0)
        try cache.clear()
        XCTAssertEqual(try Data(contentsOf: other),Data([1,2,3]))
        XCTAssertNil(try cache.inspect())
        let tiny = try SimulationCache(directory:root,diskQuotaBytes:16)
        XCTAssertThrowsError(try tiny.bake(probe,through:1))
        XCTAssertNil(try tiny.inspect())
    }

    func testGeometrySimulationZoneRestoresExactState() throws {
        let cache = try SimulationCache(directory:directory())
        let program = GeometryFieldProgram.growingForest()
        let mesh = MeshHandle.cube()
        let solver = try GeometryZoneSolver(program:program,mesh:mesh)
        _ = try cache.bake(solver,through:6)
        let resumed = try cache.bake(solver,through:15)
        let reference = try GeometryFieldInterpreter.evaluate(program,mesh:mesh,frame:15)
        XCTAssertEqual(resumed.statistics.restoredFrame,6)
        XCTAssertEqual(resumed.state,reference.checkpoint)
        XCTAssertEqual(try solver.result(at:resumed.state).scale,reference.scale)
        let changed = try GeometryZoneSolver(program:.growingForest(seed:99),mesh:mesh)
        XCTAssertThrowsError(try cache.read(changed,frame:15))
    }

    func testClockLeaseContentionAndMalformedManifest() throws {
        XCTAssertThrowsError(try SimulationClock(frame:1,fps:0))
        XCTAssertThrowsError(try SimulationClock(frame:1,substeps:Int.min))
        XCTAssertThrowsError(try SimulationClock(frame:1,timeScale:.infinity))
        let root = try directory()
        let one = try SimulationCache(directory:root)
        let two = try SimulationCache(directory:root)
        var busy = false
        _ = try one.bake(ReplayProbe(),through:2, progress: { value in
            if value.frame == 1 {
                do { try two.clear() } catch { busy = true }
            }
        })
        XCTAssertTrue(busy)
        try Data("{}".utf8).write(to: root.appending(path:"simulation-v1.json"))
        XCTAssertThrowsError(try two.bake(ReplayProbe(),through:2))
        try two.clear()
        XCTAssertNil(try one.inspect())
        let broker = ResourceBroker(limits:.init(cpuScratchBytes:1<<20,cacheFileBytes:8))
        let limited = try SimulationCache(directory:root,resourceBroker:broker)
        XCTAssertThrowsError(try limited.bake(ReplayProbe(),through:1)) { XCTAssertTrue($0 is ResourceRefusal) }
        XCTAssertEqual(broker.snapshot.activeLeases,0)
    }
}

extension SimulationCacheTests {
    func testTimelineCannotCrossSolverBoundaries() throws {
        let root = try directory()
        let cache = try SimulationCache(directory:root)
        let snapshot = DocumentSnapshot.makeDefault()
        let ids = snapshot.objectOrder.filter { snapshot.objects[$0]?.kind.meshData != nil }
        let rigid = try SolidSolver(snapshot:snapshot,objectIDs:ids,mode:.rigid)
        let settings = SimulationBakeOptions(substeps:2)
        let baked = try cache.bake(rigid,through:5,options:settings)
        XCTAssertEqual(try cache.read(rigid,frame:5,options:settings),baked.state)
        let liquid = try FluidSimulation(settings:.tank(resolution:8))
        XCTAssertThrowsError(try cache.read(liquid,frame:5,options:settings))
        let water = try cache.bake(liquid,through:7,options:settings)
        XCTAssertEqual(water.statistics.invalidatedFrom,0)
        let reopened = try SimulationCache(directory:root)
        XCTAssertEqual(try reopened.read(liquid,frame:7,options:settings),water.state)
        XCTAssertThrowsError(try reopened.read(rigid,frame:5,options:settings))
        let smoke = try FluidSimulation(settings:.plume(resolution:8))
        let plume = try reopened.bake(smoke,through:7,options:settings)
        XCTAssertNil(plume.statistics.restoredFrame)
        XCTAssertEqual(try cache.read(smoke,frame:7,options:settings),plume.state)
        XCTAssertThrowsError(try cache.read(liquid,frame:7,options:settings))
    }
}
