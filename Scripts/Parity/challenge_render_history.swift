
import PolyEvaluation

// The delivery panel is unrelated to this manager-level check.
@MainActor final class DeliveryQueue {
    var active: Bool { false }
    func clear() {}
    func cancelAll() {}
}

// Keep real movie request validation, sequence rendering and staging. Replace
// AVFoundation with a paused worker so cancellation and publication are ordered
// deterministically. The disposable output is a marker, never a playable movie.
@MainActor private enum MovieEncoder {
    static var gate: CheckedContinuation<Void, Never>?
    static let marker = Data("published".utf8)

    static func validateRequest(_ request: MovieExportRequest, frameCount: Int) throws {
        try PolyJobs.MovieEncoder.validateRequest(request, frameCount: frameCount)
    }

    static func encodeFromDirectory(manifestURL: URL, request: MovieExportRequest) async throws -> MovieExportResult {
        _ = try Data(contentsOf: manifestURL)
        await withCheckedContinuation { gate = $0 }
        try Task.checkCancellation()
        try marker.write(to: request.outputURL)
        return .init(outputURL: request.outputURL, format: request.format, frameCount: 2,
                     durationSeconds: 2.0 / 24, bytes: Int64(marker.count), sha256: "")
    }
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

    static func movieCancellation(_ root: URL) async throws {
        let manager = RenderJobManager(queue: RenderJobQueue(backend: MockFrameRenderBackend()))
        var scene = DocumentSnapshot.makeDefault()
        scene.renderSettings = RenderSettings(width: 32, height: 32)
        enum Operation: String { case cancelAll, cancelOne, finish }
        for operation in [Operation.cancelOne, .cancelAll, .finish] {
            let url = root.appendingPathComponent(operation.rawValue + ".mp4")
            let original = Data("previous file".utf8)
            try original.write(to: url, options: .withoutOverwriting)
            let id = try await manager.submitMovieExport(snapshot: scene, clipID: nil, startFrame: 0, endFrame: 1,
                fps: 24, format: .mp4H264, outputURL: url, overwrite: true)
            try await eventually("Encoding did not start") {
                MovieEncoder.gate != nil && manager.jobs.first?.state == .completed
            }
            guard let gate = MovieEncoder.gate, let staging = manager.jobs.first?.destinationURL else {
                throw Failure(message: "Missing encoder or stage")
            }
            MovieEncoder.gate = nil
            let staged = FileManager.default.fileExists(atPath: staging.path)
            manager.clearFinishedJobs()
            switch operation {
            case .cancelAll: manager.cancelAll()
            case .cancelOne: manager.cancelMovieExport(id: id)
            case .finish: break
            }
            manager.clearFinishedMovieExports()
            let active = manager.hasActiveJobs && manager.movieExports.first?.phase == .encodingMovie
            let unfinished = await manager.hasUnfinishedJobs()
            gate.resume()
            try await eventually("Movie worker did not settle") {
                !FileManager.default.fileExists(atPath: staging.path)
            }
            try require(staged, "Missing staging directory before encoder release")
            let published = try Data(contentsOf: url)
            try require(published == (operation == .finish ? MovieEncoder.marker : original),
                        "Wrong output after \(operation.rawValue), phase \(String(describing: manager.movieExports.first?.phase))")
            try require(active && unfinished, "Clear Finished or quit lost a live encoder on \(operation.rawValue)")
            let result = manager.movieExports.first?.phase
            if operation == .finish {
                guard case .completed = result else { throw Failure(message: "Movie completion lost") }
            } else {
                try require(result == .cancelled, "Cancelled movie result missing")
            }
            manager.cancelMovieExport(id: id)
            try require(manager.movieExports.first?.phase == result, "Late cancel rewrote a terminal result")
            try require(!manager.hasActiveJobs, "Quit guard remained after encoding")
            try require(await !manager.hasUnfinishedJobs(), "Unfinished flag remained after encoding")
            manager.clearFinishedMovieExports()
            try require(manager.movieExports.isEmpty, "Finished movie could not be cleared")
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
        try await movieCancellation(root)
        print("Passed terminal replay, live rows, pending and concurrent submissions, cancellation, failure and movie handoff.")
    }

    static func main() async {
        do { try await run(URL(fileURLWithPath: CommandLine.arguments[1])) }
        catch { print("FAIL", error); exit(1) }
    }
}
