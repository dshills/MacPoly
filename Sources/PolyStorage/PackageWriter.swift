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
        if snapshot.isReadOnly {
            throw StorageError.readOnlyDocument(
                reason: "Cannot serialize unsupported fields safely. Keep the original package and use a compatible reader."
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

        let requirements = try PackageFeature.requirements(for: snapshot, limits: limits)

        // 2. Determine target document identity & generation
        let targetDocumentID: DocumentID
        let targetGeneration: UInt64
        if options.isSaveCopy {
            targetDocumentID = DocumentID()
            targetGeneration = 1
        } else {
            targetDocumentID = snapshot.documentID
            guard snapshot.generation < UInt64.max else {
                throw StorageError.readOnlyDocument(reason: "Generation limit reached. Save a new copy.")
            }
            targetGeneration = snapshot.generation + 1
        }

        // 3. Inspect existing destination before staging (for external conflict detection)
        let destinationExists = fileSystem.itemExists(at: destinationURL)
        var priorManifestIdentity: FileIdentity?
        var expectedGeneration: UInt64?

        if destinationExists {
            guard !options.isMigrationCopy else {
                throw StorageError.readOnlyDocument(reason: "Choose an unused migration destination.")
            }
            if try fileSystem.isSymlink(at: destinationURL) {
                throw StorageError.symlinkRejected(path: destinationURL.path)
            }
            let existing = destinationURL.appendingPathComponent("manifest.json")
            if fileSystem.itemExists(at: existing) {
                guard try !fileSystem.isSymlink(at: existing) else { throw StorageError.symlinkRejected(path: existing.path) }
                let currentIdentity = try fileSystem.fileIdentity(at: existing)
                let size = try fileSystem.attributes(at: existing).size
                guard size <= UInt64(limits.maxJSONMemberBytes) else {
                    throw StorageError.limitExceeded(kind: "jsonMemberBytes", measured: size,
                        limit: UInt64(limits.maxJSONMemberBytes), member: "manifest.json")
                }
                let header = try CanonicalJSONParser.parseObject(data: fileSystem.readData(at: existing), limits: limits)
                guard header["major"]?.intValue == PolyStorageModule.currentSchemaMajor,
                      let minor = header["minor"]?.intValue, minor <= PolyStorageModule.currentSchemaMinor else {
                    throw StorageError.readOnlyDocument(reason: "Cannot replace a legacy or future package. Save a new copy.")
                }
                var preserved: [String: Data] = [:]
                let (previous, lossless) = try PackageCodec.decodeManifest(from: header, unknownOptionalJSON: &preserved, limits: limits)
                guard lossless else { throw StorageError.readOnlyDocument(reason: "Unsupported destination fields.") }
                let currentGen = previous.generation
                let expGen = options.expectedGeneration ?? (!options.isSaveCopy && snapshot.generation > 0 ? snapshot.generation : nil)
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

        // 4c. meshes/<uuid>.mpmesh (parallel binary encoding on multi-mesh packages; omit meshes/ dir if empty)
        let sortedMeshIDs = snapshot.meshes.keys.sorted()
        if sortedMeshIDs.count >= 2 {
            let meshInputs = sortedMeshIDs.map { ($0, snapshot.meshes[$0]!) }
            final class EncodeBox: @unchecked Sendable {
                var results: [Result<(String, Data), StorageError>?]
                init(count: Int) { self.results = Array(repeating: nil, count: count) }
            }
            let box = EncodeBox(count: meshInputs.count)
            DispatchQueue.concurrentPerform(iterations: meshInputs.count) { idx in
                let (mid, handle) = meshInputs[idx]
                let path = "meshes/\(mid.uuidString).mpmesh"
                switch handle.encodeMPMesh() {
                case .success(let data):
                    box.results[idx] = .success((path, data))
                case .failure(let err):
                    box.results[idx] = .failure(.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription))
                }
            }
            for idx in 0..<meshInputs.count {
                if let res = box.results[idx] {
                    let (path, data) = try res.get()
                    members[path] = data
                }
            }
        } else {
            for mid in sortedMeshIDs {
                let handle = snapshot.meshes[mid]!
                let path = "meshes/\(mid.uuidString).mpmesh"
                switch handle.encodeMPMesh() {
                case .success(let data):
                    members[path] = data
                case .failure(let err):
                    throw StorageError.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription)
                }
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

        // 4e. images/<sha256>.<png|jpg> (content-deduplicated; cache SHA-256 so inventory never hashes images twice!)
        var cumulativeDecodedTextureBytes: UInt64 = 0
        var seenImagePaths = Set<String>()
        var precomputedSHAs: [String: String] = [:]
        let sortedImgIDs = snapshot.images.keys.sorted()
        if sortedImgIDs.count >= 2 {
            let imgInputs = sortedImgIDs.map { snapshot.images[$0]! }
            final class HashBox: @unchecked Sendable {
                var hashes: [String]
                init(count: Int) { self.hashes = Array(repeating: "", count: count) }
            }
            let hBox = HashBox(count: imgInputs.count)
            DispatchQueue.concurrentPerform(iterations: imgInputs.count) { idx in
                hBox.hashes[idx] = PackageCodec.sha256Hex(imgInputs[idx].encodedBytes)
            }
            for (idx, img) in imgInputs.enumerated() {
                let digest = hBox.hashes[idx]
                guard digest == img.sha256 else {
                    throw StorageError.inventoryMismatch(member: img.name, detail: "Embedded bytes differ from the image identity.")
                }
                let path = "images/\(digest).\(img.format.fileExtension)"
                guard seenImagePaths.insert(path).inserted else { continue }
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
                precomputedSHAs[path] = digest
            }
        } else {
            for imgID in sortedImgIDs {
                let img = snapshot.images[imgID]!
                let digest = PackageCodec.sha256Hex(img.encodedBytes)
                guard digest == img.sha256 else {
                    throw StorageError.inventoryMismatch(member: img.name, detail: "Embedded bytes differ from the image identity.")
                }
                let path = "images/\(digest).\(img.format.fileExtension)"
                guard seenImagePaths.insert(path).inserted else { continue }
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
                precomputedSHAs[path] = digest
            }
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

        // Compute remaining payload SHA-256 digests in parallel across CPU cores
        let memberArray = sortedPaths.map { (path: $0, data: members[$0]!, cachedSHA: precomputedSHAs[$0]) }
        final class InvHashBox: @unchecked Sendable {
            var hashes: [String]
            init(count: Int) { self.hashes = Array(repeating: "", count: count) }
        }
        let invHashBox = InvHashBox(count: memberArray.count)
        if memberArray.count >= 4 {
            DispatchQueue.concurrentPerform(iterations: memberArray.count) { idx in
                let item = memberArray[idx]
                invHashBox.hashes[idx] = item.cachedSHA ?? PackageCodec.sha256Hex(item.data)
            }
        } else {
            for idx in 0..<memberArray.count {
                let item = memberArray[idx]
                invHashBox.hashes[idx] = item.cachedSHA ?? PackageCodec.sha256Hex(item.data)
            }
        }

        var inventory: [InventoryEntry] = []
        inventory.reserveCapacity(sortedPaths.count)
        var totalPayloadBytes: UInt64 = 0

        for (idx, item) in memberArray.enumerated() {
            let byteCount = UInt64(item.data.count)
            let (nextTotal, overflow) = totalPayloadBytes.addingReportingOverflow(byteCount)
            if overflow || nextTotal > limits.maxTotalPayloadBytes {
                throw StorageError.limitExceeded(
                    kind: "totalPayloadBytes",
                    measured: overflow ? UInt64.max : nextTotal,
                    limit: limits.maxTotalPayloadBytes,
                    member: item.path
                )
            }
            totalPayloadBytes = nextTotal
            inventory.append(InventoryEntry(path: item.path, bytes: byteCount, sha256: invHashBox.hashes[idx]))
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
            minimumReaderVersion: requirements.minimumReader,
            requiredFeatures: requirements.features,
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

        // Create only required subdirectories first, then write staged payloads (parallel for real local FS)
        var createdSubdirs = Set<String>()
        for path in sortedPaths {
            if let slashIdx = path.lastIndex(of: "/") {
                let subdir = String(path[..<slashIdx])
                if createdSubdirs.insert(subdir).inserted {
                    let subdirURL = stagingURL.appendingPathComponent(subdir, isDirectory: true)
                    try fileSystem.createDirectory(at: subdirURL, withIntermediateDirectories: true)
                }
            }
        }
        let allowParallelIO = !(fileSystem is FaultInjectingFileSystem) && sortedPaths.count >= 4
        if allowParallelIO {
            let fs = fileSystem
            final class WriteErrBox: @unchecked Sendable {
                var errors: [Error?]
                init(count: Int) { self.errors = Array(repeating: nil, count: count) }
            }
            let wBox = WriteErrBox(count: memberArray.count)
            DispatchQueue.concurrentPerform(iterations: memberArray.count) { idx in
                let item = memberArray[idx]
                let fileURL = stagingURL.appendingPathComponent(item.path, isDirectory: false)
                do {
                    try fs.writeData(item.data, to: fileURL)
                } catch {
                    wBox.errors[idx] = error
                }
            }
            for err in wBox.errors {
                if let err { throw err }
            }
        } else {
            for item in memberArray {
                let fileURL = stagingURL.appendingPathComponent(item.path, isDirectory: false)
                try fileSystem.writeData(item.data, to: fileURL)
            }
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
        if allowParallelIO {
            let fs = fileSystem
            let entries = manifest.inventory
            final class VerifyErrBox: @unchecked Sendable {
                var errors: [Error?]
                init(count: Int) { self.errors = Array(repeating: nil, count: count) }
            }
            let vBox = VerifyErrBox(count: entries.count)
            DispatchQueue.concurrentPerform(iterations: entries.count) { idx in
                let entry = entries[idx]
                let stagedFileURL = stagingURL.appendingPathComponent(entry.path, isDirectory: false)
                do {
                    let readBack = try fs.readData(at: stagedFileURL)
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
                    try fs.fsync(at: stagedFileURL)
                } catch {
                    vBox.errors[idx] = error
                }
            }
            for err in vBox.errors {
                if let err { throw err }
            }
        } else {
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
        }
        guard try fileSystem.readData(at: stagedManifestURL) == manifestData else {
            throw StorageError.inventoryMismatch(member: "manifest.json", detail: "Staged manifest differs from encoded data.")
        }
        try fileSystem.fsync(at: stagedManifestURL)
        for subdir in createdSubdirs.sorted() {
            try fileSystem.fsync(at: stagingURL.appendingPathComponent(subdir, isDirectory: true))
        }
        try fileSystem.fsync(at: stagingURL)

        // 9. Recheck target file identity & generation immediately before atomic replacement (DOC-03)
        let targetManifestURL = destinationURL.appendingPathComponent("manifest.json", isDirectory: false)
        if let prior = priorManifestIdentity {
            guard fileSystem.itemExists(at: targetManifestURL),
                  try fileSystem.fileIdentity(at: targetManifestURL) == prior,
                  try readExistingGeneration(at: targetManifestURL, limits: limits) == expectedGeneration else {
                throw StorageError.externalConflict(
                    expectedGeneration: expectedGeneration ?? snapshot.generation,
                    actualGeneration: try? readExistingGeneration(at: targetManifestURL, limits: limits),
                    reason: "Another process changed or removed the package during save."
                )
            }
        } else if !destinationExists && fileSystem.itemExists(at: destinationURL) {
            throw StorageError.externalConflict(
                expectedGeneration: snapshot.generation,
                actualGeneration: nil,
                reason: "Another process created a package at the destination during save."
            )
        }

        // 10. Atomic coordinated replacement
        if options.isMigrationCopy {
            let staged = try PackageReader(fileSystem: fileSystem, limits: limits).read(at: stagingURL)
            guard !staged.requiresRepair, !staged.snapshot.isReadOnly,
                  staged.snapshot.semanticHash() == snapshot.semanticHash() else {
                throw StorageError.migrationFailed(fromVersion: "source", detail: "Staged copy did not reproduce the source.")
            }
            try fileSystem.publishNewPackage(at: destinationURL, from: stagingURL)
        } else {
            try fileSystem.replaceItem(at: destinationURL, withItemAt: stagingURL)
        }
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
