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
        try StoragePipeline.measure("PackageWrite") {
            var local = snapshot
            if let source = options.sourcePackageURL { local.packageURL = source }
            // Archive and migration copies publish exclusively to a new path.
            // Packed archives already use that path as their reference base.
            if options.isSaveCopy, !options.isMigrationCopy, let source = local.packageURL {
                // AppKit may stage elsewhere before publishing to the chosen URL.
                try requireSeparateCopy(at: destinationURL, from: source)
                if let final = options.finalPackageURL, final != destinationURL {
                    try requireSeparateCopy(at: final, from: source)
                }
            }
            local.relocatePackage(to: options.finalPackageURL ?? destinationURL)
            return try save(snapshot: local, to: destinationURL, options: options)
        }
    }

    private func requireSeparateCopy(at destination: URL, from source: URL) throws {
        let original = source.resolvingSymlinksInPath()
        let copy = destination.resolvingSymlinksInPath()
        if original.path != copy.path {
            // Differently cased names may still refer to the same package.
            guard fileSystem.itemExists(at: original), fileSystem.itemExists(at: copy) else { return }
            let a = try fileSystem.fileIdentity(at: original)
            let b = try fileSystem.fileIdentity(at: copy)
            guard a.deviceID == b.deviceID && a.inode == b.inode else { return }
        }
        throw StorageError.invalidPath(path: destination.path, reason: "Choose a different name or folder for the copy so the open project stays unchanged.")
    }

    private func save(snapshot: DocumentSnapshot, to destinationURL: URL, options: PackageWriteOptions) throws -> PackageWriteResult {
        try Task.checkCancellation()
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

        var requirements = try PackageFeature.requirements(for: snapshot, limits: limits)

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
        // AppKit may publish a temporary package to a different final URL.
        // Check both places before staging and again just before handing it back.
        var targets = [destinationURL]
        if let final = options.finalPackageURL, final != destinationURL { targets.append(final) }
        let destinations = try targets.map { try inspect($0, snapshot: snapshot, options: options) }

        // 4. Encode all required package members deterministically in memory
        var members: [String: Data] = [:]

        // 4a. scene.json
        let sceneData = try PackageCodec.encodeScene(from: snapshot, limits: limits, requirements: &requirements)
        members["scene.json"] = sceneData

        // 4b. render.json
        let renderData = try PackageCodec.encodeRenderSettings(
            snapshot.renderSettings,
            unknownOptionalJSON: snapshot.unknownOptionalJSON,
            limits: limits
        )
        members["render.json"] = renderData

        // 4c. meshes/<uuid>.mpmesh (parallel binary encoding on multi-mesh packages; omit meshes/ dir if empty)
        let meshInputs = snapshot.meshes.keys.sorted().map { ($0, snapshot.meshes[$0]!) }
        try StoragePipeline.measure("MeshEncode") {
            try StoragePipeline.process(meshInputs, work: { pair in
                let (mid, handle) = pair
                switch handle.encodeMPMesh() {
                case .success(let data): return data
                case .failure(let error):
                    throw StorageError.corruptMesh(meshID: mid, member: "meshes/\(mid.uuidString).mpmesh",
                                                   detail: error.localizedDescription)
                }
            }) { pair, data in
                members["meshes/\(pair.0.uuidString).mpmesh"] = data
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
        let images = snapshot.images.keys.sorted().map { snapshot.images[$0]! }
        try StoragePipeline.measure("ImageHash") {
            try StoragePipeline.process(images, bytes: { UInt64($0.encodedBytes.count) },
                                        work: { PackageCodec.sha256Hex($0.encodedBytes) }) { img, digest in
                guard digest == img.sha256 else {
                    throw StorageError.inventoryMismatch(member: img.name, detail: "Embedded bytes differ from the image identity.")
                }
                let path = "images/\(digest).\(img.format.fileExtension)"
                guard seenImagePaths.insert(path).inserted else { return }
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

        // 4h. paint/<uuid>.mppaint (omit paint/ dir if empty)
        for (id, stack) in snapshot.paintStacks { members[PaintMember.path(id)] = try stack.encoded() }

        // 4i. motions/<object uuid>.mpmotion (omit motions/ dir if empty)
        for item in MotionMember.members(of: snapshot) { members[item.path] = MotionMember.encode(item.motion, for: item.id) }

        // 4i. volumes/<object uuid>.mpvolumes (omit volumes/ dir if empty). A bake already knows its digest.
        for item in VolumeMember.members(of: snapshot) {
            members[item.path] = item.bake.encoded
            precomputedSHAs[item.path] = item.bake.digest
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
        var inventory: [InventoryEntry] = []
        inventory.reserveCapacity(sortedPaths.count)
        var totalPayloadBytes: UInt64 = 0
        try StoragePipeline.measure("InventoryHash") {
            try StoragePipeline.process(memberArray, bytes: { UInt64($0.data.count) },
                                        work: { $0.cachedSHA ?? PackageCodec.sha256Hex($0.data) }) { item, digest in
                let byteCount = UInt64(item.data.count)
                let (nextTotal, overflow) = totalPayloadBytes.addingReportingOverflow(byteCount)
                guard !overflow, nextTotal <= limits.maxTotalPayloadBytes else {
                    throw StorageError.limitExceeded(kind: "totalPayloadBytes", measured: overflow ? .max : nextTotal,
                                                     limit: limits.maxTotalPayloadBytes, member: item.path)
                }
                totalPayloadBytes = nextTotal
                inventory.append(InventoryEntry(path: item.path, bytes: byteCount, sha256: digest))
            }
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
        let allowParallelIO = !(fileSystem is FaultInjectingFileSystem)
        try StoragePipeline.measure("StageWrite") {
            try StoragePipeline.process(memberArray, parallel: allowParallelIO,
                                        memoryBudget: limits.maxWorkingMemoryBytes, bytes: { UInt64($0.data.count) }, work: { item in
                let fileURL = stagingURL.appendingPathComponent(item.path, isDirectory: false)
                try fileSystem.writeData(item.data, to: fileURL)
            }, consume: { _, _ in })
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
        try StoragePipeline.measure("StageVerify") {
            try StoragePipeline.process(manifest.inventory, parallel: allowParallelIO,
                                        memoryBudget: limits.maxWorkingMemoryBytes, bytes: { $0.bytes }, work: { entry in
                let url = stagingURL.appendingPathComponent(entry.path, isDirectory: false)
                let readBack = try fileSystem.readData(at: url)
                guard UInt64(readBack.count) == entry.bytes else {
                    throw StorageError.inventoryMismatch(member: entry.path,
                        detail: "Staged byte count \(readBack.count) != expected \(entry.bytes).")
                }
                guard PackageCodec.sha256Hex(readBack) == entry.sha256 else {
                    throw StorageError.inventoryMismatch(member: entry.path, detail: "Staged SHA-256 digest mismatch.")
                }
                try StoragePipeline.measure("MemberSync") { try fileSystem.fsyncBarrier(at: url) }
            }, consume: { _, _ in })
        }

        try StoragePipeline.measure("DirectorySync") {
            if let preview = options.previewPNGData {
                let url = stagingURL.appendingPathComponent("preview.png", isDirectory: false)
                guard try fileSystem.readData(at: url) == preview else {
                    throw StorageError.inventoryMismatch(member: "preview.png", detail: "Staged preview differs from encoded data.")
                }
                try fileSystem.fsyncBarrier(at: url)
            }
            guard try fileSystem.readData(at: stagedManifestURL) == manifestData else {
                throw StorageError.inventoryMismatch(member: "manifest.json", detail: "Staged manifest differs from encoded data.")
            }
            for subdir in createdSubdirs.sorted() {
                try fileSystem.fsyncBarrier(at: stagingURL.appendingPathComponent(subdir, isDirectory: true))
            }
            try fileSystem.fsync(at: stagedManifestURL)
            try fileSystem.fsync(at: stagingURL)
        }

        try Task.checkCancellation()
        // 9. Recheck target file identity & generation immediately before atomic replacement (DOC-03)
        for (target, state) in zip(targets, destinations) {
            try recheck(target, state: state, generation: snapshot.generation, limits: limits)
        }

        // 10. Atomic coordinated replacement
        try StoragePipeline.measure("PublishPackage") {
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

    private enum DestinationState {
        case missing
        case empty(FileIdentity)
        case package(FileIdentity, UInt64)
    }

    private func inspect(_ destinationURL: URL, snapshot: DocumentSnapshot, options: PackageWriteOptions) throws -> DestinationState {
        if destinationURL.isProtectedExample {
            throw StorageError.readOnlyDocument(reason: destinationURL.isInsideAnApp
                ? "This place is inside an application. Save the project in a folder of your own."
                : "This gallery example is read-only. Save a copy in a folder of your own.")
        }
        let limits = options.limits
        if fileSystem.itemExists(at: destinationURL) {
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
                return .package(currentIdentity, expGen ?? currentGen)
            } else {
                // An empty directory may be the caller's staging area. Never
                // treat an ordinary file or a folder of unrelated work as one.
                guard try fileSystem.attributes(at: destinationURL).isDirectory,
                      try fileSystem.contentsOfDirectory(at: destinationURL).isEmpty else {
                    throw StorageError.invalidPath(path: destinationURL.path,
                        reason: "Choose a new project location. This destination contains other work.")
                }
                return .empty(try fileSystem.fileIdentity(at: destinationURL))
            }
        }
        return .missing
    }

    private func recheck(_ destinationURL: URL, state: DestinationState, generation: UInt64, limits: StorageLimits) throws {
        let targetManifestURL = destinationURL.appendingPathComponent("manifest.json", isDirectory: false)
        switch state {
        case let .package(prior, expectedGeneration):
            guard fileSystem.itemExists(at: targetManifestURL),
                  try fileSystem.fileIdentity(at: targetManifestURL) == prior,
                  try readExistingGeneration(at: targetManifestURL, limits: limits) == expectedGeneration else {
                throw StorageError.externalConflict(
                    expectedGeneration: expectedGeneration,
                    actualGeneration: try? readExistingGeneration(at: targetManifestURL, limits: limits),
                    reason: "Another process changed or removed the package during save."
                )
            }
        case let .empty(prior):
            guard fileSystem.itemExists(at: destinationURL),
                  try !fileSystem.isSymlink(at: destinationURL),
                  try fileSystem.fileIdentity(at: destinationURL) == prior,
                  try fileSystem.contentsOfDirectory(at: destinationURL).isEmpty else {
                throw StorageError.externalConflict(expectedGeneration: generation, actualGeneration: nil,
                    reason: "The destination directory changed during save.")
            }
        case .missing:
            guard fileSystem.itemExists(at: destinationURL) else { return }
            throw StorageError.externalConflict(
                expectedGeneration: generation,
                actualGeneration: nil,
                reason: "Another process created a package at the destination during save."
            )
        }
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
