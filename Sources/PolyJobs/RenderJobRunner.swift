import Foundation
import os
import PolyCore
import PolyEvaluation
import PolyMetal
import PolyStorage

// MARK: - Cancellation Token

/// Lock-protected, thread-safe cooperative cancellation token allowing sub-millisecond cancellation signalling.
public final class RenderCancellationToken: Sendable {
    private let cancelled = OSAllocatedUnfairLock(initialState: false)

    public init() {}

    public var isCancelled: Bool {
        cancelled.withLock { $0 }
    }

    public func cancel() {
        cancelled.withLock { $0 = true }
    }
}

// MARK: - Preflight Summary

/// The manifest hash is for reuse on disk. A preflight also authorizes a particular
/// destination, collision policy and camera choice. Retain the frozen values (sharing
/// the snapshot's copy-on-write storage) so execution need not hash the scene again.
fileprivate struct RenderPlanInputs: Equatable, Sendable {
    let target: RenderOutputTarget
    let policy: RenderCollisionPolicy
    // Renderer IDs are opaque. Swift String equality folds distinct UTF-8 spellings.
    let rendererBuild: Data
    let settings: RenderSettings
    let region: FilmRegion?
    let cameraID: ObjectID?
    let clipID: ClipID?
    let documentName: String
    let snapshot: DocumentSnapshot

    init(_ request: RenderJobRequest) {
        target = request.target
        policy = request.collisionPolicy
        rendererBuild = Data(request.rendererBuild.utf8)
        settings = request.settings
        region = request.region
        cameraID = request.cameraID
        clipID = request.clipID
        documentName = request.documentName
        snapshot = request.snapshot
    }
}

/// Verified preflight plan produced before enqueuing or starting a render job (`REND-03`).
public struct RenderPreflightSummary: Sendable, Equatable {
    public let contentHash: String
    public let resolvedCameraID: ObjectID?
    public let resolvedCameraName: String
    public let resolvedClipID: ClipID?
    public let resolvedClipName: String?
    public let startFrame: Int
    public let endFrame: Int
    public let totalFrames: Int
    public let framesToRender: [Int]
    public let verifiedFramesToSkip: [Int: RenderManifestFrame]
    public let existingManifest: RenderSequenceManifest?
    public let estimatedRequiredBytes: Int64
    public let availableDiskBytes: Int64
    public let diagnostics: [DiagnosticItem]
    fileprivate var inputs: RenderPlanInputs?
    fileprivate(set) var sceneDiagnostics: [DiagnosticItem] = []
    fileprivate var manifestIdentity: FileIdentity?

    /// A manually constructed summary is for inspection only. Use RenderJobRunner.preflight
    /// to obtain an executable plan.
    public init(
        contentHash: String,
        resolvedCameraID: ObjectID?,
        resolvedCameraName: String,
        resolvedClipID: ClipID?,
        resolvedClipName: String?,
        startFrame: Int,
        endFrame: Int,
        totalFrames: Int,
        framesToRender: [Int],
        verifiedFramesToSkip: [Int: RenderManifestFrame],
        existingManifest: RenderSequenceManifest?,
        estimatedRequiredBytes: Int64,
        availableDiskBytes: Int64,
        diagnostics: [DiagnosticItem]
    ) {
        self.contentHash = contentHash
        self.resolvedCameraID = resolvedCameraID
        self.resolvedCameraName = resolvedCameraName
        self.resolvedClipID = resolvedClipID
        self.resolvedClipName = resolvedClipName
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.totalFrames = totalFrames
        self.framesToRender = framesToRender
        self.verifiedFramesToSkip = verifiedFramesToSkip
        self.existingManifest = existingManifest
        self.estimatedRequiredBytes = estimatedRequiredBytes
        self.availableDiskBytes = availableDiskBytes
        self.diagnostics = diagnostics
    }
}

// MARK: - Preflight & Atomic Frame Stager (REND-02 / REND-03)

/// Executes render job preflight validation, deterministic evaluation, atomic sibling staging,
/// manifest persistence, verified resume, and clean cancellation cleanup.
public enum RenderJobRunner {
    public static let manifestReserveBytes: Int64 = 65_536

    /// One active frame at a time. Reserve room for the frame plan and manifest metadata,
    /// CPU readback and encoding, GPU color/depth/resolve attachments and sibling staging.
    /// Final PNG output is separately checked against the actual volume's free space.
    static func resources(for request: RenderJobRequest, frames: Int) throws -> ResourceRequest {
        let settings = request.settings
        let range = RenderSettings.minDimension...RenderSettings.maxLargeDimension
        guard range.contains(settings.width), range.contains(settings.height),
              [1, 4].contains(settings.samplesPerPixel) else {
            throw RenderJobError.invalidDimensions("Cannot estimate render attachments for invalid dimensions or sampling.")
        }
        if settings.isLarge {
            // Tiles keep a large picture within a fixed amount. The finished file waits on disk.
            return ResourceRequest(cpuScratchBytes: LargePictureEstimate.memoryLimit / 2, gpuResidencyBytes: LargePictureEstimate.memoryLimit / 2,
                                   cacheFileBytes: Int(estimatePNGBytes(width: settings.width, height: settings.height)), backgroundJobs: 1)
        }
        let pixels = settings.width * settings.height
        let cpuFrame = 16 * pixels
        let staging = 8 * pixels + Int(manifestReserveBytes)
        guard frames > 0, frames <= (Int.max - cpuFrame - staging) / 1024,
              Int64(frames) <= (Int64.max - manifestReserveBytes) / estimatePNGBytes(width: settings.width, height: settings.height) else {
            throw RenderJobError.invalidFrameRange("Render sequence is too long. Split it into shorter frame ranges.")
        }
        return ResourceRequest(cpuScratchBytes: cpuFrame + frames * 1024,
                               gpuResidencyBytes: pixels * (16 * settings.samplesPerPixel + 8),
                               cacheFileBytes: staging + frames * 1024, backgroundJobs: 1)
    }

    private static func resourceDiagnostic(_ error: Error) -> DiagnosticItem {
        DiagnosticItem(code: "RENDER_RESOURCE_LIMIT", severity: .error,
                       message: error.localizedDescription,
                       suggestedAction: "Reduce resolution or the frame range, or wait for active jobs to finish.")
    }

    // MARK: - Preflight Validation

    /// Why this project cannot make a picture in tiles. Compositing and regions need the whole picture in memory.
    public static func largeRefusal(for request: RenderJobRequest) -> String? {
        guard request.settings.isLarge else { return nil }
        let most = RenderSettings.maxDimension
        if request.snapshot.compositeGraph?.isActive == true {
            return "Compositing works on pictures of up to \(most) pixels a side. Choose a smaller size, or turn off Use in Renders on the compositing canvas."
        }
        if request.region != nil { return "A part of a picture can be rendered from up to \(most) pixels a side. Choose a smaller size, or render the whole picture." }
        return nil
    }

    /// Validates dimensions, sampling, frame range, camera, clip, assets, first-frame evaluation,
    /// output folder access, collisions/resume manifest verification, and free disk space BEFORE writing any output.
    public static func preflight(
        request: RenderJobRequest,
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        evaluator: SceneEvaluator = SceneEvaluator(priority: .background),
        largestSide: Int = RenderSettings.maxDimension
    ) throws -> RenderPreflightSummary {
        let snapshot = request.snapshot
        let settings = request.settings

        // 1. Validate dimensions and sample count (REND-02)
        if settings.isLarge, max(settings.width, settings.height) <= RenderSettings.maxLargeDimension,
           request.target.isSequence || max(settings.width, settings.height) > largestSide {
            throw RenderJobError.invalidDimensions("""
                Only a single realistic picture without separate passes can be larger than \(RenderSettings.maxDimension) pixels a side \
                (got \(settings.width) × \(settings.height)).
                """)
        }
        if let reason = largeRefusal(for: request) { throw RenderJobError.invalidDimensions(reason) }
        guard (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(settings.width) else {
            throw RenderJobError.invalidDimensions(
                "Render width \(settings.width) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxLargeDimension)."
            )
        }
        guard (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(settings.height) else {
            throw RenderJobError.invalidDimensions(
                "Render height \(settings.height) must be between \(RenderSettings.minDimension) and \(RenderSettings.maxLargeDimension)."
            )
        }
        guard settings.samplesPerPixel == 1 || settings.samplesPerPixel == 4 else {
            throw RenderJobError.invalidDimensions(
                "Samples per pixel must be 1 or 4 (got \(settings.samplesPerPixel))."
            )
        }

        // 2. Validate frame range & filename safety
        let startFrame: Int
        let endFrame: Int
        switch request.target {
        case .singleFrame(let frame, let outputURL):
            guard frame >= 0 else {
                throw RenderJobError.invalidFrameRange("Frame index \(frame) must be non-negative.")
            }
            let filename = outputURL.lastPathComponent
            guard !filename.isEmpty && filename != "." && filename != ".." && !outputURL.hasDirectoryPath else {
                throw RenderJobError.ioError("Invalid output filename '\(filename)'.")
            }
            startFrame = frame
            endFrame = frame

        case .sequence(let start, let end, _, let prefix):
            guard start >= 0 && end >= 0 && start <= end else {
                throw RenderJobError.invalidFrameRange("Invalid sequence range \(start)...\(end) (requires 0 <= start <= end).")
            }
            let sampleFilename = request.target.frameFilename(for: start)
            guard RenderSequenceManifest.isValidSingleSegmentPNGFilename(sampleFilename) else {
                throw RenderJobError.ioError("Filename prefix '\(prefix)' produces invalid PNG filename '\(sampleFilename)'.")
            }
            startFrame = start
            endFrame = end
        }
        if let region = request.region {
            guard case .singleFrame = request.target else {
                throw RenderJobError.invalidDimensions("A render region works for single pictures only. Clear the region to render frames or a movie.")
            }
            guard region.fits(settings.width, settings.height) else {
                throw RenderJobError.invalidDimensions("The render region reaches outside the picture. Draw it again, or clear it.")
            }
        }
        guard endFrame <= Int(Int64.max / TimeClock.ticksPerSecond) else {
            throw RenderJobError.invalidFrameRange("Render frame is outside the supported tick range.")
        }
        let totalFrames = endFrame - startFrame + 1
        let budget = try resources(for: request, frames: totalFrames)
        let plan: ResourceLease
        do {
            try evaluator.resourceBroker.checkCapacity(budget, priority: .background, documentID: snapshot.documentID)
            plan = try evaluator.resourceBroker.acquire(ResourceRequest(cpuScratchBytes: totalFrames * 1024),
                                                         priority: .background, documentID: snapshot.documentID)
        } catch {
            throw RenderJobError.blockingEvaluationError([resourceDiagnostic(error)])
        }
        defer { plan.release() }

        // 3. Validate active camera exists
        let resolvedCameraID: ObjectID
        let resolvedCameraName: String
        if let requestedCamID = shotCamera(for: request, frame: startFrame) {
            guard let camObj = snapshot.objects[requestedCamID],
                  case .camera = camObj.kind else {
                throw RenderJobError.invalidCamera("Camera \(requestedCamID.uuidString) does not exist or is not a camera object.")
            }
            resolvedCameraID = requestedCamID
            resolvedCameraName = camObj.name
        } else if let fallbackCam = firstSceneCamera(in: snapshot) {
            resolvedCameraID = fallbackCam.id
            resolvedCameraName = fallbackCam.name
        } else {
            throw RenderJobError.invalidCamera("No active camera exists in document '\(request.documentName)'.")
        }

        // 4. Validate animation clip if specified
        let resolvedClipID: ClipID?
        let resolvedClipName: String?
        if let requestedClipID = request.clipID {
            guard let clip = snapshot.clips[requestedClipID] else {
                throw RenderJobError.invalidClip("Animation clip \(requestedClipID.uuidString) does not exist in document '\(request.documentName)'.")
            }
            resolvedClipID = requestedClipID
            resolvedClipName = clip.name
        } else {
            resolvedClipID = nil
            resolvedClipName = nil
        }

        // 5. Validate repair issues & missing/corrupt assets (DOC-02 / REND-03)
        if !snapshot.repairIssues.isEmpty {
            let summary = snapshot.repairIssues.map(\.message).joined(separator: "; ")
            throw RenderJobError.missingOrCorruptAsset(summary.isEmpty ? "Document has unresolved repair issues." : summary)
        }
        try validateAssetHealth(in: snapshot)

        // 6. Validate blocking modifier / scene evaluation errors on first frame (GEO-03)
        let firstPacket = evaluator.evaluate(
            snapshot: snapshot,
            clipID: resolvedClipID,
            frame: startFrame,
            quality: .full,
            cameraObjectID: resolvedCameraID,
            aspectRatio: settings.aspectRatio
        )
        if firstPacket.hasBlockingErrors {
            let errorDiags = firstPacket.diagnostics.filter { $0.severity == .error }
            throw RenderJobError.blockingEvaluationError(errorDiags.isEmpty ? firstPacket.diagnostics : errorDiags)
        }

        // A chosen camera ignores the camera markers, so its frames never complete a render that followed them.
        let ignoresCuts = request.cameraID != nil && !snapshot.cameraCuts(clipID: resolvedClipID).isEmpty
        let contentHash = RenderSequenceManifest.computeContentHash(
            snapshot: ignoresCuts ? snapshot.holdingCamera(resolvedCameraID, clipID: resolvedClipID) : snapshot,
            cameraID: resolvedCameraID,
            clipID: resolvedClipID,
            settings: settings,
            startFrame: startFrame,
            endFrame: endFrame
        )

        return try destinationPlan(request, fileSystem: fileSystem, contentHash: contentHash,
                                   resolvedCameraID: resolvedCameraID, resolvedCameraName: resolvedCameraName,
                                   resolvedClipID: resolvedClipID, resolvedClipName: resolvedClipName,
                                   sceneDiagnostics: firstPacket.diagnostics)
    }

    /// Only the destination can change while a frozen request waits. Share these checks with
    /// direct execution without repeating scene evaluation or hashing the snapshot.
    private static func destinationPlan(
        _ request: RenderJobRequest, fileSystem: any StorageFileSystem, contentHash: String,
        resolvedCameraID: ObjectID?, resolvedCameraName: String, resolvedClipID: ClipID?, resolvedClipName: String?,
        sceneDiagnostics: [DiagnosticItem], cancellationToken: RenderCancellationToken? = nil
    ) throws -> RenderPreflightSummary {
        func checkCancellation() throws {
            if cancellationToken?.isCancelled == true || Task.isCancelled { throw RenderJobError.cancelled }
        }
        try checkCancellation()
        let settings = request.settings
        let startFrame = request.target.startFrame, endFrame = request.target.endFrame
        var diagnostics = sceneDiagnostics
        var manifestIdentity: FileIdentity?

        // 7. Validate output directory access (if it already exists)
        let outputDir = request.target.outputDirectory
        let outputDirExists = fileSystem.itemExists(at: outputDir)
        if outputDirExists {
            do {
                let attrs = try fileSystem.attributes(at: outputDir)
                guard attrs.isDirectory else {
                    throw RenderJobError.directoryAccessDenied(outputDir)
                }
                _ = try fileSystem.contentsOfDirectory(at: outputDir)
            } catch let jobErr as RenderJobError {
                throw jobErr
            } catch let storageErr as StorageError {
                throw mapStorageError(storageErr, directoryURL: outputDir)
            } catch {
                throw RenderJobError.ioError("Failed to inspect output directory '\(outputDir.path)': \(error.localizedDescription)")
            }

            if fileSystem is LocalFileSystem && !FileManager.default.isWritableFile(atPath: outputDir.path) {
                throw RenderJobError.directoryAccessDenied(outputDir)
            }
        }

        // 8. Check collisions and verify the frames we can still reuse.
        var verifiedToSkip: [Int: RenderManifestFrame] = [:]
        var existingManifest: RenderSequenceManifest? = nil
        var framesToRender: [Int] = Array(startFrame...endFrame)

        switch request.collisionPolicy {
        case .refuseExisting:
            if outputDirExists {
                switch request.target {
                case .singleFrame(_, let url):
                    if fileSystem.itemExists(at: url) {
                        throw RenderJobError.targetCollision(url)
                    }
                case .sequence(let start, let end, let dir, _):
                    let mURL = dir.appendingPathComponent(RenderSequenceManifest.defaultFilename, isDirectory: false)
                    if fileSystem.itemExists(at: mURL) {
                        throw RenderJobError.targetCollision(mURL)
                    }
                    for frame in start...end {
                        try checkCancellation()
                        let fURL = request.target.frameURL(for: frame)
                        if fileSystem.itemExists(at: fURL) {
                            throw RenderJobError.targetCollision(fURL)
                        }
                    }
                }
            }

        case .overwrite:
            // Explicit replacement permitted; render all frames fresh.
            break

        case .resume:
            switch request.target {
            case .singleFrame(_, let url):
                if fileSystem.itemExists(at: url) {
                    throw RenderJobError.staleResumeManifest(
                        "Single-frame target '\(url.lastPathComponent)' already exists and cannot be resumed without a sequence manifest."
                    )
                }

            case .sequence(let start, let end, let dir, _):
                let mURL = dir.appendingPathComponent(RenderSequenceManifest.defaultFilename, isDirectory: false)
                if outputDirExists && fileSystem.itemExists(at: mURL) {
                    do {
                        if try fileSystem.isSymlink(at: mURL) {
                            throw RenderJobError.staleResumeManifest("Manifest '\(mURL.lastPathComponent)' must not be a symbolic link.")
                        }
                    } catch let jobErr as RenderJobError {
                        throw jobErr
                    } catch {
                        throw RenderJobError.staleResumeManifest("Unable to inspect '\(mURL.lastPathComponent)': \(error.localizedDescription)")
                    }

                    let manifestData: Data
                    do {
                        manifestIdentity = try fileSystem.fileIdentity(at: mURL)
                        manifestData = try fileSystem.readData(at: mURL)
                    } catch {
                        throw RenderJobError.staleResumeManifest("Unable to read '\(mURL.lastPathComponent)': \(error.localizedDescription)")
                    }

                    let manifest = try RenderSequenceManifest.parseCanonicalJSON(from: manifestData)
                    try validateManifestCompatibility(
                        manifest: manifest,
                        expectedContentHash: contentHash,
                        expectedRendererBuild: request.rendererBuild,
                        expectedCameraID: resolvedCameraID,
                        expectedClipID: resolvedClipID,
                        expectedSettings: settings,
                        expectedStartFrame: start,
                        expectedEndFrame: end
                    )

                    // Check cancellation between PNG reads, including when the entire job is reusable.
                    var frame = manifest
                    for entry in manifest.frames {
                        try checkCancellation()
                        guard entry.filename == request.target.frameFilename(for: entry.frame) else {
                            throw RenderJobError.staleResumeManifest(
                                "The sequence uses different frame names. Use the original filename prefix or choose another folder."
                            )
                        }
                        frame.frames = [entry]
                        let verification = frame.verifyExistingFrames(in: dir, target: request.target, fileSystem: fileSystem)
                        verifiedToSkip[entry.frame] = verification.verified[entry.frame]
                        diagnostics.append(contentsOf: verification.diagnostics)
                    }
                    guard try fileSystem.fileIdentity(at: mURL) == manifestIdentity else {
                        throw RenderJobError.staleResumeManifest("The sequence manifest changed while checking frames. Retry the render.")
                    }
                    existingManifest = manifest
                    framesToRender = (start...end).filter { verifiedToSkip[$0] == nil }
                } else if outputDirExists {
                    // No manifest present; refuse if any target frame already exists unverified.
                    for frame in start...end {
                        try checkCancellation()
                        let fURL = request.target.frameURL(for: frame)
                        if fileSystem.itemExists(at: fURL) {
                            throw RenderJobError.staleResumeManifest(
                                "Cannot resume in '\(dir.lastPathComponent)': existing frame '\(fURL.lastPathComponent)' found without \(RenderSequenceManifest.defaultFilename)."
                            )
                        }
                    }
                }
            }
        }

        try checkCancellation()
        // 9. Estimate required disk space & verify volume capacity BEFORE creating/writing files
        let estimatedPerFrameBytes = estimatePNGBytes(width: settings.width, height: settings.height)
        let estimatedRequiredBytes = Int64(framesToRender.count) * estimatedPerFrameBytes
            + (request.target.isSequence ? manifestReserveBytes : 0)

        var availableBytesU64: UInt64
        do {
            availableBytesU64 = try fileSystem.availableSpaceBytes(at: outputDir)
        } catch let storageErr as StorageError {
            throw mapStorageError(storageErr, directoryURL: outputDir, requiredBytes: estimatedRequiredBytes)
        } catch {
            throw RenderJobError.ioError("Failed to query available disk space at '\(outputDir.path)': \(error.localizedDescription)")
        }
        // In sandboxed environments where CacheDelete XPC is unavailable, URL.volumeAvailableCapacityForImportantUsage
        // can report 0 even on volumes with ample free space. Fall back to POSIX statfs for LocalFileSystem only.
        if availableBytesU64 == 0 && (fileSystem is LocalFileSystem) {
            if let statfsFree = posixAvailableSpaceBytes(at: outputDir) {
                availableBytesU64 = statfsFree
            }
        }
        let availableBytes = availableBytesU64 > UInt64(Int64.max) ? Int64.max : Int64(availableBytesU64)
        if availableBytes < estimatedRequiredBytes {
            throw RenderJobError.insufficientDiskSpace(
                requiredBytes: estimatedRequiredBytes,
                availableBytes: availableBytes
            )
        }

        // 10. Only submission creates the directory. Execution must finish validation first.
        if !outputDirExists && cancellationToken == nil {
            do {
                try fileSystem.createDirectory(at: outputDir, withIntermediateDirectories: true)
            } catch let storageErr as StorageError {
                throw mapStorageError(storageErr, directoryURL: outputDir, requiredBytes: estimatedRequiredBytes)
            } catch {
                throw RenderJobError.ioError("Failed to create output directory '\(outputDir.path)': \(error.localizedDescription)")
            }
        }

        var summary = RenderPreflightSummary(
            contentHash: contentHash,
            resolvedCameraID: resolvedCameraID,
            resolvedCameraName: resolvedCameraName,
            resolvedClipID: resolvedClipID,
            resolvedClipName: resolvedClipName,
            startFrame: startFrame,
            endFrame: endFrame,
            totalFrames: request.target.totalFrames,
            framesToRender: framesToRender,
            verifiedFramesToSkip: verifiedToSkip,
            existingManifest: existingManifest,
            estimatedRequiredBytes: estimatedRequiredBytes,
            availableDiskBytes: availableBytes,
            diagnostics: diagnostics
        )
        summary.inputs = RenderPlanInputs(request)
        summary.sceneDiagnostics = sceneDiagnostics
        summary.manifestIdentity = manifestIdentity
        return summary
    }

    /// Queue submission checks before preflight creates a directory. Direct callers can
    /// also supply a plan from an earlier renderer, so check again before any writes.
    static func sequenceMismatch(_ request: RenderJobRequest, backend: any FrameRenderBackend,
                                 preflight: RenderPreflightSummary? = nil) -> String? {
        // Check before the still shortcut so a sequence plan cannot be redirected to one file.
        if let preflight, preflight.inputs != RenderPlanInputs(request) {
            return "The preflight does not match this render request. Run preflight again before rendering."
        }
        guard request.target.isSequence else { return nil }
        guard request.rendererBuild.utf8.elementsEqual(backend.rendererBuild.utf8) else {
            return "The sequence request and renderer have different builds. Create a request for the selected renderer."
        }
        guard let preflight else { return nil }
        if let previous = preflight.existingManifest {
            guard request.collisionPolicy == .resume,
                  previous.rendererBuild.utf8.elementsEqual(request.rendererBuild.utf8) else {
                return "The sequence preflight belongs to a different render. Check the sequence again."
            }
        } else if !preflight.verifiedFramesToSkip.isEmpty {
            return "Cannot reuse frames without their verified sequence manifest."
        }
        return nil
    }

    // MARK: - Job Execution with Atomic Staging

    /// Runs a preflighted render job end-to-end, publishing each frame atomically via sibling temp files
    /// and persisting `manifest.render.json` after every completed frame (`REND-03`).
    public static func execute(
        jobID: RenderJobID,
        request: RenderJobRequest,
        preflight submitted: RenderPreflightSummary,
        backend: any FrameRenderBackend,
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        evaluator: SceneEvaluator = SceneEvaluator(priority: .background),
        cancellationToken: RenderCancellationToken = RenderCancellationToken(),
        onProgress: (@Sendable (RenderJobProgress) -> Void)? = nil
    ) -> RenderJobProgress {
        let preflight: RenderPreflightSummary
        do {
            if let reason = sequenceMismatch(request, backend: backend, preflight: submitted) {
                throw PolyCoreError.invalidOperation(reason)
            }
            preflight = try destinationPlan(request, fileSystem: fileSystem, contentHash: submitted.contentHash,
                resolvedCameraID: submitted.resolvedCameraID, resolvedCameraName: submitted.resolvedCameraName,
                resolvedClipID: submitted.resolvedClipID, resolvedClipName: submitted.resolvedClipName,
                sceneDiagnostics: submitted.sceneDiagnostics, cancellationToken: cancellationToken)
            if submitted.existingManifest != nil && preflight.existingManifest == nil {
                throw RenderJobError.staleResumeManifest("The sequence manifest disappeared. Check the output folder before retrying.")
            }
        } catch {
            let cancelled = (error as? RenderJobError) == .cancelled
            let reason = error.localizedDescription
            let result = RenderJobProgress(id: jobID, documentName: request.documentName,
                state: cancelled ? .cancelled : .failed(reason), completedFrames: 0, totalFrames: submitted.totalFrames,
                destinationURL: request.target.destinationURL, errorMessage: cancelled ? nil : reason)
            onProgress?(result)
            return result
        }
        // Every kind of job goes through here, so every kind uses the project's compositing graph.
        let backend = backend as? CompositedFrameBackend ?? CompositedFrameBackend(wrapping: backend, source: SceneFilmSource(evaluator: evaluator))
        let startTime = CFAbsoluteTimeGetCurrent()
        let settings = request.settings
        let totalFrames = preflight.totalFrames
        let skippedCount = preflight.verifiedFramesToSkip.count
        let manifestURL = request.target.manifestURL
        let createdAt = preflight.existingManifest?.createdAt ?? RenderSequenceManifest.utcRFC3339Now()

        // A resume may update only the manifest we just verified, or claim a new name.
        let protectManifest = request.collisionPolicy != .overwrite
        var manifestIdentity = preflight.manifestIdentity
        var manifestFrames = preflight.verifiedFramesToSkip
        var diagnostics = preflight.diagnostics
        if backend.engineKind == .pathTracer, let note = RenderNotice.leftOut(settings, backend.tracing) {
            diagnostics.append(DiagnosticItem(code: "RENDER_MOTION_BLUR_LEFT_OUT", severity: .warning, message: note))
        }

        // A frame can emit many progress updates. Keep the verified URLs in
        // frame order and let progress snapshots share the array until the
        // next successful publication. Resume may leave gaps anywhere.
        var writtenFiles = preflight.verifiedFramesToSkip.keys.sorted().map { request.target.frameURL(for: $0) }

        func makeProgress(
            state: RenderJobState,
            currentFrame: Int? = nil,
            errorMessage: String? = nil,
            failedFrame: Int? = nil
        ) -> RenderJobProgress {
            // The CLI reads the final manifest to report verified outputs.
            var reportedManifest = manifestURL
            if protectManifest, state.isTerminal, let manifestURL {
                let current = try? fileSystem.fileIdentity(at: manifestURL)
                if current == nil || current != manifestIdentity { reportedManifest = nil }
            }
            return RenderJobProgress(
                id: jobID,
                documentName: request.documentName,
                state: state,
                completedFrames: writtenFiles.count,
                totalFrames: totalFrames,
                skippedVerifiedFrames: skippedCount,
                currentFrame: currentFrame,
                elapsedSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - startTime),
                destinationURL: request.target.destinationURL,
                writtenFiles: writtenFiles,
                manifestURL: reportedManifest,
                diagnostics: diagnostics,
                errorMessage: errorMessage,
                failedFrame: failedFrame
            )
        }

        func persistSequenceManifest(status: String) throws {
            guard let mURL = manifestURL else { return }
            let manifest = RenderSequenceManifest(
                schemaVersion: RenderSequenceManifest.currentSchemaVersion,
                contentHash: preflight.contentHash,
                rendererBuild: request.rendererBuild,
                documentUUID: request.snapshot.documentID,
                generation: request.snapshot.generation,
                documentName: request.documentName,
                cameraID: preflight.resolvedCameraID,
                cameraName: preflight.resolvedCameraName,
                clipID: preflight.resolvedClipID,
                clipName: preflight.resolvedClipName,
                width: settings.width,
                height: settings.height,
                samplesPerPixel: settings.samplesPerPixel,
                transparentBackground: settings.transparentBackground,
                startFrame: preflight.startFrame,
                endFrame: preflight.endFrame,
                status: status,
                createdAt: createdAt,
                updatedAt: RenderSequenceManifest.utcRFC3339Now(),
                frames: Array(manifestFrames.values)
            )
            let data = try manifest.encodeCanonicalJSON()
            try atomicPublish(
                data: data,
                to: mURL,
                fileSystem: fileSystem,
                cancellationToken: nil,
                exclusive: protectManifest && manifestIdentity == nil,
                expectedIdentity: manifestIdentity
            )
            if protectManifest { manifestIdentity = try fileSystem.fileIdentity(at: mURL) }
        }

        func checkCancelled() -> Bool {
            cancellationToken.isCancelled || Task.isCancelled
        }

        // Admission is repeated here because other queues may have started jobs between preflight
        // and dispatch. Hold this lease until all readback, staging and manifest work has finished.
        let lease: ResourceLease
        do {
            let budget = try resources(for: request, frames: totalFrames)
            lease = try evaluator.resourceBroker.acquire(budget, priority: .background,
                                                         documentID: request.snapshot.documentID)
        } catch {
            diagnostics.append(resourceDiagnostic(error))
            let failed = makeProgress(state: .failed(error.localizedDescription), errorMessage: error.localizedDescription)
            onProgress?(failed)
            return failed
        }
        defer { lease.release() }

        // Ensure output directory exists in case caller invoked execute directly
        if !fileSystem.itemExists(at: request.target.outputDirectory) {
            do {
                try fileSystem.createDirectory(at: request.target.outputDirectory, withIntermediateDirectories: true)
            } catch let storageErr as StorageError {
                let err = mapStorageError(storageErr, directoryURL: request.target.outputDirectory)
                let failed = makeProgress(state: .failed(err.localizedDescription), errorMessage: err.localizedDescription)
                onProgress?(failed)
                return failed
            } catch {
                let msg = RenderJobError.ioError(error.localizedDescription).localizedDescription
                let failed = makeProgress(state: .failed(msg), errorMessage: msg)
                onProgress?(failed)
                return failed
            }
        }

        // Check cancellation before starting any frame
        if checkCancelled() {
            if manifestURL != nil && !manifestFrames.isEmpty {
                try? persistSequenceManifest(status: "cancelled")
            }
            let cancelled = makeProgress(state: .cancelled)
            onProgress?(cancelled)
            return cancelled
        }

        // Persist initial in-progress manifest for sequence renders (preserves resumed verified frames)
        if manifestURL != nil && !preflight.framesToRender.isEmpty {
            do {
                try persistSequenceManifest(status: "in_progress")
            } catch let jobErr as RenderJobError {
                let failed = makeProgress(state: .failed(jobErr.localizedDescription), errorMessage: jobErr.localizedDescription)
                onProgress?(failed)
                return failed
            } catch {
                let msg = error.localizedDescription
                let failed = makeProgress(state: .failed(msg), errorMessage: msg)
                onProgress?(failed)
                return failed
            }
        }

        let evaluate: @Sendable (Int) -> RenderPacket = { frame in
            evaluator.evaluate(
                snapshot: request.snapshot,
                clipID: preflight.resolvedClipID,
                frame: frame,
                quality: .full,
                cameraObjectID: shotCamera(for: request, frame: frame) ?? preflight.resolvedCameraID,
                aspectRatio: settings.aspectRatio
            )
        }
        var ahead: FrameAhead?
        // An early exit must not leave an evaluation running after its memory lease ends.
        defer { _ = ahead?.packet() }

        for (position, frame) in preflight.framesToRender.enumerated() {
            // 1. Check cancellation BEFORE starting frame
            if checkCancelled() {
                try? persistSequenceManifest(status: "cancelled")
                let cancelled = makeProgress(state: .cancelled, currentFrame: nil)
                onProgress?(cancelled)
                return cancelled
            }

            onProgress?(makeProgress(state: .running, currentFrame: frame))

            let frameStart = CFAbsoluteTimeGetCurrent()

            // 2. Evaluate frozen snapshot at frame
            let packet = ahead?.packet() ?? evaluate(frame)
            ahead = nil

            if packet.hasBlockingErrors {
                let errDiags = packet.diagnostics.filter { $0.severity == .error }
                let blockingErr = RenderJobError.blockingEvaluationError(errDiags.isEmpty ? packet.diagnostics : errDiags)
                diagnostics.append(contentsOf: errDiags)
                let msg = blockingErr.localizedDescription
                manifestFrames[frame] = RenderManifestFrame(
                    frame: frame,
                    filename: request.target.frameFilename(for: frame),
                    bytes: 0,
                    sha256: "",
                    width: settings.width,
                    height: settings.height,
                    status: "failed",
                    renderDurationSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - frameStart),
                    error: msg
                )
                try? persistSequenceManifest(status: "failed")
                let failed = makeProgress(state: .failed(msg), currentFrame: frame, errorMessage: msg, failedFrame: frame)
                onProgress?(failed)
                return failed
            }

            // A link that starts later in the clip is reported as well.
            for note in packet.missingTargetWarnings where !diagnostics.contains(where: { $0.targetEntity == note.targetEntity && $0.message == note.message }) {
                diagnostics.append(note)
            }

            // 3. Check cancellation before GPU dispatch
            if checkCancelled() {
                try? persistSequenceManifest(status: "cancelled")
                let cancelled = makeProgress(state: .cancelled, currentFrame: nil)
                onProgress?(cancelled)
                return cancelled
            }

            // 4. Render frame to color-tagged sRGB PNG, preparing the next one meanwhile.
            // Rendering and publishing still happen strictly in frame order.
            if position + 1 < preflight.framesToRender.count {
                let next = preflight.framesToRender[position + 1]
                ahead = FrameAhead { evaluate(next) }
            }
            let pngData: Data
            let count = GraphicsResetCount(), rendering = makeProgress(state: .running, currentFrame: frame)
            let shown = OSAllocatedUnfairLock(initialState: 0.0)
            func noteResets() {
                guard let summary = count.summary(of: "frame \(frame)") else { return }
                diagnostics.append(DiagnosticItem(code: "RENDER_GRAPHICS_RESET", severity: .warning,
                    message: summary, targetEntity: "frame:\(frame)"))
            }
            do {
                pngData = try GraphicsResetReport.listening({ event in
                    count.hear(event)
                    var update = rendering
                    update.isRepeatingLostWork = event == .repeating
                    update.pictureProgress = shown.withLock { $0 }
                    update.elapsedSeconds = max(0, CFAbsoluteTimeGetCurrent() - startTime)
                    onProgress?(update)
                }, {
                    try backend.renderFrame(
                        request: FrameFilmRequest(snapshot: request.snapshot, clip: preflight.resolvedClipID, tick: packet.evaluatedTick,
                                                  camera: shotCamera(for: request, frame: frame) ?? preflight.resolvedCameraID, width: settings.width, height: settings.height,
                                                  region: request.region, isTransparent: settings.transparentBackground),
                        packet: packet,
                        samplesPerPixel: settings.samplesPerPixel,
                        cancellationToken: cancellationToken,
                        progress: { part in
                            guard shown.withLock({ last in
                                guard part - last >= 0.01 else { return false }
                                last = part
                                return true
                            }) else { return }
                            var update = makeProgress(state: .running, currentFrame: frame)
                            update.pictureProgress = part
                            onProgress?(update)
                        }
                    )
                })
                noteResets()
            } catch {
                noteResets()
                let jobError: RenderJobError
                if let existing = error as? RenderJobError {
                    switch existing {
                    case .cancelled:
                        try? persistSequenceManifest(status: "cancelled")
                        let cancelled = makeProgress(state: .cancelled, currentFrame: nil)
                        onProgress?(cancelled)
                        return cancelled
                    case .gpuRenderFailure, .noMetalDevice, .ioError:
                        jobError = existing
                    default:
                        jobError = .gpuRenderFailure(frame: frame, message: existing.localizedDescription)
                    }
                } else {
                    jobError = .gpuRenderFailure(frame: frame, message: error.localizedDescription)
                }

                let msg = jobError.localizedDescription
                let code: String
                let action: String
                if case .ioError = jobError {
                    code = "RENDER_IO_FAILURE"
                    action = "Verify disk space and folder permissions, then retry."
                } else {
                    code = "RENDER_GPU_FAILURE"
                    action = "Inspect scene resources and retry rendering from frame \(frame)."
                }
                diagnostics.append(DiagnosticItem(
                    code: code,
                    severity: .error,
                    message: msg,
                    targetEntity: "frame:\(frame)",
                    suggestedAction: action
                ))
                manifestFrames[frame] = RenderManifestFrame(
                    frame: frame,
                    filename: request.target.frameFilename(for: frame),
                    bytes: 0,
                    sha256: "",
                    width: settings.width,
                    height: settings.height,
                    status: "failed",
                    renderDurationSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - frameStart),
                    error: msg
                )
                try? persistSequenceManifest(status: "failed")
                let failed = makeProgress(state: .failed(msg), currentFrame: frame, errorMessage: msg, failedFrame: frame)
                onProgress?(failed)
                return failed
            }

            // 5. Check cancellation immediately after GPU render BEFORE publishing
            if checkCancelled() {
                try? persistSequenceManifest(status: "cancelled")
                let cancelled = makeProgress(state: .cancelled, currentFrame: nil)
                onProgress?(cancelled)
                return cancelled
            }

            // 6. Atomically stage to sibling temp file, fsync, and rename into final filename
            let frameURL = request.target.frameURL(for: frame)
            let frameFilename = request.target.frameFilename(for: frame)
            do {
                try atomicPublish(
                    data: pngData,
                    to: frameURL,
                    fileSystem: fileSystem,
                    cancellationToken: cancellationToken,
                    exclusive: request.collisionPolicy == .refuseExisting
                )
            } catch RenderJobError.cancelled {
                try? persistSequenceManifest(status: "cancelled")
                let cancelled = makeProgress(state: .cancelled, currentFrame: nil)
                onProgress?(cancelled)
                return cancelled
            } catch let jobErr as RenderJobError {
                let msg: String
                let action: String
                if case .targetCollision = jobErr {
                    msg = "Another file appeared at '\(frameURL.path)'. The existing file was kept."
                    action = "Choose a new output folder or move the conflicting file before retrying."
                } else {
                    msg = jobErr.localizedDescription
                    action = "Verify disk space and folder permissions, then resume."
                }
                diagnostics.append(DiagnosticItem(
                    code: "RENDER_IO_FAILURE",
                    severity: .error,
                    message: msg,
                    targetEntity: frameFilename,
                    suggestedAction: action
                ))
                try? persistSequenceManifest(status: "failed")
                let failed = makeProgress(state: .failed(msg), currentFrame: frame, errorMessage: msg, failedFrame: frame)
                onProgress?(failed)
                return failed
            } catch {
                let msg = RenderJobError.ioError(error.localizedDescription).localizedDescription
                try? persistSequenceManifest(status: "failed")
                let failed = makeProgress(state: .failed(msg), currentFrame: frame, errorMessage: msg, failedFrame: frame)
                onProgress?(failed)
                return failed
            }

            // 7. Record verified frame entry & atomically persist manifest after every completed frame
            let frameDuration = max(0.0, CFAbsoluteTimeGetCurrent() - frameStart)
            let entry = RenderManifestFrame(
                frame: frame,
                filename: frameFilename,
                bytes: Int64(pngData.count),
                sha256: RenderSequenceManifest.sha256Hex(pngData),
                width: settings.width,
                height: settings.height,
                status: "verified",
                renderDurationSeconds: frameDuration,
                error: nil
            )
            manifestFrames[frame] = entry
            // The planner visits missing frames in ascending order. Every
            // earlier frame has now been verified or successfully written.
            writtenFiles.insert(frameURL, at: frame - preflight.startFrame)

            if let manifestURL {
                do {
                    let isLast = writtenFiles.count == totalFrames
                    try persistSequenceManifest(status: isLast ? "completed" : "in_progress")
                } catch {
                    let jobError = error as? RenderJobError ?? .ioError(error.localizedDescription)
                    let msg = jobError.localizedDescription
                    diagnostics.append(DiagnosticItem(
                        code: "RENDER_IO_FAILURE", severity: .error, message: msg,
                        targetEntity: manifestURL.lastPathComponent,
                        suggestedAction: "Check the sequence manifest and output folder before retrying."
                    ))
                    let failed = makeProgress(state: .failed(msg), currentFrame: frame, errorMessage: msg, failedFrame: frame)
                    onProgress?(failed)
                    return failed
                }
            }

            onProgress?(makeProgress(state: .running, currentFrame: frame))
        }

        // The last new frame already published a completed manifest. A verified repeat
        // needs no write unless it was interrupted before recording completion.
        if manifestURL != nil, preflight.framesToRender.isEmpty, preflight.existingManifest?.status != "completed" {
            do {
                try persistSequenceManifest(status: "completed")
            } catch let jobErr as RenderJobError {
                let msg = jobErr.localizedDescription
                let failed = makeProgress(state: .failed(msg), errorMessage: msg)
                onProgress?(failed)
                return failed
            } catch {
                let msg = RenderJobError.ioError(error.localizedDescription).localizedDescription
                let failed = makeProgress(state: .failed(msg), errorMessage: msg)
                onProgress?(failed)
                return failed
            }
        }

        let completed = makeProgress(state: .completed, currentFrame: nil)
        onProgress?(completed)
        return completed
    }

    // MARK: - Atomic Sibling Staging Helper

    /// Writes `data` to a hidden sibling temporary file `.<filename>.tmp.<uuid>`, flushes via `fsync`,
    /// and atomically renames/replaces into `destinationURL`. Guarantees removal of the temp file on any failure or cancellation.
    internal static func atomicPublish(
        data: Data,
        to destinationURL: URL,
        fileSystem: any StorageFileSystem,
        cancellationToken: RenderCancellationToken?,
        exclusive: Bool = false,
        expectedIdentity: FileIdentity? = nil
    ) throws {
        let dir = destinationURL.deletingLastPathComponent()
        let tempName = ".\(destinationURL.lastPathComponent).tmp.\(UUID().uuidString.lowercased())"
        let tempURL = dir.appendingPathComponent(tempName, isDirectory: false)

        var published = false
        defer {
            if !published {
                try? fileSystem.removeItem(at: tempURL)
            }
        }

        do {
            try fileSystem.writeData(data, to: tempURL)
            try fileSystem.fsync(at: tempURL)

            if let token = cancellationToken, token.isCancelled || Task.isCancelled {
                throw RenderJobError.cancelled
            }

            if exclusive {
                // RENAME_EXCL makes the collision decision at publication. The existence
                // checks only distinguish a late arrival from another storage failure.
                do {
                    try fileSystem.publishNewPackage(at: destinationURL, from: tempURL)
                } catch StorageError.ioError where fileSystem.itemExists(at: tempURL)
                    && fileSystem.itemExists(at: destinationURL) {
                    throw RenderJobError.targetCollision(destinationURL)
                }
            } else {
                // Check after staging, including best-effort failure and cancellation checkpoints.
                if let expectedIdentity, (try? fileSystem.fileIdentity(at: destinationURL)) != expectedIdentity {
                    throw RenderJobError.ioError("The manifest at '\(destinationURL.path)' changed or disappeared. Choose a new output folder.")
                }
                try fileSystem.replaceItem(at: destinationURL, withItemAt: tempURL)
            }
            published = true
        } catch let jobErr as RenderJobError {
            throw jobErr
        } catch let storageErr as StorageError {
            throw mapStorageError(storageErr, directoryURL: dir, requiredBytes: Int64(data.count))
        } catch {
            throw RenderJobError.ioError("Atomic publish failed for '\(destinationURL.lastPathComponent)': \(error.localizedDescription)")
        }
    }

    // MARK: - Internal Validation Helpers

    public static func estimatePNGBytes(width: Int, height: Int) -> Int64 {
        let pixels = Int64(max(1, width)) * Int64(max(1, height))
        // Conservative compressed PNG estimate (~1 byte/pixel, minimum 16 KiB per frame)
        return max(16_384, pixels)
    }

    private static func posixAvailableSpaceBytes(at url: URL) -> UInt64? {
        var probe = url
        let fm = FileManager.default
        while !fm.fileExists(atPath: probe.path) {
            let parent = probe.deletingLastPathComponent()
            if parent.path == probe.path { break }
            probe = parent
        }
        if let attrs = try? fm.attributesOfFileSystem(forPath: probe.path),
           let freeNum = attrs[.systemFreeSize] as? NSNumber,
           freeNum.int64Value > 0 {
            return freeNum.uint64Value
        }
        return nil
    }

    /// The chosen camera, else the one the clip's markers give this frame, else the active camera.
    /// Tells how long a large picture takes, and how much memory it needs, before it is rendered.
    public static func estimate(_ request: RenderJobRequest, tracing: PathTracerSettings, cancellationToken: RenderCancellationToken = .init()) throws
        -> LargePictureEstimate {
        guard case .singleFrame(let frame, _) = request.target else {
            throw RenderJobError.invalidFrameRange("Only a single picture has an estimate.")
        }
        let settings = request.settings
        try settings.validate()
        if let reason = largeRefusal(for: request) { throw RenderJobError.invalidDimensions(reason) }
        guard let camera = shotCamera(for: request, frame: frame) ?? firstSceneCamera(in: request.snapshot)?.id else {
            throw RenderJobError.invalidCamera("No active camera exists in document '\(request.documentName)'.")
        }
        let packet = SceneEvaluator(priority: .background).evaluate(snapshot: request.snapshot, clipID: request.clipID, frame: frame, quality: .full,
                                                                    cameraObjectID: camera, aspectRatio: settings.aspectRatio)
        return try PathTracedFrameRenderBackend(settings: tracing).estimate(
            packet: packet, width: settings.width, height: settings.height, transparentBackground: settings.transparentBackground,
            cancellationToken: cancellationToken)
    }

    private static func shotCamera(for request: RenderJobRequest, frame: Int) -> ObjectID? {
        request.cameraID ?? request.snapshot.shotCamera(clipID: request.clipID, frame: frame)
    }

    private static func firstSceneCamera(in snapshot: DocumentSnapshot) -> SceneObject? {
        for oid in snapshot.objectOrder {
            if let obj = snapshot.objects[oid], case .camera = obj.kind {
                return obj
            }
        }
        for oid in snapshot.objects.keys.sorted() {
            if let obj = snapshot.objects[oid], case .camera = obj.kind {
                return obj
            }
        }
        return nil
    }

    private static func validateAssetHealth(in snapshot: DocumentSnapshot) throws {
        // Check all referenced images across materials (catches missing or corrupt images per DOC-02 / REND-03)
        for imgID in snapshot.referencedImages().sorted() {
            guard let img = snapshot.images[imgID] else {
                throw RenderJobError.missingOrCorruptAsset("Referenced image \(imgID.uuidString) is missing from document resources.")
            }
            if img.isMissingOrCorrupt {
                throw RenderJobError.missingOrCorruptAsset("Image '\(img.name)' (\(imgID.uuidString)) is missing or corrupt.")
            }
        }

        // Check render-visible mesh objects for missing meshes or materials
        for oid in snapshot.objects.keys.sorted() {
            guard let obj = snapshot.objects[oid],
                  case .mesh(let meshData) = obj.kind,
                  snapshot.effectiveRenderVisible(objectID: oid) else {
                continue
            }
            guard snapshot.meshes[meshData.meshID] != nil else {
                throw RenderJobError.missingOrCorruptAsset("Object '\(obj.name)' references missing mesh \(meshData.meshID.uuidString).")
            }
            for slot in meshData.materialSlots {
                guard let matID = slot else { continue }
                guard let mat = snapshot.materials[matID] else {
                    throw RenderJobError.missingOrCorruptAsset("Object '\(obj.name)' references missing material \(matID.uuidString).")
                }
                for imgID in mat.referencedImageIDs.sorted() {
                    guard let img = snapshot.images[imgID] else {
                        throw RenderJobError.missingOrCorruptAsset("Material '\(mat.name)' references missing image \(imgID.uuidString).")
                    }
                    if img.isMissingOrCorrupt {
                        throw RenderJobError.missingOrCorruptAsset("Material '\(mat.name)' uses missing or corrupt image '\(img.name)'.")
                    }
                }
            }
        }
    }

    private static func validateManifestCompatibility(
        manifest: RenderSequenceManifest,
        expectedContentHash: String,
        expectedRendererBuild: String,
        expectedCameraID: ObjectID?,
        expectedClipID: ClipID?,
        expectedSettings: RenderSettings,
        expectedStartFrame: Int,
        expectedEndFrame: Int
    ) throws {
        if !manifest.rendererBuild.utf8.elementsEqual(expectedRendererBuild.utf8) {
            throw RenderJobError.staleResumeManifest(
                "Renderer build changed (manifest '\(manifest.rendererBuild)' vs current '\(expectedRendererBuild)'); a new output set is required."
            )
        }
        if manifest.width != expectedSettings.width || manifest.height != expectedSettings.height {
            throw RenderJobError.staleResumeManifest(
                "Output dimensions changed (manifest \(manifest.width)x\(manifest.height) vs current \(expectedSettings.width)x\(expectedSettings.height)); a new output set is required."
            )
        }
        if manifest.samplesPerPixel != expectedSettings.samplesPerPixel {
            throw RenderJobError.staleResumeManifest(
                "Samples per pixel changed (manifest \(manifest.samplesPerPixel)x vs current \(expectedSettings.samplesPerPixel)x); a new output set is required."
            )
        }
        if manifest.transparentBackground != expectedSettings.transparentBackground {
            throw RenderJobError.staleResumeManifest(
                "Transparent background setting changed; a new output set is required."
            )
        }
        if manifest.cameraID != expectedCameraID {
            throw RenderJobError.staleResumeManifest(
                "Camera selection changed; a new output set is required."
            )
        }
        if manifest.clipID != expectedClipID {
            throw RenderJobError.staleResumeManifest(
                "Animation clip selection changed; a new output set is required."
            )
        }
        if manifest.startFrame != expectedStartFrame || manifest.endFrame != expectedEndFrame {
            throw RenderJobError.staleResumeManifest(
                "Frame range changed (manifest \(manifest.startFrame)...\(manifest.endFrame) vs current \(expectedStartFrame)...\(expectedEndFrame)); a new output set is required."
            )
        }
        if manifest.contentHash != expectedContentHash {
            throw RenderJobError.staleResumeManifest(
                "The scene or its render settings changed since these frames were made, or this version of MacPoly draws them differently, for example with the glow of the scene (contentHash mismatch). The finished frames are untouched. Render into a new folder."
            )
        }
    }

    private static func mapStorageError(
        _ error: StorageError,
        directoryURL: URL,
        requiredBytes: Int64 = 0
    ) -> RenderJobError {
        switch error {
        case .diskFull(let req, let avail):
            let reqSigned = req > UInt64(Int64.max) ? Int64.max : max(requiredBytes, Int64(req))
            let availSigned = avail > UInt64(Int64.max) ? Int64.max : Int64(avail)
            return .insufficientDiskSpace(requiredBytes: reqSigned, availableBytes: availSigned)
        case .permissionDenied:
            return .directoryAccessDenied(directoryURL)
        default:
            return .ioError(error.localizedDescription)
        }
    }
}

/// One frame evaluated on another thread while the previous frame renders.
private final class FrameAhead {
    private let result = OSAllocatedUnfairLock<RenderPacket?>(initialState: nil)
    private let work: DispatchWorkItem

    init(_ evaluate: @escaping @Sendable () -> RenderPacket) {
        work = DispatchWorkItem { [result] in
            let packet = evaluate()
            result.withLock { $0 = packet }
        }
        DispatchQueue.global(qos: .utility).async(execute: work)
    }

    /// Waits for the evaluation. Waiting on the work item also raises its priority to the caller's.
    func packet() -> RenderPacket? {
        work.wait()
        return result.withLock { $0 }
    }
}
