import Foundation

/// Runs a single distributed source-frame queue. The host owns input preparation,
/// authorization, authenticated transport, film validation and final delivery.
/// Supply cancellable transfers with bounded I/O and release remote resources
/// when the transfer task is cancelled.
public enum DistributedDispatch {
    public typealias Film = (data: Data, sha256: String)
    public typealias Heartbeat = @Sendable () async throws -> Void
    public typealias Transfer = @Sendable (DistributedQueue.Lease, @escaping Heartbeat) async throws -> Film

    /// Classify a refusal from the peer or a failed validation. Other transport
    /// errors count as transient. Local persistence errors always propagate.
    public struct TransferFailure: LocalizedError, Sendable {
        public let reason: DistributedQueue.Failure
        public let errorDescription: String?

        public init(_ reason: DistributedQueue.Failure, _ message: String) {
            self.reason = reason
            errorDescription = message
        }
    }

    public enum DispatchError: LocalizedError, Sendable, Equatable {
        case duplicateWorker
        case waiting(String)
        case failed(String)
        case paused

        public var errorDescription: String? {
            switch self {
            case .duplicateWorker: "Each device must appear only once in the worker pool."
            case .waiting(let detail): "No eligible worker can accept the remaining frames. \(detail)"
            case .failed(let detail): "A frame failed preflight or exhausted its attempts. \(detail)"
            case .paused: "The job is paused. Resume it to continue dispatch."
            }
        }
    }

    /// Short transfers, or transports which already call queue.renew(lease) on
    /// authenticated responses. A silent peer loses its lease after 30 seconds.
    public static func run(
        queue: DistributedQueue,
        workers: [DistributedQueue.Worker],
        cancelled: @escaping @Sendable () -> Bool,
        progress: @escaping @Sendable (DistributedQueue.Receipt) -> Void,
        transfer: @escaping @Sendable (DistributedQueue.Lease) async throws -> Film
    ) async throws {
        try await run(queue: queue, workers: workers, cancelled: cancelled, progress: progress) { lease, _ in
            try await transfer(lease)
        }
    }

    /// Call heartbeat after a successful response, usually every five seconds.
    /// A timer, a running subprocess or an open socket is insufficient proof of
    /// peer liveness. Progress is emitted serially, only after the durable receipt.
    public static func run(
        queue: DistributedQueue,
        workers: [DistributedQueue.Worker],
        cancelled: @escaping @Sendable () -> Bool,
        paused: @escaping @Sendable () -> Bool = { false },
        progress: @escaping @Sendable (DistributedQueue.Receipt) -> Void,
        transfer: @escaping Transfer
    ) async throws {
        guard Set(workers.map(\.id)).count == workers.count else { throw DispatchError.duplicateWorker }
        try await withThrowingTaskGroup(of: Completion.self) { group in
            var order = workers
            var running = Set<String>()
            var lastFailure: String?
            while true {
                try await checkCancellation(queue, cancelled)
                for worker in order where !running.contains(worker.id) {
                    // A pause inhibits new leases while existing leases remain valid.
                    if paused() {
                        try await queue.pause()
                        break
                    }
                    guard let lease = try await queue.lease(for: worker) else { continue }
                    running.insert(worker.id)
                    group.addTask {
                        try await execute(lease, queue: queue, cancelled: cancelled, transfer: transfer)
                    }
                }

                // If a spare is idle, wait for the next completion rather than
                // polling it. A failed worker goes behind the available spares.
                if let result = try await group.next() {
                    switch result {
                    case .committed(let receipt):
                        running.remove(receipt.lease.workerID)
                        progress(receipt)
                    case .retry(let lease, let detail):
                        running.remove(lease.workerID)
                        if let index = order.firstIndex(where: { $0.id == lease.workerID }) {
                            let worker = order.remove(at: index)
                            order.append(worker)
                        }
                        lastFailure = "\(lease.frame.shot) frame \(lease.frame.frame), worker \(lease.workerID), attempt \(lease.attempt). \(detail)"
                    }
                    continue
                }

                let status = await queue.status(workers: workers)
                let detail = lastFailure ?? "\(status.committed) of \(status.total) frames verified."
                switch status.state {
                case .complete: return
                case .waiting: throw DispatchError.waiting(detail)
                case .failed: throw DispatchError.failed(detail)
                case .paused: throw DispatchError.paused
                case .cancelled: throw CancellationError()
                case .running:
                    // Outstanding leases from a previous dispatcher must expire
                    // or be settled before attempting the same frame again.
                    try await Task.sleep(for: .milliseconds(200))
                }
            }
        }
    }

    private enum Completion: Sendable {
        case committed(DistributedQueue.Receipt)
        case retry(DistributedQueue.Lease, String)
    }

    private static func checkCancellation(_ queue: DistributedQueue, _ cancelled: @Sendable () -> Bool) async throws {
        if Task.isCancelled || cancelled() {
            try await queue.cancel()
            throw CancellationError()
        }
    }

    /// A race loser is cancelled whenever its sibling wins. Do not mistake
    /// that structured cancellation for the user cancelling the entire job.
    private static func checkTransfer(_ queue: DistributedQueue, _ cancelled: @Sendable () -> Bool) async throws {
        try Task.checkCancellation()
        if cancelled() {
            try await queue.cancel()
            throw CancellationError()
        }
    }

    private static func execute(
        _ lease: DistributedQueue.Lease, queue: DistributedQueue,
        cancelled: @escaping @Sendable () -> Bool, transfer: @escaping Transfer
    ) async throws -> Completion {
        let film: Film
        do {
            film = try await withThrowingTaskGroup(of: Film.self) { race in
                defer { race.cancelAll() }
                race.addTask {
                    try await checkTransfer(queue, cancelled)
                    return try await transfer(lease) {
                        try await checkTransfer(queue, cancelled)
                        try await queue.renew(lease)
                    }
                }
                race.addTask {
                    while true {
                        try await Task.sleep(for: .milliseconds(200))
                        try await checkTransfer(queue, cancelled)
                        let status = await queue.status()
                        guard status.active.contains(lease) else {
                            throw DistributedQueue.QueueError.staleAttempt
                        }
                    }
                }
                guard let response = try await race.next() else { throw CancellationError() }
                return response
            }
        } catch {
            try await checkCancellation(queue, cancelled)
            let reason = (error as? TransferFailure)?.reason ?? .transient
            do {
                try await queue.fail(lease, reason: reason)
            } catch DistributedQueue.QueueError.staleAttempt {
                return .retry(lease, "The lease expired or was revoked.")
            }
            return .retry(lease, error.localizedDescription)
        }

        try await checkCancellation(queue, cancelled)
        do {
            // A full response is also proof of liveness. An expired lease cannot
            // be revived here, even if the watchdog has not had its next tick.
            try await queue.renew(lease)
            let receipt = try await queue.commit(lease, data: film.data, sha256: film.sha256)
            return .committed(receipt)
        } catch DistributedQueue.QueueError.staleAttempt {
            return .retry(lease, "Received a late response for an expired or revoked lease.")
        } catch DistributedQueue.QueueError.invalidDigest {
            // commit has already recorded invalidResult and excluded this peer.
            return .retry(lease, "The returned frame failed its integrity check.")
        }
    }
}
