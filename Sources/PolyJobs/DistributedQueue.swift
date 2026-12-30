import CryptoKit
import Foundation

/// A single frozen generation's **source frames**. The caller does preflight, pairing,
/// scene/film validation, and final delivery. This queue owns a private staging directory,
/// never the artist's output. Submit only ready source shots with independent frame inputs.
/// Keep the actor alive for the job. Reopening requires the same plan and explicit resume.
public actor DistributedQueue {
    public struct Frame: Codable, Hashable, Sendable {
        public let shot: String
        public let frame: Int
        /// Hash the exact portable manifest, including camera, settings and film.
        public let sceneDigest: String
        /// The qualified backend, device class, renderer build and shader revision.
        public let profile: String
        public let memoryBytes, cacheBytes, transferBytes: Int
        public let requiredFeatures: Set<String>
        public let pinnedWorker: String?

        public init(shot: String, frame: Int, sceneDigest: String, profile: String,
                    memoryBytes: Int = 0, cacheBytes: Int = 0, transferBytes: Int = 0,
                    requiredFeatures: Set<String> = [], pinnedWorker: String? = nil) {
            self.shot = shot
            self.frame = frame
            self.sceneDigest = sceneDigest
            self.profile = profile
            self.memoryBytes = memoryBytes
            self.cacheBytes = cacheBytes
            self.transferBytes = transferBytes
            self.requiredFeatures = requiredFeatures
            self.pinnedWorker = pinnedWorker
        }
    }

    public struct Worker: Sendable {
        public let id, profile: String
        public let memoryBytes, cacheBytes, transferBytes: Int
        public let features, cachedScenes: Set<String>

        public init(id: String, profile: String, memoryBytes: Int, cacheBytes: Int = .max,
                    transferBytes: Int = .max, features: Set<String> = [], cachedScenes: Set<String> = []) {
            self.id = id
            self.profile = profile
            self.memoryBytes = memoryBytes
            self.cacheBytes = cacheBytes
            self.transferBytes = transferBytes
            self.features = features
            self.cachedScenes = cachedScenes
        }
    }

    public struct Lease: Codable, Equatable, Sendable {
        public let jobID, workerID, attemptID: String
        public let epoch, attempt: Int
        public let frame: Frame
    }

    public struct Receipt: Codable, Equatable, Sendable {
        public let lease: Lease
        public let sha256: String
        public let bytes: Int
    }

    public enum Failure: String, Codable, Sendable {
        case transient, capacity, invalidResult, invalidInput
    }

    public enum State: String, Codable, Sendable {
        case running, waiting, paused, cancelled, failed, complete
    }

    public struct Status: Sendable {
        public let state: State
        public let committed, total: Int
        public let active: [Lease]
    }

    public enum QueueError: Error, Equatable, Sendable {
        case invalidPlan, conflictingSubmission, generationBusy, invalidJournal
        case staleAttempt, invalidDigest, invalidInput, persistenceFailed
    }

    private struct Plan: Codable, Equatable, Sendable {
        let submissionID, sourceDigest: String
        let frames: [Frame]
        let allowedWorkers: Set<String>
        let qualifiedPools: [String: Set<String>]
    }

    private struct Submission: Codable, Sendable {
        let jobID: String
        let plan: Plan
    }

    private struct Control: Codable, Sendable {
        var epoch = 1
        var state = State.running
        var revoked = Set<String>()
        var drained = Set<String>()
        var pins = [String: String]()
        var review = 0
    }

    /// Kept separate from receipts. A lease without a matching receipt after restart
    /// counts as an attempt, never as a finished frame.
    private struct Attempt: Codable, Sendable {
        let lease: Lease
        var review: Int
        let count: Int
        var failure: Failure?
        var excluded: Set<String>
    }

    private struct Active {
        let lease: Lease
        var deadline: TimeInterval
    }

    public nonisolated let jobID: String
    public nonisolated let epoch: Int
    private nonisolated let store: Store
    private let plan: Plan
    private let now: @Sendable () -> TimeInterval
    private var control: Control
    private var attempts: [Frame: Attempt]
    private var receipts: [Frame: Receipt]
    private var active = [String: Active]()

    /// Use a disposable generation-specific directory. Opening a second live writer fails.
    /// The synchronous initializer includes disk verification, so call it off the UI thread.
    public init(directory: URL, submissionID: String, sourceDigest: String, frames: [Frame],
                allowedWorkers: Set<String>, qualifiedPools: [String: Set<String>] = [:],
                now: @escaping @Sendable () -> TimeInterval = { ProcessInfo.processInfo.systemUptime }) throws {
        let plan = Plan(submissionID: submissionID, sourceDigest: sourceDigest, frames: frames,
                        allowedWorkers: allowedWorkers, qualifiedPools: qualifiedPools)
        try Self.validate(plan)
        let store = try Store(directory)
        let submission: Submission
        var control: Control
        if let previous = try store.read(Submission.self, "job.json", limit: 256 << 20) {
            guard previous.plan == plan else { throw QueueError.conflictingSubmission }
            guard var saved = try store.read(Control.self, "control.json", limit: 64 << 20),
                  (1..<Int.max).contains(saved.epoch), (0..<Int.max).contains(saved.review),
                  [.running, .paused, .cancelled].contains(saved.state) else { throw QueueError.invalidJournal }
            submission = previous
            try store.discardStaging()
            saved.epoch += 1
            if saved.state == .running { saved.state = .paused }
            control = saved
        } else {
            // A new job must never adopt an existing directory of unclaimed outputs.
            let entries = try FileManager.default.contentsOfDirectory(atPath: directory.path)
            guard entries.allSatisfy({ $0 == "control.json" }) else {
                throw QueueError.conflictingSubmission
            }
            submission = Submission(jobID: UUID().uuidString, plan: plan)
            control = Control()
            try store.save(control, "control.json")
            try store.save(submission, "job.json")
        }
        self.store = store
        self.plan = plan
        self.jobID = submission.jobID
        self.epoch = control.epoch
        self.now = now
        self.control = control
        var attempts = [Frame: Attempt]()
        for frame in frames {
            if let attempt = try store.read(Attempt.self, Store.name(frame) + ".attempt") {
                let lease = attempt.lease
                guard lease.jobID == submission.jobID, lease.epoch > 0, lease.epoch < control.epoch,
                      lease.frame == frame, (1..<Int.max).contains(lease.attempt),
                      (1...3).contains(attempt.count), (0...control.review).contains(attempt.review),
                      allowedWorkers.contains(lease.workerID),
                      (qualifiedPools[frame.shot]?.contains(lease.workerID)
                        ?? (control.pins[frame.shot] == lease.workerID)) else { throw QueueError.invalidJournal }
                attempts[frame] = attempt
            }
        }
        self.attempts = attempts
        self.receipts = store.verify(attempts)
        try store.save(control, "control.json")
    }

    private static func validate(_ plan: Plan) throws {
        func text(_ value: String) -> Bool { !value.isEmpty && value.utf8.count <= 256 }
        func digest(_ value: String) -> Bool {
            value.utf8.count == 64 && value.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) }
        }
        guard text(plan.submissionID), digest(plan.sourceDigest), (1...100_000).contains(plan.frames.count),
              (1...64).contains(plan.allowedWorkers.count), plan.allowedWorkers.allSatisfy(text) else {
            throw QueueError.invalidPlan
        }
        var shots = [String: Frame]()
        var seen = [String: Set<Int>]()
        for frame in plan.frames {
            guard text(frame.shot), text(frame.profile), digest(frame.sceneDigest),
                  seen[frame.shot, default: []].insert(frame.frame).inserted,
                  frame.memoryBytes >= 0, frame.cacheBytes >= 0, frame.transferBytes >= 0,
                  frame.requiredFeatures.count <= 64, frame.requiredFeatures.allSatisfy(text) else {
                throw QueueError.invalidPlan
            }
            if let pin = frame.pinnedWorker {
                guard plan.allowedWorkers.contains(pin), plan.qualifiedPools[frame.shot] == nil else {
                    throw QueueError.invalidPlan
                }
            }
            if let first = shots[frame.shot] {
                guard first.profile == frame.profile, first.pinnedWorker == frame.pinnedWorker else {
                    throw QueueError.invalidPlan
                }
            } else { shots[frame.shot] = frame }
        }
        guard shots.count <= 1024, plan.qualifiedPools.allSatisfy({
            shots[$0.key] != nil && !$0.value.isEmpty && $0.value.isSubset(of: plan.allowedWorkers)
        }) else { throw QueueError.invalidPlan }
    }

    public nonisolated func outputURL(for frame: Frame) -> URL {
        store.url(Store.name(frame) + ".film")
    }

    // Serialize the decision at publication with pause, cancellation and revocation.
    // File I/O runs in detached tasks. Large film staging happens *before* this gate.
    private var publishing = false
    private var waiting = [CheckedContinuation<Void, Never>]()
    private func enter() async {
        if publishing { await withCheckedContinuation { waiting.append($0) } }
        else { publishing = true }
        let time = now()
        active = active.filter { $0.value.deadline > time }
    }
    private func leave() {
        if waiting.isEmpty { publishing = false }
        else { waiting.removeFirst().resume() }
    }

    private var state: State {
        if receipts.count == plan.frames.count { return .complete }
        if control.state != .running { return control.state }
        for (frame, record) in attempts where receipts[frame] == nil {
            if record.failure == .invalidInput { return .failed }
            if record.review == control.review, record.count >= 3,
               active[record.lease.workerID]?.lease != record.lease { return .failed }
        }
        return .running
    }

    // A pinned GPU may have memory available after the owner explicitly resumes.
    // Keep invalid films and qualified-pool exclusions fenced across every review.
    private func exclusions(for frame: Frame) -> Set<String> {
        guard let record = attempts[frame] else { return [] }
        var excluded = record.excluded
        if record.failure == .capacity, record.review < control.review, plan.qualifiedPools[frame.shot] == nil {
            excluded.remove(record.lease.workerID)
        }
        return excluded
    }

    private func next(for worker: Worker) -> Frame? {
        guard active[worker.id] == nil, plan.allowedWorkers.contains(worker.id),
              !control.revoked.contains(worker.id), !control.drained.contains(worker.id) else { return nil }
        var first: Frame?
        let leased = Set(active.values.map(\.lease.frame))
        for frame in plan.frames where receipts[frame] == nil && !leased.contains(frame) {
            guard frame.profile == worker.profile, frame.memoryBytes <= worker.memoryBytes,
                  frame.cacheBytes <= worker.cacheBytes, frame.transferBytes <= worker.transferBytes,
                  frame.requiredFeatures.isSubset(of: worker.features),
                  !exclusions(for: frame).contains(worker.id) else { continue }
            if let pool = plan.qualifiedPools[frame.shot] {
                guard pool.contains(worker.id) else { continue }
            } else if let pin = frame.pinnedWorker ?? control.pins[frame.shot], pin != worker.id { continue }
            if worker.cachedScenes.contains(frame.sceneDigest) { return frame }
            if first == nil { first = frame }
            if worker.cachedScenes.isEmpty { break }
        }
        return first
    }

    public func status(workers: [Worker]? = nil) async -> Status {
        await enter()
        defer { leave() }
        var current = state
        if current == .running, active.isEmpty, let workers, !workers.contains(where: { next(for: $0) != nil }) {
            current = .waiting
        }
        return Status(state: current, committed: receipts.count, total: plan.frames.count,
                      active: active.values.map(\.lease).sorted { $0.workerID < $1.workerID })
    }

    public func receipt(for frame: Frame) -> Receipt? { receipts[frame] }

    public func lease(for worker: Worker) async throws -> Lease? {
        await enter()
        defer { leave() }
        guard state == .running, let frame = next(for: worker) else { return nil }
        let previous = attempts[frame]
        var count = previous?.count ?? 0
        // A routine pause must not reset retries. Only an explicit review after
        // all three attempts were consumed starts a new allowance.
        if count == 3 && previous?.review != control.review { count = 0 }
        let lease = Lease(jobID: jobID, workerID: worker.id, attemptID: UUID().uuidString,
                          epoch: epoch, attempt: (previous?.lease.attempt ?? 0) + 1, frame: frame)
        let record = Attempt(lease: lease, review: control.review, count: count + 1, excluded: exclusions(for: frame))
        if plan.qualifiedPools[frame.shot] == nil && control.pins[frame.shot] == nil {
            var updated = control
            updated.pins[frame.shot] = worker.id
            try await persist(updated)
        }
        try await save(record)
        active[worker.id] = Active(lease: lease, deadline: now() + 30)
        return lease
    }

    public func renew(_ lease: Lease) async throws {
        await enter()
        defer { leave() }
        guard active[lease.workerID]?.lease == lease else { throw QueueError.staleAttempt }
        active[lease.workerID]?.deadline = now() + 30
    }

    public func fail(_ lease: Lease, reason: Failure) async throws {
        await enter()
        defer { leave() }
        guard active[lease.workerID]?.lease == lease, var record = attempts[lease.frame] else {
            throw QueueError.staleAttempt
        }
        if reason == .invalidResult || reason == .capacity { record.excluded.insert(lease.workerID) }
        // An in-flight render can finish after pause and resume. An OOM still
        // needs a fresh decision made after the failure was observed.
        if reason == .capacity { record.review = control.review }
        record.failure = reason
        try await save(record)
        active[lease.workerID] = nil
    }

    /// Validate the returned film (including dimensions, samples and channel values) before
    /// calling. The queue additionally checks its transport digest and current lease.
    @discardableResult
    public func commit(_ lease: Lease, data: Data, sha256: String) async throws -> Receipt {
        let receipt = Receipt(lease: lease, sha256: sha256, bytes: data.count)
        if try await alreadyCommitted(receipt) { return receipt }
        let staged: URL
        do {
            staged = try await Task.detached { [store] in
                guard !data.isEmpty, data.count <= Store.maxFrameBytes, Store.digest(data) == sha256 else { throw QueueError.invalidDigest }
                return try store.stage(data)
            }.value
        } catch QueueError.invalidDigest {
            try await fail(lease, reason: .invalidResult)
            throw QueueError.invalidDigest
        }
        do {
            try await publish(staged, receipt)
            return receipt
        } catch {
            await Task.detached { [store] in store.discard(staged) }.value
            throw error
        }
    }

    private func alreadyCommitted(_ receipt: Receipt) async throws -> Bool {
        await enter()
        defer { leave() }
        let lease = receipt.lease
        if receipts[lease.frame] == receipt { return true }
        guard active[lease.workerID]?.lease == lease else { throw QueueError.staleAttempt }
        return false
    }

    private func publish(_ staged: URL, _ receipt: Receipt) async throws {
        await enter()
        defer { leave() }
        let lease = receipt.lease
        guard active[lease.workerID]?.lease == lease else {
            if receipts[lease.frame] == receipt {
                await Task.detached { [store] in store.discard(staged) }.value
                return
            }
            throw QueueError.staleAttempt
        }
        try await Task.detached { [store] in
            let name = Store.name(lease.frame)
            try store.publish(staged, name + ".film")
            try store.save(receipt, name + ".receipt")
        }.value
        receipts[lease.frame] = receipt
        active[lease.workerID] = nil
    }

    private func persist(_ updated: Control) async throws {
        try await Task.detached { [store] in try store.save(updated, "control.json") }.value
        control = updated
    }

    private func save(_ record: Attempt) async throws {
        try await Task.detached { [store] in
            try store.save(record, Store.name(record.lease.frame) + ".attempt")
        }.value
        attempts[record.lease.frame] = record
    }

    public func pause() async throws {
        await enter()
        defer { leave() }
        guard state == .running else { return }
        var updated = control
        updated.state = .paused
        try await persist(updated)
    }

    public func cancel() async throws {
        await enter()
        defer { leave() }
        guard state != .complete, state != .cancelled else { return }
        var updated = control
        updated.state = .cancelled
        try await persist(updated)
        active.removeAll()
    }

    /// Recheck grants and frozen inputs in the host before calling this method.
    public func resume() async throws {
        await enter()
        defer { leave() }
        guard state != .complete else { return }
        // Waiting is derived from the available workers, so its stored state
        // can still be running when the host asks to retry a pinned frame.
        if state == .running {
            guard active.isEmpty, attempts.contains(where: { frame, record in
                record.failure == .capacity && record.review == control.review && plan.qualifiedPools[frame.shot] == nil
            }) else { return }
        }
        guard !attempts.values.contains(where: { $0.failure == .invalidInput }) else {
            throw QueueError.invalidInput
        }
        var updated = control
        updated.state = .running
        updated.review += 1
        let verified = await Task.detached { [store, attempts] in store.verify(attempts) }.value
        try await persist(updated)
        receipts = verified
    }

    public func revoke(workerID: String) async throws {
        await enter()
        defer { leave() }
        guard plan.allowedWorkers.contains(workerID) else { return }
        var updated = control
        updated.revoked.insert(workerID)
        try await persist(updated)
        active[workerID] = nil
    }

    public func drain(workerID: String, enabled: Bool = true) async throws {
        await enter()
        defer { leave() }
        guard plan.allowedWorkers.contains(workerID) else { return }
        var updated = control
        if enabled { updated.drained.insert(workerID) }
        else { updated.drained.remove(workerID) }
        try await persist(updated)
    }
}

extension DistributedQueue {
    /// Names are derived locally. No worker-supplied path is consulted. Hold the lock
    /// on the opened directory across asynchronous publishing and recovery.
    private final class Store: Sendable {
        static let maxFrameBytes = 4096 * 4096 * 16
        let root: URL
        let directory: Int32

        init(_ root: URL) throws {
            guard root.isFileURL else { throw QueueError.invalidPlan }
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true,
                                                    attributes: [.posixPermissions: 0o700])
            let fd = open(root.path, O_DIRECTORY | O_NOFOLLOW | O_RDONLY | O_CLOEXEC)
            guard fd >= 0 else { throw QueueError.invalidJournal }
            guard flock(fd, LOCK_EX | LOCK_NB) == 0 else {
                close(fd)
                throw QueueError.generationBusy
            }
            self.directory = fd
            self.root = root
        }

        deinit { close(directory) }

        static func digest(_ data: Data) -> String {
            SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        }

        static func name(_ frame: Frame) -> String {
            digest(Data(frame.shot.precomposedStringWithCanonicalMapping.utf8)) + "-" + String(frame.frame)
        }

        func url(_ name: String) -> URL { root.appendingPathComponent(name) }

        func read<T: Decodable>(_ type: T.Type, _ name: String, limit: Int = 128 << 10) throws -> T? {
            guard let bytes = try bytes(name, limit: limit) else { return nil }
            return try JSONDecoder().decode(type, from: bytes)
        }

        private func bytes(_ name: String, limit: Int) throws -> Data? {
            let fd = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            if fd < 0, errno == ENOENT { return nil }
            guard fd >= 0 else { throw QueueError.invalidJournal }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, info.st_size <= limit else {
                throw QueueError.invalidJournal
            }
            let data = try FileHandle(fileDescriptor: fd, closeOnDealloc: false).read(upToCount: Int(info.st_size))
            guard data?.count == Int(info.st_size) else { throw QueueError.invalidJournal }
            return data
        }

        private func matches(_ receipt: Receipt, _ name: String) throws -> Bool {
            let fd = openat(directory, name, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
            guard fd >= 0 else { return false }
            defer { close(fd) }
            var info = stat()
            guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
                  info.st_size == receipt.bytes else { return false }
            let file = FileHandle(fileDescriptor: fd, closeOnDealloc: false)
            var hash = SHA256()
            var remaining = receipt.bytes
            while remaining > 0 {
                guard let chunk = try file.read(upToCount: min(remaining, 1 << 20)), !chunk.isEmpty else {
                    return false
                }
                remaining -= chunk.count
                hash.update(data: chunk)
            }
            return hash.finalize().map { String(format: "%02x", $0) }.joined() == receipt.sha256
        }

        func verify(_ attempts: [Frame: Attempt]) -> [Frame: Receipt] {
            var verified = [Frame: Receipt]()
            for (frame, attempt) in attempts {
                let name = Self.name(frame)
                guard let receipt = try? read(Receipt.self, name + ".receipt"),
                      receipt.lease == attempt.lease, receipt.bytes > 0, receipt.bytes <= Self.maxFrameBytes,
                      (try? matches(receipt, name + ".film")) == true else { continue }
                verified[frame] = receipt
            }
            return verified
        }

        func save<T: Encodable>(_ value: T, _ name: String) throws {
            let bytes = try JSONEncoder().encode(value)
            let limit = name == "job.json" ? 256 << 20 : name == "control.json" ? 64 << 20 : 128 << 10
            guard bytes.count <= limit else { throw QueueError.invalidPlan }
            let temp = try stage(bytes)
            try publish(temp, name)
        }

        func discard(_ staged: URL) { unlinkat(directory, staged.lastPathComponent, 0) }

        func discardStaging() throws {
            for name in try FileManager.default.contentsOfDirectory(atPath: root.path)
                where name.hasPrefix(".pending-") && UUID(uuidString: String(name.dropFirst(9))) != nil {
                guard unlinkat(directory, name, 0) == 0 else { throw QueueError.persistenceFailed }
            }
        }

        func stage(_ data: Data) throws -> URL {
            let name = ".pending-" + UUID().uuidString
            let fd = openat(directory, name, O_CREAT | O_WRONLY | O_EXCL | O_CLOEXEC, 0o600)
            guard fd >= 0 else { throw QueueError.persistenceFailed }
            defer { close(fd) }
            do {
                try FileHandle(fileDescriptor: fd, closeOnDealloc: false).write(contentsOf: data)
                guard fsync(fd) == 0 else { throw QueueError.persistenceFailed }
                return url(name)
            } catch {
                unlinkat(directory, name, 0)
                throw error
            }
        }

        func publish(_ temp: URL, _ name: String) throws {
            guard renameat(directory, temp.lastPathComponent, directory, name) == 0 else {
                unlinkat(directory, temp.lastPathComponent, 0)
                throw QueueError.persistenceFailed
            }
            guard fsync(directory) == 0 else { throw QueueError.persistenceFailed }
        }
    }
}
