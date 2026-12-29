
import PolyEvaluation

// Only the unrelated delivery panel is absent from this manager-level check.
@MainActor final class DeliveryQueue {
    var active: Bool { false }
    func clear() {}
    func cancelAll() {}
}

extension RenderJobManager {
    fileprivate func replay(_ event: RenderJobProgress) { applyProgressUpdate(event) }
}

@main @MainActor
enum HistoryProbe {
    struct Failure: Error { let message: String }

    static func require(_ value: Bool, _ message: String) throws {
        if !value { throw Failure(message: message) }
    }

    static func eventually(_ message: String, _ condition: () -> Bool) async throws {
        let deadline = ContinuousClock.now + .seconds(10)
        while !condition() {
            try require(ContinuousClock.now < deadline, message)
            try await Task.sleep(for: .milliseconds(2))
        }
    }

    static func run(_ root: URL) async throws {
        GraphicsResetNotice.say = { _ in }
        let gate = DispatchSemaphore(value: 0)
        let backend = MockFrameRenderBackend(config: .init(customFault: { call, _, _ in
            switch call {
            case 1: return gate.wait(timeout: .now() + 15) == .success ? nil : "Gate timed out"
            case 2: return "Intentional backend failure"
            default: return nil
            }
        }))
        defer { gate.signal() }
        let queue = RenderJobQueue(backend: backend)
        let manager = RenderJobManager(queue: queue)
        let scene = DocumentSnapshot.makeDefault()
        func request(_ name: String) -> RenderJobRequest {
            RenderJobRequest(snapshot: scene, settings: RenderSettings(width: 32, height: 32),
                target: .singleFrame(frame: 0, outputURL: root.appendingPathComponent(name + ".png")),
                collisionPolicy: .refuseExisting, documentName: name)
        }
        func terminal(_ id: RenderJobID) async throws -> RenderJobProgress {
            let final = await queue.waitForJob(id)
            try await eventually("Terminal row missing") { manager.jobs.contains(final) }
            return final
        }
        let first = try await manager.submit(request("first"))
        let done = try await terminal(first)
        try require(done.state == .completed, "First job did not finish")
        let bytes = try Data(contentsOf: done.destinationURL)
        manager.clearFinishedJobs()
        try require(manager.jobs.isEmpty, "Clear left a completed row")
        let running = try await manager.submit(request("blocked"))
        try await eventually("Backend did not start") { backend.renderedCallCount == 2 }
        try require(manager.jobs.map(\.id) == [running], "Submitting a new render restored a cleared row")
        try require(manager.hasActiveJobs && manager.primaryActiveJob?.id == running, "Live row lost")

        let queued = try await manager.submit(request("queued"))
        try require(manager.jobs.map(\.id) == [queued, running], "Queued order")
        manager.clearFinishedJobs()
        try require(manager.activeJobs.count == 2, "Clear removed live work")
        manager.cancel(jobID: queued)
        let queuedResult = try await terminal(queued)
        try require(queuedResult.state == .cancelled, "Queued cancel")
        manager.clearFinishedJobs()
        try require(manager.jobs.map(\.id) == [running], "Clear cancelled disturbed active job")
        manager.cancel(jobID: running)
        try await eventually("Missing cancellation acknowledgement") { manager.jobs.first?.state == .cancelling }
        gate.signal()
        let stopped = try await terminal(running)
        try require(stopped.state == .cancelled && !manager.hasActiveJobs, "Running cancel")

        let failing = try await manager.submit(request("failure"))
        let failure = try await terminal(failing)
        guard case .failed(let reason) = failure.state, reason.contains("Intentional") else {
            throw Failure(message: "Unexpected backend outcome")
        }
        try require(manager.jobs.map(\.id) == [failing, running], "Cleared jobs reappeared after failure")
        let settled = manager.jobs
        for event in [failure, stopped, queuedResult, done] {
            manager.replay(event)
            var late = event
            late.state = .running
            late.isRepeatingLostWork = true
            manager.replay(late)
            try require(manager.jobs == settled && manager.resetNotices.isEmpty, "Stale update reopened a job")
        }
        manager.clearFinishedJobs()
        manager.clearFinishedJobs()
        for event in [failure, stopped, queuedResult, done] { manager.replay(event) }
        try require(manager.jobs.isEmpty, "Late completion restored a cleared job")
        try require(await queue.allJobs().count == 4, "History was erased from the render queue")
        try require(try Data(contentsOf: done.destinationURL) == bytes, "Finished output changed")
        try require(!FileManager.default.fileExists(atPath: stopped.destinationURL.path)
                    && !FileManager.default.fileExists(atPath: failure.destinationURL.path)
                    && !FileManager.default.fileExists(atPath: queuedResult.destinationURL.path),
                    "Unexpected file after cancellation or failure")

        // A blocked backend factory keeps submission in preflight with no row yet.
        let entered = DispatchSemaphore(value: 0), release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let pendingQueue = RenderJobQueue(backendProvider: {
            entered.signal()
            guard release.wait(timeout: .now() + 15) == .success else { throw Failure(message: "Preflight timed out") }
            return MockFrameRenderBackend()
        })
        let pending = RenderJobManager(queue: pendingQueue)
        for cancel in [true, false] {
            let input = request(cancel ? "refused" : "accepted")
            let task = Task { try await pending.submit(input) }
            try await eventually("Preflight never started") { entered.wait(timeout: .now()) == .success }
            pending.clearFinishedJobs()
            try require(await pending.hasUnfinishedJobs() && pending.jobs.isEmpty, "Pending work must have no render row")
            try require(pending.hasActiveJobs, "Quit confirmation missed a pending submission")
            if cancel { await pendingQueue.cancelAll() }
            release.signal()
            if cancel {
                do {
                    _ = try await task.value
                    throw Failure(message: "Cancelled preflight submitted a job")
                } catch RenderJobError.cancelled {}
                try require(pending.jobs.isEmpty && pending.lastSubmissionError != nil, "Phantom job after refusal")
            } else {
                let id = try await task.value
                try require(pending.jobs.map(\.id) == [id] && pending.lastSubmissionError == nil, "Lost pending submission")
                let result = await pendingQueue.waitForJob(id)
                try await eventually("Accepted job failed to settle") { pending.jobs == [result] }
                try require(result.state == .completed, "Accepted submission failed")
            }
            try require(!pending.hasActiveJobs, "Preflight kept the quit guard after settling")
            try require(await !pending.hasUnfinishedJobs(), "Unfinished flag remained after settling")
        }

        // Failure while another request is awaiting its backend must not
        // release the quit guard early. Each preflight is independently gated.
        let firstReady = DispatchSemaphore(value: 0), secondReady = DispatchSemaphore(value: 0)
        let firstExit = DispatchSemaphore(value: 0), secondExit = DispatchSemaphore(value: 0)
        let ticket = DispatchSemaphore(value: 1)
        defer { firstExit.signal(); secondExit.signal(); ticket.signal() }
        let blocked = RenderJobManager(queue: RenderJobQueue(backendProvider: {
            let first = ticket.wait(timeout: .now()) == .success
            (first ? firstReady : secondReady).signal()
            let end = first ? firstExit : secondExit
            guard end.wait(timeout: .now() + 15) == .success else { throw Failure(message: "Provider timed out") }
            throw Failure(message: "Backend unavailable")
        }))
        let one = Task { try await blocked.submit(request("provider-one")) }
        try await eventually("First provider") { firstReady.wait(timeout: .now()) == .success }
        let two = Task { try await blocked.submit(request("provider-two")) }
        try await eventually("Second provider") { secondReady.wait(timeout: .now()) == .success }
        try require(blocked.hasActiveJobs && blocked.jobs.isEmpty, "Missing pending jobs")
        for (task, semaphore, remaining) in [(one, firstExit, true), (two, secondExit, false)] {
            semaphore.signal()
            do {
                _ = try await task.value
                throw Failure(message: "Unexpected backend acceptance")
            } catch let error as Failure where error.message == "Backend unavailable" {}
            try require(blocked.hasActiveJobs == remaining && blocked.jobs.isEmpty, "Stale quit guard on backend error")
            try require(await blocked.hasUnfinishedJobs() == remaining, "Preflight activity mismatch")
        }

        // Concurrent submissions may register in either order. Exactly one row
        // per ID must remain, newest first, even after further submissions.
        let tasks = (0..<12).map { index in
            let input = request("burst-\(index)")
            return Task { try await manager.submit(input) }
        }
        for task in tasks { _ = try await terminal(task.value) }
        let rows = Array(await queue.allJobs().suffix(tasks.count).reversed())
        try require(rows.allSatisfy { $0.state == .completed } && manager.jobs == rows, "Concurrent order or history changed")
        try require(!manager.hasActiveJobs, "A stale row still blocks quitting")
        manager.clearFinishedJobs()
        try require(manager.jobs.isEmpty, "Failed to clear burst")
        print("Passed terminal replay, live rows, pending and concurrent submissions, cancellation and failure.")
    }

    static func main() async {
        do { try await run(URL(fileURLWithPath: CommandLine.arguments[1])) }
        catch { print("FAIL", error); exit(1) }
    }
}
