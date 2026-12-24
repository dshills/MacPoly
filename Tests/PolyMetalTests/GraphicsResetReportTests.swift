import Metal
import os
import XCTest
@testable import PolyMetal

/// Needs no graphics chip: the losses are only thrown.
final class GraphicsResetReportTests: XCTestCase {
    private final class Heard: Sendable {
        private let events = OSAllocatedUnfairLock(initialState: [GraphicsResetReport.Event]())
        var all: [GraphicsResetReport.Event] { events.withLock { $0 } }
        func hear(_ event: GraphicsResetReport.Event) { events.withLock { $0.append(event) } }
    }
    private static func lost(_ code: MTLCommandBufferError.Code = .timeout) -> TraceBatchFailure {
        TraceBatchFailure(cause: NSError(domain: MTLCommandBufferErrorDomain, code: Int(code.rawValue)), message: "Batch 3 of 8")
    }

    func testARecoveryTellsOnlyItsOwnTask() async throws {
        let heard = Heard(), recovery = TraceRecovery(wait: { _ in })
        try GraphicsResetReport.listening({ heard.hear($0) }) {
            recovery.progress()
            XCTAssertEqual(heard.all, [], "Without a loss there is nothing to say.")
            try recovery.pause(after: Self.lost(), cancelled: { false })
            try recovery.pause(after: Self.lost(.internal), cancelled: { false })
            XCTAssertEqual(heard.all, [.repeating, .repeating])
            recovery.caughtUp()
            recovery.progress()
        }
        XCTAssertEqual(heard.all, [.repeating, .repeating, .caughtUp])
        try recovery.pause(after: Self.lost(), cancelled: { false })
        XCTAssertEqual(heard.all.count, 3, "Nobody listens any more.")
    }

    func testCatchingUpDoesNotStartANewRowOfAttempts() throws {
        let recovery = TraceRecovery(wait: { _ in })
        for _ in 0..<TraceRecovery.limitInARow { try recovery.pause(after: Self.lost(), cancelled: { false }); recovery.caughtUp() }
        XCTAssertThrowsError(try recovery.pause(after: Self.lost(), cancelled: { false }))
    }

    /// A person reads what to do. The details go to the note.
    func testGivingUpSaysWhatToDo() throws {
        let heard = Heard(), count = GraphicsResetCount()
        XCTAssertThrowsError(try GraphicsResetReport.listening({ heard.hear($0); count.hear($0) }) {
            try TraceRecovery(wait: { _ in }).run(cancelled: { false }) { throw Self.lost() }
        }) { error in
            XCTAssertEqual(error.localizedDescription, "The graphics chip was reset 6 times, so this picture could not be finished. "
                + "Try again later. If it keeps happening, restart this Mac.")
            XCTAssertTrue(GraphicsResetReport.isExplained(error.localizedDescription))
        }
        XCTAssertEqual(heard.all, Array(repeating: .repeating, count: TraceRecovery.limitInARow) + [.gaveUp(details: "Batch 3 of 8")],
                       "A picture that was given up never caught up.")
        XCTAssertEqual(count.summary(of: "frame 3"),
                       "The graphics chip was reset 6 times while MacPoly rendered frame 3. MacPoly gave up. The last reset: Batch 3 of 8")
        let broken = Heard()
        XCTAssertThrowsError(try GraphicsResetReport.listening({ broken.hear($0) }) {
            try TraceRecovery(wait: { _ in }).run(cancelled: { false }) { throw Self.lost(.pageFault) }
        }) { XCTAssertFalse(GraphicsResetReport.isExplained($0.localizedDescription)) }
        XCTAssertEqual(broken.all, [], "Another failure is no reset.")
    }

    func testListenersAddUpAndCanBeCarriedIntoADetachedTask() async throws {
        let outer = Heard(), inner = Heard(), count = GraphicsResetCount()
        await GraphicsResetReport.listening({ outer.hear($0); count.hear($0) }) {
            await Task.yield()
            GraphicsResetReport.listening({ inner.hear($0) }) { GraphicsResetReport.tell(.repeating) }
            await Task.detached { GraphicsResetReport.tell(.caughtUp) }.value
            let work: @Sendable (Int) -> Int = { GraphicsResetReport.tell(.caughtUp); return $0 + 1 }
            let carried = GraphicsResetReport.carried(work)
            let result = await Task.detached { try? carried(1) }.value
            XCTAssertEqual(result, 2)
        }
        XCTAssertEqual(outer.all, [.repeating, .caughtUp])
        XCTAssertEqual(inner.all, [.repeating])
        XCTAssertEqual(count.resets, 1)
        XCTAssertEqual(count.summary(of: "frame 3"), "The graphics chip was reset once while MacPoly rendered frame 3. The lost work was repeated.")
        XCTAssertNil(GraphicsResetCount().summary(of: "this"))
    }
}
