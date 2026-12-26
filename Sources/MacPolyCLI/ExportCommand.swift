import Foundation
import Darwin
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyExchange

// MARK: - `macpoly export` (IO-01, IO-02, AUTO-01)

internal enum ExportCommand {
    static func run(_ options: ExportOptions) -> CLIExitCode {
        let loaded: PackageLoadResult
        let documentHash: String
        do {
            (loaded, documentHash) = try PackageLoader.load(packagePath: options.packagePath, command: .export)
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .invalidInput,
                errors: [CLIDiagnostic(code: "cli.unexpected_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        var snapshot = loaded.snapshot

        // 1. Validate --current-pose frame if specified
        if let poseFrame = options.currentPoseFrame, (poseFrame < 0 || poseFrame > Int64.max / TimeClock.ticksPerSecond) {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .invalidInput,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "cli.invalid_frame",
                        severity: .error,
                        message: "Current pose frame \(poseFrame) must be non-negative and fit the animation clock.",
                        frame: poseFrame,
                        suggestedAction: "Pass a non-negative integer frame to '--current-pose'."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        // 2. Resolve optional --camera, --clip, and --object identifiers before preflight
        let resolvedClipID: ClipID?
        let selectedObjectIDs: Set<ObjectID>?
        do {
            if let cameraQuery = options.cameraQuery {
                let cam = try EntityResolver.resolveCamera(
                    query: cameraQuery,
                    in: snapshot,
                    command: .export,
                    documentHash: documentHash
                )
                snapshot.renderSettings.activeCameraID = cam.id
            }

            if let clipQuery = options.clipQuery {
                let clip = try EntityResolver.resolveClip(
                    query: clipQuery,
                    in: snapshot,
                    command: .export,
                    documentHash: documentHash
                )
                resolvedClipID = clip.id
            } else {
                resolvedClipID = snapshot.renderSettings.activeClipID
            }

            if !options.objectQueries.isEmpty {
                var set = Set<ObjectID>()
                for query in options.objectQueries {
                    let obj = try EntityResolver.resolveObject(
                        query: query,
                        in: snapshot,
                        command: .export,
                        documentHash: documentHash
                    )
                    set.insert(obj.id)
                }
                selectedObjectIDs = set
            } else {
                selectedObjectIDs = nil
            }
        } catch let failure as CLIFailure {
            CLIIO.emitEnvelope(failure.envelope, jsonMode: options.json)
            return failure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .invalidInput,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "cli.resolve_error", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        // 3. Refuse existing target without --overwrite BEFORE writing anything (and verify parent path)
        let outputURL = URL(fileURLWithPath: options.outputPath)
        if !options.overwrite && pathExistsOrSymlink(outputURL.path) {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .ioOrPermission,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "io.target_exists",
                        severity: .error,
                        message: "Output file '\(options.outputPath)' already exists; refusing to overwrite.",
                        suggestedAction: "Pass '--overwrite' to replace the existing file or choose a different '--output' path."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .ioOrPermission
        }

        // 4. Generate export bytes in memory FIRST so blocked / unapproved-loss exports NEVER touch disk
        let evaluator = SceneEvaluator()
        let exportData: Data
        let report: ExchangeConversionReport

        do {
            switch options.format {
            case .glb:
                let glbOpts = GLBExportOptions(
                    selectedObjectIDs: selectedObjectIDs,
                    currentPoseFrame: options.currentPoseFrame,
                    clipID: options.clipQuery == nil ? nil : resolvedClipID,
                    includeHiddenRenderEnabled: true,
                    approvedLosses: options.allowedLosses,
                    evaluator: evaluator,
                    useMotionPivots: options.useMotionPivots
                )
                (exportData, report) = try GLBExporter.exportGLB(snapshot: snapshot, options: glbOpts)

            case .obj:
                let objOpts = OBJExportOptions(
                    currentPoseFrame: options.currentPoseFrame, clipID: resolvedClipID,
                    selectedObjectIDs: selectedObjectIDs,
                    approvedLosses: options.allowedLosses,
                    axisProfile: OBJAxisProfile(),
                    includeHiddenRenderEnabled: true,
                    evaluator: evaluator
                )
                (exportData, report) = try OBJExchange.exportOBJ(snapshot: snapshot, options: objOpts)

            case .usdz:
                let usdOpts = USDExportOptions(
                    selectedObjectIDs: selectedObjectIDs,
                    includeAnimation: options.currentPoseFrame == nil,
                    currentPoseFrame: options.currentPoseFrame,
                    clipID: options.clipQuery == nil ? nil : resolvedClipID,
                    approvedLosses: options.allowedLosses,
                    evaluator: evaluator
                )
                (exportData, report) = try USDExporter.exportUSDZ(snapshot: snapshot, options: usdOpts)

            case .usda:
                let usdOpts = USDExportOptions(
                    selectedObjectIDs: selectedObjectIDs,
                    includeAnimation: options.currentPoseFrame == nil,
                    currentPoseFrame: options.currentPoseFrame,
                    clipID: options.clipQuery == nil ? nil : resolvedClipID,
                    approvedLosses: options.allowedLosses,
                    evaluator: evaluator
                )
                let (usdaString, _, usdReport) = try USDExporter.exportUSDA(snapshot: snapshot, options: usdOpts)
                exportData = Data(usdaString.utf8)
                report = usdReport
            }
        } catch let exchangeErr as ExchangeError {
            return emitExchangeError(
                exchangeErr,
                options: options,
                documentHash: documentHash
            )
        } catch {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .invalidInput,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "export.failed", severity: .error, message: error.localizedDescription)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput
        }

        // 5. Write atomically via sibling temporary file + fsync + rename (never mutating source package)
        do {
            try atomicWriteFile(data: exportData, to: outputURL, overwrite: options.overwrite)
        } catch let writeFailure as CLIFailure {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: writeFailure.exitCode,
                documentHash: documentHash,
                errors: writeFailure.errors
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return writeFailure.exitCode
        } catch {
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .ioOrPermission,
                documentHash: documentHash,
                errors: [
                    CLIDiagnostic(
                        code: "io.write_failed",
                        severity: .error,
                        message: "Failed to write output '\(options.outputPath)': \(error.localizedDescription)",
                        suggestedAction: "Verify the destination directory exists and is writable."
                    )
                ]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .ioOrPermission
        }

        // 6. Compute summary counts & diagnostics
        var counts = computeExportCounts(
            snapshot: snapshot,
            format: options.format,
            selectedObjectIDs: selectedObjectIDs,
            currentPoseFrame: options.currentPoseFrame
        )
        if let exported = report.exportedClipNames {
            counts.clips = exported.count
        } else if options.useMotionPivots {
            // The profile requires exactly one clip. A moving root can have no authored tracks.
            counts.clips = 1
        }
        let sha256 = CLIIO.sha256Hex(exportData)
        let appliedLosses = report.requiredLossCodes.map(\.rawValue).sorted()

        var warnings: [CLIDiagnostic] = report.warnings.map { CLIDiagnostic(from: $0) }
        for loss in report.losses {
            warnings.append(CLIDiagnostic(
                code: "loss.\(loss.code.rawValue)",
                severity: .warning,
                message: loss.message,
                entity: loss.affectedEntities.isEmpty ? nil : loss.affectedEntities.joined(separator: ", "),
                lossCode: loss.code.rawValue,
                suggestedAction: "Approved via --allow-loss \(loss.code.rawValue)."
            ))
        }

        let outputKind: CLIOutputKind
        switch options.format {
        case .glb: outputKind = .glb
        case .obj: outputKind = .obj
        case .usdz: outputKind = .usdz
        case .usda: outputKind = .usda
        }
        let outputRecord = CLIOutputRecord(
            path: options.outputPath,
            kind: outputKind,
            bytes: exportData.count,
            sha256: sha256,
            frame: options.currentPoseFrame
        )

        let payload = ExportResultPayload(
            format: options.format.rawValue,
            outputPath: options.outputPath,
            exportedObjects: counts.objects,
            exportedMeshes: counts.meshes,
            exportedMaterials: counts.materials,
            exportedClips: counts.clips,
            approvedLosses: appliedLosses,
            informationalConversions: report.informationalNotes,
            motionPathChanges: report.motionPathChanges
        )

        let envelope = CLIEnvelope(
            command: .export,
            status: .ok,
            exitCode: .ok,
            documentHash: documentHash,
            outputs: [outputRecord],
            warnings: warnings,
            errors: [],
            result: .export(payload)
        )

        CLIIO.emitEnvelope(envelope, jsonMode: options.json) {
            let note = (report.motionPathChanges ?? []).map { change in
                "\nChanged GLB root and local keys: \(change.originalPath.joined(separator: " / ")) → \(change.exportedPath.joined(separator: " / "))"
            }.joined()
            return "EXPORTED \(options.format.rawValue.uppercased()): \(options.outputPath) (\(exportData.count) bytes, sha256=\(sha256), objects=\(counts.objects), meshes=\(counts.meshes), materials=\(counts.materials), clips=\(counts.clips))\(note)"
        }
        return .ok
    }

    // MARK: - Exchange Error Mapping

    private static func emitExchangeError(
        _ error: ExchangeError,
        options: ExportOptions,
        documentHash: String
    ) -> CLIExitCode {
        switch error {
        case .unapprovedLosses(let unapproved, let report):
            let sortedMissing = unapproved.sorted { $0.rawValue < $1.rawValue }
            let suggestedFlags = sortedMissing.map { "--allow-loss \($0.rawValue)" }.joined(separator: " ")
            let lossesByCode = Dictionary(grouping: report.losses, by: \.code)
            var errorDiags: [CLIDiagnostic] = []
            for code in sortedMissing {
                let items = lossesByCode[code] ?? []
                let msg = items.first?.message ?? "Export requires explicit acknowledgement of '\(code.rawValue)' loss."
                let entities = items.flatMap(\.affectedEntities)
                errorDiags.append(CLIDiagnostic(
                    code: "loss.\(code.rawValue)",
                    severity: .error,
                    message: msg,
                    entity: entities.isEmpty ? nil : entities.joined(separator: ", "),
                    lossCode: code.rawValue,
                    suggestedAction: "Re-run with \(suggestedFlags) to acknowledge this conversion loss."
                ))
            }
            let warnDiags = report.warnings.map { CLIDiagnostic(from: $0) }
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .unsupportedOrUnapprovedLoss,
                documentHash: documentHash,
                outputs: [],
                warnings: warnDiags,
                errors: errorDiags,
                result: nil
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .unsupportedOrUnapprovedLoss

        case .blocked(let report):
            let hasModifierOrUnsupported = report.errors.contains { diag in
                CLIErrorMapper.isModifierDiagnosticCode(diag.code)
                    || diag.code == "GLB_UNSUPPORTED_QUAT_CUBIC"
            }
            let hasCorruptOrMissing = report.errors.contains { diag in
                diag.code.contains("IMAGE") || diag.code.contains("MESH") || diag.code.contains("TRANSFORM") || diag.code.contains("MATERIAL")
            }
            let exitCode: CLIExitCode = (hasModifierOrUnsupported && !hasCorruptOrMissing)
                ? .unsupportedOrUnapprovedLoss
                : .invalidInput
            let errorDiags = report.errors.isEmpty
                ? [CLIDiagnostic(code: "export.blocked", severity: .error, message: error.localizedDescription)]
                : report.errors.map { CLIDiagnostic(from: $0) }
            let warnDiags = report.warnings.map { CLIDiagnostic(from: $0) }
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: exitCode,
                documentHash: documentHash,
                outputs: [],
                warnings: warnDiags,
                errors: errorDiags,
                result: nil
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return exitCode

        case .unsupportedFeature(let msg):
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .unsupportedOrUnapprovedLoss,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "export.unsupported_feature", severity: .error, message: msg)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .unsupportedOrUnapprovedLoss

        case .invalidInput(let msg, _):
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .invalidInput,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "export.invalid_input", severity: .error, message: msg)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .invalidInput

        case .ioFailure(let msg):
            let env = CLIEnvelope(
                command: .export,
                status: .error,
                exitCode: .ioOrPermission,
                documentHash: documentHash,
                errors: [CLIDiagnostic(code: "io.write_failed", severity: .error, message: msg)]
            )
            CLIIO.emitEnvelope(env, jsonMode: options.json)
            return .ioOrPermission
        }
    }

    // MARK: - Atomic Temp-File + Rename Writer

    static func pathExistsOrSymlink(_ path: String) -> Bool {
        var st = stat()
        return lstat(path, &st) == 0
    }

    static func atomicWriteFile(data: Data, to destinationURL: URL, overwrite: Bool) throws {
        let parentDir = destinationURL.deletingLastPathComponent()
        var dirStat = stat()
        guard stat(parentDir.path, &dirStat) == 0, (dirStat.st_mode & S_IFMT) == S_IFDIR else {
            throw CLIFailure(
                exitCode: .ioOrPermission,
                command: .export,
                errors: [
                    CLIDiagnostic(
                        code: "io.parent_missing",
                        severity: .error,
                        message: "Parent directory for '\(destinationURL.path)' does not exist or is not a directory.",
                        suggestedAction: "Create the output directory before exporting."
                    )
                ]
            )
        }

        let filename = destinationURL.lastPathComponent
        let tempName = ".\(filename).tmp.\(UUID().uuidString.lowercased())"
        let tempURL = parentDir.appendingPathComponent(tempName, isDirectory: false)
        var published = false
        defer {
            if !published {
                unlink(tempURL.path)
            }
        }

        // Create private temp file exclusively
        let fd = open(tempURL.path, O_WRONLY | O_CREAT | O_EXCL, S_IRUSR | S_IWUSR | S_IRGRP | S_IROTH)
        if fd < 0 {
            let errNo = errno
            throw mapPosixWriteError(errNo: errNo, targetPath: destinationURL.path)
        }

        var writeErr: Int32 = 0
        data.withUnsafeBytes { rawBuf in
            guard let base = rawBuf.baseAddress else { return }
            var remaining = rawBuf.count
            var offset = 0
            while remaining > 0 {
                let written = write(fd, base.advanced(by: offset), remaining)
                if written < 0 {
                    if errno == EINTR { continue }
                    writeErr = errno
                    break
                }
                offset += written
                remaining -= written
            }
        }
        if writeErr == 0 {
            if fsync(fd) != 0 {
                writeErr = errno
            }
        }
        close(fd)

        if writeErr != 0 {
            throw mapPosixWriteError(errNo: writeErr, targetPath: destinationURL.path)
        }

        if overwrite {
            if rename(tempURL.path, destinationURL.path) != 0 {
                throw mapPosixWriteError(errNo: errno, targetPath: destinationURL.path)
            }
            published = true
        } else {
            // Atomic no-overwrite publish using link() + unlink() so concurrent creation fails with EEXIST
            if link(tempURL.path, destinationURL.path) != 0 {
                let errNo = errno
                if errNo == EEXIST {
                    throw CLIFailure(
                        exitCode: .ioOrPermission,
                        command: .export,
                        errors: [
                            CLIDiagnostic(
                                code: "io.target_exists",
                                severity: .error,
                                message: "Output file '\(destinationURL.path)' already exists; refusing to overwrite.",
                                suggestedAction: "Pass '--overwrite' to replace the existing file."
                            )
                        ]
                    )
                }
                throw mapPosixWriteError(errNo: errNo, targetPath: destinationURL.path)
            }
            unlink(tempURL.path)
            published = true
        }
    }

    private static func mapPosixWriteError(errNo: Int32, targetPath: String) -> CLIFailure {
        let code: String
        let detail = String(cString: strerror(errNo))
        switch errNo {
        case EACCES, EPERM, EROFS:
            code = "io.permission_denied"
        case ENOSPC, EDQUOT:
            code = "io.disk_full"
        case EEXIST:
            code = "io.target_exists"
        default:
            code = "io.write_failed"
        }
        return CLIFailure(
            exitCode: .ioOrPermission,
            command: .export,
            errors: [
                CLIDiagnostic(
                    code: code,
                    severity: .error,
                    message: "Failed to write '\(targetPath)': \(detail).",
                    suggestedAction: "Check destination permissions and available disk space."
                )
            ]
        )
    }

    // MARK: - Export Count Summary Helper

    private static func computeExportCounts(
        snapshot: DocumentSnapshot,
        format: ExportFormat,
        selectedObjectIDs: Set<ObjectID>?,
        currentPoseFrame: Int?
    ) -> (objects: Int, meshes: Int, materials: Int, clips: Int) {
        let allIDs = EntityResolver.orderedObjects(in: snapshot)
        let scopeIDs: Set<ObjectID>
        if let selected = selectedObjectIDs {
            var expanded = Set<ObjectID>()
            for oid in selected where snapshot.objects[oid] != nil {
                expanded.insert(oid)
                expanded.formUnion(snapshot.descendantObjectIDs(of: oid))
            }
            scopeIDs = expanded
        } else {
            scopeIDs = Set(allIDs)
        }

        switch format {
        case .glb, .usdz, .usda:
            var activeIDs = Set<ObjectID>()
            var distinctMeshes = Set<MeshID>()
            var distinctMaterials = Set<MaterialID>()
            for oid in allIDs where scopeIDs.contains(oid) {
                guard let obj = snapshot.objects[oid], snapshot.effectiveRenderVisible(objectID: oid) else { continue }
                if case .light = obj.kind { continue }
                activeIDs.insert(oid)
                if case .mesh(let m) = obj.kind {
                    distinctMeshes.insert(m.meshID)
                    for slot in m.materialSlots {
                        if let matID = slot, snapshot.materials[matID] != nil {
                            distinctMaterials.insert(matID)
                        }
                    }
                }
            }
            var includedIDs = activeIDs
            for oid in activeIDs {
                var cur = snapshot.objects[oid]?.parentID
                var visited = Set<ObjectID>([oid])
                while let pid = cur, visited.insert(pid).inserted {
                    includedIDs.insert(pid)
                    cur = snapshot.objects[pid]?.parentID
                }
            }
            let clipCount: Int
            if currentPoseFrame != nil {
                clipCount = 0
            } else {
                clipCount = snapshot.clips.values.reduce(0) { acc, clip in
                    let hasTrack = clip.tracks.contains {
                        !$0.keyframes.isEmpty && $0.target.isTransformChannel && includedIDs.contains($0.target.objectID)
                    }
                    return acc + (hasTrack ? 1 : 0)
                }
            }
            return (includedIDs.count, distinctMeshes.count, distinctMaterials.count, clipCount)

        case .obj:
            var meshObjCount = 0
            var distinctMeshes = Set<MeshID>()
            for oid in allIDs where scopeIDs.contains(oid) {
                guard let obj = snapshot.objects[oid],
                      snapshot.effectiveRenderVisible(objectID: oid),
                      case .mesh(let m) = obj.kind else { continue }
                meshObjCount += 1
                distinctMeshes.insert(m.meshID)
            }
            return (meshObjCount, distinctMeshes.count, 0, 0)
        }
    }
}
