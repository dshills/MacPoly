@testable import PolyCore
@testable import PolyEvaluation
import PolyStorage
import simd
import XCTest

/// Bakes of the real solver on their way through files, recovery, libraries and the interface.
@MainActor
final class VolumeJoinTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
    }

    private func id(_ name: String, in doc: DocumentSnapshot) throws -> ObjectID { try XCTUnwrap(doc.objects.values.first { $0.name == name }?.id, name) }

    /// A bent, turning coal under a shelf, with smoke that is baked for real.
    private func scene() throws -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty()
        for (name, place) in [("Coal", SIMD3(0.123, -0.9, 0.0717)), ("Shelf", SIMD3(0.31, 0.4, 0))] {
            let mesh = MeshHandle.cube(size: [0.6, 0.31, 0.47])
            let bend = ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 23, factor: 1))
            doc = try run(doc, .addObject(object: SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                                                               kind: .mesh(.init(meshID: mesh.meshID, modifiers: name == "Coal" ? [bend] : []))), mesh: mesh))
        }
        let coal = try id("Coal", in: doc)
        var clip = AnimationClip(name: "Turn", fps: 30, startFrame: 0, endFrame: 12)
        clip.tracks = [AnimationTrack(target: .objectTranslation(coal), keyframes: [
            Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 30), value: .vec3([0.123, -0.9, 0.0717])),
            Keyframe(tick: TimeClock.frameToTicks(frame: 9, fps: 30), value: .vec3([-0.2, -0.8, 0.1]))])]
        doc = try run(doc, .createClip(clip: clip))
        doc.renderSettings.activeClipID = clip.id
        var volume = SceneVolume(kind: .smoke, size: [2.1, 3.3, 1.9])
        volume.simulation = GasSettings(cells: 20, endFrame: 7, emitters: [GasEmitter(objectID: coal)], obstacles: [GasObstacle(objectID: try id("Shelf", in: doc))])
        doc = try run(doc, .addObject(object: SceneObject(name: "Plume", collectionID: doc.rootCollectionID, kind: .empty, volume: volume)))
        let plume = try id("Plume", in: doc), bake = try VolumeRun.bake(plume, in: doc)
        XCTAssertGreaterThan(bake.byteCount, 80 + 8 * 16 + 2048, "There is smoke in it.")
        doc = try run(doc, .setVolumeBake(objectID: plume, bake))
        XCTAssertEqual(VolumeRun.status(of: plume, in: doc), .current)
        return doc
    }

    private func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("VolumeJoin-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return url
    }

    func testARealBakeIsCurrentAfterReopening() throws {
        let doc = try scene(), plume = try id("Plume", in: doc), url = try folder().appendingPathComponent("Smoke.macpoly")
        _ = try PackageWriter().write(snapshot: doc, to: url)
        let opened = try PackageReader().read(at: url)
        XCTAssertTrue(opened.diagnostics.isEmpty, "\(opened.diagnostics)")
        XCTAssertEqual(opened.snapshot.volumeBakes, doc.volumeBakes)
        XCTAssertEqual(VolumeRun.status(of: plume, in: opened.snapshot), .current)
        // And after saving the opened copy once more.
        let again = url.deletingLastPathComponent().appendingPathComponent("Again.macpoly")
        _ = try PackageWriter().write(snapshot: opened.snapshot, to: again)
        XCTAssertEqual(VolumeRun.status(of: plume, in: try PackageReader().read(at: again).snapshot), .current)
    }

    func testARealBakeIsCurrentAfterRecovery() async throws {
        let doc = try scene(), plume = try id("Plume", in: doc), manager = RecoveryManager(baseDirectory: try folder())
        _ = try await manager.writeCheckpoint(for: doc)
        let found = try await manager.discoverRecoverableDocuments()
        let recovered = try await manager.openRecoveredCopy(from: XCTUnwrap(found.first))
        XCTAssertEqual(recovered.snapshot.volumeBakes, doc.volumeBakes)
        XCTAssertEqual(VolumeRun.status(of: plume, in: recovered.snapshot), .current)
    }

    func testALibraryBringsARealBakeThatIsCurrent() throws {
        let source = try scene(), there = try id("Plume", in: source)
        // The bake follows the motion of the coal, so the shot plays the clip that came along.
        func playing(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
            var next = doc
            next.renderSettings.activeClipID = try XCTUnwrap(doc.clips.values.first { $0.name == "Turn" }?.id)
            return next
        }
        for mode in [LibraryImport.append, .link] {
            let empty = DocumentSnapshot.makeEmpty()
            let plan = try LibraryService.prepare(mode, source: source, path: "/library.macpoly", destination: empty)
            var shot = try playing(run(empty, plan.command()))
            let here = try id("Plume", in: shot)
            XCTAssertNotEqual(here, there)
            XCTAssertEqual(shot.volumeBakes[here], source.volumeBakes[there], "\(mode): the merge brings it")
            XCTAssertEqual(VolumeRun.status(of: here, in: shot), .current, "\(mode)")
            shot = try run(shot, .renameObject(objectID: here, newName: "Chimney"))
            XCTAssertEqual(VolumeRun.status(of: here, in: shot), .current, "\(mode)")
        }
    }

    private final class Host: VolumeHost {
        let history: TransactionHistory
        var played: Int?
        init(_ snapshot: DocumentSnapshot) { history = TransactionHistory(initialSnapshot: snapshot) }
        var volumeDocument: DocumentSnapshot { history.committedSnapshot }
        var isVolumeBlocked: Bool { false }
        let mayStoreVolume = true
        func applyVolume(_ command: DocumentCommand) -> Bool { history.commit(command: command).isCommitted }
        var volumeFrame = 0
        var isWatching = true
        func isWatchingVolume(_ id: ObjectID) -> Bool { isWatching }
        func playVolume(from frame: Int) { played = frame }
        func beginVolumePreview(label: String) -> Bool { false }
        func updateVolumePreview(_ command: DocumentCommand) -> String? { nil }
        func commitVolumePreview() -> Bool { false }
        func cancelVolumePreview() {}
    }

    private func wait(_ what: String, until done: () -> Bool) async throws {
        for _ in 0..<6000 {
            if done() { return }
            try await Task.sleep(for: .milliseconds(10))
        }
        XCTFail("Timed out waiting for \(what)")
    }

    /// One click on Add and one on Bake, in an empty scene.
    func testOneClickAndOneBakeMakeSmokeAndFire() async throws {
        for kind in [SceneVolume.Kind.smoke, .fire] {
            let empty = DocumentSnapshot.makeEmpty(), host = Host(empty), volumes = VolumeController()
            let addition = VolumeAddition(kind, selected: [], bounds: [:], in: empty) { $0 }
            XCTAssertTrue(host.applyVolume(addition.command))
            var volume = try XCTUnwrap(host.volumeDocument.objects[addition.id]?.volume)
            volume.simulation?.cells = 32
            volume.simulation?.endFrame = 23
            XCTAssertTrue(host.applyVolume(.setVolume(objectID: addition.id, volume)))
            volumes.bake(addition.id, in: host)
            try await wait("the bake") { !volumes.isRunning }
            XCTAssertEqual(volumes.state(of: addition.id, in: host.volumeDocument), .current)
            XCTAssertEqual(host.played, 0)
            let bake = try XCTUnwrap(host.volumeDocument.volumeBakes[addition.id])
            XCTAssertEqual(bake.frameCount, 24)
            XCTAssertGreaterThan(bake.byteCount, 80 + 24 * 16 + 20 * 2048, "\(kind) fills a part of its box.")

            // Another look needs no new bake, another motion does.
            volume.look.density = 1
            XCTAssertTrue(host.applyVolume(.setVolume(objectID: addition.id, volume)))
            XCTAssertEqual(VolumeRun.status(of: addition.id, in: host.volumeDocument), .current)
            volume.simulation?.swirl = 2
            XCTAssertTrue(host.applyVolume(.setVolume(objectID: addition.id, volume)))
            volumes.refresh(from: host)
            try await wait("the check") { volumes.state(of: addition.id, in: host.volumeDocument) == .outOfDate }
        }
    }

    /// What Add makes, baked for five seconds. Its hint about the edge of the box has to mean something, so it stays away here.
    func testOrdinaryPlumesStayInTheirBoxAndCrampedOnesDoNot() throws {
        for kind in [SceneVolume.Kind.smoke, .fire] {
            let empty = DocumentSnapshot.makeEmpty()
            let added = VolumeAddition(kind, selected: [], bounds: [:], in: empty) { $0 }
            var doc = try run(empty, added.command)
            func most() throws -> Double {
                let gas = try XCTUnwrap(doc.objects[added.id]?.volume?.simulation)
                return try VolumeService.live.atEdge(VolumeRun.bake(added.id, in: doc), gas.openSides.subtracting([.top])).max() ?? 1
            }
            var volume = try XCTUnwrap(doc.objects[added.id]?.volume)
            volume.simulation?.startFrame = 0
            volume.simulation?.endFrame = 119
            doc = try run(doc, .setVolume(objectID: added.id, volume))
            XCTAssertLessThanOrEqual(try most(), VolumeService.mostAtEdge, "\(kind)")
            // Hardly wider than what it rises from.
            volume.size = [0.7, 3, 0.7]
            doc = try run(doc, .setVolume(objectID: added.id, volume))
            XCTAssertGreaterThan(try most(), VolumeService.mostAtEdge, "\(kind) in a narrow box")
        }
    }

    func testCancelStopsTheRealSolverAndKeepsTheOldBake() async throws {
        let host = Host(try scene()), plume = try id("Plume", in: host.volumeDocument), old = host.volumeDocument.volumeBakes[plume]
        var volume = try XCTUnwrap(host.volumeDocument.objects[plume]?.volume)
        volume.simulation?.cells = 100
        volume.simulation?.endFrame = 1_999
        XCTAssertTrue(host.applyVolume(.setVolume(objectID: plume, volume)))
        let volumes = VolumeController(), ended = Ended()
        volumes.engine.bake = { id, doc, progress in
            defer { ended.raise() }
            return try VolumeRun.bake(id, in: doc, progress: progress)
        }
        volumes.bake(plume, in: host)
        try await Task.sleep(for: .milliseconds(400))
        XCTAssertTrue(volumes.isRunning)
        let clock = ContinuousClock(), start = clock.now
        volumes.cancel()
        try await wait("the solver") { ended.isRaised }
        XCTAssertLessThan(clock.now - start, .milliseconds(500))
        XCTAssertEqual(host.volumeDocument.volumeBakes[plume], old)
        XCTAssertEqual(volumes.state(of: plume, in: host.volumeDocument).map { $0 != .neverBaked }, true)
    }

    private final class Ended: @unchecked Sendable {
        private let lock = NSLock()
        private var value = false
        func raise() { lock.withLock { value = true } }
        var isRaised: Bool { lock.withLock { value } }
    }
}
