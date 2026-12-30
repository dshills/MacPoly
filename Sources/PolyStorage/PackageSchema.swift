import Foundation
import CryptoKit
import simd
import PolyCore

// MARK: - Manifest & Inventory Types (DOC-01)

public struct InventoryEntry: Sendable, Hashable, Comparable {
    public let path: String
    public let bytes: UInt64
    public let sha256: String

    public init(path: String, bytes: UInt64, sha256: String) {
        self.path = path
        self.bytes = bytes
        self.sha256 = sha256
    }

    public static func < (lhs: InventoryEntry, rhs: InventoryEntry) -> Bool {
        lhs.path.utf8.lexicographicallyPrecedes(rhs.path.utf8)
    }
}

public struct PackageManifest: Sendable, Hashable {
    public var format: String
    public var major: Int
    public var minor: Int
    public var minimumReaderVersion: String
    public var requiredFeatures: [String]
    public var documentID: DocumentID
    public var generation: UInt64
    public var appVersion: String?
    public var savedAt: String?
    public var inventory: [InventoryEntry]

    public init(
        format: String = PolyStorageModule.packageFormatTag,
        major: Int = PolyStorageModule.currentSchemaMajor,
        minor: Int = PolyStorageModule.currentSchemaMinor,
        minimumReaderVersion: String = PolyStorageModule.currentMinimumReaderVersion,
        requiredFeatures: [String] = [],
        documentID: DocumentID,
        generation: UInt64,
        appVersion: String? = PolyStorageModule.version,
        savedAt: String? = nil,
        inventory: [InventoryEntry]
    ) {
        self.format = format
        self.major = major
        self.minor = minor
        self.minimumReaderVersion = minimumReaderVersion
        self.requiredFeatures = requiredFeatures.sorted()
        self.documentID = documentID
        self.generation = generation
        self.appVersion = appVersion
        self.savedAt = savedAt
        self.inventory = inventory.sorted()
    }
}

// MARK: - Load & Write Result Types

public struct PackageLoadResult: Sendable {
    public var snapshot: DocumentSnapshot
    public var manifest: PackageManifest
    public var fileIdentity: FileIdentity
    public var wasMigrated: Bool
    public var migratedFromVersion: String?
    public var requiresRepair: Bool
    public var diagnostics: [DiagnosticItem]

    public init(
        snapshot: DocumentSnapshot,
        manifest: PackageManifest,
        fileIdentity: FileIdentity,
        wasMigrated: Bool = false,
        migratedFromVersion: String? = nil,
        requiresRepair: Bool = false,
        diagnostics: [DiagnosticItem] = []
    ) {
        self.snapshot = snapshot
        self.manifest = manifest
        self.fileIdentity = fileIdentity
        self.wasMigrated = wasMigrated
        self.migratedFromVersion = migratedFromVersion
        self.requiresRepair = requiresRepair
        self.diagnostics = diagnostics
    }
}

public struct PackageWriteOptions: Sendable {
    /// When `true`, generates a distinct `DocumentID` while preserving all internal entity UUIDs (`DOC-01`).
    public var isSaveCopy: Bool
    /// The host may know the source and final paths even when AppKit stages a temporary package.
    public var sourcePackageURL: URL?
    public var finalPackageURL: URL?
    /// Only migration uses a semantic reopen and an exclusive final rename.
    internal var isMigrationCopy: Bool = false
    /// Expected on-disk generation for conflict detection (`DOC-03`). Defaults to `snapshot.generation` if target exists.
    public var expectedGeneration: UInt64?
    /// Expected POSIX identity of target `manifest.json` captured at open or last save.
    public var expectedFileIdentity: FileIdentity?
    /// Optional Finder preview PNG bytes (`preview.png`, excluded from inventory).
    public var previewPNGData: Data?
    /// Optional RFC 3339 UTC timestamp in `manifest.json` (`savedAt`).
    public var includeSavedAtTimestamp: Bool
    public var appVersion: String
    public var limits: StorageLimits

    public init(
        isSaveCopy: Bool = false,
        sourcePackageURL: URL? = nil,
        finalPackageURL: URL? = nil,
        expectedGeneration: UInt64? = nil,
        expectedFileIdentity: FileIdentity? = nil,
        previewPNGData: Data? = nil,
        includeSavedAtTimestamp: Bool = false,
        appVersion: String = PolyStorageModule.version,
        limits: StorageLimits = .default
    ) {
        self.isSaveCopy = isSaveCopy
        self.sourcePackageURL = sourcePackageURL
        self.finalPackageURL = finalPackageURL
        self.expectedGeneration = expectedGeneration
        self.expectedFileIdentity = expectedFileIdentity
        self.previewPNGData = previewPNGData
        self.includeSavedAtTimestamp = includeSavedAtTimestamp
        self.appVersion = appVersion
        self.limits = limits
    }
}

public struct PackageWriteResult: Sendable {
    public let url: URL
    public let documentID: DocumentID
    public let generation: UInt64
    public let writtenRevision: UInt64
    public let manifest: PackageManifest
    public let fileIdentity: FileIdentity

    public init(
        url: URL,
        documentID: DocumentID,
        generation: UInt64,
        writtenRevision: UInt64,
        manifest: PackageManifest,
        fileIdentity: FileIdentity
    ) {
        self.url = url
        self.documentID = documentID
        self.generation = generation
        self.writtenRevision = writtenRevision
        self.manifest = manifest
        self.fileIdentity = fileIdentity
    }
}

// MARK: - Image Resource Metadata (scene.json resourceIndex)

internal struct ImageResourceDescriptor: Sendable, Hashable {
    let id: ImageID
    let sha256: String
    let format: ImageFormat
    let displayName: String

    var relativePath: String {
        "images/\(sha256).\(format.fileExtension)"
    }
}

// MARK: - Package Codec (Manifest, Scene, Material, Clip, Render)

public enum PackageCodec {
    public static func sha256Hex(_ data: Data) -> String {
        let digest = SHA256.hash(data: data)
        return digest.hexText
    }

    public static func isValidSHA256Hex(_ s: String) -> Bool {
        guard s.utf8.count == 64 else { return false }
        return s.utf8.allSatisfy { b in
            (b >= 0x30 && b <= 0x39) || (b >= 0x61 && b <= 0x66)
        }
    }

    /// Derives a deterministic RFC 4122-shaped `ImageID` from a SHA-256 hex digest when an external fixture omits explicit image UUIDs.
    public static func deterministicImageID(fromSHA256 sha256: String) -> ImageID {
        let digest = Array(SHA256.hash(data: Data("macpoly.image.id:\(sha256)".utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return ImageID(bytes16: bytes)
    }

    /// Derives a deterministic `KeyID` when an external clip fixture omits per-key UUIDs.
    public static func deterministicKeyID(trackID: TrackID, tick: Int64) -> KeyID {
        let digest = Array(SHA256.hash(data: Data("macpoly.key.id:\(trackID.uuidString):\(tick)".utf8)))
        var bytes = Array(digest.prefix(16))
        bytes[6] = (bytes[6] & 0x0F) | 0x50
        bytes[8] = (bytes[8] & 0x3F) | 0x80
        return KeyID(bytes16: bytes)
    }

    // MARK: - Unknown Optional Field Helpers (DOC-02)

    internal static func captureUnknownKeys(
        from dict: [String: CanonicalJSONValue],
        knownKeys: Set<String>,
        prefix: String,
        into storage: inout [String: Data],
        limits: StorageLimits
    ) -> Bool {
        var lossless = true
        for key in dict.keys.sorted() where !knownKeys.contains(key) {
            let fullKey = "\(prefix)\(key)"
            if let encoded = try? CanonicalJSONEncoder.encode(dict[key]!, memberName: fullKey, limits: limits) {
                storage[fullKey] = encoded
            } else {
                lossless = false
            }
        }
        return lossless
    }

    internal static func mergeUnknownKeys(
        prefix: String,
        from storage: [String: Data],
        into dict: inout [String: CanonicalJSONValue],
        limits: StorageLimits
    ) throws {
        for key in storage.keys.sorted() where key.hasPrefix(prefix) {
            let fieldName = String(key.dropFirst(prefix.count))
            guard !fieldName.isEmpty, dict[fieldName] == nil else { continue }
            let val = try CanonicalJSONParser.parse(data: storage[key]!, memberName: key, limits: limits)
            dict[fieldName] = val
        }
    }

    // MARK: - Manifest Codec

    private static let manifestKnownKeys: Set<String> = [
        "format", "major", "minor", "minimumReaderVersion",
        "requiredFeatures", "documentUUID", "generation",
        "appVersion", "savedAt", "inventory"
    ]

    public static func encodeManifest(
        _ manifest: PackageManifest,
        unknownOptionalJSON: [String: Data] = [:],
        limits: StorageLimits = .default
    ) throws -> Data {
        var obj: [String: CanonicalJSONValue] = [
            "format": .string(manifest.format),
            "major": .int64(Int64(manifest.major)),
            "minor": .int64(Int64(manifest.minor)),
            "minimumReaderVersion": .string(manifest.minimumReaderVersion),
            "requiredFeatures": .array(manifest.requiredFeatures.sorted().map { .string($0) }),
            "documentUUID": .string(manifest.documentID.uuidString),
            "generation": .uint64(manifest.generation),
            "inventory": .array(manifest.inventory.sorted().map { entry in
                .object([
                    "path": .string(entry.path),
                    "bytes": .uint64(entry.bytes),
                    "sha256": .string(entry.sha256)
                ])
            })
        ]
        if let appVersion = manifest.appVersion, !appVersion.isEmpty {
            obj["appVersion"] = .string(appVersion)
        }
        if let savedAt = manifest.savedAt, !savedAt.isEmpty {
            obj["savedAt"] = .string(savedAt)
        }
        try mergeUnknownKeys(prefix: "manifest:", from: unknownOptionalJSON, into: &obj, limits: limits)
        return try CanonicalJSONEncoder.encode(.object(obj), memberName: "manifest.json", limits: limits)
    }

    public static func decodeManifest(
        from dict: [String: CanonicalJSONValue],
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default
    ) throws -> (manifest: PackageManifest, losslessUnknowns: Bool) {
        let member = "manifest.json"

        guard let format = dict["format"]?.stringValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing string field 'format'.")
        }
        guard format == PolyStorageModule.packageFormatTag else {
            throw StorageError.unsupportedFormat(found: format, expected: PolyStorageModule.packageFormatTag)
        }

        guard let major = dict["major"]?.intValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing integer field 'major'.")
        }
        guard let minor = dict["minor"]?.intValue, minor >= 0 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing non-negative integer field 'minor'.")
        }

        // Check major version compatibility before allocating inventory
        if major > PolyStorageModule.currentSchemaMajor {
            throw StorageError.unsupportedMajorVersion(found: major, maxSupported: PolyStorageModule.currentSchemaMajor)
        }
        if major < 1 {
            throw StorageError.unsupportedMajorVersion(found: major, maxSupported: PolyStorageModule.currentSchemaMajor)
        }

        guard let minReaderStr = dict["minimumReaderVersion"]?.stringValue,
              let requiredReader = SemanticVersion(parsing: minReaderStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid 'minimumReaderVersion'.")
        }
        let currentReader = SemanticVersion(parsing: PolyStorageModule.currentReaderVersion) ?? SemanticVersion(major: 1, minor: 0, patch: 0)
        if requiredReader > currentReader {
            throw StorageError.unsupportedMinimumReaderVersion(required: minReaderStr, current: PolyStorageModule.currentReaderVersion)
        }

        guard let featuresArr = dict["requiredFeatures"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing array field 'requiredFeatures'.")
        }
        var requiredFeatures: [String] = []
        var unsupportedFeatures: [String] = []
        for item in featuresArr {
            guard let f = item.stringValue, !f.isEmpty else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid entry in 'requiredFeatures'.")
            }
            requiredFeatures.append(f)
            if !PolyStorageModule.supportedRequiredFeatures.contains(f) {
                unsupportedFeatures.append(f)
            }
        }
        guard Set(requiredFeatures).count == requiredFeatures.count else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Duplicate required feature.")
        }
        if !unsupportedFeatures.isEmpty {
            throw StorageError.unsupportedRequiredFeatures(unsupportedFeatures.sorted())
        }

        guard let docUUIDStr = dict["documentUUID"]?.stringValue,
              let documentID = DocumentID(uuidString: docUUIDStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid UUID field 'documentUUID'.")
        }

        guard let generation = dict["generation"]?.uint64Value, generation >= 1 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid integer field 'generation' (>= 1).")
        }

        let appVersion = dict["appVersion"]?.stringValue
        let savedAt = dict["savedAt"]?.stringValue

        guard let invArr = dict["inventory"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing array field 'inventory'.")
        }
        if invArr.count > limits.maxInventoryEntries {
            throw StorageError.limitExceeded(
                kind: "inventoryEntries",
                measured: UInt64(invArr.count),
                limit: UInt64(limits.maxInventoryEntries),
                member: member
            )
        }

        var entries: [InventoryEntry] = []
        entries.reserveCapacity(invArr.count)
        var totalPayloadBytes: UInt64 = 0
        var rawPaths: [String] = []
        rawPaths.reserveCapacity(invArr.count)

        for (idx, item) in invArr.enumerated() {
            guard let entryObj = item.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Inventory entry \(idx) must be an object.")
            }
            guard let path = entryObj["path"]?.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Inventory entry \(idx) missing 'path'.")
            }
            try PackagePathValidator.validateRelativeMemberPath(path)
            if path == "manifest.json" || path == "preview.png" {
                throw StorageError.schemaValidationFailed(
                    member: member,
                    detail: "Inventory must exclude '\(path)'."
                )
            }
            guard let byteCount = entryObj["bytes"]?.uint64Value else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Inventory entry '\(path)' missing non-negative 'bytes'.")
            }
            guard let sha = entryObj["sha256"]?.stringValue, isValidSHA256Hex(sha) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Inventory entry '\(path)' has invalid 'sha256'.")
            }

            if path.hasSuffix(".json") && byteCount > UInt64(limits.maxJSONMemberBytes) {
                throw StorageError.limitExceeded(
                    kind: "jsonMemberBytes",
                    measured: byteCount,
                    limit: UInt64(limits.maxJSONMemberBytes),
                    member: path
                )
            }

            let (nextTotal, overflow) = totalPayloadBytes.addingReportingOverflow(byteCount)
            if overflow || nextTotal > limits.maxTotalPayloadBytes {
                throw StorageError.limitExceeded(
                    kind: "totalPayloadBytes",
                    measured: overflow ? UInt64.max : nextTotal,
                    limit: limits.maxTotalPayloadBytes,
                    member: path
                )
            }
            totalPayloadBytes = nextTotal
            rawPaths.append(path)
            entries.append(InventoryEntry(path: path, bytes: byteCount, sha256: sha))
        }

        try PackagePathValidator.validateCaseFoldedUniqueness(rawPaths)

        let inventoryLossless = invArr.allSatisfy { $0.objectValue?.count == 3 } && entries.allSatisfy { entry in
            let path = entry.path
            return path == "scene.json" || path == "render.json" || path.hasPrefix("images/") ||
                (path.hasPrefix("meshes/") && path.hasSuffix(".mpmesh")) || PaintMember.materialID(path) != nil ||
                MotionMember.isMember(path) || VolumeMember.isMember(path) ||
                (path.hasSuffix(".json") && ["materials/", "clips/", "skeletons/"].contains { path.hasPrefix($0) })
        }
        let lossless = captureUnknownKeys(
            from: dict,
            knownKeys: manifestKnownKeys,
            prefix: "manifest:",
            into: &unknownOptionalJSON,
            limits: limits
        ) && inventoryLossless && minor <= PolyStorageModule.currentSchemaMinor

        let manifest = PackageManifest(
            format: format,
            major: major,
            minor: minor,
            minimumReaderVersion: minReaderStr,
            requiredFeatures: requiredFeatures,
            documentID: documentID,
            generation: generation,
            appVersion: appVersion,
            savedAt: savedAt,
            inventory: entries
        )
        return (manifest, lossless)
    }

    // MARK: - Render Settings Codec (`render.json`)

    private static let renderKnownKeys: Set<String> = [
        "width", "height", "samples", "transparentBackground",
        "activeCameraID", "activeClipID", "frameRange", "filePrefix",
        "imageFormat", "colorSpace", "bitDepth", "realistic", "viewLight"
    ]

    private static let forbiddenRenderPathKeys: Set<String> = [
        "outputPath", "destinationPath", "outputDirectory", "absolutePath"
    ]

    public static func encodeRenderSettings(
        _ settings: RenderSettings,
        unknownOptionalJSON: [String: Data] = [:],
        limits: StorageLimits = .default
    ) throws -> Data {
        do {
            try settings.validate()
        } catch {
            throw StorageError.schemaValidationFailed(member: "render.json", detail: error.localizedDescription)
        }

        var obj: [String: CanonicalJSONValue] = [
            "width": .int64(Int64(settings.width)),
            "height": .int64(Int64(settings.height)),
            "samples": .int64(Int64(settings.samplesPerPixel)),
            "transparentBackground": .bool(settings.transparentBackground),
            "activeCameraID": settings.activeCameraID.map { .string($0.uuidString) } ?? .null,
            "activeClipID": settings.activeClipID.map { .string($0.uuidString) } ?? .null,
            "imageFormat": .string("png"),
            "colorSpace": .string("sRGB"),
            "bitDepth": .int64(8)
        ]

        if let realistic = settings.realistic { obj["realistic"] = encodeRealistic(realistic) }
        if let light = settings.viewLight { obj["viewLight"] = .bool(light) }

        try mergeUnknownKeys(prefix: "render:", from: unknownOptionalJSON, into: &obj, limits: limits)

        // Ensure no forbidden absolute path keys slipped in via unknownOptionalJSON
        for forbidden in forbiddenRenderPathKeys {
            if let val = obj[forbidden] {
                throw StorageError.absolutePathProhibited(
                    member: "render.json",
                    key: forbidden,
                    value: val.stringValue ?? "<non-string>"
                )
            }
        }

        return try CanonicalJSONEncoder.encode(.object(obj), memberName: "render.json", limits: limits)
    }

    public static func decodeRenderSettings(
        from dict: [String: CanonicalJSONValue],
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default
    ) throws -> (settings: RenderSettings, losslessUnknowns: Bool) {
        let member = "render.json"

        for forbidden in forbiddenRenderPathKeys {
            if let val = dict[forbidden] {
                throw StorageError.absolutePathProhibited(
                    member: member,
                    key: forbidden,
                    value: val.stringValue ?? "<non-string>"
                )
            }
        }
        // Also reject any string field that carries an absolute filesystem path in render.json
        for (k, v) in dict {
            if let str = v.stringValue, PackagePathValidator.looksLikeAbsolutePath(str) {
                throw StorageError.absolutePathProhibited(member: member, key: k, value: str)
            }
        }

        guard let width = dict["width"]?.intValue,
              (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(width) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid or out-of-range 'width' (must be 16...16384).")
        }
        guard let height = dict["height"]?.intValue,
              (RenderSettings.minDimension...RenderSettings.maxLargeDimension).contains(height) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid or out-of-range 'height' (must be 16...16384).")
        }
        guard let samples = dict["samples"]?.intValue, samples == 1 || samples == 4 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'samples' (must be 1 or 4).")
        }
        guard let transparent = dict["transparentBackground"]?.boolValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing boolean 'transparentBackground'.")
        }

        let activeCameraID: ObjectID? = try decodeNullableEntityID(dict["activeCameraID"], key: "activeCameraID", member: member)
        let activeClipID: ClipID? = try decodeNullableEntityID(dict["activeClipID"], key: "activeClipID", member: member)

        if let prefix = dict["filePrefix"]?.stringValue {
            if prefix.contains("/") || prefix.contains("\\") || prefix.contains("..") {
                throw StorageError.invalidPath(path: prefix, reason: "Invalid render filePrefix.")
            }
        }

        let lossless = captureUnknownKeys(
            from: dict,
            knownKeys: renderKnownKeys,
            prefix: "render:",
            into: &unknownOptionalJSON,
            limits: limits
        )

        if let light = dict["viewLight"], light.boolValue == nil {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'viewLight'.")
        }
        let settings = RenderSettings(
            width: width,
            height: height,
            samplesPerPixel: samples,
            transparentBackground: transparent,
            activeCameraID: activeCameraID,
            activeClipID: activeClipID,
            realistic: try decodeRealistic(dict["realistic"], member: member),
            viewLight: dict["viewLight"]?.boolValue
        )
        return (settings, lossless)
    }

    // MARK: - Material Codec (`materials/<uuid>.json`)

    private static func imageFormat(forExtension ext: String) -> ImageFormat? {
        switch ext {
        case "png": return .png
        case "jpg": return .jpeg
        case "hdr": return .hdr
        default: return nil
        }
    }

    private static let defaultSubsurfaceColor: SIMD3<Double> = [1, 0.42, 0.22]

    private static let materialKnownKeys: Set<String> = [
        "id", "name", "baseColorFactor", "metallicFactor", "roughnessFactor",
        "normalScale", "occlusionStrength", "emissiveFactor", "doubleSided",
        "alphaMode", "alphaCutoff", "textures",
        "clearcoatFactor", "clearcoatRoughness", "sheenColor", "sheenRoughness",
        "transmissionFactor", "ior", "tintDepth", "softEdges", "dispersion", "iridescenceFactor", "iridescenceThicknessNM",
        "surfacePattern", "patternScale", "skinProfile", "subsurfaceFactor", "subsurfaceColor", "shaderGraph", "anisotropy", "volumeDensity", "hairRoughness", "realSize", "anime", "copyVariety", "colorLink", "bakedLightStrength", "bakedLightRecord", "detailBake"
    ]

    public static func encodeMaterial(
        _ material: MaterialResource,
        images: [ImageID: ImageResource],
        unknownOptionalJSON: [String: Data] = [:],
        limits: StorageLimits = .default
    ) throws -> Data {
        let member = "materials/\(material.id.uuidString).json"
        var obj: [String: CanonicalJSONValue] = [
            "id": .string(material.id.uuidString),
            "name": .string(material.name.isEmpty ? "Material" : material.name),
            "baseColorFactor": .vec4(material.baseColorFactor),
            "metallicFactor": .double(material.metallicFactor),
            "roughnessFactor": .double(material.roughnessFactor),
            "normalScale": .double(material.normalScale),
            "occlusionStrength": .double(material.occlusionStrength),
            "emissiveFactor": .vec3(material.emissiveFactor),
            "doubleSided": .bool(material.doubleSided),
            "alphaMode": .string(material.alphaMode.isOpaque ? "opaque" : (material.alphaMode == .blend ? "blend" : "mask")),
            "alphaCutoff": .double(material.alphaMode.alphaCutoff)
        ]

        var texturesObj: [String: CanonicalJSONValue] = [:]
        func addTexture(_ key: String, _ binding: TextureBinding?, colorSpace: String) throws {
            guard let binding else { return }
            guard let img = images[binding.imageID] else {
                throw StorageError.schemaValidationFailed(
                    member: member,
                    detail: "Texture binding '\(key)' references missing image \(binding.imageID.uuidString)."
                )
            }
            var fields: [String: CanonicalJSONValue] = [
                "imageSHA256": .string(img.sha256),
                "imageExtension": .string(img.format.fileExtension),
                "imageID": .string(binding.imageID.uuidString),
                "colorSpace": .string(colorSpace),
                "texCoord": .int64(0),
                "sampler": .object([
                    "wrapS": .string(binding.wrapS.rawValue),
                    "wrapT": .string(binding.wrapT.rawValue),
                    "minFilter": .string(binding.minFilter.rawValue),
                    "magFilter": .string(binding.magFilter.rawValue)
                ])
            ]
            if let id = binding.uvLayerID { fields["uvLayerID"] = .int64(Int64(id)) }
            if let tiles = binding.udimTiles {
                fields["udimTiles"] = .object(Dictionary(uniqueKeysWithValues: tiles.map {
                    (String($0.key), CanonicalJSONValue.string($0.value.uuidString))
                }))
            }
            texturesObj[key] = .object(fields)
        }

        try addTexture("baseColor", material.baseColorTexture, colorSpace: "srgb")
        try addTexture("metallicRoughness", material.metallicRoughnessTexture, colorSpace: "linear")
        try addTexture("normal", material.normalTexture, colorSpace: "linear")
        try addTexture("occlusion", material.occlusionTexture, colorSpace: "linear")
        try addTexture("emissive", material.emissiveTexture, colorSpace: "srgb")
        if let light = material.bakedLight {
            try addTexture("bakedLight", light.texture, colorSpace: "srgb")
            obj["bakedLightStrength"] = .double(light.strength)
            if let record = light.record { obj["bakedLightRecord"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(record), memberName: member, limits: limits) }
        }

        if let record = material.detailBake { obj["detailBake"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(record), memberName: member, limits: limits) }

        if !texturesObj.isEmpty {
            obj["textures"] = .object(texturesObj)
        }

        // Extended PBR 2.0 properties: emit ONLY when non-default so v1.0 packages keep identical SHA-256 hashes.
        if abs(material.clearcoatFactor - 0.0) > 1e-12 {
            obj["clearcoatFactor"] = .double(material.clearcoatFactor)
        }
        if abs(material.clearcoatRoughness - 0.0) > 1e-12 {
            obj["clearcoatRoughness"] = .double(material.clearcoatRoughness)
        }
        if abs(material.sheenColor.x) > 1e-12 || abs(material.sheenColor.y) > 1e-12 || abs(material.sheenColor.z) > 1e-12 {
            obj["sheenColor"] = .vec3(material.sheenColor)
        }
        if abs(material.sheenRoughness - 0.5) > 1e-12 {
            obj["sheenRoughness"] = .double(material.sheenRoughness)
        }
        if abs(material.transmissionFactor - 0.0) > 1e-12 {
            obj["transmissionFactor"] = .double(material.transmissionFactor)
        }
        if abs(material.ior - 1.5) > 1e-12 {
            obj["ior"] = .double(material.ior)
        }
        if material.tintDepth != 0 { obj["tintDepth"] = .double(material.tintDepth) }
        if material.softEdges != 0 { obj["softEdges"] = .double(material.softEdges) }
        if abs(material.dispersion - 0.0) > 1e-12 {
            obj["dispersion"] = .double(material.dispersion)
        }
        if abs(material.iridescenceFactor - 0.0) > 1e-12 {
            obj["iridescenceFactor"] = .double(material.iridescenceFactor)
            obj["iridescenceThicknessNM"] = .double(material.iridescenceThicknessNM)
        }
        if material.surfacePattern != .none {
            obj["surfacePattern"] = .string(material.surfacePattern.rawValue)
            obj["patternScale"] = .double(material.patternScale)
        }
        if let skin = material.skinProfile {
            try skin.validate()
            obj["skinProfile"] = .object(["radiusMM": .vec3(skin.radiusMM), "mask": .bool(skin.mask), "detail": .double(skin.detail)])
        }
        // Disabling scattering or clearing its profile leaves the artist's tint editable.
        if material.skinProfile != nil || abs(material.subsurfaceFactor) > 1e-12 ||
            material.subsurfaceColor != defaultSubsurfaceColor {
            obj["subsurfaceFactor"] = .double(material.subsurfaceFactor)
            obj["subsurfaceColor"] = .vec3(material.subsurfaceColor)
        }
        if material.anisotropy != 0 { obj["anisotropy"] = .double(material.anisotropy) }
        if material.volumeDensity != 0 { obj["volumeDensity"] = .double(material.volumeDensity) }
        if material.hairRoughness != 0 { obj["hairRoughness"] = .double(material.hairRoughness) }
        if let link = material.colorLink { obj["colorLink"] = .object(["material": .string(link.material.uuidString), "shade": .double(link.shade)]) }
        if let look = material.anime {
            var fields: [String: CanonicalJSONValue] = ["tones": .int64(Int64(look.tones)), "shine": .string(look.shine.rawValue), "borders": .bool(look.borders)]
            for setting in AnimeLook.settings { fields[setting.key] = .double(look[keyPath: setting.path]) }
            for mark in AnimeLook.switches where mark.key != "borders" && look[keyPath: mark.path] { fields[mark.key] = .bool(true) }
            for tint in AnimeLook.tints { fields[tint.key] = .array((0..<3).map { .double(look[keyPath: tint.path][$0]) }) }
            obj["anime"] = .object(fields)
        }
        if let variety = material.copyVariety {
            obj["copyVariety"] = .object(["tone": .double(variety.tone), "shine": .double(variety.shine), "shift": .bool(variety.shift)])
        }
        if let size = material.realSize {
            var fields: [String: CanonicalJSONValue] = [
                "meters": .double(size.meters), "spread": .string(size.spread.rawValue),
                "count": .int64(Int64(size.count)), "along": .int64(Int64(size.along)),
                "followsLength": .bool(size.followsLength), "turn": .double(size.turn),
            ]
            if let ratio = size.heightToWidth { fields["heightToWidth"] = .double(ratio) }
            if let unwrapped = size.unwrapped { fields["unwrapped"] = .double(unwrapped) }
            if size.covered { fields["covered"] = .bool(true) }
            obj["realSize"] = .object(fields)
        }
        if let shaderGraph = material.shaderGraph {
            obj["shaderGraph"] = try encodeShaderNodeGraph(shaderGraph, limits: limits)
        }

        try mergeUnknownKeys(prefix: "material:\(material.id.uuidString):", from: unknownOptionalJSON, into: &obj, limits: limits)
        return try CanonicalJSONEncoder.encode(.object(obj), memberName: member, limits: limits)
    }

    internal static func decodeMaterial(
        from dict: [String: CanonicalJSONValue],
        expectedID: MaterialID,
        imageDescriptorsByID: [ImageID: ImageResourceDescriptor],
        imageDescriptorsByDigestKey: [String: ImageResourceDescriptor],
        discoveredImages: inout [ImageID: ImageResourceDescriptor],
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default
    ) throws -> (material: MaterialResource, losslessUnknowns: Bool) {
        let member = "materials/\(expectedID.uuidString).json"

        guard let idStr = dict["id"]?.stringValue, let id = MaterialID(uuidString: idStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid material UUID 'id'.")
        }
        guard id == expectedID else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Material id \(id.uuidString) does not match filename \(expectedID.uuidString).")
        }
        guard let name = dict["name"]?.stringValue, !name.isEmpty else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing material 'name'.")
        }

        guard let baseColorVal = dict["baseColorFactor"] else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'baseColorFactor'.")
        }
        let baseColor = try baseColorVal.asVec4(member: member, path: "$.baseColorFactor")

        guard let metallic = dict["metallicFactor"]?.doubleValue, (0.0...1.0).contains(metallic) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'metallicFactor'.")
        }
        guard let roughness = dict["roughnessFactor"]?.doubleValue, (0.0...1.0).contains(roughness) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'roughnessFactor'.")
        }
        guard let normalScale = dict["normalScale"]?.doubleValue, normalScale >= 0.0 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'normalScale'.")
        }
        guard let occlusionStrength = dict["occlusionStrength"]?.doubleValue, (0.0...1.0).contains(occlusionStrength) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'occlusionStrength'.")
        }
        guard let emissiveVal = dict["emissiveFactor"] else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'emissiveFactor'.")
        }
        let emissive = try emissiveVal.asVec3(member: member, path: "$.emissiveFactor")
        guard let doubleSided = dict["doubleSided"]?.boolValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing boolean 'doubleSided'.")
        }
        guard let alphaModeStr = dict["alphaMode"]?.stringValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'alphaMode'.")
        }
        guard let alphaCutoff = dict["alphaCutoff"]?.doubleValue, (0.0...1.0).contains(alphaCutoff) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'alphaCutoff'.")
        }

        let alphaMode: AlphaMode
        switch alphaModeStr {
        case "opaque":
            alphaMode = .opaque
        case "mask":
            alphaMode = .mask(cutoff: alphaCutoff)
        case "blend":
            alphaMode = .blend
        default:
            throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported alphaMode '\(alphaModeStr)'.")
        }

        var exactMaterial = true
        func decodeBinding(_ slot: String) throws -> TextureBinding? {
            guard let texturesDict = dict["textures"]?.objectValue,
                  let slotVal = texturesDict[slot],
                  !slotVal.isNull else {
                return nil
            }
            guard let bObj = slotVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Texture slot '\(slot)' must be an object or null.")
            }
            guard let sha = bObj["imageSHA256"]?.stringValue, isValidSHA256Hex(sha) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Texture slot '\(slot)' has invalid 'imageSHA256'.")
            }
            guard let ext = bObj["imageExtension"]?.stringValue,
                  let fmt = imageFormat(forExtension: ext) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Texture slot '\(slot)' has invalid 'imageExtension'.")
            }
            guard let samplerObj = bObj["sampler"]?.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Texture slot '\(slot)' missing 'sampler'.")
            }
            guard let wrapSStr = samplerObj["wrapS"]?.stringValue, let wrapS = SamplerWrap(rawValue: wrapSStr),
                  let wrapTStr = samplerObj["wrapT"]?.stringValue, let wrapT = SamplerWrap(rawValue: wrapTStr),
                  let minStr = samplerObj["minFilter"]?.stringValue, let minFilter = SamplerFilter(rawValue: minStr),
                  let magStr = samplerObj["magFilter"]?.stringValue, let magFilter = SamplerFilter(rawValue: magStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Texture slot '\(slot)' has invalid sampler settings.")
            }

            let digestKey = "\(sha).\(ext)"
            let resolvedImageID: ImageID
            if let explicitIDStr = bObj["imageID"]?.stringValue, let explicitID = ImageID(uuidString: explicitIDStr) {
                resolvedImageID = explicitID
                if imageDescriptorsByID[explicitID] == nil && discoveredImages[explicitID] == nil {
                    discoveredImages[explicitID] = ImageResourceDescriptor(
                        id: explicitID,
                        sha256: sha,
                        format: fmt,
                        displayName: "\(sha.prefix(8)).\(ext)"
                    )
                }
            } else if let existing = imageDescriptorsByDigestKey[digestKey] {
                resolvedImageID = existing.id
            } else {
                let synthID = deterministicImageID(fromSHA256: sha)
                resolvedImageID = synthID
                if discoveredImages[synthID] == nil {
                    discoveredImages[synthID] = ImageResourceDescriptor(
                        id: synthID,
                        sha256: sha,
                        format: fmt,
                        displayName: "\(sha.prefix(8)).\(ext)"
                    )
                }
            }

            let known = ["imageSHA256", "imageExtension", "imageID", "colorSpace", "texCoord", "uvLayerID", "udimTiles", "sampler"]
            if !Set(bObj.keys).isSubset(of: known) || (bObj["texCoord"]?.intValue ?? 0) != 0 {
                exactMaterial = false
            }
            var uvLayerID: UInt32?
            if let value = bObj["uvLayerID"] {
                guard let raw = value.uint64Value, let id = UInt32(exactly: raw) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UV layer on \(slot).")
                }
                uvLayerID = id
            }
            var tiles: [Int: ImageID]?
            if let value = bObj["udimTiles"] {
                guard let entries = value.objectValue, entries.count <= 1000 else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UDIM directory.")
                }
                var table: [Int: ImageID] = [:]
                for (key, entry) in entries {
                    guard let number = Int(key), (1001...2000).contains(number), String(number) == key,
                          let uuid = entry.stringValue, let image = ImageID(uuidString: uuid) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UDIM tile \(key).")
                    }
                    table[number] = image
                }
                tiles = table
            }
            return TextureBinding(
                imageID: resolvedImageID,
                wrapS: wrapS,
                wrapT: wrapT,
                minFilter: minFilter,
                magFilter: magFilter, uvLayerID: uvLayerID, udimTiles: tiles
            )
        }

        let baseTex = try decodeBinding("baseColor")
        let mrTex = try decodeBinding("metallicRoughness")
        let normTex = try decodeBinding("normal")
        let occTex = try decodeBinding("occlusion")
        let emissiveTex = try decodeBinding("emissive")
        let light = try decodeBinding("bakedLight")
        guard (light == nil) == (dict["bakedLightStrength"] == nil) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Baked light needs an image and a strength.")
        }

        // Extended PBR 2.0 optional fields (default to v1.0 values if omitted)
        let clearcoatFactor: Double
        if let val = dict["clearcoatFactor"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'clearcoatFactor'.")
            }
            clearcoatFactor = v
        } else {
            clearcoatFactor = 0.0
        }

        let clearcoatRoughness: Double
        if let val = dict["clearcoatRoughness"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'clearcoatRoughness'.")
            }
            clearcoatRoughness = v
        } else {
            clearcoatRoughness = 0.0
        }

        let sheenColor: SIMD3<Double>
        if let val = dict["sheenColor"], !val.isNull {
            sheenColor = try val.asVec3(member: member, path: "$.sheenColor")
        } else {
            sheenColor = .zero
        }

        let sheenRoughness: Double
        if let val = dict["sheenRoughness"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'sheenRoughness'.")
            }
            sheenRoughness = v
        } else {
            sheenRoughness = 0.5
        }

        let transmissionFactor: Double
        if let val = dict["transmissionFactor"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'transmissionFactor'.")
            }
            transmissionFactor = v
        } else {
            transmissionFactor = 0.0
        }

        let ior: Double
        if let val = dict["ior"], !val.isNull {
            guard let v = val.doubleValue, v >= 0.0 else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'ior'.")
            }
            ior = v
        } else {
            ior = 1.5
        }

        let dispersion: Double
        if let val = dict["dispersion"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'dispersion'.")
            }
            dispersion = v
        } else {
            dispersion = 0.0
        }

        let iridescenceFactor: Double
        if let val = dict["iridescenceFactor"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'iridescenceFactor'.")
            }
            iridescenceFactor = v
        } else {
            iridescenceFactor = 0.0
        }

        let iridescenceThicknessNM: Double
        if let val = dict["iridescenceThicknessNM"], !val.isNull {
            guard let v = val.doubleValue, (100.0...1200.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'iridescenceThicknessNM'.")
            }
            iridescenceThicknessNM = v
        } else {
            iridescenceThicknessNM = 420.0
        }

        let surfacePattern: ProceduralSurfacePattern
        if let val = dict["surfacePattern"], !val.isNull {
            guard let s = val.stringValue, let parsed = ProceduralSurfacePattern(rawValue: s) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'surfacePattern'.")
            }
            surfacePattern = parsed
        } else {
            surfacePattern = .none
        }

        let patternScale: Double
        if let val = dict["patternScale"], !val.isNull {
            guard let v = val.doubleValue, v > 0.0 else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'patternScale'.")
            }
            patternScale = v
        } else {
            patternScale = 2.5
        }

        let subsurfaceFactor: Double
        if let val = dict["subsurfaceFactor"], !val.isNull {
            guard let v = val.doubleValue, v >= 0.0, v <= 1.0 else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'subsurfaceFactor'.")
            }
            subsurfaceFactor = v
        } else {
            subsurfaceFactor = 0.0
        }

        let subsurfaceColor: SIMD3<Double>
        if let val = dict["subsurfaceColor"], !val.isNull {
            subsurfaceColor = try val.asVec3(member: member, path: "$.subsurfaceColor")
        } else {
            subsurfaceColor = defaultSubsurfaceColor
        }

        let shaderGraph: ShaderNodeGraph?
        if let sgVal = dict["shaderGraph"], !sgVal.isNull {
            let graph = try decodeShaderNodeGraph(sgVal, member: member, limits: limits)
            shaderGraph = graph
            if graph.formatVersion == 2 {
                let encoded = try encodeShaderNodeGraph(graph, limits: limits)
                if try CanonicalJSONEncoder.encode(encoded, memberName: member, limits: limits) !=
                    CanonicalJSONEncoder.encode(sgVal, memberName: member, limits: limits) {
                    exactMaterial = false
                }
            } else if graph.needsMaterialNodes, try !MaterialNodeSchema.check(graph, raw: sgVal, knownImages: {
                imageDescriptorsByID[$0] != nil || discoveredImages[$0] != nil
            }, member: member) { exactMaterial = false }
        } else {
            shaderGraph = nil
        }

        let lossless = captureUnknownKeys(
            from: dict,
            knownKeys: materialKnownKeys,
            prefix: "material:\(id.uuidString):",
            into: &unknownOptionalJSON,
            limits: limits
        )

        func factor(_ key: String) throws -> Double {
            guard let value = dict[key] else { return 0 }
            guard let f = value.doubleValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid \(key).")
            }
            return f
        }
        var material = MaterialResource(
            id: id,
            name: name,
            baseColorFactor: baseColor,
            metallicFactor: metallic,
            roughnessFactor: roughness,
            normalScale: normalScale,
            occlusionStrength: occlusionStrength,
            emissiveFactor: emissive,
            doubleSided: doubleSided,
            alphaMode: alphaMode,
            baseColorTexture: baseTex,
            metallicRoughnessTexture: mrTex,
            normalTexture: normTex,
            occlusionTexture: occTex,
            emissiveTexture: emissiveTex,
            clearcoatFactor: clearcoatFactor,
            clearcoatRoughness: clearcoatRoughness,
            sheenColor: sheenColor,
            sheenRoughness: sheenRoughness,
            transmissionFactor: transmissionFactor,
            ior: ior,
            dispersion: dispersion,
            iridescenceFactor: iridescenceFactor,
            iridescenceThicknessNM: iridescenceThicknessNM,
            surfacePattern: surfacePattern,
            patternScale: patternScale,
            subsurfaceFactor: subsurfaceFactor,
            subsurfaceColor: subsurfaceColor,
            anisotropy: try factor("anisotropy"), volumeDensity: try factor("volumeDensity"),
            hairRoughness: try factor("hairRoughness"), shaderGraph: shaderGraph
        )
        if let raw = dict["skinProfile"] {
            guard let profile = raw.objectValue, profile.count == 3, let radius = profile["radiusMM"],
                  let mask = profile["mask"]?.boolValue, let detail = profile["detail"]?.doubleValue,
                  let mm = try? radius.asVec3(member: member, path: "$.skinProfile.radiusMM"),
                  (try? material.setSkin(radiusMM: mm, mask: mask, detail: detail)) != nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid skin profile.")
            }
        }
        material.tintDepth = try factor("tintDepth")
        guard material.tintDepth >= 0 else { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'tintDepth'.") }
        material.softEdges = try factor("softEdges")
        guard material.softEdges >= 0 else { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'softEdges'.") }
        if let raw = dict["colorLink"], !raw.isNull {
            guard let fields = raw.objectValue, fields.count == 2, let source = fields["material"]?.stringValue.flatMap(UUID.init(uuidString:)), let shade = fields["shade"]?.doubleValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'colorLink'.")
            }
            material.colorLink = ColorLink(MaterialID(source), shade: shade)
        }
        func record(_ key: String) throws -> BakeRecord? {
            guard let raw = dict[key], !raw.isNull else { return nil }
            do {
                let found = try JSONDecoder().decode(BakeRecord.self, from: CanonicalJSONEncoder.encode(raw, memberName: member, limits: limits))
                try found.validate()
                return found
            } catch { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid '\(key)'.") }
        }
        if let light { material.bakedLight = BakedLight(texture: light, strength: try factor("bakedLightStrength"), record: try record("bakedLightRecord")) }
        else if dict["bakedLightRecord"].map({ !$0.isNull }) == true {
            throw StorageError.schemaValidationFailed(member: member, detail: "'bakedLightRecord' needs baked light.")
        }
        material.detailBake = try record("detailBake")
        if let raw = dict["realSize"], !raw.isNull {
            guard let fields = raw.objectValue, let meters = fields["meters"]?.doubleValue,
                  let spread = fields["spread"]?.stringValue.flatMap(RealSize.Spread.init(rawValue:)),
                  let count = fields["count"]?.int64Value, let along = fields["along"]?.int64Value,
                  RealSize.countRange.contains(Int(count)), RealSize.countRange.contains(Int(along)),
                  let follows = fields["followsLength"]?.boolValue, let turn = fields["turn"]?.doubleValue,
                  fields["unwrapped"] == nil || fields["unwrapped"]?.doubleValue != nil,
                  fields["covered"] == nil || fields["covered"]?.boolValue != nil,
                  fields["heightToWidth"] == nil || fields["heightToWidth"]?.doubleValue != nil,
                  fields.count == 6 + ["unwrapped", "covered", "heightToWidth"].filter({ fields[$0] != nil }).count else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'realSize'.")
            }
            material.realSize = RealSize(meters: meters, heightToWidth: fields["heightToWidth"]?.doubleValue,
                                         spread: spread, count: Int(count), along: Int(along),
                                         followsLength: follows, turn: turn, unwrapped: fields["unwrapped"]?.doubleValue,
                                         covered: fields["covered"]?.boolValue ?? false)
        }
        if let raw = dict["copyVariety"], !raw.isNull {
            guard let fields = raw.objectValue, fields.count == 3, let tone = fields["tone"]?.doubleValue, let shine = fields["shine"]?.doubleValue,
                  let shift = fields["shift"]?.boolValue, (0...1).contains(tone), (0...1).contains(shine) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'copyVariety'.")
            }
            material.copyVariety = CopyVariety(tone: tone, shine: shine, shift: shift)
        }
        if let raw = dict["anime"], !raw.isNull {
            var look = AnimeLook()
            // Left out while they are off, so projects without them stay as they were.
            let marks = AnimeLook.switches.filter { $0.key != "borders" && raw.objectValue?[$0.key] != nil }
            let missing = AnimeLook.later.filter { raw.objectValue?[$0.key] == nil }
            guard let fields = raw.objectValue, fields.count == 3 - missing.count + AnimeLook.settings.count + AnimeLook.tints.count + marks.count,
                  marks.allSatisfy({ fields[$0.key]?.boolValue == true }),
                  let tones = fields["tones"]?.int64Value, let shine = fields["shine"]?.stringValue.flatMap(AnimeLook.Shine.init(rawValue:)),
                  let borders = fields["borders"]?.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'anime'.")
            }
            (look.tones, look.shine, look.borders) = (Int(tones), shine, borders)
            for mark in marks { look[keyPath: mark.path] = true }
            for setting in AnimeLook.settings {
                guard let value = missing[setting.key] ?? fields[setting.key]?.doubleValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'anime.\(setting.key)'.")
                }
                look[keyPath: setting.path] = value
            }
            for tint in AnimeLook.tints {
                guard let list = fields[tint.key]?.arrayValue, list.count == 3, let x = list[0].doubleValue, let y = list[1].doubleValue,
                      let z = list[2].doubleValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'anime.\(tint.key)'.")
                }
                look[keyPath: tint.path] = SIMD3(x, y, z)
            }
            do { try look.validate() } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'anime'.")
            }
            material.anime = look
        }
        try material.validateSurface()
        return (material, lossless && exactMaterial)
    }

    // MARK: - Animation Clip Codec (`clips/<uuid>.json`)

    private static let channelKnownKeys: Set<String> = [
        "id", "targetObjectID", "targetJointID", "targetShapeKeyID", "property", "keys", "extrapolation"
    ]
    private static let keyframeKnownKeys: Set<String> = ["id", "tick", "interpolation", "value", "inTangent", "outTangent"]

    private static let clipKnownKeys: Set<String> = [
        "id", "name", "ticksPerSecond", "fps", "startFrame",
        "endFrame", "terminalFrame", "loop", "channels", "action", "blockHeels"
    ]

    private static func encodeHeel(_ heel: BlockHeel) -> CanonicalJSONValue {
        func shift(_ value: BlockHeel.Shift) -> CanonicalJSONValue {
            var fields: [String: CanonicalJSONValue] = [
                "key": .string(value.key.uuidString), "tick": .decimalString(value.tick),
                "change": .array(value.change.map(CanonicalJSONValue.double))
            ]
            if let slope = value.slope { fields["slope"] = .array(slope.map(CanonicalJSONValue.double)) }
            return .object(fields)
        }
        return .object([
            "rig": .string(heel.rig.uuidString), "foot": .string(heel.foot.uuidString), "goal": .string(heel.goal.uuidString),
            "ways": .array(heel.ways.map(shift)), "turns": .array(heel.turns.map(shift))
        ])
    }

    private static let heelKnownKeys: Set<String> = ["rig", "foot", "goal", "ways", "turns"]
    private static let shiftKnownKeys: Set<String> = ["key", "tick", "change", "slope"]

    private static func decodeHeels(_ raw: CanonicalJSONValue, member: String, lossless: inout Bool) throws -> [BlockHeel] {
        let invalid = StorageError.schemaValidationFailed(member: member, detail: "Invalid 'blockHeels'.")
        func numbers(_ raw: CanonicalJSONValue?) throws -> [Double] {
            guard let values = raw?.arrayValue, values.count == 3 || values.count == 4 else { throw invalid }
            return try values.map { guard let n = $0.doubleValue else { throw invalid }; return n }
        }
        func shift(_ raw: CanonicalJSONValue) throws -> BlockHeel.Shift {
            // The first revision used integer ticks. Never convert through Double.
            guard let fields = raw.objectValue,
                  let key = fields["key"]?.stringValue.flatMap(KeyID.init(uuidString:)),
                  let time = fields["tick"],
                  let tick = time.int64Value ?? time.stringValue.flatMap(CanonicalJSONValue.parseInt64DecimalString) else { throw invalid }
            if !fields.keys.allSatisfy(shiftKnownKeys.contains) { lossless = false }
            let slope = fields["slope"]
            return try BlockHeel.Shift(key: key, tick: tick, change: numbers(fields["change"]),
                                       slope: slope?.isNull == false ? numbers(slope) : nil)
        }
        guard let records = raw.arrayValue else { throw invalid }
        let heels = try records.map { record in
            guard let fields = record.objectValue,
                  let rig = fields["rig"]?.stringValue.flatMap(SkeletonID.init(uuidString:)),
                  let foot = fields["foot"]?.stringValue.flatMap(JointID.init(uuidString:)),
                  let goal = fields["goal"]?.stringValue.flatMap(ObjectID.init(uuidString:)),
                  let ways = fields["ways"]?.arrayValue, let turns = fields["turns"]?.arrayValue else { throw invalid }
            if !fields.keys.allSatisfy(heelKnownKeys.contains) { lossless = false }
            return try BlockHeel(rig: rig, foot: foot, goal: goal, ways: ways.map(shift), turns: turns.map(shift))
        }
        guard BlockHeel.areValid(heels) else { throw invalid }
        return heels
    }

    public static func encodeClip(
        _ clip: AnimationClip,
        unknownOptionalJSON: [String: Data] = [:],
        limits: StorageLimits = .default
    ) throws -> Data {
        let member = "clips/\(clip.id.uuidString).json"
        var channelValues: [CanonicalJSONValue] = []
        channelValues.reserveCapacity(clip.tracks.count)

        for track in clip.tracks {
            let propertyName: String
            var extraTargetFields: [String: CanonicalJSONValue] = [:]
            switch track.target {
            case .objectTranslation: propertyName = "translation"
            case .objectRotation: propertyName = "rotation"
            case .objectScale: propertyName = "scale"
            case .lightIntensity: propertyName = "lightIntensity"
            case .cameraFocalLength: propertyName = "cameraFocalLength"
            case .jointTranslation(_, let jointID):
                propertyName = "jointTranslation"
                extraTargetFields["targetJointID"] = .string(jointID.uuidString)
            case .jointRotation(_, let jointID):
                propertyName = "jointRotation"
                extraTargetFields["targetJointID"] = .string(jointID.uuidString)
            case .jointScale(_, let jointID):
                propertyName = "jointScale"
                extraTargetFields["targetJointID"] = .string(jointID.uuidString)
            case .shapeKeyWeight(_, let shapeKeyID):
                propertyName = "shapeKeyWeight"
                extraTargetFields["targetShapeKeyID"] = .string(shapeKeyID.uuidString)
            }

            let sortedKeys = track.keyframes.sorted { $0.tick < $1.tick }
            var keyValues: [CanonicalJSONValue] = []
            keyValues.reserveCapacity(sortedKeys.count)
            var lastTick: Int64?

            for key in sortedKeys {
                if let prev = lastTick, key.tick <= prev {
                    throw StorageError.schemaValidationFailed(
                        member: member,
                        detail: "Duplicate or out-of-order tick \(key.tick) in track \(track.id.uuidString)."
                    )
                }
                lastTick = key.tick

                guard key.value.matches(target: track.target), key.value.isFinite else {
                    throw StorageError.schemaValidationFailed(
                        member: member,
                        detail: "Invalid or non-finite keyframe value in track \(track.id.uuidString)."
                    )
                }

                var kObj: [String: CanonicalJSONValue] = [
                    "id": .string(key.id.uuidString),
                    "tick": .decimalString(key.tick),
                    "interpolation": .string(key.interpolation.rawValue)
                ]

                switch key.value {
                case .scalar(let s):
                    kObj["value"] = .double(s)
                    if let inT = key.inTangent?.first { kObj["inTangent"] = .double(inT) }
                    if let outT = key.outTangent?.first { kObj["outTangent"] = .double(outT) }
                case .vec3(let v):
                    kObj["value"] = .vec3(v)
                    if let inT = key.inTangent, inT.count == 3 {
                        kObj["inTangent"] = .array(inT.map { .double($0) })
                    }
                    if let outT = key.outTangent, outT.count == 3 {
                        kObj["outTangent"] = .array(outT.map { .double($0) })
                    }
                case .quat(let q):
                    if key.interpolation == .cubicHermite {
                        throw StorageError.schemaValidationFailed(
                            member: member,
                            detail: "Rotation track \(track.id.uuidString) only supports 'step' or 'linear' interpolation."
                        )
                    }
                    kObj["value"] = .quat(q)
                    // Tangents are metadata on step/linear keys. Their lengths are not unit rotations.
                    for (field, tangent) in [("inTangent", key.inTangent), ("outTangent", key.outTangent)] {
                        guard let tangent else { continue }
                        guard tangent.count == 4, tangent.allSatisfy(\.isFinite) else {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Expected four finite components for \(field).")
                        }
                        kObj[field] = .array(tangent.map(CanonicalJSONValue.double))
                    }
                }
                keyValues.append(.object(kObj))
            }

            var channelObj: [String: CanonicalJSONValue] = [
                "id": .string(track.id.uuidString),
                "targetObjectID": .string(track.target.objectID.uuidString),
                "property": .string(propertyName),
                "keys": .array(keyValues)
            ]
            if track.extrapolation != .constant {
                channelObj["extrapolation"] = .string(track.extrapolation.rawValue)
            }
            for (k, v) in extraTargetFields {
                channelObj[k] = v
            }
            channelValues.append(.object(channelObj))
        }

        var obj: [String: CanonicalJSONValue] = [
            "id": .string(clip.id.uuidString),
            "name": .string(clip.name.isEmpty ? "Clip" : clip.name),
            "ticksPerSecond": .int64(TimeClock.ticksPerSecond),
            "fps": .int64(Int64(clip.fps)),
            "startFrame": .int64(Int64(clip.startFrame)),
            "endFrame": .int64(Int64(clip.endFrame)),
            "terminalFrame": clip.terminalKeyFrame.map { .int64(Int64($0)) } ?? .null,
            "loop": .bool(true),
            "channels": .array(channelValues)
        ]

        let heels = clip.storedBlockHeels
        // A file that says something else could not be opened again.
        guard BlockHeel.areValid(heels) else { throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'blockHeels'.") }
        if !heels.isEmpty {
            obj["blockHeels"] = .array(heels.map(encodeHeel))
        }
        if let settings = clip.action {
            try clip.validateAction()
            let bytes = try JSONEncoder().encode(settings)
            obj["action"] = .object(try CanonicalJSONParser.parseObject(data: bytes, memberName: member, limits: limits))
        }
        try mergeUnknownKeys(prefix: "clip:\(clip.id.uuidString):", from: unknownOptionalJSON, into: &obj, limits: limits)
        return try CanonicalJSONEncoder.encode(.object(obj), memberName: member, limits: limits)
    }

    public static func decodeClip(
        from dict: [String: CanonicalJSONValue],
        expectedID: ClipID,
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default
    ) throws -> (clip: AnimationClip, losslessUnknowns: Bool) {
        let member = "clips/\(expectedID.uuidString).json"

        guard let idStr = dict["id"]?.stringValue, let id = ClipID(uuidString: idStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid clip UUID 'id'.")
        }
        guard id == expectedID else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Clip id \(id.uuidString) does not match filename \(expectedID.uuidString).")
        }
        guard let name = dict["name"]?.stringValue, !name.isEmpty else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing clip 'name'.")
        }
        guard let tps = dict["ticksPerSecond"]?.int64Value, tps == TimeClock.ticksPerSecond else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported ticksPerSecond (expected \(TimeClock.ticksPerSecond)).")
        }
        guard let fps = dict["fps"]?.intValue, (TimeClock.minFPS...TimeClock.maxFPS).contains(fps) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid clip 'fps' (must be 1...120).")
        }
        guard let startFrame = dict["startFrame"]?.intValue,
              let endFrame = dict["endFrame"]?.intValue,
              endFrame >= startFrame else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid clip frame range.")
        }

        let terminalFrame: Int?
        if let tfVal = dict["terminalFrame"], !tfVal.isNull {
            guard let tf = tfVal.intValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid integer 'terminalFrame'.")
            }
            terminalFrame = tf
        } else {
            terminalFrame = nil
        }

        guard let channelsArr = dict["channels"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing array 'channels'.")
        }

        var tracks: [AnimationTrack] = []
        tracks.reserveCapacity(channelsArr.count)
        // Only the clip itself can carry unknown fields through a save.
        var channelsLossless = true
        var seenTrackIDs = Set<TrackID>()

        for (cIdx, cVal) in channelsArr.enumerated() {
            guard let cObj = cVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(cIdx) must be an object.")
            }
            channelsLossless = channelsLossless && cObj.keys.allSatisfy(channelKnownKeys.contains)
            guard let trackIDStr = cObj["id"]?.stringValue, let trackID = TrackID(uuidString: trackIDStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(cIdx) missing valid UUID 'id'.")
            }
            guard seenTrackIDs.insert(trackID).inserted else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Duplicate channel id \(trackID.uuidString).")
            }
            guard let targetObjStr = cObj["targetObjectID"]?.stringValue, let targetObjID = ObjectID(uuidString: targetObjStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing valid 'targetObjectID'.")
            }
            guard let propStr = cObj["property"]?.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing 'property'.")
            }

            let target: TrackTarget
            switch propStr {
            case "translation": target = .objectTranslation(targetObjID)
            case "rotation": target = .objectRotation(targetObjID)
            case "scale": target = .objectScale(targetObjID)
            case "lightIntensity": target = .lightIntensity(targetObjID)
            case "cameraFocalLength": target = .cameraFocalLength(targetObjID)
            case "jointTranslation":
                guard let jidStr = cObj["targetJointID"]?.stringValue,
                      let jointID = JointID(uuidString: jidStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing valid 'targetJointID'.")
                }
                target = .jointTranslation(SkeletonID(rawValue: targetObjID.rawValue), jointID)
            case "jointRotation":
                guard let jidStr = cObj["targetJointID"]?.stringValue,
                      let jointID = JointID(uuidString: jidStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing valid 'targetJointID'.")
                }
                target = .jointRotation(SkeletonID(rawValue: targetObjID.rawValue), jointID)
            case "jointScale":
                guard let jointID = cObj["targetJointID"]?.stringValue.flatMap(JointID.init(uuidString:)) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing valid 'targetJointID'.")
                }
                target = .jointScale(SkeletonID(rawValue: targetObjID.rawValue), jointID)
            case "shapeKeyWeight":
                guard let skidStr = cObj["targetShapeKeyID"]?.stringValue,
                      let shapeKeyID = ShapeKeyID(uuidString: skidStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing valid 'targetShapeKeyID'.")
                }
                target = .shapeKeyWeight(targetObjID, shapeKeyID)
            default:
                throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported channel property '\(propStr)'.")
            }

            guard let keysArr = cObj["keys"]?.arrayValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Channel \(trackID.uuidString) missing 'keys' array.")
            }

            var keyframes: [Keyframe] = []
            keyframes.reserveCapacity(keysArr.count)
            var lastTick: Int64?

            for (kIdx, kVal) in keysArr.enumerated() {
                guard let kObj = kVal.objectValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Key \(kIdx) in channel \(trackID.uuidString) must be an object.")
                }
                channelsLossless = channelsLossless && kObj.keys.allSatisfy(keyframeKnownKeys.contains)
                guard let tickStr = kObj["tick"]?.stringValue,
                      let tick = CanonicalJSONValue.parseInt64DecimalString(tickStr) else {
                    throw StorageError.schemaValidationFailed(
                        member: member,
                        detail: "Key \(kIdx) in channel \(trackID.uuidString) must encode Int64 'tick' as a canonical decimal string."
                    )
                }
                if let prev = lastTick, tick <= prev {
                    throw StorageError.schemaValidationFailed(
                        member: member,
                        detail: "Key ticks in channel \(trackID.uuidString) must be strictly ascending."
                    )
                }
                lastTick = tick

                guard let interpStr = kObj["interpolation"]?.stringValue,
                      let interp = InterpolationMode(rawValue: interpStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid interpolation in channel \(trackID.uuidString).")
                }

                let keyID: KeyID
                if let kidStr = kObj["id"]?.stringValue, let parsedKID = KeyID(uuidString: kidStr) {
                    keyID = parsedKID
                } else {
                    keyID = deterministicKeyID(trackID: trackID, tick: tick)
                }

                guard let rawValue = kObj["value"] else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Key \(kIdx) missing 'value'.")
                }

                let value: KeyframeValue
                var inTangent: [Double]?
                var outTangent: [Double]?

                switch target {
                case .objectTranslation, .objectScale, .jointTranslation, .jointScale:
                    let v = try rawValue.asVec3(member: member, path: "$.channels[\(cIdx)].keys[\(kIdx)].value")
                    value = .vec3(v)
                    if let tIn = kObj["inTangent"], !tIn.isNull {
                        let tv = try tIn.asVec3(member: member, path: "$.channels[\(cIdx)].keys[\(kIdx)].inTangent")
                        inTangent = [tv.x, tv.y, tv.z]
                    }
                    if let tOut = kObj["outTangent"], !tOut.isNull {
                        let tv = try tOut.asVec3(member: member, path: "$.channels[\(cIdx)].keys[\(kIdx)].outTangent")
                        outTangent = [tv.x, tv.y, tv.z]
                    }
                case .objectRotation, .jointRotation:
                    if interp == .cubicHermite {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Rotation tracks do not support cubicHermite interpolation.")
                    }
                    let q = try rawValue.asQuat(member: member, path: "$.channels[\(cIdx)].keys[\(kIdx)].value")
                    guard q.isFinite && q.length > 1e-12 else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid quaternion keyframe in channel \(trackID.uuidString).")
                    }
                    value = .quat(q)
                    func rotationTangent(_ field: String) throws -> [Double]? {
                        guard let raw = kObj[field], !raw.isNull else { return nil }
                        let v = try raw.asVec4(member: member, path: "$.channels[\(cIdx)].keys[\(kIdx)].\(field)")
                        return [v.x, v.y, v.z, v.w]
                    }
                    inTangent = try rotationTangent("inTangent")
                    outTangent = try rotationTangent("outTangent")
                case .lightIntensity, .cameraFocalLength, .shapeKeyWeight:
                    guard let s = rawValue.doubleValue else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite scalar value at key \(kIdx).")
                    }
                    value = .scalar(s)
                    if let tIn = kObj["inTangent"], !tIn.isNull {
                        guard let v = tIn.doubleValue else {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite scalar inTangent.")
                        }
                        inTangent = [v]
                    }
                    if let tOut = kObj["outTangent"], !tOut.isNull {
                        guard let v = tOut.doubleValue else {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite scalar outTangent.")
                        }
                        outTangent = [v]
                    }
                }

                keyframes.append(Keyframe(
                    id: keyID,
                    tick: tick,
                    value: value,
                    interpolation: interp,
                    inTangent: inTangent,
                    outTangent: outTangent
                ))
            }

            var extrap = TrackExtrapolation.constant
            if let stored = cObj["extrapolation"], !stored.isNull {
                guard let known = stored.stringValue.flatMap(TrackExtrapolation.init(rawValue:)),
                      known.worksOnRotation || target.expectedComponentCount != 4 else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported extrapolation in channel \(trackID.uuidString).")
                }
                extrap = known
            }
            tracks.append(AnimationTrack(id: trackID, target: target, keyframes: keyframes, extrapolation: extrap))
        }

        var lossless = captureUnknownKeys(
            from: dict,
            knownKeys: clipKnownKeys,
            prefix: "clip:\(id.uuidString):",
            into: &unknownOptionalJSON,
            limits: limits
        ) && channelsLossless

        var clip = AnimationClip(
            id: id,
            name: name,
            fps: fps,
            startFrame: startFrame,
            endFrame: endFrame,
            terminalKeyFrame: terminalFrame,
            tracks: tracks
        )
        if let stored = dict["blockHeels"], !stored.isNull {
            clip.setBlockHeels(try decodeHeels(stored, member: member, lossless: &lossless))
        }
        if let raw = dict["action"] {
            let bytes = try CanonicalJSONEncoder.encode(raw, memberName: member, limits: limits)
            let settings = try JSONDecoder().decode(ActionSettings.self, from: bytes)
            clip.action = settings
            try clip.validateAction()
            let parsed = try CanonicalJSONParser.parseObject(data: JSONEncoder().encode(settings),
                                                              memberName: member, limits: limits)
            let roundtrip = try CanonicalJSONEncoder.encode(.object(parsed), memberName: member, limits: limits)
            return (clip, lossless && roundtrip == bytes)
        }
        return (clip, lossless)
    }

    // MARK: - Scene Codec (`scene.json`)

    private static let sceneKnownKeys: Set<String> = [
        "textBlocks", "referencePictures", "palettes", "nodeGroups", "keySets", "assets", "drawing", "tracking", "sequenceTimeline", "physics", "meshMotions", "meshCaches", "volumeBakes", "shatterGroups",
        "name", "displayUnit", "activeCameraID", "activeClipID",
        "rootCollectionID", "collections", "objects", "sceneLayout", "libraryLinks", "cadBinding", "grooms", "compositeGraph", "propertyAnimation", "shaderAOVs", "filmColor", "calibratedLighting", "realisticSurfaces",
        "environment", "resources", "geometrySources", "sculpts"
    ]

    private static let collectionKnownKeys: Set<String> = [
        "id", "name", "parentCollectionID", "childCollectionIDs",
        "objectIDs", "viewportVisible", "renderEnabled", "locked"
    ]

    private static let objectKnownKeys: Set<String> = [
        "id", "name", "kind", "collectionID", "parentID", "childOrder",
        "transform", "viewportVisible", "renderEnabled", "locked",
        "meshID", "materialSlots", "modifiers", "skinBinding", "shapeKeys", "faceControls", "blinking",
        "geometryGraph", "camera", "light", "constraints", "gameAsset", "surfaceWear", "physics", "volume", "vertexGroups", "particles", "forceField", "hair", "garment", "strap", "importSource", "figure", "ruffle", "gameSet"
    ]

    private static let environmentKnownKeys: Set<String> = [
        "preset", "backgroundColor", "ambientIntensity",
        "exposureStops", "studioPreviewOverride",
        "hdriImageID", "hdriRotationDegrees", "hdriBackgroundBlur", "hdriVisibleInBackground",
        "postProcess", "atmosphere", "sunSky", "softAurora", "waterLight", "sunShafts", "fullSkyLight", "weather"
    ]

    public static func encodeScene(
        from snapshot: DocumentSnapshot,
        limits: StorageLimits = .default
    ) throws -> Data {
        try sceneMember(from: snapshot, limits: limits).data
    }

    /// Both saves and checkpoints declare the representation actually written.
    static func encodeScene(from snapshot: DocumentSnapshot, limits: StorageLimits,
                            requirements: inout PackageFeature.Requirements) throws -> Data {
        let member = try sceneMember(from: snapshot, limits: limits)
        if member.indexedStandalone || member.shortIDs {
            requirements = try PackageFeature.requirements(for: snapshot, limits: limits,
                standaloneIndexedShapes: member.indexedStandalone, compactShapeIDs: member.shortIDs)
        }
        return member.data
    }

    /// Keep explicit records and the older reader requirement whenever they fit.
    /// Retry only a scene byte overflow, with exactly the same resource limits.
    private static func sceneMember(from snapshot: DocumentSnapshot, limits: StorageLimits) throws
        -> (data: Data, indexedStandalone: Bool, shortIDs: Bool) {
        var standalone = false
        do {
            do {
                return (try encodeScene(from: snapshot, limits: limits, indexStandalone: false), false, false)
            } catch StorageError.limitExceeded("jsonMemberBytes", _, _, "scene.json")
                where IndexedShapeDeltas.hasStandaloneCandidate(in: snapshot) {
                try Task.checkCancellation()
                standalone = true
                return (try encodeScene(from: snapshot, limits: limits, indexStandalone: true), true, false)
            }
        } catch StorageError.limitExceeded("jsonMemberBytes", _, _, "scene.json")
            where IndexedShapeDeltas.hasBoundCandidate(in: snapshot) {
            try Task.checkCancellation()
            return (try encodeScene(from: snapshot, limits: limits, indexStandalone: standalone,
                                    shortenIDs: true), standalone, true)
        }
    }

    private static func encodeScene(from snapshot: DocumentSnapshot, limits: StorageLimits,
                                    indexStandalone: Bool, shortenIDs: Bool = false) throws -> Data {
        let member = "scene.json"
        try validateSceneHierarchy(
            collections: snapshot.collections,
            objects: snapshot.objects,
            limits: limits
        )

        // Emit collections in deterministic authored tree order (root first, then childCollectionIDs recursively).
        var orderedCollections: [CollectionNode] = []
        var visitedCollections = Set<CollectionID>()
        func visitCollection(_ cid: CollectionID) {
            guard visitedCollections.insert(cid).inserted, let node = snapshot.collections[cid] else { return }
            orderedCollections.append(node)
            for child in node.childCollectionIDs {
                visitCollection(child)
            }
        }
        visitCollection(snapshot.rootCollectionID)
        for cid in snapshot.collections.keys.sorted() {
            visitCollection(cid)
        }

        let collectionValues: [CanonicalJSONValue] = try orderedCollections.map { c in
            var cObj: [String: CanonicalJSONValue] = [
                "id": .string(c.id.uuidString),
                "name": .string(c.name.isEmpty ? "Collection" : c.name),
                "parentCollectionID": c.parentID.map { .string($0.uuidString) } ?? .null,
                "childCollectionIDs": .array(c.childCollectionIDs.map { .string($0.uuidString) }),
                "objectIDs": .array(c.objectIDs.map { .string($0.uuidString) }),
                "viewportVisible": .bool(c.viewportVisible),
                "renderEnabled": .bool(c.renderVisible),
                "locked": .bool(c.locked)
            ]
            try mergeUnknownKeys(prefix: "scene.collection:\(c.id.uuidString):", from: snapshot.unknownOptionalJSON, into: &cObj, limits: limits)
            return .object(cObj)
        }

        // Emit objects in authored `objectOrder` (plus any stray objects sorted by ID).
        var orderedObjectIDs: [ObjectID] = []
        var seenObj = Set<ObjectID>()
        for oid in snapshot.objectOrder where snapshot.objects[oid] != nil {
            if seenObj.insert(oid).inserted {
                orderedObjectIDs.append(oid)
            }
        }
        for oid in snapshot.objects.keys.sorted() {
            if seenObj.insert(oid).inserted {
                orderedObjectIDs.append(oid)
            }
        }

        let objectValues: [CanonicalJSONValue] = try orderedObjectIDs.map { oid in
            let o = snapshot.objects[oid]!
            do {
                try o.transform.validate()
            } catch {
                throw StorageError.schemaValidationFailed(
                    member: member,
                    detail: "Object '\(o.name)' (\(o.id.uuidString)) has invalid transform: \(error.localizedDescription)"
                )
            }

            var transform: [String: CanonicalJSONValue] = [
                "translation": .vec3(o.transform.translation),
                "rotation": .quat(o.transform.rotation),
                "scale": .vec3(o.transform.scale)
            ]
            try mergeUnknownKeys(prefix: "scene.transform:\(oid.uuidString):", from: snapshot.unknownOptionalJSON,
                                 into: &transform, limits: limits)
            var oObj: [String: CanonicalJSONValue] = [
                "id": .string(o.id.uuidString),
                "name": .string(o.name.isEmpty ? "Object" : o.name),
                "collectionID": .string(o.collectionID.uuidString),
                "parentID": o.parentID.map { .string($0.uuidString) } ?? .null,
                "childOrder": .int64(Int64(o.childOrder)),
                "transform": .object(transform),
                "viewportVisible": .bool(o.viewportVisible),
                "renderEnabled": .bool(o.renderVisible),
                "locked": .bool(o.locked)
            ]
            if !o.constraints.isEmpty {
                oObj["constraints"] = .array(o.constraints.map { encodeConstraint($0) })
            }
            if let spec = o.gameAsset {
                oObj["gameAsset"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(spec), memberName: member, limits: limits)
            }
            if let wear = o.surfaceWear {
                oObj["surfaceWear"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(wear), memberName: member, limits: limits)
            }
            if let physics = o.physics { oObj["physics"] = try encodePhysics(physics, member: member, limits: limits) }
            if let particles = o.particles { oObj["particles"] = try encodeEffect(particles, member: member, limits: limits) }
            if let force = o.forceField { oObj["forceField"] = try encodeEffect(force, member: member, limits: limits) }
            if let hair = o.hair { oObj["hair"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(hair), memberName: member, limits: limits) }
            if let figure = o.figure { oObj["figure"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(figure), memberName: member, limits: limits) }
            if let piece = o.gameSet { oObj["gameSet"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(piece), memberName: member, limits: limits) }
            if let garment = o.garment { oObj["garment"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(garment), memberName: member, limits: limits) }
            if let strap = o.strap { oObj["strap"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(strap), memberName: member, limits: limits) }
            if let ruffle = o.ruffle { oObj["ruffle"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(ruffle), memberName: member, limits: limits) }
            if let source = o.importSource { oObj["importSource"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(source), memberName: member, limits: limits) }
            if let volume = o.volume { oObj["volume"] = try encodePhysics(volume, member: member, limits: limits) }

            switch o.kind {
            case .empty:
                oObj["kind"] = .string("empty")
            case .mesh(let m):
                oObj["kind"] = .string("mesh")
                oObj["meshID"] = .string(m.meshID.uuidString)
                oObj["materialSlots"] = .array(m.materialSlots.map { $0.map { .string($0.uuidString) } ?? .null })
                oObj["modifiers"] = .array(try m.modifiers.map { try encodeModifier($0) })
                if let skinBinding = m.skinBinding {
                    oObj["skinBinding"] = encodeSkinBinding(skinBinding)
                }
                if !m.shapeKeys.isEmpty {
                    oObj["shapeKeys"] = .array(m.shapeKeys.map { encodeShapeKey($0, allowIndexing: indexStandalone || m.skinBinding != nil,
                        shortenIDs: shortenIDs && m.skinBinding != nil) })
                }
                if !m.faceControls.isEmpty {
                    oObj["faceControls"] = .array(m.faceControls.map(\.packed))
                }
                if let blinking = m.blinking { oObj["blinking"] = blinking.packed }
                if !m.vertexGroups.isEmpty { oObj["vertexGroups"] = .array(m.vertexGroups.map(encodeVertexGroup)) }
                if let geometryGraph = m.geometryGraph {
                    oObj["geometryGraph"] = try encodeGeometryNodeGraph(geometryGraph, limits: limits)
                }
            case .camera(let cam):
                oObj["kind"] = .string("camera")
                var camObj: [String: CanonicalJSONValue] = [
                    "sensorWidthMM": .double(cam.optics.sensorWidthMM),
                    "nearClip": .double(cam.nearClip),
                    "farClip": .double(cam.farClip),
                    "showSafeFrame": .bool(cam.showSafeFrame),
                    "lockToView": .bool(cam.lockedToView)
                ]
                switch cam.projection {
                case .perspective(let fl):
                    camObj["projection"] = .string("perspective")
                    camObj["focalLengthMM"] = .double(fl)
                    camObj["orthographicWidth"] = .double(10.0)
                case .orthographic(let w):
                    camObj["projection"] = .string("orthographic")
                    camObj["focalLengthMM"] = .double(36.0)
                    camObj["orthographicWidth"] = .double(w)
                }
                if cam.optics != .standard { camObj["optics"] = encodeOptics(cam.optics) }
                if cam.viewfinder != .standard { camObj["viewfinder"] = encodeViewfinder(cam.viewfinder) }
                oObj["camera"] = .object(camObj)
            case .light(let light):
                oObj["kind"] = .string("light")
                var lObj: [String: CanonicalJSONValue] = [
                    "color": .vec3(light.color),
                    "intensity": .double(light.intensity),
                    "range": light.range.map { .double($0) } ?? .null,
                    "castsShadow": .bool(light.castsShadows)
                ]
                if light.shaping != .standard { lObj["shaping"] = encodeLightShaping(light.shaping) }
                switch light.kind {
                case .directional:
                    lObj["lightType"] = .string("directional")
                case .point:
                    lObj["lightType"] = .string("point")
                case .spot(let inner, let outer):
                    lObj["lightType"] = .string("spot")
                    lObj["innerConeAngleDegrees"] = .double(inner)
                    lObj["outerConeAngleDegrees"] = .double(outer)
                case .area(let width, let height):
                    lObj["lightType"] = .string("area")
                    lObj["areaWidth"] = .double(width)
                    lObj["areaHeight"] = .double(height)
                }
                oObj["light"] = .object(lObj)
            }

            // A setting that is missing in that list would be read twice: once as itself and once as something unknown, and the old copy could come back.
            assert(oObj.keys.allSatisfy(objectKnownKeys.contains), "Add these to objectKnownKeys: \(oObj.keys.filter { !objectKnownKeys.contains($0) })")
            try mergeUnknownKeys(prefix: "scene.object:\(o.id.uuidString):", from: snapshot.unknownOptionalJSON, into: &oObj, limits: limits)
            return .object(oObj)
        }

        var envObj: [String: CanonicalJSONValue] = [
            "preset": .string(snapshot.environment.preset.rawValue),
            "backgroundColor": .vec3(snapshot.environment.backgroundColor),
            "ambientIntensity": .double(snapshot.environment.ambientIntensity),
            "exposureStops": .double(snapshot.environment.exposureStops),
            "studioPreviewOverride": .bool(snapshot.environment.studioPreviewOverride)
        ]
        // Optional HDRI environment fields: emit ONLY when non-default so v1.0 scenes keep identical SHA-256 hashes.
        if let hdriID = snapshot.environment.hdriImageID {
            envObj["hdriImageID"] = .string(hdriID.uuidString)
        }
        if abs(snapshot.environment.hdriRotationDegrees - 0.0) > 1e-12 {
            envObj["hdriRotationDegrees"] = .double(snapshot.environment.hdriRotationDegrees)
        }
        if abs(snapshot.environment.hdriBackgroundBlur - 0.15) > 1e-12 {
            envObj["hdriBackgroundBlur"] = .double(snapshot.environment.hdriBackgroundBlur)
        }
        if snapshot.environment.hdriVisibleInBackground {
            envObj["hdriVisibleInBackground"] = .bool(true)
        }
        if snapshot.environment.postProcess != PostProcessSettings() {
            let pp = snapshot.environment.postProcess
            var ppDict: [String: CanonicalJSONValue] = [
                "ssaoEnabled": .bool(pp.ssaoEnabled),
                "ssaoIntensity": .double(pp.ssaoIntensity),
                "ssaoRadius": .double(pp.ssaoRadius),
                "bloomEnabled": .bool(pp.bloomEnabled),
                "bloomThreshold": .double(pp.bloomThreshold),
                "bloomIntensity": .double(pp.bloomIntensity),
                "fxaaEnabled": .bool(pp.fxaaEnabled),
                "vignetteIntensity": .double(pp.vignetteIntensity)
            ]
            // Left out where it says what a file without it means: the old way with the effect on, the new way otherwise.
            if pp.ssaoSurroundingsOnly == pp.ssaoEnabled {
                ppDict["ssaoSurroundingsOnly"] = .bool(pp.ssaoSurroundingsOnly)
            }
            if pp.bloomSpread > 1e-5 {
                ppDict["bloomSpread"] = .double(pp.bloomSpread)
            }
            if pp.toneMapper != .aces {
                ppDict["toneMapper"] = .string(pp.toneMapper.rawValue)
            }
            if pp.anamorphicGlare > 1e-5 {
                ppDict["anamorphicGlare"] = .double(pp.anamorphicGlare)
            }
            if pp.chromaticAberration > 1e-5 {
                ppDict["chromaticAberration"] = .double(pp.chromaticAberration)
            }
            if pp.colorLook != .neutral {
                ppDict["colorLook"] = .string(pp.colorLook.rawValue)
            }
            if pp.filmGrain > 1e-5 {
                ppDict["filmGrain"] = .double(pp.filmGrain)
            }
            envObj["postProcess"] = .object(ppDict)
        }
        if snapshot.environment.atmosphere != AtmosphereSettings() {
            envObj["atmosphere"] = encodeHaze(snapshot.environment.atmosphere)
        }
        if let sky = snapshot.environment.sunSky { envObj["sunSky"] = encodeSunSky(sky) }
        if snapshot.environment.softAurora { envObj["softAurora"] = .bool(true) }
        if snapshot.environment.waterLight != 0 { envObj["waterLight"] = .double(snapshot.environment.waterLight) }
        if snapshot.environment.fullSkyLight { envObj["fullSkyLight"] = .bool(true) }
        if snapshot.environment.sunShafts != 0 { envObj["sunShafts"] = .double(snapshot.environment.sunShafts) }
        if let weather = snapshot.environment.weather { envObj["weather"] = encodeWeather(weather) }
        try mergeUnknownKeys(prefix: "scene.environment:", from: snapshot.unknownOptionalJSON, into: &envObj, limits: limits)

        // Resource index sorted deterministically by ID / (sha256, id)
        var meshNamesObj: [String: CanonicalJSONValue] = [:]
        for mid in snapshot.meshNames.keys.sorted() {
            if let nm = snapshot.meshNames[mid] {
                meshNamesObj[mid.uuidString] = .string(nm)
            }
        }

        let sortedImages = snapshot.images.values.sorted {
            if $0.sha256 != $1.sha256 { return $0.sha256 < $1.sha256 }
            return $0.id < $1.id
        }
        let imageResourceValues: [CanonicalJSONValue] = sortedImages.map { img in
            .object([
                "id": .string(img.id.uuidString),
                "sha256": .string(img.sha256),
                "extension": .string(img.format.fileExtension),
                "displayName": .string(img.name)
            ])
        }

        var resourcesObj: [String: CanonicalJSONValue] = [
            "meshIDs": .array(snapshot.meshes.keys.sorted().map { .string($0.uuidString) }),
            "materialIDs": .array(snapshot.materials.keys.sorted().map { .string($0.uuidString) }),
            "clipIDs": .array(snapshot.clips.keys.sorted().map { .string($0.uuidString) }),
            "imageResources": .array(imageResourceValues)
        ]
        if !meshNamesObj.isEmpty {
            resourcesObj["meshNames"] = .object(meshNamesObj)
        }
        if !snapshot.skeletons.isEmpty {
            resourcesObj["skeletonIDs"] = .array(snapshot.skeletons.keys.sorted().map { .string($0.uuidString) })
        }

        try mergeUnknownKeys(prefix: "scene.resources:", from: snapshot.unknownOptionalJSON,
                             into: &resourcesObj, limits: limits)
        var sceneObj: [String: CanonicalJSONValue] = [
            "name": .string(snapshot.name.isEmpty ? "Untitled" : snapshot.name),
            "displayUnit": .string(snapshot.displayUnit.rawValue),
            "activeCameraID": snapshot.renderSettings.activeCameraID.map { .string($0.uuidString) } ?? .null,
            "activeClipID": snapshot.renderSettings.activeClipID.map { .string($0.uuidString) } ?? .null,
            "rootCollectionID": .string(snapshot.rootCollectionID.uuidString),
            "collections": .array(collectionValues),
            "objects": .array(objectValues),
            "environment": .object(envObj),
            "resources": .object(resourcesObj)
        ]

        if !snapshot.sculpts.isEmpty {
            try snapshot.validateSculpts()
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let entries = try snapshot.sculpts.keys.sorted().map { id -> CanonicalJSONValue in
                let bytes = try encoder.encode(snapshot.sculpts[id]!.record)
                let record = try CanonicalJSONParser.parseObject(data: bytes, memberName: member, limits: limits)
                return .object(["meshID": .string(id.uuidString), "record": .object(record)])
            }
            sceneObj["sculpts"] = .array(entries)
        }
        if !snapshot.geometrySources.isEmpty {
            sceneObj["geometrySources"] = try encodeGeometrySources(snapshot, limits: limits)
        }
        if !snapshot.shaderAOVs.isEmpty {
            sceneObj["shaderAOVs"] = try CanonicalJSONParser.parse(
                data: JSONEncoder().encode(snapshot.shaderAOVs), memberName: member, limits: limits)
        }
        if snapshot.calibratedLighting { sceneObj["calibratedLighting"] = .bool(true) }
        if snapshot.realisticSurfaces { sceneObj["realisticSurfaces"] = .bool(true) }
        if !snapshot.textBlocks.isEmpty {
            try TextBlock.validate(snapshot.textBlocks)
            sceneObj["textBlocks"] = .array(snapshot.textBlocks.map { text in
                .object(["id": .string(text.id.uuidString.lowercased()), "name": .string(text.name),
                         "language": .string(text.language.rawValue), "body": .string(text.body)])
            })
        }
        if !snapshot.referencePictures.isEmpty {
            try ReferencePicture.validate(snapshot.referencePictures, images: snapshot.images)
            sceneObj["referencePictures"] = encodeReferencePictures(snapshot.referencePictures)
        }
        if !snapshot.palettes.isEmpty {
            try ProjectPalette.validate(snapshot.palettes)
            sceneObj["palettes"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(snapshot.palettes), memberName: member, limits: limits)
        }
        if !snapshot.keySets.isEmpty {
            try KeySet.validate(snapshot.keySets)
            sceneObj["keySets"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(snapshot.keySets), memberName: member, limits: limits)
        }
        if !snapshot.nodeGroups.isEmpty {
            sceneObj["nodeGroups"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(snapshot.nodeGroups), memberName: member, limits: limits)
        }
        if !snapshot.assets.isEmpty {
            try snapshot.validateAssets()
            sceneObj["assets"] = encodeAssets(snapshot)
        }
        if let physics = snapshot.physics { sceneObj["physics"] = try encodePhysics(physics, member: member, limits: limits) }
        if !snapshot.meshCaches.isEmpty { sceneObj["meshCaches"] = try encodeMeshCaches(snapshot.meshCaches, member: member, limits: limits) }
        if !snapshot.meshMotions.isEmpty { sceneObj["meshMotions"] = encodeMotionIndex(snapshot.meshMotions) }
        if !snapshot.shatterGroups.isEmpty { sceneObj["shatterGroups"] = try encodeEffect(snapshot.shatterGroups, member: member, limits: limits) }
        if !snapshot.volumeBakes.isEmpty { sceneObj["volumeBakes"] = encodeVolumeIndex(snapshot.volumeBakes) }
        if let drawing = snapshot.drawing {
            sceneObj["drawing"] = .object(try CanonicalJSONParser.parseObject(
                data: drawing.encoded(), memberName: member, limits: limits))
        }
        if let film = snapshot.filmColor {
            sceneObj["filmColor"] = .object(try CanonicalJSONParser.parseObject(
                data: film.encoded(), memberName: member, limits: limits))
        }
        if let graph = snapshot.compositeGraph {
            sceneObj["compositeGraph"] = .object(try CanonicalJSONParser.parseObject(
                data: graph.encoded(), memberName: member, limits: limits))
        }
        if let animation = snapshot.propertyAnimation {
            try animation.validate(in: snapshot)
            sceneObj["propertyAnimation"] = .object(try CanonicalJSONParser.parseObject(
                data: animation.encoded(), memberName: member, limits: limits))
        }
        if let tracking = snapshot.tracking {
            sceneObj["tracking"] = .object(try CanonicalJSONParser.parseObject(
                data: tracking.encoded(), memberName: member, limits: limits))
        }
        if !snapshot.grooms.isEmpty {
            sceneObj["grooms"] = .array(try snapshot.grooms.keys.sorted().map { host in
                guard snapshot.objects[host]?.kind.meshData != nil, let groom = snapshot.grooms[host] else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Missing groom emitter.")
                }
                return .object(["hostID": .string(host.uuidString), "data": .string(groom.encoded().base64EncodedString())])
            })
        }
        if let binding = snapshot.cadBinding {
            try snapshot.validateCADBinding()
            sceneObj["cadBinding"] = .object(try CanonicalJSONParser.parseObject(
                data: binding.encoded(), memberName: member, limits: limits))
        }
        if !snapshot.libraryLinks.isEmpty {
            try snapshot.validateLibraryLinks()
            sceneObj["libraryLinks"] = .array(try snapshot.libraryLinks.map { link in
                .object(try CanonicalJSONParser.parseObject(data:link.encoded(),memberName:member,limits:limits))
            })
        }
        if let layout = snapshot.sceneLayout {
            try layout.validate(collections: snapshot.collections, objects: snapshot.objects)
            sceneObj["sceneLayout"] = .object(try CanonicalJSONParser.parseObject(
                data: layout.encoded(), memberName: member, limits: limits))
        }
        if let timeline = snapshot.sequenceTimeline {
            sceneObj["sequenceTimeline"] = .object(try CanonicalJSONParser.parseObject(
                data: timeline.encoded(), memberName: member, limits: limits))
        }
        try mergeUnknownKeys(prefix: "scene:", from: snapshot.unknownOptionalJSON, into: &sceneObj, limits: limits)
        return try CanonicalJSONEncoder.encode(.object(sceneObj), memberName: member, limits: limits)
    }

    internal struct DecodedScenePayload {
        let sequenceTimeline: SequenceTimeline?
        let name: String
        let displayUnit: LengthUnit
        let activeCameraID: ObjectID?
        let activeClipID: ClipID?
        let rootCollectionID: CollectionID
        let sceneLayout: SceneLayout?
        let textBlocks: [TextBlock]
        let referencePictures: [ReferencePicture]
        let palettes: [ProjectPalette]
        let keySets: [KeySet]
        let nodeGroups: [GeometryNodeGroup]
        let assets: [AssetMark]
        let libraryLinks: [LibraryLink]
        let cadBinding: CADBinding?
        let drawing: DrawingProject?
        let filmColor: FilmColorConfiguration?
        let shaderAOVs: [ShaderAOV]
        let calibratedLighting: Bool
        let realisticSurfaces: Bool
        let compositeGraph: CompositeGraph?
        let propertyAnimation: PropertyAnimation?
        let tracking: TrackingProject?
        let grooms: [ObjectID: GroomResource]
        let collections: [CollectionID: CollectionNode]
        let objects: [ObjectID: SceneObject]
        let objectOrder: [ObjectID]
        let environment: EnvironmentSettings
        let meshNames: [MeshID: String]
        let sculptRecords: [MeshID: MultiresSculpt.Record]
        let geometrySources: [MeshID: GeometrySource]
        let declaredMeshIDs: [MeshID]
        let declaredMaterialIDs: [MaterialID]
        let declaredClipIDs: [ClipID]
        let imageDescriptors: [ImageResourceDescriptor]
        let physics: ScenePhysics?
        let shatterGroups: [ShatterGroup]
        /// The digest of each stored mesh motion.
        let motionDigests: [ObjectID: String]
        let meshCacheRecords: [ObjectID: MeshCacheRecord]
        /// The digest of each stored bake of smoke or fire.
        let volumeDigests: [ObjectID: String]
        let losslessUnknowns: Bool
    }

    internal static func decodeScene(
        from dict: [String: CanonicalJSONValue],
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default,
        rigidWeightsDeclared: Bool = false,
        indexedShapesDeclared: Bool = false,
        standaloneIndexedShapesDeclared: Bool = false,
        compactShapeIDsDeclared: Bool = false
    ) throws -> DecodedScenePayload {
        var decodedCompactIDs = false
        var decodedRigidWeight = false, decodedIndexedShape = false, decodedStandaloneIndexedShape = false
        let member = "scene.json"
        var lossless = true

        guard let name = dict["name"]?.stringValue, !name.isEmpty else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing scene 'name'.")
        }
        guard let unitStr = dict["displayUnit"]?.stringValue, let displayUnit = LengthUnit(rawValue: unitStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid or missing 'displayUnit'.")
        }

        let activeCameraID: ObjectID? = try decodeNullableEntityID(dict["activeCameraID"], key: "activeCameraID", member: member)
        let activeClipID: ClipID? = try decodeNullableEntityID(dict["activeClipID"], key: "activeClipID", member: member)

        // Collections
        guard let collectionsArr = dict["collections"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'collections' array.")
        }
        if collectionsArr.count > limits.maxObjects {
            throw StorageError.limitExceeded(
                kind: "collections",
                measured: UInt64(collectionsArr.count),
                limit: UInt64(limits.maxObjects),
                member: member
            )
        }

        var collections: [CollectionID: CollectionNode] = [:]
        var collectionOrder: [CollectionID] = []
        var explicitChildrenProvided = Set<CollectionID>()
        var explicitObjectsProvided = Set<CollectionID>()

        for (idx, cVal) in collectionsArr.enumerated() {
            guard let cObj = cVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Collection \(idx) must be an object.")
            }
            guard let idStr = cObj["id"]?.stringValue, let cid = CollectionID(uuidString: idStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Collection \(idx) missing valid UUID 'id'.")
            }
            guard collections[cid] == nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Duplicate collection id \(cid.uuidString).")
            }
            guard let cName = cObj["name"]?.stringValue, !cName.isEmpty else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Collection \(cid.uuidString) missing 'name'.")
            }
            let parentID: CollectionID? = try decodeNullableEntityID(cObj["parentCollectionID"], key: "parentCollectionID", member: member)
            let viewportVisible = cObj["viewportVisible"]?.boolValue ?? true
            let renderVisible = cObj["renderEnabled"]?.boolValue ?? true
            let locked = cObj["locked"]?.boolValue ?? false

            var childIDs: [CollectionID] = []
            if let arr = cObj["childCollectionIDs"]?.arrayValue {
                explicitChildrenProvided.insert(cid)
                for item in arr {
                    guard let s = item.stringValue, let id = CollectionID(uuidString: s) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID in childCollectionIDs.")
                    }
                    childIDs.append(id)
                }
            }
            var objIDs: [ObjectID] = []
            if let arr = cObj["objectIDs"]?.arrayValue {
                explicitObjectsProvided.insert(cid)
                for item in arr {
                    guard let s = item.stringValue, let id = ObjectID(uuidString: s) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID in objectIDs.")
                    }
                    objIDs.append(id)
                }
            }

            if !captureUnknownKeys(from: cObj, knownKeys: collectionKnownKeys, prefix: "scene.collection:\(cid.uuidString):", into: &unknownOptionalJSON, limits: limits) {
                lossless = false
            }

            collections[cid] = CollectionNode(
                id: cid,
                name: cName,
                parentID: parentID,
                childCollectionIDs: childIDs,
                objectIDs: objIDs,
                viewportVisible: viewportVisible,
                renderVisible: renderVisible,
                locked: locked
            )
            collectionOrder.append(cid)
        }

        // Reconstruct childCollectionIDs if not explicitly stored
        for cid in collectionOrder {
            if let pid = collections[cid]?.parentID {
                guard collections[pid] != nil else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Collection \(cid.uuidString) references unknown parentCollectionID \(pid.uuidString).")
                }
                if !explicitChildrenProvided.contains(pid) {
                    collections[pid]?.childCollectionIDs.append(cid)
                }
            }
        }

        // Determine rootCollectionID
        let rootCollectionID: CollectionID
        if let explicitRoot: CollectionID = try decodeNullableEntityID(dict["rootCollectionID"], key: "rootCollectionID", member: member) {
            guard collections[explicitRoot] != nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "rootCollectionID \(explicitRoot.uuidString) not found in collections.")
            }
            rootCollectionID = explicitRoot
        } else if let firstRoot = collectionOrder.first(where: { collections[$0]?.parentID == nil }) {
            rootCollectionID = firstRoot
        } else if collections.isEmpty {
            let synthRoot = CollectionID()
            collections[synthRoot] = CollectionNode(id: synthRoot, name: "Scene")
            rootCollectionID = synthRoot
        } else {
            throw StorageError.schemaValidationFailed(member: member, detail: "No root collection (parentCollectionID == null) found.")
        }

        // Objects
        guard let objectsArr = dict["objects"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'objects' array.")
        }
        if objectsArr.count > limits.maxObjects {
            throw StorageError.limitExceeded(
                kind: "objects",
                measured: UInt64(objectsArr.count),
                limit: UInt64(limits.maxObjects),
                member: member
            )
        }

        var objects: [ObjectID: SceneObject] = [:]
        objects.reserveCapacity(objectsArr.count)
        var objectOrder: [ObjectID] = []
        objectOrder.reserveCapacity(objectsArr.count)
        var siblingCounts: [ObjectID?: Int] = [:]

        for (idx, oVal) in objectsArr.enumerated() {
            guard let oObj = oVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(idx) must be an object.")
            }
            guard let idStr = oObj["id"]?.stringValue, let oid = ObjectID(uuidString: idStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(idx) missing valid UUID 'id'.")
            }
            guard objects[oid] == nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Duplicate object id \(oid.uuidString).")
            }
            guard let oName = oObj["name"]?.stringValue, !oName.isEmpty else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) missing 'name'.")
            }
            guard let colStr = oObj["collectionID"]?.stringValue, let colID = CollectionID(uuidString: colStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) missing valid 'collectionID'.")
            }
            guard collections[colID] != nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) references unknown collection \(colID.uuidString).")
            }
            let parentID: ObjectID? = try decodeNullableEntityID(oObj["parentID"], key: "parentID", member: member)

            let defaultChildOrder = siblingCounts[parentID] ?? 0
            siblingCounts[parentID] = defaultChildOrder + 1
            let childOrder = oObj["childOrder"]?.intValue ?? defaultChildOrder

            guard let tfObj = oObj["transform"]?.objectValue,
                  let tVal = tfObj["translation"],
                  let rVal = tfObj["rotation"],
                  let sVal = tfObj["scale"] else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) missing valid 'transform'.")
            }
            if !captureUnknownKeys(from: tfObj, knownKeys: ["translation", "rotation", "scale"],
                                   prefix: "scene.transform:\(oid.uuidString):", into: &unknownOptionalJSON, limits: limits) {
                lossless = false
            }
            let translation = try tVal.asVec3(member: member, path: "$.objects[\(idx)].transform.translation")
            let rotation = try rVal.asQuat(member: member, path: "$.objects[\(idx)].transform.rotation")
            let scale = try sVal.asVec3(member: member, path: "$.objects[\(idx)].transform.scale")
            let transform = Transform(translation: translation, rotation: rotation, scale: scale)
            do {
                try transform.validate()
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) invalid transform: \(error.localizedDescription)")
            }

            let viewportVisible = oObj["viewportVisible"]?.boolValue ?? true
            let renderVisible = oObj["renderEnabled"]?.boolValue ?? true
            let locked = oObj["locked"]?.boolValue ?? false

            guard let kindStr = oObj["kind"]?.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Object \(oid.uuidString) missing 'kind'.")
            }

            let kind: ObjectKind
            switch kindStr {
            case "empty":
                kind = .empty
            case "mesh":
                guard let meshIDStr = oObj["meshID"]?.stringValue, let meshID = MeshID(uuidString: meshIDStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Mesh object \(oid.uuidString) missing valid 'meshID'.")
                }
                var slots: [MaterialID?] = []
                if let slotsArr = oObj["materialSlots"]?.arrayValue {
                    for sItem in slotsArr {
                        if sItem.isNull {
                            slots.append(nil)
                        } else if let s = sItem.stringValue, let mid = MaterialID(uuidString: s) {
                            slots.append(mid)
                        } else {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid materialSlot entry on object \(oid.uuidString).")
                        }
                    }
                }
                var modifiers: [ModifierSpec] = []
                if let modsArr = oObj["modifiers"]?.arrayValue {
                    for mVal in modsArr {
                        modifiers.append(try decodeModifier(mVal, member: member))
                    }
                }
                let skinBinding: MeshSkinBinding?
                if let sbVal = oObj["skinBinding"], !sbVal.isNull {
                    skinBinding = try decodeSkinBinding(sbVal, member: member, decodedRigidWeight: &decodedRigidWeight)
                } else {
                    skinBinding = nil
                }
                var shapeKeys: [ShapeKey] = []
                if let skVal = oObj["shapeKeys"], !skVal.isNull {
                    guard let skArr = skVal.arrayValue else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Field 'shapeKeys' on object \(oid.uuidString) must be an array.")
                    }
                    shapeKeys.reserveCapacity(skArr.count)
                    for item in skArr {
                        let packed = item.objectValue?["vertexDeltas"]?.stringValue
                        let indexed = packed != nil
                        if packed?.hasPrefix(IndexedShapeDeltas.shortPrefix) == true {
                            guard compactShapeIDsDeclared && skinBinding != nil else {
                                throw StorageError.schemaValidationFailed(member: member, detail: "Unexpected compact shape IDs.")
                            }
                            decodedCompactIDs = true
                        }
                        guard !indexed || (indexedShapesDeclared && (skinBinding != nil || standaloneIndexedShapesDeclared)) else {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Unexpected indexed shape deltas.")
                        }
                        decodedIndexedShape = decodedIndexedShape || indexed
                        if indexed && skinBinding == nil { decodedStandaloneIndexedShape = true }
                        shapeKeys.append(try decodeShapeKey(item, member: member))
                    }
                }
                let faceControls = try FaceControl.unpack(oObj["faceControls"], member: member)
                let geometryGraph: GeometryNodeGraph?
                if let ggVal = oObj["geometryGraph"], !ggVal.isNull {
                    geometryGraph = try decodeGeometryNodeGraph(ggVal, member: member, limits: limits, lossless: &lossless)
                } else {
                    geometryGraph = nil
                }
                kind = .mesh(MeshObjectData(
                    meshID: meshID,
                    materialSlots: slots,
                    modifiers: modifiers,
                    skinBinding: skinBinding,
                    shapeKeys: shapeKeys,
                    faceControls: faceControls,
                    blinking: try Blinking.unpack(oObj["blinking"], member: member),
                    geometryGraph: geometryGraph,
                    vertexGroups: try decodeVertexGroups(oObj["vertexGroups"], member: member)
                ))
            case "camera":
                guard let camObj = oObj["camera"]?.objectValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Camera object \(oid.uuidString) missing 'camera' properties.")
                }
                guard let projStr = camObj["projection"]?.stringValue,
                      let focalLength = camObj["focalLengthMM"]?.doubleValue, focalLength > 0,
                      let orthoWidth = camObj["orthographicWidth"]?.doubleValue, orthoWidth > 0,
                      let nearClip = camObj["nearClip"]?.doubleValue, nearClip > 0,
                      let farClip = camObj["farClip"]?.doubleValue, farClip > nearClip else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid camera parameters on object \(oid.uuidString).")
                }
                let projection: CameraProjection
                switch projStr {
                case "perspective": projection = .perspective(focalLengthMM: focalLength)
                case "orthographic": projection = .orthographic(width: orthoWidth)
                default:
                    throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported camera projection '\(projStr)'.")
                }
                let showSafeFrame = camObj["showSafeFrame"]?.boolValue ?? false
                let lockToView = camObj["lockToView"]?.boolValue ?? false
                kind = .camera(CameraData(
                    projection: projection,
                    nearClip: nearClip,
                    farClip: farClip,
                    showSafeFrame: showSafeFrame,
                    lockedToView: lockToView,
                    optics: try decodeOptics(camObj, member: member),
                    viewfinder: try decodeViewfinder(camObj["viewfinder"], member: member)
                ))
            case "light":
                guard let lightObj = oObj["light"]?.objectValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Light object \(oid.uuidString) missing 'light' properties.")
                }
                guard let ltStr = lightObj["lightType"]?.stringValue,
                      let colorVal = lightObj["color"],
                      let intensity = lightObj["intensity"]?.doubleValue, intensity >= 0 else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid light parameters on object \(oid.uuidString).")
                }
                let color = try colorVal.asVec3(member: member, path: "$.objects[\(idx)].light.color")
                let range: Double?
                if let rVal = lightObj["range"], !rVal.isNull {
                    guard let r = rVal.doubleValue, r > 0 else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid light range on object \(oid.uuidString).")
                    }
                    range = r
                } else {
                    range = nil
                }
                let castsShadows = lightObj["castsShadow"]?.boolValue ?? true
                let lightKind: LightKind
                switch ltStr {
                case "directional": lightKind = .directional
                case "point": lightKind = .point
                case "spot":
                    guard let inner = lightObj["innerConeAngleDegrees"]?.doubleValue,
                          let outer = lightObj["outerConeAngleDegrees"]?.doubleValue,
                          inner >= 0, outer > 0, inner <= outer, outer <= 90 else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid spot cone angles on object \(oid.uuidString).")
                    }
                    lightKind = .spot(innerConeDegrees: inner, outerConeDegrees: outer)
                case "area":
                    guard let width = lightObj["areaWidth"]?.doubleValue,
                          let height = lightObj["areaHeight"]?.doubleValue,
                          width > 1e-4, height > 1e-4 else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid area light size on object \(oid.uuidString).")
                    }
                    lightKind = .area(width: width, height: height)
                default:
                    throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported lightType '\(ltStr)'.")
                }
                kind = .light(LightData(
                    kind: lightKind,
                    color: color,
                    intensity: intensity,
                    range: range,
                    castsShadows: castsShadows,
                    shaping: try decodeLightShaping(lightObj["shaping"], member: member)
                ))
            default:
                throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported object kind '\(kindStr)'.")
            }

            if !captureUnknownKeys(from: oObj, knownKeys: objectKnownKeys, prefix: "scene.object:\(oid.uuidString):", into: &unknownOptionalJSON, limits: limits) {
                lossless = false
            }

            var decodedConstraints: [ObjectConstraint] = []
            if let cArr = oObj["constraints"]?.arrayValue {
                for cVal in cArr {
                    guard let c = decodeConstraint(cVal), let raw = cVal.objectValue,
                          let known = encodeConstraint(c).objectValue else {
                        if cVal.objectValue?["kind"]?.stringValue == "attachToBone" || cVal.objectValue?["targetBone"] != nil {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Malformed bone attachment on \(oName).")
                        }
                        if cVal.objectValue?["kind"]?.stringValue == "childOf" {
                            throw StorageError.schemaValidationFailed(member: member, detail: "Malformed Child Of constraint on \(oName).")
                        }
                        if let kind = cVal.objectValue?["kind"]?.stringValue, ObjectRuleStorage.kinds.contains(kind) {
                            throw StorageError.schemaValidationFailed(member: member, detail: "A rule on \(oName) is damaged (\(kind)).")
                        }
                        lossless = false
                        continue
                    }
                    if !raw.keys.allSatisfy({ known[$0] != nil }) { lossless = false }
                    decodedConstraints.append(c)
                }
            }

            var gameAsset: GameAssetSpec?
            if let value = oObj["gameAsset"] {
                do {
                    let spec = try JSONDecoder().decode(GameAssetSpec.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    // A newer writer's extra fields would disappear on the next save.
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(spec), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    gameAsset = spec
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed detail levels or collision on \(oName).")
                }
            }

            var surfaceWear: SurfaceWear?
            if let value = oObj["surfaceWear"] {
                do {
                    let wear = try JSONDecoder().decode(SurfaceWear.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(wear), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    surfaceWear = wear
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed wear settings on \(oName).")
                }
            }

            let physics = try oObj["physics"].map {
                try decodePhysics(ObjectPhysics.self, from: $0, name: oName, member: member, lossless: &lossless, limits: limits)
            }
            let particles = try oObj["particles"].map {
                try decodeEffect(ParticleEmitter.self, from: $0, what: "particle settings on \(oName)", member: member, lossless: &lossless, limits: limits)
            }
            let force = try oObj["forceField"].map {
                try decodeEffect(ForceField.self, from: $0, what: "force field on \(oName)", member: member, lossless: &lossless, limits: limits)
            }
            let volume = try oObj["volume"].map { value in
                do { return try decodePhysics(SceneVolume.self, from: value, name: oName, member: member, lossless: &lossless, limits: limits) } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed smoke, fire or fog settings on \(oName).")
                }
            }

            let hair = try oObj["hair"].map { value in
                do {
                    let hair = try JSONDecoder().decode(HairStyle.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(hair), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard hair.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Hair settings out of range.") }
                    return hair
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed hair settings on \(oName).")
                }
            }
            let garment = try oObj["garment"].map { value in
                do {
                    let garment = try JSONDecoder().decode(Garment.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(garment), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard garment.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Clothing settings out of range.") }
                    return garment
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed clothing settings on \(oName).")
                }
            }
            let importSource = try oObj["importSource"].map { value in
                do {
                    let source = try JSONDecoder().decode(ImportSource.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(source), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    if let problem = source.problem { throw StorageError.schemaValidationFailed(member: member, detail: problem) }
                    return source
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed note about the imported file on \(oName).")
                }
            }
            let figure = try oObj["figure"].map { value in
                do {
                    let figure = try JSONDecoder().decode(FigureShape.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(figure), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard figure.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Face settings out of range.") }
                    return figure
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed face settings on \(oName).")
                }
            }
            let gameSet = try oObj["gameSet"].map { value in
                do {
                    let piece = try JSONDecoder().decode(GameSetMember.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(piece), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard piece.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Game set settings out of range.") }
                    return piece
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed game set settings on \(oName).")
                }
            }

            let ruffle = try oObj["ruffle"].map { value in
                do {
                    let ruffle = try JSONDecoder().decode(Ruffle.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(ruffle), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard ruffle.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Ruffle settings out of range.") }
                    return ruffle
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed ruffle settings on \(oName).")
                }
            }

            let strap = try oObj["strap"].map { value in
                do {
                    let strap = try JSONDecoder().decode(Strap.self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                    let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(strap), memberName: member, limits: limits)
                    if !value.hasOnlyKeys(of: known) { lossless = false }
                    guard strap.problem == nil else { throw StorageError.schemaValidationFailed(member: member, detail: "Strap settings out of range.") }
                    return strap
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Malformed strap settings on \(oName).")
                }
            }

            objects[oid] = SceneObject(
                id: oid,
                name: oName,
                collectionID: colID,
                parentID: parentID,
                childOrder: childOrder,
                transform: transform,
                viewportVisible: viewportVisible,
                renderVisible: renderVisible,
                locked: locked,
                kind: kind,
                constraints: decodedConstraints,
                gameAsset: gameAsset,
                surfaceWear: surfaceWear,
                physics: physics,
                volume: volume,
                particles: particles,
                forceField: force,
                hair: hair,
                garment: garment,
                strap: strap,
                importSource: importSource,
                figure: figure,
                ruffle: ruffle,
                gameSet: gameSet
            )
            objectOrder.append(oid)

            if !explicitObjectsProvided.contains(colID) {
                collections[colID]?.objectIDs.append(oid)
            }
        }

        // Validate hierarchy depth and acyclicity (DOC-02)
        try validateSceneHierarchy(collections: collections, objects: objects, limits: limits)

        // Environment
        guard let envObj = dict["environment"]?.objectValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing 'environment' object.")
        }
        guard let presetStr = envObj["preset"]?.stringValue,
              let bgVal = envObj["backgroundColor"],
              let exposureStops = envObj["exposureStops"]?.doubleValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment' fields.")
        }
        let decodedPreset = EnvironmentPreset(rawValue: presetStr)
        if decodedPreset == nil { lossless = false }
        let preset = decodedPreset ?? .studio
        let bgColor = try bgVal.asVec3(member: member, path: "$.environment.backgroundColor")
        let ambientIntensity = envObj["ambientIntensity"]?.doubleValue ?? 0.35
        let studioOverride = envObj["studioPreviewOverride"]?.boolValue ?? false
        let hdriImageID: ImageID? = try decodeNullableEntityID(envObj["hdriImageID"], key: "hdriImageID", member: member)

        let hdriRotationDegrees: Double
        if let val = envObj["hdriRotationDegrees"], !val.isNull {
            guard let v = val.doubleValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.hdriRotationDegrees'.")
            }
            hdriRotationDegrees = v
        } else {
            hdriRotationDegrees = 0.0
        }

        let hdriBackgroundBlur: Double
        if let val = envObj["hdriBackgroundBlur"], !val.isNull {
            guard let v = val.doubleValue, (0.0...1.0).contains(v) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.hdriBackgroundBlur'.")
            }
            hdriBackgroundBlur = v
        } else {
            hdriBackgroundBlur = 0.15
        }

        let hdriVisibleInBackground: Bool
        if let val = envObj["hdriVisibleInBackground"], !val.isNull {
            guard let b = val.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.hdriVisibleInBackground'.")
            }
            hdriVisibleInBackground = b
        } else {
            hdriVisibleInBackground = false
        }

        var postProcess = PostProcessSettings()
        if let ppObj = envObj["postProcess"]?.objectValue {
            let tm: ToneMapperMode = ppObj["toneMapper"]?.stringValue.flatMap { ToneMapperMode(rawValue: $0) } ?? .aces
            let look: ColorGradeLook = ppObj["colorLook"]?.stringValue.flatMap { ColorGradeLook(rawValue: $0) } ?? .neutral
            postProcess = PostProcessSettings(
                ssaoEnabled: ppObj["ssaoEnabled"]?.boolValue ?? false,
                ssaoIntensity: ppObj["ssaoIntensity"]?.doubleValue ?? 0.65,
                ssaoRadius: ppObj["ssaoRadius"]?.doubleValue ?? 0.45,
                ssaoSurroundingsOnly: ppObj["ssaoSurroundingsOnly"]?.boolValue ?? !(ppObj["ssaoEnabled"]?.boolValue ?? false),
                bloomEnabled: ppObj["bloomEnabled"]?.boolValue ?? false,
                bloomThreshold: ppObj["bloomThreshold"]?.doubleValue ?? 1.0,
                bloomIntensity: ppObj["bloomIntensity"]?.doubleValue ?? 0.28,
                bloomSpread: ppObj["bloomSpread"]?.doubleValue ?? 0.0,
                fxaaEnabled: ppObj["fxaaEnabled"]?.boolValue ?? false,
                vignetteIntensity: ppObj["vignetteIntensity"]?.doubleValue ?? 0.0,
                toneMapper: tm,
                anamorphicGlare: ppObj["anamorphicGlare"]?.doubleValue ?? 0.0,
                chromaticAberration: ppObj["chromaticAberration"]?.doubleValue ?? 0.0,
                colorLook: look,
                filmGrain: ppObj["filmGrain"]?.doubleValue ?? 0.0
            )
        }

        if !captureUnknownKeys(from: envObj, knownKeys: environmentKnownKeys, prefix: "scene.environment:", into: &unknownOptionalJSON, limits: limits) {
            lossless = false
        }
        var softAurora = false
        if let stored = envObj["softAurora"], !stored.isNull {
            guard let value = stored.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.softAurora'.")
            }
            softAurora = value
        }
        var waterLight = 0.0
        if let stored = envObj["waterLight"], !stored.isNull {
            guard let value = stored.doubleValue, (0...1).contains(value) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.waterLight'.")
            }
            waterLight = value
        }
        var fullSkyLight = false
        if let stored = envObj["fullSkyLight"], !stored.isNull {
            guard let value = stored.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.fullSkyLight'.")
            }
            fullSkyLight = value
        }
        var sunShafts = 0.0
        if let stored = envObj["sunShafts"], !stored.isNull {
            guard let value = stored.doubleValue, (0...1).contains(value) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'environment.sunShafts'.")
            }
            sunShafts = value
        }
        let environment = EnvironmentSettings(
            preset: preset,
            backgroundColor: bgColor,
            exposureStops: exposureStops,
            ambientIntensity: ambientIntensity,
            studioPreviewOverride: studioOverride,
            hdriImageID: hdriImageID,
            hdriRotationDegrees: hdriRotationDegrees,
            hdriBackgroundBlur: hdriBackgroundBlur,
            hdriVisibleInBackground: hdriVisibleInBackground,
            postProcess: postProcess,
            atmosphere: try decodeHaze(envObj["atmosphere"], member: member),
            sunSky: try decodeSunSky(envObj["sunSky"], member: member),
            softAurora: softAurora,
            waterLight: waterLight,
            fullSkyLight: fullSkyLight,
            sunShafts: sunShafts,
            weather: try decodeWeather(envObj["weather"], member: member)
        )

        // Resources index
        var meshNames: [MeshID: String] = [:]
        var declaredMeshIDs: [MeshID] = []
        var declaredMaterialIDs: [MaterialID] = []
        var declaredClipIDs: [ClipID] = []
        var imageDescriptors: [ImageResourceDescriptor] = []

        if let resObj = dict["resources"]?.objectValue {
            if !captureUnknownKeys(from: resObj,
                                   knownKeys: ["meshIDs", "materialIDs", "clipIDs", "imageResources", "meshNames", "skeletonIDs"],
                                   prefix: "scene.resources:", into: &unknownOptionalJSON, limits: limits) {
                lossless = false
            }
            if let arr = resObj["meshIDs"]?.arrayValue {
                for v in arr {
                    guard let s = v.stringValue, let id = MeshID(uuidString: s) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID in resources.meshIDs.")
                    }
                    declaredMeshIDs.append(id)
                }
            }
            if let namesObj = resObj["meshNames"]?.objectValue {
                for (k, v) in namesObj {
                    if let mid = MeshID(uuidString: k), let nm = v.stringValue {
                        meshNames[mid] = nm
                    }
                }
            }
            if let arr = resObj["materialIDs"]?.arrayValue {
                for v in arr {
                    guard let s = v.stringValue, let id = MaterialID(uuidString: s) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID in resources.materialIDs.")
                    }
                    declaredMaterialIDs.append(id)
                }
            }
            if let arr = resObj["clipIDs"]?.arrayValue {
                for v in arr {
                    guard let s = v.stringValue, let id = ClipID(uuidString: s) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID in resources.clipIDs.")
                    }
                    declaredClipIDs.append(id)
                }
            }
            if let arr = resObj["imageResources"]?.arrayValue {
                for item in arr {
                    guard let iObj = item.objectValue,
                          let sha = iObj["sha256"]?.stringValue, isValidSHA256Hex(sha),
                          let ext = iObj["extension"]?.stringValue,
                          let fmt = imageFormat(forExtension: ext) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid entry in resources.imageResources.")
                    }
                    let id: ImageID
                    if let idStr = iObj["id"]?.stringValue, let parsed = ImageID(uuidString: idStr) {
                        id = parsed
                    } else {
                        id = deterministicImageID(fromSHA256: sha)
                    }
                    let displayName = iObj["displayName"]?.stringValue ?? "\(sha.prefix(8)).\(ext)"
                    imageDescriptors.append(ImageResourceDescriptor(id: id, sha256: sha, format: fmt, displayName: displayName))
                }
            }
        }

        if !captureUnknownKeys(from: dict, knownKeys: sceneKnownKeys, prefix: "scene:", into: &unknownOptionalJSON, limits: limits) {
            lossless = false
        }

        var sculptRecords: [MeshID: MultiresSculpt.Record] = [:]
        if let value = dict["sculpts"] {
            guard let entries = value.arrayValue, entries.count <= declaredMeshIDs.count else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid sculpt inventory.")
            }
            let known = Set(declaredMeshIDs)
            for entry in entries {
                guard let object = entry.objectValue, let raw = object["meshID"]?.stringValue,
                      let id = MeshID(uuidString: raw), known.contains(id), sculptRecords[id] == nil,
                      let payload = object["record"] else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Unknown or repeated sculpt cage.")
                }
                let bytes = try CanonicalJSONEncoder.encode(payload, memberName: member, limits: limits)
                let record = try JSONDecoder().decode(MultiresSculpt.Record.self, from: bytes)
                let canonical = try CanonicalJSONParser.parseObject(data: JSONEncoder().encode(record),
                                                                   memberName: member, limits: limits)
                let knownBytes = try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits)
                if object.count != 2 || knownBytes != bytes {
                    lossless = false
                }
                sculptRecords[id] = record
            }
        }
        let geometrySources = try decodeGeometrySources(dict["geometrySources"], declared: declaredMeshIDs,
                                                        limits: limits, lossless: &lossless)
        let compositeGraph: CompositeGraph?
        let propertyAnimation: PropertyAnimation?
        let tracking: TrackingProject?
        let filmColor: FilmColorConfiguration?
        let drawing: DrawingProject?
        if let item = dict["drawing"] {
            let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
            let project = try JSONDecoder().decode(DrawingProject.self, from: bytes)
            let canonical = try CanonicalJSONParser.parseObject(data: project.encoded(), memberName: member, limits: limits)
            if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                lossless = false
            }
            drawing = project
        } else { drawing = nil }
        if let item = dict["filmColor"] {
            let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
            let color = try JSONDecoder().decode(FilmColorConfiguration.self, from: bytes)
            try color.validate()
            let canonical = try CanonicalJSONParser.parseObject(data: color.encoded(), memberName: member, limits: limits)
            if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                lossless = false
            }
            filmColor = color
        } else { filmColor = nil }
        let shaderAOVs: [ShaderAOV]
        if let item = dict["shaderAOVs"] {
            guard case .array(let values) = item, (1...ShaderAOV.limit).contains(values.count) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Expected 1–4 named shader passes.")
            }
            let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
            guard let outputs = try? JSONDecoder().decode([ShaderAOV].self, from: bytes) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Malformed shader passes.")
            }
            let canonical = try CanonicalJSONParser.parse(data: JSONEncoder().encode(outputs), memberName: member, limits: limits)
            if item != canonical { lossless = false }
            shaderAOVs = outputs
        } else { shaderAOVs = [] }
        if let flag = dict["calibratedLighting"], flag.boolValue == nil {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid lighting units.")
        }
        if let flag = dict["realisticSurfaces"], flag.boolValue == nil {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid choice of realistic surfaces.")
        }
        if let item = dict["compositeGraph"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
                let graph = try JSONDecoder().decode(CompositeGraph.self, from: bytes)
                let canonical = try CanonicalJSONParser.parseObject(data: graph.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                compositeGraph = graph
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid compositor graph. \(error.localizedDescription)")
            }
        } else { compositeGraph = nil }
        if let item = dict["propertyAnimation"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
                let animation = try JSONDecoder().decode(PropertyAnimation.self, from: bytes)
                let canonical = try CanonicalJSONParser.parseObject(data: animation.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                propertyAnimation = animation
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid property animation. \(error.localizedDescription)")
            }
        } else { propertyAnimation = nil }
        if let item = dict["tracking"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
                let project = try JSONDecoder().decode(TrackingProject.self, from: bytes)
                let canonical = try CanonicalJSONParser.parseObject(data: project.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                tracking = project
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid tracking resource. \(error.localizedDescription)")
            }
        } else { tracking = nil }
        var grooms: [ObjectID: GroomResource] = [:]
        if let item = dict["grooms"] {
            guard let values = item.arrayValue, values.count <= objects.count else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid groom list.")
            }
            for entry in values {
                guard let record = entry.objectValue, record.count == 2,
                      let host = record["hostID"]?.stringValue.flatMap({ ObjectID(uuidString: $0) }),
                      objects[host]?.kind.meshData != nil, grooms[host] == nil,
                      let text = record["data"]?.stringValue, text.utf8.count <= 26_666_668,
                      let bytes = Data(base64Encoded: text), let groom = try? GroomResource(encoded: bytes) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid groom binding, payload or host ID.")
                }
                grooms[host] = groom
            }
        }
        var textBlocks: [TextBlock] = []
        if let value = dict["textBlocks"] {
            guard let array = value.arrayValue, (1...TextBlock.maximumCount).contains(array.count) else {
                throw StorageError.schemaValidationFailed(member:member,detail:"Invalid text block list.")
            }
            for entry in array {
                guard let text = entry.objectValue, Set(text.keys) == ["id","name","language","body"],
                      let raw = text["id"]?.stringValue, let id = UUID(uuidString:raw),
                      let name = text["name"]?.stringValue, let body = text["body"]?.stringValue,
                      let syntax = text["language"]?.stringValue, let language = TextBlock.Language(rawValue:syntax) else {
                    throw StorageError.schemaValidationFailed(member:member,detail:"Malformed or unsupported text block.")
                }
                textBlocks.append(TextBlock(id:id,name:name,language:language,body:body))
            }
            do { try TextBlock.validate(textBlocks) }
            catch { throw StorageError.schemaValidationFailed(member:member,detail:error.localizedDescription) }
        }
        var libraryLinks: [LibraryLink] = []
        if let item = dict["libraryLinks"] {
            guard let entries = item.arrayValue, entries.count <= 512 else {
                throw StorageError.schemaValidationFailed(member:member,detail:"Invalid library index.")
            }
            for entry in entries {
                let bytes = try CanonicalJSONEncoder.encode(entry,memberName:member,limits:limits)
                let link = try JSONDecoder().decode(LibraryLink.self,from:bytes)
                let canonical = try CanonicalJSONParser.parseObject(data:link.encoded(),memberName:member,limits:limits)
                if try CanonicalJSONEncoder.encode(.object(canonical),memberName:member,limits:limits) != bytes {
                    lossless = false
                }
                libraryLinks.append(link)
            }
        }
        let cadBinding: CADBinding?
        if let value = dict["cadBinding"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(value, memberName: member, limits: limits)
                let binding = try JSONDecoder().decode(CADBinding.self, from: bytes)
                try binding.validate()
                let known = try CanonicalJSONParser.parseObject(data: binding.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(known), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                cadBinding = binding
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid MacCad link. \(error.localizedDescription)")
            }
        } else { cadBinding = nil }
        let layout: SceneLayout?
        if let value = dict["sceneLayout"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(value, memberName: member, limits: limits)
                let decoded = try JSONDecoder().decode(SceneLayout.self, from: bytes)
                try decoded.validate(collections: collections, objects: objects)
                let canonical = try CanonicalJSONParser.parseObject(data: decoded.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(canonical), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                layout = decoded
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid scene layout. \(error.localizedDescription)")
            }
        } else {
            layout = nil
        }
        let sequenceTimeline: SequenceTimeline?
        if let item = dict["sequenceTimeline"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)
                let edit = try JSONDecoder().decode(SequenceTimeline.self, from: bytes)
                let known = try CanonicalJSONParser.parseObject(data: edit.encoded(), memberName: member, limits: limits)
                if try CanonicalJSONEncoder.encode(.object(known), memberName: member, limits: limits) != bytes {
                    lossless = false
                }
                sequenceTimeline = edit
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid sequence. \(error.localizedDescription)")
            }
        } else { sequenceTimeline = nil }
        let physics = try dict["physics"].map {
            try decodePhysics(ScenePhysics.self, from: $0, name: "the scene", member: member, lossless: &lossless, limits: limits)
        }
        let shatterGroups = try dict["shatterGroups"].map {
            try decodeEffect([ShatterGroup].self, from: $0, what: "shattered pieces", member: member, lossless: &lossless, limits: limits)
        } ?? []
        let palettes: [ProjectPalette] = try dict["palettes"].map { value in
            do {
                let palettes = try JSONDecoder().decode([ProjectPalette].self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                try ProjectPalette.validate(palettes)
                return palettes
            } catch { throw StorageError.schemaValidationFailed(member: member, detail: "The project palette is damaged. \(error.localizedDescription)") }
        } ?? []
        let keySets: [KeySet] = try dict["keySets"].map { value in
            do {
                let sets = try JSONDecoder().decode([KeySet].self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                try KeySet.validate(sets)
                return sets
            } catch { throw StorageError.schemaValidationFailed(member: member, detail: "The key sets are damaged. \(error.localizedDescription)") }
        } ?? []
        let nodeGroups: [GeometryNodeGroup] = try dict["nodeGroups"].map { value in
            let groups: [GeometryNodeGroup]
            let again: CanonicalJSONValue
            do {
                groups = try JSONDecoder().decode([GeometryNodeGroup].self, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
                again = try CanonicalJSONParser.parse(data: JSONEncoder().encode(groups), memberName: member, limits: limits)
            } catch { throw StorageError.schemaValidationFailed(member: member, detail: "The groups of nodes in the library are damaged. \(error.localizedDescription)") }
            guard !groups.isEmpty else { throw StorageError.schemaValidationFailed(member: member, detail: "The library holds an empty list of groups.") }
            // Saving would drop what a newer version added.
            if hasUnknownFields(value, comparedTo: again) { lossless = false }
            return groups
        } ?? []
        guard decodedCompactIDs == compactShapeIDsDeclared,
              decodedIndexedShape == indexedShapesDeclared,
              decodedStandaloneIndexedShape == standaloneIndexedShapesDeclared else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Indexed shape declaration and scene data disagree.")
        }
        guard decodedRigidWeight == rigidWeightsDeclared else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Rigid weight declaration and scene data disagree.")
        }
        return DecodedScenePayload(
            sequenceTimeline: sequenceTimeline,
            name: name,
            displayUnit: displayUnit,
            activeCameraID: activeCameraID,
            activeClipID: activeClipID,
            rootCollectionID: rootCollectionID,
            sceneLayout: layout,
            textBlocks: textBlocks,
            referencePictures: try dict["referencePictures"].map { try decodeReferencePictures($0, member: member) } ?? [],
            palettes: palettes,
            keySets: keySets,
            nodeGroups: nodeGroups,
            assets: try dict["assets"].map { try decodeAssets($0, member: member).map(\.mark) } ?? [],
            libraryLinks: libraryLinks,
            cadBinding: cadBinding,
            drawing: drawing,
            filmColor: filmColor, shaderAOVs: shaderAOVs, calibratedLighting: dict["calibratedLighting"]?.boolValue ?? false,
            realisticSurfaces: dict["realisticSurfaces"]?.boolValue ?? false,
            compositeGraph: compositeGraph,
            propertyAnimation: propertyAnimation,
            tracking: tracking,
            grooms: grooms,
            collections: collections,
            objects: objects,
            objectOrder: objectOrder,
            environment: environment,
            meshNames: meshNames,
            sculptRecords: sculptRecords,
            geometrySources: geometrySources,
            declaredMeshIDs: declaredMeshIDs,
            declaredMaterialIDs: declaredMaterialIDs,
            declaredClipIDs: declaredClipIDs,
            imageDescriptors: imageDescriptors,
            physics: physics,
            shatterGroups: shatterGroups,
            motionDigests: try decodeMotionIndex(dict["meshMotions"], objects: objects, member: member),
            meshCacheRecords: try decodeMeshCaches(dict["meshCaches"], objects: objects, member: member, limits: limits),
            volumeDigests: try decodeVolumeIndex(dict["volumeBakes"], objects: objects, member: member),
            losslessUnknowns: lossless
        )
    }

    // MARK: - Modifiers Codec

    private static let degToRad: Double = Double.pi / 180.0

    private static func encodeModifier(_ mod: ModifierSpec) throws -> CanonicalJSONValue {
        var obj: [String: CanonicalJSONValue] = [
            "id": .string(mod.id.uuidString),
            "name": .string(mod.name.isEmpty ? mod.kind.defaultName : mod.name),
            "enabled": .bool(mod.enabled)
        ]
        encodeReach(of: mod, into: &obj)
        switch mod.kind {
        case .mirror(let axis, let weldCenter, let weldTolerance, let bisect):
            obj["type"] = .string("mirror")
            obj["axis"] = .string(axis.rawValue)
            obj["weldCenter"] = .bool(weldCenter)
            obj["weldTolerance"] = .double(weldTolerance)
            obj["bisect"] = .bool(bisect)
        case .array(let count, let offset, let rotationDegrees, let scale, let relative):
            if let relative { obj["relativeOffset"] = .vec3(relative) }
            obj["type"] = .string("array")
            obj["count"] = .int64(Int64(count))
            obj["offset"] = .vec3(offset)
            obj["rotationRadians"] = .vec3(rotationDegrees * degToRad)
            obj["scale"] = .vec3(scale)
        case .bevel(let width, let segments, let filter, let angleDegrees, let shape):
            obj["type"] = .string("bevel")
            obj["width"] = .double(width)
            obj["segments"] = .int64(Int64(segments))
            obj["filter"] = .string(filter.rawValue)
            obj["angleDegrees"] = .double(angleDegrees)
            if shape != .earlier {
                obj["shape"] = .object(["points": .bool(shape.points), "profile": .double(shape.profile), "corner": .string(shape.corner.rawValue)])
            }
        case .solidify(let thickness, let offset, let createRim):
            obj["type"] = .string("solidify")
            obj["thickness"] = .double(thickness)
            obj["solidifyOffset"] = .double(offset)
            obj["createRim"] = .bool(createRim)
        case .subdivide(let levels, let viewportLevels, let preserveBoundaries, let pin):
            obj["type"] = .string("subdivision")
            obj["levels"] = .int64(Int64(levels))
            if let vp = viewportLevels {
                obj["viewportLevels"] = .int64(Int64(vp))
            }
            if pin { obj["pinBoundaryCorners"] = .bool(true) }
            obj["preserveBoundaries"] = .bool(preserveBoundaries)
        case .simpleDeform(let mode, let axis, let angleDegrees, let factor):
            obj["type"] = .string("simpleDeform")
            obj["deformMode"] = .string(mode.rawValue)
            obj["axis"] = .string(axis.rawValue)
            obj["angleDegrees"] = .double(angleDegrees)
            obj["factor"] = .double(factor)
        case .displace(let strength, let scale, let octaves, let seed):
            obj["type"] = .string("displace")
            obj["strength"] = .double(strength)
            obj["noiseScale"] = .double(scale)
            obj["octaves"] = .int64(Int64(octaves))
            obj["seed"] = .int64(Int64(seed))
        case .surface(let operation):
            obj["type"] = .string("surface")
            obj["surface"] = try CanonicalJSONParser.parse(data: operation.encoded(), memberName: "scene.json", limits: .default)
        case .boolean(let operation, let targetObjectID):
            obj["type"] = .string("boolean")
            obj["booleanOp"] = .string(operation.schemaName)
            if let tid = targetObjectID {
                obj["targetObjectID"] = .string(tid.uuidString)
            }
        case .remesh(let voxelSize, let maxResolution):
            obj["type"] = .string("remesh")
            obj["voxelSize"] = .double(voxelSize)
            obj["maxResolution"] = .int64(Int64(maxResolution))
        case .decimate(let ratio, let preserveBoundaries):
            obj["type"] = .string("decimate")
            obj["ratio"] = .double(ratio)
            obj["preserveBoundaries"] = .bool(preserveBoundaries)
        case .smooth(let factor, let iterations):
            obj["type"] = .string("smooth")
            obj["factor"] = .double(factor)
            obj["iterations"] = .int64(Int64(iterations))
        case .wireframe(let thickness, let replaceOriginal):
            obj["type"] = .string("wireframe")
            obj["thickness"] = .double(thickness)
            obj["replaceOriginal"] = .bool(replaceOriginal)
        case .screw(let angleDegrees, let steps, let screwOffset, let axis):
            obj["type"] = .string("screw")
            obj["angleDegrees"] = .double(angleDegrees)
            obj["steps"] = .int64(Int64(steps))
            obj["screwOffset"] = .double(screwOffset)
            obj["axis"] = .string(axis.rawValue)
        case .hairStrands(let count, let length, let rootRadius, let segments, let gravity, let curl, let seed, let keepBase):
            obj["type"] = .string("hairStrands")
            obj["count"] = .int64(Int64(count))
            obj["length"] = .double(length)
            obj["rootRadius"] = .double(rootRadius)
            obj["segments"] = .int64(Int64(segments))
            obj["gravity"] = .double(gravity)
            obj["curl"] = .double(curl)
            obj["seed"] = .int64(Int64(bitPattern: seed))
            obj["keepBase"] = .bool(keepBase)
        case .particleEmitter(let preset, let count, let speed, let spreadDegrees, let gravity, let particleSize, let lifetime, let seed, let keepBase):
            obj["type"] = .string("particleEmitter")
            obj["preset"] = .string(preset.rawValue)
            obj["count"] = .int64(Int64(count))
            obj["speed"] = .double(speed)
            obj["spreadDegrees"] = .double(spreadDegrees)
            obj["gravity"] = .double(gravity)
            obj["particleSize"] = .double(particleSize)
            obj["lifetime"] = .double(lifetime)
            obj["seed"] = .int64(Int64(bitPattern: seed))
            obj["keepBase"] = .bool(keepBase)
        }
        return .object(obj)
    }

    private static func decodeModifier(_ value: CanonicalJSONValue, member: String) throws -> ModifierSpec {
        guard let obj = value.objectValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Modifier entry must be an object.")
        }
        guard let idStr = obj["id"]?.stringValue, let id = ModifierID(uuidString: idStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Modifier missing valid UUID 'id'.")
        }
        guard let name = obj["name"]?.stringValue, !name.isEmpty else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Modifier \(id.uuidString) missing 'name'.")
        }
        guard let typeStr = obj["type"]?.stringValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Modifier \(id.uuidString) missing 'type'.")
        }
        let enabled = obj["enabled"]?.boolValue ?? true

        let kind: ModifierKind
        switch typeStr {
        case "mirror":
            guard let axisStr = obj["axis"]?.stringValue, let axis = Axis3D(rawValue: axisStr),
                  let weldCenter = obj["weldCenter"]?.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid mirror modifier \(id.uuidString).")
            }
            let weldTol = obj["weldTolerance"]?.doubleValue ?? 1e-4
            let bisect = obj["bisect"]?.boolValue ?? false
            kind = .mirror(axis: axis, weldCenter: weldCenter, weldTolerance: weldTol, bisect: bisect)
        case "array":
            guard let count = obj["count"]?.intValue, (1...MeshBudget.arrayCopies).contains(count),
                  let offVal = obj["offset"] else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid array modifier \(id.uuidString).")
            }
            let offset = try offVal.asVec3(member: member, path: "modifier.offset")
            let rotDeg: SIMD3<Double>
            if let rotVal = obj["rotationRadians"] {
                let rad = try rotVal.asVec3(member: member, path: "modifier.rotationRadians")
                func toCleanDeg(_ r: Double) -> Double {
                    let d = r / degToRad
                    let rounded = d.rounded()
                    return abs(d - rounded) < 1e-11 ? rounded : d
                }
                rotDeg = SIMD3<Double>(toCleanDeg(rad.x), toCleanDeg(rad.y), toCleanDeg(rad.z))
            } else {
                rotDeg = .zero
            }
            let scale: SIMD3<Double>
            if let sVal = obj["scale"] {
                scale = try sVal.asVec3(member: member, path: "modifier.scale")
            } else {
                scale = SIMD3<Double>(1, 1, 1)
            }
            let relative = try obj["relativeOffset"]?.asVec3(member: member, path: "modifier.relativeOffset")
            kind = .array(count: count, offset: offset, rotationDegrees: rotDeg, scale: scale, relativeOffset: relative)
        case "bevel":
            guard let width = obj["width"]?.doubleValue, width > 0,
                  let segs = obj["segments"]?.intValue, BevelShape.segmentRange.contains(segs),
                  let filterStr = obj["filter"]?.stringValue, let filter = BevelFilter(rawValue: filterStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid bevel modifier \(id.uuidString).")
            }
            let angle = obj["angleDegrees"]?.doubleValue ?? 30.0
            var shape = BevelShape.earlier
            if let stored = obj["shape"] {
                guard let points = stored.objectValue?["points"]?.boolValue, let profile = stored.objectValue?["profile"]?.doubleValue,
                      let corner = stored.objectValue?["corner"]?.stringValue.flatMap(MeshBevelCorner.init(rawValue:)) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid bevel shape in modifier \(id.uuidString).")
                }
                shape = BevelShape(points: points, profile: profile, corner: corner)
                guard shape.isValid else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Bevel profile outside 0 to 1 in modifier \(id.uuidString).")
                }
            }
            kind = .bevel(width: width, segments: segs, filter: filter, angleDegrees: angle, shape: shape)
        case "solidify":
            guard let thickness = obj["thickness"]?.doubleValue,
                  let createRim = obj["createRim"]?.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid solidify modifier \(id.uuidString).")
            }
            let offset = obj["solidifyOffset"]?.doubleValue ?? -1.0
            kind = .solidify(thickness: thickness, offset: offset, createRim: createRim)
        case "subdivision":
            guard let levels = obj["levels"]?.intValue, (0...MeshBudget.subdivisionLevels).contains(levels),
                  let preserve = obj["preserveBoundaries"]?.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid subdivision modifier \(id.uuidString).")
            }
            let vpLevels: Int?
            if let vpVal = obj["viewportLevels"], !vpVal.isNull {
                guard let vp = vpVal.intValue, (0...MeshBudget.subdivisionLevels).contains(vp) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid viewportLevels on modifier \(id.uuidString).")
                }
                vpLevels = vp
            } else {
                vpLevels = nil
            }
            if let value = obj["pinBoundaryCorners"], value.boolValue == nil {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid pinBoundaryCorners.")
            }
            kind = .subdivide(levels: levels, viewportLevels: vpLevels, preserveBoundaries: preserve,
                              pinBoundaryCorners: obj["pinBoundaryCorners"]?.boolValue ?? false)
        case "simpleDeform":
            guard let modeStr = obj["deformMode"]?.stringValue, let mode = SimpleDeformMode(rawValue: modeStr),
                  let axisStr = obj["axis"]?.stringValue, let axis = Axis3D(rawValue: axisStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid simpleDeform modifier \(id.uuidString).")
            }
            let angleDeg = obj["angleDegrees"]?.doubleValue ?? 0.0
            let factor = obj["factor"]?.doubleValue ?? 0.0
            kind = .simpleDeform(mode: mode, axis: axis, angleDegrees: angleDeg, factor: factor)
        case "displace":
            let strength = obj["strength"]?.doubleValue ?? 0.1
            let scale = obj["noiseScale"]?.doubleValue ?? 2.5
            let octaves = max(1, min(8, obj["octaves"]?.intValue ?? 4))
            let seed = UInt32(max(0, obj["seed"]?.intValue ?? 421))
            kind = .displace(strength: strength, scale: scale, octaves: octaves, seed: seed)
        case "surface":
            guard let payload = obj["surface"] else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Missing surface parameters.")
            }
            let bytes = try CanonicalJSONEncoder.encode(payload)
            do {
                let operation = try JSONDecoder().decode(SurfaceModifier.self, from: bytes)
                // Do not drop unknown settings on re-save.
                let known = try CanonicalJSONParser.parse(data: operation.encoded(), memberName: member, limits: .default)
                guard try CanonicalJSONEncoder.encode(known) == bytes else {
                    throw PolyCoreError.invalidOperation("Unknown or invalid surface parameters.")
                }
                kind = .surface(operation)
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid surface settings: \(error)")
            }
        case "boolean":
            let opStr = obj["booleanOp"]?.stringValue ?? "difference"
            let op = BooleanOperation.fromSchemaName(opStr) ?? .difference
            let targetID = obj["targetObjectID"]?.stringValue.flatMap { ObjectID(uuidString: $0) }
            kind = .boolean(operation: op, targetObjectID: targetID)
        case "remesh":
            let voxelSize = obj["voxelSize"]?.doubleValue ?? 0.08
            let maxRes = max(16, min(192, obj["maxResolution"]?.intValue ?? 96))
            kind = .remesh(voxelSize: voxelSize, maxResolution: maxRes)
        case "decimate":
            let ratio = max(0.02, min(1.0, obj["ratio"]?.doubleValue ?? 0.5))
            let preserve = obj["preserveBoundaries"]?.boolValue ?? true
            kind = .decimate(ratio: ratio, preserveBoundaries: preserve)
        case "smooth":
            let factor = max(0.0, min(1.0, obj["factor"]?.doubleValue ?? 0.5))
            let iters = max(1, min(50, obj["iterations"]?.intValue ?? 3))
            kind = .smooth(factor: factor, iterations: iters)
        case "wireframe":
            let thickness = max(0.002, min(2.0, obj["thickness"]?.doubleValue ?? 0.04))
            let replace = obj["replaceOriginal"]?.boolValue ?? true
            kind = .wireframe(thickness: thickness, replaceOriginal: replace)
        case "screw":
            let angle = obj["angleDegrees"]?.doubleValue ?? 360.0
            let steps = max(3, min(128, obj["steps"]?.intValue ?? 24))
            let offset = obj["screwOffset"]?.doubleValue ?? 0.0
            let axis = obj["axis"]?.stringValue.flatMap { Axis3D(rawValue: $0) } ?? .y
            kind = .screw(angleDegrees: angle, steps: steps, screwOffset: offset, axis: axis)
        case "hairStrands":
            let count = Int(obj["count"]?.int64Value ?? 240)
            let length = obj["length"]?.doubleValue ?? 0.45
            let rootR = obj["rootRadius"]?.doubleValue ?? 0.025
            let segs = Int(obj["segments"]?.int64Value ?? 4)
            let grav = obj["gravity"]?.doubleValue ?? 0.28
            let curl = obj["curl"]?.doubleValue ?? 0.12
            let seed = UInt64(bitPattern: obj["seed"]?.int64Value ?? 42)
            let keep = obj["keepBase"]?.boolValue ?? true
            kind = .hairStrands(count: count, length: length, rootRadius: rootR, segments: segs, gravity: grav, curl: curl, seed: seed, keepBase: keep)
        case "particleEmitter":
            let preset = obj["preset"]?.stringValue.flatMap(ParticlePresetKind.init(rawValue:)) ?? .fountain
            let count = Int(obj["count"]?.int64Value ?? 160)
            let speed = obj["speed"]?.doubleValue ?? 3.2
            let spread = obj["spreadDegrees"]?.doubleValue ?? 28.0
            let grav = obj["gravity"]?.doubleValue ?? -9.8
            let pSize = obj["particleSize"]?.doubleValue ?? 0.09
            let life = obj["lifetime"]?.doubleValue ?? 2.4
            let seed = UInt64(bitPattern: obj["seed"]?.int64Value ?? 101)
            let keep = obj["keepBase"]?.boolValue ?? false
            kind = .particleEmitter(preset: preset, count: count, speed: speed, spreadDegrees: spread, gravity: grav, particleSize: pSize, lifetime: life, seed: seed, keepBase: keep)
        default:
            throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported modifier type '\(typeStr)'.")
        }

        let (reach, hiddenIn) = try decodeReach(obj, member: member)
        return ModifierSpec(id: id, name: name, enabled: enabled, kind: kind, reach: reach, hiddenIn: hiddenIn)
    }

    // MARK: - Hierarchy & Limit Validation (DOC-02)

    public static func validateSceneHierarchy(
        collections: [CollectionID: CollectionNode],
        objects: [ObjectID: SceneObject],
        limits: StorageLimits
    ) throws {
        if objects.count > limits.maxObjects {
            throw StorageError.limitExceeded(
                kind: "objects",
                measured: UInt64(objects.count),
                limit: UInt64(limits.maxObjects),
                member: "scene.json"
            )
        }
        // Verify collection acyclicity and depth <= maxHierarchyDepth
        for (cid, _) in collections {
            var depth = 1
            var current = collections[cid]?.parentID
            var visited = Set<CollectionID>([cid])
            while let pid = current {
                guard visited.insert(pid).inserted else {
                    throw StorageError.schemaValidationFailed(
                        member: "scene.json",
                        detail: "Cycle detected in collection hierarchy at \(cid.uuidString)."
                    )
                }
                guard let parent = collections[pid] else {
                    throw StorageError.schemaValidationFailed(
                        member: "scene.json",
                        detail: "Missing parent collection \(pid.uuidString)."
                    )
                }
                depth += 1
                if depth > limits.maxHierarchyDepth {
                    throw StorageError.limitExceeded(
                        kind: "hierarchyDepth",
                        measured: UInt64(depth),
                        limit: UInt64(limits.maxHierarchyDepth),
                        member: "scene.json"
                    )
                }
                current = parent.parentID
            }
        }

        // Verify object acyclicity and depth <= maxHierarchyDepth
        for (oid, _) in objects {
            var depth = 1
            var current = objects[oid]?.parentID
            var visited = Set<ObjectID>([oid])
            while let pid = current {
                guard visited.insert(pid).inserted else {
                    throw StorageError.schemaValidationFailed(
                        member: "scene.json",
                        detail: "Cycle detected in object transform hierarchy at \(oid.uuidString)."
                    )
                }
                guard let parent = objects[pid] else {
                    throw StorageError.schemaValidationFailed(
                        member: "scene.json",
                        detail: "Object \(oid.uuidString) references missing parent \(pid.uuidString)."
                    )
                }
                depth += 1
                if depth > limits.maxHierarchyDepth {
                    throw StorageError.limitExceeded(
                        kind: "hierarchyDepth",
                        measured: UInt64(depth),
                        limit: UInt64(limits.maxHierarchyDepth),
                        member: "scene.json"
                    )
                }
                current = parent.parentID
            }
        }
    }

    // MARK: - Skeleton, Skin Binding & Shape Key Codecs (V1.5 / Track A)

    private static let skeletonKnownKeys: Set<String> = [
        "id", "name", "joints", "poseOverrides", "ikConstraints", "rigAuthoring", "carrier", "animal", "bodyDynamics"
    ]

    public static func encodeSkeleton(
        _ skeleton: SkeletonResource,
        unknownOptionalJSON: [String: Data] = [:],
        limits: StorageLimits = .default
    ) throws -> Data {
        let member = "skeletons/\(skeleton.id.uuidString).json"

        var jointValues: [CanonicalJSONValue] = []
        jointValues.reserveCapacity(skeleton.joints.count)
        for j in skeleton.joints {
            do {
                try j.restLocalTransform.validate()
            } catch {
                throw StorageError.schemaValidationFailed(
                    member: member,
                    detail: "Joint '\(j.name)' (\(j.id.uuidString)) has invalid restLocalTransform: \(error.localizedDescription)"
                )
            }
            let m = j.inverseBindMatrix
            let invBindArr: [CanonicalJSONValue] = [
                .double(m.columns.0.x), .double(m.columns.0.y), .double(m.columns.0.z), .double(m.columns.0.w),
                .double(m.columns.1.x), .double(m.columns.1.y), .double(m.columns.1.z), .double(m.columns.1.w),
                .double(m.columns.2.x), .double(m.columns.2.y), .double(m.columns.2.z), .double(m.columns.2.w),
                .double(m.columns.3.x), .double(m.columns.3.y), .double(m.columns.3.z), .double(m.columns.3.w)
            ]
            jointValues.append(.object([
                "id": .string(j.id.uuidString),
                "name": .string(j.name.isEmpty ? "Joint" : j.name),
                "parentJointID": j.parentJointID.map { .string($0.uuidString) } ?? .null,
                "restLocalTransform": encodeTransform(j.restLocalTransform),
                "inverseBindMatrix": .array(invBindArr),
                "boneLength": .double(j.boneLength)
            ]))
        }

        var ikValues: [CanonicalJSONValue] = []
        ikValues.reserveCapacity(skeleton.ikConstraints.count)
        for c in skeleton.ikConstraints {
            var item: [String: CanonicalJSONValue] = [
                "id": .string(c.id.uuidString.lowercased()),
                "name": .string(c.name.isEmpty ? "IK" : c.name),
                "endEffectorJointID": .string(c.endEffectorJointID.uuidString),
                "chainLength": .int64(Int64(c.chainLength)),
                "targetObjectID": c.targetObjectID.map { .string($0.uuidString) } ?? .null,
                "targetWorldPosition": .vec3(c.targetWorldPosition),
                "poleTargetPosition": c.poleTargetPosition.map { .vec3($0) } ?? .null,
                "weight": .double(c.weight),
                "maxIterations": .int64(Int64(c.maxIterations))
            ]
            // Written only where it is used, so that other rigs keep their bytes.
            if let id = c.poleObjectID { item["poleObjectID"] = .string(id.uuidString) }
            if let turn = c.flatTurn { item["flatTurn"] = .quat(turn) }
            ikValues.append(.object(item))
        }

        var obj: [String: CanonicalJSONValue] = [
            "id": .string(skeleton.id.uuidString),
            "name": .string(skeleton.name.isEmpty ? "Armature" : skeleton.name),
            "joints": .array(jointValues),
            "ikConstraints": .array(ikValues)
        ]

        if let rig = skeleton.rigAuthoring {
            try skeleton.validateRig()
            obj["rigAuthoring"] = try CanonicalJSONParser.parse(
                data: JSONEncoder().encode(rig), memberName: member, limits: limits)
        }

        // Written only where it is used, so that other rigs keep their bytes.
        if let carrier = skeleton.carrier {
            var item: [String: CanonicalJSONValue] = ["objectID": .string(carrier.objectID.uuidString), "inverse": .array(carrier.inverse.values.map { .double($0 == 0 ? 0 : $0) })]
            if let clip = carrier.clipID { item["clipID"] = .string(clip.uuidString) }
            obj["carrier"] = .object(item)
        }
        if let settings = skeleton.bodyDynamics {
            try skeleton.validateRig()
            obj["bodyDynamics"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(settings), memberName: member, limits: limits)
        }
        if let animal = skeleton.animal { obj["animal"] = try CanonicalJSONParser.parse(data: JSONEncoder().encode(animal), memberName: member, limits: limits) }

        if !skeleton.poseOverrides.isEmpty {
            var overridesObj: [String: CanonicalJSONValue] = [:]
            for jid in skeleton.poseOverrides.keys.sorted() {
                if let tf = skeleton.poseOverrides[jid] {
                    do {
                        try tf.validate()
                    } catch {
                        throw StorageError.schemaValidationFailed(
                            member: member,
                            detail: "Pose override for joint \(jid.uuidString) is invalid: \(error.localizedDescription)"
                        )
                    }
                    overridesObj[jid.uuidString] = encodeTransform(tf)
                }
            }
            obj["poseOverrides"] = .object(overridesObj)
        }

        try mergeUnknownKeys(prefix: "skeleton:\(skeleton.id.uuidString):", from: unknownOptionalJSON, into: &obj, limits: limits)
        return try CanonicalJSONEncoder.encode(.object(obj), memberName: member, limits: limits)
    }

    public static func decodeSkeleton(
        from dict: [String: CanonicalJSONValue],
        expectedID: SkeletonID,
        unknownOptionalJSON: inout [String: Data],
        limits: StorageLimits = .default
    ) throws -> (skeleton: SkeletonResource, losslessUnknowns: Bool) {
        let member = "skeletons/\(expectedID.uuidString).json"

        guard let idStr = dict["id"]?.stringValue, let id = SkeletonID(uuidString: idStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing or invalid skeleton UUID 'id'.")
        }
        guard id == expectedID else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Skeleton id \(id.uuidString) does not match filename \(expectedID.uuidString).")
        }
        guard let name = dict["name"]?.stringValue, !name.isEmpty else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing skeleton 'name'.")
        }
        guard let jointsArr = dict["joints"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing array 'joints'.")
        }

        var joints: [JointNode] = []
        joints.reserveCapacity(jointsArr.count)
        var seenJointIDs = Set<JointID>()

        for (idx, jVal) in jointsArr.enumerated() {
            guard let jObj = jVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Joint \(idx) must be an object.")
            }
            guard let jidStr = jObj["id"]?.stringValue, let jid = JointID(uuidString: jidStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Joint \(idx) missing valid UUID 'id'.")
            }
            guard seenJointIDs.insert(jid).inserted else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Duplicate joint id \(jid.uuidString).")
            }
            guard let jName = jObj["name"]?.stringValue, !jName.isEmpty else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Joint \(jid.uuidString) missing 'name'.")
            }
            let parentJointID: JointID? = try decodeNullableEntityID(jObj["parentJointID"], key: "parentJointID", member: member)
            guard let tfVal = jObj["restLocalTransform"] else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Joint \(jid.uuidString) missing 'restLocalTransform'.")
            }
            let restTransform = try decodeTransform(tfVal, member: member, path: "$.joints[\(idx)].restLocalTransform")

            guard let invArr = jObj["inverseBindMatrix"]?.arrayValue, invArr.count == 16 else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Joint \(jid.uuidString) requires 16-element 'inverseBindMatrix'.")
            }
            var doubles: [Double] = []
            doubles.reserveCapacity(16)
            for item in invArr {
                guard let d = item.doubleValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Non-finite value in inverseBindMatrix on joint \(jid.uuidString).")
                }
                doubles.append(d)
            }
            let invBind = simd_double4x4(columns: (
                SIMD4<Double>(doubles[0], doubles[1], doubles[2], doubles[3]),
                SIMD4<Double>(doubles[4], doubles[5], doubles[6], doubles[7]),
                SIMD4<Double>(doubles[8], doubles[9], doubles[10], doubles[11]),
                SIMD4<Double>(doubles[12], doubles[13], doubles[14], doubles[15])
            ))
            let boneLength = jObj["boneLength"]?.doubleValue ?? 0.5
            guard boneLength.isFinite && boneLength > 0.0 else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'boneLength' on joint \(jid.uuidString).")
            }

            joints.append(JointNode(
                id: jid,
                name: jName,
                parentJointID: parentJointID,
                restLocalTransform: restTransform,
                inverseBindMatrix: invBind,
                boneLength: boneLength
            ))
        }

        var poseOverrides: [JointID: Transform] = [:]
        if let overridesVal = dict["poseOverrides"], !overridesVal.isNull {
            guard let overridesObj = overridesVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "'poseOverrides' must be an object.")
            }
            for (k, v) in overridesObj {
                guard let jid = JointID(uuidString: k) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid joint UUID '\(k)' in poseOverrides.")
                }
                poseOverrides[jid] = try decodeTransform(v, member: member, path: "$.poseOverrides.\(k)")
            }
        }

        var ikConstraints: [IKConstraint] = []
        if let ikVal = dict["ikConstraints"], !ikVal.isNull {
            guard let ikArr = ikVal.arrayValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "'ikConstraints' must be an array.")
            }
            ikConstraints.reserveCapacity(ikArr.count)
            for (idx, item) in ikArr.enumerated() {
                guard let cObj = item.objectValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "IK constraint \(idx) must be an object.")
                }
                guard let cidStr = cObj["id"]?.stringValue, let cid = UUID(uuidString: cidStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "IK constraint \(idx) missing valid UUID 'id'.")
                }
                let cName = cObj["name"]?.stringValue ?? "IK"
                guard let eeStr = cObj["endEffectorJointID"]?.stringValue,
                      let eeID = JointID(uuidString: eeStr) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "IK constraint \(idx) missing valid 'endEffectorJointID'.")
                }
                let chainLength = cObj["chainLength"]?.intValue ?? 2
                let targetObjectID: ObjectID? = try decodeNullableEntityID(cObj["targetObjectID"], key: "targetObjectID", member: member)
                guard let targetPosVal = cObj["targetWorldPosition"] else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "IK constraint \(idx) missing 'targetWorldPosition'.")
                }
                let targetWorldPosition = try targetPosVal.asVec3(member: member, path: "$.ikConstraints[\(idx)].targetWorldPosition")
                let poleTargetPosition: SIMD3<Double>?
                if let pVal = cObj["poleTargetPosition"], !pVal.isNull {
                    poleTargetPosition = try pVal.asVec3(member: member, path: "$.ikConstraints[\(idx)].poleTargetPosition")
                } else {
                    poleTargetPosition = nil
                }
                let weight = cObj["weight"]?.doubleValue ?? 1.0
                let maxIterations = cObj["maxIterations"]?.intValue ?? 12
                ikConstraints.append(IKConstraint(
                    id: cid,
                    name: cName,
                    endEffectorJointID: eeID,
                    chainLength: chainLength,
                    targetObjectID: targetObjectID,
                    targetWorldPosition: targetWorldPosition,
                    poleTargetPosition: poleTargetPosition,
                    weight: weight,
                    maxIterations: maxIterations,
                    poleObjectID: try decodeNullableEntityID(cObj["poleObjectID"], key: "poleObjectID", member: member),
                    flatTurn: try decodeFlatTurn(cObj["flatTurn"], index: idx, member: member)
                ))
            }
        }

        let lossless = captureUnknownKeys(
            from: dict,
            knownKeys: skeletonKnownKeys,
            prefix: "skeleton:\(id.uuidString):",
            into: &unknownOptionalJSON,
            limits: limits
        )

        var skeleton = SkeletonResource(
            id: id,
            name: name,
            joints: joints,
            poseOverrides: poseOverrides,
            ikConstraints: ikConstraints
        )
        if let value = dict["rigAuthoring"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(value, memberName: member, limits: limits)
                let rig = try JSONDecoder().decode(RigAuthoring.self, from: bytes)
                let known = try CanonicalJSONParser.parse(
                    data: JSONEncoder().encode(rig), memberName: member, limits: limits)
                guard try CanonicalJSONEncoder.encode(known, memberName: member, limits: limits) == bytes else {
                    throw PolyCoreError.invalidOperation("Unknown rig fields would be lost on save.")
                }
                skeleton.rigAuthoring = rig
                try skeleton.validateRig()
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid rig authoring data: \(error)")
            }
        }
        if let value = dict["carrier"] {
            guard let item = value.objectValue, Set(item.keys).subtracting(["clipID"]) == ["objectID", "inverse"], let id = item["objectID"]?.stringValue.flatMap({ ObjectID(uuidString: $0) }),
                  let numbers = item["inverse"]?.arrayValue?.compactMap(\.doubleValue), let inverse = try? ChildOfInverse(values: numbers) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "The carrier needs an object and an affine inverse.")
            }
            let clip = item["clipID"]?.stringValue.flatMap { ClipID(uuidString: $0) }
            guard item["clipID"] == nil || clip != nil else { throw StorageError.schemaValidationFailed(member: member, detail: "The clip of a figure needs an id.") }
            skeleton.carrier = RigCarrier(objectID: id, inverse: inverse, clipID: clip)
        }
        if let value = dict["bodyDynamics"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(value, memberName: member, limits: limits)
                let settings = try JSONDecoder().decode([DynamicBone.Control].self, from: bytes)
                let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(settings), memberName: member, limits: limits)
                guard try CanonicalJSONEncoder.encode(known, memberName: member, limits: limits) == bytes else {
                    throw PolyCoreError.invalidOperation("Unrecognized body dynamics settings.")
                }
                skeleton.bodyDynamics = settings
                try skeleton.validateRig()
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid body dynamics: \(error)")
            }
        }
        if let value = dict["animal"] {
            do {
                let bytes = try CanonicalJSONEncoder.encode(value, memberName: member, limits: limits), animal = try JSONDecoder().decode(AnimalRecord.self, from: bytes)
                let known = try CanonicalJSONParser.parse(data: JSONEncoder().encode(animal), memberName: member, limits: limits)
                guard try CanonicalJSONEncoder.encode(known, memberName: member, limits: limits) == bytes else { throw PolyCoreError.invalidOperation("Unknown settings would be lost on save.") }
                skeleton.animal = animal
                try skeleton.validateRig()
            } catch {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid settings of an animal: \(error)")
            }
        }
        return (skeleton, lossless)
    }

    private static func encodeTransform(_ tf: Transform) -> CanonicalJSONValue {
        .object([
            "translation": .vec3(tf.translation),
            "rotation": .quat(tf.rotation),
            "scale": .vec3(tf.scale)
        ])
    }

    private static func decodeTransform(
        _ value: CanonicalJSONValue,
        member: String,
        path: String
    ) throws -> Transform {
        guard let tfObj = value.objectValue,
              let tVal = tfObj["translation"],
              let rVal = tfObj["rotation"],
              let sVal = tfObj["scale"] else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Missing valid transform at \(path).")
        }
        let t = try tVal.asVec3(member: member, path: "\(path).translation")
        let r = try rVal.asQuat(member: member, path: "\(path).rotation")
        let s = try sVal.asVec3(member: member, path: "\(path).scale")
        let tf = Transform(translation: t, rotation: r, scale: s)
        do {
            try tf.validate()
        } catch {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid transform at \(path): \(error.localizedDescription)")
        }
        return tf
    }

    private static func encodeSkinBinding(_ binding: MeshSkinBinding) -> CanonicalJSONValue {
        var weightsObj: [String: CanonicalJSONValue] = [:]
        let compact = binding.usesCompactWeights
        weightsObj.reserveCapacity(binding.vertexWeights.count)
        for vid in binding.vertexWeights.keys.sorted() {
            if let inf = binding.vertexWeights[vid] {
                if compact, let joint = inf.rigidJointForStorage {
                    weightsObj[String(vid)] = .int64(Int64(joint))
                    continue
                }
                if inf.usesMore {
                    weightsObj[String(vid)] = .object(["jointIndices": .array(inf.slots.map { .int64(Int64(inf.joint($0))) }), "weights": .array(inf.slots.map { .double(Double(inf.share($0))) })])
                    continue
                }
                weightsObj[String(vid)] = .object([
                    "jointIndices": .array([
                        .int64(Int64(inf.jointIndices.x)),
                        .int64(Int64(inf.jointIndices.y)),
                        .int64(Int64(inf.jointIndices.z)),
                        .int64(Int64(inf.jointIndices.w))
                    ]),
                    "weights": .array([
                        .double(Double(inf.weights.x)),
                        .double(Double(inf.weights.y)),
                        .double(Double(inf.weights.z)),
                        .double(Double(inf.weights.w))
                    ])
                ])
            }
        }
        return .object([
            "skeletonID": .string(binding.skeletonID.uuidString),
            "useDualQuaternion": .bool(binding.useDualQuaternion),
            "vertexWeights": .object(weightsObj)
        ])
    }

    private static func decodeSkinBinding(
        _ value: CanonicalJSONValue,
        member: String, decodedRigidWeight: inout Bool
    ) throws -> MeshSkinBinding {
        guard let obj = value.objectValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "'skinBinding' must be an object.")
        }
        guard let skelIDStr = obj["skeletonID"]?.stringValue,
              let skeletonID = SkeletonID(uuidString: skelIDStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "skinBinding missing valid UUID 'skeletonID'.")
        }
        let useDualQuaternion = obj["useDualQuaternion"]?.boolValue ?? false
        var vertexWeights: [UInt64: VertexSkinInfluence] = [:]
        if let vwVal = obj["vertexWeights"], !vwVal.isNull {
            guard let vwObj = vwVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "skinBinding 'vertexWeights' must be an object.")
            }
            vertexWeights.reserveCapacity(vwObj.count)
            for (k, v) in vwObj {
                guard let vid = CanonicalJSONValue.parseUInt64DecimalString(k) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UInt64 vertex key '\(k)' in skinBinding.")
                }
                if let index = v.int64Value {
                    // A scalar replaces exactly one record. Never expand an
                    // untrusted count or assume contiguous vertex identifiers.
                    guard let joint = UInt16(exactly: index) else {
                        throw StorageError.schemaValidationFailed(member: member, detail: "Invalid rigid joint at vertex \(k).")
                    }
                    decodedRigidWeight = true
                    vertexWeights[vid] = VertexSkinInfluence(jointIndices: [joint, 0, 0, 0])
                    continue
                }
                if let fields = v.objectValue, let joints = fields["jointIndices"]?.arrayValue, joints.count == VertexSkinInfluence.most {
                    vertexWeights[vid] = try decodeEightBones(joints, fields["weights"]?.arrayValue ?? [], vertex: k, member: member)
                    continue
                }
                guard let infObj = v.objectValue,
                      let jArr = infObj["jointIndices"]?.arrayValue, jArr.count == 4,
                      let wArr = infObj["weights"]?.arrayValue, wArr.count == 4 else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid skin influence for vertex \(k).")
                }
                guard let j0 = jArr[0].intValue, (0...Int(UInt16.max)).contains(j0),
                      let j1 = jArr[1].intValue, (0...Int(UInt16.max)).contains(j1),
                      let j2 = jArr[2].intValue, (0...Int(UInt16.max)).contains(j2),
                      let j3 = jArr[3].intValue, (0...Int(UInt16.max)).contains(j3),
                      let w0 = wArr[0].doubleValue,
                      let w1 = wArr[1].doubleValue,
                      let w2 = wArr[2].doubleValue,
                      let w3 = wArr[3].doubleValue else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid joint indices or weights for vertex \(k).")
                }
                let weights = SIMD4<Float>(Float(w0),Float(w1),Float(w2),Float(w3))
                let sum = weights.x + weights.y + weights.z + weights.w
                guard sum.isFinite else {
                    throw StorageError.schemaValidationFailed(member:member, detail:"Unrepresentable skin influence.")
                }
                var influence = VertexSkinInfluence(
                    jointIndices: SIMD4<UInt16>(UInt16(j0), UInt16(j1), UInt16(j2), UInt16(j3)),
                    weights: weights
                )
                // A second normalization of valid Float weights can alternate
                // between two adjacent values, changing a rig's baseline hash.
                if weights.min() >= 0, abs(sum - 1) <= 3 * Float.ulpOfOne { influence.weights = weights }
                vertexWeights[vid] = influence
            }
        }
        return MeshSkinBinding(
            skeletonID: skeletonID,
            vertexWeights: vertexWeights,
            useDualQuaternion: useDualQuaternion
        )
    }

    /// A point with more than four bones. The values are kept as they are, because bringing them to a sum of one again could change them.
    private static func decodeEightBones(_ bones: [CanonicalJSONValue], _ shares: [CanonicalJSONValue], vertex: String, member: String) throws -> VertexSkinInfluence {
        func invalid() -> StorageError { .schemaValidationFailed(member: member, detail: "Invalid skin influence for vertex \(vertex).") }
        var joints = SIMD8<UInt16>.zero, weights = SIMD8<Float>.zero
        guard shares.count == bones.count else { throw invalid() }
        for k in bones.indices {
            guard let joint = bones[k].intValue.flatMap({ UInt16(exactly: $0) }), let share = shares[k].doubleValue.map({ Float($0) }), (0...1).contains(share) else { throw invalid() }
            joints[k] = joint
            weights[k] = share
        }
        let point = VertexSkinInfluence(exactly: joints, weights: weights)
        guard point.usesMore, abs(weights.sum() - 1) <= 1e-5 else { throw invalid() }
        return point
    }

    private static func encodeShapeKey(_ key: ShapeKey, allowIndexing: Bool, shortenIDs: Bool) -> CanonicalJSONValue {
        let deltas: CanonicalJSONValue
        if allowIndexing, let packed = IndexedShapeDeltas.pack(key.vertexDeltas, shortenIDs: shortenIDs) {
            deltas = .string(packed)
        } else {
            var fields = [String: CanonicalJSONValue]()
            fields.reserveCapacity(key.vertexDeltas.count)
            for (id, delta) in key.vertexDeltas { fields[String(id)] = .vec3(delta) }
            deltas = .object(fields)
        }
        var result: [String: CanonicalJSONValue] = [
            "id": .string(key.id.uuidString),
            "name": .string(key.name.isEmpty ? "ShapeKey" : key.name),
            "weight": .double(key.weight),
            "vertexDeltas": deltas
        ]
        key.packTools(into: &result)
        return .object(result)
    }

    private static func decodeShapeKey(
        _ value: CanonicalJSONValue,
        member: String
    ) throws -> ShapeKey {
        guard let obj = value.objectValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "ShapeKey entry must be an object.")
        }
        guard let idStr = obj["id"]?.stringValue, let id = ShapeKeyID(uuidString: idStr) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "ShapeKey missing valid UUID 'id'.")
        }
        let name = obj["name"]?.stringValue ?? "ShapeKey"
        let tools = try ShapeKey.unpackTools(obj, member: member)
        guard let weight = obj["weight"]?.doubleValue, tools.range.contains(weight) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "ShapeKey \(id.uuidString) has invalid 'weight'.")
        }
        var deltas: [UInt64: SIMD3<Double>] = [:]
        if let packed = obj["vertexDeltas"]?.stringValue {
            deltas = try IndexedShapeDeltas.unpack(packed, member: member)
        } else if let dVal = obj["vertexDeltas"], !dVal.isNull {
            guard let dObj = dVal.objectValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "ShapeKey \(id.uuidString) 'vertexDeltas' must be an object.")
            }
            deltas.reserveCapacity(dObj.count)
            for (k, v) in dObj {
                guard let vid = CanonicalJSONValue.parseUInt64DecimalString(k) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UInt64 vertex key '\(k)' in ShapeKey \(id.uuidString).")
                }
                deltas[vid] = try v.asVec3(member: member, path: "shapeKey.vertexDeltas.\(k)")
            }
        }
        return ShapeKey(id: id, name: name, weight: weight, vertexDeltas: deltas, range: tools.range,
                        isMuted: tools.muted, isSolo: tools.solo, basis: tools.basis, area: tools.area)
    }

    // MARK: - Procedural Node Graph Codecs (V1.6 / Track C)

    private static func encodeNodeValue(_ value: NodeValue) -> CanonicalJSONValue {
        switch value {
        case .float(let d):
            return .object(["type": .string("float"), "value": .double(d)])
        case .int(let i):
            return .object(["type": .string("int"), "value": .int64(Int64(i))])
        case .bool(let b):
            return .object(["type": .string("bool"), "value": .bool(b)])
        case .vec3(let v):
            return .object(["type": .string("vec3"), "value": .vec3(v)])
        case .color(let c):
            return .object(["type": .string("color"), "value": .vec4(c)])
        case .string(let s):
            return .object(["type": .string("string"), "value": .string(s)])
        }
    }

    private static func decodeNodeValue(
        _ value: CanonicalJSONValue,
        member: String,
        path: String
    ) throws -> NodeValue {
        guard let obj = value.objectValue,
              let typeStr = obj["type"]?.stringValue,
              let inner = obj["value"] else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid node parameter value at \(path).")
        }
        switch typeStr {
        case "float":
            guard let d = inner.doubleValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Expected finite float at \(path).")
            }
            return .float(d)
        case "int":
            guard let i = inner.intValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Expected integer at \(path).")
            }
            return .int(i)
        case "bool":
            guard let b = inner.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Expected boolean at \(path).")
            }
            return .bool(b)
        case "vec3":
            return .vec3(try inner.asVec3(member: member, path: path))
        case "color":
            return .color(try inner.asVec4(member: member, path: path))
        case "string":
            guard let s = inner.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Expected string at \(path).")
            }
            return .string(s)
        default:
            throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported node value type '\(typeStr)' at \(path).")
        }
    }

    private static func encodeNodeLink(_ link: NodeLink) -> CanonicalJSONValue {
        .object([
            "id": .string(link.id.uuidString.lowercased()),
            "fromNodeID": .string(link.fromNodeID.uuidString),
            "fromSocket": .string(link.fromSocket),
            "toNodeID": .string(link.toNodeID.uuidString),
            "toSocket": .string(link.toSocket)
        ])
    }

    private static func decodeNodeLink(_ value: CanonicalJSONValue, member: String) throws -> NodeLink {
        guard let obj = value.objectValue,
              let idStr = obj["id"]?.stringValue, let id = UUID(uuidString: idStr),
              let fromStr = obj["fromNodeID"]?.stringValue, let fromID = NodeID(uuidString: fromStr),
              let fromSocket = obj["fromSocket"]?.stringValue,
              let toStr = obj["toNodeID"]?.stringValue, let toID = NodeID(uuidString: toStr),
              let toSocket = obj["toSocket"]?.stringValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid node link entry.")
        }
        return NodeLink(id: id, fromNodeID: fromID, fromSocket: fromSocket, toNodeID: toID, toSocket: toSocket)
    }

    private static func encodeGeometryNodeGraph(_ graph: GeometryNodeGraph, limits: StorageLimits) throws -> CanonicalJSONValue {
        try graph.validateForEvaluation()
        let nodeValues: [CanonicalJSONValue] = try graph.nodes.map { node in
            var paramsObj: [String: CanonicalJSONValue] = [:]
            paramsObj.reserveCapacity(node.parameters.count)
            for k in node.parameters.keys.sorted() {
                if let v = node.parameters[k] {
                    paramsObj[k] = encodeNodeValue(v)
                }
            }
            var properties: [String: CanonicalJSONValue] = [
                "id": .string(node.id.uuidString),
                "name": .string(node.name),
                "kind": .string(node.kind.rawValue),
                "canvasPosition": .array([.double(node.canvasPosition.x), .double(node.canvasPosition.y)]),
                "parameters": .object(paramsObj)
            ]
            if node.muted { properties["muted"] = .bool(true) }
            if let group = node.group { properties["group"] = .string(group.uuidString) }
            if let each = node.each {
                properties["each"] = .object(try CanonicalJSONParser.parseObject(data: JSONEncoder().encode(each), memberName: "scene.json", limits: limits))
            }
            if let fields = node.fields {
                let encoder = JSONEncoder()
                encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
                let payload = try encoder.encode(fields)
                properties["fields"] = .object(try CanonicalJSONParser.parseObject(data: payload,
                    memberName: "scene.json", limits: limits))
            }
            return .object(properties)
        }
        var encoded: [String: CanonicalJSONValue] = [
            "id": .string(graph.id.uuidString),
            "name": .string(graph.name),
            "nodes": .array(nodeValues),
            "links": .array(graph.links.map { encodeNodeLink($0) })
        ]
        if graph.formatVersion != 1 { encoded["formatVersion"] = .int64(Int64(graph.formatVersion)) }
        if !graph.inputs.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoded["inputs"] = .array(try graph.inputs.map {
                .object(try CanonicalJSONParser.parseObject(data: try encoder.encode($0), memberName: "scene.json", limits: limits))
            })
        }
        if !graph.inputColors.isEmpty { encoded["inputColors"] = .object(graph.inputColors.mapValues { .int64(Int64($0)) }) }
        if !graph.inputValues.isEmpty { encoded["inputValues"] = .object(graph.inputValues.mapValues(encodeNodeValue)) }
        if !graph.groups.isEmpty {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            encoded["groups"] = .array(try graph.groups.map {
                .object(try CanonicalJSONParser.parseObject(data: try encoder.encode($0), memberName: "scene.json", limits: limits))
            })
        }
        return .object(encoded)
    }

    private static func decodeGeometryNodeGraph(_ value: CanonicalJSONValue, member: String,
                                                limits: StorageLimits, lossless: inout Bool) throws -> GeometryNodeGraph {
        guard let obj = value.objectValue,
              let idStr = obj["id"]?.stringValue, let id = NodeGraphID(uuidString: idStr),
              let nodesArr = obj["nodes"]?.arrayValue,
              let linksArr = obj["links"]?.arrayValue, nodesArr.count <= 16384, linksArr.count <= 65536 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'geometryGraph' object.")
        }
        let version = obj["formatVersion"]?.intValue ?? (obj["formatVersion"] == nil ? 1 : -1)
        guard (1...2).contains(version) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported geometry graph version.")
        }
        let name = obj["name"]?.stringValue ?? "Geometry Nodes"
        var nodes: [GeometryNode] = []
        nodes.reserveCapacity(nodesArr.count)
        for (idx, item) in nodesArr.enumerated() {
            guard let nObj = item.objectValue,
                  let nidStr = nObj["id"]?.stringValue, let nid = NodeID(uuidString: nidStr),
                  let kindStr = nObj["kind"]?.stringValue, let kind = GeometryNodeKind(rawValue: kindStr) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid geometry node at index \(idx).")
            }
            let nName = nObj["name"]?.stringValue ?? kind.rawValue
            let canvasPos: SIMD2<Double>
            if let posArr = nObj["canvasPosition"]?.arrayValue, posArr.count == 2,
               let px = posArr[0].doubleValue, let py = posArr[1].doubleValue {
                canvasPos = SIMD2<Double>(px, py)
            } else {
                canvasPos = .zero
            }
            var params: [String: NodeValue] = [:]
            if let pObj = nObj["parameters"]?.objectValue {
                params.reserveCapacity(pObj.count)
                for (pk, pv) in pObj {
                    params[pk] = try decodeNodeValue(pv, member: member, path: "geometryGraph.nodes[\(idx)].parameters.\(pk)")
                }
            }
            var fields: GeometryFieldProgram?
            if let raw = nObj["fields"] {
                let bytes = try CanonicalJSONEncoder.encode(raw, memberName: member, limits: limits)
                do {
                    fields = try JSONDecoder().decode(GeometryFieldProgram.self, from: bytes)
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid fields on '\(nName)'.")
                }
            }
            guard nObj["muted"] == nil || nObj["muted"]?.boolValue != nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid mute state on '\(nName)'.")
            }
            var group: NodeGroupID?
            if let raw = nObj["group"] {
                guard let known = raw.stringValue.flatMap(NodeGroupID.init(uuidString:)) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid group on '\(nName)'.")
                }
                group = known
            }
            var each: GeometryEachPart?
            if let raw = nObj["each"] {
                do { each = try JSONDecoder().decode(GeometryEachPart.self, from: try CanonicalJSONEncoder.encode(raw, memberName: member, limits: limits)) } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid choice of parts on '\(nName)'.")
                }
            }
            nodes.append(GeometryNode(id: nid, name: nName, kind: kind, canvasPosition: canvasPos,
                                      parameters: params, fields: fields, muted: nObj["muted"]?.boolValue ?? false, group: group, each: each))
        }
        var links: [NodeLink] = []
        links.reserveCapacity(linksArr.count)
        for item in linksArr {
            links.append(try decodeNodeLink(item, member: member))
        }
        var inputs: [GeometryGraphInput] = []
        if let raw = obj["inputs"] {
            guard let items = raw.arrayValue, items.count <= GeometryNodeGraph.inputLimit else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid inputs on '\(name)'.")
            }
            for item in items {
                do {
                    inputs.append(try JSONDecoder().decode(GeometryGraphInput.self,
                                                           from: try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)))
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid input on '\(name)'.")
                }
            }
        }
        var inputValues: [String: NodeValue] = [:]
        if let raw = obj["inputValues"] {
            guard let items = raw.objectValue, items.count <= GeometryNodeGraph.inputLimit else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid input values on '\(name)'.")
            }
            for (key, value) in items {
                inputValues[key] = try decodeNodeValue(value, member: member, path: "geometryGraph.inputValues.\(key)")
            }
        }
        var inputColors: [String: Int] = [:]
        if let raw = obj["inputColors"] {
            guard let items = raw.objectValue, items.count <= GeometryNodeGraph.inputLimit else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid palette colors on '\(name)'.")
            }
            for (key, value) in items {
                guard let slot = value.int64Value, (0..<Int64(ProjectPalette.maximumColors)).contains(slot) else {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid palette color on '\(name)'.")
                }
                inputColors[key] = Int(slot)
            }
        }
        var groups: [GeometryNodeGroup] = []
        if let raw = obj["groups"] {
            guard let items = raw.arrayValue, items.count <= GeometryNodeGraph.groupLimit else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid groups on '\(name)'.")
            }
            for item in items {
                do {
                    groups.append(try JSONDecoder().decode(GeometryNodeGroup.self,
                                                           from: try CanonicalJSONEncoder.encode(item, memberName: member, limits: limits)))
                } catch {
                    throw StorageError.schemaValidationFailed(member: member, detail: "Invalid group on '\(name)'.")
                }
            }
        }
        var graph = GeometryNodeGraph(id: id, name: name, nodes: nodes, links: links, formatVersion: version,
                                      inputs: inputs, inputValues: inputValues, groups: groups)
        graph.inputColors = inputColors
        let encoded = try encodeGeometryNodeGraph(graph, limits: limits)
        var normalized = obj
        if version == 1 { normalized["formatVersion"] = nil }
        normalized["nodes"] = .array(nodesArr.map { value in
            guard var node = value.objectValue, node["muted"]?.boolValue == false else { return value }
            node["muted"] = nil
            return .object(node)
        })
        if hasUnknownFields(.object(normalized), comparedTo: encoded) { lossless = false }
        return graph
    }

    /// Protects nested additions by newer readers, including socket defaults
    /// and group definitions that Codable would otherwise drop on resave.
    private static func hasUnknownFields(_ input: CanonicalJSONValue, comparedTo output: CanonicalJSONValue) -> Bool {
        switch (input, output) {
        case (.array(let a), .array(let b)):
            return a.count != b.count || zip(a,b).contains { hasUnknownFields($0, comparedTo: $1) }
        case (.object(let a), .object(let b)):
            return a.contains { key, value in
                guard let known = b[key] else { return true }
                return hasUnknownFields(value, comparedTo: known)
            }
        default: return false
        }
    }

    private static func encodeShaderNodeGraph(_ graph: ShaderNodeGraph, limits: StorageLimits) throws -> CanonicalJSONValue {
        if let program = graph.program {
            guard graph.maps == nil, graph.colorGroup == nil else { throw MaterialNodeSchema.failure("A typed shader cannot also have images made from nodes.", "shaderGraph") }
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
            let fields = try CanonicalJSONParser.parseObject(data: encoder.encode(program),
                                                            memberName: "shaderGraph", limits: limits)
            return .object(["formatVersion": .int64(2), "id": .string(graph.id.uuidString),
                            "name": .string(graph.name), "program": .object(fields)])
        }
        let nodeValues: [CanonicalJSONValue] = graph.nodes.map { node in
            var paramsObj: [String: CanonicalJSONValue] = [:]
            paramsObj.reserveCapacity(node.parameters.count)
            for k in node.parameters.keys.sorted() {
                if let v = node.parameters[k] {
                    paramsObj[k] = encodeNodeValue(v)
                }
            }
            var fields: [String: CanonicalJSONValue] = [
                "id": .string(node.id.uuidString),
                "name": .string(node.name),
                "kind": .string(node.kind.rawValue),
                "canvasPosition": .array([.double(node.canvasPosition.x), .double(node.canvasPosition.y)]),
                "parameters": .object(paramsObj)
            ]
            if let texture = node.texture { fields["texture"] = MaterialNodeSchema.encode(texture) }
            return .object(fields)
        }
        var encoded: [String: CanonicalJSONValue] = [
            "id": .string(graph.id.uuidString),
            "name": .string(graph.name),
            "nodes": .array(nodeValues),
            "links": .array(graph.links.map { encodeNodeLink($0) })
        ]
        if let group = graph.colorGroup { encoded["colorGroup"] = .string(group.uuidString) }
        if let maps = graph.maps { encoded["maps"] = MaterialNodeSchema.encode(maps) }
        return .object(encoded)
    }

    private static func decodeShaderNodeGraph(_ value: CanonicalJSONValue, member: String,
                                              limits: StorageLimits) throws -> ShaderNodeGraph {
        if let obj = value.objectValue, obj["formatVersion"] != nil || obj["program"] != nil {
            guard obj["maps"] == nil, obj["colorGroup"] == nil else { throw MaterialNodeSchema.failure("A typed shader cannot also have images made from nodes.", member) }
            guard obj["formatVersion"]?.intValue == 2, let raw = obj["program"],
                  let idString = obj["id"]?.stringValue, let id = NodeGraphID(uuidString: idString),
                  let name = obj["name"]?.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Unsupported typed shader graph.")
            }
            let bytes = try CanonicalJSONEncoder.encode(raw, memberName: member, limits: limits)
            let program = try JSONDecoder().decode(MaterialProgram.self, from: bytes)
            return ShaderNodeGraph(id: id, name: name, program: program)
        }
        guard let obj = value.objectValue,
              let idStr = obj["id"]?.stringValue, let id = NodeGraphID(uuidString: idStr),
              let nodesArr = obj["nodes"]?.arrayValue,
              let linksArr = obj["links"]?.arrayValue else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid 'shaderGraph' object.")
        }
        let name = obj["name"]?.stringValue ?? "Shader Nodes"
        var nodes: [ShaderNode] = []
        nodes.reserveCapacity(nodesArr.count)
        for (idx, item) in nodesArr.enumerated() {
            guard let nObj = item.objectValue,
                  let nidStr = nObj["id"]?.stringValue, let nid = NodeID(uuidString: nidStr),
                  let kindStr = nObj["kind"]?.stringValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid shader node at index \(idx).")
            }
            guard let kind = ShaderNodeKind(rawValue: kindStr) else {
                throw MaterialNodeSchema.failure("Unknown shader node kind '\(kindStr.prefix(64))' at index \(idx).", member)
            }
            let nName = nObj["name"]?.stringValue ?? kind.rawValue
            let canvasPos: SIMD2<Double>
            if let posArr = nObj["canvasPosition"]?.arrayValue, posArr.count == 2,
               let px = posArr[0].doubleValue, let py = posArr[1].doubleValue {
                canvasPos = SIMD2<Double>(px, py)
            } else {
                canvasPos = .zero
            }
            var params: [String: NodeValue] = [:]
            if let pObj = nObj["parameters"]?.objectValue {
                params.reserveCapacity(pObj.count)
                for (pk, pv) in pObj {
                    params[pk] = try decodeNodeValue(pv, member: member, path: "shaderGraph.nodes[\(idx)].parameters.\(pk)")
                }
            }
            nodes.append(ShaderNode(id: nid, name: nName, kind: kind, canvasPosition: canvasPos, parameters: params,
                                    texture: try nObj["texture"].map { try MaterialNodeSchema.texture($0, member: member) }))
        }
        var links: [NodeLink] = []
        links.reserveCapacity(linksArr.count)
        for item in linksArr {
            links.append(try decodeNodeLink(item, member: member))
        }
        var graph = ShaderNodeGraph(id: id, name: name, nodes: nodes, links: links,
                                    maps: try obj["maps"].map { try MaterialNodeSchema.maps($0, member: member) })
        if let value = obj["colorGroup"] {
            guard let group = value.stringValue.flatMap(NodeGraphID.init(uuidString:)) else {
                throw MaterialNodeSchema.failure("Invalid material color group.", member)
            }
            graph.colorGroup = group
        }
        return graph
    }

    /// The turn at which a foot stands flat. Anything that is not a rotation is damage.
    private static func decodeFlatTurn(_ value: CanonicalJSONValue?, index: Int, member: String) throws -> Quatd? {
        guard let value, !value.isNull else { return nil }
        let turn = try value.asQuat(member: member, path: "$.ikConstraints[\(index)].flatTurn")
        guard let unit = turn.normalized(), abs(Quatd.dot(turn, turn) - 1) < 1e-3 else {
            throw StorageError.schemaValidationFailed(member: member, detail: "IK constraint \(index) has a 'flatTurn' that is not a rotation.")
        }
        return abs(Quatd.dot(turn, turn) - 1) < 1e-12 ? turn : unit
    }

    private static func decodeNullableEntityID<ID: EntityID>(
        _ value: CanonicalJSONValue?,
        key: String,
        member: String
    ) throws -> ID? {
        guard let value, !value.isNull else { return nil }
        guard let str = value.stringValue, let id = ID(uuidString: str) else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid UUID for field '\(key)'.")
        }
        return id
    }

    // MARK: - V9.2 Object Constraints Codec (Backward-Compatible)

    private static func encodeConstraint(_ c: ObjectConstraint) -> CanonicalJSONValue {
        var dict: [String: CanonicalJSONValue] = [
            "id": .string(c.id.uuidString),
            "name": .string(c.name),
            "enabled": .bool(c.enabled),
            "influence": .double(c.influence),
            "kind": .string(c.kind.schemaName)
        ]
        switch c.kind {
        case .childOf(let target, let inverse):
            dict["targetObjectID"] = .string(target.uuidString)
            dict["inverse"] = .array(inverse.values.map { .double($0) })
        case .attachToBone(let attachment):
            dict["skeletonID"] = .string(attachment.bone.skeletonID.uuidString)
            dict["jointID"] = .string(attachment.bone.jointID.uuidString)
            if let character = attachment.bone.characterID { dict["characterID"] = .string(character.uuidString) }
            dict["offset"] = .array(attachment.offset.values.map { .double($0) })
        case .trackTo(let target, let trackAxis, let upAxis):
            dict["targetObjectID"] = target.map { .string($0.uuidString) } ?? .null
            dict["trackAxis"] = .string(trackAxis.rawValue)
            dict["upAxis"] = .string(upAxis.rawValue)
        case .copyLocation(let target, let ux, let uy, let uz, let offset):
            dict["targetObjectID"] = target.map { .string($0.uuidString) } ?? .null
            dict["useX"] = .bool(ux); dict["useY"] = .bool(uy); dict["useZ"] = .bool(uz)
            dict["offset"] = .vec3(offset)
        case .copyRotation(let target, let ux, let uy, let uz):
            dict["targetObjectID"] = target.map { .string($0.uuidString) } ?? .null
            dict["useX"] = .bool(ux); dict["useY"] = .bool(uy); dict["useZ"] = .bool(uz)
        case .copyScale(let target, let ux, let uy, let uz):
            dict["targetObjectID"] = target.map { .string($0.uuidString) } ?? .null
            dict["useX"] = .bool(ux); dict["useY"] = .bool(uy); dict["useZ"] = .bool(uz)
        case .limitLocation(let minV, let maxV):
            if let minV { dict["min"] = .vec3(minV) }
            if let maxV { dict["max"] = .vec3(maxV) }
        case .limitRotation(let minD, let maxD):
            if let minD { dict["minDegrees"] = .vec3(minD) }
            if let maxD { dict["maxDegrees"] = .vec3(maxD) }
        case .orbitAround(let target, let radius, let speed, let axis, let phase):
            dict["targetObjectID"] = target.map { .string($0.uuidString) } ?? .null
            dict["radius"] = .double(radius)
            dict["speedDegreesPerSecond"] = .double(speed)
            dict["axis"] = .string(axis.rawValue)
            dict["phaseDegrees"] = .double(phase)
        case .followCurve(let id, let speed, let phase, let align):
            dict["targetObjectID"] = .string(id.uuidString)
            dict["speed"] = .double(speed)
            dict["phase"] = .double(phase)
            dict["alignToTangent"] = .bool(align)
        case .followPath(let controlPoints, let cyclic, let speed, let phase, let align):
            dict["controlPoints"] = .array(controlPoints.map { .vec3($0) })
            dict["cyclic"] = .bool(cyclic)
            dict["speed"] = .double(speed)
            dict["phase"] = .double(phase)
            dict["alignToTangent"] = .bool(align)
        case .rule(let rule): dict.merge(ObjectRuleStorage.encode(rule)) { $1 }
        }
        if let bone = c.targetBone {
            var target: [String: CanonicalJSONValue] = ["skeletonID": .string(bone.skeletonID.uuidString), "jointID": .string(bone.jointID.uuidString)]
            if let character = bone.characterID { target["characterID"] = .string(character.uuidString) }
            dict["targetBone"] = .object(target)
        }
        return .object(dict)
    }

    private static func decodeConstraint(_ value: CanonicalJSONValue) -> ObjectConstraint? {
        guard let d = value.objectValue,
              let kindStr = d["kind"]?.stringValue else { return nil }
        let id = d["id"]?.stringValue.flatMap(UUID.init(uuidString:)) ?? UUID()
        let name = d["name"]?.stringValue
        let enabled = d["enabled"]?.boolValue ?? true
        let influence = d["influence"]?.doubleValue ?? 1.0
        let targetID = d["targetObjectID"]?.stringValue.flatMap(ObjectID.init(uuidString:))

        func optVec3(_ key: String) -> SIMD3<Double>? {
            guard let arr = d[key]?.arrayValue, arr.count == 3,
                  let x = arr[0].doubleValue, let y = arr[1].doubleValue, let z = arr[2].doubleValue else { return nil }
            return SIMD3<Double>(x, y, z)
        }

        let kind: ObjectConstraintKind
        switch kindStr {
        case "childOf":
            guard let targetID, d["id"]?.stringValue.flatMap(UUID.init(uuidString:)) != nil,
                  name != nil, d["enabled"]?.boolValue != nil,
                  d["influence"]?.doubleValue != nil, (0...1).contains(influence),
                  let values = d["inverse"]?.arrayValue, values.count == 16,
                  let inverse = try? ChildOfInverse(values: values.compactMap(\.doubleValue)) else { return nil }
            kind = .childOf(targetObjectID: targetID, inverse: inverse)
        case "attachToBone":
            guard d["id"]?.stringValue.flatMap(UUID.init(uuidString:)) != nil, name != nil, d["enabled"]?.boolValue != nil,
                  d["influence"]?.doubleValue != nil, (0...1).contains(influence),
                  let skeleton = d["skeletonID"]?.stringValue.flatMap(SkeletonID.init(uuidString:)),
                  let joint = d["jointID"]?.stringValue.flatMap(JointID.init(uuidString:)),
                  let values = d["offset"]?.arrayValue, values.count == 16,
                  let offset = try? ChildOfInverse(values: values.compactMap(\.doubleValue)) else { return nil }
            let character = d["characterID"]?.stringValue.flatMap(ObjectID.init(uuidString:))
            guard d["characterID"] == nil || character != nil else { return nil }
            kind = .attachToBone(.init(bone: .init(skeletonID: skeleton, jointID: joint, characterID: character), offset: offset))
        case "trackTo":
            let ta = d["trackAxis"]?.stringValue.flatMap(TrackAimAxis.init(rawValue:)) ?? .negZ
            let ua = d["upAxis"]?.stringValue.flatMap(Axis3D.init(rawValue:)) ?? .y
            kind = .trackTo(targetObjectID: targetID, trackAxis: ta, upAxis: ua)
        case "copyLocation":
            kind = .copyLocation(
                targetObjectID: targetID,
                useX: d["useX"]?.boolValue ?? true,
                useY: d["useY"]?.boolValue ?? true,
                useZ: d["useZ"]?.boolValue ?? true,
                offset: optVec3("offset") ?? .zero
            )
        case "copyRotation":
            kind = .copyRotation(
                targetObjectID: targetID,
                useX: d["useX"]?.boolValue ?? true,
                useY: d["useY"]?.boolValue ?? true,
                useZ: d["useZ"]?.boolValue ?? true
            )
        case "copyScale":
            kind = .copyScale(
                targetObjectID: targetID,
                useX: d["useX"]?.boolValue ?? true,
                useY: d["useY"]?.boolValue ?? true,
                useZ: d["useZ"]?.boolValue ?? true
            )
        case "limitLocation":
            kind = .limitLocation(min: optVec3("min"), max: optVec3("max"))
        case "limitRotation":
            kind = .limitRotation(minDegrees: optVec3("minDegrees"), maxDegrees: optVec3("maxDegrees"))
        case "orbitAround":
            let r = d["radius"]?.doubleValue ?? 3.0
            let sp = d["speedDegreesPerSecond"]?.doubleValue ?? 45.0
            let ax = d["axis"]?.stringValue.flatMap(Axis3D.init(rawValue:)) ?? .y
            let ph = d["phaseDegrees"]?.doubleValue ?? 0.0
            kind = .orbitAround(targetObjectID: targetID, radius: r, speedDegreesPerSecond: sp, axis: ax, phaseDegrees: ph)
        case "followCurve":
            guard let targetID, let speed = d["speed"]?.doubleValue, let phase = d["phase"]?.doubleValue,
                  let align = d["alignToTangent"]?.boolValue else { return nil }
            kind = .followCurve(targetObjectID: targetID, speed: speed, phase: phase, alignToTangent: align)
        case "followPath":
            var pts: [SIMD3<Double>] = []
            if let arr = d["controlPoints"]?.arrayValue {
                for item in arr {
                    if let c = item.arrayValue, c.count == 3,
                       let x = c[0].doubleValue, let y = c[1].doubleValue, let z = c[2].doubleValue {
                        pts.append(SIMD3<Double>(x, y, z))
                    }
                }
            }
            let cyclic = d["cyclic"]?.boolValue ?? false
            let speed = d["speed"]?.doubleValue ?? 0.2
            let phase = d["phase"]?.doubleValue ?? 0.0
            let align = d["alignToTangent"]?.boolValue ?? true
            kind = .followPath(controlPoints: pts, cyclic: cyclic, speed: speed, phase: phase, alignToTangent: align)
        default:
            guard let rule = ObjectRuleStorage.decode(kindStr, d) else { return nil }
            kind = .rule(rule)
        }
        var bone: BoneLink?
        if let raw = d["targetBone"] {
            guard kind.canTargetBone, let target = raw.objectValue, let skeleton = target["skeletonID"]?.stringValue.flatMap(SkeletonID.init(uuidString:)),
                  let joint = target["jointID"]?.stringValue.flatMap(JointID.init(uuidString:)) else { return nil }
            let character = target["characterID"]?.stringValue.flatMap(ObjectID.init(uuidString:))
            guard target["characterID"] == nil || character != nil else { return nil }
            bone = BoneLink(skeletonID: skeleton, jointID: joint, characterID: character)
        }
        return ObjectConstraint(id: id, name: name, enabled: enabled, influence: influence, kind: kind, targetBone: bone)
    }
}
