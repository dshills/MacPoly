import CryptoKit
import Foundation
import XCTest
@testable import PolyJobs

final class DistributedQueueTests: XCTestCase, @unchecked Sendable {
    private typealias Queue = DistributedQueue
    private let mini = Queue.Worker(id: "mini", profile: "metal-1", memoryBytes: 4096)
    private let pro = Queue.Worker(id: "pro", profile: "metal-1", memoryBytes: 8192)
    private let source = String(repeating: "0", count: 64)
    private let image = Data(repeating: 0, count: 16 * 16 * 16)
    private var digest: String { SHA256.hash(data: image).map { String(format: "%02x", $0) }.joined() }

    private final class Clock: @unchecked Sendable {
        private let lock = NSLock()
        private var time = 0.0
        func now() -> TimeInterval { lock.withLock { time } }
        func advance(_ seconds: Double) { lock.withLock { time += seconds } }
    }

    private func root() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }

    private func frame(_ index: Int = 0, _ shot: String = "Room") -> Queue.Frame {
        Queue.Frame(shot: shot, frame: index, sceneDigest: digest, profile: "metal-1", memoryBytes: 2048)
    }

    private func open(_ dir: URL, _ frames: [Queue.Frame], pool: Bool = false, clock: Clock = Clock()) throws -> Queue {
        try Queue(directory: dir, submissionID: "submit", sourceDigest: source, frames: frames,
                  allowedWorkers: ["mini", "pro"], qualifiedPools: pool ? ["Room": ["mini", "pro"]] : [:],
                  now: { clock.now() })
    }

    private func take(_ q: Queue, _ worker: Queue.Worker) async throws -> Queue.Lease {
        let lease = try await q.lease(for: worker)
        return try XCTUnwrap(lease)
    }

    private func rejects(_ expected: Queue.QueueError, _ run: () async throws -> Void,
                         file: StaticString = #filePath, line: UInt = #line) async {
        do {
            try await run()
            XCTFail("Expected \(expected)", file: file, line: line)
        } catch {
            XCTAssertEqual(error as? Queue.QueueError, expected, file: file, line: line)
        }
    }

    func testIndependentShotsStayPinnedDuringOutOfOrderCompletion() async throws {
        let q = try open(root(), [frame(), frame(1), frame(0, "Hall")])
        let a = try await take(q, mini)
        let duplicate = try await q.lease(for: mini)
        XCTAssertNil(duplicate)
        let b = try await take(q, pro)
        XCTAssertEqual(b.frame.shot, "Hall")
        let first = try await q.commit(b, data: image, sha256: digest)
        let ack = try await q.commit(b, data: image, sha256: digest)
        XCTAssertEqual(first, ack)
        let waiting = await q.status()
        XCTAssertEqual(waiting.committed, 1)
        XCTAssertEqual(waiting.active, [a])
        try await q.commit(a, data: image, sha256: digest)
        let blocked = await q.status(workers: [pro])
        XCTAssertEqual(blocked.state, .waiting)
        let c = try await take(q, mini)
        XCTAssertEqual(c.frame.frame, 1)
        try await q.commit(c, data: image, sha256: digest)
        let finished = await q.status()
        XCTAssertEqual(finished.state, .complete)
        XCTAssertEqual(finished.committed, 3)
    }

    func testThirtySecondExpiryRenewalAndStaleResult() async throws {
        let clock = Clock()
        let q = try open(root(), [frame()], pool: true, clock: clock)
        let a = try await take(q, mini)
        clock.advance(29)
        try await q.renew(a)
        clock.advance(29)
        let premature = try await q.lease(for: pro)
        XCTAssertNil(premature)
        clock.advance(1)
        let b = try await take(q, pro)
        XCTAssertEqual(b.attempt, 2)
        XCTAssertNotEqual(a.attemptID, b.attemptID)
        XCTAssertEqual(a.frame, b.frame)
        await rejects(.staleAttempt) { try await q.renew(a) }
        await rejects(.staleAttempt) { try await q.commit(a, data: self.image, sha256: self.digest) }
        try await q.commit(b, data: image, sha256: digest)
        await rejects(.staleAttempt) { try await q.commit(a, data: self.image, sha256: self.digest) }
        let receipt = await q.receipt(for: b.frame)
        XCTAssertEqual(receipt?.lease, b)
    }

    func testPauseDrainCancelResumeAndRevocation() async throws {
        let q = try open(root(), [frame(), frame(1)], pool: true)
        let a = try await take(q, mini)
        try await q.pause()
        let paused = try await q.lease(for: pro)
        XCTAssertNil(paused)
        try await q.commit(a, data: image, sha256: digest)
        try await q.resume()
        try await q.drain(workerID: mini.id)
        let drained = try await q.lease(for: mini)
        XCTAssertNil(drained)
        let b = try await take(q, pro)
        try await q.revoke(workerID: pro.id)
        await rejects(.staleAttempt) { try await q.commit(b, data: self.image, sha256: self.digest) }
        let blocked = await q.status(workers: [mini, pro])
        XCTAssertEqual(blocked.state, .waiting)
        try await q.drain(workerID: mini.id, enabled: false)
        let c = try await take(q, mini)
        try await q.cancel()
        try await q.cancel()
        await rejects(.staleAttempt) { try await q.renew(c) }
        let cancelled = await q.status()
        XCTAssertEqual(cancelled.state, .cancelled)
        XCTAssertEqual(cancelled.committed, 1)
        try await q.resume()
        let revoked = try await q.lease(for: pro)
        XCTAssertNil(revoked)
        let d = try await take(q, mini)
        XCTAssertEqual(d.frame, c.frame)
        try await q.commit(d, data: image, sha256: digest)
    }

    func testCapabilityAndDigestFailuresExcludeOneDeviceForOneTask() async throws {
        let q = try open(root(), [frame(), frame(1)], pool: true)
        for worker in [Queue.Worker(id: "mini", profile: "cudaOptix", memoryBytes: 8192),
                       Queue.Worker(id: "mini", profile: "metal-1", memoryBytes: 1024),
                       Queue.Worker(id: "unpaired", profile: "metal-1", memoryBytes: 8192)] {
            let rejected = try await q.lease(for: worker)
            XCTAssertNil(rejected)
        }
        let a = try await take(q, mini)
        await rejects(.invalidDigest) { try await q.commit(a, data: self.image, sha256: self.source) }
        XCTAssertFalse(FileManager.default.fileExists(atPath: q.outputURL(for: a.frame).path))
        let b = try await take(q, mini)
        XCTAssertEqual(b.frame.frame, 1)
        try await q.fail(b, reason: .capacity)
        let unavailable = try await q.lease(for: mini)
        XCTAssertNil(unavailable)
        let c = try await take(q, pro)
        XCTAssertEqual(c.frame, a.frame)
        try await q.fail(c, reason: .invalidInput)
        let failed = await q.status()
        XCTAssertEqual(failed.state, .failed)
        await rejects(.invalidInput) { try await q.resume() }
    }

    func testPinnedCapacityWaitsForResumeAndPreservesInvalidFilmExclusion() async throws {
        let dir = try root()
        let pinned = Queue.Frame(shot: "Room", frame: 0, sceneDigest: digest, profile: mini.profile, pinnedWorker: mini.id)
        do {
            let q = try open(dir, [pinned])
            let first = try await take(q, mini)
            try await q.pause()
            try await q.resume()
            try await q.fail(first, reason: .capacity)
            let waiting = await q.status(workers: [mini, pro])
            XCTAssertEqual(waiting.state, .waiting)
            for worker in [mini, pro] {
                let automatic = try await q.lease(for: worker)
                XCTAssertNil(automatic)
            }
            try await q.resume()
            let reassigned = try await q.lease(for: pro)
            XCTAssertNil(reassigned)
            let second = try await take(q, mini)
            XCTAssertEqual(second.attempt, 2)
            await rejects(.staleAttempt) { try await q.renew(first) }
            try await q.fail(second, reason: .capacity)
        }
        let q = try open(dir, [pinned])
        let automatic = try await q.lease(for: mini)
        XCTAssertNil(automatic)
        try await q.resume()
        let third = try await take(q, mini)
        XCTAssertEqual(third.attempt, 3)
        try await q.fail(third, reason: .invalidResult)
        try await q.resume()
        let unavailable = await q.status(workers: [mini, pro])
        XCTAssertEqual(unavailable.state, .waiting)
    }

    func testCapacityRetryClearsOnlyThePinnedWorkerExclusion() async throws {
        let q = try open(root(), [frame()])
        let first = try await take(q, mini)
        try await q.fail(first, reason: .capacity)
        try await q.resume()
        let second = try await take(q, mini)
        try await q.fail(second, reason: .transient)
        let third = try await take(q, mini)
        try await q.commit(third, data: image, sha256: digest)
        let status = await q.status()
        XCTAssertEqual(status.state, .complete)

        let pool = try open(root(), [frame()], pool: true)
        let lease = try await take(pool, mini)
        try await pool.fail(lease, reason: .capacity)
        try await pool.pause()
        try await pool.resume()
        let excluded = try await pool.lease(for: mini)
        XCTAssertNil(excluded)
        let alternate = try await take(pool, pro)
        XCTAssertEqual(alternate.frame, lease.frame)
    }

    func testRetryLimitNeedsExplicitReview() async throws {
        let q = try open(root(), [frame()])
        for number in 1...3 {
            let lease = try await take(q, mini)
            XCTAssertEqual(lease.attempt, number)
            try await q.fail(lease, reason: .transient)
            if number == 2 {
                try await q.pause()
                try await q.resume()
            }
        }
        let exhausted = await q.status()
        XCTAssertEqual(exhausted.state, .failed)
        let automatic = try await q.lease(for: mini)
        XCTAssertNil(automatic)
        try await q.resume()
        let manual = try await take(q, mini)
        XCTAssertEqual(manual.attempt, 4)
    }

    func testRecoveryKeepsOnlyValidOutputReceiptPairsAndFencesOldEpoch() async throws {
        let dir = try root()
        let frames = [frame(), frame(1), frame(2), frame(3)]
        let old: Queue.Lease
        let staged = dir.appendingPathComponent(".pending-" + UUID().uuidString)
        do {
            let q = try open(dir, frames)
            XCTAssertThrowsError(try open(dir, frames)) {
                XCTAssertEqual($0 as? Queue.QueueError, .generationBusy)
            }
            for _ in 0..<3 {
                let lease = try await take(q, mini)
                try await q.commit(lease, data: image, sha256: digest)
            }
            old = try await take(q, mini)
            try image.write(to: staged)
            let broken = q.outputURL(for: frames[1])
            try Data(repeating: 1, count: image.count).write(to: broken)
            let lost = q.outputURL(for: frames[2]).deletingPathExtension().appendingPathExtension("receipt")
            try FileManager.default.removeItem(at: lost)
        }
        XCTAssertThrowsError(try open(dir, [frame(12)])) {
            XCTAssertEqual($0 as? Queue.QueueError, .conflictingSubmission)
        }
        let q = try open(dir, frames)
        XCTAssertEqual(q.jobID, old.jobID)
        XCTAssertFalse(FileManager.default.fileExists(atPath: staged.path))
        XCTAssertEqual(q.epoch, old.epoch + 1)
        let paused = await q.status()
        XCTAssertEqual(paused.state, .paused)
        XCTAssertEqual(paused.committed, 1)
        await rejects(.staleAttempt) { try await q.commit(old, data: self.image, sha256: self.digest) }
        try await q.resume()
        let unavailable = try await q.lease(for: pro)
        XCTAssertNil(unavailable)
        for frame in frames.dropFirst() {
            let lease = try await take(q, mini)
            XCTAssertEqual(lease.frame, frame)
            try await q.commit(lease, data: image, sha256: digest)
        }
        let complete = await q.status()
        XCTAssertEqual(complete.state, .complete)
    }

    func testTwoWorkersCommitFortyEightDistinctFramesConcurrently() async throws {
        let frames = (0..<48).map { frame($0) }
        let q = try open(root(), frames, pool: true)
        let data = image, hash = digest
        try await withThrowingTaskGroup(of: Void.self) { group in
            for worker in [mini, pro] {
                group.addTask {
                    while let lease = try await q.lease(for: worker) {
                        try await q.commit(lease, data: data, sha256: hash)
                    }
                }
            }
            try await group.waitForAll()
        }
        let status = await q.status()
        XCTAssertEqual(status.state, .complete)
        XCTAssertEqual(status.committed, frames.count)
        var workers = Set<String>()
        for frame in frames {
            let receipt = await q.receipt(for: frame)
            let accepted = try XCTUnwrap(receipt)
            XCTAssertEqual(accepted.lease.attempt, 1)
            workers.insert(accepted.lease.workerID)
        }
        XCTAssertEqual(workers, ["mini", "pro"])
    }

    func testInvalidPlanNeverCreatesJournal() throws {
        let dir = try root().appendingPathComponent("fresh")
        XCTAssertThrowsError(try open(dir, [frame(), frame()]))
        let changed = Queue.Frame(shot: "Room", frame: 1, sceneDigest: digest, profile: "cudaOptix")
        XCTAssertThrowsError(try open(dir, [frame(), changed]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir.path))
    }
}
