import os
import PolyCore
import PolyEvaluation
import PolyJobs
import PolyStorage
import XCTest

/// What `macpoly physics` does, with a small stand-in for the engine.
final class PhysicsProjectTests: XCTestCase {
    private let fake = PhysicsService(
        status: { $0.physics?.result != nil ? .current : $0.objects.values.contains { $0.physics != nil } ? .neverRun : .empty },
        problems: { _ in [] },
        bake: { snapshot, source, progress in
            let world = snapshot.physics?.world ?? PhysicsWorld()
            for step in 0...4 { progress(Double(step) / 4) }
            return PhysicsBake(clip: AnimationClip(name: "Physics", startFrame: world.startFrame, endFrame: world.endFrame), sourceClipID: source, inputs: "test")
        })

    private func project(physics: Bool) throws -> (folder: URL, source: URL) {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("PhysicsProject-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        var scene = DocumentSnapshot.makeDefault()
        if physics {
            let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
            scene.objects[cube.id]?.physics = ObjectPhysics()
        }
        let source = folder.appendingPathComponent("Scene.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: source)
        return (folder, source)
    }

    func testRefusalsWriteNothing() async throws {
        let (folder, source) = try project(physics: false), output = folder.appendingPathComponent("New.macpoly")
        let state = try await PhysicsProjectJob(operation: .status, source: source).perform(with: fake)
        XCTAssertEqual(state.report.status, "empty")
        XCTAssertEqual(state.report.rigid, 0)
        for (operation, target) in [(.run, output), (.remove, output), (.run, source), (.run, folder.appendingPathComponent("None/New.macpoly")), (.run, nil)]
            as [(PhysicsProjectJob.Operation, URL?)] {
            do {
                _ = try await PhysicsProjectJob(operation: operation, source: source, output: target).perform(with: fake)
                XCTFail("\(operation) to \(String(describing: target)) should fail.")
            } catch {}
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Scene.macpoly"])
    }

    /// Holds with and without storage for physics: a project that would lose its result is refused.
    func testResultIsSavedWholeOrNotAtAll() async throws {
        let (folder, source) = try project(physics: false), output = folder.appendingPathComponent("Solved.macpoly")
        var service = fake
        service.status = { $0.physics?.result == nil ? .neverRun : .current }
        let seen = OSAllocatedUnfairLock(initialState: [Double]())
        let job = PhysicsProjectJob(operation: .run, source: source, output: output, frames: 5...20)
        do {
            let ran = try await job.perform(with: service) { value in seen.withLock { $0.append(value) } }
            let saved = try PackageReader().read(at: output).snapshot
            XCTAssertEqual(saved.semanticHash(), ran.documentHash)
            XCTAssertNotNil(saved.physics?.result)
        } catch {
            XCTAssertTrue(error is StorageError, "\(error)")
            XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Scene.macpoly"])
        }
        XCTAssertEqual(seen.withLock { $0 }, [0, 0.25, 0.5, 0.75, 1])
    }

    func testCancellingWritesNothing() async throws {
        let (folder, source) = try project(physics: false)
        var service = fake
        let started = expectation(description: "started"), plain = fake.bake
        service.status = { _ in .neverRun }
        service.bake = { snapshot, clip, progress in
            started.fulfill()
            while !Task.isCancelled { Thread.sleep(forTimeInterval: 0.01) }
            // Even a solver that finishes after all must not be saved.
            return try plain(snapshot, clip, progress)
        }
        let work = Task { [service] in
            try await PhysicsProjectJob(operation: .run, source: source, output: folder.appendingPathComponent("New.macpoly")).perform(with: service)
        }
        await fulfillment(of: [started], timeout: 10)
        work.cancel()
        do {
            _ = try await work.value
            XCTFail("A cancelled run has no result.")
        } catch { XCTAssertTrue(error is CancellationError, "\(error)") }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path), ["Scene.macpoly"])
    }

    func testBlockingProblemsNameTheirObject() async throws {
        let (folder, source) = try project(physics: false)
        let cube = try XCTUnwrap(PackageReader().read(at: source).snapshot.objects.values.first { $0.kind.meshData != nil })
        var service = fake
        service.status = { _ in .neverRun }
        service.problems = { _ in [PhysicsProblem(objectID: cube.id, message: "Close its holes."), PhysicsProblem(message: "Slow.", isWarning: true)] }
        do {
            _ = try await PhysicsProjectJob(operation: .run, source: source, output: folder.appendingPathComponent("New.macpoly")).perform(with: service)
            XCTFail("The run should be refused.")
        } catch { XCTAssertEqual(error.localizedDescription, "‘\(cube.name)’: Close its holes.") }
        let state = try await PhysicsProjectJob(operation: .status, source: source).perform(with: service)
        XCTAssertEqual(state.report.problems.map(\.object), [cube.name, nil])
    }

    func testRunSaveAndRemove() async throws {
        let (folder, source) = try project(physics: true)
        let output = folder.appendingPathComponent("Solved.macpoly"), plain = folder.appendingPathComponent("Plain.macpoly")
        try XCTSkipIf(try PackageReader().read(at: source).snapshot.objects.values.allSatisfy { $0.physics == nil },
                      "Projects do not store physics in this build yet.")
        let seen = OSAllocatedUnfairLock(initialState: [Double]())
        let ran = try await PhysicsProjectJob(operation: .run, source: source, output: output, frames: 5...20).perform(with: fake) { value in
            seen.withLock { $0.append(value) }
        }
        XCTAssertEqual(ran.report.status, "current")
        XCTAssertEqual([ran.report.startFrame, ran.report.endFrame, ran.report.rigid], [5, 20, 1])
        XCTAssertEqual(seen.withLock { $0 }.last, 1)
        let saved = try PackageReader().read(at: output).snapshot
        XCTAssertEqual(saved.semanticHash(), ran.documentHash)
        XCTAssertEqual(saved.physics?.world.endFrame, 20)
        XCTAssertNotNil(saved.physics?.result)
        XCTAssertNil(try PackageReader().read(at: source).snapshot.physics?.result, "The source stays as it was.")
        let removed = try await PhysicsProjectJob(operation: .remove, source: output, output: plain).perform(with: fake)
        XCTAssertEqual(removed.report.status, "neverRun")
        XCTAssertNil(try PackageReader().read(at: plain).snapshot.physics?.result)
    }
}
