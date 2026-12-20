import Foundation
import os

/// Bounded windows keep large packages from launching every member at once.
/// Workers only compute independent values. Publication, memory accounting and
/// first-error selection are always in the caller's input order.
enum StoragePipeline {
    private static let signposter = OSSignposter(subsystem: "com.macpoly.PolyStorage", category: "Package")

    static func measure<Value>(_ name: StaticString, _ work: () throws -> Value) rethrows -> Value {
        guard signposter.isEnabled else { return try work() }
        let interval = signposter.beginInterval(name, id: signposter.makeSignpostID())
        defer { signposter.endInterval(name, interval) }
        return try work()
    }

    static func process<Input: Sendable, Output: Sendable>(
        _ inputs: [Input],
        parallel: Bool = true,
        memoryBudget: UInt64 = .max,
        bytes: (Input) -> UInt64 = { _ in 0 },
        work: @Sendable (Input) throws -> Output,
        consume: (Input, Output) throws -> Void
    ) throws {
        let window = parallel ? min(8, ProcessInfo.processInfo.activeProcessorCount) : 1
        let maxBatchBytes = min(memoryBudget, 128 * 1024 * 1024)
        var first = 0
        while first < inputs.count {
            try Task.checkCancellation()
            var total = bytes(inputs[first])
            var end = first + 1
            while end < inputs.count && end - first < window {
                let (next, overflow) = total.addingReportingOverflow(bytes(inputs[end]))
                guard !overflow, next <= maxBatchBytes else { break }
                total = next
                end += 1
            }
            if end == first + 1 {
                let value = try autoreleasepool { try work(inputs[first]) }
                try consume(inputs[first], value)
            } else {
                let batch = inputs[first..<end]
                let results = OSAllocatedUnfairLock(initialState: [Result<Output, Error>?](repeating: nil, count: batch.count))
                DispatchQueue.concurrentPerform(iterations: batch.count) { offset in
                    // Dispatch workers can outlive the document. Drain temporary
                    // Foundation objects while retaining only the returned value.
                    let value = autoreleasepool {
                        Result { try work(batch[batch.startIndex + offset]) }
                    }
                    results.withLock { $0[offset] = value }
                }
                // concurrentPerform joins all workers, each of which writes one slot.
                let ordered = results.withLock { $0 }
                for (offset, input) in batch.enumerated() {
                    try consume(input, ordered[offset]!.get())
                }
            }
            first = end
        }
    }
}
