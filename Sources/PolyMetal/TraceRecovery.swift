import Foundation
import Metal
import os

/// Lets one picture survive resets of the graphics processor. Each failed step is done again from data that is known to be good.
/// The number of attempts is limited, so a scene that always fails ends with a clear message.
final class TraceRecovery {
    /// Attempts in a row without any progress.
    static let limitInARow = 5
    /// Attempts for one picture. A long picture may meet several resets, but each one also stops every other app for a moment.
    static let limitPerPicture = 20

    private(set) var total = 0
    private var inARow = 0
    private var isRepeating = false
    private let wait: (TimeInterval) -> Void

    init(wait: @escaping (TimeInterval) -> Void = { Thread.sleep(forTimeInterval: $0) }) { self.wait = wait }

    /// Verified work was finished, so the next failure starts a new row.
    func progress() {
        inARow = 0
        caughtUp()
    }

    /// The picture is past the place where work was lost. Unlike `progress`, this does not start a new row.
    func caughtUp() {
        guard isRepeating else { return }
        isRepeating = false
        GraphicsResetReport.tell(.caughtUp)
    }

    /// Runs one step until it succeeds. The step must write only to data it starts afresh.
    func run<T>(cancelled: () -> Bool, _ step: () throws -> T) throws -> T {
        while true {
            guard !cancelled() else { throw CancellationError() }
            do {
                let result = try step()
                guard !cancelled() else { throw CancellationError() }
                return result
            } catch let failure as TraceBatchFailure { try pause(after: failure, cancelled: cancelled) }
        }
    }

    /// Returns when the work may be done again. Throws the failure itself when repeating cannot help.
    func pause(after failure: TraceBatchFailure, cancelled: () -> Bool) throws {
        guard !cancelled() else { throw CancellationError() }
        guard failure.isReset else { throw failure }
        guard inARow < Self.limitInARow, total < Self.limitPerPicture else {
            throw TraceBatchFailure(cause: nil, message: GraphicsResetReport.gaveUp(resets: total + 1, details: failure.message))
        }
        inARow += 1
        total += 1
        isRepeating = true
        GraphicsResetReport.tell(.repeating)
        let seconds = 0.25 * pow(2, Double(inARow - 1))
        Logger(subsystem: "com.macpoly", category: "Render")
            .warning("Graphics reset \(self.total) in this picture. Repeating the lost work in \(seconds) s")
        // Short slices, so that a cancel does not wait for the end of the pause.
        for _ in 0..<Int((seconds / 0.05).rounded()) {
            guard !cancelled() else { throw CancellationError() }
            wait(0.05)
        }
        guard !cancelled() else { throw CancellationError() }
    }
}

extension TraceBatchFailure {
    /// The work was lost in a reset: it hung, it was a victim of other work, or it was refused because of an earlier reset.
    /// Metal reports a refusal with the code for revoked access. Only its text tells the two apart. Should Apple change that text, a refused
    /// picture fails at once with Metal's own message, as it did before there was a recovery. The other two cases do not depend on a text.
    var isReset: Bool {
        if isTransient { return true }
        guard let cause, cause.domain == MTLCommandBufferErrorDomain, cause.code == MTLCommandBufferError.accessRevoked.rawValue else { return false }
        return cause.localizedDescription.contains("SubmissionsIgnored")
    }
}

extension PrimaryVisibilityMismatch {
    /// A buffer can also succeed and still have lost hits. Such a tile is traced once more in smaller steps.
    static func checkAgain<T>(budget: Int, cancelled: () -> Bool, retry: () -> Void, trace: (Int) throws -> T) throws -> T {
        do { return try trace(budget) } catch is PrimaryVisibilityMismatch {
            guard !cancelled() else { throw CancellationError() }
            retry()
            return try trace(min(budget, 64 * 64))
        }
    }
}

/// The last verified state of a picture that is still being traced.
final class TraceCheckpoint {
    private let live: [any MTLTexture]
    private var saved: [any MTLTexture] = []
    /// Samples in the saved state. Zero means that nothing was saved, and sample 0 overwrites whatever is there.
    private(set) var samples = 0

    init(of live: [any MTLTexture]) { self.live = live }

    /// Makes room for the copy when it is first needed. Without enough memory the picture goes on without copies, and a reset costs more.
    /// Measured: 36 bytes per pixel while tracing. The highest use of a filtered picture went from 227 to 306 MB at 2560x1600 and from
    /// 454 to 616 MB at 3840x2160, because the copy is gone before the filter starts.
    func prepare(device: any MTLDevice, hasRoom: (Int) -> Bool) -> Bool {
        guard saved.isEmpty else { return true }
        let shapes = live.map { texture in
            let shape = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: texture.pixelFormat, width: texture.width,
                                                                 height: texture.height, mipmapped: false)
            shape.storageMode = .private
            return shape
        }
        // Metal hands out more memory than there is, so ask before.
        guard hasRoom(shapes.reduce(0) { $0 + device.heapTextureSizeAndAlign(descriptor: $1).size }) else { return false }
        let copies = shapes.compactMap { shape -> (any MTLTexture)? in
            let copy = device.makeTexture(descriptor: shape)
            copy?.label = "MacPoly.PT.Checkpoint"
            return copy
        }
        guard copies.count == live.count else { return false }
        saved = copies
        return true
    }

    /// Call only after all work on the live textures has completed. `submit` waits for the copy and throws if it failed.
    /// A failed save leaves the live state good and the saved one broken, so repeat the save and do not restore.
    func save(samples count: Int, submit: ((any MTLBlitCommandEncoder) -> Void) throws -> Void) throws {
        samples = 0 // A half-written copy must never be restored.
        try submit { blit in for (from, to) in zip(self.live, self.saved) { blit.copy(from: from, to: to) } }
        samples = count
    }

    func restore(submit: ((any MTLBlitCommandEncoder) -> Void) throws -> Void) throws {
        guard samples > 0 else { return }
        try submit { blit in for (from, to) in zip(self.saved, self.live) { blit.copy(from: from, to: to) } }
    }
}
