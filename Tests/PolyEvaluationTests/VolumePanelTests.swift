import PolyCore
@testable import PolyEvaluation
import Synchronization
import simd
import XCTest

/// Smoke, fire and fog as the inspector and the canvas change them, with a stand-in for the solver and made-up pointer events.
@MainActor
final class VolumePanelTests: XCTestCase {
    private final class Host: VolumeHost {
        let history: TransactionHistory
        var isBlockedByTool = false
        var played: Int?
        init(_ snapshot: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: snapshot) }
        var volumeDocument: DocumentSnapshot { history.committedSnapshot }
        var isVolumeBlocked: Bool { isBlockedByTool || history.hasActivePreview }
        let mayStoreVolume = true
        func applyVolume(_ command: DocumentCommand) -> Bool { history.commit(command: command).isCommitted }
        var volumeFrame = 0
        var isWatching = true
        func isWatchingVolume(_ id: ObjectID) -> Bool { isWatching }
        func playVolume(from frame: Int) { played = frame }
        func beginVolumePreview(label: String) -> Bool { if case .success = history.beginPreview(label: label) { true } else { false } }
        func updateVolumePreview(_ command: DocumentCommand) -> String? {
            if case .failure(let error) = history.updatePreview(command: command) { error.localizedDescription } else { nil }
        }
        func commitVolumePreview() -> Bool { history.commitPreview().isCommitted }
        func cancelVolumePreview() { history.cancelPreview() }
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

    private struct Scene {
        let host: Host
        let id: ObjectID, candle: ObjectID, wall: ObjectID
        @MainActor var object: SceneObject { host.volumeDocument.objects[id]! }
        @MainActor var volume: SceneVolume { object.volume! }
    }

    private func scene(_ kind: SceneVolume.Kind = .smoke, transform: Transform = .identity) throws -> Scene {
        var doc = DocumentSnapshot.makeEmpty()
        var ids = [ObjectID]()
        for name in ["Candle", "Wall"] {
            let mesh = MeshHandle.cube()
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            ids.append(object.id)
            doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: mesh), to: doc, selection: .init()).get().snapshot
        }
        var volume = SceneVolume(kind: kind, size: [2, 3, 2])
        volume.simulation?.emitters = [GasEmitter(objectID: ids[0], for: kind)]
        volume.simulation?.endFrame = 1
        let object = SceneObject(name: "Plume", collectionID: doc.rootCollectionID, transform: transform, kind: .empty, volume: volume)
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: nil), to: doc, selection: .init()).get().snapshot
        return Scene(host: Host(doc), id: object.id, candle: ids[0], wall: ids[1])
    }

    nonisolated private static func inputs(_ id: ObjectID, _ snapshot: DocumentSnapshot) -> String {
        let settings = String(describing: snapshot.objects[id]?.volume?.simulation?.cells) + String(describing: snapshot.objects[id]?.volume?.size)
        let number = settings.utf8.reduce(UInt64(7)) { $0 &* 31 &+ UInt64($1) }
        let digits = String(number, radix: 16)
        return String(repeating: "0", count: 64 - digits.count) + digits
    }

    nonisolated private static func made(_ id: ObjectID, _ snapshot: DocumentSnapshot, start: Int = 3) throws -> VolumeBake {
        try VolumeBake.synthetic(dimensions: [8, 12, 8], frameCount: 2, startFrame: start, inputs: inputs(id, snapshot)) { _, _ in (1, 0, 0) }
    }

    private func controller(problems: [PhysicsProblem] = [],
                            bake: @escaping VolumeService.Bake = { id, doc, _ in try made(id, doc) }) -> VolumeController {
        let result = VolumeController()
        result.engine = VolumeService(status: { id, snapshot in
            guard let bake = snapshot.volumeBakes[id] else { return .neverBaked }
            return bake.inputs == Self.inputs(id, snapshot) ? .current : .outOfDate
        }, problems: { _, _ in problems }, bake: bake)
        return result
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<1000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(5))
        }
        XCTFail("Timed out waiting for \(what)")
    }

    // MARK: - Bake

    func testABakeIsOneUndoStepAndPlaysFromItsStart() async throws {
        let scene = try scene(), volumes = controller { id, snapshot, progress in progress(0.5); progress(1); return try Self.made(id, snapshot) }
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .neverBaked)
        volumes.bake(scene.id, in: scene.host)
        XCTAssertEqual(volumes.running, scene.id)
        try await wait("the bake") { !volumes.isRunning }
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .current)
        XCTAssertEqual(scene.host.history.undoCount, 1)
        XCTAssertEqual(scene.host.played, 3)
        _ = scene.host.history.undo()
        XCTAssertNil(scene.host.volumeDocument.volumeBakes[scene.id])
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .neverBaked)
    }

    func testCancelStopsWithinHalfASecondAndKeepsTheOldBake() async throws {
        let scene = try scene(), gate = Gate()
        let old = try Self.made(scene.id, scene.host.volumeDocument)
        XCTAssertTrue(scene.host.applyVolume(.setVolumeBake(objectID: scene.id, old)))
        let flag = Flag()
        let volumes = controller { id, snapshot, progress in
            progress(0.25)
            defer { flag.raise() }
            try gate.wait()
            return try Self.made(id, snapshot, start: 9)
        }
        volumes.bake(scene.id, in: scene.host)
        try await wait("progress") { volumes.progress == 0.25 }
        let clock = ContinuousClock(), start = clock.now
        volumes.cancel()
        XCTAssertFalse(volumes.isRunning)
        try await wait("the solver to stop") { flag.isRaised }
        XCTAssertLessThan(clock.now - start, .milliseconds(500))
        try await Task.sleep(for: .milliseconds(30))
        XCTAssertEqual(scene.host.volumeDocument.volumeBakes[scene.id], old)
        XCTAssertEqual(scene.host.history.undoCount, 1)
        XCTAssertNil(scene.host.played)
    }

    // MARK: - What the card says

    func testTheOfferSaysWhatIsWaitingAndWhatKeepingItDoes() async throws {
        let scene = try scene(.fire), volumes = controller(), host = scene.host
        func text() throws -> VolumeOfferText {
            VolumeOfferText(try XCTUnwrap(volumes.offer(of: scene.id, in: host.volumeDocument)), of: scene.id, in: host.volumeDocument)
        }
        XCTAssertNil(volumes.offer(of: scene.id, in: host.volumeDocument))
        volumes.leaveOffer(try Self.made(scene.id, host.volumeDocument), of: scene.id, by: "Claude", in: host)
        XCTAssertEqual(try text().title, "Claude finished this fire")
        XCTAssertEqual(try text().line, "Keep it or throw it away.")

        XCTAssertTrue(host.applyVolume(.setVolumeBake(objectID: scene.id, try Self.made(scene.id, host.volumeDocument, start: 9))))
        XCTAssertEqual(try text().line, "Keep it in place of the fire you have, or throw it away.")

        XCTAssertTrue(host.applyVolume(.setVolume(objectID: scene.id, scene.volume.resized(to: [4, 3, 2]))))
        volumes.refresh(from: host, after: .zero)
        try await wait("the look at the offer") { volumes.offer(of: scene.id, in: host.volumeDocument)?.isOutOfDate == true }
        XCTAssertEqual(try text().line, "Something changed since, so it no longer fits the settings. Keep it or throw it away.")

        volumes.useOffer(of: scene.id, in: host)
        XCTAssertNil(volumes.offer(of: scene.id, in: host.volumeDocument))
        XCTAssertEqual(host.volumeDocument.volumeBakes[scene.id]?.startFrame, 3)
    }

    func testClosingNamesWhatWouldBeLost() async throws {
        let scene = try scene(.fire), gate = Gate(), host = scene.host
        let volumes = controller { id, doc, _ in try gate.wait(); return try Self.made(id, doc) }
        XCTAssertNil(volumes.loss(in: host.volumeDocument))
        volumes.bake(scene.id, in: host)
        XCTAssertEqual(volumes.loss(in: host.volumeDocument)?.text, "The fire is still being worked out. Closing now stops it.")
        volumes.leaveOffer(try Self.made(scene.id, host.volumeDocument), of: scene.id, by: "Claude", in: host)
        XCTAssertEqual(volumes.loss(in: host.volumeDocument)?.text,
                       "Claude finished a fire that is not in the project yet. Closing now loses it.\n\nThe fire is still being worked out. Closing now stops it.")
        XCTAssertNil(volumes.loss(in: .makeEmpty()), "Another project has nothing to lose.")
        gate.release()
        try await wait("the bake") { !volumes.isRunning }
        XCTAssertNil(volumes.loss(in: host.volumeDocument), "The new bake is in the project and replaced the offer.")

        volumes.leaveOffer(try Self.made(scene.id, host.volumeDocument), of: scene.id, by: "Claude", in: host)
        volumes.discardOffer(of: scene.id)
        XCTAssertNil(volumes.loss(in: host.volumeDocument))
        volumes.leaveOffer(try Self.made(scene.id, host.volumeDocument), of: scene.id, by: "Claude", in: host)
        XCTAssertTrue(host.applyVolume(.deleteObjects(objectIDs: [scene.id], keepChildren: false)))
        XCTAssertNil(volumes.loss(in: host.volumeDocument), "It could not be kept anyway.")
        volumes.abandon()

        XCTAssertEqual(VolumeLoss(finished: [.init(agent: "Claude", kind: .smoke)], running: nil)?.text, "Claude finished smoke that is not in the project yet. Closing now loses it.")
        XCTAssertEqual(VolumeLoss(finished: [.init(agent: nil, kind: .smoke)], running: nil)?.text, "The finished smoke is not in the project yet. Closing now loses it.")
        XCTAssertEqual(VolumeLoss(finished: [.init(agent: "Claude", kind: .smoke), .init(agent: "Claude", kind: .fire)], running: nil)?.text,
                       "2 finished bakes are not in the project yet. Closing now loses them.")
    }

    /// A bake whose gas is at the edge to this degree in its last frame, after the first look at it.
    private func edge(_ share: Double, _ change: (inout GasSettings) -> Void = { _ in }) async throws -> (Scene, VolumeController) {
        let scene = try scene(), volumes = controller(), looked = Flag()
        var volume = scene.volume
        change(&volume.simulation!)
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, volume)))
        XCTAssertTrue(scene.host.applyVolume(.setVolumeBake(objectID: scene.id, try Self.made(scene.id, scene.host.volumeDocument))))
        volumes.engine.atEdge = { _, sides in
            XCTAssertTrue(!sides.contains(.top))
            looked.raise()
            return [0, share]
        }
        volumes.refresh(from: scene.host, after: .zero)
        // Without a side to look at there is nothing to wait for.
        try await wait("the status") { volumes.state(of: scene.id, in: scene.host.volumeDocument) == .current }
        if !scene.volume.simulation!.openSides.isSubset(of: [.top]) { try await wait("the look at the edge") { looked.isRaised } }
        try await Task.sleep(for: .milliseconds(100))
        return (scene, volumes)
    }

    func testABoxThatIsTooSmallSaysSoAndGrowsInOneUndoStep() async throws {
        let (scene, volumes) = try await edge(1), host = scene.host
        let bake = host.volumeDocument.volumeBakes[scene.id], steps = host.history.undoCount
        XCTAssertTrue(volumes.needsLargerBox(scene.id, in: host.volumeDocument))
        volumes.makeBoxLarger(scene.id, in: host)
        XCTAssertEqual(scene.volume.size, [2.5, 3.75, 2.5])
        XCTAssertEqual(scene.object.transform.translation, [0, 0.375, 0], "The floor stays.")
        XCTAssertEqual(host.volumeDocument.volumeBakes[scene.id], bake)
        XCTAssertEqual(host.history.undoCount, steps + 1)
        XCTAssertFalse(volumes.needsLargerBox(scene.id, in: host.volumeDocument), "A second click must not make it larger again.")
        volumes.makeBoxLarger(scene.id, in: host)
        XCTAssertEqual(host.history.undoCount, steps + 1)
        try await wait("the status") { volumes.state(of: scene.id, in: host.volumeDocument) == .outOfDate }
        XCTAssertFalse(volumes.needsLargerBox(scene.id, in: host.volumeDocument))
        _ = host.history.undo()
        XCTAssertEqual(scene.volume.size, [2, 3, 2])
        volumes.refresh(from: host, after: .zero)
        try await wait("the hint") { volumes.needsLargerBox(scene.id, in: host.volumeDocument) }
    }

    func testTheHintStaysAwayWhenItWouldNotHelp() async throws {
        for (name, share, sides) in [("little gas", 0.01, Set(GasSettings.Side.allCases)), ("closed", 1, []), ("open top only", 1, [.top])] as [(String, Double, Set<GasSettings.Side>)] {
            let (scene, volumes) = try await edge(share) { $0.openSides = sides }
            XCTAssertFalse(volumes.needsLargerBox(scene.id, in: scene.host.volumeDocument), name)
        }
        let (scene, volumes) = try await edge(1)
        XCTAssertTrue(scene.host.applyVolume(.setLocked(objectIDs: [scene.id], locked: true)))
        let steps = scene.host.history.undoCount
        volumes.makeBoxLarger(scene.id, in: scene.host)
        XCTAssertEqual(scene.host.history.undoCount, steps)
        XCTAssertTrue(scene.host.applyVolume(.setLocked(objectIDs: [scene.id], locked: false)))
        XCTAssertTrue(scene.host.applyVolume(.setVolumeBake(objectID: scene.id, nil)))
        XCTAssertFalse(volumes.needsLargerBox(scene.id, in: scene.host.volumeDocument), "Nothing is baked.")
        XCTAssertTrue(VolumeService.live.atEdge(try Self.made(scene.id, scene.host.volumeDocument), [.left]).isEmpty, "Not measured yet, so the app says nothing.")
    }

    func testTheEdgeIsLookedAtOncePerBake() async throws {
        let (scene, volumes) = try await edge(1), looks = Counter(), again = Flag()
        volumes.engine.atEdge = { _, _ in looks.add(); again.raise(); return [0] }
        var volume = scene.volume
        volume.look.density = 9
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, volume)))
        volumes.refresh(from: scene.host, after: .zero)
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertFalse(again.isRaised, "A new look keeps the bake.")
        XCTAssertTrue(volumes.needsLargerBox(scene.id, in: scene.host.volumeDocument))
        XCTAssertTrue(scene.host.applyVolume(.setVolumeBake(objectID: scene.id, try Self.made(scene.id, scene.host.volumeDocument, start: 9))))
        XCTAssertFalse(volumes.needsLargerBox(scene.id, in: scene.host.volumeDocument), "This bake was not looked at yet.")
        volumes.refresh(from: scene.host, after: .zero)
        try await wait("the second look") { again.isRaised }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(looks.count, 1)
        XCTAssertFalse(volumes.needsLargerBox(scene.id, in: scene.host.volumeDocument))
    }

    func testEditingDoesNotStartTheLookAgain() async throws {
        let scene = try scene(), host = scene.host, volumes = controller(), gate = Gate(), starts = Counter()
        XCTAssertTrue(host.applyVolume(.setVolumeBake(objectID: scene.id, try Self.made(scene.id, host.volumeDocument))))
        volumes.engine.atEdge = { _, _ in starts.add(); try? gate.wait(); return [1] }
        volumes.refresh(from: host, after: .zero)
        try await wait("the look") { starts.count == 1 }
        for step in 1...3 {
            var volume = scene.volume
            volume.look.density = Double(step)
            XCTAssertTrue(host.applyVolume(.setVolume(objectID: scene.id, volume)))
            volumes.refresh(from: host, after: .zero)
            try await Task.sleep(for: .milliseconds(50))
        }
        gate.release()
        try await wait("the hint") { volumes.needsLargerBox(scene.id, in: host.volumeDocument) }
        try await Task.sleep(for: .milliseconds(50))
        XCTAssertEqual(starts.count, 1)
    }

    func testOnlyOpenSidesMakeRoom() throws {
        let scene = try scene(), host = scene.host
        var volume = scene.volume
        volume.simulation?.openSides = [.right]
        XCTAssertTrue(host.applyVolume(.setVolume(objectID: scene.id, volume)))
        XCTAssertTrue(host.applyVolume(try XCTUnwrap(VolumeResize.larger(scene.id, in: host.volumeDocument))))
        XCTAssertEqual(scene.volume.size, [2.5, 3, 2])
        XCTAssertEqual(scene.object.transform.translation, [0.25, 0, 0], "The left side stays.")
        var open = scene.volume
        open.simulation?.openSides = [.bottom]
        XCTAssertTrue(host.applyVolume(.setVolume(objectID: scene.id, open)))
        XCTAssertTrue(host.applyVolume(try XCTUnwrap(VolumeResize.larger(scene.id, in: host.volumeDocument))))
        XCTAssertEqual(scene.volume.size, [2.5, 3.75, 2])
        XCTAssertEqual(scene.object.transform.translation, [0.25, -0.375, 0], "The top stays.")
        volume = scene.volume.resized(to: [100, 3, 2])
        volume.simulation?.openSides = [.right]
        XCTAssertTrue(host.applyVolume(.setVolume(objectID: scene.id, volume)))
        XCTAssertNil(VolumeResize.larger(scene.id, in: host.volumeDocument), "It is as large as it may be.")
    }

    private final class Counter: Sendable {
        private let value = Mutex(0)
        func add() { value.withLock { $0 += 1 } }
        var count: Int { value.withLock { $0 } }
    }

    private final class Flag: Sendable {
        private let value = Mutex(false)
        func raise() { value.withLock { $0 = true } }
        var isRaised: Bool { value.withLock { $0 } }
    }

    func testABakeThatNoLongerFitsIsKeptAndSaysSo() async throws {
        let scene = try scene(), gate = Gate()
        let volumes = controller { id, snapshot, _ in try gate.wait(); return try Self.made(id, snapshot) }
        volumes.bake(scene.id, in: scene.host)
        var next = scene.volume
        next.simulation?.cells = 32
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, next)))
        gate.release()
        try await wait("the check") { volumes.state(of: scene.id, in: scene.host.volumeDocument) == .outOfDate }
        XCTAssertNotNil(scene.host.volumeDocument.volumeBakes[scene.id])
        XCTAssertEqual(scene.volume.simulation?.cells, 32, "The edit made during the bake stays.")
        XCTAssertEqual(VolumeBakeState.outOfDate.bakeTitle, "Update")
    }

    func testAChangedLookDuringTheBakeStaysUpToDate() async throws {
        let scene = try scene(), gate = Gate()
        let volumes = controller { id, snapshot, _ in try gate.wait(); return try Self.made(id, snapshot) }
        volumes.bake(scene.id, in: scene.host)
        var next = scene.volume
        next.look.density = 11
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, next)))
        gate.release()
        try await wait("the bake") { !volumes.isRunning }
        try await Task.sleep(for: .milliseconds(60))
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .current)
        XCTAssertEqual(scene.volume.look.density, 11)
    }

    func testABakeForSomethingThatIsGoneIsDropped() async throws {
        let scene = try scene(), gate = Gate()
        let volumes = controller { id, snapshot, _ in try gate.wait(); return try Self.made(id, snapshot) }
        volumes.bake(scene.id, in: scene.host)
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, scene.volume.changed(to: .fog))))
        gate.release()
        try await wait("the bake") { !volumes.isRunning }
        XCTAssertTrue(scene.host.volumeDocument.volumeBakes.isEmpty)
        XCTAssertNil(volumes.state(of: scene.id, in: scene.host.volumeDocument))
        XCTAssertEqual(scene.host.history.undoCount, 1)
    }

    func testAnOpenToolHoldsTheResultBack() async throws {
        let scene = try scene(), volumes = controller()
        scene.host.isBlockedByTool = true
        volumes.bake(scene.id, in: scene.host)
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .failed(.init(message: "Apply or cancel the active tool first.")))
        scene.host.isBlockedByTool = false
        volumes.bake(scene.id, in: scene.host)
        scene.host.isBlockedByTool = true
        try await Task.sleep(for: .milliseconds(150))
        XCTAssertTrue(volumes.isRunning)
        XCTAssertNil(scene.host.volumeDocument.volumeBakes[scene.id])
        scene.host.isBlockedByTool = false
        try await wait("the bake") { !volumes.isRunning }
        XCTAssertNotNil(scene.host.volumeDocument.volumeBakes[scene.id])
    }

    func testItOnlyPlaysForAnArtistWhoWaited() async throws {
        let changes: [(String, (Scene) -> Void)] = [
            ("another selection or the Render workspace", { $0.host.isWatching = false }),
            ("another frame", { $0.host.volumeFrame = 12 }),
            ("an edit", { scene in
                var next = scene.volume
                next.look.density = 7
                _ = scene.host.applyVolume(.setVolume(objectID: scene.id, next))
            })]
        for (label, change) in changes {
            let scene = try scene(), gate = Gate()
            let volumes = controller { id, snapshot, _ in try gate.wait(); return try Self.made(id, snapshot) }
            volumes.bake(scene.id, in: scene.host)
            change(scene)
            gate.release()
            try await wait("the bake") { !volumes.isRunning }
            XCTAssertNotNil(scene.host.volumeDocument.volumeBakes[scene.id], label)
            XCTAssertNil(scene.host.played, label)
            XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .current, label)
        }
    }

    func testAReadOnlyProjectIsRefusedBeforeTheBake() async throws {
        let source = try scene()
        var document = source.host.volumeDocument
        document.isReadOnly = true
        let host = Host(document)
        let volumes = controller { _, _, _ in XCTFail("It must not run."); throw CancellationError() }
        volumes.bake(source.id, in: host)
        XCTAssertFalse(volumes.isRunning)
        guard case .failed(let reason)? = volumes.state(of: source.id, in: host.volumeDocument) else { return XCTFail("No reason") }
        XCTAssertTrue(reason.message.contains("read-only"), reason.message)
        try await Task.sleep(for: .milliseconds(50))
    }

    /// Edits during a slow check must not pile up more checks behind it.
    func testANewCheckStopsTheOneBefore() async throws {
        let scene = try scene()
        var ids = [scene.id]
        for name in ["Second", "Third", "Fourth"] {
            let object = SceneObject(name: name, collectionID: scene.host.volumeDocument.rootCollectionID, kind: .empty, volume: scene.volume)
            XCTAssertTrue(scene.host.applyVolume(.addObject(object: object, mesh: nil)))
            ids.append(object.id)
        }
        final class Counter: Sendable { let looks = Mutex([UInt64]()) }
        let counter = Counter(), volumes = VolumeController()
        volumes.engine = VolumeService(status: { _, snapshot in
            counter.looks.withLock { $0.append(snapshot.revision) }
            Thread.sleep(forTimeInterval: 0.1)
            return .neverBaked
        }, problems: { _, _ in [] }, bake: { _, _, _ in throw CancellationError() })
        let first = scene.host.volumeDocument.revision
        volumes.refresh(from: scene.host, after: .zero)
        try await wait("the first look") { counter.looks.withLock { !$0.isEmpty } }
        var next = scene.volume
        next.look.density = 3
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, next)))
        volumes.refresh(from: scene.host, after: .zero)
        try await wait("the second check") { counter.looks.withLock { looks in looks.count { $0 != first } } == ids.count }
        XCTAssertLessThan(counter.looks.withLock { looks in looks.count { $0 == first } }, ids.count, "The first check stopped early.")
    }

    func testAProblemStopsTheBakeUntilTheSceneChanges() async throws {
        let scene = try scene()
        let volumes = controller(problems: [.init(objectID: scene.candle, message: "‘Candle’ has no faces.")]) { _, _, _ in XCTFail("It must not run."); throw CancellationError() }
        volumes.bake(scene.id, in: scene.host)
        try await wait("the refusal") { !volumes.isRunning }
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .failed(.init(message: "‘Candle’ has no faces.", objectID: scene.candle)))
        XCTAssertTrue(volumes.notes(of: scene.id).isEmpty, "The card does not say the same thing twice.")
        XCTAssertEqual(scene.host.history.undoCount, 0)
        var next = scene.volume
        next.look.density = 2
        _ = scene.host.applyVolume(.setVolume(objectID: scene.id, next))
        volumes.refresh(from: scene.host)
        XCTAssertEqual(volumes.state(of: scene.id, in: scene.host.volumeDocument), .neverBaked)
    }

    // MARK: - Editing

    func testDetailNeverHasTooManyCells() throws {
        for size in [SIMD3<Double>(2, 3, 2), [1, 1, 1], [100, 0.1, 0.1], [50, 50, 1], [0.1, 0.1, 0.1], [3, 100, 90]] {
            for detail in VolumeDetail.allCases {
                var volume = SceneVolume(kind: .smoke, size: size)
                volume.simulation?.cells = detail.cells(for: size)
                let d = try XCTUnwrap(volume.dimensions)
                XCTAssertLessThanOrEqual(Int(d.x) * Int(d.y) * Int(d.z), SceneVolume.maximumCells, "\(size) \(detail)")
                XCTAssertNotNil(volume.detail)
            }
        }
        XCTAssertEqual(VolumeDetail.finest.cells(for: [1, 1, 1]), 128)
        XCTAssertEqual(VolumeDetail.finest.cells(for: [100, 0.1, 0.1]), 256)
        var slim = SceneVolume(kind: .smoke, size: [0.5, 5, 0.5])
        slim.simulation?.cells = 256
        XCTAssertEqual(slim.resized(to: [5, 5, 5]).simulation?.cells, 128, "A wider box gets fewer cells instead of a refusal.")
        XCTAssertEqual(slim.resized(to: [0, 900, 1]).size, [0.1, 100, 1])
    }

    func testChangingTheKindKeepsWhatTheArtistSet() throws {
        let scene = try scene()
        var smoke = scene.volume
        smoke.simulation?.cells = 96
        smoke.simulation?.obstacles = [GasObstacle(objectID: scene.wall)]
        let fire = smoke.changed(to: .fire)
        XCTAssertEqual(fire.simulation?.cells, 96)
        XCTAssertEqual(fire.simulation?.obstacles, smoke.simulation?.obstacles)
        XCTAssertEqual(fire.simulation?.emitters, [GasEmitter(objectID: scene.candle, for: .fire)])
        XCTAssertEqual(fire.simulation?.burn, GasSettings(for: .fire).burn)
        XCTAssertGreaterThan(fire.look.glow, 0)
        XCTAssertEqual(fire.look.flameDetail, 0.55)
        for next in [fire, fire.changed(to: .fog), fire.changed(to: .fog).changed(to: .smoke)] {
            XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, next)))
        }
    }

    func testPickingFillsOneListAndNamesWhatDoesNotFit() throws {
        let scene = try scene(), canvas = VolumeCanvas()
        XCTAssertNil(canvas.pick(scene.wall, in: scene.host), "Nothing happens unless the artist asked to pick.")
        XCTAssertEqual(scene.host.history.undoCount, 0)
        canvas.startPicking(.obstacles, for: scene.id)
        XCTAssertEqual(canvas.pick(nil, in: scene.host), "Click a shape, or press Escape to stop picking.")
        XCTAssertEqual(canvas.pick(scene.id, in: scene.host), "‘Plume’ has no surface. Pick a mesh object.")
        XCTAssertNotNil(canvas.picking, "A wrong click can be followed by a right one.")
        XCTAssertNil(canvas.pick(scene.wall, in: scene.host))
        XCTAssertNil(canvas.picking)
        XCTAssertEqual(scene.volume.simulation?.obstacles.map(\.objectID), [scene.wall])
        // An emitter that is picked as an obstacle moves over, because it cannot be both.
        canvas.startPicking(.obstacles, for: scene.id)
        XCTAssertNil(canvas.pick(scene.candle, in: scene.host))
        XCTAssertEqual(scene.volume.simulation?.emitters.count, 0)
        XCTAssertEqual(scene.volume.simulation?.obstacles.map(\.objectID), [scene.wall, scene.candle])
        canvas.startPicking(.obstacles, for: scene.id)
        XCTAssertEqual(canvas.pick(scene.wall, in: scene.host), "‘Wall’ is in the list already.")
        XCTAssertEqual(scene.host.history.undoCount, 2)
    }

    func testAFullListAndADeletedObjectAreNamed() throws {
        let scene = try scene()
        var full = scene.volume
        full.simulation?.obstacles = (0..<16).map { _ in GasObstacle(objectID: ObjectID()) }
        XCTAssertEqual(VolumeSourceList.obstacles.refusal(of: scene.wall, for: full, in: scene.host.volumeDocument),
                       "The list is full. A volume takes at most 16 obstacles.")
        XCTAssertTrue(scene.host.applyVolume(.deleteObjects(objectIDs: [scene.candle], keepChildren: true)))
        XCTAssertEqual(scene.volume.simulation?.emitters.first?.name, "Candle", "The list still knows what it was called.")
        XCTAssertTrue(VolumeRun.problems(of: scene.id, in: scene.host.volumeDocument).contains { $0.message.contains("‘Candle’") && !$0.isWarning })
    }

    // MARK: - The box

    private let screen = SIMD2<Double>(800, 600)

    private func view(from eye: SIMD3<Double> = [6, 4, 9], to target: SIMD3<Double> = .zero) -> VolumeView {
        VolumeView(viewProjection: CameraMath.perspective(focalLengthMM: 35, aspectRatio: screen.x / screen.y, near: 0.05, far: 500)
            * CameraMath.lookAt(eye: eye, target: target), size: screen)
    }

    private func box(_ scene: Scene) -> VolumeBox { VolumeBox(world: scene.host.volumeDocument.worldMatrix(objectID: scene.id), size: scene.volume.size) }

    func testADragMovesOneSideAndIsOneUndoStep() throws {
        let place = Transform(translation: [1, 2, -1], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 30), scale: [2, 1, 1])
        let scene = try scene(transform: place), canvas = VolumeCanvas(), view = view(from: [8, 6, 12], to: [1, 2, -1]), before = box(scene)
        for side in GasSettings.Side.allCases {
            let grip = try XCTUnwrap(view.point(before.handle(side)))
            let goal = try XCTUnwrap(view.point(before.handle(side) + simd_normalize(before.outward(side)) * 0.5))
            XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host), "\(side)")
            for step in 1...5 { canvas.move(to: grip + (goal - grip) * Double(step) / 5, view, in: scene.host) }
            XCTAssertEqual(scene.volume.size, before.size, "Nothing is applied while the button is down.")
            XCTAssertTrue(canvas.release(in: scene.host), "\(side)")
            let after = box(scene), opposite = GasSettings.Side.allCases.first { $0.axis == side.axis && $0 != side }!
            // Half a metre in the world is a quarter along the side that the object's scale doubles.
            XCTAssertEqual(after.size[side.axis], before.size[side.axis] + (side.axis == 0 ? 0.25 : 0.5), accuracy: 1e-6, "\(side)")
            XCTAssertLessThan(simd_distance(after.handle(side), before.handle(side) + simd_normalize(before.outward(side)) * 0.5), 1e-6, "\(side)")
            XCTAssertLessThan(simd_distance(after.handle(opposite), before.handle(opposite)), 1e-9, "\(side): the other side stays")
            XCTAssertEqual(scene.host.history.undoCount, 1)
            _ = scene.host.history.undo()
            XCTAssertEqual(box(scene), before)
        }
    }

    func testEscapePutsTheBoxBackAndAClickChangesNothing() throws {
        let scene = try scene(), canvas = VolumeCanvas(), view = view(), before = box(scene), revision = scene.host.volumeDocument.revision
        let grip = try XCTUnwrap(view.point(before.handle(.top)))
        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        canvas.move(to: grip - [0, 60], view, in: scene.host)
        XCTAssertGreaterThan(try XCTUnwrap(canvas.length), 3)
        XCTAssertFalse(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host), "One drag at a time.")
        canvas.cancel(in: scene.host)
        XCTAssertFalse(canvas.isDragging)
        XCTAssertFalse(scene.host.history.hasActivePreview)
        XCTAssertEqual(box(scene), before)
        // A late event after Escape must not start anything again.
        canvas.move(to: grip - [0, 90], view, in: scene.host)
        XCTAssertFalse(canvas.release(in: scene.host))

        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        XCTAssertFalse(canvas.release(in: scene.host))
        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        canvas.move(to: grip - [0, 40], view, in: scene.host)
        canvas.move(to: grip, view, in: scene.host)
        XCTAssertFalse(canvas.release(in: scene.host), "Back at the start is no change.")
        XCTAssertEqual(scene.host.volumeDocument.revision, revision)
        XCTAssertEqual(scene.host.history.undoCount, 0)
    }

    func testTheBoxStaysWithinItsLimits() throws {
        let scene = try scene(), canvas = VolumeCanvas(), view = view(), before = box(scene)
        let grip = try XCTUnwrap(view.point(before.handle(.right))), far = try XCTUnwrap(view.point(before.handle(.right) - [1.9999, 0, 0]))
        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        canvas.move(to: far + (far - grip) * 0.3, view, in: scene.host)
        XCTAssertTrue(canvas.release(in: scene.host))
        XCTAssertEqual(scene.volume.size.x, 0.1, accuracy: 1e-12, "A side that is pushed through the other stops short of it.")
        XCTAssertNil(canvas.problem)
        let command = try XCTUnwrap(VolumeResize.command(scene.id, axis: 1, to: 5_000, moving: .top, in: scene.host.volumeDocument))
        XCTAssertTrue(scene.host.applyVolume(command))
        XCTAssertEqual(scene.volume.size.y, 100)
        XCTAssertEqual(scene.object.transform.translation.y - 50, -1.5, accuracy: 1e-9, "It grows up from its floor.")
    }

    func testControlRoundsAndAnEndOnSideStillMoves() throws {
        let scene = try scene(), canvas = VolumeCanvas(), front = view(from: [0, 0, 9]), before = box(scene)
        let grip = try XCTUnwrap(front.point(before.handle(.front)))
        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, front, in: scene.host))
        XCTAssertEqual(canvas.draggedSide, .front, "The near one of two handles in line wins.")
        canvas.move(to: grip - [0, 37], front, rounded: true, in: scene.host)
        let length = try XCTUnwrap(canvas.length)
        XCTAssertGreaterThan(length, 2)
        XCTAssertEqual(length * 10, (length * 10).rounded(), accuracy: 1e-9)
        XCTAssertTrue(canvas.release(in: scene.host))
        XCTAssertEqual(scene.volume.size.z, length)
    }

    func testAKeyedBoxGrowsAroundItsMiddleAndAChildStaysPut() throws {
        let scene = try scene(), canvas = VolumeCanvas(), view = view()
        XCTAssertTrue(scene.host.applyVolume(.reparentObject(objectID: scene.candle, newParentID: scene.id, preserveWorld: true)))
        let child = scene.host.volumeDocument.worldMatrix(objectID: scene.candle)
        XCTAssertTrue(scene.host.applyVolume(try XCTUnwrap(VolumeResize.command(scene.id, axis: 0, to: 6, moving: .right, in: scene.host.volumeDocument))))
        XCTAssertEqual(scene.object.transform.translation, [2, 0, 0])
        XCTAssertEqual(scene.host.volumeDocument.worldMatrix(objectID: scene.candle), child)

        var clip = AnimationClip(name: "Move", fps: 24, startFrame: 0, endFrame: 10)
        clip.tracks = [AnimationTrack(target: .objectTranslation(scene.id), keyframes: [Keyframe(tick: 0, value: .vec3([2, 0, 0]))])]
        XCTAssertTrue(scene.host.applyVolume(.createClip(clip: clip)))
        let before = box(scene), grip = try XCTUnwrap(view.point(before.handle(.top)))
        let goal = try XCTUnwrap(view.point(before.handle(.top) + [0, 0.25, 0]))
        XCTAssertTrue(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        canvas.move(to: goal, view, in: scene.host)
        XCTAssertTrue(canvas.release(in: scene.host))
        XCTAssertEqual(scene.volume.size.y, 3.5, accuracy: 1e-6)
        XCTAssertEqual(scene.object.transform.translation, [2, 0, 0], "Its keys decide where it is.")
    }

    func testLockedAndBusyBoxesAreLeftAlone() throws {
        let scene = try scene(), canvas = VolumeCanvas(), view = view(), before = box(scene)
        let grip = try XCTUnwrap(view.point(before.handle(.top)))
        scene.host.isBlockedByTool = true
        XCTAssertFalse(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        scene.host.isBlockedByTool = false
        XCTAssertTrue(scene.host.applyVolume(.setLocked(objectIDs: [scene.id], locked: true)))
        XCTAssertFalse(canvas.press(at: grip, on: scene.id, box: before, view, in: scene.host))
        XCTAssertFalse(scene.host.history.hasActivePreview)
    }

    /// The Move arrow may cross a dot. The dot has to win, except on a small box, where the arrows need the room.
    func testADotBeatsAnArrowOnlyAwayFromTheMiddle() throws {
        let large = VolumeBox(world: matrix_identity_double4x4, size: [4, 4, 4]), view = view()
        let top = try XCTUnwrap(view.point(large.handle(.top)))
        XCTAssertTrue(large.isOnClearHandle(top, view))
        XCTAssertFalse(large.isOnClearHandle(top + [10, 0], view), "Next to the dot the arrow comes first.")
        XCTAssertEqual(large.handle(at: top + [10, 0], view), .top)
        let small = VolumeBox(world: matrix_identity_double4x4, size: [0.2, 0.2, 0.2])
        XCTAssertFalse(small.isOnClearHandle(try XCTUnwrap(view.point(small.handle(.top))), view))
    }

    func testTheOutlineIsNearItsLinesOnly() throws {
        let scene = try scene(), box = box(scene), view = view()
        let edge = box.edges[0], middle = try XCTUnwrap(view.point((edge.a + edge.b) / 2))
        XCTAssertLessThan(box.distance(to: middle, view), 1e-6)
        XCTAssertGreaterThan(box.distance(to: try XCTUnwrap(view.point(box.handle(.front))), view), 2 * VolumeBox.outlineReach)
        XCTAssertEqual(box.edges.count, 12)
        XCTAssertTrue(box.edges.allSatisfy { $0.sides.count == 2 })
        XCTAssertTrue(box.faces(.front, view) && box.faces(.top, view) && box.faces(.right, view))
        XCTAssertFalse(box.faces(.back, view) || box.faces(.bottom, view) || box.faces(.left, view))
        // From inside the box, lines behind the camera are cut off instead of wrapping around.
        let inside = self.view(from: [0, 0, 0.2], to: [0, 0, -5])
        XCTAssertTrue(box.edges.compactMap { inside.line($0.a, $0.b) }.allSatisfy { $0.0.x.isFinite && $0.1.y.isFinite })
        XCTAssertNil(inside.point([0, 0, 5]))
        // A box squashed flat has no direction to drag along.
        let flat = VolumeBox(world: Transform(scale: [1, 0, 1]).matrix, size: [2, 2, 2])
        XCTAssertNil(VolumeBoxDrag(.top, of: flat, at: [400, 300], view))
    }

    // MARK: - Adding

    private func bounds(_ doc: DocumentSnapshot) -> [ObjectID: BoundingBox3d] {
        var result = [ObjectID: BoundingBox3d]()
        for object in doc.objects.values {
            guard let id = object.kind.meshData?.meshID, let mesh = doc.meshes[id] else { continue }
            result[object.id] = BoundingBox3d(points: mesh.vertices.map { doc.worldMatrix(objectID: object.id).transformPoint(.init(pgVec3d: $0.position)) })
        }
        return result
    }

    private func add(_ kind: SceneVolume.Kind, selected: [ObjectID], to doc: DocumentSnapshot) throws -> (doc: DocumentSnapshot, id: ObjectID, message: String) {
        let addition = VolumeAddition(kind, selected: selected, bounds: bounds(doc), in: doc) { $0 }
        let host = Host(doc)
        XCTAssertTrue(host.applyVolume(addition.command))
        XCTAssertEqual(host.history.undoCount, 1)
        XCTAssertEqual(host.history.currentSelection.selectedObjectIDs, [addition.id])
        return (host.volumeDocument, addition.id, addition.message)
    }

    func testOneClickMakesSmokeThatIsReadyToBake() throws {
        let start = try scene().host.volumeDocument, candle = try XCTUnwrap(start.objects.values.first { $0.name == "Candle" }?.id)
        for kind in [SceneVolume.Kind.smoke, .fire] {
            // The selected shape gives it off, with room above.
            let (doc, id, message) = try add(kind, selected: [candle], to: start)
            XCTAssertTrue(VolumeRun.problems(of: id, in: doc).allSatisfy(\.isWarning))
            XCTAssertEqual(doc.objects[id]?.volume?.simulation?.emitters, [GasEmitter(objectID: candle, for: kind)])
            XCTAssertTrue(message.contains("‘Candle’"))
            let shape = try XCTUnwrap(bounds(doc)[candle]), room = try XCTUnwrap(doc.objects[id]), size = try XCTUnwrap(room.volume?.size)
            XCTAssertLessThan(room.transform.translation.y - size.y / 2, shape.min.y)
            XCTAssertGreaterThan(room.transform.translation.y + size.y / 2, shape.max.y + shape.extents.y)
            // Nothing selected: a source of its own that pictures do not show, clear of the shapes in the middle.
            let own = try add(kind, selected: [], to: start)
            XCTAssertTrue(VolumeRun.problems(of: own.id, in: own.doc).allSatisfy(\.isWarning))
            let source = try XCTUnwrap(own.doc.objects.values.first { $0.name == "\(kind.title) Source" })
            XCTAssertEqual(source.parentID, own.id)
            XCTAssertFalse(source.renderVisible)
            let inside = try XCTUnwrap(bounds(own.doc)[source.id]), other = try XCTUnwrap(bounds(own.doc)[candle])
            XCTAssertGreaterThan(inside.min.x, other.max.x)
            XCTAssertGreaterThanOrEqual(inside.min.y, 0)
        }
    }

    func testTheGroundDoesNotSmoke() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let mesh = MeshHandle.plane(width: 12, depth: 12)
        let ground = SceneObject(name: "Ground", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: ground, mesh: mesh), to: doc, selection: .init()).get().snapshot
        let smoke = try add(.smoke, selected: [ground.id], to: doc)
        XCTAssertFalse(smoke.doc.objects[smoke.id]!.volume!.sourceIDs.contains(ground.id))
        XCTAssertEqual(smoke.doc.objects[smoke.id]!.transform.translation, [0, 1.5, 0], "It stands on the ground in the middle.")
        let fog = try add(.fog, selected: [], to: doc), box = try XCTUnwrap(fog.doc.objects[fog.id]?.volume)
        XCTAssertGreaterThan(box.size.x, 12)
        XCTAssertFalse(box.needsBake)
        XCTAssertLessThanOrEqual(box.look.density * box.size.x, 1.5 + 1e-9, "The far side stays visible.")
        XCTAssertNoThrow(try add(.fog, selected: [], to: .makeEmpty()))
    }

    func testTheEstimateIsInPlainWords() throws {
        let scene = try scene()
        let estimate = try XCTUnwrap(VolumeRun.estimate(of: scene.id, in: scene.host.volumeDocument))
        XCTAssertEqual(estimate.cellText, "43 × 64 × 43 cells, 2 frames")
        XCTAssertTrue(estimate.sizeText.hasPrefix("Takes up to "), estimate.sizeText)
        var long = scene.volume
        long.simulation?.cells = 128
        long.simulation?.endFrame = 1_999
        XCTAssertTrue(scene.host.applyVolume(.setVolume(objectID: scene.id, long)))
        let large = try XCTUnwrap(VolumeRun.estimate(of: scene.id, in: scene.host.volumeDocument))
        XCTAssertTrue(large.sizeText.contains("one bake may take up to 480 MB"), large.sizeText)
        XCTAssertEqual(large.availableBytes, VolumeBake.maximumBytesPerBake)
        let tight = VolumeRun.Estimate(dimensions: [64, 64, 64], frameCount: 9, maximumBytes: 200 << 20, availableBytes: 100 << 20, isLimitedByProject: true)
        XCTAssertTrue(tight.sizeText.contains("the project has room for 100 MB"), tight.sizeText)
    }
}
