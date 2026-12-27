import Foundation
import Metal
import os
import XCTest
@testable import PolyMetal

/// Checks live submissions with a real queue and with controlled completion timing.
final class LiveTraceOrderTests: XCTestCase {
    func testMetalReadbackFollowsAllReservedBandsAndFrames() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("Metal is unavailable.") }
        let queue = try XCTUnwrap(device.makeCommandQueue())
        let pixels = try XCTUnwrap(device.makeBuffer(length: 48, options: .storageModeShared))
        let result = try XCTUnwrap(device.makeBuffer(length: 48, options: .storageModeShared))
        let order = LiveTraceOrder<any MTLCommandBuffer>()

        func fill(_ start: Int, _ value: UInt8) throws -> any MTLCommandBuffer {
            let buffer = try XCTUnwrap(queue.makeCommandBuffer())
            let encoder = try XCTUnwrap(buffer.makeBlitCommandEncoder())
            encoder.fill(buffer: pixels, range: start..<48, value: value)
            encoder.endEncoding()
            return buffer
        }

        // Overlapping writes expose an out-of-order commit. Each band and frame leaves eight bytes behind.
        for start in [0, 24] {
            let frame = LiveTraceFrame<any MTLCommandBuffer>()
            frame.hold(try fill(start, UInt8(start + 1)))
            frame.hold(try fill(start + 8, UInt8(start + 9)))
            frame.send(try fill(start + 16, UInt8(start + 17)), to: order)
        }
        // An independent readback, like picking in the viewport, bypasses the frame scheduler.
        let read = try XCTUnwrap(queue.makeCommandBuffer())
        let encoder = try XCTUnwrap(read.makeBlitCommandEncoder())
        encoder.copy(from: pixels, sourceOffset: 0, to: result, destinationOffset: 0, size: 48)
        encoder.endEncoding()
        let finished = expectation(description: "readback")
        read.addCompletedHandler { _ in finished.fulfill() }
        read.commit()
        wait(for: [finished], timeout: 10)
        guard read.status == .completed else { return XCTFail("Metal readback did not complete.") }
        XCTAssertEqual(Data(bytes: result.contents(), count: 48), Data((0..<48).map { UInt8(($0 / 8) * 8 + 1) }))
    }

    /// Memory that a command buffer keeps until it has ended or is let go.
    private final class Scratch: Sendable {}

    /// Behaves like a command buffer: it keeps its handlers and memory until it ends, or until it is let go without a commit.
    private final class Fake: @unchecked Sendable {
        let name: String, isBand: Bool
        private let lock = NSLock()
        private var handlers: [@Sendable () -> Void] = [], scratch: Scratch?
        init(_ name: String, band: Bool = false, scratch: Scratch? = nil) { (self.name, isBand, self.scratch) = (name, band, scratch) }

        func whenEnded(_ handler: @escaping @Sendable () -> Void) { lock.withLock { handlers.append(handler) } }
        func end() {
            let all = lock.withLock { defer { (handlers, scratch) = ([], nil) }; return handlers }
            for handler in all { handler() }
        }
    }

    /// Stands in for the queue. Buffers run until a test ends them, unless `atOnce` ends them inside their commit.
    private final class Chip: @unchecked Sendable {
        private let lock = NSLock(), atOnce: Bool
        private var reservedNames: [String] = [], committedNames: [String] = [], active: [Fake] = [], broken = false
        var started: (@Sendable (Fake) -> Void)?
        init(atOnce: Bool = false) { self.atOnce = atOnce }

        var reserved: [String] { lock.withLock { reservedNames } }
        var committed: [String] { lock.withLock { committedNames } }
        var running: [String] { lock.withLock { active.map(\.name) } }
        /// A band ran together with something else.
        var hadCompany: Bool { lock.withLock { broken } }

        func order() -> LiveTraceOrder<Fake> {
            LiveTraceOrder(reserve: { [self] fake in lock.withLock { reservedNames.append(fake.name) } }, commit: { [self] fake, ended in
                fake.whenEnded(ended)
                lock.withLock {
                    committedNames.append(fake.name)
                    active.append(fake)
                    if active.count > 1, active.contains(where: \.isBand) { broken = true }
                }
                if atOnce { end(fake.name) }
                started?(fake)
            })
        }

        func end(_ name: String) {
            let fake = lock.withLock { active.firstIndex { $0.name == name }.map { active.remove(at: $0) } }
            guard let fake else { return XCTFail("\(name) does not run.") }
            fake.end()
        }
    }

    private struct NoBuffer: Error {}

    private func bands(_ frame: Int, _ count: Int) -> [Fake] { (0..<count).map { Fake("\(frame).\($0)", band: true) } }

    func testBandsRunOneAtATimeAndFramesKeepTheirOrder() {
        let chip = Chip(), order = chip.order()
        for frame in 1...3 { order.send(bands: bands(frame, 3), frame: Fake("frame \(frame)")) }
        let expected = (1...3).flatMap { ["\($0).0", "\($0).1", "\($0).2", "frame \($0)"] }
        XCTAssertEqual(chip.reserved, expected, "All places are taken at once, so a click comes after them.")
        for (i, name) in expected.enumerated() {
            XCTAssertEqual(chip.committed, Array(expected[...i]))
            XCTAssertEqual(chip.running, [name])
            chip.end(name)
        }
        XCTAssertEqual(chip.committed, expected)
        XCTAssertFalse(chip.hadCompany)
    }

    func testFramesWithoutTracingStillOverlapButNeverOvertake() {
        let chip = Chip(), order = chip.order()
        for name in ["a", "b", "c"] { order.send(bands: [], frame: Fake(name)) }
        XCTAssertEqual(chip.running, ["a", "b", "c"], "Without bands nothing waits.")
        order.send(bands: bands(1, 1), frame: Fake("traced"))
        order.send(bands: [], frame: Fake("d"))
        chip.end("b")
        chip.end("a")
        XCTAssertEqual(chip.running, ["c"], "A band waits for everything before it, and what follows waits behind it.")
        chip.end("c")
        XCTAssertEqual(chip.running, ["1.0"])
        chip.end("1.0")
        XCTAssertEqual(chip.running, ["traced", "d"])
        XCTAssertFalse(chip.hadCompany)
    }

    /// Sending returns although nothing ends, and the queue has room for all buffers of the most frames, so the main thread never waits.
    @MainActor
    func testManyBandsNeverHoldTheSender() {
        let chip = Chip(), order = chip.order(), most = MetalPathTracer.ProgressiveViewportState.mostBands
        let frames = MetalViewportRenderer.maxInFlightFrames
        for frame in 1...frames { order.send(bands: bands(frame, most), frame: Fake("frame \(frame)")) }
        XCTAssertEqual(chip.committed, ["1.0"])
        XCTAssertEqual(chip.reserved.count, frames * (most + 1))
        XCTAssertLessThan(chip.reserved.count, MetalViewportRenderer.maxCommandBuffers, "Clicks and captures need room too.")
        let state = MetalPathTracer.ProgressiveViewportState()
        state.bandPixels = 1
        for (width, height) in [(1, 1), (48, 48), (640, 767), (641, 769), (5120, 2880), (16, 16_384)] {
            let rows = state.rowsPerBand(width: width, height: height)
            XCTAssertLessThanOrEqual((height + rows - 1) / rows, most, "\(width)×\(height)")
        }
    }

    func testAnAbandonedFrameLeavesNothingBehind() {
        let chip = Chip(), order = chip.order()
        weak var scratch: Scratch?
        let returned = OSAllocatedUnfairLock(initialState: 0)
        do {
            let memory = Scratch(), traced = LiveTraceFrame<Fake>(), frame = Fake("given up")
            scratch = memory
            for band in 0..<3 { traced.hold(Fake("lost \(band)", band: true, scratch: memory)) }
            // The frame gives the memory back when it has ended. It never does.
            frame.whenEnded { [memory] in withExtendedLifetime(memory) { returned.withLock { $0 += 1 } } }
        }
        XCTAssertNil(scratch, "Nothing keeps the memory of a frame that was given up.")
        XCTAssertEqual(returned.withLock { $0 }, 0)
        XCTAssertEqual(chip.reserved, [], "A place without a commit would stop the queue.")
        order.send(bands: bands(1, 1), frame: Fake("next"))
        chip.end("1.0")
        chip.end("next")
        XCTAssertEqual(chip.committed, ["1.0", "next"])
    }

    /// The tracer gives its memory back at once when it cannot make another band. No band that uses it may be under way then.
    func testNoBandRunsWhenTheNextOneCannotBeMade() {
        for failing in 0..<4 {
            let chip = Chip(), order = chip.order(), traced = LiveTraceFrame<Fake>()
            weak var scratch: Scratch?
            func encode() throws {
                let memory = Scratch()
                scratch = memory
                for band in 0..<4 {
                    if band == failing { throw NoBuffer() }
                    traced.hold(Fake("1.\(band)", band: true, scratch: memory))
                }
            }
            XCTAssertThrowsError(try encode())
            XCTAssertEqual(chip.committed, [])
            traced.drop()
            XCTAssertNil(scratch, "failing \(failing)")
            // The same frame goes on with the normal picture.
            traced.send(Fake("normal picture"), to: order)
            XCTAssertEqual(chip.running, ["normal picture"])
            chip.end("normal picture")
        }
    }

    /// A failed command buffer calls its handlers too. The rest must follow, or the view would stop.
    func testWorkGoesOnAfterAFailedBuffer() {
        let failed: Set<String> = ["1.1", "frame 1", "2.0"], good = OSAllocatedUnfairLock(initialState: [String]())
        let chip = Chip(), order = chip.order()
        var all: [String] = []
        for frame in 1...2 {
            let bands = bands(frame, 2), last = Fake("frame \(frame)")
            for fake in bands + [last] {
                all.append(fake.name)
                fake.whenEnded { [name = fake.name] in if !failed.contains(name) { good.withLock { $0.append(name) } } }
            }
            order.send(bands: bands, frame: last)
        }
        for name in all { chip.end(name) }
        XCTAssertEqual(chip.committed, all)
        XCTAssertEqual(good.withLock { $0 }, ["1.0", "2.1", "frame 2"])
    }

    /// The view closes or gets another device while frames wait. They still end, so their places in flight come back.
    func testWaitingFramesEndAfterTheViewIsGone() {
        let chip = Chip(), places = OSAllocatedUnfairLock(initialState: 3)
        weak var old: LiveTraceOrder<Fake>?
        do {
            let order = chip.order()
            old = order
            for frame in 1...3 {
                let last = Fake("frame \(frame)")
                places.withLock { $0 -= 1 }
                last.whenEnded { places.withLock { $0 += 1 } }
                order.send(bands: bands(frame, 2), frame: last)
            }
        }
        XCTAssertNotNil(old, "The band that runs keeps it.")
        let other = Chip(), next = other.order()
        next.send(bands: bands(9, 1), frame: Fake("frame 9"))
        XCTAssertEqual(other.running, ["9.0"], "Another queue does not wait for the old one.")
        while let name = chip.running.first { chip.end(name) }
        XCTAssertEqual(chip.committed.count, 9)
        XCTAssertEqual(places.withLock { $0 }, 3)
        XCTAssertNil(old, "Nothing is left when all is done.")
    }

    /// Buffers can end inside their own commit, and a finished one can send the next frame.
    func testEndingAndSendingInsideACommit() {
        let chip = Chip(atOnce: true), order = chip.order()
        order.send(bands: bands(1, 20_000), frame: Fake("frame"))
        XCTAssertEqual(chip.committed.count, 20_001, "Without a call inside a call for each one.")
        XCTAssertEqual(chip.committed, chip.reserved)

        let slow = Chip(), chain = slow.order(), first = Fake("frame 1")
        first.whenEnded { chain.send(bands: [Fake("2.0", band: true)], frame: Fake("frame 2")) }
        chain.send(bands: [], frame: first)
        slow.end("frame 1")
        XCTAssertEqual(slow.running, ["2.0"])
        slow.end("2.0")
        slow.end("frame 2")
        XCTAssertEqual(slow.committed, ["frame 1", "2.0", "frame 2"])
    }

    /// The memory of a frame may serve the next one only after its last buffer.
    func testScratchMemoryComesBackAfterTheWholeFrame() {
        let chip = Chip(), order = chip.order(), pool = OSAllocatedUnfairLock(initialState: [Scratch]())
        weak var scratch: Scratch?
        do {
            let memory = Scratch(), traced = LiveTraceFrame<Fake>(), frame = Fake("frame 1")
            scratch = memory
            for band in 0..<2 { traced.hold(Fake("1.\(band)", band: true, scratch: memory)) }
            frame.whenEnded { [memory] in pool.withLock { $0.append(memory) } }
            traced.send(frame, to: order)
        }
        order.send(bands: bands(2, 1), frame: Fake("frame 2"))
        for name in ["1.0", "1.1"] {
            XCTAssertNotNil(scratch)
            XCTAssertTrue(pool.withLock { $0.isEmpty }, "\(name) still uses it.")
            chip.end(name)
        }
        XCTAssertTrue(pool.withLock { $0.isEmpty })
        chip.end("frame 1")
        XCTAssertTrue(pool.withLock { $0.first } === scratch)
        pool.withLock { $0 = [] }
        XCTAssertNil(scratch, "Neither the order nor a finished buffer keeps it.")
    }

    /// Completions come from other threads while more is sent. The rules hold however they fall.
    func testCompletionsFromOtherThreads() {
        let chip = Chip(), order = chip.order(), group = DispatchGroup(), threads = DispatchQueue(label: "ends", attributes: .concurrent)
        chip.started = { fake in threads.async { chip.end(fake.name) } }
        for frame in 0..<600 {
            let last = Fake("frame \(frame)")
            group.enter()
            last.whenEnded { group.leave() }
            order.send(bands: bands(frame, frame % 4), frame: last)
        }
        XCTAssertEqual(group.wait(timeout: .now() + 30), .success, "The sender can wait for its last frame.")
        XCTAssertEqual(chip.committed, chip.reserved)
        XCTAssertEqual(chip.committed.count, 600 + 150 * (0 + 1 + 2 + 3))
        XCTAssertFalse(chip.hadCompany)
        XCTAssertEqual(chip.running, [])
    }
}
