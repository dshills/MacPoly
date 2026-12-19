import AppKit
import Foundation
import Observation
import PolyCore
import PolyJobs

// MARK: - App-Wide Render Job Manager (REND-03)

/// Application-wide observable coordinator over `PolyJobs.RenderJobQueue`.
/// Survives closing any individual document window and gates app termination when jobs remain unfinished.
@MainActor
@Observable
public final class RenderJobManager {
    public static let shared = RenderJobManager()

    public let queue: RenderJobQueue
    public private(set) var jobs: [RenderJobProgress] = []
    public private(set) var lastSubmissionError: String?

    private var streamTask: Task<Void, Never>?

    public init(queue: RenderJobQueue = RenderJobQueue()) {
        self.queue = queue
        startObserving()
    }

    private func startObserving() {
        let stream = queue.progressStream()
        streamTask = Task { [weak self] in
            for await progress in stream {
                guard let self else { break }
                self.applyProgressUpdate(progress)
            }
        }
    }

    private func applyProgressUpdate(_ progress: RenderJobProgress) {
        if let idx = jobs.firstIndex(where: { $0.id == progress.id }) {
            jobs[idx] = progress
        } else {
            jobs.insert(progress, at: 0)
        }
    }

    public var activeJobs: [RenderJobProgress] {
        jobs.filter { !$0.state.isTerminal }
    }

    public var hasActiveJobs: Bool {
        !activeJobs.isEmpty
    }

    public var primaryActiveJob: RenderJobProgress? {
        activeJobs.first
    }

    public func hasUnfinishedJobs() async -> Bool {
        await queue.hasUnfinishedJobs()
    }

    @discardableResult
    public func submit(_ request: RenderJobRequest) async throws -> RenderJobID {
        lastSubmissionError = nil
        do {
            let jobID = try await queue.submit(request)
            let snapshotList = await queue.allJobs()
            self.jobs = snapshotList.reversed()
            return jobID
        } catch {
            lastSubmissionError = error.localizedDescription
            throw error
        }
    }

    public func cancel(jobID: RenderJobID) {
        Task {
            await queue.cancel(jobID: jobID)
        }
    }

    public func cancelAll() {
        Task {
            await queue.cancelAll()
        }
    }

    public func clearFinishedJobs() {
        jobs.removeAll { $0.state.isTerminal }
    }

    public func revealInFinder(url: URL) {
        if FileManager.default.fileExists(atPath: url.path) {
            NSWorkspace.shared.activateFileViewerSelecting([url])
        } else {
            let parent = url.deletingLastPathComponent()
            if FileManager.default.fileExists(atPath: parent.path) {
                NSWorkspace.shared.open(parent)
            }
        }
    }
}
