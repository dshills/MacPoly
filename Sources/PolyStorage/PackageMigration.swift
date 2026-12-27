import Foundation
import PolyCore

// MARK: - In-Memory Package Migration Pipeline (DOC-02)

/// Result of running pure in-memory JSON schema migration from an older supported package format to baseline 1.0.
public struct PackageMigrationResult: Sendable {
    public let wasMigrated: Bool
    public let sourceVersion: String?
    public let manifest: [String: CanonicalJSONValue]
    public let jsonMembers: [String: [String: CanonicalJSONValue]]
    public let diagnostics: [DiagnosticItem]

    public init(
        wasMigrated: Bool,
        sourceVersion: String?,
        manifest: [String: CanonicalJSONValue],
        jsonMembers: [String: [String: CanonicalJSONValue]],
        diagnostics: [DiagnosticItem] = []
    ) {
        self.wasMigrated = wasMigrated
        self.sourceVersion = sourceVersion
        self.manifest = manifest
        self.jsonMembers = jsonMembers
        self.diagnostics = diagnostics
    }
}

/// Pure, non-mutating in-memory migration pipeline (`DOC-02`, `T02`).
/// Never modifies files on disk; callers present "Save Migrated Copy" first.
public enum PackageMigration {
    /// The original stays in place as the recoverable checkpoint until the new copy
    /// has passed a complete semantic reopen and has been published atomically.
    @discardableResult
    public static func migrateCopy(
        from source: URL, to destination: URL, fileSystem: any StorageFileSystem = LocalFileSystem(),
        limits: StorageLimits = .default
    ) throws -> PackageWriteResult {
        let result = try PackageReader(fileSystem: fileSystem, limits: limits).read(at: source)
        return try saveMigratedCopy(snapshot: result.snapshot, from: source, to: destination,
                                    fileSystem: fileSystem, options: .init(limits: limits))
    }

    /// In an editor the committed snapshot can contain additional changes since migration.
    @discardableResult
    public static func saveMigratedCopy(
        snapshot: DocumentSnapshot, from source: URL, to destination: URL,
        fileSystem: any StorageFileSystem = LocalFileSystem(), options: PackageWriteOptions = .init()
    ) throws -> PackageWriteResult {
        let original = source.standardizedFileURL.resolvingSymlinksInPath()
        // Foundation can leave aliases such as /private/tmp unresolved for a
        // nonexistent leaf. Resolve the nearest existing parent before the
        // writer creates any directories, including through symlinks.
        var parent = destination.deletingLastPathComponent()
        while true {
            do {
                _ = try fileSystem.attributes(at: parent)
                break
            } catch StorageError.fileNotFound {
                let next = parent.deletingLastPathComponent()
                guard next != parent else { throw StorageError.fileNotFound(path: parent.path) }
                parent = next
            }
        }
        let originalPath = original.pathComponents.map(PackagePathValidator.caseFoldedKey)
        let parentPath = parent.standardizedFileURL.resolvingSymlinksInPath().pathComponents.map(PackagePathValidator.caseFoldedKey)
        guard !parentPath.starts(with: originalPath),
              !fileSystem.itemExists(at: destination) else {
            throw StorageError.readOnlyDocument(reason: "Choose a new package outside the original.")
        }
        var options = options
        options.isSaveCopy = true
        options.isMigrationCopy = true
        return try PackageWriter(fileSystem: fileSystem).write(snapshot: snapshot, to: destination, options: options)
    }

    /// Returns `true` if `(major, minor)` requires migration before 1.0 decoding.
    public static func requiresMigration(major: Int, minor: Int) -> Bool {
        major == 0 && minor == 9
    }

    /// Returns `true` if `(major, minor)` is supported either natively or through migration.
    public static func isSupportedVersion(major: Int, minor: Int) -> Bool {
        if major == PolyStorageModule.currentSchemaMajor && minor >= 0 {
            return true
        }
        return requiresMigration(major: major, minor: minor)
    }

    /// Pure in-memory transformation from provisional `0.9` package members to baseline `1.0`.
    public static func migrateToCurrent(
        manifestDict: [String: CanonicalJSONValue],
        jsonMembers: [String: [String: CanonicalJSONValue]]
    ) throws -> PackageMigrationResult {
        guard let format = manifestDict["format"]?.stringValue, format == PolyStorageModule.packageFormatTag else {
            throw StorageError.unsupportedFormat(
                found: manifestDict["format"]?.stringValue ?? "<missing>",
                expected: PolyStorageModule.packageFormatTag
            )
        }
        guard let major = manifestDict["major"]?.intValue,
              let minor = manifestDict["minor"]?.intValue else {
            throw StorageError.schemaValidationFailed(member: "manifest.json", detail: "Missing integer major/minor version.")
        }

        if major == PolyStorageModule.currentSchemaMajor {
            return PackageMigrationResult(
                wasMigrated: false,
                sourceVersion: nil,
                manifest: manifestDict,
                jsonMembers: jsonMembers,
                diagnostics: []
            )
        }

        guard major == 0 && minor == 9 else {
            if major > PolyStorageModule.currentSchemaMajor {
                throw StorageError.unsupportedMajorVersion(found: major, maxSupported: PolyStorageModule.currentSchemaMajor)
            }
            throw StorageError.migrationFailed(
                fromVersion: "\(major).\(minor)",
                detail: "No migration path exists from schema version \(major).\(minor) to 1.0."
            )
        }

        return try migrate0_9To1_0(manifestDict: manifestDict, jsonMembers: jsonMembers)
    }

    /// Provisional `0.9` -> `1.0` pure migration:
    /// - Upgrades manifest `major = 1`, `minor = 0`, `minimumReaderVersion = "1.0.0"`, `requiredFeatures = []` (if absent).
    /// - Migrates `scene.json`: renames legacy `"units"` -> `"displayUnit"`, `"activeCamera"` -> `"activeCameraID"`,
    ///   `"renderVisible"` -> `"renderEnabled"` on collections/objects, supplies default `"environment"` if omitted.
    /// - Migrates `render.json`: renames `"samplesPerPixel"` -> `"samples"`, supplies default `"activeCameraID"`/`"activeClipID"`/`"transparentBackground"` if omitted.
    /// - Migrates `clips/*.json`: renames `"tracks"` -> `"channels"`, converts integer ticks to canonical decimal strings,
    ///   supplies `ticksPerSecond = 27720000` if omitted.
    private static func migrate0_9To1_0(
        manifestDict: [String: CanonicalJSONValue],
        jsonMembers: [String: [String: CanonicalJSONValue]]
    ) throws -> PackageMigrationResult {
        var newManifest = manifestDict
        newManifest["major"] = .int64(Int64(PolyStorageModule.currentSchemaMajor))
        newManifest["minor"] = .int64(Int64(PolyStorageModule.currentSchemaMinor))
        newManifest["minimumReaderVersion"] = .string(PolyStorageModule.currentMinimumReaderVersion)
        if newManifest["requiredFeatures"] == nil {
            newManifest["requiredFeatures"] = .array([])
        }
        if newManifest["generation"] == nil {
            newManifest["generation"] = .uint64(1)
        }

        var migratedMembers = jsonMembers

        // Migrate scene.json
        if var scene = migratedMembers["scene.json"] {
            if scene["displayUnit"] == nil {
                if let legacyUnit = scene.removeValue(forKey: "units") {
                    scene["displayUnit"] = legacyUnit
                } else {
                    scene["displayUnit"] = .string("meters")
                }
            }
            if scene["activeCameraID"] == nil {
                if let legacyCam = scene.removeValue(forKey: "activeCamera") {
                    scene["activeCameraID"] = legacyCam
                } else {
                    scene["activeCameraID"] = .null
                }
            }
            if scene["activeClipID"] == nil {
                scene["activeClipID"] = .null
            }
            if scene["environment"] == nil {
                scene["environment"] = .object([
                    "preset": .string("studio"),
                    "backgroundColor": .array([.double(0.12), .double(0.125), .double(0.135)]),
                    "ambientIntensity": .double(0.35),
                    "exposureStops": .double(0.0)
                ])
            }
            if case .array(let cols) = scene["collections"] {
                scene["collections"] = .array(cols.map { val -> CanonicalJSONValue in
                    guard var cObj = val.objectValue else { return val }
                    if cObj["renderEnabled"] == nil, let legacy = cObj.removeValue(forKey: "renderVisible") {
                        cObj["renderEnabled"] = legacy
                    }
                    if cObj["parentCollectionID"] == nil, let legacy = cObj.removeValue(forKey: "parentID") {
                        cObj["parentCollectionID"] = legacy
                    }
                    return .object(cObj)
                })
            }
            if case .array(let objs) = scene["objects"] {
                scene["objects"] = .array(objs.map { val -> CanonicalJSONValue in
                    guard var oObj = val.objectValue else { return val }
                    if oObj["renderEnabled"] == nil, let legacy = oObj.removeValue(forKey: "renderVisible") {
                        oObj["renderEnabled"] = legacy
                    }
                    return .object(oObj)
                })
            }
            migratedMembers["scene.json"] = scene
        }

        // Migrate render.json
        if var render = migratedMembers["render.json"] {
            if render["samples"] == nil {
                if let legacy = render.removeValue(forKey: "samplesPerPixel") {
                    render["samples"] = legacy
                } else {
                    render["samples"] = .int64(4)
                }
            }
            if render["transparentBackground"] == nil {
                render["transparentBackground"] = .bool(false)
            }
            if render["activeCameraID"] == nil {
                render["activeCameraID"] = .null
            }
            if render["activeClipID"] == nil {
                render["activeClipID"] = .null
            }
            migratedMembers["render.json"] = render
        }

        // Migrate clips/*.json
        for (path, clipDict) in migratedMembers where path.hasPrefix("clips/") && path.hasSuffix(".json") {
            var clip = clipDict
            if clip["ticksPerSecond"] == nil {
                clip["ticksPerSecond"] = .int64(TimeClock.ticksPerSecond)
            }
            if clip["channels"] == nil, let legacyTracks = clip.removeValue(forKey: "tracks") {
                clip["channels"] = legacyTracks
            }
            if case .array(let channels) = clip["channels"] {
                clip["channels"] = .array(channels.map { chVal -> CanonicalJSONValue in
                    guard var chObj = chVal.objectValue else { return chVal }
                    if case .array(let keys) = chObj["keys"] {
                        chObj["keys"] = .array(keys.map { kVal -> CanonicalJSONValue in
                            guard var kObj = kVal.objectValue else { return kVal }
                            if let tickVal = kObj["tick"], let tickInt = tickVal.int64Value {
                                kObj["tick"] = .decimalString(tickInt)
                            }
                            return .object(kObj)
                        })
                    }
                    return .object(chObj)
                })
            }
            migratedMembers[path] = clip
        }

        let diag = DiagnosticItem(
            code: "STORAGE_MIGRATED_0_9_TO_1_0",
            severity: .info,
            message: "Migrated package in memory from provisional format 0.9 to 1.0 without modifying the source.",
            suggestedAction: "Use Save Migrated Copy to preserve the original 0.9 file."
        )

        return PackageMigrationResult(
            wasMigrated: true,
            sourceVersion: "0.9",
            manifest: newManifest,
            jsonMembers: migratedMembers,
            diagnostics: [diag]
        )
    }
}
