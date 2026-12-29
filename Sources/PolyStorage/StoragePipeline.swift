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
        canReadAhead: ((Input) -> Bool)? = nil,
        work: @Sendable (Input) throws -> Output,
        consume: (Input, Output) throws -> Void
    ) throws {
        let cores = max(1, ProcessInfo.processInfo.activeProcessorCount)
        let window = parallel ? min(cores * 2, max(16, cores)) : 1
        let maxBatchBytes = min(memoryBudget, 128 * 1024 * 1024)
        // A small inventory can have expensive members on opposite sides of
        // the window boundary. Let the same workers take one more window of
        // pre-budgeted members, only if the entire batch fits in 1/8 of the
        // usual byte limit (at most 16 MiB). Writers and serial reads opt out.
        let lookahead = parallel && cores > 1 && canReadAhead != nil ? 2 * window : window
        var first = 0
        while first < inputs.count {
            try Task.checkCancellation()
            var total = bytes(inputs[first])
            var end = first + 1
            while end < inputs.count && end - first < lookahead {
                let (next, overflow) = total.addingReportingOverflow(bytes(inputs[end]))
                guard !overflow, next <= maxBatchBytes else { break }
                if end - first >= window {
                    guard next <= maxBatchBytes / 8, canReadAhead?(inputs[end]) == true else { break }
                }
                total = next
                end += 1
            }
            if end == first + 1 {
                let value = try autoreleasepool { try work(inputs[first]) }
                try consume(inputs[first], value)
            } else {
                let batchStart = first
                let batchCount = end - batchStart
                // Schedule largest items first with dynamic stealing across workers so a single huge member never stalls cores.
                let order = (0..<batchCount).sorted { bytes(inputs[batchStart + $0]) > bytes(inputs[batchStart + $1]) }
                let workerCount = min(cores, batchCount)
                let cursor = OSAllocatedUnfairLock(initialState: 0)
                let results = OSAllocatedUnfairLock(initialState: [Result<Output, Error>?](repeating: nil, count: batchCount))
                DispatchQueue.concurrentPerform(iterations: workerCount) { _ in
                    while true {
                        let pick = cursor.withLock { i -> Int? in
                            guard i < batchCount else { return nil }
                            defer { i += 1 }
                            return i
                        }
                        guard let pick else { break }
                        let offset = order[pick]
                        let value = autoreleasepool {
                            Result { try work(inputs[batchStart + offset]) }
                        }
                        results.withLock { $0[offset] = value }
                    }
                }
                let ordered = results.withLock { $0 }
                for offset in 0..<batchCount {
                    if offset == window { try Task.checkCancellation() }
                    try consume(inputs[batchStart + offset], ordered[offset]!.get())
                }
            }
            first = end
        }
    }
}
