import AppKit
import Foundation
import Observation
import PolyCore
import PolyJobs
import PolyMetal

// MARK: - Movie Export Progress State (V1.1)

public struct MovieExportJobState: Identifiable, Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case renderingFrames(completed: Int, total: Int)
        case encodingMovie
        case completed(frameCount: Int, durationSeconds: Double, bytes: Int64)
        case cancelled
        case failed(String)

        public var isTerminal: Bool {
            switch self {
            case .completed, .cancelled, .failed: return true
            case .renderingFrames, .encodingMovie: return false
            }
        }

        var noticeStage: RenderNotice.Stage {
            switch self {
            case .renderingFrames, .encodingMovie: return .working
            case .completed: return .done
            case .cancelled: return .cancelled
            case .failed(let reason): return .failed(reason)
            }
        }
    }

    public let id: UUID
    public var title: String
    public var format: MovieOutputFormat
    public var outputURL: URL
    public var renderJobID: RenderJobID?
    public var phase: Phase

    public init(
        id: UUID = UUID(),
        title: String,
        format: MovieOutputFormat,
        outputURL: URL,
        renderJobID: RenderJobID? = nil,
        phase: Phase
    ) {
        self.id = id
        self.title = title
        self.format = format
        self.outputURL = outputURL
        self.renderJobID = renderJobID
        self.phase = phase
    }

    public var isTerminal: Bool { phase.isTerminal }

    public var fractionCompleted: Double {
        switch phase {
        case .renderingFrames(let completed, let total):
            guard total > 0 else { return 0.0 }
            return min(0.85, max(0.0, (Double(completed) / Double(total)) * 0.85))
        case .encodingMovie:
            return 0.92
        case .completed:
            return 1.0
        case .cancelled, .failed:
            return 0.0
        }
    }
}

// MARK: - App-Wide Render Job Manager (REND-03)

/// Application-wide observable coordinator over `PolyJobs.RenderJobQueue`.
/// Survives closing any individual document window and gates app termination when jobs remain unfinished.
@MainActor
@Observable
public final class RenderJobManager {
    public static let shared = RenderJobManager()

    let deliveries = DeliveryQueue()
    public let queue: RenderJobQueue
    public private(set) var jobs: [RenderJobProgress] = []
    public private(set) var movieExports: [MovieExportJobState] = []
    public private(set) var lastSubmissionError: String?
    private(set) var resetNotices: [RenderJobID: GraphicsResetNotice] = [:]

    // AppDelegate checks synchronously, even while backend setup or queue
    // preflight is suspended and there is no visible render row yet.
    private var pendingSubmissions = 0
    private var streamTask: Task<Void, Never>?
    @ObservationIgnored private var finishedIDs = Set<RenderJobID>()
    @ObservationIgnored private var firstUpdates: [RenderJobID: CheckedContinuation<Void, Never>] = [:]
    private var movieExportTasks: [UUID: Task<Void, Never>] = [:]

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
        // A terminal event is final, even after Clear Finished removes its row.
        guard !finishedIDs.contains(progress.id) else { return }
        if progress.state.isTerminal { finishedIDs.insert(progress.id) }
        noteReset(in: progress)
        if let idx = jobs.firstIndex(where: { $0.id == progress.id }) {
            jobs[idx] = progress
        } else {
            jobs.insert(progress, at: 0)
        }

        firstUpdates.removeValue(forKey: progress.id)?.resume()

        if let mIdx = movieExports.firstIndex(where: { $0.renderJobID == progress.id }),
           !movieExports[mIdx].isTerminal {
            if case .renderingFrames = movieExports[mIdx].phase {
                movieExports[mIdx].phase = .renderingFrames(
                    completed: progress.completedFrames,
                    total: max(progress.totalFrames, 1)
                )
            }
        }
    }

    private func noteReset(in progress: RenderJobProgress) {
        if progress.state.isTerminal {
            resetNotices.removeValue(forKey: progress.id)?.end()
        } else if progress.isRepeatingLostWork {
            let notice = resetNotices[progress.id] ?? GraphicsResetNotice()
            resetNotices[progress.id] = notice
            notice.hear(.repeating)
        } else { resetNotices[progress.id]?.hear(.caughtUp) }
    }

    public var activeJobs: [RenderJobProgress] {
        jobs.filter { !$0.state.isTerminal }
    }

    public var hasActiveJobs: Bool {
        pendingSubmissions > 0 || deliveries.active || !activeJobs.isEmpty || movieExports.contains(where: { !$0.isTerminal })
    }

    public var primaryActiveJob: RenderJobProgress? {
        activeJobs.first
    }

    public func hasUnfinishedJobs() async -> Bool {
        let queueActive = await queue.hasUnfinishedJobs()
        return pendingSubmissions > 0 || deliveries.active || queueActive || movieExports.contains(where: { !$0.isTerminal })
    }

    @discardableResult
    public func submit(
        _ request: RenderJobRequest,
        engine: RenderEngineKind = .raster,
        pathTracerSettings: PathTracerSettings = PathTracerSettings(),
        aovDirectory: URL? = nil
    ) async throws -> RenderJobID {
        pendingSubmissions += 1
        defer { pendingSubmissions -= 1 }
        lastSubmissionError = nil
        do {
            let effectiveRequest: RenderJobRequest
            let backendOverride: (any FrameRenderBackend)?

            switch engine {
            case .raster:
                effectiveRequest = request
                backendOverride = nil
            case .pathTracer:
                let shouldWriteAOVs = pathTracerSettings.enableAOVExport && aovDirectory != nil
                var effectivePT = pathTracerSettings
                effectivePT.enableAOVExport = shouldWriteAOVs
                let targetAOVDir = shouldWriteAOVs ? aovDirectory : nil
                let aovCallback: (@Sendable (PathTraceOutput) -> Void)?
                if let dirURL = targetAOVDir {
                    aovCallback = { output in
                        if let aovs = output.aovs {
                            _ = try? PathTracedFrameRenderBackend.writeAOVBundle(aovs, to: dirURL)
                        }
                    }
                } else {
                    aovCallback = nil
                }
                let ptBackend = try await Task.detached(priority: .userInitiated) {
                    try PathTracedFrameRenderBackend(
                        settings: effectivePT,
                        onOutput: aovCallback
                    )
                }.value
                var traced = RenderJobRequest(
                    snapshot: request.snapshot,
                    cameraID: request.cameraID,
                    clipID: request.clipID,
                    settings: request.settings,
                    target: request.target,
                    collisionPolicy: request.collisionPolicy,
                    rendererBuild: ptBackend.rendererBuild,
                    documentName: request.documentName
                )
                traced.region = request.region
                effectiveRequest = traced
                backendOverride = ptBackend
            }

            let jobID = try await queue.submit(effectiveRequest, backend: backendOverride)
            // The queue publishes .queued before submit succeeds. Let that ordered
            // stream install the row before the caller announces it. Replacing the
            // list with queue history would restore cleared rows and stale states.
            if !finishedIDs.contains(jobID) && !jobs.contains(where: { $0.id == jobID }) {
                await withCheckedContinuation { firstUpdates[jobID] = $0 }
            }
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
        deliveries.cancelAll()
        // Encoding can outlive the frame job, even after its row was cleared.
        for task in movieExportTasks.values { task.cancel() }
        Task {
            await queue.cancelAll()
        }
    }

    public func clearFinishedJobs() {
        deliveries.clear()
        jobs.removeAll { $0.state.isTerminal }
    }

    // MARK: - Direct Movie Render & Encode Pipeline (V1.1)

    @discardableResult
    public func submitMovieExport(
        snapshot: DocumentSnapshot,
        clipID: ClipID?,
        startFrame: Int,
        endFrame: Int,
        fps: Int,
        format: MovieOutputFormat,
        outputURL: URL,
        overwrite: Bool = false,
        engine: RenderEngineKind = .raster,
        pathTracerSettings: PathTracerSettings = PathTracerSettings()
    ) async throws -> UUID {
        let exportID = UUID()
        let lowFrame = min(startFrame, endFrame)
        let highFrame = max(startFrame, endFrame)
        guard lowFrame >= 0, highFrame < Int.max else {
            throw RenderJobError.invalidFrameRange("Choose a supported non-negative movie frame range.")
        }
        let totalFrames = highFrame - lowFrame + 1
        let movieRequest = MovieExportRequest(
            outputURL: outputURL, format: format, width: snapshot.renderSettings.width,
            height: snapshot.renderSettings.height, clip: clipID.flatMap { snapshot.clips[$0] },
            fallbackFPS: fps, overwrite: overwrite
        )
        try MovieEncoder.validateRequest(movieRequest, frameCount: totalFrames)

        let stagingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("MacPolyMovie-\(exportID.uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: stagingDir, withIntermediateDirectories: true)

        let request = RenderJobRequest(
            snapshot: snapshot,
            clipID: clipID,
            target: .sequence(
                startFrame: lowFrame,
                endFrame: highFrame,
                outputDirectory: stagingDir,
                filenamePrefix: "Frame"
            ),
            collisionPolicy: .overwrite,
            documentName: "\(snapshot.name) → \(outputURL.lastPathComponent)"
        )

        var moviePTSettings = pathTracerSettings
        moviePTSettings.enableAOVExport = false

        let renderJobID: RenderJobID
        do {
            renderJobID = try await submit(
                request,
                engine: engine,
                pathTracerSettings: moviePTSettings,
                aovDirectory: nil
            )
        } catch {
            try? FileManager.default.removeItem(at: stagingDir)
            throw error
        }

        let initialState = MovieExportJobState(
            id: exportID,
            title: outputURL.lastPathComponent,
            format: format,
            outputURL: outputURL,
            renderJobID: renderJobID,
            phase: .renderingFrames(completed: 0, total: totalFrames)
        )
        movieExports.insert(initialState, at: 0)

        let task = Task { [weak self] in
            defer {
                try? FileManager.default.removeItem(at: stagingDir)
                self?.movieExportTasks.removeValue(forKey: exportID)
            }
            guard let self else { return }

            let finalProgress = await self.queue.waitForJob(renderJobID)
            if Task.isCancelled || finalProgress.state == .cancelled {
                self.updateMovieExportPhase(id: exportID, phase: .cancelled)
                return
            }
            if case .failed(let msg) = finalProgress.state {
                self.updateMovieExportPhase(id: exportID, phase: .failed(msg))
                return
            }
            guard finalProgress.state == .completed else {
                self.updateMovieExportPhase(id: exportID, phase: .failed("Render did not complete."))
                return
            }

            self.updateMovieExportPhase(id: exportID, phase: .encodingMovie)

            let manifestURL = finalProgress.manifestURL
                ?? stagingDir.appendingPathComponent(RenderSequenceManifest.defaultFilename, isDirectory: false)
            do {
                let result = try await MovieEncoder.encodeFromDirectory(
                    manifestURL: manifestURL,
                    request: movieRequest
                )
                self.updateMovieExportPhase(
                    id: exportID,
                    phase: .completed(
                        frameCount: result.frameCount,
                        durationSeconds: result.durationSeconds,
                        bytes: Int64(result.bytes)
                    )
                )
            } catch {
                if Task.isCancelled {
                    self.updateMovieExportPhase(id: exportID, phase: .cancelled)
                } else {
                    self.updateMovieExportPhase(id: exportID, phase: .failed(error.localizedDescription))
                }
            }
        }

        movieExportTasks[exportID] = task
        return exportID
    }

    public func cancelMovieExport(id: UUID) {
        guard let export = movieExports.first(where: { $0.id == id }), !export.isTerminal else { return }
        if let renderJobID = export.renderJobID { cancel(jobID: renderJobID) }
        // The worker owns the terminal result. Keep the export visible and
        // the quit guard active until it stops or reports a committed movie.
        movieExportTasks[id]?.cancel()
    }

    public func clearFinishedMovieExports() {
        movieExports.removeAll { $0.isTerminal }
    }

    private func updateMovieExportPhase(id: UUID, phase: MovieExportJobState.Phase) {
        if let idx = movieExports.firstIndex(where: { $0.id == id }) {
            movieExports[idx].phase = phase
        }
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
