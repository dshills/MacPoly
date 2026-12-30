import Foundation
import PolyCore
import XCTest
@testable import PolyJobs

final class DistributedSpoolTests: XCTestCase, @unchecked Sendable {
    private typealias Spool = DistributedSpool

    private struct Fixture: Sendable {
        let folder: URL
        var root: URL { folder.appendingPathComponent("spool") }
        var pair: URL { folder.appendingPathComponent("pair.json") }
        var file: URL { folder.appendingPathComponent("job.json") }
        var cli: URL { folder.appendingPathComponent("helper") }
        let approved = String(repeating: "b", count: 64)

        func submit(_ id: String = "repeat", audience: String = "artist") throws -> Spool.Job {
            try Spool.submit(root: root, cli: cli, file: file, pairs: [pair], approved: approved,
                             submissionID: id, audience: audience)
        }

        func action(_ job: Spool.Job, _ action: String) throws -> Spool.Job {
            try Spool.control(root: root, cli: cli, jobID: job.jobID, action: action)
        }
    }

    private func fixture() throws -> Fixture {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let fixture = Fixture(folder: folder)
        let plan = DeliveryPlan(package: DeliveryPlan.savedPackage, generation: "Network", width: 64, height: 48,
                                shots: [.init(name: "Left", start: -1, end: 2, image: .exr)],
                                rate: try .init(24, 1), engine: .pathTracer)
        try JSONEncoder().encode(plan).write(to: fixture.file)
        try Data("local pair".utf8).write(to: fixture.pair)
        // A short-lived stand-in exits without recording a final state, simulating a host crash.
        let script = """
        #!/bin/sh
        test "$1" = distributed && test "$2" = serve || exit 1
        /bin/dd if=/dev/zero bs=65536 count=4 2>/dev/null
        echo "$3" >> "$(dirname "$0")/starts"
        """
        try Data(script.utf8).write(to: fixture.cli)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: fixture.cli.path)
        return fixture
    }

    func testConcurrentRepetitionLaunchesOneDetachedHelperAndRecovers() async throws {
        let f = try fixture()
        let ids = try await withThrowingTaskGroup(of: String.self) { group in
            for _ in 0..<6 { group.addTask { try f.submit().jobID } }
            var ids = Set<String>()
            for try await id in group { ids.insert(id) }
            return ids
        }
        XCTAssertEqual(ids.count, 1)
        let job = try XCTUnwrap(try Spool.list(root: f.root).first)
        XCTAssertEqual(job.total, 4)
        XCTAssertEqual(job.committed, 0)
        XCTAssertEqual(job.audience, "artist")
        XCTAssertEqual(job.path, f.file.standardizedFileURL.path)
        for _ in 0..<100 {
            if try f.action(job, "status").state == "paused" { break }
            try await Task.sleep(for: .milliseconds(20))
        }
        XCTAssertEqual(try f.action(job, "status").state, "paused")
        let starts = try String(contentsOf: f.folder.appendingPathComponent("starts"), encoding: .utf8)
        XCTAssertEqual(starts, job.jobID + "\n")
        XCTAssertEqual(try f.action(job, "resume").jobID, job.jobID)
        XCTAssertEqual(try f.action(job, "cancel").state, "cancelled")
        XCTAssertEqual(try Spool.list(root: f.root).count, 1)
    }

    func testReviewChangesAndRevokeAreStickyAcrossResume() throws {
        let f = try fixture()
        let job = try f.submit()
        XCTAssertEqual(try f.action(job, "pause").state, "paused")
        XCTAssertThrowsError(try f.submit("different"))
        XCTAssertThrowsError(try f.submit(audience: "other"))
        let original = try Data(contentsOf: f.file)
        try (original + Data(" ".utf8)).write(to: f.file)
        XCTAssertThrowsError(try f.submit())
        XCTAssertThrowsError(try f.action(job, "resume"))
        try original.write(to: f.file)
        let pair = try Data(contentsOf: f.pair)
        try Data("changed".utf8).write(to: f.pair)
        XCTAssertThrowsError(try f.action(job, "resume"))
        try FileManager.default.removeItem(at: f.pair)
        try Spool.revoke(root: f.root, cli: f.cli, pair: f.pair)
        try pair.write(to: f.pair)
        XCTAssertEqual(try f.submit().state, "cancelled")
        XCTAssertThrowsError(try f.action(job, "resume"))
    }

    func testPrivateSpoolAndIdentifierChecks() throws {
        let f = try fixture()
        XCTAssertThrowsError(try Spool.control(root: f.root, cli: f.cli, jobID: "../job", action: "cancel"))
        XCTAssertThrowsError(try f.submit(""))
        XCTAssertThrowsError(try f.submit("a\nb"))
        let link = f.folder.appendingPathComponent("link")
        try FileManager.default.createSymbolicLink(at: link, withDestinationURL: f.root)
        XCTAssertThrowsError(try Spool.list(root: link))
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: f.root.path)
        XCTAssertThrowsError(try f.submit())
    }

    func testPauseDrainsOneFrameAndResumeReusesItsReceipt() async throws {
        let f = try fixture()
        let frames = (1...3).map { DistributedQueue.Frame(shot: "turn", frame: $0, sceneDigest: f.approved, profile: "metal") }
        let q = try DistributedQueue(directory: f.root, submissionID: "test", sourceDigest: f.approved,
                                     frames: frames, allowedWorkers: ["mini"])
        let worker = DistributedQueue.Worker(id: "mini", profile: "metal", memoryBytes: 1024)
        let stop = RenderCancellationToken()
        let film = Data(repeating: 1, count: 16)
        let sha = DistributedPackage.digest(film)
        do {
            try await DistributedDispatch.run(queue: q, workers: [worker], cancelled: { false },
                                              paused: { stop.isCancelled }, progress: { _ in }) { _, _ in
                stop.cancel()
                return (film, sha)
            }
            XCTFail("Expected a draining pause.")
        } catch DistributedDispatch.DispatchError.paused {}
        let paused = await q.status()
        XCTAssertEqual(paused.committed, 1)
        XCTAssertTrue(paused.active.isEmpty)
        try await q.resume()
        try await DistributedDispatch.run(queue: q, workers: [worker], cancelled: { false }, progress: { _ in }) { lease in
            XCTAssertGreaterThan(lease.frame.frame, 1)
            return (film, sha)
        }
        let complete = await q.status()
        XCTAssertEqual(complete.committed, 3)
    }
}
