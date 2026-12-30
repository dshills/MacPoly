import Foundation
import PolyCore

// MARK: - PackageReader (DOC-01, DOC-02, ARCH-04)

/// Untrusted `.macpoly` package reader enforcing all security bounds, SHA-256 inventory checks,
/// in-memory migrations, unknown optional field preservation, and explicit image repair mode (`DOC-02`).
public struct PackageReader: Sendable {
    public let fileSystem: any StorageFileSystem
    public let limits: StorageLimits

    public init(
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        limits: StorageLimits = .default
    ) {
        self.fileSystem = fileSystem
        self.limits = limits
    }

    /// Loads a `.macpoly` package into an isolated `DocumentSnapshot` without mutating the source package.
    public func read(
        at packageURL: URL,
        recoveryAvailable: Bool = false
    ) throws -> PackageLoadResult {
        try StoragePipeline.measure("PackageRead") {
            var result = try load(at: packageURL, recoveryAvailable: recoveryAvailable)
            result.snapshot.packageURL = packageURL
            return result
        }
    }

    private func load(at packageURL: URL, recoveryAvailable: Bool) throws -> PackageLoadResult {
        try Task.checkCancellation()
        // 1. Validate package root exists, is a directory, and is not a symlink
        guard fileSystem.itemExists(at: packageURL) else {
            throw StorageError.fileNotFound(path: packageURL.path)
        }
        let rootAttrs = try fileSystem.attributes(at: packageURL)
        if rootAttrs.isSymlink {
            throw StorageError.symlinkRejected(path: packageURL.path)
        }
        guard rootAttrs.isDirectory else {
            throw StorageError.structuralCorruption(
                member: packageURL.lastPathComponent,
                detail: "Package path is not a directory.",
                recoveryAvailable: recoveryAvailable
            )
        }

        // 2. Scan package directory tree: reject ANY symlinks and verify case-folded uniqueness of on-disk entries
        try StoragePipeline.measure("ScanPackage") {
            try validateDirectoryTreeNoSymlinksOrCollisions(rootURL: packageURL)
        }

        // 3. Read and strictly parse manifest.json (checking size limit before allocation)
        let manifestURL = packageURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard fileSystem.itemExists(at: manifestURL) else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing required manifest.json.",
                recoveryAvailable: recoveryAvailable
            )
        }
        let manifestAttrs = try fileSystem.attributes(at: manifestURL)
        if manifestAttrs.isSymlink {
            throw StorageError.symlinkRejected(path: "manifest.json")
        }
        if manifestAttrs.size > UInt64(limits.maxJSONMemberBytes) {
            throw StorageError.limitExceeded(
                kind: "jsonMemberBytes",
                measured: manifestAttrs.size,
                limit: UInt64(limits.maxJSONMemberBytes),
                member: "manifest.json"
            )
        }

        guard manifestAttrs.size <= limits.maxWorkingMemoryBytes else {
            throw StorageError.limitExceeded(kind: "workingMemoryBytes", measured: manifestAttrs.size,
                                             limit: limits.maxWorkingMemoryBytes, member: "manifest.json")
        }
        let manifestIdentity = try fileSystem.fileIdentity(at: manifestURL)
        let manifestRawData = try fileSystem.readData(at: manifestURL)
        let rawManifestDict: [String: CanonicalJSONValue]
        do {
            rawManifestDict = try CanonicalJSONParser.parseObject(
                data: manifestRawData,
                memberName: "manifest.json",
                limits: limits
            )
        } catch let err as StorageError {
            throw wrapStructuralIfNeeded(err, member: "manifest.json", recoveryAvailable: recoveryAvailable)
        }

        // 4. Pre-check format, version, minimumReaderVersion, requiredFeatures before reading heavy members
        guard let format = rawManifestDict["format"]?.stringValue else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing 'format' field.",
                recoveryAvailable: recoveryAvailable
            )
        }
        guard format == PolyStorageModule.packageFormatTag else {
            throw StorageError.unsupportedFormat(found: format, expected: PolyStorageModule.packageFormatTag)
        }

        guard let rawMajor = rawManifestDict["major"]?.intValue,
              let rawMinor = rawManifestDict["minor"]?.intValue,
              rawMinor >= 0 else {
            throw StorageError.structuralCorruption(
                member: "manifest.json",
                detail: "Missing or invalid 'major'/'minor' version.",
                recoveryAvailable: recoveryAvailable
            )
        }

        if rawMajor > PolyStorageModule.currentSchemaMajor {
            throw StorageError.unsupportedMajorVersion(found: rawMajor, maxSupported: PolyStorageModule.currentSchemaMajor)
        }
        guard PackageMigration.isSupportedVersion(major: rawMajor, minor: rawMinor) else {
            throw StorageError.unsupportedMajorVersion(found: rawMajor, maxSupported: PolyStorageModule.currentSchemaMajor)
        }

        // 5. Validate the complete manifest before reading or decoding any
        // heavy resources. The provisional migration upgrades metadata without
        // needing the resource bytes. Its inventory must remain unchanged.
        let needsMigration = PackageMigration.requiresMigration(major: rawMajor, minor: rawMinor)
        let metadata = try needsMigration
            ? PackageMigration.migrateToCurrent(manifestDict: rawManifestDict, jsonMembers: [:]).manifest
            : rawManifestDict
        var unknownOptionalJSON: [String: Data] = [:]
        let (manifest, manifestLossless) = try StoragePipeline.measure("ManifestDecode") {
            try PackageCodec.decodeManifest(from: metadata, unknownOptionalJSON: &unknownOptionalJSON, limits: limits)
        }
        let rawInventory = manifest.inventory
        for required in ["scene.json", "render.json"] where !rawInventory.contains(where: { $0.path == required }) {
            throw StorageError.missingRequiredMember(member: required)
        }

        // 6. Reserve the mesh working-set estimate before scheduling any binary
        // decode. Textures add their decoded cost after independent header checks.
        var verifiedJSONMembers: [String: [String: CanonicalJSONValue]] = [:]
        var meshes: [MeshID: MeshHandle] = [:]
        var paintStacks: [MaterialID: PaintStack] = [:]
        var verifiedImageData: [String: (data: Data, header: ImageHeaderInfo)] = [:]
        var damagedImageReasons: [String: String] = [:]
        var motions: [String: MotionMember.Loaded] = [:]
        var volumes: [ObjectID: VolumeMember.Loaded] = [:]
        var cumulativeDecodedTextureBytes: UInt64 = 0
        var workingBytes: UInt64 = 0

        func reserve(_ bytes: UInt64, member: String) throws {
            let (sum, overflow) = workingBytes.addingReportingOverflow(bytes)
            guard !overflow, sum <= limits.maxWorkingMemoryBytes else {
                throw StorageError.limitExceeded(kind: "workingMemoryBytes", measured: overflow ? .max : sum,
                                                limit: limits.maxWorkingMemoryBytes, member: member)
            }
            workingBytes = sum
        }
        for entry in rawInventory where entry.path.hasPrefix("meshes/") && entry.path.hasSuffix(".mpmesh") {
            try reserve(entry.bytes, member: entry.path)
            try reserve(entry.bytes, member: entry.path)
        }
        // A motion keeps its samples. The bytes it was read from are counted by the pipeline.
        for entry in rawInventory where MotionMember.isMember(entry.path) && entry.bytes <= MotionMember.maximumBytes {
            try reserve(entry.bytes, member: entry.path)
        }
        for entry in rawInventory where VolumeMember.isMember(entry.path) && entry.bytes <= VolumeMember.maximumBytes {
            try reserve(entry.bytes, member: entry.path)
        }
        try reserve(manifestAttrs.size, member: "manifest.json")
        for entry in rawInventory where entry.path.hasSuffix(".json") {
            try reserve(entry.bytes, member: entry.path)
        }
        try StoragePipeline.measure("InventoryDecode") {
            try StoragePipeline.process(rawInventory, parallel: !(fileSystem is FaultInjectingFileSystem),
                                        memoryBudget: limits.maxWorkingMemoryBytes, bytes: { $0.bytes },
                                        canReadAhead: { entry in
                                            entry.path.hasSuffix(".json") ||
                                                (entry.path.hasPrefix("meshes/") && entry.path.hasSuffix(".mpmesh"))
                                        },
                                        work: { try verify($0, in: packageURL) }) { entry, result in
                switch result {
                case .mesh(let id, let mesh):
                    meshes[id] = mesh
                case .paint(let id, let stack):
                    try reserve(entry.bytes, member: entry.path)
                    paintStacks[id] = stack
                case .motion(let path, let motion):
                    motions[path] = motion
                case .volume(let id, let volume):
                    volumes[id] = volume
                case .json(let values):
                    verifiedJSONMembers[entry.path] = values
                case .damagedImage(let reason):
                    damagedImageReasons[entry.path] = reason
                case .image(let data, let header):
                    let (nextDecoded, overflow) = cumulativeDecodedTextureBytes.addingReportingOverflow(header.decodedRGBA8Bytes)
                    guard !overflow, nextDecoded <= limits.maxDecodedTextureBytes else {
                        throw StorageError.limitExceeded(kind: "decodedTextureBytes", measured: overflow ? .max : nextDecoded,
                            limit: limits.maxDecodedTextureBytes, member: entry.path)
                    }
                    cumulativeDecodedTextureBytes = nextDecoded
                    try reserve(UInt64(data.count), member: entry.path)
                    try reserve(header.decodedRGBA8Bytes, member: entry.path)
                    verifiedImageData[entry.path] = (data, header)
                case .other:
                    break
                }
            }
        }

        // 7. Run pure in-memory migration if needed (never mutates disk!)
        let migrationResult = try PackageMigration.migrateToCurrent(
            manifestDict: rawManifestDict,
            jsonMembers: verifiedJSONMembers
        )

        guard !needsMigration || migrationResult.manifest == metadata else {
            throw StorageError.migrationFailed(fromVersion: "\(rawMajor).\(rawMinor)",
                detail: "Migration changed the validated package manifest.")
        }
        var allUnknownsLossless = manifestLossless
        var diagnostics = migrationResult.diagnostics

        // 9. Decode scene.json & render.json
        guard let sceneDict = migrationResult.jsonMembers["scene.json"] else {
            throw StorageError.missingRequiredMember(member: "scene.json")
        }
        let decodedScene = try PackageCodec.decodeScene(
            from: sceneDict,
            unknownOptionalJSON: &unknownOptionalJSON,
            limits: limits,
            rigidWeightsDeclared: manifest.requiredFeatures.contains(PackageFeature.rigidWeights.rawValue),
            indexedShapesDeclared: manifest.requiredFeatures.contains(PackageFeature.indexedShapes.rawValue),
            standaloneIndexedShapesDeclared: manifest.requiredFeatures.contains(PackageFeature.standaloneIndexedShapes.rawValue),
            compactShapeIDsDeclared: manifest.requiredFeatures.contains(PackageFeature.compactShapeIDs.rawValue)
        )
        allUnknownsLossless = allUnknownsLossless && decodedScene.losslessUnknowns

        guard let renderDict = migrationResult.jsonMembers["render.json"] else {
            throw StorageError.missingRequiredMember(member: "render.json")
        }
        var (renderSettings, renderLossless) = try PackageCodec.decodeRenderSettings(
            from: renderDict,
            unknownOptionalJSON: &unknownOptionalJSON,
            limits: limits
        )
        allUnknownsLossless = allUnknownsLossless && renderLossless

        if renderSettings.activeCameraID == nil {
            renderSettings.activeCameraID = decodedScene.activeCameraID
        }
        if renderSettings.activeClipID == nil {
            renderSettings.activeClipID = decodedScene.activeClipID
        }

        // Verify all mesh references from objects exist
        for obj in decodedScene.objects.values {
            if case .mesh(let mData) = obj.kind, meshes[mData.meshID] == nil {
                throw StorageError.missingRequiredMember(member: "meshes/\(mData.meshID.uuidString).mpmesh")
            }
        }

        // 11. Build image descriptor lookup and decode materials/*.json
        var descriptorsByID: [ImageID: ImageResourceDescriptor] = [:]
        var descriptorsByDigestKey: [String: ImageResourceDescriptor] = [:]
        for desc in decodedScene.imageDescriptors {
            descriptorsByID[desc.id] = desc
            descriptorsByDigestKey["\(desc.sha256).\(desc.format.fileExtension)"] = desc
        }

        var discoveredImages: [ImageID: ImageResourceDescriptor] = [:]
        var materials: [MaterialID: MaterialResource] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("materials/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "materials/", suffix: ".json"),
                  let matID = MaterialID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid material UUID filename.")
            }
            let (mat, matLossless) = try PackageCodec.decodeMaterial(
                from: migrationResult.jsonMembers[path]!,
                expectedID: matID,
                imageDescriptorsByID: descriptorsByID,
                imageDescriptorsByDigestKey: descriptorsByDigestKey,
                discoveredImages: &discoveredImages,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && matLossless
            materials[matID] = mat
        }

        // 12. Decode clips/*.json
        var clips: [ClipID: AnimationClip] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("clips/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "clips/", suffix: ".json"),
                  let clipID = ClipID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid clip UUID filename.")
            }
            let (clip, clipLossless) = try PackageCodec.decodeClip(
                from: migrationResult.jsonMembers[path]!,
                expectedID: clipID,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && clipLossless
            clips[clipID] = clip
        }

        // 12b. Decode skeletons/*.json
        var skeletons: [SkeletonID: SkeletonResource] = [:]
        for path in migrationResult.jsonMembers.keys.sorted() where path.hasPrefix("skeletons/") && path.hasSuffix(".json") {
            guard let idStr = parseUUIDFromMemberPath(path, prefix: "skeletons/", suffix: ".json"),
                  let skelID = SkeletonID(uuidString: idStr) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid skeleton UUID filename.")
            }
            let (skel, skelLossless) = try PackageCodec.decodeSkeleton(
                from: migrationResult.jsonMembers[path]!,
                expectedID: skelID,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            allUnknownsLossless = allUnknownsLossless && skelLossless
            skeletons[skelID] = skel
        }

        // 13. Assemble ImageResources and detect missing/corrupt images for explicit repair mode (DOC-02)
        var allDescriptors = descriptorsByID
        for (id, desc) in discoveredImages where allDescriptors[id] == nil {
            allDescriptors[id] = desc
        }
        // Also ensure any image present in inventory (even if not in scene.json resources index) is registered
        for path in verifiedImageData.keys.sorted() {
            if let (sha, fmt) = parseImageMemberPath(path) {
                let key = "\(sha).\(fmt.fileExtension)"
                if descriptorsByDigestKey[key] == nil {
                    let synthID = PackageCodec.deterministicImageID(fromSHA256: sha)
                    if allDescriptors[synthID] == nil {
                        let desc = ImageResourceDescriptor(id: synthID, sha256: sha, format: fmt, displayName: "\(sha.prefix(8)).\(fmt.fileExtension)")
                        allDescriptors[synthID] = desc
                        descriptorsByDigestKey[key] = desc
                    }
                }
            }
        }
        for path in damagedImageReasons.keys.sorted() {
            if let (sha, fmt) = parseImageMemberPath(path) {
                let key = "\(sha).\(fmt.fileExtension)"
                if descriptorsByDigestKey[key] == nil {
                    let synthID = PackageCodec.deterministicImageID(fromSHA256: sha)
                    if allDescriptors[synthID] == nil {
                        let desc = ImageResourceDescriptor(id: synthID, sha256: sha, format: fmt, displayName: "\(sha.prefix(8)).\(fmt.fileExtension)")
                        allDescriptors[synthID] = desc
                        descriptorsByDigestKey[key] = desc
                    }
                }
            }
        }

        var images: [ImageID: ImageResource] = [:]
        var repairIssues: [DiagnosticItem] = []

        for imgID in allDescriptors.keys.sorted() {
            let desc = allDescriptors[imgID]!
            let relPath = desc.relativePath

            if let (bytes, header) = verifiedImageData[relPath] {
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: header.format,
                    width: header.width,
                    height: header.height,
                    encodedBytes: bytes,
                    isMissingOrCorrupt: false,
                    originalRelativePath: relPath
                )
            } else {
                let reason = damagedImageReasons[relPath] ?? "Referenced image '\(relPath)' is missing from package inventory."
                let isMissing = reason.localizedCaseInsensitiveContains("missing")
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: desc.format,
                    width: 0,
                    height: 0,
                    encodedBytes: Data(),
                    isMissingOrCorrupt: true,
                    originalRelativePath: relPath
                )
                let issue = DiagnosticItem(
                    code: isMissing ? "STORAGE_IMAGE_MISSING" : "STORAGE_IMAGE_CORRUPT",
                    severity: .error,
                    message: reason,
                    targetEntity: imgID.uuidString,
                    suggestedAction: "Relink or replace image '\(desc.displayName)' before saving or rendering.",
                    rawDetails: "path=\(relPath), expectedSHA256=\(desc.sha256)"
                )
                repairIssues.append(issue)
                diagnostics.append(issue)
            }
        }

        if !allUnknownsLossless {
            diagnostics.append(DiagnosticItem(
                code: "STORAGE_READ_ONLY_UNKNOWN_FIELDS",
                severity: .warning,
                message: "Some unknown optional fields could not be preserved losslessly; opened read-only.",
                suggestedAction: "Retain this source and open with a compatible reader before saving."
            ))
        }

        let (bakes, volumeProblems) = decodedScene.bakes(from: volumes)
        diagnostics += volumeProblems
        let snapshot = try decodedScene.snapshot(
            documentID: manifest.documentID, generation: manifest.generation, revision: 0,
            meshes: meshes, motions: decodedScene.motions(from: motions), bakes: bakes, materials: materials, paintStacks: paintStacks, images: images, clips: clips, skeletons: skeletons,
            renderSettings: renderSettings, unknownOptionalJSON: unknownOptionalJSON,
            readOnly: !allUnknownsLossless, repairIssues: repairIssues)
        try PackageFeature.validate(manifest: manifest, snapshot: snapshot, limits: limits)
        for id in snapshot.geometrySources.keys.sorted() {
            diagnostics += snapshot.geometrySources[id]?.diagnostics ?? []
        }
        try Task.checkCancellation()
        return PackageLoadResult(
            snapshot: snapshot,
            manifest: manifest,
            fileIdentity: manifestIdentity,
            wasMigrated: migrationResult.wasMigrated,
            migratedFromVersion: migrationResult.sourceVersion,
            requiresRepair: !repairIssues.isEmpty,
            diagnostics: diagnostics
        )
    }

    // MARK: - Helpers

    private enum VerifiedMember: Sendable {
        case mesh(MeshID, MeshHandle)
        case paint(MaterialID, PaintStack)
        case motion(String, MotionMember.Loaded)
        case volume(ObjectID, VolumeMember.Loaded)
        case json([String: CanonicalJSONValue])
        case image(Data, ImageHeaderInfo)
        case damagedImage(String)
        case other
    }

    /// Each independent member is checked before decode. The raw data for a
    /// mesh or JSON document leaves scope as soon as its decoded value is ready.
    private func verify(_ entry: InventoryEntry, in packageURL: URL) throws -> VerifiedMember {
        if VolumeMember.isMember(entry.path) {
            let id = try VolumeMember.objectID(of: entry.path)
            guard entry.bytes <= VolumeMember.maximumBytes else { return .volume(id, .damaged("The file is too large.")) }
            do { return try verifyMember(entry, in: packageURL) } catch StorageError.inventoryMismatch(_, let detail) {
                return .volume(id, .damaged(detail))
            } catch StorageError.missingRequiredMember {
                return .volume(id, .damaged("The file is missing."))
            } catch StorageError.permissionDenied {
                return .volume(id, .damaged("MacPoly may not read the file. Allow it in the Finder and open the project again before you save, to keep the bake."))
            } catch StorageError.ioError {
                return .volume(id, .damaged("The disk could not read the file. Check the disk and open the project again before you save, to keep the bake."))
            }
        }
        guard MotionMember.isMember(entry.path) else { return try verifyMember(entry, in: packageURL) }
        _ = try MotionMember.objectID(of: entry.path)
        guard entry.bytes <= MotionMember.maximumBytes else { return .motion(entry.path, .damaged("The file is too large.")) }
        do { return try verifyMember(entry, in: packageURL) } catch StorageError.inventoryMismatch(_, let detail) {
            return .motion(entry.path, .damaged(detail))
        } catch StorageError.missingRequiredMember {
            return .motion(entry.path, .damaged("The file is missing."))
        }
    }

    private func verifyMember(_ entry: InventoryEntry, in packageURL: URL) throws -> VerifiedMember {
        let path = entry.path
        let url = packageURL.appendingPathComponent(path, isDirectory: false)
        let isImage = path.hasPrefix("images/")
        guard fileSystem.itemExists(at: url) else {
            if isImage { return .damagedImage("Image file '\(path)' is missing from the package.") }
            throw StorageError.missingRequiredMember(member: path)
        }
        let attrs = try fileSystem.attributes(at: url)
        guard !attrs.isSymlink else { throw StorageError.symlinkRejected(path: path) }
        guard !attrs.isDirectory else { throw StorageError.invalidPath(path: path, reason: "Expected regular file, found directory.") }
        guard attrs.size == entry.bytes else {
            if isImage { return .damagedImage("Image '\(path)' size mismatch (on disk \(attrs.size) bytes, manifest expected \(entry.bytes) bytes).") }
            throw StorageError.inventoryMismatch(member: path, detail: "On-disk size \(attrs.size) does not match inventory bytes \(entry.bytes).")
        }
        if path.hasSuffix(".json") && attrs.size > UInt64(limits.maxJSONMemberBytes) {
            throw StorageError.limitExceeded(kind: "jsonMemberBytes", measured: attrs.size, limit: UInt64(limits.maxJSONMemberBytes), member: path)
        }
        if attrs.size > limits.maxWorkingMemoryBytes {
            throw StorageError.limitExceeded(kind: "workingMemoryBytes", measured: attrs.size, limit: limits.maxWorkingMemoryBytes, member: path)
        }
        let data = try StoragePipeline.measure("MemberRead") { try fileSystem.readData(at: url) }
        guard UInt64(data.count) == entry.bytes else {
            if isImage { return .damagedImage("Image '\(path)' read \(data.count) bytes, expected \(entry.bytes) bytes.") }
            throw StorageError.inventoryMismatch(member: path, detail: "Read \(data.count) bytes, expected \(entry.bytes).")
        }
        let sha = StoragePipeline.measure("MemberHash") { PackageCodec.sha256Hex(data) }
        guard sha == entry.sha256 else {
            if isImage { return .damagedImage("Image '\(path)' failed SHA-256 verification (file is corrupt).") }
            throw StorageError.inventoryMismatch(member: path, detail: "SHA-256 mismatch (expected \(entry.sha256), got \(sha)).")
        }
        if isImage {
            guard let (digest, format) = parseImageMemberPath(path) else {
                return .damagedImage("Invalid image member filename '\(path)'.")
            }
            guard sha == digest else {
                return .damagedImage("Image '\(path)' content digest does not match filename digest.")
            }
            do {
                let header = try ImageHeaderInspector.inspect(data: data, expectedFormat: format, memberName: path, limits: limits)
                return .image(data, header)
            } catch StorageError.invalidImageHeader(_, let detail) {
                return .damagedImage("Corrupt image header in '\(path)': \(detail)")
            }
        }
        if let id = PaintMember.materialID(path) { return .paint(id, try PaintMember.decode(data, path: path)) }
        if path.hasPrefix("meshes/") && path.hasSuffix(".mpmesh") {
            guard let mid = parseUUIDFromMemberPath(path, prefix: "meshes/", suffix: ".mpmesh").flatMap(MeshID.init(uuidString:)) else {
                throw StorageError.invalidPath(path: path, reason: "Invalid mesh UUID filename.")
            }
            let result = StoragePipeline.measure("MeshDecode") {
                MeshHandle.decodeMPMesh(data: data, allowReadOnlyFallback: false)
            }
            switch result {
            case .success(let decoded):
                guard decoded.mesh.meshID == mid else {
                    throw StorageError.corruptMesh(meshID: mid, member: path,
                        detail: "Binary mesh UUID \(decoded.mesh.meshID.uuidString) does not match filename \(mid.uuidString).")
                }
                return .mesh(mid, decoded.mesh)
            case .failure(let err):
                throw StorageError.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription)
            }
        }
        if VolumeMember.isMember(path) {
            return .volume(try VolumeMember.objectID(of: path), StoragePipeline.measure("VolumeCheck") { VolumeMember.load(data) })
        }
        if MotionMember.isMember(path) {
            let id = try MotionMember.objectID(of: path)
            return .motion(path, StoragePipeline.measure("MotionDecode") { MotionMember.load(data, for: id) })
        }
        if path.hasSuffix(".json") {
            return try StoragePipeline.measure("JSONDecode") {
                .json(try CanonicalJSONParser.parseObject(data: data, memberName: path, limits: limits))
            }
        }
        return .other
    }

    private func validateDirectoryTreeNoSymlinksOrCollisions(rootURL: URL) throws {
        var queue: [(url: URL, relPrefix: String, depth: Int)] = [(rootURL, "", 0)]
        var fileCount = 0

        while let current = queue.popLast() {
            try Task.checkCancellation()
            if current.depth > 16 {
                throw StorageError.limitExceeded(
                    kind: "packageDirectoryDepth",
                    measured: UInt64(current.depth),
                    limit: 16,
                    member: current.relPrefix
                )
            }

            let children = try fileSystem.contentsOfDirectory(at: current.url)
            var siblingCaseFolded: [String: String] = [:]

            for childURL in children {
                let name = childURL.lastPathComponent
                let relPath = current.relPrefix.isEmpty ? name : "\(current.relPrefix)/\(name)"
                let attrs = try fileSystem.attributes(at: childURL)
                if attrs.isSymlink {
                    throw StorageError.symlinkRejected(path: relPath)
                }

                let folded = PackagePathValidator.caseFoldedKey(name)
                if let existing = siblingCaseFolded[folded] {
                    throw StorageError.caseFoldedPathCollision(first: existing, second: relPath)
                }
                siblingCaseFolded[folded] = relPath

                if attrs.isDirectory {
                    queue.append((childURL, relPath, current.depth + 1))
                } else {
                    fileCount += 1
                    if fileCount > limits.maxInventoryEntries + 8 {
                        throw StorageError.limitExceeded(
                            kind: "packageFileCount",
                            measured: UInt64(fileCount),
                            limit: UInt64(limits.maxInventoryEntries),
                            member: relPath
                        )
                    }
                }
            }
        }
    }

    private func parseUUIDFromMemberPath(_ path: String, prefix: String, suffix: String) -> String? {
        guard path.hasPrefix(prefix), path.hasSuffix(suffix) else { return nil }
        let start = path.index(path.startIndex, offsetBy: prefix.count)
        let end = path.index(path.endIndex, offsetBy: -suffix.count)
        guard start < end else { return nil }
        let stem = String(path[start..<end])
        guard !stem.contains("/") else { return nil }
        return stem
    }

    private func parseImageMemberPath(_ path: String) -> (sha256: String, format: ImageFormat)? {
        guard path.hasPrefix("images/") else { return nil }
        let remainder = String(path.dropFirst("images/".count))
        guard !remainder.contains("/") else { return nil }
        let parts = remainder.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 2 else { return nil }
        let sha = String(parts[0])
        let ext = String(parts[1])
        guard PackageCodec.isValidSHA256Hex(sha) else { return nil }
        switch ext {
        case "png": return (sha, .png)
        case "jpg": return (sha, .jpeg)
        case "hdr": return (sha, .hdr)
        default: return nil
        }
    }

    private func wrapStructuralIfNeeded(_ err: StorageError, member: String, recoveryAvailable: Bool) -> StorageError {
        switch err {
        case .duplicateJSONKey, .invalidUTF8, .limitExceeded, .symlinkRejected, .invalidPath:
            return err
        case .malformedJSON(_, let detail), .schemaValidationFailed(_, let detail):
            return .structuralCorruption(member: member, detail: detail, recoveryAvailable: recoveryAvailable)
        default:
            return err
        }
    }
}

extension PackageCodec.DecodedScenePayload {
    /// Both the package reader and the recovery reader restore every scene
    /// feature here. The caller selects the identity of the recovered copy.
    func snapshot(documentID: DocumentID, generation: UInt64, revision: UInt64,
                  meshes: [MeshID: MeshHandle], motions: [String: MeshMotion], bakes: [ObjectID: VolumeBake], materials: [MaterialID: MaterialResource],
                  paintStacks: [MaterialID: PaintStack],
                  images: [ImageID: ImageResource], clips: [ClipID: AnimationClip],
                  skeletons: [SkeletonID: SkeletonResource], renderSettings: RenderSettings,
                  unknownOptionalJSON: [String: Data], readOnly: Bool,
                  repairIssues: [DiagnosticItem]) throws -> DocumentSnapshot {
        var sculpts: [MeshID: MultiresSculpt] = [:]
        var sculptBytes = 0
        for (id, record) in self.sculptRecords {
            guard let cage = meshes[id] else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Missing sculpt cage.")
            }
            let sculpt = try MultiresSculpt(cage: cage, record: record)
            sculptBytes += sculpt.retainedMeshBytes + record.memoryBytes
            guard sculptBytes <= 1_073_741_824 else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Sculpt cache exceeds the opening budget.")
            }
            sculpts[id] = sculpt
        }
        var snapshot = DocumentSnapshot(
            documentID: documentID,
            generation: generation,
            revision: revision,
            name: self.name,
            displayUnit: self.displayUnit,
            rootCollectionID: self.rootCollectionID,
            collections: self.collections,
            sceneLayout: self.sceneLayout,
            libraryLinks: self.libraryLinks,
            cadBinding: self.cadBinding,
            textBlocks: self.textBlocks,
            referencePictures: self.referencePictures,
            assets: self.assets,
            drawing: self.drawing,
            shaderAOVs: self.shaderAOVs, filmColor: self.filmColor, calibratedLighting: self.calibratedLighting, realisticSurfaces: self.realisticSurfaces,
            compositeGraph: self.compositeGraph,
            propertyAnimation: self.propertyAnimation,
            tracking: self.tracking,
            grooms: self.grooms,
            paintStacks: paintStacks,
            physics: self.physics,
            meshMotions: Dictionary(uniqueKeysWithValues: motionDigests.keys.compactMap { id in motions[MotionMember.path(for: id)].map { (id, $0) } }),
            shatterGroups: self.shatterGroups,
            volumeBakes: bakes,
            meshCaches: Dictionary(uniqueKeysWithValues: meshCacheRecords.compactMap { id, record in
                motions[MotionMember.path(for: id, isCache: true)].map { (id, record.cache($0)) }
            }),
            objects: self.objects,
            objectOrder: self.objectOrder,
            meshes: meshes,
            meshNames: self.meshNames,
            sculpts: sculpts,
            geometrySources: self.geometrySources,
            materials: materials,
            images: images,
            clips: clips,
            skeletons: skeletons,
            environment: self.environment,
            renderSettings: renderSettings,
            sequenceTimeline: self.sequenceTimeline,
            unknownOptionalJSON: unknownOptionalJSON,
            isReadOnly: readOnly,
            repairIssues: repairIssues
        )
        snapshot.palettes = palettes
        snapshot.keySets = keySets
        snapshot.nodeGroups = nodeGroups

        do {
            try snapshot.compositeGraph?.validateStructure()
            for cache in snapshot.meshCaches.values { try cache.validate() }
            try snapshot.validateLibraryLinks()
            try snapshot.validateCADBinding()
            try snapshot.propertyAnimation?.validate(in: snapshot)
            try snapshot.validatePhysics()
            try snapshot.validateVolumes()
            try snapshot.checkAssets()
        } catch {
            throw StorageError.schemaValidationFailed(member: "scene.json", detail: error.localizedDescription)
        }
        return snapshot
    }
}

/// A portrait opens as a new scene. The stored object and animation IDs stay linked.
public enum StudioStarter: String, CaseIterable, Sendable {
    case kenji, evan, amara, priya, iona

    public static let featured: [Self] = [.kenji, .evan, .amara, .priya]
    public var title: String { rawValue.capitalized }

    // Content fingerprints exclude the document ID and generation. Validate
    // before giving the copy its new identity or applying a custom scene name.
    var fingerprint: String {
        switch self {
        case .kenji: "d4b4b7393f1e6093cfbddbaa4f908b8621fe591d3e4d58f6297d67bdf690947c"
        case .evan: "f8ee1dd6cbedc8fa1940c28f015cde0c91ae39cda7bce2e579e5abae807bb3cf"
        case .amara: "45f235ea7e711c41ecfe6635abc279c6fe3f91fe977816c6b83f094eb5483fa9"
        case .priya: "9df17103e17a0b8c70d3bac979c8153b7f4400be95e73ac3144ee3ae290b81cb"
        case .iona: "1901f019c8ad4d13f043176ebadc746708c7c1859812336b9814461921c2d344"
        }
    }

    // Local builds may carry the newer fitted set. Keep the original gallery
    // valid, and still reject a different sitter or a modified private kit.
    var contactFingerprint: String? {
        switch self {
        case .kenji: "370dc83a0d7cac5c7508687fb04c6afd35c723295b83efa698bd888d9ee99b92"
        case .evan: "c24b3723351c43b16250da05a0cb6e14c36099ad488e4b8242a6dba5b624c81f"
        case .amara: "65403ce42139ad306b62e680cc8c6997beac4cbce4259165c18c9d799e165ab2"
        case .priya: "145a79be158fb23bcd15d2bc4847a2cc54e12d456f2d2cc617a8dcc86a46942e"
        case .iona: nil
        }
    }

    // The Detail set uses the later complexion maps and matching lenses
    // across all three views. Keep earlier locally staged sets readable.
    var detailFingerprint: String? {
        switch self {
        case .kenji: "9cdec42b27b78c444c269a1e2b4f95229a41834a0dfb38cf79df08512cde66f7"
        case .evan: "b9fb0cb50e19169322ed75e7c9133407184d3f508f31fc984d80794c0c31306c"
        case .amara: "ccda83faefb260ca32d7502968ab7f087850d9f9e16e839fb25f2b3f72b55eaa"
        case .priya: "ba492099aa9cffb90c54860dee80242e6b7b2946d40e43b7cd5d37f072e8f09c"
        case .iona: nil
        }
    }

    public var preview: URL? { resource("png") }
    public var project: URL? { resource("macpoly") }

    private func resource(_ suffix: String) -> URL? {
        let bundle = Bundle.main
        let folder = self == .iona ? "CharacterStudio" : "CharacterStudio/Starters"
        let relative = "\(folder)/\(title).\(suffix)"
        let inside = bundle.resourceURL?.appendingPathComponent(relative)
        // The standalone CLI ships alongside the app. It uses the same asset.
        let sibling = bundle.executableURL?.deletingLastPathComponent()
            .appendingPathComponent("MacPoly.app/Contents/Resources/" + relative)
        let helper = bundle.executableURL?.deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("Resources/" + relative)
        return [inside, sibling, helper].compactMap { $0 }.first { FileManager.default.fileExists(atPath: $0.path) }
    }

}

public extension PackageReader {
    // Legacy local kits and compatibility tests use the original location.
    static var ionaTemplate: URL? { StudioStarter.iona.project }

    func newIona(name: String? = nil) throws -> DocumentSnapshot {
        try newPortrait(.iona, name: name)
    }

    static func ionaCopy(of loaded: PackageLoadResult, name: String? = nil) throws -> DocumentSnapshot {
        try portraitCopy(of: loaded, starter: .iona, name: name)
    }

    func newPortrait(_ starter: StudioStarter, name: String? = nil) throws -> DocumentSnapshot {
        guard let url = starter.project else {
            throw PolyCoreError.invalidOperation("This build does not include the local \(starter.title) portrait. Open a saved .macpoly project or use a build with the portrait installed.")
        }
        return try Self.portraitCopy(of: read(at: url), starter: starter, name: name)
    }

    internal static func portraitCopy(of loaded: PackageLoadResult, starter: StudioStarter, name: String?) throws -> DocumentSnapshot {
        var scene = loaded.snapshot
        func accepts(_ digest: String) -> Bool {
            digest == starter.fingerprint || digest == starter.contactFingerprint || digest == starter.detailFingerprint
        }
        guard !scene.isReadOnly, !loaded.requiresRepair, accepts(scene.semanticHash()) else {
            throw PolyCoreError.invalidOperation("The local \(starter.title) portrait is damaged or belongs to a different version. Open a saved portrait instead.")
        }
        scene.documentID = DocumentID()
        scene.revision = 0
        scene.generation = 0
        if let name { scene.name = name }
        return scene
    }
}
