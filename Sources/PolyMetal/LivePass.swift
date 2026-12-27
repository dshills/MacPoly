import Foundation
import Metal
import os

/// The passes that were added up since the picture last started afresh. Once one of them is lost, none of the later ones is good either.
final class LiveAccumulation: Sendable {
    private let lost = OSAllocatedUnfairLock(initialState: false)
    var isLost: Bool { lost.withLock { $0 } }
    fileprivate func lose() { lost.withLock { $0 = true } }
}

/// One pass of the live view. It counts, and its frame reaches the screen, only after all its command buffers have completed.
final class LivePass: Sendable {
    struct Outcome: Sendable {
        /// Nil when this pass itself went well.
        let failure: TraceBatchFailure?
        /// Whether the picture holds only complete passes.
        let isGood: Bool
        /// GPU time of the slowest band, or 0 without bands.
        let slowestBand: Double
        /// GPU time from the start of the first command buffer to the end of the last, in seconds.
        let duration: Double
    }

    private struct State {
        var open = 0
        var failure: TraceBatchFailure?
        var slowestBand = 0.0
        var start = Double.infinity
        var end = 0.0
        var done: (@Sendable (Outcome) -> Void)?
    }

    let accumulation: LiveAccumulation
    /// The size of its bands, to judge their time by.
    let bandPixels: Int
    private let simulatedFailure: (@Sendable (any MTLCommandBuffer) -> NSError?)?
    private let state = OSAllocatedUnfairLock(initialState: State())

    init(accumulation: LiveAccumulation, bandPixels: Int, simulatedFailure: (@Sendable (any MTLCommandBuffer) -> NSError?)?) {
        self.accumulation = accumulation
        self.bandPixels = bandPixels
        self.simulatedFailure = simulatedFailure
    }

    /// Call before the buffer is committed.
    func track(band buffer: any MTLCommandBuffer) {
        state.withLock { $0.open += 1 }
        watch(buffer, isBand: true)
    }

    /// The frame is the last buffer of its pass. `done` runs once, off the main thread, in the order of the frames.
    func track(frame buffer: any MTLCommandBuffer, done: @escaping @Sendable (Outcome) -> Void) {
        // In one step. Otherwise the last band could finish in between and end the pass before its frame.
        state.withLock { state in
            state.open += 1
            state.done = done
        }
        watch(buffer, isBand: false)
    }

    private func watch(_ buffer: any MTLCommandBuffer, isBand: Bool) {
        buffer.addCompletedHandler { [self] buffer in
            let simulated = simulatedFailure?(buffer)
            var failure: TraceBatchFailure?
            if buffer.status != .completed || simulated != nil {
                let error = buffer.error as NSError? ?? simulated
                failure = TraceBatchFailure(cause: error, message: "\(buffer.label ?? "Live pass"): \(error?.localizedDescription ?? "not completed")")
                accumulation.lose()
            }
            let ownFailure = failure
            let start = buffer.gpuStartTime, end = buffer.gpuEndTime
            let seconds = isBand ? end - start : 0
            let finished = state.withLock { state -> State? in
                state.open -= 1
                state.failure = state.failure ?? ownFailure
                state.slowestBand = max(state.slowestBand, seconds)
                state.start = min(state.start, start)
                state.end = max(state.end, end)
                guard state.open == 0, state.done != nil else { return nil }
                let result = state
                // `done` may hold this pass and its drawable, so letting go of it here frees both.
                state.done = nil
                return result
            }
            guard let finished else { return }
            if let failure = finished.failure { TraceBatchFailure.report(failure) }
            finished.done?(Outcome(failure: finished.failure, isGood: !accumulation.isLost, slowestBand: finished.slowestBand,
                                   duration: max(0, finished.end - finished.start)))
        }
    }
}

/// Commits the live view's command buffers in the order they were sent, and a band of a traced picture only while nothing else sent here
/// runs. Buffers without tracing may still overlap each other. Sending never waits for the graphics chip.
///
/// It is a precaution: finished pictures lost surfaces when two traced command buffers were in flight. See `traceRegion`.
final class LiveTraceOrder<Buffer>: @unchecked Sendable {
    private struct State {
        var waiting: [(buffer: Buffer, alone: Bool)] = []
        var running = 0
        /// The one that runs is a band.
        var runsAlone = false
        /// Only one thread commits at a time, or two buffers could change places.
        var isCommitting = false
    }

    private let state = OSAllocatedUnfairLock(uncheckedState: State())
    private let reserve: @Sendable (Buffer) -> Void
    private let commit: @Sendable (Buffer, @escaping @Sendable () -> Void) -> Void

    /// - Parameters:
    ///   - reserve: Keeps the buffer's place among all work of its queue. Called under a lock, so it must not send anything.
    ///   - commit: Starts the buffer and calls back once when it has ended, well or not, from any thread.
    init(reserve: @escaping @Sendable (Buffer) -> Void, commit: @escaping @Sendable (Buffer, @escaping @Sendable () -> Void) -> Void) {
        self.reserve = reserve
        self.commit = commit
    }

    /// Whatever was sent is committed sooner or later, also when the view is gone: the buffer that runs keeps this object.
    func send(bands: [Buffer], frame: Buffer) {
        state.withLockUnchecked { state in
            for band in bands {
                reserve(band)
                state.waiting.append((band, true))
            }
            reserve(frame)
            state.waiting.append((frame, false))
        }
        commitNext()
    }

    private func commitNext() {
        let mayCommit = state.withLockUnchecked { state in
            guard !state.isCommitting else { return false }
            state.isCommitting = true
            return true
        }
        guard mayCommit else { return }
        // A loop, because a buffer may end before its `commit` returns.
        while let next = takeNext() {
            commit(next) { [self] in
                state.withLockUnchecked { $0.running -= 1 }
                commitNext()
            }
        }
    }

    private func takeNext() -> Buffer? {
        state.withLockUnchecked { state in
            guard let next = state.waiting.first, state.running == 0 || !next.alone && !state.runsAlone else {
                state.isCommitting = false
                return nil
            }
            state.waiting.removeFirst()
            state.running += 1
            state.runsAlone = next.alone
            return next.buffer
        }
    }
}

extension LiveTraceOrder where Buffer == any MTLCommandBuffer {
    /// For the buffers of one queue. Other work on it, such as a click, still comes after everything that was sent before.
    convenience init() {
        self.init(reserve: { $0.enqueue() }, commit: { buffer, ended in
            buffer.addCompletedHandler { _ in ended() }
            buffer.commit()
        })
    }
}

/// The bands of one traced frame. They wait here until the frame is ready, so a frame that is given up leaves no work behind that still
/// uses its memory.
final class LiveTraceFrame<Buffer> {
    private var bands: [Buffer] = []

    func hold(_ band: Buffer) { bands.append(band) }

    func drop() { bands = [] }

    func send(_ frame: Buffer, to order: LiveTraceOrder<Buffer>) {
        order.send(bands: bands, frame: frame)
        bands = []
    }
}

extension MetalPathTracer.ProgressiveViewportState {
    /// The sizes of a band. With smoke the upper limit keeps the first band after a move into thick smoke from getting very long.
    /// Without smoke a fast scene may go in one piece.
    var bandRange: ClosedRange<Int> { 4 * 1024 ... (tracesSmoke ? 512 * 1024 : 64 * 1024 * 1024) }
    /// How long the slowest band may take, in seconds: long enough to be worth its start, short enough to let other work in between.
    /// Without smoke rows differ more, and on an M1 Pro each band added 1.6 ms to a pass. So those bands are longer.
    var bandTime: ClosedRange<Double> { tracesSmoke ? 0.010 ... 0.020 : 0.040 ... 0.080 }
    static let mostBands = 48

    func rowsPerBand(width: Int, height: Int) -> Int {
        max(16, min(bandPixels, bandRange.upperBound) / max(1, width), (height + Self.mostBands - 1) / Self.mostBands)
    }

    /// Several passes are in flight, so go from the size that was measured and not from the current one.
    func adaptBands(from pixels: Int, slowest seconds: Double) {
        guard adaptsBands, seconds > 0, !bandTime.contains(seconds) else { return }
        let next = Double(pixels) * min(2, (bandTime.lowerBound + bandTime.upperBound) / 2 / seconds)
        bandPixels = min(max(Int(next), bandRange.lowerBound), bandRange.upperBound)
    }
}
