import CryptoKit
import Foundation
import XCTest
@testable import PolyJobs

final class DistributedDispatchTests: XCTestCase, @unchecked Sendable {
    private typealias Queue = DistributedQueue
    private typealias Dispatch = DistributedDispatch

    private let mini = Queue.Worker(id: "mini", profile: "metal", memoryBytes: 1 << 20)
    private let pro = Queue.Worker(id: "pro", profile: "metal", memoryBytes: 1 << 20)
    private let data = Data(repeating: 0x13, count: 160)
    private var digest: String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }
    private var film: Dispatch.Film { (data, digest) }

    private final class Meter: @unchecked Sendable {
        private let lock = NSLock()
        private var time = 0.0
        private var stopped = false
        private var accepted = [Queue.Receipt]()

        var now: Double { lock.withLock { time } }
        var cancelled: Bool { lock.withLock { stopped } }
        var receipts: [Queue.Receipt] { lock.withLock { accepted } }
        func tick(_ seconds: Double) { lock.withLock { time += seconds } }
        func cancel() { lock.withLock { stopped = true } }
        func publish(_ receipt: Queue.Receipt) { lock.withLock { accepted.append(receipt) } }
    }

    private func queue(_ meter: Meter, count: Int = 1, qualified: Bool = true) throws -> Queue {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let frames = (0..<count).map {
            Queue.Frame(shot: "shot", frame: $0, sceneDigest: digest, profile: "metal")
        }
        return try Queue(directory: url, submissionID: "dispatch", sourceDigest: digest, frames: frames,
                         allowedWorkers: ["mini", "pro"], qualifiedPools: qualified ? ["shot": ["mini", "pro"]] : [:],
                         now: { meter.now })
    }

    func testHeartbeatsExtendActiveLeaseAndDoNotRepublishOnRestart() async throws {
        let meter = Meter(), q = try queue(meter)
        for _ in 0..<2 {
            try await Dispatch.run(queue: q, workers: [mini], cancelled: { false },
                                   progress: { meter.publish($0) }) { _, heartbeat in
                for _ in 0..<5 {
                    meter.tick(25)
                    try await heartbeat()
                }
                return self.film
            }
        }
        XCTAssertEqual(meter.now, 125)
        XCTAssertEqual(meter.receipts.count, 1)
        XCTAssertEqual(meter.receipts.first?.lease.attempt, 1)
    }

    func testSilentTransferIsCancelledAndSpareTakesOver() async throws {
        let meter = Meter(), q = try queue(meter)
        try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                               progress: { meter.publish($0) }) { lease in
            if lease.workerID == self.mini.id {
                meter.tick(31)
                do {
                    try await Task.sleep(for: .seconds(2))
                    XCTFail("A silent transfer was not cancelled.")
                } catch is CancellationError {
                    throw CancellationError()
                }
            }
            return self.film
        }
        let receipt = try XCTUnwrap(meter.receipts.first)
        XCTAssertEqual(receipt.lease.workerID, pro.id)
        XCTAssertEqual(receipt.lease.attempt, 2)
        XCTAssertEqual(meter.receipts.count, 1)
    }

    func testLateResponseCannotRenewAnExpiredLease() async throws {
        let meter = Meter(), q = try queue(meter)
        try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                               progress: { meter.publish($0) }) { lease in
            if lease.attempt == 1 { meter.tick(31) }
            return self.film
        }
        XCTAssertEqual(meter.receipts.first?.lease.workerID, pro.id)
        XCTAssertEqual(meter.receipts.first?.lease.attempt, 2)
    }

    func testBadDigestAndMemoryRefusalOnlyExcludeTheAffectedWorker() async throws {
        for digestFailure in [true, false] {
            let meter = Meter(), q = try queue(meter)
            try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                                   progress: { meter.publish($0) }) { lease in
                if lease.workerID == self.mini.id {
                    if digestFailure { return (self.data, "corrupted") }
                    throw Dispatch.TransferFailure(.capacity, "Insufficient memory")
                }
                return self.film
            }
            XCTAssertEqual(meter.receipts.first?.lease.workerID, pro.id)
            XCTAssertEqual(meter.receipts.first?.lease.attempt, 2)
        }
    }

    func testUnqualifiedPeerCannotTakeOverFailedShot() async throws {
        let meter = Meter(), q = try queue(meter, qualified: false)
        do {
            try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                                   progress: { meter.publish($0) }) { _ in
                throw Dispatch.TransferFailure(.capacity, "Insufficient memory")
            }
            XCTFail("Expected a waiting reason.")
        } catch Dispatch.DispatchError.waiting(let detail) {
            XCTAssertTrue(detail.contains("Insufficient memory"))
        }
        XCTAssertTrue(meter.receipts.isEmpty)
    }

    func testTransientRetryLimitAndImmediateInputFailure() async throws {
        for reason in [Queue.Failure.transient, .invalidInput] {
            let meter = Meter(), q = try queue(meter)
            do {
                try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                                       progress: { meter.publish($0) }) { _ in
                    meter.tick(1)
                    throw Dispatch.TransferFailure(reason, "Refused")
                }
                XCTFail("Expected failure.")
            } catch Dispatch.DispatchError.failed(let detail) {
                XCTAssertTrue(detail.contains("Refused"))
            }
            XCTAssertTrue(meter.receipts.isEmpty)
            XCTAssertEqual(meter.now, reason == .transient ? 3 : 1)
        }
    }

    func testCancellationInterruptsTransferAndCanResume() async throws {
        let meter = Meter(), q = try queue(meter, count: 2)
        do {
            try await Dispatch.run(queue: q, workers: [mini], cancelled: { meter.cancelled },
                                   progress: { meter.publish($0) }) { lease in
                if lease.frame.frame == 1 {
                    meter.cancel()
                    try await Task.sleep(for: .seconds(2))
                    XCTFail("Transfer continued after cancellation.")
                }
                return self.film
            }
            XCTFail("Expected cancellation.")
        } catch is CancellationError {}
        let state = await q.status()
        XCTAssertEqual(state.state, .cancelled)
        XCTAssertEqual(state.committed, 1)
        XCTAssertTrue(state.active.isEmpty)
        try await q.resume()
        try await Dispatch.run(queue: q, workers: [mini], cancelled: { false },
                               progress: { meter.publish($0) }) { _ in self.film }
        XCTAssertEqual(meter.receipts.map { $0.lease.frame.frame }, [0, 1])
    }

    func testParentTaskCancellationFencesOutstandingAttempts() async throws {
        let meter = Meter(), q = try queue(meter)
        let (started, signal) = AsyncStream<Void>.makeStream()
        let job = Task {
            try await Dispatch.run(queue: q, workers: [self.mini], cancelled: { false },
                                   progress: { meter.publish($0) }) { _ in
                signal.yield(())
                try await Task.sleep(for: .seconds(2))
                return self.film
            }
        }
        for await _ in started { break }
        job.cancel()
        do {
            try await job.value
            XCTFail("Parent task cancellation must stop dispatch.")
        } catch is CancellationError {}
        let status = await q.status()
        XCTAssertEqual(status.state, .cancelled)
        XCTAssertTrue(status.active.isEmpty)
        XCTAssertTrue(meter.receipts.isEmpty)
    }

    func testPauseDrainsOnlyActiveFrames() async throws {
        let meter = Meter(), q = try queue(meter, count: 2)
        do {
            try await Dispatch.run(queue: q, workers: [mini], cancelled: { false },
                                   progress: { meter.publish($0) }) { _ in
                try await q.pause()
                return self.film
            }
            XCTFail("Expected pause.")
        } catch Dispatch.DispatchError.paused {}
        XCTAssertEqual(meter.receipts.count, 1)
    }

    func testTwoDevicesCompleteEachFrameOnce() async throws {
        let meter = Meter(), q = try queue(meter, count: 48)
        try await Dispatch.run(queue: q, workers: [mini, pro], cancelled: { false },
                               progress: { meter.publish($0) }) { _ in self.film }
        XCTAssertEqual(Set(meter.receipts.map { $0.lease.workerID }), ["mini", "pro"])
        XCTAssertEqual(meter.receipts.count, 48)
        XCTAssertEqual(Set(meter.receipts.map { $0.lease.frame.frame }), Set(0..<48))
    }
}
