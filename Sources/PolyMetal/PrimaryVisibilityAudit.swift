import Foundation
import Metal

/// This error is deliberately separate from driver errors. A second failure
/// must abort publication, never silently accept whichever image arrived last.
struct PrimaryVisibilityMismatch: LocalizedError {
    var errorDescription: String? {
        "Primary visibility differed across independent Metal dispatches. No tile was published."
    }
}

final class PrimaryVisibilityAudit {
    let buffer: MTLBuffer

    static func bytes(_ pixels: Int) -> Int { 256 + pixels * MemoryLayout<SIMD2<UInt32>>.stride }

    init(device: MTLDevice, pixels: Int) throws {
        guard pixels > 0, pixels <= (device.maxBufferLength - 256) / 8,
              let storage = device.makeBuffer(length: Self.bytes(pixels), options: .storageModeShared) else {
            throw PolyMetalError.commandExecutionFailed("Cannot allocate primary visibility history.")
        }
        storage.label = "MacPoly.PT.VisibilityBits"
        memset(storage.contents(), 0, storage.length)
        buffer = storage
    }

    /// Word zero counts verifier dispatches. Its high bit latches any mismatch.
    /// Only call after every command writing the audit has completed.
    func finish(expected: Int) throws {
        let status = buffer.contents().assumingMemoryBound(to: UInt32.self)
        guard expected > 0, Int(status.pointee) == expected else { throw PrimaryVisibilityMismatch() }
        status.pointee = 0
    }
}
