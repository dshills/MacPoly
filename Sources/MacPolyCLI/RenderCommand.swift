import Foundation
import Darwin
import Dispatch
import Metal
import os
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal
import PolyJobs

// MARK: - `macpoly render` (REND-02, REND-03, AUTO-01)

internal enum RenderCommand {
    final class SignalController: @unchecked Sendable {
        private let queue = DispatchQueue(label: "com.macpoly.cli.signals", qos: .userInteractive)
        private let sigintSource: any DispatchSourceSignal
        private let sigtermSource: any DispatchSourceSignal
        private let announced = OSAllocatedUnfairLock(initialState: false)

        init(token: RenderCancellationToken,
             notice: String = "Received interrupt signal; cancelling render and preserving verified frames...\n") {
            signal(SIGINT, SIG_IGN)
            signal(SIGTERM, SIG_IGN)

            let intSrc = DispatchSource.makeSignalSource(signal: SIGINT, queue: queue)
            let termSrc = DispatchSource.makeSignalSource(signal: SIGTERM, queue: queue)
            self.sigintSource = intSrc
            self.sigtermSource = termSrc

            let announcedLock = self.announced
            let handleInterrupt: @Sendable () -> Void = {
                token.cancel()
                let shouldAnnounce = announcedLock.withLock { already -> Bool in
                    if already { return false }
                    already = true
                    return true
                }
                if shouldAnnounce {
                    CLIIO.writeStderr(notice)
                }
            }

            intSrc.setEventHandler(handler: handleInterrupt)
            termSrc.setEventHandler(handler: handleInterrupt)
            intSrc.resume()
            termSrc.resume()
        }

        func stop() {
            sigintSource.cancel()
            sigtermSource.cancel()
            signal(SIGINT, SIG_DFL)
            signal(SIGTERM, SIG_DFL)
        }
    }

    static func run(_ options: RenderOptions) -> CLIExitCode {
        // Discover the device while the CPU loads the document. Defer both
        // reporting the result and building a backend until input validation
        // finishes, so malformed requests retain their original diagnostics.
        let discovered = OSAllocatedUnfairLock(initialState: false)
        let discovery = DispatchGroup()
        if !isForceNoMetalEnabled() {
            DispatchQueue.global(qos: .userInitiated).async(group: discovery) {
                let available = MTLCreateSystemDefaultDevice() != nil
                discovered.withLock { $0 = available }
            }
        }

        // 1. Load package (CPU-only) so documentHash is available for all subsequent diagnostics
        let loaded: PackageLoadResult
        let documentHash: String
        do {
            (loaded, documentHash) = try PackageLoader.load(packagePath: options.packagePath, command: .render)
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .invalidInput,
                errors: [CLIDiagnostic(code: "cli.unexpected_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        let snapshot = loaded.snapshot

        // 2. Validate frame selection bounds (exit 3 invalid input)
        switch options.frameSelection {
        case .single(let frame):
            if frame < 0 {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_frame_range",
                            severity: .error,
                            message: "Frame index \(frame) must be non-negative.",
                            frame: frame,
                            suggestedAction: "Pass a non-negative integer frame such as '--frame 0'."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }
        case .range(let start, let end):
            if start < 0 || end < 0 || start > end {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_frame_range",
                            severity: .error,
                            message: "Invalid frame range \(start):\(end) (requires 0 <= start <= end).",
                            suggestedAction: "Pass an inclusive ascending range such as '--range 0:47'."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }
        }

        // 3. Validate explicit dimension overrides
        var effectiveSettings = snapshot.renderSettings
        if let w = options.width {
            guard (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(w) else {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_dimensions",
                            severity: .error,
                            message: "Render width \(w) is outside supported range (\(RenderSettings.minDimension)...\(RenderSettings.maxLargeDimension)).",
                            suggestedAction: "Specify '--width' between \(RenderSettings.minDimension) and \(RenderSettings.maxLargeDimension)."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }
            effectiveSettings.width = w
        }
        if let h = options.height {
            guard (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(h) else {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_dimensions",
                            severity: .error,
                            message: "Render height \(h) is outside supported range (\(RenderSettings.minDimension)...\(RenderSettings.maxLargeDimension)).",
                            suggestedAction: "Specify '--height' between \(RenderSettings.minDimension) and \(RenderSettings.maxLargeDimension)."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }
            effectiveSettings.height = h
        }
        if let s = options.samples {
            effectiveSettings.samplesPerPixel = s
        }
        if options.transparent {
            effectiveSettings.transparentBackground = true
        }

        // 4. Resolve optional --camera and --clip identifiers (ambiguous name -> exit 3 with matching UUIDs)
        let explicitCameraID: ObjectID?
        let explicitClipID: ClipID?
        let resolvedClipNameForPrefix: String?
        do {
            if let cameraQuery = options.cameraQuery {
                let resolved = try EntityResolver.resolveCamera(
                    query: cameraQuery,
                    in: snapshot,
                    command: .render,
                    documentHash: documentHash
                )
                explicitCameraID = resolved.id
                effectiveSettings.activeCameraID = resolved.id
            } else {
                explicitCameraID = nil // Markers in the clip may change the camera from frame to frame.
            }

            if let clipQuery = options.clipQuery {
                let clip = try EntityResolver.resolveClip(
                    query: clipQuery,
                    in: snapshot,
                    command: .render,
                    documentHash: documentHash
                )
                explicitClipID = clip.id
                effectiveSettings.activeClipID = clip.id
                resolvedClipNameForPrefix = clip.name
            } else if let activeClipID = snapshot.renderSettings.activeClipID,
                      let clip = snapshot.clips[activeClipID] {
                explicitClipID = activeClipID
                resolvedClipNameForPrefix = clip.name
            } else {
                explicitClipID = nil
                resolvedClipNameForPrefix = nil
            }
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .invalidInput,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "cli.resolve_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        // 5. Verify Metal GPU device availability BEFORE preflight creates directories or touches disk (T17 / exit 6)
        discovery.wait()
        if !discovered.withLock({ $0 }) {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .deviceOrRenderFailure,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "render.no_metal_device",
                        severity: .error,
                        message: "No usable Metal GPU device is available for rendering.",
                        suggestedAction: "Run 'macpoly render' on a Mac with an active Metal GPU (validate and inspect work without Metal)."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .deviceOrRenderFailure
        }

        let isSingleFrame: Bool
        let singleFrameIndex: Int?
        switch options.frameSelection {
        case .single(let f):
            isSingleFrame = true
            singleFrameIndex = f
        case .range:
            isSingleFrame = false
            singleFrameIndex = nil
        }

        let capturedPathTraceOutput = OSAllocatedUnfairLock<PathTraceOutput?>(initialState: nil)
        var chosenTracing = effectiveSettings.pathTracing(samples: options.pathTracerSPP, bounces: options.pathTracerBounces,
            denoise: options.pathTracerDenoise, fStop: options.pathTracerApertureFStop, focusDistance: options.pathTracerFocusDistance,
            glow: options.pathTracerGlow, bounceLimit: options.pathTracerBounceLimit)
        if let shutter = options.pathTracerShutter { chosenTracing.motionBlurShutter = shutter }
        let tracing = chosenTracing
        let backend: any FrameRenderBackend
        do {
            switch options.engine {
            case .raster:
                backend = try MetalFrameRenderBackend()
            case .pathTracer:
                let wantsAOVs = isSingleFrame && options.aovDirectoryPath != nil
                var ptSettings = tracing
                ptSettings.enableAOVExport = wantsAOVs
                backend = try PathTracedFrameRenderBackend(
                    settings: ptSettings,
                    onOutput: { output in
                        if wantsAOVs, output.aovs == nil {
                            throw RenderJobError.ioError("Missing requested render layers.")
                        }
                        capturedPathTraceOutput.withLock { $0 = output }
                    }
                )
            }
        } catch RenderJobError.noMetalDevice {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .deviceOrRenderFailure,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "render.no_metal_device",
                        severity: .error,
                        message: "No usable Metal GPU device is available for rendering.",
                        suggestedAction: "Run 'macpoly render' on a Mac with an active Metal GPU."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .deviceOrRenderFailure
        } catch {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .deviceOrRenderFailure,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "render.device_init_failed",
                        severity: .error,
                        message: "Failed to initialize Metal \(options.engine == .pathTracer ? "path tracer" : "offscreen renderer"): \(error.localizedDescription)",
                        suggestedAction: "Verify GPU availability and macOS Metal runtime support."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .deviceOrRenderFailure
        }

        // 6. Construct target & collision policy (with optional staging directory for movie export)
        let overallStartTime = CFAbsoluteTimeGetCurrent()
        let movieFormat: MovieOutputFormat? = options.format.isMovie ? options.format.movieOutputFormat : nil
        let movieOutputURL: URL?
        let movieStagingDir: URL?

        if let movieFormat {
            let outURL = URL(fileURLWithPath: options.outputPath, isDirectory: false)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: outURL.path, isDirectory: &isDir) {
                if isDir.boolValue {
                    let env = CLIEnvelope(
                        command: .render,
                        status: .error,
                        exitCode: .ioOrPermission,
                        documentHash: documentHash,
                        errors: [
                            CLIDiagnostic(
                                code: "io.output_is_directory",
                                severity: .error,
                                message: "Movie output path '\(options.outputPath)' is an existing directory.",
                                suggestedAction: "Pass a movie file path (e.g. 'output.\(movieFormat.fileExtension)') for '--format \(options.format.rawValue)'."
                            )
                        ]
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return .ioOrPermission
                }
                if !options.overwrite {
                    let env = CLIEnvelope(
                        command: .render,
                        status: .error,
                        exitCode: .ioOrPermission,
                        documentHash: documentHash,
                        errors: [
                            CLIDiagnostic(
                                code: "io.target_exists",
                                severity: .error,
                                message: "Output target '\(outURL.lastPathComponent)' already exists; refusing to overwrite.",
                                suggestedAction: "Pass '--overwrite' to replace the existing movie file."
                            )
                        ]
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return .ioOrPermission
                }
            }

            if (movieFormat == .mp4H264 || movieFormat == .mp4HEVC) &&
                (effectiveSettings.width % 2 != 0 || effectiveSettings.height % 2 != 0) {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_dimensions",
                            severity: .error,
                            message: "\(movieFormat.displayName) requires even width and height (got \(effectiveSettings.width)x\(effectiveSettings.height)).",
                            suggestedAction: "Specify even '--width' and '--height' values (e.g. 1920x1080)."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }
            if movieFormat == .proRes422 && effectiveSettings.width % 2 != 0 {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .invalidInput,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "cli.invalid_dimensions",
                            severity: .error,
                            message: "\(movieFormat.displayName) requires an even width (got \(effectiveSettings.width)x\(effectiveSettings.height)).",
                            suggestedAction: "Specify an even '--width' value."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .invalidInput
            }

            movieOutputURL = outURL
            movieStagingDir = FileManager.default.temporaryDirectory
                .appendingPathComponent("macpoly-movie-staging-\(UUID().uuidString.lowercased())", isDirectory: true)
        } else {
            movieOutputURL = nil
            movieStagingDir = nil
        }

        defer {
            if let stagingDir = movieStagingDir {
                try? FileManager.default.removeItem(at: stagingDir)
            }
        }

        let outputTarget: RenderOutputTarget
        switch options.frameSelection {
        case .single(let frame):
            let outURL = URL(fileURLWithPath: options.outputPath, isDirectory: false)
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: outURL.path, isDirectory: &isDir), isDir.boolValue {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .ioOrPermission,
                    documentHash: documentHash,
                    errors: [
                        CLIDiagnostic(
                            code: "io.output_is_directory",
                            severity: .error,
                            message: "Single-frame output path '\(options.outputPath)' is an existing directory.",
                            suggestedAction: "Pass a PNG file path (e.g. 'frame-0000.png') for '--frame', or use '--range' for a directory."
                        )
                    ]
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .ioOrPermission
            }
            outputTarget = .singleFrame(frame: frame, outputURL: outURL)

        case .range(let start, let end):
            if let stagingDir = movieStagingDir {
                outputTarget = .sequence(
                    startFrame: start,
                    endFrame: end,
                    outputDirectory: stagingDir,
                    filenamePrefix: "frame"
                )
            } else {
                let outDirURL = URL(fileURLWithPath: options.outputPath, isDirectory: true)
                let rawPrefix = options.prefix ?? resolvedClipNameForPrefix ?? snapshot.name
                let safePrefix = sanitizeSequencePrefix(rawPrefix)
                outputTarget = .sequence(
                    startFrame: start,
                    endFrame: end,
                    outputDirectory: outDirURL,
                    filenamePrefix: safePrefix
                )
            }
        }

        let collisionPolicy: RenderCollisionPolicy
        if movieStagingDir != nil || options.estimateOnly {
            collisionPolicy = .overwrite
        } else if options.overwrite {
            collisionPolicy = .overwrite
        } else if options.resume {
            collisionPolicy = .resume
        } else {
            collisionPolicy = .refuseExisting
        }

        var request = RenderJobRequest(
            snapshot: options.viewLight.flatMap { ViewLight.lit(snapshot, named: $0) } ?? snapshot,
            cameraID: explicitCameraID,
            clipID: explicitClipID,
            settings: effectiveSettings,
            target: outputTarget,
            collisionPolicy: collisionPolicy,
            rendererBuild: backend.rendererBuild,
            documentName: snapshot.name
        )
        // The option was checked when it was read.
        if let part = options.region { request.region = try? FilmRegion.part(typed: part, width: effectiveSettings.width, height: effectiveSettings.height) }

        // 7. Install SIGINT / SIGTERM cancellation handler before preflight & execution
        let cancellationToken = RenderCancellationToken()
        let signalController = SignalController(token: cancellationToken)
        defer { signalController.stop() }

        let evaluator = SceneEvaluator()

        // 8. Preflight validation (assets, evaluation, folder access, collisions/resume manifest, disk space)
        let preflight: RenderPreflightSummary
        do {
            preflight = try RenderJobRunner.preflight(
                request: request,
                evaluator: evaluator,
                largestSide: backend.largestSide
            )
        } catch let jobErr as RenderJobError {
            let mapped = mapRenderJobError(jobErr)
            let env = CLIEnvelope(
                command: .render,
                status: mapped.exitCode == .interrupted ? .cancelled : .error,
                exitCode: mapped.exitCode,
                documentHash: documentHash,
                outputs: [],
                warnings: [],
                errors: mapped.errors,
                result: nil
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return mapped.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .ioOrPermission,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "render.preflight_failed", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .ioOrPermission
        }

        // A large picture can take hours, so its time and memory are known before it starts.
        var estimate: LargePictureEstimate?
        if effectiveSettings.isLarge || options.estimateOnly {
            do {
                guard effectiveSettings.isLarge else {
                    throw RenderJobError.invalidDimensions("An estimate is only for pictures of more than \(RenderSettings.maxDimension) pixels a side.")
                }
                let measured = try RenderJobRunner.estimate(request, tracing: tracing, cancellationToken: cancellationToken)
                CLIIO.writeStderr("\(effectiveSettings.width) x \(effectiveSettings.height) in tiles. \(measured.summary)\(RenderNotice.leftOut(effectiveSettings, tracing).map { " " + $0 } ?? "")\n")
                estimate = measured
            } catch {
                let mapped = mapRenderJobError(error is CancellationError ? .cancelled : (error as? RenderJobError) ?? .gpuRenderFailure(frame: 0, message: error.localizedDescription))
                CLIIO.emitEnvelope(CLIEnvelope(command: .render, status: mapped.exitCode == .interrupted ? .cancelled : .error, exitCode: mapped.exitCode,
                                               documentHash: documentHash, outputs: [], warnings: [], errors: mapped.errors), jsonMode: options.json)
                return mapped.exitCode
            }
        }
        if options.estimateOnly, let estimate {
            var payload = RenderResultPayload(
                mode: "estimate", engine: options.engine.rawValue, cameraID: preflight.resolvedCameraID?.uuidString, cameraName: preflight.resolvedCameraName,
                clipID: preflight.resolvedClipID?.uuidString, clipName: preflight.resolvedClipName, width: effectiveSettings.width,
                height: effectiveSettings.height, samples: effectiveSettings.samplesPerPixel, transparentBackground: effectiveSettings.transparentBackground,
                framesRendered: 0, framesReused: 0, framesFailed: 0, manifestPath: nil, elapsedSeconds: 0)
            payload.estimatedSeconds = estimate.seconds
            payload.estimatedMemoryBytes = LargePictureEstimate.memoryLimit
            let notes = RenderNotice.leftOut(effectiveSettings, tracing).map { [CLIDiagnostic(code: "RENDER_MOTION_BLUR_LEFT_OUT", severity: .warning, message: $0)] } ?? []
            CLIIO.emitEnvelope(CLIEnvelope(command: .render, status: .ok, exitCode: .ok, documentHash: documentHash, outputs: [], warnings: notes, errors: [],
                                           result: .render(payload)), jsonMode: options.json) { "ESTIMATE \(effectiveSettings.width)x\(effectiveSettings.height): \(estimate.summary)" }
            return .ok
        }

        // 9. Execute render job with progress routed strictly to stderr
        let lastReported = OSAllocatedUnfairLock<(completed: Int, current: Int?, percent: Int)>(initialState: (-1, nil, 0))
        let totalFrames = preflight.totalFrames

        if preflight.verifiedFramesToSkip.count > 0 {
            CLIIO.writeStderr("Resuming render: reusing \(preflight.verifiedFramesToSkip.count) verified frame(s), rendering \(preflight.framesToRender.count) frame(s)...\n")
        }

        let progress = RenderJobRunner.execute(
            jobID: RenderJobID(),
            request: request,
            preflight: preflight,
            backend: backend,
            evaluator: evaluator,
            cancellationToken: cancellationToken,
            onProgress: { update in
                switch update.state {
                case .running where update.isRepeatingLostWork:
                    CLIIO.writeStderr(GraphicsResetReport.note + "\n")
                case .running:
                    let pct = Int(update.fractionCompleted * 100)
                    let shouldEmit = lastReported.withLock { state -> Bool in
                        if state.completed == update.completedFrames && state.current == update.currentFrame && pct == state.percent {
                            return false
                        }
                        state = (update.completedFrames, update.currentFrame, pct)
                        return true
                    }
                    guard shouldEmit else { return }
                    if let frame = update.currentFrame {
                        CLIIO.writeStderr("Rendering frame \(frame) (\(update.completedFrames)/\(totalFrames), \(pct)%)...\n")
                    }
                case .completed:
                    CLIIO.writeStderr("Completed \(update.completedFrames)/\(totalFrames) frame(s) in \(String(format: "%.2f", update.elapsedSeconds))s.\n")
                case .cancelled:
                    CLIIO.writeStderr("Render interrupted after \(update.completedFrames)/\(totalFrames) verified frame(s).\n")
                case .failed(let msg):
                    CLIIO.writeStderr("Render failed: \(msg)\n")
                case .queued, .preflighting, .cancelling:
                    break
                }
            }
        )

        // The runner removes its own staging files. Other writers may share this directory.
        // RenderSettings samples are raster MSAA. Report path tracing samples
        // separately from the last successfully completed frame, even on error.
        let engineLabel: String? = options.engine == .pathTracer ? "pathtracer" : nil
        let requestedSamples = options.engine == .pathTracer ? tracing.samplesPerPixel : effectiveSettings.samplesPerPixel
        let lastPTOutput = capturedPathTraceOutput.withLock { $0 }
        let skinWarnings = CLIDiagnostic.skinWarnings(
            CPUPathTracer.skinNotice(in: snapshot, usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing))

        // 10. Handle movie encoding if requested
        if let movieFormat, let movieOutputURL {
            var warnings = skinWarnings
            var errors: [CLIDiagnostic] = []
            for diag in progress.diagnostics {
                let cliDiag = CLIDiagnostic(from: diag, frame: progress.failedFrame)
                if diag.severity == .error {
                    errors.append(cliDiag)
                } else if diag.severity == .warning {
                    warnings.append(cliDiag)
                }
            }

            let framesRendered = max(0, progress.completedFrames - progress.skippedVerifiedFrames)
            let totalElapsed = max(0.0, CFAbsoluteTimeGetCurrent() - overallStartTime)

            switch progress.state {
            case .completed:
                if cancellationToken.isCancelled {
                    warnings.append(CLIDiagnostic(
                        code: "cli.interrupted",
                        severity: .warning,
                        message: "Movie render was interrupted before encoding.",
                        suggestedAction: "Re-run the command to render and encode the movie."
                    ))
                    let payload = RenderResultPayload(
                        mode: "movie",
                        engine: engineLabel,
                        cameraID: preflight.resolvedCameraID?.uuidString,
                        cameraName: preflight.resolvedCameraName,
                        clipID: preflight.resolvedClipID?.uuidString,
                        clipName: preflight.resolvedClipName,
                        width: effectiveSettings.width,
                        height: effectiveSettings.height,
                        samples: requestedSamples,
                        samplesRendered: lastPTOutput?.samplesRendered,
                        usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                        transparentBackground: effectiveSettings.transparentBackground,
                        framesRendered: framesRendered,
                        framesReused: 0,
                        framesFailed: 0,
                        manifestPath: nil,
                        elapsedSeconds: totalElapsed
                    )
                    let env = CLIEnvelope(
                        command: .render,
                        status: .cancelled,
                        exitCode: .interrupted,
                        documentHash: documentHash,
                        outputs: [],
                        warnings: warnings,
                        errors: [],
                        result: .render(payload)
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return .interrupted
                }

                // Gather staged PNG frames in deterministic ascending order
                var framePNGs: [Data] = []
                framePNGs.reserveCapacity(preflight.totalFrames)
                do {
                    for frame in preflight.startFrame...preflight.endFrame {
                        let frameURL = outputTarget.frameURL(for: frame)
                        framePNGs.append(try Data(contentsOf: frameURL))
                    }
                } catch {
                    let payload = RenderResultPayload(
                        mode: "movie",
                        engine: engineLabel,
                        cameraID: preflight.resolvedCameraID?.uuidString,
                        cameraName: preflight.resolvedCameraName,
                        clipID: preflight.resolvedClipID?.uuidString,
                        clipName: preflight.resolvedClipName,
                        width: effectiveSettings.width,
                        height: effectiveSettings.height,
                        samples: requestedSamples,
                        samplesRendered: lastPTOutput?.samplesRendered,
                        usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                        transparentBackground: effectiveSettings.transparentBackground,
                        framesRendered: framesRendered,
                        framesReused: 0,
                        framesFailed: 0,
                        manifestPath: nil,
                        elapsedSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - overallStartTime)
                    )
                    let env = CLIEnvelope(
                        command: .render,
                        status: .error,
                        exitCode: .ioOrPermission,
                        documentHash: documentHash,
                        outputs: [],
                        warnings: warnings,
                        errors: [
                            CLIDiagnostic(
                                code: "io.movie_staging_read_failed",
                                severity: .error,
                                message: "Failed to read staged PNG frame for movie encoding: \(error.localizedDescription)",
                                suggestedAction: "Verify temporary disk space and retry."
                            )
                        ],
                        result: .render(payload)
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return .ioOrPermission
                }

                let clip = explicitClipID.flatMap { snapshot.clips[$0] }
                CLIIO.writeStderr("Encoding \(framePNGs.count) frame(s) to \(movieFormat.displayName)...\n")

                let encodeRequest = MovieExportRequest(
                    outputURL: movieOutputURL,
                    format: movieFormat,
                    width: effectiveSettings.width,
                    height: effectiveSettings.height,
                    clip: clip,
                    overwrite: options.overwrite
                )
                let fps = encodeRequest.frameRate.map { "\($0.numerator)/\($0.denominator)" } ?? String(encodeRequest.fps)

                do {
                    let movieResult = try encodeMovieSynchronously(framePNGs: framePNGs, request: encodeRequest)
                    let finalElapsed = max(0.0, CFAbsoluteTimeGetCurrent() - overallStartTime)
                    let outputKind: CLIOutputKind = (movieResult.format.fileExtension == "mp4") ? .mp4 : .mov
                    let movieRecord = CLIOutputRecord(
                        path: options.outputPath,
                        kind: outputKind,
                        bytes: Int(movieResult.bytes),
                        sha256: movieResult.sha256,
                        frame: nil
                    )
                    let payload = RenderResultPayload(
                        mode: "movie",
                        engine: engineLabel,
                        cameraID: preflight.resolvedCameraID?.uuidString,
                        cameraName: preflight.resolvedCameraName,
                        clipID: preflight.resolvedClipID?.uuidString,
                        clipName: preflight.resolvedClipName,
                        width: effectiveSettings.width,
                        height: effectiveSettings.height,
                        samples: requestedSamples,
                        samplesRendered: lastPTOutput?.samplesRendered,
                        usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                        transparentBackground: effectiveSettings.transparentBackground,
                        framesRendered: movieResult.frameCount,
                        framesReused: 0,
                        framesFailed: 0,
                        manifestPath: nil,
                        elapsedSeconds: finalElapsed
                    )
                    let env = CLIEnvelope(
                        command: .render,
                        status: .ok,
                        exitCode: .ok,
                        documentHash: documentHash,
                        outputs: [movieRecord],
                        warnings: warnings,
                        errors: [],
                        result: .render(payload)
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json) {
                        "RENDERED movie (\(options.format.rawValue)): \(options.outputPath) (frames=\(movieResult.frameCount), \(effectiveSettings.width)x\(effectiveSettings.height) @ \(fps)fps, bytes=\(movieResult.bytes), elapsed=\(String(format: "%.2f", finalElapsed))s)"
                    }
                    return .ok
                } catch let jobErr as RenderJobError {
                    let mapped = mapRenderJobError(jobErr)
                    let payload = RenderResultPayload(
                        mode: "movie",
                        engine: engineLabel,
                        cameraID: preflight.resolvedCameraID?.uuidString,
                        cameraName: preflight.resolvedCameraName,
                        clipID: preflight.resolvedClipID?.uuidString,
                        clipName: preflight.resolvedClipName,
                        width: effectiveSettings.width,
                        height: effectiveSettings.height,
                        samples: requestedSamples,
                        samplesRendered: lastPTOutput?.samplesRendered,
                        usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                        transparentBackground: effectiveSettings.transparentBackground,
                        framesRendered: framesRendered,
                        framesReused: 0,
                        framesFailed: 0,
                        manifestPath: nil,
                        elapsedSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - overallStartTime)
                    )
                    let env = CLIEnvelope(
                        command: .render,
                        status: mapped.exitCode == .interrupted ? .cancelled : .error,
                        exitCode: mapped.exitCode,
                        documentHash: documentHash,
                        outputs: [],
                        warnings: warnings,
                        errors: mapped.errors,
                        result: .render(payload)
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return mapped.exitCode
                } catch {
                    let payload = RenderResultPayload(
                        mode: "movie",
                        engine: engineLabel,
                        cameraID: preflight.resolvedCameraID?.uuidString,
                        cameraName: preflight.resolvedCameraName,
                        clipID: preflight.resolvedClipID?.uuidString,
                        clipName: preflight.resolvedClipName,
                        width: effectiveSettings.width,
                        height: effectiveSettings.height,
                        samples: requestedSamples,
                        samplesRendered: lastPTOutput?.samplesRendered,
                        usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                        transparentBackground: effectiveSettings.transparentBackground,
                        framesRendered: framesRendered,
                        framesReused: 0,
                        framesFailed: 0,
                        manifestPath: nil,
                        elapsedSeconds: max(0.0, CFAbsoluteTimeGetCurrent() - overallStartTime)
                    )
                    let env = CLIEnvelope(
                        command: .render,
                        status: .error,
                        exitCode: .ioOrPermission,
                        documentHash: documentHash,
                        outputs: [],
                        warnings: warnings,
                        errors: [
                            CLIDiagnostic(
                                code: "render.movie_encode_failed",
                                severity: .error,
                                message: "Movie encoding failed: \(error.localizedDescription)",
                                suggestedAction: "Verify destination path, codec settings, and disk space."
                            )
                        ],
                        result: .render(payload)
                    )
                    CLIIO.emitEnvelope(env, jsonMode: options.json)
                    return .ioOrPermission
                }

            case .cancelled:
                warnings.append(CLIDiagnostic(
                    code: "cli.interrupted",
                    severity: .warning,
                    message: "Movie render was interrupted by signal; temporary staged frames cleaned up.",
                    suggestedAction: "Re-run the command to render and encode the movie."
                ))
                let payload = RenderResultPayload(
                    mode: "movie",
                    engine: engineLabel,
                    cameraID: preflight.resolvedCameraID?.uuidString,
                    cameraName: preflight.resolvedCameraName,
                    clipID: preflight.resolvedClipID?.uuidString,
                    clipName: preflight.resolvedClipName,
                    width: effectiveSettings.width,
                    height: effectiveSettings.height,
                    samples: requestedSamples,
                    samplesRendered: lastPTOutput?.samplesRendered,
                    usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                    transparentBackground: effectiveSettings.transparentBackground,
                    framesRendered: framesRendered,
                    framesReused: 0,
                    framesFailed: 0,
                    manifestPath: nil,
                    elapsedSeconds: totalElapsed
                )
                let env = CLIEnvelope(
                    command: .render,
                    status: .cancelled,
                    exitCode: .interrupted,
                    documentHash: documentHash,
                    outputs: [],
                    warnings: warnings,
                    errors: [],
                    result: .render(payload)
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .interrupted

            case .failed(let msg):
                let exitCode = classifyExecutionFailureExitCode(progress: progress)
                if errors.isEmpty {
                    errors.append(CLIDiagnostic(
                        code: exitCode == .deviceOrRenderFailure ? "render.gpu_failure" : "render.failed",
                        severity: .error,
                        message: msg,
                        frame: progress.failedFrame,
                        suggestedAction: "Inspect diagnostics and retry rendering."
                    ))
                }
                let payload = RenderResultPayload(
                    mode: "movie",
                    engine: engineLabel,
                    cameraID: preflight.resolvedCameraID?.uuidString,
                    cameraName: preflight.resolvedCameraName,
                    clipID: preflight.resolvedClipID?.uuidString,
                    clipName: preflight.resolvedClipName,
                    width: effectiveSettings.width,
                    height: effectiveSettings.height,
                    samples: requestedSamples,
                    samplesRendered: lastPTOutput?.samplesRendered,
                    usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                    transparentBackground: effectiveSettings.transparentBackground,
                    framesRendered: framesRendered,
                    framesReused: 0,
                    framesFailed: 1,
                    manifestPath: nil,
                    elapsedSeconds: totalElapsed
                )
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: exitCode,
                    documentHash: documentHash,
                    outputs: [],
                    warnings: warnings,
                    errors: errors,
                    result: .render(payload)
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return exitCode

            case .queued, .preflighting, .running, .cancelling:
                let payload = RenderResultPayload(
                    mode: "movie",
                    engine: engineLabel,
                    cameraID: preflight.resolvedCameraID?.uuidString,
                    cameraName: preflight.resolvedCameraName,
                    clipID: preflight.resolvedClipID?.uuidString,
                    clipName: preflight.resolvedClipName,
                    width: effectiveSettings.width,
                    height: effectiveSettings.height,
                    samples: requestedSamples,
                    samplesRendered: lastPTOutput?.samplesRendered,
                    usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
                    transparentBackground: effectiveSettings.transparentBackground,
                    framesRendered: framesRendered,
                    framesReused: 0,
                    framesFailed: 0,
                    manifestPath: nil,
                    elapsedSeconds: totalElapsed
                )
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .deviceOrRenderFailure,
                    documentHash: documentHash,
                    outputs: [],
                    warnings: warnings,
                    errors: [CLIDiagnostic(code: "render.incomplete_state", severity: .error, message: "Render job terminated in non-terminal state.")],
                    result: .render(payload)
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .deviceOrRenderFailure
            }
        }

        // 11. Build output records (verified PNGs + optional AOVs + manifest) and result payload
        var outputs = collectRenderOutputs(
            progress: progress,
            target: outputTarget,
            userOutputPath: options.outputPath
        )

        var writtenAOVPaths: [String: String]? = nil
        if progress.state == .completed,
           options.engine == .pathTracer,
           isSingleFrame,
           let aovDirPath = options.aovDirectoryPath,
           let aovs = lastPTOutput?.aovs {
            let aovDirURL = URL(fileURLWithPath: aovDirPath, isDirectory: true)
            do {
                let written = try PathTracedFrameRenderBackend.writeAOVBundle(aovs, to: aovDirURL)
                var displayMap: [String: String] = [:]
                let orderedEntries: [(key: String, filename: String, kind: CLIOutputKind, data: Data)] = [
                    ("albedo", "albedo.png", .png, aovs.albedoPNG),
                    ("normal", "normal.png", .png, aovs.normalPNG),
                    ("depth", "depth.png", .png, aovs.depthPNG),
                    ("linearHDR", "beauty-linear.tiff", .tiff, aovs.linearHDRTIFF)
                ]
                for entry in orderedEntries {
                    if written[entry.key] != nil {
                        let displayPath = (aovDirPath as NSString).appendingPathComponent(entry.filename)
                        displayMap[entry.key] = displayPath
                        outputs.append(CLIOutputRecord(
                            path: displayPath,
                            kind: entry.kind,
                            bytes: entry.data.count,
                            sha256: CLIIO.sha256Hex(entry.data),
                            frame: singleFrameIndex
                        ))
                    }
                }
                writtenAOVPaths = displayMap
            } catch {
                let env = CLIEnvelope(
                    command: .render,
                    status: .error,
                    exitCode: .ioOrPermission,
                    documentHash: documentHash,
                    outputs: outputs,
                    warnings: [],
                    errors: [
                        CLIDiagnostic(
                            code: "io.aov_write_failed",
                            severity: .error,
                            message: "Failed to write path tracer AOV passes to '\(aovDirPath)': \(error.localizedDescription)",
                            suggestedAction: "Verify directory permissions and disk space for '--aov-dir'."
                        )
                    ],
                    result: nil
                )
                CLIIO.emitEnvelope(env, jsonMode: options.json)
                return .ioOrPermission
            }
        }

        let framesReused = progress.skippedVerifiedFrames
        let framesRendered = max(0, progress.completedFrames - framesReused)
        let framesFailed: Int
        if case .failed = progress.state {
            framesFailed = 1
        } else {
            framesFailed = 0
        }

        let manifestDisplayPath: String?
        if let mURL = progress.manifestURL, FileManager.default.fileExists(atPath: mURL.path) {
            if outputTarget.isSequence {
                manifestDisplayPath = (options.outputPath as NSString).appendingPathComponent(RenderSequenceManifest.defaultFilename)
            } else {
                manifestDisplayPath = mURL.path
            }
        } else {
            manifestDisplayPath = nil
        }

        var resultPayload = RenderResultPayload(
            mode: outputTarget.isSequence ? "sequence" : "single",
            engine: engineLabel,
            cameraID: preflight.resolvedCameraID?.uuidString,
            cameraName: preflight.resolvedCameraName,
            clipID: preflight.resolvedClipID?.uuidString,
            clipName: preflight.resolvedClipName,
            width: effectiveSettings.width,
            height: effectiveSettings.height,
            samples: requestedSamples,
            samplesRendered: lastPTOutput?.samplesRendered,
            usedHardwareRayTracing: lastPTOutput?.usedHardwareRayTracing,
            aovPaths: writtenAOVPaths,
            transparentBackground: effectiveSettings.transparentBackground,
            framesRendered: framesRendered,
            framesReused: framesReused,
            framesFailed: framesFailed,
            manifestPath: manifestDisplayPath,
            elapsedSeconds: progress.elapsedSeconds
        )
        resultPayload.estimatedSeconds = estimate?.seconds
        resultPayload.estimatedMemoryBytes = estimate.map { _ in LargePictureEstimate.memoryLimit }

        var warnings = skinWarnings
        var errors: [CLIDiagnostic] = []
        for diag in progress.diagnostics {
            let cliDiag = CLIDiagnostic(from: diag, frame: progress.failedFrame)
            if diag.severity == .error {
                errors.append(cliDiag)
            } else if diag.severity == .warning {
                warnings.append(cliDiag)
            }
        }

        switch progress.state {
        case .completed:
            let env = CLIEnvelope(
                command: .render,
                status: .ok,
                exitCode: .ok,
                documentHash: documentHash,
                outputs: outputs,
                warnings: warnings,
                errors: [],
                result: .render(resultPayload)
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json) {
                if options.engine == .pathTracer {
                    let spp = lastPTOutput?.samplesRendered ?? tracing.samplesPerPixel
                    let aovNote = writtenAOVPaths != nil ? ", aovs=\(options.aovDirectoryPath ?? "")" : ""
                    return "RENDERED \(resultPayload.mode) [pathtracer]: \(options.outputPath) (rendered=\(framesRendered), reused=\(framesReused), \(effectiveSettings.width)x\(effectiveSettings.height) @ \(spp) spp\(aovNote), elapsed=\(String(format: "%.2f", progress.elapsedSeconds))s)"
                }
                return "RENDERED \(resultPayload.mode): \(options.outputPath) (rendered=\(framesRendered), reused=\(framesReused), \(effectiveSettings.width)x\(effectiveSettings.height) @ \(effectiveSettings.samplesPerPixel)x, elapsed=\(String(format: "%.2f", progress.elapsedSeconds))s)"
            }
            return .ok

        case .cancelled:
            warnings.append(CLIDiagnostic(
                code: "cli.interrupted",
                severity: .warning,
                message: "Render was interrupted by signal; \(progress.completedFrames) verified frame(s) preserved.",
                suggestedAction: outputTarget.isSequence
                    ? "Re-run with '--resume' to render the remaining frames."
                    : "Re-run the command to render the frame."
            ))
            let env = CLIEnvelope(
                command: .render,
                status: .cancelled,
                exitCode: .interrupted,
                documentHash: documentHash,
                outputs: outputs,
                warnings: warnings,
                errors: [],
                result: .render(resultPayload)
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .interrupted

        case .failed(let msg):
            let exitCode = classifyExecutionFailureExitCode(progress: progress)
            if errors.isEmpty {
                errors.append(CLIDiagnostic(
                    code: exitCode == .deviceOrRenderFailure ? "render.gpu_failure" : "render.failed",
                    severity: .error,
                    message: msg,
                    frame: progress.failedFrame,
                    suggestedAction: "Inspect diagnostics and retry rendering."
                ))
            }
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: exitCode,
                documentHash: documentHash,
                outputs: outputs,
                warnings: warnings,
                errors: errors,
                result: .render(resultPayload)
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return exitCode

        case .queued, .preflighting, .running, .cancelling:
            let env = CLIEnvelope(
                command: .render,
                status: .error,
                exitCode: .deviceOrRenderFailure,
                documentHash: documentHash,
                outputs: outputs,
                warnings: warnings,
                errors: [CLIDiagnostic(code: "render.incomplete_state", severity: .error, message: "Render job terminated in non-terminal state.")],
                result: .render(resultPayload)
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .deviceOrRenderFailure
        }
    }

    // MARK: - Helpers

    private static func encodeMovieSynchronously(
        framePNGs: [Data],
        request: MovieExportRequest
    ) throws -> MovieExportResult {
        let resultBox = OSAllocatedUnfairLock<Result<MovieExportResult, any Error>?>(initialState: nil)
        let semaphore = DispatchSemaphore(value: 0)
        Task.detached(priority: .userInitiated) {
            do {
                let encoded = try await MovieEncoder.encodeSequence(framePNGs: framePNGs, request: request)
                resultBox.withLock { $0 = .success(encoded) }
            } catch {
                resultBox.withLock { $0 = .failure(error) }
            }
            semaphore.signal()
        }
        semaphore.wait()
        switch resultBox.withLock({ $0 }) {
        case .success(let result):
            return result
        case .failure(let error):
            throw error
        case nil:
            throw RenderJobError.ioError("Movie encoder exited without producing a result.")
        }
    }

    static func isForceNoMetalEnabled() -> Bool {
        guard let raw = ProcessInfo.processInfo.environment["MACPOLY_FORCE_NO_METAL"] else {
            return false
        }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return trimmed == "1" || trimmed == "true" || trimmed == "yes"
    }

    static func sanitizeSequencePrefix(_ raw: String) -> String {
        let allowed = raw.unicodeScalars.map { scalar -> Character in
            let v = scalar.value
            let ok = (v >= 0x30 && v <= 0x39)
                || (v >= 0x41 && v <= 0x5A)
                || (v >= 0x61 && v <= 0x7A)
                || v == 0x5F || v == 0x2D
            return ok ? Character(scalar) : "_"
        }
        var cleaned = String(allowed).trimmingCharacters(in: CharacterSet(charactersIn: "_-"))
        while cleaned.contains("..") {
            cleaned = cleaned.replacingOccurrences(of: "..", with: "_")
        }
        if cleaned.isEmpty {
            return "frame"
        }
        if let first = cleaned.unicodeScalars.first {
            let v = first.value
            let isAlnum = (v >= 0x30 && v <= 0x39) || (v >= 0x41 && v <= 0x5A) || (v >= 0x61 && v <= 0x7A)
            if !isAlnum {
                cleaned = "f" + cleaned
            }
        }
        if cleaned.count > 120 {
            cleaned = String(cleaned.prefix(120))
        }
        return cleaned
    }

    private static func collectRenderOutputs(
        progress: RenderJobProgress,
        target: RenderOutputTarget,
        userOutputPath: String
    ) -> [CLIOutputRecord] {
        var records: [CLIOutputRecord] = []

        if case .sequence(_, _, let dir, _) = target,
           let manifestURL = progress.manifestURL,
           let manifestData = try? Data(contentsOf: manifestURL),
           let manifest = try? RenderSequenceManifest.parseCanonicalJSON(from: manifestData) {
            for frameEntry in manifest.frames.sorted(by: { $0.frame < $1.frame }) where frameEntry.status == "verified" {
                let frameFileURL = dir.appendingPathComponent(frameEntry.filename, isDirectory: false)
                if FileManager.default.fileExists(atPath: frameFileURL.path) {
                    let displayPath = (userOutputPath as NSString).appendingPathComponent(frameEntry.filename)
                    records.append(CLIOutputRecord(
                        path: displayPath,
                        kind: .png,
                        bytes: Int(frameEntry.bytes),
                        sha256: frameEntry.sha256.isEmpty ? nil : frameEntry.sha256,
                        frame: frameEntry.frame
                    ))
                }
            }
            let manifestDisplayPath = (userOutputPath as NSString).appendingPathComponent(RenderSequenceManifest.defaultFilename)
            records.append(CLIOutputRecord(
                path: manifestDisplayPath,
                kind: .renderManifest,
                bytes: manifestData.count,
                sha256: CLIIO.sha256Hex(manifestData),
                frame: nil
            ))
            return records
        }

        // Single-frame (or fallback without manifest)
        for url in progress.writtenFiles {
            guard let data = try? Data(contentsOf: url) else { continue }
            let displayPath: String
            let frameNum: Int?
            switch target {
            case .singleFrame(let f, _):
                displayPath = userOutputPath
                frameNum = f
            case .sequence:
                displayPath = (userOutputPath as NSString).appendingPathComponent(url.lastPathComponent)
                frameNum = nil
            }
            records.append(CLIOutputRecord(
                path: displayPath,
                kind: .png,
                bytes: data.count,
                sha256: CLIIO.sha256Hex(data),
                frame: frameNum
            ))
        }
        return records
    }

    private static func mapRenderJobError(_ error: RenderJobError) -> (exitCode: CLIExitCode, errors: [CLIDiagnostic]) {
        switch error {
        case .invalidCamera(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "render.invalid_camera", severity: .error, message: msg, suggestedAction: "Pass a valid camera name or UUID via '--camera'.")])
        case .invalidClip(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "render.invalid_clip", severity: .error, message: msg, suggestedAction: "Pass a valid clip name or UUID via '--clip'.")])
        case .invalidFrameRange(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "render.invalid_frame_range", severity: .error, message: msg, suggestedAction: "Provide a valid non-negative frame or ascending range.")])
        case .invalidDimensions(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "render.invalid_dimensions", severity: .error, message: msg, suggestedAction: "Use sides of 16...4096 pixels, or up to 16384 with '--engine pathtracer --frame N', and samples 1 or 4.")])
        case .missingOrCorruptAsset(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "doc.corrupt_image", severity: .error, message: msg, suggestedAction: "Relink or replace missing/corrupt resources in MacPoly before rendering.")])
        case .staleResumeManifest(let msg):
            return (.invalidInput, [CLIDiagnostic(code: "render.stale_manifest", severity: .error, message: msg, suggestedAction: "Use a new output directory or pass '--overwrite' to render a fresh sequence.")])
        case .blockingEvaluationError(let diags):
            let hasMod = diags.contains { CLIErrorMapper.isModifierDiagnosticCode($0.code) }
            let code: CLIExitCode = hasMod ? .unsupportedOrUnapprovedLoss : .invalidInput
            let mapped = diags.isEmpty
                ? [CLIDiagnostic(code: "render.evaluation_blocked", severity: .error, message: error.localizedDescription)]
                : diags.map { CLIDiagnostic(from: $0) }
            return (code, mapped)
        case .targetCollision(let url):
            return (.ioOrPermission, [CLIDiagnostic(
                code: "io.target_exists",
                severity: .error,
                message: "Output target '\(url.lastPathComponent)' already exists; refusing to overwrite.",
                suggestedAction: "Pass '--overwrite' to replace existing outputs or '--resume' to continue a verified sequence."
            )])
        case .directoryAccessDenied(let url):
            return (.ioOrPermission, [CLIDiagnostic(
                code: "io.permission_denied",
                severity: .error,
                message: "Access denied for output directory '\(url.lastPathComponent)'.",
                suggestedAction: "Check filesystem permissions for the output directory."
            )])
        case .insufficientDiskSpace(let required, let available):
            return (.ioOrPermission, [CLIDiagnostic(
                code: "io.disk_full",
                severity: .error,
                message: "Insufficient disk space for render output: required \(required) bytes, available \(available) bytes.",
                suggestedAction: "Free disk space on the destination volume and retry."
            )])
        case .ioError(let msg):
            return (.ioOrPermission, [CLIDiagnostic(code: "io.error", severity: .error, message: msg, suggestedAction: "Verify destination path, permissions, and disk space.")])
        case .noMetalDevice:
            return (.deviceOrRenderFailure, [CLIDiagnostic(code: "render.no_metal_device", severity: .error, message: error.localizedDescription, suggestedAction: "Run on a Mac with a usable Metal GPU device.")])
        case .gpuRenderFailure(let frame, let msg):
            return (.deviceOrRenderFailure, [CLIDiagnostic(code: "render.gpu_failure", severity: .error, message: msg, frame: frame, suggestedAction: "Retry rendering from frame \(frame) using '--resume'.")])
        case .cancelled:
            return (.interrupted, [CLIDiagnostic(code: "cli.interrupted", severity: .warning, message: "Render job was cancelled.")])
        }
    }

    private static func classifyExecutionFailureExitCode(progress: RenderJobProgress) -> CLIExitCode {
        if progress.diagnostics.contains(where: { $0.code == "RENDER_GPU_FAILURE" }) {
            return .deviceOrRenderFailure
        }
        if progress.diagnostics.contains(where: { $0.code == "RENDER_IO_FAILURE" }) {
            return .ioOrPermission
        }
        if progress.diagnostics.contains(where: { CLIErrorMapper.isModifierDiagnosticCode($0.code) }) {
            return .unsupportedOrUnapprovedLoss
        }
        if progress.failedFrame != nil {
            return .deviceOrRenderFailure
        }
        return .ioOrPermission
    }
}
