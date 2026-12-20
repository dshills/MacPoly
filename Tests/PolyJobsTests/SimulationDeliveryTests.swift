import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import XCTest
@testable import PolyJobs

final class SimulationDeliveryTests: XCTestCase {
    func testLiquidPlaybackPreservesTheAuthoredMeshIdentity() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = try SimulationCache(directory: root.appendingPathComponent("Water"))
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        let mesh = try XCTUnwrap(doc.objects[id]?.kind.meshData?.meshID)
        let settings = FluidSettings.tank(resolution: 12)
        _ = try cache.bake(FluidSimulation(settings: settings), through: 1)
        let recipe = SimulationDelivery(tracks: [.init(directory: "Water",
            source: .surface(object: id, settings: settings, smooth: true))])
        try JSONEncoder().encode(recipe).write(to: root.appendingPathComponent("water.json"))
        var shot = DeliveryShot(name: "Sea", start: 1, end: 1)
        shot.simulation = "water.json"
        let plan = DeliveryPlan(package: "Base.macpoly", generation: "Take", width: 64, height: 64,
                                shots: [shot], rate: try RationalRate(24))
        let files = DeliveryFiles(root: root, plan: plan)
        let composite = try DeliveryCompositing(files: files)
        let duplicate = SimulationDelivery(tracks: recipe.tracks + [
            .init(directory: "Duplicate", source: .surface(object: id, settings: settings, smooth: false))
        ])
        XCTAssertThrowsError(try duplicate.register(shot: shot, rate: plan.rate, include: files.input)) {
            XCTAssertTrue($0.localizedDescription.contains("single track"))
        }
        let result = try recipe.apply(frame: 1, to: doc, files: files, dependencies: composite.dependencies)
        XCTAssertEqual(result.meshes[mesh]?.meshID, mesh)
        XCTAssertNotEqual(result.meshes[mesh]?.faces.count, doc.meshes[mesh]?.faces.count)
        let saved = root.appendingPathComponent("Frame.macpoly")
        _ = try PackageWriter().write(snapshot: result, to: saved)
        XCTAssertEqual(try PackageReader().read(at: saved).snapshot.semanticHash(), result.semanticHash())
    }

    func testShotUsesOnlyMatchingSimulationFramesAndRefusesStaleResume() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let directory = root.appendingPathComponent("Track")
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = try SimulationCache(directory: directory)
        let doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        let package = root.appendingPathComponent("Base.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: package)
        let body = RigidBodyConfig(objectID: id, isStatic: true)
        let solver = try SolidSolver(snapshot: doc, objectIDs: [id], mode: .rigid, bodies: [body])
        _ = try cache.bake(solver, through: 4)
        let shift = ColliderKey(id, frame: 3, translation: [3,0,0])
        let recipe = SimulationDelivery(tracks: [.init(directory: "Track", source: .solid(mode: .rigid,
            objects: [id], settings: .init(), bodies: [body], keys: [shift]))])
        try JSONEncoder().encode(recipe).write(to: root.appendingPathComponent("bake.json"))
        var shot = DeliveryShot(name: "Keyed", start: 1, end: 4)
        shot.simulation = "bake.json"
        let plan = DeliveryPlan(package: "Base.macpoly", generation: "Take", width: 64, height: 64,
                                shots: [shot], rate: try RationalRate(24))
        let files = DeliveryFiles(root: root, plan: plan)
        let composite = try DeliveryCompositing(files: files)
        let prefix = try recipe.apply(frame: 2, to: doc, files: files, dependencies: composite.dependencies)
        XCTAssertEqual(prefix.objects[id]?.transform, doc.objects[id]?.transform)
        XCTAssertThrowsError(try recipe.apply(frame: 3, to: doc, files: files, dependencies: composite.dependencies))
        var finished = [Int]()
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, backend: MockFrameRenderBackend(),
                                                   progress: { task,_,_,_ in finished.append(task.frame) }))
        XCTAssertEqual(finished, [1,2])
        let revised = try SolidSolver(snapshot: doc, objectIDs: [id], mode: .rigid, bodies: [body], colliderKeys: [shift])
        let report = try cache.bake(revised, through: 4)
        XCTAssertEqual(report.statistics.invalidatedFrom, 3)
        XCTAssertThrowsError(try DeliveryRunner.run(plan, root: root, resume: true, backend: MockFrameRenderBackend()))
        var fresh = plan
        fresh.generation = "Revised"
        let result = try DeliveryRunner.run(fresh, root: root, backend: MockFrameRenderBackend())
        XCTAssertEqual(result.frames, 4)
        let replay = try DeliveryRunner.run(fresh, root: root, resume: true, backend: MockFrameRenderBackend())
        XCTAssertEqual(replay.reused, 4)
        let updated = try DeliveryCompositing(files: files)
        let changed = try recipe.apply(frame: 3, to: doc, files: files, dependencies: updated.dependencies)
        XCTAssertEqual(changed.objects[id]?.transform.translation, [3,0,0])
    }
}
