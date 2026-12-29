import Foundation
import Metal
import os

/// This error is deliberately separate from driver errors. A second failure
/// must abort publication, never silently accept whichever image arrived last.
struct PrimaryVisibilityMismatch: LocalizedError {
    let detail: String

    init(_ detail: String = "Primary visibility differed across independent Metal dispatches.") {
        self.detail = detail
    }

    var errorDescription: String? { "\(detail) No tile was published." }
}

final class PrimaryVisibilityAudit {
    let buffer: MTLBuffer
    private let pixels: Int

    static func bytes(_ pixels: Int) -> Int { 256 + pixels * MemoryLayout<SIMD2<UInt32>>.stride }

    init(device: MTLDevice, pixels: Int) throws {
        guard pixels > 0, pixels <= (device.maxBufferLength - 256) / 8,
              let storage = device.makeBuffer(length: Self.bytes(pixels), options: .storageModeShared) else {
            throw PolyMetalError.commandExecutionFailed("Cannot allocate primary visibility history.")
        }
        storage.label = "MacPoly.PT.VisibilityBits"
        memset(storage.contents(), 0, storage.length)
        buffer = storage
        self.pixels = pixels
    }

    // Older histories could omit active samples after adaptive warmup.
    static func checkpointSuffix(samples: Int) -> String { samples > 16 ? "-tail-v1" : "" }

    /// Only after a complete, successful replay. The GPU records an
    /// explicit stop for each converged pixel. Any active pixel keeps
    /// the next window, even one at the far edge of the last row.
    var allStopped: Bool {
        let history = buffer.contents().advanced(by: 256).assumingMemoryBound(to: SIMD2<UInt32>.self)
        for index in 0..<pixels where history[index].x & 0x8000_0000 == 0 { return false }
        return true
    }

    /// Word zero counts verifier dispatches. Its high bit latches any mismatch.
    /// Only call after every command writing the audit has completed.
    func finish(expected: Int, left: Int, top: Int, start: Int, stride: Int) throws {
        let status = buffer.contents().assumingMemoryBound(to: UInt32.self)
        guard expected > 0, Int(status.pointee) == expected else {
            let reason: String
            switch status[1] {
            case 1: reason = "Missing transport sample"
            case 2: reason = "Replay hit a surface that transport missed"
            case 3: reason = "Replay missed a surface that transport hit"
            case 4: reason = "Nonconsecutive transport samples"
            default: reason = "Incomplete visibility replay"
            }
            let detail: String
            if status[1] == 0 {
                detail = "\(reason). Received \(status[0] & 0x7fff_ffff) of \(expected) dispatches."
            } else {
                let x = left + Int(status[2]), y = top + Int(status[3])
                detail = "\(reason) at pixel (\(x), \(y)), sample \(start + Int(status[4]) * stride)."
            }
            Logger(subsystem: "com.macpoly", category: "Render").warning("\(detail, privacy: .public)")
            throw PrimaryVisibilityMismatch(detail)
        }
        status.pointee = 0
    }
}
