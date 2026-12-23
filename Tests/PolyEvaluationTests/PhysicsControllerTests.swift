import PolyCore
@testable import PolyEvaluation
import Synchronization
import XCTest

/// The run as the inspector and the timeline see it, with a stand-in for the solver.
@MainActor
final class PhysicsControllerTests: XCTestCase {
    private final class Host: PhysicsHost {
        let history: TransactionHistory
        var isPhysicsBlocked = false
        var played: (clip: ClipID, frame: Int)?
        init(_ snapshot: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: snapshot) }
        var physicsDocument: DocumentSnapshot { history.committedSnapshot }
        func applyPhysics(_ command: DocumentCommand) -> Bool { history.commit(command: command).isCommitted }
        func playPhysics(_ clip: ClipID, from frame: Int) { played = (clip, frame) }
    }

    /// Lets a test decide when the solver goes on.
    private final class Gate: Sendable {
        private let open = Mutex(false)
        func release() { open.withLock { $0 = true } }
        func wait() throws {
            while !open.withLock({ $0 }) {
                try Task.checkCancellation()
                Thread.sleep(forTimeInterval: 0.002)
            }
        }
    }

    private func host() throws -> Host {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.cube()
        let box = SceneObject(name: "Box", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)), physics: ObjectPhysics())
        doc = try DocumentReducer.apply(command: .addObject(object: box, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
        return Host(doc)
    }

    private func controller(status: PhysicsRun.Status = .neverRun, problems: [PhysicsProblem] = [],
                            bake: @escaping @Sendable (DocumentSnapshot, (Double) -> Void) throws -> PhysicsBake = { _, _ in made() }) -> PhysicsController {
        let result = PhysicsController()
        result.engine = PhysicsService(status: { _ in status }, problems: { _ in problems }, bake: { snapshot, _, progress in try bake(snapshot, progress) })
        return result
    }

    nonisolated private static func made() -> PhysicsBake {
        PhysicsBake(clip: AnimationClip(name: "Physics", fps: 24, startFrame: 3, endFrame: 20), inputs: "now")
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<1000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(what)")
    }

    func testAFinishedRunIsOneUndoStepAndPlaysFromTheStart() async throws {
        let host = try host(), physics = controller { _, progress in progress(0.5); progress(1); return Self.made() }
        physics.simulate(in: host)
        XCTAssertTrue(physics.isRunning)
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.state, .current)
        XCTAssertEqual(host.history.undoCount, 1)
        XCTAssertEqual(host.played?.clip, host.physicsDocument.physics?.result?.clipID)
        XCTAssertEqual(host.played?.frame, 3)
        _ = host.history.undo()
        XCTAssertNil(host.physicsDocument.physics?.result)
    }

    func testAChangedDocumentIsLeftAlone() async throws {
        let host = try host(), gate = Gate(), physics = controller { _, _ in try gate.wait(); return Self.made() }
        physics.simulate(in: host)
        XCTAssertTrue(host.applyPhysics(.setObjectPhysics(settings: [host.physicsDocument.objectOrder[0]: ObjectPhysics(mass: 9)])))
        gate.release()
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.state, .failed(.changed))
        XCTAssertNil(host.physicsDocument.physics?.result)
        XCTAssertNil(host.played)
        XCTAssertEqual(host.history.undoCount, 1)
    }

    func testSelectingSomethingElseDoesNotLoseTheResult() async throws {
        let host = try host(), gate = Gate(), physics = controller { _, _ in try gate.wait(); return Self.made() }
        physics.simulate(in: host)
        host.history.updateSelection(SelectionState())
        gate.release()
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.state, .current)
    }

    func testCancelChangesNothing() async throws {
        let host = try host(), flag = Flag(), gate = Gate()
        let physics = controller { _, _ in
            do { try gate.wait() } catch { flag.raise(); throw error }
            return Self.made()
        }
        physics.simulate(in: host)
        try await Task.sleep(for: .milliseconds(20))
        physics.cancel()
        XCTAssertFalse(physics.isRunning)
        try await wait("the solver to stop") { flag.isRaised }
        XCTAssertNil(physics.failure)
        XCTAssertNil(host.physicsDocument.physics?.result)
        XCTAssertEqual(host.history.undoCount, 0)
    }

    private final class Flag: Sendable {
        private let value = Mutex(false)
        func raise() { value.withLock { $0 = true } }
        var isRaised: Bool { value.withLock { $0 } }
    }

    func testAProblemStopsTheRunAndNamesItsObject() async throws {
        let host = try host(), id = host.physicsDocument.objectOrder[0]
        let solved = Flag()
        let physics = controller(problems: [PhysicsProblem(message: "Slow.", isWarning: true), PhysicsProblem(objectID: id, message: "Open mesh.")]) { _, _ in
            solved.raise()
            return Self.made()
        }
        physics.simulate(in: host)
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.state, .failed(.init(message: "Open mesh.", objectID: id)))
        XCTAssertFalse(solved.isRaised)
        // The message goes away with the next change.
        XCTAssertTrue(host.applyPhysics(.setObjectPhysics(settings: [id: ObjectPhysics(mass: 2)])))
        physics.refresh(from: host, after: .zero)
        XCTAssertNil(physics.failure)
        try await wait("the status") { physics.state == .neverRun }
    }

    func testAnEngineErrorFindsItsObjectByName() async throws {
        let host = try host(), physics = controller { _, _ in throw SimulationCacheError("‘Box’: It flew away. Use Fine quality.") }
        physics.simulate(in: host)
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.failure?.objectID, host.physicsDocument.objectOrder[0])
        XCTAssertEqual(physics.failure?.message, "‘Box’: It flew away. Use Fine quality.")
    }

    func testTheResultWaitsForAnOpenTool() async throws {
        let host = try host(), gate = Gate(), solved = Flag(), physics = controller { _, _ in try gate.wait(); solved.raise(); return Self.made() }
        physics.simulate(in: host)
        host.isPhysicsBlocked = true
        gate.release()
        try await wait("the solver") { solved.isRaised }
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(physics.isRunning)
        XCTAssertNil(host.physicsDocument.physics?.result)
        host.isPhysicsBlocked = false
        try await wait("the run") { !physics.isRunning }
        XCTAssertEqual(physics.state, .current)
        // And a run does not start under one.
        host.isPhysicsBlocked = true
        physics.simulate(in: host)
        XCTAssertFalse(physics.isRunning)
        XCTAssertNotNil(physics.failure)
    }

    func testStatusFollowsTheDocument() async throws {
        let host = try host(), physics = controller(status: .outOfDate)
        XCTAssertEqual(physics.state, .empty)
        physics.refresh(from: host, after: .zero)
        try await wait("the status") { physics.state == .outOfDate }
        XCTAssertTrue(host.applyPhysics(.setObjectPhysics(settings: [host.physicsDocument.objectOrder[0]: nil])))
        physics.refresh(from: host, after: .zero)
        XCTAssertEqual(physics.state, .empty, "A scene without physics needs no check.")
    }
}
