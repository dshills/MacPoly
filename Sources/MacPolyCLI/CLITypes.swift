import Foundation
import Darwin
import CryptoKit
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyExchange
import PolyMetal
import PolyJobs

// MARK: - CLI Version & Exit Codes (AUTO-01)

internal enum MacPolyCLIVersion {
    static let version = PolyCoreModule.version
    static let schemaVersion = "1.0"
    static let toolName = "macpoly"
}

/// Process exit codes mandated by `SPEC.md` (`AUTO-01`) and `Schemas/cli-result.schema.json`.
internal enum CLIExitCode: Int32, Sendable, Equatable {
    /// Success.
    case ok = 0
    /// Usage / argument syntax error (including mutually exclusive flags, unknown loss code).
    case usage = 2
    /// Invalid input (corrupt package, malformed JSON/mpmesh, ambiguous camera/clip, invalid frame range, repair-mode corrupt image).
    case invalidInput = 3
    /// Unsupported operation or unapproved loss (future schema, unknown required feature, unapproved export loss, failing modifier).
    case unsupportedOrUnapprovedLoss = 4
    /// I/O, permission, or target collision error.
    case ioOrPermission = 5
    /// Missing Metal device or GPU render failure.
    case deviceOrRenderFailure = 6
    /// Interrupted (`SIGINT` / `SIGTERM`).
    case interrupted = 130
}

// MARK: - CLI JSON Output Envelope (Schemas/cli-result.schema.json)

internal enum CLICommandName: String, Sendable, Codable {
    case validate
    case inspect
    case automate
    case script
    case exchange
    case export
    case render
    case physics
}

internal enum CLIStatus: String, Sendable, Codable {
    case ok
    case error
    case cancelled
}

internal enum CLIOutputKind: String, Sendable, Codable {
    case glb
    case pc2, mdd
    case gltf, usd, usdc, stl, ply, abc, fbx, svg, vdb, macpoly
    case obj
    case usdz
    case usda
    case png
    case exr
    case tiff
    case renderManifest
    case mp4
    case mov
}

internal struct CLIOutputRecord: Sendable, Codable, Equatable {
    let path: String
    let kind: CLIOutputKind
    let bytes: Int?
    let sha256: String?
    let frame: Int?

    init(
        path: String,
        kind: CLIOutputKind,
        bytes: Int? = nil,
        sha256: String? = nil,
        frame: Int? = nil
    ) {
        self.path = path
        self.kind = kind
        self.bytes = bytes
        self.sha256 = sha256
        self.frame = frame
    }

    private enum CodingKeys: String, CodingKey {
        case path
        case kind
        case bytes
        case sha256
        case frame
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(path, forKey: .path)
        try container.encode(kind, forKey: .kind)
        if let bytes {
            try container.encode(bytes, forKey: .bytes)
        }
        if let sha256 {
            try container.encode(sha256, forKey: .sha256)
        }
        if let frame {
            try container.encode(frame, forKey: .frame)
        }
    }
}

internal struct CLIDiagnostic: Sendable, Codable, Equatable {
    static func skinWarnings(_ notice: String?) -> [Self] {
        guard let notice else { return [] }
        return [.init(code: "RENDER_CPU_SKIN_APPROXIMATION", severity: .warning, message: notice)]
    }

    let code: String
    let severity: DiagnosticSeverity
    let message: String
    let member: String?
    let entity: String?
    let frame: Int?
    let lossCode: String?
    let suggestedAction: String?

    init(
        code: String,
        severity: DiagnosticSeverity,
        message: String,
        member: String? = nil,
        entity: String? = nil,
        frame: Int? = nil,
        lossCode: String? = nil,
        suggestedAction: String? = nil
    ) {
        self.code = String(code.prefix(128))
        self.severity = severity
        self.message = message.isEmpty ? code : message
        self.member = member
        self.entity = entity
        self.frame = frame
        self.lossCode = lossCode
        self.suggestedAction = suggestedAction
    }

    init(from item: DiagnosticItem, member: String? = nil, frame: Int? = nil, lossCode: String? = nil) {
        self.init(
            code: item.code,
            severity: item.severity,
            message: item.message,
            member: member,
            entity: item.targetEntity,
            frame: frame,
            lossCode: lossCode,
            suggestedAction: item.suggestedAction
        )
    }

    private enum CodingKeys: String, CodingKey {
        case code
        case severity
        case message
        case member
        case entity
        case frame
        case lossCode
        case suggestedAction
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(code, forKey: .code)
        try container.encode(severity, forKey: .severity)
        try container.encode(message, forKey: .message)
        if let member { try container.encode(member, forKey: .member) }
        if let entity { try container.encode(entity, forKey: .entity) }
        if let frame { try container.encode(frame, forKey: .frame) }
        if let lossCode { try container.encode(lossCode, forKey: .lossCode) }
        if let suggestedAction { try container.encode(suggestedAction, forKey: .suggestedAction) }
    }
}

// MARK: - Command-Specific Result Payloads

internal struct ValidateResultPayload: Sendable, Codable, Equatable {
    let kind: String
    let valid: Bool
    let schemaVersion: String
    let checkedMembers: Int
    let checkedObjects: Int
    let checkedMeshes: Int
    let checkedClips: Int
    let evaluationPassed: Bool
    let resourceHealthy: Bool

    init(
        valid: Bool,
        schemaVersion: String,
        checkedMembers: Int,
        checkedObjects: Int,
        checkedMeshes: Int,
        checkedClips: Int,
        evaluationPassed: Bool,
        resourceHealthy: Bool
    ) {
        self.kind = "validate"
        self.valid = valid
        self.schemaVersion = schemaVersion
        self.checkedMembers = max(0, checkedMembers)
        self.checkedObjects = max(0, checkedObjects)
        self.checkedMeshes = max(0, checkedMeshes)
        self.checkedClips = max(0, checkedClips)
        self.evaluationPassed = evaluationPassed
        self.resourceHealthy = resourceHealthy
    }
}

internal struct InspectCountsPayload: Sendable, Codable, Equatable {
    let collections: Int
    let objects: Int
    let meshes: Int
    let materials: Int
    let images: Int
    let clips: Int
    let evaluatedTriangles: Int
}

internal struct InspectBoundsPayload: Sendable, Codable, Equatable {
    let valid: Bool
    let min: [Double]
    let max: [Double]

    init(bounds: BoundingBox3d) {
        if bounds.isValid && bounds.min.isFinite && bounds.max.isFinite {
            self.valid = true
            self.min = [
                Self.cleanZero(bounds.min.x),
                Self.cleanZero(bounds.min.y),
                Self.cleanZero(bounds.min.z)
            ]
            self.max = [
                Self.cleanZero(bounds.max.x),
                Self.cleanZero(bounds.max.y),
                Self.cleanZero(bounds.max.z)
            ]
        } else {
            self.valid = false
            self.min = [0.0, 0.0, 0.0]
            self.max = [0.0, 0.0, 0.0]
        }
    }

    private static func cleanZero(_ v: Double) -> Double {
        (v == 0.0 || !v.isFinite) ? 0.0 : v
    }
}

internal struct InspectClipPayload: Sendable, Codable, Equatable {
    let id: String
    let name: String
    let fps: Int
    let startFrame: Int
    let endFrame: Int
    let terminalFrame: Int?
    let terminalKeyFrame: Int?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case fps
        case startFrame
        case endFrame
        case terminalFrame
        case terminalKeyFrame
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(fps, forKey: .fps)
        try container.encode(startFrame, forKey: .startFrame)
        try container.encode(endFrame, forKey: .endFrame)
        if let terminalFrame {
            try container.encode(terminalFrame, forKey: .terminalFrame)
        } else {
            try container.encodeNil(forKey: .terminalFrame)
        }
        if let terminalKeyFrame {
            try container.encode(terminalKeyFrame, forKey: .terminalKeyFrame)
        } else {
            try container.encodeNil(forKey: .terminalKeyFrame)
        }
    }
}

internal struct InspectCameraPayload: Sendable, Codable, Equatable {
    let id: String
    let name: String
    let projection: String
    let active: Bool
    let focalLengthMM: Double?
    let orthographicWidth: Double?

    private enum CodingKeys: String, CodingKey {
        case id
        case name
        case projection
        case active
        case focalLengthMM
        case orthographicWidth
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(id, forKey: .id)
        try container.encode(name, forKey: .name)
        try container.encode(projection, forKey: .projection)
        try container.encode(active, forKey: .active)
        if let focalLengthMM, focalLengthMM.isFinite {
            try container.encode(focalLengthMM, forKey: .focalLengthMM)
        }
        if let orthographicWidth, orthographicWidth.isFinite {
            try container.encode(orthographicWidth, forKey: .orthographicWidth)
        }
    }
}

internal struct InspectResourceHealthPayload: Sendable, Codable, Equatable {
    let healthy: Bool
    let missingImages: [String]
    let corruptMembers: [String]
}

internal struct InspectPosePayload: Sendable, Codable, Equatable {
    struct Object: Sendable, Codable, Equatable {
        let id: String
        let name: String
        let worldPosition: [Double]
        let worldMatrixColumnMajor: [Double]
        let bounds: InspectBoundsPayload
    }
    let frame: Int
    let tick: Int64
    let clipID: String?
    let objects: [Object]
}

internal struct InspectResultPayload: Sendable, Codable, Equatable {
    var pose: InspectPosePayload?
    let kind: String
    let format: String
    let major: Int
    let minor: Int
    let documentUUID: String
    let generation: UInt64
    let counts: InspectCountsPayload
    let bounds: InspectBoundsPayload
    let clips: [InspectClipPayload]
    let cameras: [InspectCameraPayload]
    let resourceHealth: InspectResourceHealthPayload
    let semanticHash: String

    init(
        format: String,
        major: Int,
        minor: Int,
        documentUUID: String,
        generation: UInt64,
        counts: InspectCountsPayload,
        bounds: InspectBoundsPayload,
        clips: [InspectClipPayload],
        cameras: [InspectCameraPayload],
        resourceHealth: InspectResourceHealthPayload,
        semanticHash: String
    ) {
        self.kind = "inspect"
        self.format = format
        self.major = major
        self.minor = minor
        self.documentUUID = documentUUID
        self.generation = max(1, generation)
        self.counts = counts
        self.bounds = bounds
        self.clips = clips
        self.cameras = cameras
        self.resourceHealth = resourceHealth
        self.semanticHash = semanticHash
    }
}

internal struct ExportResultPayload: Sendable, Codable, Equatable {
    let kind: String
    let format: String
    let outputPath: String
    let exportedObjects: Int
    let exportedMeshes: Int
    let exportedMaterials: Int
    let exportedClips: Int
    let approvedLosses: [String]
    let informationalConversions: [String]
    let motionPathChanges: [GLBMotionPathChange]?

    init(
        format: String,
        outputPath: String,
        exportedObjects: Int,
        exportedMeshes: Int,
        exportedMaterials: Int,
        exportedClips: Int,
        approvedLosses: [String],
        informationalConversions: [String],
        motionPathChanges: [GLBMotionPathChange]? = nil
    ) {
        self.kind = "export"
        self.format = format
        self.outputPath = outputPath
        self.exportedObjects = max(0, exportedObjects)
        self.exportedMeshes = max(0, exportedMeshes)
        self.exportedMaterials = max(0, exportedMaterials)
        self.exportedClips = max(0, exportedClips)
        self.approvedLosses = approvedLosses.sorted()
        self.informationalConversions = informationalConversions
        self.motionPathChanges = motionPathChanges
    }
}

internal struct RenderResultPayload: Sendable, Codable, Equatable {
    let kind: String
    let mode: String
    let engine: String?
    let cameraID: String?
    let cameraName: String?
    let clipID: String?
    let clipName: String?
    let width: Int
    let height: Int
    let samples: Int
    let samplesRendered: Int?
    let usedHardwareRayTracing: Bool?
    let aovPaths: [String: String]?
    let transparentBackground: Bool
    let framesRendered: Int
    let framesReused: Int
    let framesFailed: Int
    let manifestPath: String?
    let elapsedSeconds: Double
    /// Known before a large picture starts.
    var estimatedSeconds: Double?
    var estimatedMemoryBytes: Int?

    init(
        mode: String,
        engine: String? = nil,
        cameraID: String?,
        cameraName: String?,
        clipID: String?,
        clipName: String?,
        width: Int,
        height: Int,
        samples: Int,
        samplesRendered: Int? = nil,
        usedHardwareRayTracing: Bool? = nil,
        aovPaths: [String: String]? = nil,
        transparentBackground: Bool,
        framesRendered: Int,
        framesReused: Int,
        framesFailed: Int,
        manifestPath: String?,
        elapsedSeconds: Double
    ) {
        self.kind = "render"
        self.mode = mode
        self.engine = engine
        self.cameraID = cameraID
        self.cameraName = cameraName
        self.clipID = clipID
        self.clipName = clipName
        self.width = width
        self.height = height
        self.samples = samples
        self.samplesRendered = samplesRendered
        self.usedHardwareRayTracing = usedHardwareRayTracing
        self.aovPaths = aovPaths
        self.transparentBackground = transparentBackground
        self.framesRendered = max(0, framesRendered)
        self.framesReused = max(0, framesReused)
        self.framesFailed = max(0, framesFailed)
        self.manifestPath = manifestPath
        self.elapsedSeconds = elapsedSeconds.isFinite ? max(0.0, elapsedSeconds) : 0.0
    }

    private enum CodingKeys: String, CodingKey {
        case kind
        case mode
        case engine
        case cameraID
        case cameraName
        case clipID
        case clipName
        case width
        case height
        case samples
        case samplesRendered
        case usedHardwareRayTracing
        case aovPaths
        case transparentBackground
        case framesRendered
        case framesReused
        case framesFailed
        case manifestPath
        case elapsedSeconds, estimatedSeconds, estimatedMemoryBytes
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(kind, forKey: .kind)
        try container.encode(mode, forKey: .mode)
        if let engine { try container.encode(engine, forKey: .engine) }
        if let cameraID { try container.encode(cameraID, forKey: .cameraID) } else { try container.encodeNil(forKey: .cameraID) }
        if let cameraName { try container.encode(cameraName, forKey: .cameraName) } else { try container.encodeNil(forKey: .cameraName) }
        if let clipID { try container.encode(clipID, forKey: .clipID) } else { try container.encodeNil(forKey: .clipID) }
        if let clipName { try container.encode(clipName, forKey: .clipName) } else { try container.encodeNil(forKey: .clipName) }
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(samples, forKey: .samples)
        if let samplesRendered { try container.encode(samplesRendered, forKey: .samplesRendered) }
        if let usedHardwareRayTracing { try container.encode(usedHardwareRayTracing, forKey: .usedHardwareRayTracing) }
        if let aovPaths { try container.encode(aovPaths, forKey: .aovPaths) }
        try container.encode(transparentBackground, forKey: .transparentBackground)
        try container.encode(framesRendered, forKey: .framesRendered)
        try container.encode(framesReused, forKey: .framesReused)
        try container.encode(framesFailed, forKey: .framesFailed)
        if let manifestPath { try container.encode(manifestPath, forKey: .manifestPath) } else { try container.encodeNil(forKey: .manifestPath) }
        try container.encode(elapsedSeconds, forKey: .elapsedSeconds)
        try container.encodeIfPresent(estimatedSeconds, forKey: .estimatedSeconds)
        try container.encodeIfPresent(estimatedMemoryBytes, forKey: .estimatedMemoryBytes)
    }
}

internal enum CLIResultPayload: Sendable, Equatable {
    case validate(ValidateResultPayload)
    case inspect(InspectResultPayload)
    case automate(AutomationCommandResult)
    case script(ScriptCommandResult)
    case exchange(ExchangeCommandResult)
    case export(ExportResultPayload)
    case render(RenderResultPayload)
    case delivery(DeliveryResult)
    case tiles(TileResult)
    case physics(PhysicsProjectJob.Report)
}

internal struct CLIEnvelope: Sendable, Encodable {
    let schemaVersion: String
    let command: CLICommandName?
    let status: CLIStatus
    let exitCode: CLIExitCode
    let documentHash: String?
    let outputs: [CLIOutputRecord]
    let warnings: [CLIDiagnostic]
    let errors: [CLIDiagnostic]
    let result: CLIResultPayload?

    init(
        command: CLICommandName? = nil,
        status: CLIStatus,
        exitCode: CLIExitCode,
        documentHash: String? = nil,
        outputs: [CLIOutputRecord] = [],
        warnings: [CLIDiagnostic] = [],
        errors: [CLIDiagnostic] = [],
        result: CLIResultPayload? = nil
    ) {
        self.schemaVersion = MacPolyCLIVersion.schemaVersion
        self.command = command
        self.status = status
        self.exitCode = exitCode
        self.documentHash = documentHash
        self.outputs = outputs
        self.warnings = warnings
        self.errors = errors
        self.result = result
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case command
        case status
        case exitCode
        case documentHash
        case outputs
        case warnings
        case errors
        case result
    }

    func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        if let command {
            try container.encode(command, forKey: .command)
        }
        try container.encode(status, forKey: .status)
        try container.encode(Int(exitCode.rawValue), forKey: .exitCode)
        if let documentHash {
            try container.encode(documentHash, forKey: .documentHash)
        } else {
            try container.encodeNil(forKey: .documentHash)
        }
        try container.encode(outputs, forKey: .outputs)
        try container.encode(warnings, forKey: .warnings)
        try container.encode(errors, forKey: .errors)
        switch result {
        case .validate(let v):
            try container.encode(v, forKey: .result)
        case .inspect(let v):
            try container.encode(v, forKey: .result)
        case .automate(let v):
            try container.encode(v, forKey: .result)
        case .script(let v):
            try container.encode(v, forKey: .result)
        case .exchange(let v):
            try container.encode(v, forKey: .result)
        case .export(let v):
            try container.encode(v, forKey: .result)
        case .delivery(let v):
            try container.encode(v, forKey: .result)
        case .tiles(let v):
            try container.encode(v, forKey: .result)
        case .render(let v):
            try container.encode(v, forKey: .result)
        case .physics(let v):
            try container.encode(v, forKey: .result)
        case nil:
            try container.encodeNil(forKey: .result)
        }
    }
}

// MARK: - Output Formatting & Stdio Helpers

internal enum CLIIO {
    static func writeStdout(_ text: String) {
        if let data = text.data(using: .utf8) {
            FileHandle.standardOutput.write(data)
        }
        fflush(stdout)
    }

    static func writeStderr(_ text: String) {
        if let data = text.data(using: .utf8) {
            FileHandle.standardError.write(data)
        }
        fflush(stderr)
    }

    static func encodeJSON<T: Encodable>(_ value: T) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        encoder.nonConformingFloatEncodingStrategy = .throw
        if let data = try? encoder.encode(value),
           let string = String(data: data, encoding: .utf8) {
            return string + "\n"
        }
        return "{\"schemaVersion\":\"1.0\",\"status\":\"error\",\"exitCode\":3,\"documentHash\":null,\"outputs\":[],\"warnings\":[],\"errors\":[{\"code\":\"cli.json_encode_error\",\"severity\":\"error\",\"message\":\"Failed to serialize CLI JSON envelope.\"}],\"result\":null}\n"
    }

    static func emitEnvelope(_ envelope: CLIEnvelope, jsonMode: Bool, humanSummary: (() -> String)? = nil) {
        if jsonMode {
            writeStdout(encodeJSON(envelope))
            return
        }

        if let summary = humanSummary, envelope.status == .ok {
            let text = summary()
            if !text.isEmpty {
                writeStdout(text.hasSuffix("\n") ? text : text + "\n")
            }
        }

        if !envelope.warnings.isEmpty {
            for w in envelope.warnings {
                var line = "warning [\(w.code)]: \(w.message)"
                if let entity = w.entity { line += " (entity: \(entity))" }
                if let action = w.suggestedAction { line += " — \(action)" }
                writeStderr(line + "\n")
            }
        }

        if !envelope.errors.isEmpty {
            for e in envelope.errors {
                var line = "error [\(e.code)]: \(e.message)"
                if let member = e.member { line += " (member: \(member))" }
                if let entity = e.entity { line += " (entity: \(entity))" }
                if let frame = e.frame { line += " (frame: \(frame))" }
                if let action = e.suggestedAction { line += " — \(action)" }
                writeStderr(line + "\n")
            }
        } else if envelope.status == .cancelled {
            writeStderr("Cancelled.\n")
        }
    }

    static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.hexText
    }
}

// MARK: - Error Classification Helpers (AUTO-01)

internal struct CLIFailure: Error, Sendable {
    let exitCode: CLIExitCode
    let command: CLICommandName?
    let documentHash: String?
    let warnings: [CLIDiagnostic]
    let errors: [CLIDiagnostic]
    let result: CLIResultPayload?

    init(
        exitCode: CLIExitCode,
        command: CLICommandName? = nil,
        documentHash: String? = nil,
        warnings: [CLIDiagnostic] = [],
        errors: [CLIDiagnostic],
        result: CLIResultPayload? = nil
    ) {
        self.exitCode = exitCode
        self.command = command
        self.documentHash = documentHash
        self.warnings = warnings
        self.errors = errors
        self.result = result
    }

    var envelope: CLIEnvelope {
        CLIEnvelope(
            command: command,
            status: exitCode == .interrupted ? .cancelled : .error,
            exitCode: exitCode,
            documentHash: documentHash,
            outputs: [],
            warnings: warnings,
            errors: errors,
            result: result
        )
    }
}

internal enum CLIErrorMapper {
    static func mapStorageError(_ error: StorageError, userPackagePath: String) -> (exitCode: CLIExitCode, diagnostic: CLIDiagnostic) {
        switch error {
        case .fileNotFound:
            return (
                .ioOrPermission,
                CLIDiagnostic(
                    code: "io.file_not_found",
                    severity: .error,
                    message: "Package not found at '\(userPackagePath)'.",
                    suggestedAction: "Verify the path to the .macpoly package and try again."
                )
            )
        case .permissionDenied:
            return (
                .ioOrPermission,
                CLIDiagnostic(
                    code: "io.permission_denied",
                    severity: .error,
                    message: "Permission denied accessing '\(userPackagePath)'.",
                    suggestedAction: "Check filesystem permissions for the package and try again."
                )
            )
        case .diskFull(let required, let available):
            return (
                .ioOrPermission,
                CLIDiagnostic(
                    code: "io.disk_full",
                    severity: .error,
                    message: "Insufficient disk space (required \(required) bytes, available \(available) bytes).",
                    suggestedAction: "Free disk space on the target volume and retry."
                )
            )
        case .ioError(let op, _, let underlying):
            return (
                .ioOrPermission,
                CLIDiagnostic(
                    code: "io.error",
                    severity: .error,
                    message: "I/O error during \(op): \(underlying).",
                    suggestedAction: "Check disk availability and permissions."
                )
            )
        case .unsupportedFormat(let found, let expected):
            return (
                .unsupportedOrUnapprovedLoss,
                CLIDiagnostic(
                    code: "doc.unsupported_format",
                    severity: .error,
                    message: "Unsupported package format '\(found)' (expected '\(expected)').",
                    member: "manifest.json",
                    suggestedAction: "Provide a valid MacPoly scene package."
                )
            )
        case .unsupportedMajorVersion(let found, let maxSupported):
            return (
                .unsupportedOrUnapprovedLoss,
                CLIDiagnostic(
                    code: "doc.unsupported_major_version",
                    severity: .error,
                    message: "Unsupported package major version \(found) (maximum supported is \(maxSupported)).",
                    member: "manifest.json",
                    suggestedAction: "Upgrade MacPoly to a version that supports schema major \(found)."
                )
            )
        case .unsupportedMinimumReaderVersion(let required, let current):
            return (
                .unsupportedOrUnapprovedLoss,
                CLIDiagnostic(
                    code: "doc.unsupported_minimum_reader",
                    severity: .error,
                    message: "Package requires MacPoly reader version \(required) (current version is \(current)).",
                    member: "manifest.json",
                    suggestedAction: "Upgrade MacPoly to version \(required) or newer."
                )
            )
        case .unsupportedRequiredFeatures(let features):
            return (
                .unsupportedOrUnapprovedLoss,
                CLIDiagnostic(
                    code: "doc.unsupported_required_features",
                    severity: .error,
                    message: error.localizedDescription,
                    member: "manifest.json",
                    suggestedAction: "Open it with a newer MacPoly. This version does not know: \(features.joined(separator: ", "))."
                )
            )
        case .readOnlyDocument(let reason):
            return (
                .unsupportedOrUnapprovedLoss,
                CLIDiagnostic(
                    code: "doc.read_only",
                    severity: .error,
                    message: reason,
                    suggestedAction: "Save a compatible copy before modifying."
                )
            )
        case .symlinkRejected(let path):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.symlink_rejected",
                    severity: .error,
                    message: "Symbolic links are prohibited inside MacPoly packages.",
                    member: sanitizeMemberPath(path),
                    suggestedAction: "Replace symbolic links with regular files inside the package."
                )
            )
        case .invalidPath(let path, let reason):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.invalid_path",
                    severity: .error,
                    message: "Invalid package member path: \(reason)",
                    member: sanitizeMemberPath(path),
                    suggestedAction: "Repair manifest inventory paths so all entries are safe relative paths."
                )
            )
        case .caseFoldedPathCollision(let first, let second):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.path_collision",
                    severity: .error,
                    message: "Case-folded path collision between '\(first)' and '\(second)'.",
                    member: first,
                    suggestedAction: "Remove duplicate colliding filenames from the package."
                )
            )
        case .invalidUTF8(let member):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.invalid_utf8",
                    severity: .error,
                    message: "Invalid UTF-8 encoding in '\(member)'.",
                    member: member,
                    suggestedAction: "Restore a valid UTF-8 copy of '\(member)'."
                )
            )
        case .duplicateJSONKey(let member, let key, let path):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.duplicate_json_key",
                    severity: .error,
                    message: "Duplicate JSON key '\(key)' at \(path).",
                    member: member,
                    suggestedAction: "Remove duplicate keys from '\(member)'."
                )
            )
        case .malformedJSON(let member, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.malformed_json",
                    severity: .error,
                    message: "Malformed JSON in '\(member)': \(detail)",
                    member: member,
                    suggestedAction: "Restore the package from a verified backup or recovery checkpoint."
                )
            )
        case .limitExceeded(let kind, let measured, let limit, let member):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.limit_exceeded",
                    severity: .error,
                    message: "Limit exceeded for \(kind): measured \(measured), limit \(limit).",
                    member: member,
                    suggestedAction: "Reduce asset complexity or size below the documented package limit."
                )
            )
        case .inventoryMismatch(let member, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.inventory_mismatch",
                    severity: .error,
                    message: "Inventory verification failed for '\(member)': \(detail)",
                    member: member,
                    suggestedAction: "Restore the package from a verified copy; do not edit members manually."
                )
            )
        case .missingRequiredMember(let member):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.missing_member",
                    severity: .error,
                    message: "Missing required package member '\(member)'.",
                    member: member,
                    suggestedAction: "Restore the missing member from a verified backup."
                )
            )
        case .structuralCorruption(let member, let detail, _):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.structural_corruption",
                    severity: .error,
                    message: "Structural corruption in '\(member)': \(detail)",
                    member: member,
                    suggestedAction: "Open a verified backup or recovery checkpoint."
                )
            )
        case .corruptMesh(let meshID, let member, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.corrupt_mesh",
                    severity: .error,
                    message: "Corrupt binary mesh in '\(member)': \(detail)",
                    member: member,
                    entity: meshID.uuidString,
                    suggestedAction: "Restore the mesh member from a verified backup."
                )
            )
        case .invalidImageHeader(let member, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.corrupt_image",
                    severity: .error,
                    message: "Corrupt image header in '\(member)': \(detail)",
                    member: member,
                    suggestedAction: "Relink or replace the corrupt image resource in MacPoly."
                )
            )
        case .repairRequired(_, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.repair_required",
                    severity: .error,
                    message: detail,
                    suggestedAction: "Open the project in MacPoly and relink or replace missing/corrupt images."
                )
            )
        case .schemaValidationFailed(let member, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.schema_validation_failed",
                    severity: .error,
                    message: "Schema validation failed for '\(member)': \(detail)",
                    member: member,
                    suggestedAction: "Fix invalid fields in '\(member)' or restore from a valid save."
                )
            )
        case .absolutePathProhibited(let member, let key, _):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.absolute_path_prohibited",
                    severity: .error,
                    message: "Absolute filesystem path prohibited in '\(member)' field '\(key)'.",
                    member: member,
                    suggestedAction: "Remove absolute path values so the package remains relocatable."
                )
            )
        case .nonFiniteNumber(let member, let path):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.non_finite_number",
                    severity: .error,
                    message: "Non-finite number (NaN or Infinity) prohibited in '\(member)' at \(path).",
                    member: member,
                    suggestedAction: "Replace non-finite numeric values with finite numbers."
                )
            )
        case .migrationFailed(let fromVersion, let detail):
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.migration_failed",
                    severity: .error,
                    message: "Migration from version \(fromVersion) failed: \(detail)",
                    suggestedAction: "Verify the source package integrity."
                )
            )
        case .externalConflict, .recoveryFailed:
            return (
                .invalidInput,
                CLIDiagnostic(
                    code: "doc.storage_error",
                    severity: .error,
                    message: error.localizedDescription,
                    suggestedAction: "Retry after ensuring no conflicting writes are active."
                )
            )
        }
    }

    static func isModifierDiagnosticCode(_ code: String) -> Bool {
        code.hasPrefix("MOD_")
            || code == "GLB_INVALID_MODIFIER_STACK"
            || code == "OBJ_INVALID_MODIFIER_STACK"
    }

    static func sanitizeMemberPath(_ path: String) -> String {
        if path.hasPrefix("/") {
            return URL(fileURLWithPath: path).lastPathComponent
        }
        return path
    }
}
