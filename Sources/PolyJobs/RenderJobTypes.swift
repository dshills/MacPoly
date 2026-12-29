import Foundation
import PolyCore
import PolyMetal

// MARK: - Render Job Identifier

/// Strongly-typed UUID wrapper identifying a submitted render job.
public struct RenderJobID: Hashable, Sendable, Codable, Comparable, CustomStringConvertible {
    public let rawValue: UUID

    public init(rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public init(_ uuid: UUID) {
        self.rawValue = uuid
    }

    public init?(uuidString: String) {
        guard let uuid = UUID(uuidString: uuidString) else { return nil }
        self.rawValue = uuid
    }

    public var uuidString: String {
        rawValue.uuidString.lowercased()
    }

    public var description: String {
        uuidString
    }

    public static func < (lhs: RenderJobID, rhs: RenderJobID) -> Bool {
        lhs.uuidString < rhs.uuidString
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let str = try container.decode(String.self)
        guard let uuid = UUID(uuidString: str) else {
            throw DecodingError.dataCorruptedError(
                in: container,
                debugDescription: "Invalid RenderJobID UUID string '\(str)'."
            )
        }
        self.rawValue = uuid
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(uuidString)
    }
}

// MARK: - Output Target & Collision Policy (REND-02 / REND-03)

/// Output destination for a single PNG frame or a deterministically numbered PNG sequence.
public enum RenderOutputTarget: Sendable, Equatable {
    case singleFrame(frame: Int, outputURL: URL)
    case sequence(startFrame: Int, endFrame: Int, outputDirectory: URL, filenamePrefix: String)

    public var isSequence: Bool {
        if case .sequence = self { return true }
        return false
    }

    public var startFrame: Int {
        switch self {
        case .singleFrame(let frame, _): return frame
        case .sequence(let start, _, _, _): return start
        }
    }

    public var endFrame: Int {
        switch self {
        case .singleFrame(let frame, _): return frame
        case .sequence(_, let end, _, _): return end
        }
    }

    public var totalFrames: Int {
        guard startFrame <= endFrame else { return 0 }
        return endFrame - startFrame + 1
    }

    /// Primary destination URL shown in UI/progress (the PNG file for single frame, or sequence directory).
    public var destinationURL: URL {
        switch self {
        case .singleFrame(_, let url): return url
        case .sequence(_, _, let dir, _): return dir
        }
    }

    /// Directory containing output files.
    public var outputDirectory: URL {
        switch self {
        case .singleFrame(_, let url): return url.deletingLastPathComponent()
        case .sequence(_, _, let dir, _): return dir
        }
    }

    /// Sequence manifest URL (`manifest.render.json`), or `nil` for single-frame targets.
    public var manifestURL: URL? {
        switch self {
        case .singleFrame:
            return nil
        case .sequence(_, _, let dir, _):
            return dir.appendingPathComponent(RenderSequenceManifest.defaultFilename, isDirectory: false)
        }
    }

    /// Deterministic single-segment PNG filename for `frame` (4-digit zero-padded for sequences, e.g. `Turn-0000.png`).
    public func frameFilename(for frame: Int) -> String {
        switch self {
        case .singleFrame(_, let url):
            return url.lastPathComponent
        case .sequence(_, _, _, let prefix):
            let padded = String(format: "%04d", frame)
            if prefix.hasSuffix("-") || prefix.hasSuffix("_") {
                return "\(prefix)\(padded).png"
            }
            return "\(prefix)-\(padded).png"
        }
    }

    /// Full output file URL for `frame`.
    public func frameURL(for frame: Int) -> URL {
        switch self {
        case .singleFrame(_, let url):
            return url
        case .sequence(_, _, let dir, _):
            return dir.appendingPathComponent(frameFilename(for: frame), isDirectory: false)
        }
    }
}

/// Handling policy when target files already exist on disk (`REND-03`).
/// `.refuseExisting` is the default; `.resume` and `.overwrite` are mutually exclusive.
public enum RenderCollisionPolicy: Sendable, Equatable, Hashable {
    /// Refuse to overwrite any existing target PNG or manifest (DEFAULT per `REND-03`).
    case refuseExisting
    /// Explicitly overwrite existing outputs.
    case overwrite
    /// Resume an interrupted sequence by skipping only frames verified against `manifest.render.json`.
    case resume
}

// MARK: - Frozen Render Job Request (REND-03)

/// Immutable, self-contained render job request freezing revision, resources, clip, camera, and settings at submission.
public struct RenderJobRequest: Sendable {
    // Quick sequences and deliveries share this default, including plans with traced EXR sources.
    // v10 keeps the revised ink guide and contact shading separate from older frames.
    public static let defaultRendererBuild = "MacPoly-\(PolyCoreModule.version)+\(PolyCoreModule.build)-raster-v10"

    public let snapshot: DocumentSnapshot
    /// Only a camera that the caller chose. Nil leaves each frame to the shot camera: the clip's markers, then the active camera.
    public let cameraID: ObjectID?
    public let clipID: ClipID?
    public let settings: RenderSettings
    public let target: RenderOutputTarget
    public let collisionPolicy: RenderCollisionPolicy
    public let rendererBuild: String
    public let documentName: String
    /// Only this part of a still is rendered. The rest of the picture is transparent.
    public var region: FilmRegion?

    public init(
        snapshot: DocumentSnapshot,
        cameraID: ObjectID? = nil,
        clipID: ClipID? = nil,
        settings: RenderSettings? = nil,
        target: RenderOutputTarget,
        collisionPolicy: RenderCollisionPolicy = .refuseExisting,
        rendererBuild: String = RenderJobRequest.defaultRendererBuild,
        documentName: String? = nil
    ) {
        self.snapshot = snapshot
        let effectiveSettings = settings ?? snapshot.renderSettings
        self.settings = effectiveSettings
        let chosen = effectiveSettings.activeCameraID == snapshot.renderSettings.activeCameraID ? nil : effectiveSettings.activeCameraID
        self.cameraID = cameraID ?? chosen
        self.clipID = clipID ?? effectiveSettings.activeClipID ?? snapshot.renderSettings.activeClipID
        self.target = target
        self.collisionPolicy = collisionPolicy
        self.rendererBuild = rendererBuild
        self.documentName = documentName ?? snapshot.name
    }
}

// MARK: - Job State, Progress, and Errors

public enum RenderJobState: Sendable, Equatable {
    case queued
    case preflighting
    case running
    case cancelling
    case completed
    case cancelled
    case failed(String)

    public var isTerminal: Bool {
        switch self {
        case .completed, .cancelled, .failed:
            return true
        case .queued, .preflighting, .running, .cancelling:
            return false
        }
    }
}

public struct RenderJobProgress: Sendable, Equatable {
    public var id: RenderJobID
    public var documentName: String
    public var state: RenderJobState
    public var completedFrames: Int
    public var totalFrames: Int
    public var skippedVerifiedFrames: Int
    public var currentFrame: Int?
    public var elapsedSeconds: Double
    public var destinationURL: URL
    public var writtenFiles: [URL]
    public var manifestURL: URL?
    public var diagnostics: [DiagnosticItem]
    public var errorMessage: String?
    public var failedFrame: Int?
    /// How much of the current picture is finished, from 0 to 1. Only large pictures tell.
    public var pictureProgress = 0.0
    /// True from a reset of the graphics chip until this frame is past the lost work.
    public var isRepeatingLostWork = false

    public init(
        id: RenderJobID,
        documentName: String,
        state: RenderJobState,
        completedFrames: Int,
        totalFrames: Int,
        skippedVerifiedFrames: Int = 0,
        currentFrame: Int? = nil,
        elapsedSeconds: Double = 0.0,
        destinationURL: URL,
        writtenFiles: [URL] = [],
        manifestURL: URL? = nil,
        diagnostics: [DiagnosticItem] = [],
        errorMessage: String? = nil,
        failedFrame: Int? = nil
    ) {
        self.id = id
        self.documentName = documentName
        self.state = state
        self.completedFrames = completedFrames
        self.totalFrames = totalFrames
        self.skippedVerifiedFrames = skippedVerifiedFrames
        self.currentFrame = currentFrame
        self.elapsedSeconds = elapsedSeconds
        self.destinationURL = destinationURL
        self.writtenFiles = writtenFiles
        self.manifestURL = manifestURL
        self.diagnostics = diagnostics
        self.errorMessage = errorMessage
        self.failedFrame = failedFrame
    }

    public var fractionCompleted: Double {
        guard totalFrames > 0 else { return 0.0 }
        return min(1.0, max(0.0, (Double(completedFrames) + pictureProgress) / Double(totalFrames)))
    }
}

public enum RenderJobError: Error, Sendable, Equatable, LocalizedError {
    case missingOrCorruptAsset(String)
    case invalidCamera(String)
    case invalidClip(String)
    case invalidFrameRange(String)
    case invalidDimensions(String)
    case targetCollision(URL)
    case staleResumeManifest(String)
    case insufficientDiskSpace(requiredBytes: Int64, availableBytes: Int64)
    case directoryAccessDenied(URL)
    case blockingEvaluationError([DiagnosticItem])
    case noMetalDevice
    case gpuRenderFailure(frame: Int, message: String)
    case cancelled
    case ioError(String)

    public var errorDescription: String? {
        switch self {
        case .missingOrCorruptAsset(let detail):
            return "Missing or corrupt asset blocks rendering: \(detail)"
        case .invalidCamera(let detail):
            return "Invalid camera: \(detail)"
        case .invalidClip(let detail):
            return "Invalid animation clip: \(detail)"
        case .invalidFrameRange(let detail):
            return "Invalid frame range: \(detail)"
        case .invalidDimensions(let detail):
            return "Invalid render settings: \(detail)"
        case .targetCollision(let url):
            return "Output already exists at '\(url.path)'. Use overwrite or resume explicitly."
        case .staleResumeManifest(let detail):
            return "Cannot resume render sequence: \(detail)"
        case .insufficientDiskSpace(let required, let available):
            return "Insufficient disk space for render output: estimated \(required) bytes required, \(available) bytes available."
        case .directoryAccessDenied(let url):
            return "Access denied for output directory '\(url.path)'."
        case .blockingEvaluationError(let items):
            let summary = items.map(\.message).joined(separator: "; ")
            return "Blocking scene evaluation error(s): \(summary.isEmpty ? "Unknown evaluation error" : summary)"
        case .noMetalDevice:
            return "No usable Metal GPU device is available for rendering."
        case .gpuRenderFailure(let frame, let message):
            return GraphicsResetReport.isExplained(message) ? message : "GPU render failed at frame \(frame): \(message)"
        case .cancelled:
            return "Render job was cancelled."
        case .ioError(let detail):
            return "Render I/O error: \(detail)"
        }
    }
}
