import Foundation
import os

/// Long work that has to stop when its caller says so, such as shattering for a script, an extension or an agent.
@_spi(Automation) public enum Stoppable {
    /// Runs away from the threads that all tasks share. The caller blocks one while it waits, so the work must not need another.
    private final class OwnThreads: TaskExecutor {
        private let queue = DispatchQueue(label: "com.macpoly.stoppable", qos: .userInitiated, attributes: .concurrent)
        func enqueue(_ job: consuming ExecutorJob) {
            let job = UnownedJob(job)
            queue.async { job.runSynchronously(on: self.asUnownedTaskExecutor()) }
        }
    }

    private static let threads = OwnThreads()

    /// The solver looks only at its task to see whether it should stop. A script's thread has no task, and an extension also stops
    /// when its time is up. So the work gets a task of its own, and the caller's signal and the caller's task both end it.
    @_spi(Automation) public static func run<Value: Sendable>(_ cancelled: () -> Bool, _ work: @escaping @Sendable () throws -> Value) throws -> Value {
        let outcome = OSAllocatedUnfairLock<Result<Value, any Error>?>(initialState: nil), done = DispatchSemaphore(value: 0)
        func shouldStop() -> Bool { Task.isCancelled || cancelled() }
        guard !shouldStop() else { throw CancellationError() }
        let task = Task.detached(executorPreference: threads, priority: .userInitiated) {
            let result = Result { try work() }
            outcome.withLock { $0 = result }
            done.signal()
        }
        while done.wait(timeout: .now() + .milliseconds(20)) == .timedOut {
            guard !shouldStop() else {
                task.cancel()
                throw CancellationError()
            }
        }
        guard !shouldStop(), let result = outcome.withLock({ $0 }) else { throw CancellationError() }
        return try result.get()
    }
}
