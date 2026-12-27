import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyStorage

// MARK: - Thread-Safe Progress Stream Broadcaster

private final class ProgressBroadcaster: Sendable {
    private let subscribers = OSAllocatedUnfairLock<[UUID: AsyncStream<RenderJobProgress>.Continuation]>(initialState: [:])

    func makeStream() -> AsyncStream<RenderJobProgress> {
        let token = UUID()
        return AsyncStream { continuation in
            subscribers.withLock { map in
                map[token] = continuation
            }
            continuation.onTermination = { [weak self] _ in
                self?.subscribers.withLock { map in
                    _ = map.removeValue(forKey: token)
                }
            }
        }
    }

    func yield(_ progress: RenderJobProgress) {
        let continuations = subscribers.withLock { Array($0.values) }
        for cont in continuations {
            cont.yield(progress)
        }
    }
}

// MARK: - Render Job Queue Actor (REND-03 / ARCH-02)

/// Application-wide render job queue independent of document window lifetimes (`REND-03`).
///
/// Guarantees:
/// - Each submitted job holds an immutable frozen `DocumentSnapshot`, surviving document edits and window close.
/// - Runs 1 full-resolution render job at a time by default (`ARCH-02`).
/// - Never holds the actor lock during CPU evaluation, GPU rendering, or disk I/O (`ARCH-02`).
/// - Immediate preflight validation in `submit(_:)` and fast cooperative cancellation (`<= 250ms`).
public actor RenderJobQueue {
    /// Resolve folder aliases off the actor. Sequences in one directory share a
    /// manifest even if their frame ranges and filename prefixes are disjoint.
    private struct Destination: Sendable {
        let resolvedPath: String
        let directory: String
        let target: RenderOutputTarget

        init(_ target: RenderOutputTarget) {
            resolvedPath = target.outputDirectory.resolvingSymlinksInPath().standardizedFileURL.path
            directory = resolvedPath.lowercased()
            self.target = target
        }

        // A parent symlink can change after submission. Check it again off the actor.
        var stillResolvesToReservedDirectory: Bool { Destination(target).resolvedPath == resolvedPath }

        func overlaps(_ other: Destination) -> Bool {
            guard directory == other.directory else { return false }
            switch (target, other.target) {
            case (.sequence, .sequence): return true
            case let (.singleFrame(_, a), .singleFrame(_, b)):
                return a.lastPathComponent.lowercased() == b.lastPathComponent.lowercased()
            case let (.singleFrame(_, file), .sequence):
                return Self.sequence(other.target, contains: file)
            case let (.sequence, .singleFrame(_, file)):
                return Self.sequence(target, contains: file)
            }
        }

        private static func sequence(_ target: RenderOutputTarget, contains file: URL) -> Bool {
            let name = file.lastPathComponent.lowercased()
            if name == RenderSequenceManifest.defaultFilename { return true }
            // frameFilename uses %04d, so the signed low 32 bits can wrap even
            // for a valid nonnegative frame. Find the first matching residue
            // in the range, then check the actual spelling (including padding).
            let prefix = target.frameFilename(for: 0).lowercased().dropLast("0000.png".count)
            guard name.hasPrefix(prefix), name.hasSuffix(".png"),
                  let number = Int32(name.dropFirst(prefix.count).dropLast(4)) else { return false }
            let start = target.startFrame, end = target.endFrame
            let offset = UInt32(truncatingIfNeeded: number) &- UInt32(truncatingIfNeeded: start)
            guard start >= 0, end >= start, Int(offset) <= end - start else { return false }
            return target.frameFilename(for: start + Int(offset)).lowercased() == name
        }
    }

    private struct JobRecord {
        /// Inputs of a queued job. The request holds a whole document snapshot, so the record gives it up
        /// when the job starts or is cancelled, and only `progress` outlives the job.
        struct Work {
            let request: RenderJobRequest
            let preflight: RenderPreflightSummary
            let backend: any FrameRenderBackend
            let destination: Destination
        }
        var work: Work?
        let cancellationToken: RenderCancellationToken
        var progress: RenderJobProgress
        var task: Task<Void, Never>?
    }

    private let maxConcurrentJobs: Int
    private let fileSystem: any StorageFileSystem
    private let evaluator: SceneEvaluator
    private let backendProvider: @Sendable () throws -> any FrameRenderBackend
    private var cachedBackend: (any FrameRenderBackend)?

    private var jobs: [RenderJobID: JobRecord] = [:]
    private var jobOrder: [RenderJobID] = []
    private var pendingQueue: [RenderJobID] = []
    private var running: [RenderJobID: Destination] = [:]
    // Keep each detached step cancellable until submit either registers the job or exits.
    private var submissions: [RenderJobID: @Sendable () -> Void] = [:]
    private var completionWaiters: [RenderJobID: [CheckedContinuation<RenderJobProgress, Never>]] = [:]

    private let broadcaster = ProgressBroadcaster()

    public init(
        backend: (any FrameRenderBackend)? = nil,
        backendProvider: (@Sendable () throws -> any FrameRenderBackend)? = nil,
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        evaluator: SceneEvaluator = SceneEvaluator(priority: .background),
        maxConcurrentJobs: Int = 1
    ) {
        self.cachedBackend = backend
        if let backend {
            self.backendProvider = { backend }
        } else if let backendProvider {
            self.backendProvider = backendProvider
        } else {
            self.backendProvider = { try MetalFrameRenderBackend() }
        }
        self.fileSystem = fileSystem
        self.evaluator = evaluator
        self.maxConcurrentJobs = max(1, maxConcurrentJobs)
    }

    // MARK: - Submission & Preflight

    /// Runs preflight validation off the actor and enqueues the frozen render job if valid.
    /// Throws immediately on missing assets, invalid camera/clip/range/dimensions, collisions,
    /// stale resume manifests, insufficient disk space, blocking evaluation errors, or missing Metal device.
    public func submit(
        _ request: RenderJobRequest,
        backend backendOverride: (any FrameRenderBackend)? = nil
    ) async throws -> RenderJobID {
        let jobID = RenderJobID()
        let token = RenderCancellationToken()
        defer { submissions.removeValue(forKey: jobID) }

        // The worker may already have finished when cancelAll wins the actor.
        // Check the submission token on this actor before accepting either result.
        func checkSubmission() throws {
            if token.isCancelled || Task.isCancelled { throw RenderJobError.cancelled }
        }
        try checkSubmission()
        let fs = self.fileSystem
        let eval = self.evaluator

        // Resolve/validate backend availability without holding the actor across Metal shader compile.
        let resolvedBackend: any FrameRenderBackend
        if let backendOverride {
            resolvedBackend = backendOverride
        } else if let existing = cachedBackend {
            resolvedBackend = existing
        } else {
            let provider = self.backendProvider
            let creation = Task.detached(priority: .userInitiated) {
                try Task.checkCancellation()
                return try provider()
            }
            submissions[jobID] = { token.cancel(); creation.cancel() }
            let result = await creation.result
            try checkSubmission()
            let created = try result.get()
            if cachedBackend == nil {
                cachedBackend = created
            }
            resolvedBackend = cachedBackend ?? created
        }

        if let reason = RenderJobRunner.sequenceMismatch(request, backend: resolvedBackend) {
            if request.collisionPolicy == .resume { throw RenderJobError.staleResumeManifest(reason) }
            throw PolyCoreError.invalidOperation(reason)
        }

        // Run preflight validation off the actor so concurrent progress/cancel queries stay responsive.
        let validation = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            let plan = try RenderJobRunner.preflight(
                request: request,
                fileSystem: fs,
                evaluator: eval,
                largestSide: resolvedBackend.largestSide
            )
            return (plan, Destination(request.target))
        }
        submissions[jobID] = { token.cancel(); validation.cancel() }
        let result = await validation.result
        try checkSubmission()
        let (preflight, destination) = try result.get()

        // A queued job cannot claim files until dispatch verifies them again.
        let initialProgress = RenderJobProgress(
            id: jobID,
            documentName: request.documentName,
            state: .queued,
            completedFrames: 0,
            totalFrames: preflight.totalFrames,
            destinationURL: request.target.destinationURL,
            diagnostics: preflight.sceneDiagnostics
        )

        let record = JobRecord(
            work: .init(request: request, preflight: preflight, backend: resolvedBackend, destination: destination),
            cancellationToken: token,
            progress: initialProgress,
            task: nil
        )

        jobs[jobID] = record
        jobOrder.append(jobID)
        pendingQueue.append(jobID)
        broadcaster.yield(initialProgress)

        pumpQueue()
        return jobID
    }

    // MARK: - Cancellation

    /// Requests immediate cooperative cancellation for `jobID`.
    /// Queued jobs cancel instantaneously; running jobs immediately transition to `.cancelling`
    /// and stop scheduling further frames.
    public func cancel(jobID: RenderJobID) async {
        cancel(jobID: jobID, reschedule: true)
    }

    private func cancel(jobID: RenderJobID, reschedule: Bool) {
        guard var record = jobs[jobID] else { return }
        guard !record.progress.state.isTerminal else { return }

        record.cancellationToken.cancel()

        if let pendingIdx = pendingQueue.firstIndex(of: jobID) {
            // Job has not started yet: finalize immediately as cancelled.
            pendingQueue.remove(at: pendingIdx)
            record.work = nil
            record.progress.state = .cancelled
            record.progress.currentFrame = nil
            jobs[jobID] = record
            broadcaster.yield(record.progress)
            resumeWaiters(for: jobID, finalProgress: record.progress)
            if reschedule { pumpQueue() }
            return
        }

        // Running job: visibly acknowledge cancellation immediately and cancel its worker task.
        record.progress.state = .cancelling
        jobs[jobID] = record
        broadcaster.yield(record.progress)
        record.task?.cancel()
    }

    /// Cancels submissions already checking their inputs, queued jobs and running jobs.
    public func cancelAll() async {
        for cancelSubmission in submissions.values { cancelSubmission() }
        let activeIDs = jobOrder.filter { id in
            guard let rec = jobs[id] else { return false }
            return !rec.progress.state.isTerminal
        }
        for id in activeIDs {
            // Removing a blocker must not start another job in this same batch.
            cancel(jobID: id, reschedule: false)
        }
    }

    // MARK: - Inspection & Observation

    public func progress(for jobID: RenderJobID) async -> RenderJobProgress? {
        jobs[jobID]?.progress
    }

    public func allJobs() async -> [RenderJobProgress] {
        jobOrder.compactMap { jobs[$0]?.progress }
    }

    /// Returns `true` while any render job is queued, preflighting, running, or cancelling (for quit confirmation).
    public func hasUnfinishedJobs() async -> Bool {
        if !submissions.isEmpty { return true }
        for id in jobOrder {
            if let rec = jobs[id], !rec.progress.state.isTerminal {
                return true
            }
        }
        return false
    }

    /// Suspends until `jobID` reaches a terminal state (`.completed`, `.cancelled`, or `.failed`).
    public func waitForJob(_ jobID: RenderJobID) async -> RenderJobProgress {
        if let rec = jobs[jobID], rec.progress.state.isTerminal {
            return rec.progress
        }
        guard jobs[jobID] != nil else {
            return RenderJobProgress(
                id: jobID,
                documentName: "",
                state: .failed("Unknown render job \(jobID.uuidString)."),
                completedFrames: 0,
                totalFrames: 0,
                destinationURL: URL(fileURLWithPath: "/"),
                errorMessage: "Unknown render job \(jobID.uuidString)."
            )
        }
        return await withCheckedContinuation { continuation in
            completionWaiters[jobID, default: []].append(continuation)
        }
    }

    /// Returns a live stream of progress updates across all jobs for UI status strips and CLI stderr reporting.
    public nonisolated func progressStream() -> AsyncStream<RenderJobProgress> {
        broadcaster.makeStream()
    }

    // MARK: - Internal Scheduling

    /// Keep submission order among conflicting jobs without blocking independent outputs.
    private func nextRunnableIndex() -> Int? {
        var waiting: [Destination] = []
        for (index, id) in pendingQueue.enumerated() {
            guard let destination = jobs[id]?.work?.destination else { continue }
            if !running.values.contains(where: destination.overlaps)
                && !waiting.contains(where: destination.overlaps) {
                return index
            }
            waiting.append(destination)
        }
        return nil
    }

    private func pumpQueue() {
        while running.count < maxConcurrentJobs, let index = nextRunnableIndex() {
            let nextID = pendingQueue.remove(at: index)
            guard var record = jobs[nextID], let work = record.work else { continue }
            record.work = nil

            running[nextID] = work.destination
            record.progress.state = .running
            jobs[nextID] = record
            broadcaster.yield(record.progress)

            let token = record.cancellationToken
            let fs = self.fileSystem
            let eval = self.evaluator

            let workerTask = Task.detached(priority: .utility) { [weak self] in
                guard work.destination.stillResolvesToReservedDirectory else {
                    let reason = "The output folder changed while this render was queued. Check the destination and retry."
                    let cancelled = token.isCancelled || Task.isCancelled
                    let result = RenderJobProgress(id: nextID, documentName: work.request.documentName,
                        state: cancelled ? .cancelled : .failed(reason), completedFrames: 0,
                        totalFrames: work.preflight.totalFrames, destinationURL: work.request.target.destinationURL,
                        errorMessage: cancelled ? nil : reason)
                    await self?.finishJob(jobID: nextID, finalProgress: result)
                    return
                }
                let finalProgress = RenderJobRunner.execute(
                    jobID: nextID,
                    request: work.request,
                    preflight: work.preflight,
                    backend: work.backend,
                    fileSystem: fs,
                    evaluator: eval,
                    cancellationToken: token,
                    onProgress: { [weak self] update in
                        guard !update.state.isTerminal else { return }
                        Task { [weak self] in
                            await self?.applyIntermediateProgress(update)
                        }
                    }
                )
                await self?.finishJob(jobID: nextID, finalProgress: finalProgress)
            }

            if var updated = jobs[nextID] {
                updated.task = workerTask
                jobs[nextID] = updated
            }
        }
    }

    private func applyIntermediateProgress(_ update: RenderJobProgress) {
        guard var record = jobs[update.id], !record.progress.state.isTerminal else { return }
        // Ignore stale out-of-order intermediate updates if a newer frame count was already recorded.
        if update.completedFrames < record.progress.completedFrames ||
            (update.completedFrames == record.progress.completedFrames && update.elapsedSeconds < record.progress.elapsedSeconds) {
            return
        }
        var merged = update
        // Preserve visible `.cancelling` acknowledgement once cancellation has been requested.
        if record.progress.state == .cancelling && !merged.state.isTerminal {
            merged.state = .cancelling
        }
        record.progress = merged
        jobs[update.id] = record
        broadcaster.yield(merged)
    }

    private func finishJob(jobID: RenderJobID, finalProgress: RenderJobProgress) {
        running.removeValue(forKey: jobID)
        if var record = jobs[jobID] {
            record.progress = finalProgress
            record.task = nil
            jobs[jobID] = record
        }
        broadcaster.yield(finalProgress)
        resumeWaiters(for: jobID, finalProgress: finalProgress)
        pumpQueue()
    }

    private func resumeWaiters(for jobID: RenderJobID, finalProgress: RenderJobProgress) {
        guard let waiters = completionWaiters.removeValue(forKey: jobID) else { return }
        for continuation in waiters {
            continuation.resume(returning: finalProgress)
        }
    }
}
