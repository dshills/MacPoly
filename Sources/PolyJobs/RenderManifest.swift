import Foundation
import CryptoKit
import Darwin
import PolyCore
import PolyStorage

// MARK: - Render Sequence Manifest Frame Entry

/// Per-frame verification entry recorded in `manifest.render.json` (`REND-03`).
public struct RenderManifestFrame: Sendable, Codable, Equatable {
    public var frame: Int
    public var filename: String
    public var bytes: Int64
    public var sha256: String
    public var width: Int
    public var height: Int
    public var status: String
    public var renderDurationSeconds: Double?
    public var error: String?

    public init(
        frame: Int,
        filename: String,
        bytes: Int64,
        sha256: String,
        width: Int = 1920,
        height: Int = 1080,
        status: String = "verified",
        renderDurationSeconds: Double? = nil,
        error: String? = nil
    ) {
        self.frame = frame
        self.filename = filename
        self.bytes = bytes
        self.sha256 = sha256
        self.width = width
        self.height = height
        self.status = status
        self.renderDurationSeconds = renderDurationSeconds
        self.error = error
    }

    private enum CodingKeys: String, CodingKey {
        case frame
        case filename
        case bytes
        case sha256
        case width
        case height
        case status
        case renderDurationSeconds
        case error
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.frame = try container.decode(Int.self, forKey: .frame)
        self.filename = try container.decode(String.self, forKey: .filename)
        self.bytes = try container.decode(Int64.self, forKey: .bytes)
        self.sha256 = try container.decodeIfPresent(String.self, forKey: .sha256) ?? ""
        self.width = try container.decodeIfPresent(Int.self, forKey: .width) ?? 1920
        self.height = try container.decodeIfPresent(Int.self, forKey: .height) ?? 1080
        self.status = try container.decode(String.self, forKey: .status)
        self.renderDurationSeconds = try container.decodeIfPresent(Double.self, forKey: .renderDurationSeconds)
        self.error = try container.decodeIfPresent(String.self, forKey: .error)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(frame, forKey: .frame)
        try container.encode(filename, forKey: .filename)
        try container.encode(bytes, forKey: .bytes)
        if status == "failed" && sha256.isEmpty {
            try container.encodeNil(forKey: .sha256)
        } else {
            try container.encode(sha256, forKey: .sha256)
        }
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(status, forKey: .status)
        if let duration = renderDurationSeconds {
            try container.encode(duration, forKey: .renderDurationSeconds)
        }
        if let error {
            try container.encode(error, forKey: .error)
        }
    }
}

// MARK: - Render Sequence Manifest (Schemas/render-manifest.schema.json)

/// Sequence manifest written alongside rendered PNG frames (`manifest.render.json`, `REND-03`).
public struct RenderSequenceManifest: Sendable, Codable, Equatable {
    public static let currentSchemaVersion = "1.0"
    public static let defaultFilename = "manifest.render.json"

    public var schemaVersion: String
    public var contentHash: String
    public var rendererBuild: String
    public var documentUUID: DocumentID
    public var generation: UInt64?
    public var documentName: String
    public var cameraID: ObjectID?
    public var cameraName: String?
    public var clipID: ClipID?
    public var clipName: String?
    public var width: Int
    public var height: Int
    public var samplesPerPixel: Int
    public var transparentBackground: Bool
    public var startFrame: Int
    public var endFrame: Int
    public var status: String
    public var createdAt: String
    public var updatedAt: String
    public var frames: [RenderManifestFrame]

    public init(
        schemaVersion: String = RenderSequenceManifest.currentSchemaVersion,
        contentHash: String,
        rendererBuild: String,
        documentUUID: DocumentID = DocumentID(),
        generation: UInt64? = nil,
        documentName: String,
        cameraID: ObjectID? = nil,
        cameraName: String? = nil,
        clipID: ClipID? = nil,
        clipName: String? = nil,
        width: Int,
        height: Int,
        samplesPerPixel: Int,
        transparentBackground: Bool,
        startFrame: Int,
        endFrame: Int,
        status: String = "in_progress",
        createdAt: String = RenderSequenceManifest.utcRFC3339Now(),
        updatedAt: String = RenderSequenceManifest.utcRFC3339Now(),
        frames: [RenderManifestFrame] = []
    ) {
        self.schemaVersion = schemaVersion
        self.contentHash = contentHash
        self.rendererBuild = rendererBuild
        self.documentUUID = documentUUID
        self.generation = generation
        self.documentName = documentName
        self.cameraID = cameraID
        self.cameraName = cameraName
        self.clipID = clipID
        self.clipName = clipName
        self.width = width
        self.height = height
        self.samplesPerPixel = samplesPerPixel
        self.transparentBackground = transparentBackground
        self.startFrame = startFrame
        self.endFrame = endFrame
        self.status = status
        self.createdAt = createdAt
        self.updatedAt = updatedAt
        self.frames = frames.sorted { $0.frame < $1.frame }
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion
        case contentHash
        case rendererBuild
        case documentUUID
        case generation
        case documentName
        case cameraID
        case cameraName
        case clipID
        case clipName
        case width
        case height
        case samplesPerPixel = "samples"
        case transparentBackground
        case startFrame
        case endFrame
        case status
        case createdAt
        case updatedAt
        case frames
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try container.decode(String.self, forKey: .schemaVersion)
        self.contentHash = try container.decode(String.self, forKey: .contentHash)
        self.rendererBuild = try container.decode(String.self, forKey: .rendererBuild)
        self.documentUUID = try container.decode(DocumentID.self, forKey: .documentUUID)
        self.generation = try container.decodeIfPresent(UInt64.self, forKey: .generation)
        self.documentName = try container.decodeIfPresent(String.self, forKey: .documentName) ?? "Untitled"
        self.cameraID = try container.decodeIfPresent(ObjectID.self, forKey: .cameraID)
        self.cameraName = try container.decodeIfPresent(String.self, forKey: .cameraName)
        self.clipID = try container.decodeIfPresent(ClipID.self, forKey: .clipID)
        self.clipName = try container.decodeIfPresent(String.self, forKey: .clipName)
        self.width = try container.decode(Int.self, forKey: .width)
        self.height = try container.decode(Int.self, forKey: .height)
        self.samplesPerPixel = try container.decode(Int.self, forKey: .samplesPerPixel)
        self.transparentBackground = try container.decode(Bool.self, forKey: .transparentBackground)
        self.startFrame = try container.decode(Int.self, forKey: .startFrame)
        self.endFrame = try container.decode(Int.self, forKey: .endFrame)
        self.status = try container.decode(String.self, forKey: .status)
        self.createdAt = try container.decode(String.self, forKey: .createdAt)
        self.updatedAt = try container.decode(String.self, forKey: .updatedAt)
        self.frames = try container.decode([RenderManifestFrame].self, forKey: .frames)
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(schemaVersion, forKey: .schemaVersion)
        try container.encode(contentHash, forKey: .contentHash)
        try container.encode(rendererBuild, forKey: .rendererBuild)
        try container.encode(documentUUID, forKey: .documentUUID)
        if let generation {
            try container.encode(generation, forKey: .generation)
        }
        try container.encode(documentName, forKey: .documentName)
        if let cameraID {
            try container.encode(cameraID, forKey: .cameraID)
        } else {
            try container.encodeNil(forKey: .cameraID)
        }
        if let cameraName {
            try container.encode(cameraName, forKey: .cameraName)
        } else {
            try container.encodeNil(forKey: .cameraName)
        }
        if let clipID {
            try container.encode(clipID, forKey: .clipID)
        } else {
            try container.encodeNil(forKey: .clipID)
        }
        if let clipName {
            try container.encode(clipName, forKey: .clipName)
        } else {
            try container.encodeNil(forKey: .clipName)
        }
        try container.encode(width, forKey: .width)
        try container.encode(height, forKey: .height)
        try container.encode(samplesPerPixel, forKey: .samplesPerPixel)
        try container.encode(transparentBackground, forKey: .transparentBackground)
        try container.encode(startFrame, forKey: .startFrame)
        try container.encode(endFrame, forKey: .endFrame)
        try container.encode(status, forKey: .status)
        try container.encode(createdAt, forKey: .createdAt)
        try container.encode(updatedAt, forKey: .updatedAt)
        try container.encode(frames.sorted { $0.frame < $1.frame }, forKey: .frames)
    }

    // MARK: - Canonical Content Hash & SHA-256

    /// Computes canonical SHA-256 hex digest of raw bytes.
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.hexText
    }

    /// Computes canonical SHA-256 content hash over frozen `snapshot.semanticHash()`,
    /// camera ID, clip ID, render settings, and frame range (`REND-03`).
    public static func computeContentHash(
        snapshot: DocumentSnapshot,
        cameraID: ObjectID?,
        clipID: ClipID?,
        settings: RenderSettings,
        startFrame: Int,
        endFrame: Int
    ) -> String {
        var hasher = SHA256()

        func feedString(_ s: String) {
            var count = UInt64(s.utf8.count).littleEndian
            withUnsafeBytes(of: &count) { hasher.update(bufferPointer: $0) }
            hasher.update(data: Data(s.utf8))
        }

        func feedInt64(_ v: Int64) {
            var le = v.littleEndian
            withUnsafeBytes(of: &le) { hasher.update(bufferPointer: $0) }
        }

        func feedBool(_ b: Bool) {
            let byte: UInt8 = b ? 1 : 0
            hasher.update(data: Data([byte]))
        }

        feedString("macpoly.render.content.v1")
        feedString(snapshot.semanticHash())
        feedString(cameraID?.uuidString ?? "null")
        feedString(clipID?.uuidString ?? "null")
        feedInt64(Int64(settings.width))
        feedInt64(Int64(settings.height))
        feedInt64(Int64(settings.samplesPerPixel))
        feedBool(settings.transparentBackground)
        feedInt64(Int64(startFrame))
        feedInt64(Int64(endFrame))

        // The document hash leaves these out. Frames made before one of them changed must not be mixed with new ones.
        func feedDouble(_ value: Double) {
            feedInt64(Int64(bitPattern: (value == 0 ? 0 : value).bitPattern))
        }
        let environment = snapshot.environment, look = environment.postProcess, plain = PostProcessSettings()
        if look.toneMapper != plain.toneMapper || look.colorLook != plain.colorLook || look.anamorphicGlare != plain.anamorphicGlare
            || look.chromaticAberration != plain.chromaticAberration || look.filmGrain != plain.filmGrain {
            feedString("look")
            feedString(look.toneMapper.rawValue)
            feedString(look.colorLook.rawValue)
            feedDouble(look.anamorphicGlare)
            feedDouble(look.chromaticAberration)
            feedDouble(look.filmGrain)
        }
        // Realistic frames had no glow before. An interrupted movie must not go on with a different look.
        if look.bloomEnabled, look.bloomIntensity > 0 {
            feedString("glow.v1")
            feedBool(settings.realistic?.sceneGlow ?? true)
            feedDouble(look.bloomThreshold)
            feedDouble(look.bloomIntensity)
            feedDouble(look.bloomSpread)
        }
        if environment.hdriImageID != nil || environment.hdriVisibleInBackground {
            feedString("sky")
            feedString(environment.hdriImageID?.uuidString ?? "null")
            feedDouble(environment.hdriRotationDegrees)
            feedDouble(environment.hdriBackgroundBlur)
            feedBool(environment.hdriVisibleInBackground)
        }

        if let revision = CompositedFrameBackend.maskRevision(snapshot.compositeGraph, width: settings.width, height: settings.height) {
            feedString("mask-" + revision)
        }

        let digest = hasher.finalize()
        return digest.hexText
    }

    /// Formats a UTC RFC 3339 timestamp (`YYYY-MM-DDTHH:MM:SSZ`) in a thread-safe manner.
    public static func utcRFC3339Now(_ date: Date = Date()) -> String {
        var secs = time_t(date.timeIntervalSince1970)
        var tmVal = tm()
        gmtime_r(&secs, &tmVal)
        return String(
            format: "%04d-%02d-%02dT%02d:%02d:%02dZ",
            Int(tmVal.tm_year) + 1900,
            Int(tmVal.tm_mon) + 1,
            Int(tmVal.tm_mday),
            Int(tmVal.tm_hour),
            Int(tmVal.tm_min),
            Int(tmVal.tm_sec)
        )
    }

    // MARK: - Canonical JSON Encoding & Strict Parsing

    /// Encodes the manifest as deterministic, sorted-key UTF-8 JSON conforming to `render-manifest.schema.json`.
    public func encodeCanonicalJSON() throws -> Data {
        var root: [String: CanonicalJSONValue] = [
            "schemaVersion": .string(schemaVersion),
            "contentHash": .string(contentHash),
            "rendererBuild": .string(rendererBuild),
            "documentUUID": .string(documentUUID.uuidString),
            "documentName": .string(documentName),
            "cameraID": cameraID.map { .string($0.uuidString) } ?? .null,
            "cameraName": cameraName.map { .string($0) } ?? .null,
            "clipID": clipID.map { .string($0.uuidString) } ?? .null,
            "clipName": clipName.map { .string($0) } ?? .null,
            "width": .int64(Int64(width)),
            "height": .int64(Int64(height)),
            "samples": .int64(Int64(samplesPerPixel)),
            "transparentBackground": .bool(transparentBackground),
            "startFrame": .int64(Int64(startFrame)),
            "endFrame": .int64(Int64(endFrame)),
            "status": .string(status),
            "createdAt": .string(createdAt),
            "updatedAt": .string(updatedAt)
        ]

        if let generation {
            root["generation"] = .uint64(generation)
        }

        let sortedFrames = frames.sorted { $0.frame < $1.frame }
        var frameValues: [CanonicalJSONValue] = []
        frameValues.reserveCapacity(sortedFrames.count)

        for entry in sortedFrames {
            var obj: [String: CanonicalJSONValue] = [
                "frame": .int64(Int64(entry.frame)),
                "filename": .string(entry.filename),
                "bytes": .int64(entry.bytes),
                "sha256": (entry.status == "failed" && entry.sha256.isEmpty) ? .null : .string(entry.sha256),
                "width": .int64(Int64(entry.width)),
                "height": .int64(Int64(entry.height)),
                "status": .string(entry.status)
            ]
            if let duration = entry.renderDurationSeconds, duration.isFinite, duration >= 0 {
                obj["renderDurationSeconds"] = .double(duration)
            }
            if let error = entry.error {
                obj["error"] = .string(error)
            }
            frameValues.append(.object(obj))
        }
        root["frames"] = .array(frameValues)

        do {
            return try CanonicalJSONEncoder.encode(.object(root), memberName: Self.defaultFilename)
        } catch {
            throw RenderJobError.ioError("Failed to encode \(Self.defaultFilename): \(error.localizedDescription)")
        }
    }

    /// Strictly parses and schema-validates `manifest.render.json` bytes, rejecting duplicate keys, invalid UTF-8,
    /// malformed hashes, and unsafe filenames.
    public static func parseCanonicalJSON(from data: Data) throws -> RenderSequenceManifest {
        let dict: [String: CanonicalJSONValue]
        do {
            dict = try CanonicalJSONParser.parseObject(data: data, memberName: defaultFilename)
        } catch {
            throw RenderJobError.staleResumeManifest("Malformed \(defaultFilename): \(error.localizedDescription)")
        }

        guard let schemaVersion = dict["schemaVersion"]?.stringValue,
              schemaVersion == currentSchemaVersion else {
            throw RenderJobError.staleResumeManifest("Unsupported or missing manifest schemaVersion (expected '\(currentSchemaVersion)').")
        }

        guard let contentHash = dict["contentHash"]?.stringValue,
              isValidSHA256Hex(contentHash) else {
            throw RenderJobError.staleResumeManifest("Manifest contentHash is missing or not a valid 64-character lowercase SHA-256 hex digest.")
        }

        guard let rendererBuild = dict["rendererBuild"]?.stringValue,
              !rendererBuild.isEmpty, rendererBuild.count <= 128 else {
            throw RenderJobError.staleResumeManifest("Manifest rendererBuild is missing or invalid.")
        }

        guard let docUUIDStr = dict["documentUUID"]?.stringValue,
              let documentUUID = DocumentID(uuidString: docUUIDStr) else {
            throw RenderJobError.staleResumeManifest("Manifest documentUUID is missing or invalid.")
        }

        let generation: UInt64?
        if let genVal = dict["generation"], !genVal.isNull {
            guard let g = genVal.uint64Value else {
                throw RenderJobError.staleResumeManifest("Manifest generation must be a non-negative integer.")
            }
            generation = g
        } else {
            generation = nil
        }

        let documentName = dict["documentName"]?.stringValue ?? "Untitled"

        let cameraID: ObjectID?
        guard let rawCamID = dict["cameraID"] else {
            throw RenderJobError.staleResumeManifest("Manifest cameraID field is required.")
        }
        if rawCamID.isNull {
            cameraID = nil
        } else if let str = rawCamID.stringValue, let parsed = ObjectID(uuidString: str) {
            cameraID = parsed
        } else {
            throw RenderJobError.staleResumeManifest("Manifest cameraID is not a valid UUID or null.")
        }

        let cameraName: String?
        if let rawCamName = dict["cameraName"], !rawCamName.isNull {
            guard let s = rawCamName.stringValue else {
                throw RenderJobError.staleResumeManifest("Manifest cameraName must be a string or null.")
            }
            cameraName = s
        } else {
            cameraName = nil
        }

        let clipID: ClipID?
        guard let rawClipID = dict["clipID"] else {
            throw RenderJobError.staleResumeManifest("Manifest clipID field is required.")
        }
        if rawClipID.isNull {
            clipID = nil
        } else if let str = rawClipID.stringValue, let parsed = ClipID(uuidString: str) {
            clipID = parsed
        } else {
            throw RenderJobError.staleResumeManifest("Manifest clipID is not a valid UUID or null.")
        }

        let clipName: String?
        if let rawClipName = dict["clipName"], !rawClipName.isNull {
            guard let s = rawClipName.stringValue else {
                throw RenderJobError.staleResumeManifest("Manifest clipName must be a string or null.")
            }
            clipName = s
        } else {
            clipName = nil
        }

        guard let width = dict["width"]?.intValue,
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(width),
              let height = dict["height"]?.intValue,
              (RenderSettings.minDimension...RenderSettings.maxDimension).contains(height) else {
            throw RenderJobError.staleResumeManifest("Manifest width/height are missing or outside 16...4096.")
        }

        guard let samples = (dict["samples"] ?? dict["samplesPerPixel"])?.intValue,
              samples == 1 || samples == 4 else {
            throw RenderJobError.staleResumeManifest("Manifest samples must be 1 or 4.")
        }

        guard let transparentBackground = dict["transparentBackground"]?.boolValue else {
            throw RenderJobError.staleResumeManifest("Manifest transparentBackground must be a boolean.")
        }

        guard let startFrame = dict["startFrame"]?.intValue,
              let endFrame = dict["endFrame"]?.intValue,
              startFrame >= 0, startFrame <= endFrame else {
            throw RenderJobError.staleResumeManifest("Manifest startFrame/endFrame are invalid.")
        }

        let validStatuses: Set<String> = ["in_progress", "completed", "cancelled", "failed"]
        guard let status = dict["status"]?.stringValue, validStatuses.contains(status) else {
            throw RenderJobError.staleResumeManifest("Manifest status is missing or invalid.")
        }

        guard let createdAt = dict["createdAt"]?.stringValue, !createdAt.isEmpty,
              let updatedAt = dict["updatedAt"]?.stringValue, !updatedAt.isEmpty else {
            throw RenderJobError.staleResumeManifest("Manifest createdAt/updatedAt timestamps are required.")
        }

        guard let framesArray = dict["frames"]?.arrayValue else {
            throw RenderJobError.staleResumeManifest("Manifest frames must be an array.")
        }

        var seenFrames = Set<Int>()
        var parsedFrames: [RenderManifestFrame] = []
        parsedFrames.reserveCapacity(framesArray.count)

        for (index, item) in framesArray.enumerated() {
            guard let entryDict = item.objectValue else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)] must be an object.")
            }
            guard let frame = entryDict["frame"]?.intValue else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].frame must be an integer.")
            }
            guard seenFrames.insert(frame).inserted else {
                throw RenderJobError.staleResumeManifest("Manifest contains duplicate entry for frame \(frame).")
            }
            guard let filename = entryDict["filename"]?.stringValue,
                  isValidSingleSegmentPNGFilename(filename) else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].filename is unsafe or invalid.")
            }
            guard let bytes = entryDict["bytes"]?.int64Value, bytes >= 0 else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].bytes must be a non-negative integer.")
            }
            guard let fWidth = entryDict["width"]?.intValue,
                  (RenderSettings.minDimension...RenderSettings.maxDimension).contains(fWidth),
                  let fHeight = entryDict["height"]?.intValue,
                  (RenderSettings.minDimension...RenderSettings.maxDimension).contains(fHeight) else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)] width/height out of bounds.")
            }
            guard let fStatus = entryDict["status"]?.stringValue,
                  fStatus == "verified" || fStatus == "failed" else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].status must be 'verified' or 'failed'.")
            }

            let sha256: String
            guard let rawSHA = entryDict["sha256"] else {
                throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].sha256 is required.")
            }
            if fStatus == "verified" {
                guard let digest = rawSHA.stringValue, isValidSHA256Hex(digest) else {
                    throw RenderJobError.staleResumeManifest("Manifest frames[\(index)] has status 'verified' without a valid SHA-256 digest.")
                }
                sha256 = digest
            } else {
                if rawSHA.isNull {
                    sha256 = ""
                } else if let digest = rawSHA.stringValue, isValidSHA256Hex(digest) {
                    sha256 = digest
                } else {
                    throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].sha256 must be a valid SHA-256 or null.")
                }
            }

            let duration: Double?
            if let rawDur = entryDict["renderDurationSeconds"], !rawDur.isNull {
                guard let d = rawDur.doubleValue, d >= 0 else {
                    throw RenderJobError.staleResumeManifest("Manifest frames[\(index)].renderDurationSeconds must be >= 0.")
                }
                duration = d
            } else {
                duration = nil
            }

            let errorText: String?
            if let rawErr = entryDict["error"], !rawErr.isNull {
                errorText = rawErr.stringValue
            } else {
                errorText = nil
            }

            parsedFrames.append(RenderManifestFrame(
                frame: frame,
                filename: filename,
                bytes: bytes,
                sha256: sha256,
                width: fWidth,
                height: fHeight,
                status: fStatus,
                renderDurationSeconds: duration,
                error: errorText
            ))
        }

        return RenderSequenceManifest(
            schemaVersion: schemaVersion,
            contentHash: contentHash,
            rendererBuild: rendererBuild,
            documentUUID: documentUUID,
            generation: generation,
            documentName: documentName,
            cameraID: cameraID,
            cameraName: cameraName,
            clipID: clipID,
            clipName: clipName,
            width: width,
            height: height,
            samplesPerPixel: samples,
            transparentBackground: transparentBackground,
            startFrame: startFrame,
            endFrame: endFrame,
            status: status,
            createdAt: createdAt,
            updatedAt: updatedAt,
            frames: parsedFrames
        )
    }

    // MARK: - Verification Helpers

    /// Verifies existing on-disk PNG frame files against this manifest's recorded byte counts and SHA-256 digests.
    /// Returns verified frames keyed by frame number and diagnostics for any missing or corrupt frames that require re-render.
    public func verifyExistingFrames(
        in directory: URL,
        target: RenderOutputTarget,
        fileSystem: any StorageFileSystem
    ) -> (verified: [Int: RenderManifestFrame], diagnostics: [DiagnosticItem]) {
        var verified: [Int: RenderManifestFrame] = [:]
        var diagnostics: [DiagnosticItem] = []

        for entry in frames.sorted(by: { $0.frame < $1.frame }) {
            guard entry.frame >= startFrame && entry.frame <= endFrame else { continue }
            guard entry.status == "verified" else {
                diagnostics.append(DiagnosticItem(
                    code: "RENDER_RESUME_RERENDER_FAILED",
                    severity: .info,
                    message: "Frame \(entry.frame) previously failed and will be re-rendered.",
                    targetEntity: entry.filename
                ))
                continue
            }

            let expectedFilename = target.frameFilename(for: entry.frame)
            guard entry.filename == expectedFilename,
                  entry.width == width,
                  entry.height == height else {
                diagnostics.append(DiagnosticItem(
                    code: "RENDER_RESUME_METADATA_MISMATCH",
                    severity: .warning,
                    message: "Frame \(entry.frame) manifest metadata does not match target '\(expectedFilename)' and will be re-rendered.",
                    targetEntity: expectedFilename
                ))
                continue
            }

            let frameURL = directory.appendingPathComponent(entry.filename, isDirectory: false)
            guard fileSystem.itemExists(at: frameURL) else {
                diagnostics.append(DiagnosticItem(
                    code: "RENDER_RESUME_MISSING_FRAME",
                    severity: .warning,
                    message: "Frame \(entry.frame) ('\(entry.filename)') is missing on disk and will be re-rendered.",
                    targetEntity: entry.filename
                ))
                continue
            }

            do {
                let attrs = try fileSystem.attributes(at: frameURL)
                if attrs.isSymlink || attrs.isDirectory {
                    diagnostics.append(DiagnosticItem(
                        code: "RENDER_RESUME_UNSAFE_FILE",
                        severity: .warning,
                        message: "Frame \(entry.frame) ('\(entry.filename)') is not a regular file and will be re-rendered.",
                        targetEntity: entry.filename
                    ))
                    continue
                }

                let data = try fileSystem.readData(at: frameURL)
                guard Int64(data.count) == entry.bytes else {
                    diagnostics.append(DiagnosticItem(
                        code: "RENDER_RESUME_SIZE_MISMATCH",
                        severity: .warning,
                        message: "Frame \(entry.frame) ('\(entry.filename)') byte size \(data.count) does not match manifest \(entry.bytes); scheduling re-render.",
                        targetEntity: entry.filename
                    ))
                    continue
                }

                let actualSHA = Self.sha256Hex(data)
                guard actualSHA == entry.sha256 else {
                    diagnostics.append(DiagnosticItem(
                        code: "RENDER_RESUME_DIGEST_MISMATCH",
                        severity: .warning,
                        message: "Frame \(entry.frame) ('\(entry.filename)') SHA-256 digest mismatch (corrupt bytes); scheduling re-render.",
                        targetEntity: entry.filename
                    ))
                    continue
                }

                // Also verify PNG header matches declared dimensions.
                let header = try ImageHeaderInspector.inspect(
                    data: data,
                    expectedFormat: .png,
                    memberName: entry.filename
                )
                guard header.width == width && header.height == height else {
                    diagnostics.append(DiagnosticItem(
                        code: "RENDER_RESUME_DIMENSION_MISMATCH",
                        severity: .warning,
                        message: "Frame \(entry.frame) ('\(entry.filename)') PNG dimensions \(header.width)x\(header.height) do not match \(width)x\(height); scheduling re-render.",
                        targetEntity: entry.filename
                    ))
                    continue
                }

                verified[entry.frame] = entry
            } catch {
                diagnostics.append(DiagnosticItem(
                    code: "RENDER_RESUME_VERIFY_ERROR",
                    severity: .warning,
                    message: "Frame \(entry.frame) ('\(entry.filename)') failed verification (\(error.localizedDescription)); scheduling re-render.",
                    targetEntity: entry.filename
                ))
            }
        }

        return (verified, diagnostics)
    }

    public static func isValidSHA256Hex(_ s: String) -> Bool {
        guard s.utf8.count == 64 else { return false }
        for b in s.utf8 {
            let isDigit = (b >= 0x30 && b <= 0x39)
            let isLowerHex = (b >= 0x61 && b <= 0x66)
            if !isDigit && !isLowerHex { return false }
        }
        return true
    }

    /// Validates `^[A-Za-z0-9][A-Za-z0-9._-]*\.png$` without `..`, length 5..256.
    public static func isValidSingleSegmentPNGFilename(_ filename: String) -> Bool {
        let bytes = Array(filename.utf8)
        guard bytes.count >= 5 && bytes.count <= 256 else { return false }
        guard filename.hasSuffix(".png") else { return false }
        if filename.contains("..") { return false }

        let first = bytes[0]
        let firstOK = (first >= 0x30 && first <= 0x39)
            || (first >= 0x41 && first <= 0x5A)
            || (first >= 0x61 && first <= 0x7A)
        guard firstOK else { return false }

        for b in bytes {
            let ok = (b >= 0x30 && b <= 0x39)
                || (b >= 0x41 && b <= 0x5A)
                || (b >= 0x61 && b <= 0x7A)
                || b == 0x2E // '.'
                || b == 0x5F // '_'
                || b == 0x2D // '-'
            if !ok { return false }
        }
        return true
    }
}
