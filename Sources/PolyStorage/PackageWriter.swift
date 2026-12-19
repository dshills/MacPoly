import Foundation
import PolyCore

// MARK: - PackageWriter (DOC-01, DOC-03)

/// Performs durable, atomic, verified `.macpoly` package writes with sibling staging and external-writer conflict detection (`DOC-03`).
public struct PackageWriter: Sendable {
    public let fileSystem: any StorageFileSystem

    public init(fileSystem: any StorageFileSystem = LocalFileSystem()) {
        self.fileSystem = fileSystem
    }

    /// Writes `snapshot` to `destinationURL` atomically using a sibling staging directory.
    /// Leaves any existing package completely untouched on failure or external-writer conflict.
    public func write(
        snapshot: DocumentSnapshot,
        to destinationURL: URL,
        options: PackageWriteOptions = PackageWriteOptions()
    ) throws -> PackageWriteResult {
        let limits = options.limits

        // 1. Validate editability & repair preconditions (DOC-02)
        if !options.isSaveCopy && snapshot.isReadOnly {
            throw StorageError.readOnlyDocument(
                reason: "Cannot save over a read-only document. Use Save Copy instead."
            )
        }
        let corruptImages = snapshot.images.values.filter(\.isMissingOrCorrupt)
        if !corruptImages.isEmpty || !snapshot.repairIssues.isEmpty {
            let count = max(corruptImages.count, snapshot.repairIssues.count)
            throw StorageError.repairRequired(
                issueCount: count,
                detail: "Relink or replace missing/corrupt image resources before saving."
            )
        }

        // 2. Determine target document identity & generation
        let targetDocumentID: DocumentID
        let targetGeneration: UInt64
        if options.isSaveCopy {
            targetDocumentID = DocumentID()
            targetGeneration = 1
        } else {
            targetDocumentID = snapshot.documentID
            targetGeneration = max(1, snapshot.generation &+ 1)
        }

        // 3. Inspect existing destination before staging (for external conflict detection)
        let destinationExists = fileSystem.itemExists(at: destinationURL)
        var priorManifestIdentity: FileIdentity?
        var expectedGeneration: UInt64?

        if destinationExists && !options.isSaveCopy {
            if try fileSystem.isSymlink(at: destinationURL) {
                throw StorageError.symlinkRejected(path: destinationURL.path)
            }
            let existingManifestURL = destinationURL.appendingPathComponent("manifest.json", isDirectory: false)
            if fileSystem.itemExists(at: existingManifestURL) {
                let currentIdentity = try fileSystem.fileIdentity(at: existingManifestURL)
                let currentGen = try readExistingGeneration(at: existingManifestURL, limits: limits)

                let expGen = options.expectedGeneration ?? (snapshot.generation > 0 ? snapshot.generation : nil)
                if let expGen, currentGen != expGen {
                    throw StorageError.externalConflict(
                        expectedGeneration: expGen,
                        actualGeneration: currentGen,
                        reason: "Another process saved generation \(currentGen) while this editor expected generation \(expGen)."
                    )
                }
                if let expIdentity = options.expectedFileIdentity, currentIdentity != expIdentity {
                    throw StorageError.externalConflict(
                        expectedGeneration: expGen ?? snapshot.generation,
                        actualGeneration: currentGen,
                        reason: "Target package identity changed on disk since it was opened or last saved."
                    )
                }
                priorManifestIdentity = currentIdentity
                expectedGeneration = expGen ?? currentGen
            }
        }

        // 4. Encode all required package members deterministically in memory
        var members: [String: Data] = [:]

        // 4a. scene.json
        let sceneData = try PackageCodec.encodeScene(from: snapshot, limits: limits)
        members["scene.json"] = sceneData

        // 4b. render.json
        let renderData = try PackageCodec.encodeRenderSettings(
            snapshot.renderSettings,
            unknownOptionalJSON: snapshot.unknownOptionalJSON,
            limits: limits
        )
        members["render.json"] = renderData

        // 4c. meshes/<uuid>.mpmesh (omit meshes/ dir if empty)
        for mid in snapshot.meshes.keys.sorted() {
            let handle = snapshot.meshes[mid]!
            let path = "meshes/\(mid.uuidString).mpmesh"
            switch handle.encodeMPMesh() {
            case .success(let data):
                members[path] = data
            case .failure(let err):
                throw StorageError.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription)
            }
        }

        // 4d. materials/<uuid>.json (omit materials/ dir if empty)
        for matID in snapshot.materials.keys.sorted() {
            let mat = snapshot.materials[matID]!
            let path = "materials/\(matID.uuidString).json"
            let data = try PackageCodec.encodeMaterial(
                mat,
                images: snapshot.images,
                unknownOptionalJSON: snapshot.unknownOptionalJSON,
                limits: limits
            )
            members[path] = data
        }

        // 4e. images/<sha256>.<png|jpg> (content-deduplicated; omit images/ dir if empty)
        var cumulativeDecodedTextureBytes: UInt64 = 0
        var seenImagePaths = Set<String>()
        for imgID in snapshot.images.keys.sorted() {
            let img = snapshot.images[imgID]!
            let actualSHA = PackageCodec.sha256Hex(img.encodedBytes)
            let digest = actualSHA
            let path = "images/\(digest).\(img.format.fileExtension)"
            guard seenImagePaths.insert(path).inserted else {
                continue // Content-deduplicated
            }
            let header = try ImageHeaderInspector.inspect(
                data: img.encodedBytes,
                expectedFormat: img.format,
                memberName: path,
                limits: limits
            )
            let (nextDecoded, overflow) = cumulativeDecodedTextureBytes.addingReportingOverflow(header.decodedRGBA8Bytes)
            if overflow || nextDecoded > limits.maxDecodedTextureBytes {
                throw StorageError.limitExceeded(
                    kind: "decodedTextureBytes",
                    measured: overflow ? UInt64.max : nextDecoded,
                    limit: limits.maxDecodedTextureBytes,
                    member: path
                )
            }
            cumulativeDecodedTextureBytes = nextDecoded
            members[path] = img.encodedBytes
        }

        // 4f. clips/<uuid>.json (omit clips/ dir if empty)
        for clipID in snapshot.clips.keys.sorted() {
            let clip = snapshot.clips[clipID]!
            let path = "clips/\(clipID.uuidString).json"
            let data = try PackageCodec.encodeClip(
                clip,
                unknownOptionalJSON: snapshot.unknownOptionalJSON,
                limits: limits
            )
            members[path] = data
        }

        // 4g. skeletons/<uuid>.json (omit skeletons/ dir if empty)
        for skelID in snapshot.skeletons.keys.sorted() {
            let skel = snapshot.skeletons[skelID]!
            let path = "skeletons/\(skelID.uuidString).json"
            let data = try PackageCodec.encodeSkeleton(
                skel,
                unknownOptionalJSON: snapshot.unknownOptionalJSON,
                limits: limits
            )
            members[path] = data
        }

        // 5. Build and validate inventory
        if members.count > limits.maxInventoryEntries {
            throw StorageError.limitExceeded(
                kind: "inventoryEntries",
                measured: UInt64(members.count),
                limit: UInt64(limits.maxInventoryEntries),
                member: "manifest.json"
            )
        }

        let sortedPaths = members.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        for p in sortedPaths {
            try PackagePathValidator.validateRelativeMemberPath(p)
        }
        try PackagePathValidator.validateCaseFoldedUniqueness(sortedPaths)

        var inventory: [InventoryEntry] = []
        inventory.reserveCapacity(sortedPaths.count)
        var totalPayloadBytes: UInt64 = 0

        for path in sortedPaths {
            let data = members[path]!
            let byteCount = UInt64(data.count)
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
            inventory.append(InventoryEntry(path: path, bytes: byteCount, sha256: PackageCodec.sha256Hex(data)))
        }

        let savedAtString: String?
        if options.includeSavedAtTimestamp {
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            savedAtString = formatter.string(from: Date())
        } else {
            savedAtString = nil
        }

        let manifest = PackageManifest(
            format: PolyStorageModule.packageFormatTag,
            major: PolyStorageModule.currentSchemaMajor,
            minor: PolyStorageModule.currentSchemaMinor,
            minimumReaderVersion: PolyStorageModule.currentMinimumReaderVersion,
            requiredFeatures: [],
            documentID: targetDocumentID,
            generation: targetGeneration,
            appVersion: options.appVersion,
            savedAt: savedAtString,
            inventory: inventory
        )
        let manifestData = try PackageCodec.encodeManifest(
            manifest,
            unknownOptionalJSON: snapshot.unknownOptionalJSON,
            limits: limits
        )

        // 6. Check available free space before creating staging directory
        let previewBytes = UInt64(options.previewPNGData?.count ?? 0)
        let totalRequiredBytes = totalPayloadBytes &+ UInt64(manifestData.count) &+ previewBytes
        let parentDir = destinationURL.deletingLastPathComponent()
        if !fileSystem.itemExists(at: parentDir) {
            try fileSystem.createDirectory(at: parentDir, withIntermediateDirectories: true)
        }
        let availableBytes = try fileSystem.availableSpaceBytes(at: parentDir)
        if availableBytes < totalRequiredBytes {
            throw StorageError.diskFull(requiredBytes: totalRequiredBytes, availableBytes: availableBytes)
        }

        // 7. Create sibling staging directory and guarantee cleanup on any error
        let stagingURL = parentDir.appendingPathComponent(
            ".macpoly-staging-\(UUID().uuidString.lowercased())",
            isDirectory: true
        )
        var stagingCommitted = false
        defer {
            if !stagingCommitted && fileSystem.itemExists(at: stagingURL) {
                try? fileSystem.removeItem(at: stagingURL)
            }
        }

        try fileSystem.createDirectory(at: stagingURL, withIntermediateDirectories: false)

        // Create only required subdirectories
        var createdSubdirs = Set<String>()
        for path in sortedPaths {
            if let slashIdx = path.lastIndex(of: "/") {
                let subdir = String(path[..<slashIdx])
                if createdSubdirs.insert(subdir).inserted {
                    let subdirURL = stagingURL.appendingPathComponent(subdir, isDirectory: true)
                    try fileSystem.createDirectory(at: subdirURL, withIntermediateDirectories: true)
                }
            }
            let fileURL = stagingURL.appendingPathComponent(path, isDirectory: false)
            try fileSystem.writeData(members[path]!, to: fileURL)
        }

        // Optional Finder preview (excluded from inventory per DOC-01)
        if let previewData = options.previewPNGData {
            let previewURL = stagingURL.appendingPathComponent("preview.png", isDirectory: false)
            try fileSystem.writeData(previewData, to: previewURL)
        }

        // Write manifest.json last in staging
        let stagedManifestURL = stagingURL.appendingPathComponent("manifest.json", isDirectory: false)
        try fileSystem.writeData(manifestData, to: stagedManifestURL)

        // 8. Verify every staged inventory member's byte length & SHA-256 and fsync before replacement (DOC-03)
        for entry in manifest.inventory {
            let stagedFileURL = stagingURL.appendingPathComponent(entry.path, isDirectory: false)
            let readBack = try fileSystem.readData(at: stagedFileURL)
            guard UInt64(readBack.count) == entry.bytes else {
                throw StorageError.inventoryMismatch(
                    member: entry.path,
                    detail: "Staged byte count \(readBack.count) != expected \(entry.bytes)."
                )
            }
            let digest = PackageCodec.sha256Hex(readBack)
            guard digest == entry.sha256 else {
                throw StorageError.inventoryMismatch(
                    member: entry.path,
                    detail: "Staged SHA-256 digest mismatch."
                )
            }
            try fileSystem.fsync(at: stagedFileURL)
        }
        try fileSystem.fsync(at: stagedManifestURL)
        for subdir in createdSubdirs.sorted() {
            try fileSystem.fsync(at: stagingURL.appendingPathComponent(subdir, isDirectory: true))
        }
        try fileSystem.fsync(at: stagingURL)

        // 9. Recheck target file identity & generation immediately before atomic replacement (DOC-03)
        if !options.isSaveCopy {
            let nowExists = fileSystem.itemExists(at: destinationURL)
            if nowExists {
                let targetManifestURL = destinationURL.appendingPathComponent("manifest.json", isDirectory: false)
                if fileSystem.itemExists(at: targetManifestURL) {
                    let liveIdentity = try fileSystem.fileIdentity(at: targetManifestURL)
                    let liveGen = try? readExistingGeneration(at: targetManifestURL, limits: limits)

                    if let prior = priorManifestIdentity {
                        if liveIdentity != prior {
                            throw StorageError.externalConflict(
                                expectedGeneration: expectedGeneration ?? snapshot.generation,
                                actualGeneration: liveGen,
                                reason: "Another process modified the package while save was staging."
                            )
                        }
                        if let expGen = expectedGeneration, let liveGen, liveGen != expGen {
                            throw StorageError.externalConflict(
                                expectedGeneration: expGen,
                                actualGeneration: liveGen,
                                reason: "External writer advanced package generation to \(liveGen)."
                            )
                        }
                    } else if !destinationExists {
                        // A new file appeared at destination while we were staging
                        throw StorageError.externalConflict(
                            expectedGeneration: snapshot.generation,
                            actualGeneration: liveGen,
                            reason: "Another process created a package at the destination during save."
                        )
                    }
                }
            }
        }

        // 10. Atomic coordinated replacement
        try fileSystem.replaceItem(at: destinationURL, withItemAt: stagingURL)
        stagingCommitted = true

        // Best-effort parent directory fsync
        try? fileSystem.fsync(at: parentDir)

        let finalManifestURL = destinationURL.appendingPathComponent("manifest.json", isDirectory: false)
        let finalIdentity = try fileSystem.fileIdentity(at: finalManifestURL)

        return PackageWriteResult(
            url: destinationURL,
            documentID: targetDocumentID,
            generation: targetGeneration,
            writtenRevision: snapshot.revision,
            manifest: manifest,
            fileIdentity: finalIdentity
        )
    }

    private func readExistingGeneration(at manifestURL: URL, limits: StorageLimits) throws -> UInt64 {
        let data = try fileSystem.readData(at: manifestURL)
        let dict = try CanonicalJSONParser.parseObject(data: data, memberName: "manifest.json", limits: limits)
        guard let gen = dict["generation"]?.uint64Value else {
            throw StorageError.schemaValidationFailed(member: "manifest.json", detail: "Missing integer 'generation'.")
        }
        return gen
    }
}

// MARK: - Dirty-State & Revision Save Tracker (DOC-03)

/// Tracks committed revision vs last saved revision so edits made while a save is in flight keep the document dirty (`DOC-03`, `T03`).
public struct DocumentSaveState: Sendable, Equatable {
    public var currentRevision: UInt64
    public var lastSavedRevision: UInt64?
    public var lastSavedGeneration: UInt64
    public var lastSavedFileIdentity: FileIdentity?

    public init(
        currentRevision: UInt64 = 0,
        lastSavedRevision: UInt64? = nil,
        lastSavedGeneration: UInt64 = 0,
        lastSavedFileIdentity: FileIdentity? = nil
    ) {
        self.currentRevision = currentRevision
        self.lastSavedRevision = lastSavedRevision
        self.lastSavedGeneration = lastSavedGeneration
        self.lastSavedFileIdentity = lastSavedFileIdentity
    }

    public var isDirty: Bool {
        guard let saved = lastSavedRevision else { return true }
        return currentRevision != saved
    }

    public mutating func recordCommit(revision: UInt64) {
        currentRevision = revision
    }

    /// Marks only `result.writtenRevision` as saved; if `currentRevision` advanced during the save, `isDirty` remains `true`.
    public mutating func recordSaveCompletion(_ result: PackageWriteResult) {
        lastSavedRevision = result.writtenRevision
        lastSavedGeneration = result.generation
        lastSavedFileIdentity = result.fileIdentity
    }
}
