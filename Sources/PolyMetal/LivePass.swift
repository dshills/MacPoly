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
    }

    private struct State {
        var open = 0
        var failure: TraceBatchFailure?
        var slowestBand = 0.0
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
            let seconds = isBand ? buffer.gpuEndTime - buffer.gpuStartTime : 0
            let finished = state.withLock { state -> State? in
                state.open -= 1
                state.failure = state.failure ?? ownFailure
                state.slowestBand = max(state.slowestBand, seconds)
                guard state.open == 0, state.done != nil else { return nil }
                let result = state
                // `done` may hold this pass and its drawable, so letting go of it here frees both.
                state.done = nil
                return result
            }
            guard let finished else { return }
            if let failure = finished.failure { TraceBatchFailure.report(failure) }
            finished.done?(Outcome(failure: finished.failure, isGood: !accumulation.isLost, slowestBand: finished.slowestBand))
        }
    }
}

extension MetalPathTracer.ProgressiveViewportState {
    /// A band should take 10 to 20 ms: long enough to be worth its start, short enough to let other work in between.
    /// The upper limit keeps the first band after a move into thick smoke from getting very long.
    static let bandRange = 4 * 1024 ... 512 * 1024
    static let mostBands = 48

    func rowsPerBand(width: Int, height: Int) -> Int {
        max(16, bandPixels / max(1, width), (height + Self.mostBands - 1) / Self.mostBands)
    }

    /// Several passes are in flight, so go from the size that was measured and not from the current one.
    func adaptBands(from pixels: Int, slowest seconds: Double) {
        guard adaptsBands, seconds > 0, seconds < 0.010 || seconds > 0.020 else { return }
        let next = Double(pixels) * min(2, 0.015 / seconds)
        bandPixels = min(max(Int(next), Self.bandRange.lowerBound), Self.bandRange.upperBound)
    }
}
