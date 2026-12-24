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

    /// The part that helps comes before the details, which nobody but us needs.
    func testGivingUpSaysWhatToDo() throws {
        let heard = Heard()
        XCTAssertThrowsError(try GraphicsResetReport.listening({ heard.hear($0) }) {
            try TraceRecovery(wait: { _ in }).run(cancelled: { false }) { throw Self.lost() }
        }) { error in
            let text = error.localizedDescription
            XCTAssertTrue(text.hasPrefix("The graphics processor was reset again and again"), text)
            let advice = text.range(of: "If it keeps happening, restart this Mac."), details = text.range(of: "Batch 3 of 8")
            XCTAssertTrue(advice != nil && details != nil && advice!.upperBound <= details!.lowerBound, text)
        }
        XCTAssertEqual(heard.all, Array(repeating: .repeating, count: TraceRecovery.limitInARow), "A picture that was given up never caught up.")
        let broken = Heard()
        XCTAssertThrowsError(try GraphicsResetReport.listening({ broken.hear($0) }) {
            try TraceRecovery(wait: { _ in }).run(cancelled: { false }) { throw Self.lost(.pageFault) }
        })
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
        XCTAssertTrue(GraphicsResetReport.summary(resets: 1, of: "frame 3").contains("reset once while MacPoly rendered frame 3"))
        XCTAssertTrue(GraphicsResetReport.summary(resets: 4, of: "this").contains("4 times"))
    }
}
