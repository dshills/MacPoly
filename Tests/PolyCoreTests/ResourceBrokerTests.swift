import XCTest
import PolyCore

final class ResourceBrokerTests: XCTestCase {
    func testEveryDimensionIsAtomicAndOneOverIsDenied() throws {
        let exact = ResourceRequest(cpuScratchBytes: 100, gpuResidencyBytes: 200, cacheBytes: 300,
                                    cacheFileBytes: 400, backgroundJobs: 2)
        let broker = ResourceBroker(limits: exact)
        for kind in ResourceKind.allCases {
            var request = exact
            request[kind] += 1
            XCTAssertThrowsError(try broker.acquire(request)) { error in
                let refusal = error as? ResourceRefusal
                XCTAssertEqual(refusal?.kind, kind)
                XCTAssertEqual(refusal?.requested, request[kind])
                XCTAssertEqual(refusal?.available, exact[kind])
            }
            XCTAssertEqual(broker.snapshot.usage, ResourceRequest())
        }
        let lease = try broker.acquire(exact)
        XCTAssertEqual(broker.snapshot.usage, exact)
        XCTAssertEqual(broker.snapshot.refusals, 5)
        XCTAssertNoThrow(try broker.checkCapacity(exact))
        XCTAssertThrowsError(try broker.acquire(ResourceRequest(cacheFileBytes: 1)))
        lease.release()
        XCTAssertEqual(broker.snapshot.usage, ResourceRequest())
        XCTAssertEqual(broker.snapshot.highWater, exact)
    }

    func testOverflowNegativeValuesAndIndependentDocuments() throws {
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: .max, cacheBytes: 20),
                                    documentLimits: .init(cpuScratchBytes: .max, cacheBytes: 10))
        let a = DocumentID(), b = DocumentID()
        let lease = try broker.acquire(.init(cpuScratchBytes: 1, cacheBytes: 10), documentID: a)
        defer { lease.release() }
        XCTAssertThrowsError(try broker.acquire(.init(cpuScratchBytes: .max), documentID: b))
        XCTAssertThrowsError(try broker.acquire(.init(cacheBytes: -1)))
        XCTAssertThrowsError(try broker.acquire(.init(cacheBytes: 1), documentID: a)) {
            XCTAssertEqual(($0 as? ResourceRefusal)?.documentID, a)
        }
        let other = try broker.acquire(.init(cacheBytes: 10), documentID: b)
        XCTAssertEqual(broker.snapshot.usage.cacheBytes, 20)
        other.release()
        XCTAssertEqual(broker.usage(for: b), ResourceRequest())
        XCTAssertEqual(broker.usage(for: a).cacheBytes, 10)
    }

    func testInteractionReservePressureRecoveryAndAutomaticRelease() throws {
        let broker = ResourceBroker(limits: .init(gpuResidencyBytes: 100, backgroundJobs: 2))
        XCTAssertThrowsError(try broker.acquire(.init(gpuResidencyBytes: 76), priority: .background))
        let background = try broker.acquire(.init(gpuResidencyBytes: 75), priority: .background)
        do {
            let foreground = try broker.acquire(.init(gpuResidencyBytes: 25))
            broker.setPressure(.critical)
            try withExtendedLifetime(foreground) {
                XCTAssertEqual(broker.snapshot.usage.gpuResidencyBytes, 100)
                XCTAssertThrowsError(try broker.acquire(.init(backgroundJobs: 1), priority: .background))
            }
        }
        background.release()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertThrowsError(try broker.acquire(.init(gpuResidencyBytes: 51)))
        broker.setPressure(.warning)
        XCTAssertThrowsError(try broker.acquire(.init(gpuResidencyBytes: 76)))
        broker.setPressure(.normal)
        XCTAssertNoThrow(try broker.acquire(.init(gpuResidencyBytes: 100)))
    }

    func testConcurrentCancellationAndCompletionReturnCapacityExactlyOnce() throws {
        let broker = ResourceBroker(limits: .init(cpuScratchBytes: 256))
        let id = DocumentID()
        let lease = try broker.acquire(.init(cpuScratchBytes: 256), documentID: id)
        DispatchQueue.concurrentPerform(iterations: 64) { _ in lease.release() }
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertEqual(broker.usage(for: id), ResourceRequest())
        DispatchQueue.concurrentPerform(iterations: 256) { _ in
            do {
                let claim = try broker.acquire(.init(cpuScratchBytes: 1), documentID: id)
                claim.release()
            } catch { XCTFail("Uncontended capacity refused: \(error)") }
        }
        XCTAssertEqual(broker.snapshot.usage, ResourceRequest())
        XCTAssertEqual(broker.snapshot.refusals, 0)
    }
}
