import Foundation
import PolyCore

// MARK: - Recovery Metadata Types (DOC-04)

public struct RecoveryBlobReference: Sendable, Hashable {
    public let relativePath: String
    public let blobFileName: String
    public let bytes: UInt64
    public let sha256: String

    public init(relativePath: String, blobFileName: String, bytes: UInt64, sha256: String) {
        self.relativePath = relativePath
        self.blobFileName = blobFileName
        self.bytes = bytes
        self.sha256 = sha256
    }
}

public struct RecoveryCheckpointSummary: Sendable, Hashable {
    public let documentID: DocumentID
    public let documentName: String
    public let revision: UInt64
    public let sequence: UInt64
    public let timestamp: Date
    public let isUntitled: Bool
    public let checkpointURL: URL
    public let blobCount: Int

    public init(
        documentID: DocumentID,
        documentName: String,
        revision: UInt64,
        sequence: UInt64,
        timestamp: Date,
        isUntitled: Bool,
        checkpointURL: URL,
        blobCount: Int
    ) {
        self.documentID = documentID
        self.documentName = documentName
        self.revision = revision
        self.sequence = sequence
        self.timestamp = timestamp
        self.isUntitled = isUntitled
        self.checkpointURL = checkpointURL
        self.blobCount = blobCount
    }
}

public struct RecoverableDocumentInfo: Sendable, Hashable {
    public let documentID: DocumentID
    public let documentName: String
    public let revision: UInt64
    public let timestamp: Date
    public let isUntitled: Bool
    public let checkpointURL: URL
    public let checkpointSequence: UInt64
    public let fellBackFromCorruptCheckpoint: Bool
    /// The newer checkpoint could not be read, for example because a volume is offline.
    public let newerCheckpointUnavailable: String?

    public init(
        documentID: DocumentID,
        documentName: String,
        revision: UInt64,
        timestamp: Date,
        isUntitled: Bool,
        checkpointURL: URL,
        checkpointSequence: UInt64,
        fellBackFromCorruptCheckpoint: Bool,
        newerCheckpointUnavailable: String? = nil
    ) {
        self.documentID = documentID
        self.documentName = documentName
        self.revision = revision
        self.timestamp = timestamp
        self.isUntitled = isUntitled
        self.checkpointURL = checkpointURL
        self.checkpointSequence = checkpointSequence
        self.fellBackFromCorruptCheckpoint = fellBackFromCorruptCheckpoint
        self.newerCheckpointUnavailable = newerCheckpointUnavailable
    }
}

/// Startup can still offer verified copies when another document could not be scanned.
public struct RecoveryScan: Sendable {
    public let documents: [RecoverableDocumentInfo]
    public let failures: [StorageError]
}

// MARK: - RecoveryManager Actor (DOC-04, ARCH-02)

/// Manages independent local recovery checkpoints with shared SHA-256 image blob deduplication,
/// retention of up to 2 verified checkpoints per document, per-document write coalescing,
/// fallback from corrupt newest checkpoints, and clean-close retirement (`DOC-04`, `T03`).
public actor RecoveryManager {
    public static let maxRetainedCheckpointsPerDocument = 2

    public let baseDirectory: URL
    public let fileSystem: any StorageFileSystem
    public let limits: StorageLimits

    /// Reports the document whose protection changed, with its warning, or nil once it is protected again.
    public typealias ProtectionChangeHandler = @Sendable (DocumentID, String?) -> Void
    /// How long to wait before the given retry, counted from 1.
    public typealias RetrySchedule = @Sendable (Int) -> Duration

    /// Backs off to one attempt every 30 seconds, the longest DOC-04 lets a dirty revision wait.
    public static let defaultRetrySchedule: RetrySchedule = { attempt in
        .seconds(min(30, 2 << min(max(attempt, 1) - 1, 4)))
    }

    private let retrySchedule: RetrySchedule
    private var warningHandler: ProtectionChangeHandler?

    // Per-document coalescing state
    private struct PendingRequest {
        var snapshot: DocumentSnapshot
        var isUntitled: Bool
        /// False once a write failed in a way that only an edit can fix.
        var canRetry = true
    }
    /// The newest revision of a document that no checkpoint covers, because writing it failed.
    private struct UnprotectedRevision {
        var request: PendingRequest
        var warning: String
        var failures: Int
        var retry: Task<Void, Never>?
    }
    private var unprotected: [DocumentID: UnprotectedRevision] = [:]
    private var inFlightDocuments: Set<DocumentID> = []
    private struct SaveDuringWrite {
        let revision: UInt64
        var supersedesActiveRequest: Bool
    }
    private var savedDuringWrite: [DocumentID: SaveDuringWrite] = [:]
    private var pendingRequests: [DocumentID: PendingRequest] = [:]
    private var idleWaiters: [DocumentID: [CheckedContinuation<Void, Never>]] = [:]
    private var completedWriteCount: [DocumentID: Int] = [:]
    private var lastIO: Task<Void, Never>?

    public static func defaultBaseDirectory() -> URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("MacPoly", isDirectory: true)
            .appendingPathComponent("Recovery", isDirectory: true)
    }

    public init(
        baseDirectory: URL = RecoveryManager.defaultBaseDirectory(),
        fileSystem: any StorageFileSystem = LocalFileSystem(),
        limits: StorageLimits = .default,
        retrySchedule: @escaping RetrySchedule = RecoveryManager.defaultRetrySchedule,
        onProtectionWarningChanged: ProtectionChangeHandler? = nil
    ) {
        self.baseDirectory = baseDirectory
        self.fileSystem = fileSystem
        self.limits = limits
        self.retrySchedule = retrySchedule
        self.warningHandler = onProtectionWarningChanged
    }

    /// Persistent warning while storage or permissions keep a document from being checkpointed (`DOC-04`).
    public func protectionWarning(for documentID: DocumentID) -> String? {
        unprotected[documentID]?.warning
    }

    /// Number of checkpoint write operations actually executed for `documentID` (useful for verifying coalescing in tests).
    public func writeCount(for documentID: DocumentID) -> Int {
        completedWriteCount[documentID] ?? 0
    }

    public var blobsDirectory: URL {
        baseDirectory.appendingPathComponent("blobs", isDirectory: true)
    }

    public var documentsDirectory: URL {
        baseDirectory.appendingPathComponent("documents", isDirectory: true)
    }

    public func documentRecoveryDirectory(for documentID: DocumentID) -> URL {
        documentsDirectory.appendingPathComponent(documentID.uuidString, isDirectory: true)
    }

    // MARK: - Scheduling & Coalescing (DOC-04, ARCH-02)

    /// Schedules a checkpoint without blocking the caller; coalesces concurrent requests for the same document
    /// so at most one write runs at a time and at most one follow-up runs for the newest dirty revision.
    public func scheduleCheckpoint(for snapshot: DocumentSnapshot, isUntitled: Bool = false) {
        let docID = snapshot.documentID
        if inFlightDocuments.contains(docID) {
            // Actor arrival order determines recency. Undo moves to an earlier revision.
            pendingRequests[docID] = PendingRequest(snapshot: snapshot, isUntitled: isUntitled)
            return
        }

        inFlightDocuments.insert(docID)
        Task { [weak self] in
            guard let self else { return }
            _ = await self.writeAndDrain(PendingRequest(snapshot: snapshot, isUntitled: isUntitled))
        }
    }

    /// Writes a verified checkpoint directly (coordinating with any in-flight write for the same document)
    /// and returns the resulting summary or throws on storage/permission failure.
    public func writeCheckpoint(
        for snapshot: DocumentSnapshot,
        isUntitled: Bool = false
    ) async throws -> RecoveryCheckpointSummary {
        await claimDocument(snapshot.documentID)
        return try await writeAndDrain(PendingRequest(snapshot: snapshot, isUntitled: isUntitled)).get()
    }

    /// Awaits until all active and coalesced checkpoint writes for `documentID` have finished.
    public func waitForIdle(documentID: DocumentID) async {
        guard inFlightDocuments.contains(documentID) else { return }
        await withCheckedContinuation { continuation in
            idleWaiters[documentID, default: []].append(continuation)
        }
    }

    /// Waits for exclusive use of a document. One finished write resumes every waiter, so each must check again.
    private func claimDocument(_ docID: DocumentID) async {
        while inFlightDocuments.contains(docID) {
            await waitForIdle(documentID: docID)
        }
        inFlightDocuments.insert(docID)
    }

    /// Writes `first`, then any newer request that arrived meanwhile, and releases the document. A failed write
    /// must drain the queue too: a request left behind would later replace a newer checkpoint. If the last write
    /// failed, its revision is retried until a checkpoint, a save or a clean close covers it.
    private func writeAndDrain(_ first: PendingRequest) async -> Result<RecoveryCheckpointSummary, any Error> {
        let docID = first.snapshot.documentID
        defer { finishDocumentLoop(docID) }
        // This write replaces any retry that is still waiting.
        cancelRetry(for: docID)
        let result = await write(first)
        while let next = pendingRequests.removeValue(forKey: docID) {
            // A request received after a clean save may be an Undo to an earlier revision.
            savedDuringWrite[docID]?.supersedesActiveRequest = false
            _ = await write(next)
        }
        scheduleRetry(for: docID)
        return result
    }

    private func scheduleRetry(for docID: DocumentID) {
        guard let failed = unprotected[docID], failed.request.canRetry else { return }
        let delay = retrySchedule(failed.failures)
        unprotected[docID]?.retry = Task { [weak self] in
            try? await Task.sleep(for: delay)
            guard !Task.isCancelled else { return }
            await self?.retryNow(docID)
        }
    }

    private func retryNow(_ docID: DocumentID) {
        // A save may have covered the revision while this call waited its turn. A write that claimed the document
        // meanwhile is newer: queueing behind it would replace its checkpoint with this older revision.
        guard !Task.isCancelled, !inFlightDocuments.contains(docID), let failed = unprotected[docID] else { return }
        scheduleCheckpoint(for: failed.request.snapshot, isUntitled: failed.request.isUntitled)
    }

    private func cancelRetry(for docID: DocumentID) {
        unprotected[docID]?.retry?.cancel()
        unprotected[docID]?.retry = nil
    }

    /// A clean save supersedes older work. A save racing with edits only protects the exact revision
    /// written, because Undo can make even a numerically smaller revision the latest unsaved edit.
    public func recordSave(of documentID: DocumentID, revision: UInt64, isCurrentRevision: Bool = false) {
        if inFlightDocuments.contains(documentID) {
            savedDuringWrite[documentID] = SaveDuringWrite(revision: revision, supersedesActiveRequest: isCurrentRevision)
            if isCurrentRevision { pendingRequests.removeValue(forKey: documentID) }
        }
        if isCurrentRevision || unprotected[documentID]?.request.snapshot.revision == revision {
            markProtected(documentID)
        }
    }

    private func write(_ request: PendingRequest) async -> Result<RecoveryCheckpointSummary, any Error> {
        let docID = request.snapshot.documentID
        let (base, fs, lim) = (baseDirectory, fileSystem, limits)
        do {
            let summary = try await performIO {
                try RecoveryIO.writeVerifiedCheckpoint(
                    snapshot: request.snapshot,
                    isUntitled: request.isUntitled,
                    baseDirectory: base,
                    fileSystem: fs,
                    limits: lim
                )
            }
            completedWriteCount[docID, default: 0] += 1
            markProtected(docID)
            return .success(summary)
        } catch {
            if let saved = savedDuringWrite[docID], saved.supersedesActiveRequest || request.snapshot.revision == saved.revision {
                markProtected(docID)
            } else {
                markUnprotected(request, error: error)
            }
            return .failure(error)
        }
    }

    /// Runs disk work off the actor, one operation at a time across all documents (ARCH-02). Image blobs are
    /// shared, and a checkpoint stores its blobs before it publishes the metadata that names them. Collecting
    /// unreferenced blobs for another document in that gap would delete them.
    private func performIO<T: Sendable>(_ work: @escaping @Sendable () throws -> T) async throws -> T {
        let previous = lastIO
        let task = Task.detached(priority: .utility) {
            await previous?.value
            return try work()
        }
        lastIO = Task.detached(priority: .utility) { _ = await task.result }
        return try await task.value
    }

    private func finishDocumentLoop(_ docID: DocumentID) {
        inFlightDocuments.remove(docID)
        savedDuringWrite.removeValue(forKey: docID)
        let waiters = idleWaiters.removeValue(forKey: docID) ?? []
        for w in waiters {
            w.resume()
        }
    }

    private func markProtected(_ docID: DocumentID) {
        cancelRetry(for: docID)
        if unprotected.removeValue(forKey: docID) != nil { warningHandler?(docID, nil) }
    }

    private func markUnprotected(_ request: PendingRequest, error: any Error) {
        let docID = request.snapshot.documentID
        var request = request
        request.canRetry = (error as? StorageError)?.isCausedByDocumentContent != true
        var warning = "Recovery checkpoint protection failed for '\(request.snapshot.name)': \(error.localizedDescription)"
        if request.canRetry { warning += " MacPoly will keep retrying." }
        let previous = unprotected[docID]
        unprotected[docID] = UnprotectedRevision(
            request: request, warning: warning, failures: (previous?.failures ?? 0) + 1, retry: nil)
        if previous?.warning != warning { warningHandler?(docID, warning) }
    }

    // MARK: - Discovery, Recovery & Retirement (DOC-04, T03)

    /// Scans the recovery store and returns the newest verified checkpoint per recoverable document.
    /// Automatically falls back to the valid older checkpoint if the newest checkpoint is corrupt (`T03`).
    public func discoverRecoverableDocuments() throws -> [RecoverableDocumentInfo] {
        let scan = try scanRecoverableDocuments()
        if let failure = scan.failures.first { throw failure }
        return scan.documents
    }

    public func scanRecoverableDocuments() throws -> RecoveryScan {
        try RecoveryIO.scanRecoverableDocuments(
            baseDirectory: baseDirectory,
            fileSystem: fileSystem,
            limits: limits
        )
    }

    /// Loads a recovered document as an **unsaved copy** with a brand-new `DocumentID` and `generation = 0`,
    /// never mutating or replacing any original `.macpoly` file on disk (`DOC-04`).
    public func openRecoveredCopy(from info: RecoverableDocumentInfo) throws -> PackageLoadResult {
        try RecoveryIO.openRecoveredCopy(
            from: info,
            baseDirectory: baseDirectory,
            fileSystem: fileSystem,
            limits: limits
        )
    }

    /// Retires all recovery checkpoints for `documentID` (called on verified clean close or explicit discard)
    /// and garbage-collects unreferenced shared image blobs.
    public func retireCheckpoints(for documentID: DocumentID) async throws {
        await claimDocument(documentID)
        markProtected(documentID)
        defer {
            // Requests that arrived during the removal belong to a document that is now closed.
            pendingRequests.removeValue(forKey: documentID)
            finishDocumentLoop(documentID)
        }

        let docDir = documentRecoveryDirectory(for: documentID)
        let (base, fs, lim) = (baseDirectory, fileSystem, limits)
        try await performIO {
            if fs.itemExists(at: docDir) {
                try fs.removeItem(at: docDir)
            }
            try RecoveryIO.garbageCollectUnreferencedBlobs(baseDirectory: base, fileSystem: fs, limits: lim)
        }
    }

    /// Lists all checkpoint directory URLs currently stored for `documentID`, sorted newest first.
    public func checkpointDirectories(for documentID: DocumentID) throws -> [URL] {
        let docDir = documentRecoveryDirectory(for: documentID)
        do {
            return try RecoveryIO.checkpoints(in: docDir, fileSystem: fileSystem).map(\.url)
        } catch StorageError.fileNotFound {
            return []
        }
    }
}

// MARK: - RecoveryIO Implementation (Pure Synchronous Helper Executed Off-Actor)

private struct CheckpointMetadata: Sendable {
    let documentID: DocumentID
    let documentName: String
    let revision: UInt64
    let generation: UInt64
    let sequence: UInt64
    let timestampEpochSeconds: Double
    let isUntitled: Bool
    let blobRefs: [RecoveryBlobReference]
}

private enum RecoveryIO {
    static let metaFilename = "checkpoint-meta.json"

    static func parseCheckpointSequence(fromDirectoryName name: String) -> UInt64? {
        guard name.hasPrefix("checkpoint-") else { return nil }
        let rest = name.dropFirst("checkpoint-".count)
        let firstPart = rest.split(separator: "-", maxSplits: 1).first.map(String.init) ?? ""
        return UInt64(firstPart)
    }

    static func checkpoints(in directory: URL, fileSystem: any StorageFileSystem) throws -> [(seq: UInt64, url: URL)] {
        try fileSystem.contentsOfDirectory(at: directory).compactMap { url -> (seq: UInt64, url: URL)? in
            guard let seq = parseCheckpointSequence(fromDirectoryName: url.lastPathComponent) else { return nil }
            return (seq, url)
        }.sorted { $0.seq > $1.seq }
    }

    /// Keeps a verified blob that is already there.
    private static func storeBlob(_ data: Data, named name: String, sha: String, in directory: URL, fileSystem: any StorageFileSystem) throws {
        let url = directory.appendingPathComponent(name, isDirectory: false)
        if fileSystem.itemExists(at: url), let existing = try? fileSystem.readData(at: url), existing.count == data.count,
           PackageCodec.sha256Hex(existing) == sha { return }
        let staged = directory.appendingPathComponent(".macpoly-staging-blob-\(UUID().uuidString.lowercased())", isDirectory: false)
        defer {
            if fileSystem.itemExists(at: staged) { try? fileSystem.removeItem(at: staged) }
        }
        try fileSystem.writeData(data, to: staged)
        let readBack = try fileSystem.readData(at: staged)
        guard readBack.count == data.count && PackageCodec.sha256Hex(readBack) == sha else {
            throw StorageError.recoveryFailed(detail: "Shared blob verification failed for \(name).")
        }
        try fileSystem.fsync(at: staged)
        try fileSystem.replaceItem(at: url, withItemAt: staged)
    }

    static func writeVerifiedCheckpoint(
        snapshot: DocumentSnapshot,
        isUntitled: Bool,
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws -> RecoveryCheckpointSummary {
        guard !snapshot.isReadOnly else {
            throw StorageError.readOnlyDocument(reason: "Cannot create a lossy checkpoint from unsupported fields.")
        }
        var requirements = try PackageFeature.requirements(for: snapshot, limits: limits)
        let blobsDir = baseDirectory.appendingPathComponent("blobs", isDirectory: true)
        let docDir = baseDirectory
            .appendingPathComponent("documents", isDirectory: true)
            .appendingPathComponent(snapshot.documentID.uuidString, isDirectory: true)

        if !fileSystem.itemExists(at: blobsDir) {
            try fileSystem.createDirectory(at: blobsDir, withIntermediateDirectories: true)
        }
        if !fileSystem.itemExists(at: docDir) {
            try fileSystem.createDirectory(at: docDir, withIntermediateDirectories: true)
        }

        // Sequence allocation belongs to serialized I/O. A failed listing must enter
        // the regular protection warning and retry path, never guess a starting value.
        let previous = try checkpoints(in: docDir, fileSystem: fileSystem).first?.seq ?? 0
        guard previous < UInt64.max else {
            throw StorageError.recoveryFailed(detail: "Checkpoint sequence limit reached.")
        }
        let sequence = previous + 1

        // 1. Persist valid images and motions to shared content-addressed blobs/ directory (deduplicated by SHA-256)
        var blobRefs: [RecoveryBlobReference] = []
        var seenBlobNames = Set<String>()

        for imgID in snapshot.images.keys.sorted() {
            let img = snapshot.images[imgID]!
            if img.isMissingOrCorrupt || img.encodedBytes.isEmpty {
                continue
            }
            let sha = PackageCodec.sha256Hex(img.encodedBytes)
            let ext = img.format.fileExtension
            let blobName = "\(sha).\(ext)"
            let relPath = "images/\(blobName)"

            guard seenBlobNames.insert(blobName).inserted else { continue }

            try storeBlob(img.encodedBytes, named: blobName, sha: sha, in: blobsDir, fileSystem: fileSystem)
            blobRefs.append(RecoveryBlobReference(
                relativePath: relPath,
                blobFileName: blobName,
                bytes: UInt64(img.encodedBytes.count),
                sha256: sha
            ))
        }
        // A solved motion can be large and rarely changes between two checkpoints.
        for item in MotionMember.members(of: snapshot) {
            let data = MotionMember.encode(item.motion, for: item.id), sha = PackageCodec.sha256Hex(data)
            let name = sha + MotionMember.suffix
            try storeBlob(data, named: name, sha: sha, in: blobsDir, fileSystem: fileSystem)
            blobRefs.append(RecoveryBlobReference(relativePath: item.path, blobFileName: name, bytes: UInt64(data.count), sha256: sha))
        }
        for item in VolumeMember.members(of: snapshot) {
            let name = item.bake.digest + VolumeMember.suffix
            // Two copies of the same smoke share one file.
            if seenBlobNames.insert(name).inserted {
                try storeBlob(item.bake.encoded, named: name, sha: item.bake.digest, in: blobsDir, fileSystem: fileSystem)
            }
            blobRefs.append(RecoveryBlobReference(relativePath: item.path, blobFileName: name, bytes: UInt64(item.bake.byteCount), sha256: item.bake.digest))
        }
        blobRefs.sort { $0.relativePath < $1.relativePath }

        // 2. Encode structural members into memory
        var localMembers: [String: Data] = [:]
        localMembers["scene.json"] = try PackageCodec.encodeScene(from: snapshot, limits: limits, requirements: &requirements)
        localMembers["render.json"] = try PackageCodec.encodeRenderSettings(
            snapshot.renderSettings,
            unknownOptionalJSON: snapshot.unknownOptionalJSON,
            limits: limits
        )

        for mid in snapshot.meshes.keys.sorted() {
            let path = "meshes/\(mid.uuidString).mpmesh"
            switch snapshot.meshes[mid]!.encodeMPMesh() {
            case .success(let data): localMembers[path] = data
            case .failure(let err):
                throw StorageError.corruptMesh(meshID: mid, member: path, detail: err.localizedDescription)
            }
        }
        for matID in snapshot.materials.keys.sorted() {
            let path = "materials/\(matID.uuidString).json"
            localMembers[path] = try PackageCodec.encodeMaterial(
                snapshot.materials[matID]!,
                images: snapshot.images,
                unknownOptionalJSON: snapshot.unknownOptionalJSON,
                limits: limits
            )
        }
        for clipID in snapshot.clips.keys.sorted() {
            let path = "clips/\(clipID.uuidString).json"
            localMembers[path] = try PackageCodec.encodeClip(
                snapshot.clips[clipID]!,
                unknownOptionalJSON: snapshot.unknownOptionalJSON,
                limits: limits
            )
        }

        for (id, stack) in snapshot.paintStacks { localMembers[PaintMember.path(id)] = try stack.encoded() }
        for (id, skeleton) in snapshot.skeletons {
            localMembers["skeletons/\(id.uuidString).json"] = try PackageCodec.encodeSkeleton(
                skeleton, unknownOptionalJSON: snapshot.unknownOptionalJSON, limits: limits)
        }

        let sortedPaths = localMembers.keys.sorted { $0.utf8.lexicographicallyPrecedes($1.utf8) }
        var inventory: [InventoryEntry] = []
        inventory.reserveCapacity(sortedPaths.count)
        for path in sortedPaths {
            let data = localMembers[path]!
            inventory.append(InventoryEntry(
                path: path,
                bytes: UInt64(data.count),
                sha256: PackageCodec.sha256Hex(data)
            ))
        }

        let now = Date()
        let manifest = PackageManifest(
            minimumReaderVersion: requirements.minimumReader,
            requiredFeatures: requirements.features,
            documentID: snapshot.documentID,
            generation: max(1, snapshot.generation),
            inventory: inventory
        )
        let manifestData = try PackageCodec.encodeManifest(
            manifest,
            unknownOptionalJSON: snapshot.unknownOptionalJSON,
            limits: limits
        )

        let meta = CheckpointMetadata(
            documentID: snapshot.documentID,
            documentName: snapshot.name.isEmpty ? "Untitled" : snapshot.name,
            revision: snapshot.revision,
            generation: snapshot.generation,
            sequence: sequence,
            timestampEpochSeconds: now.timeIntervalSince1970,
            isUntitled: isUntitled,
            blobRefs: blobRefs
        )
        let metaData = try encodeMetadata(meta, limits: limits)

        // 3. Stage complete checkpoint atomically
        let stagingURL = docDir.appendingPathComponent(".macpoly-staging-\(UUID().uuidString.lowercased())", isDirectory: true)
        var committed = false
        defer {
            if !committed && fileSystem.itemExists(at: stagingURL) {
                try? fileSystem.removeItem(at: stagingURL)
            }
        }

        try fileSystem.createDirectory(at: stagingURL, withIntermediateDirectories: false)
        var createdSubdirs = Set<String>()
        for path in sortedPaths {
            if let slashIdx = path.lastIndex(of: "/") {
                let sub = String(path[..<slashIdx])
                if createdSubdirs.insert(sub).inserted {
                    try fileSystem.createDirectory(at: stagingURL.appendingPathComponent(sub, isDirectory: true), withIntermediateDirectories: true)
                }
            }
            try fileSystem.writeData(localMembers[path]!, to: stagingURL.appendingPathComponent(path, isDirectory: false))
        }

        let stagedManifestURL = stagingURL.appendingPathComponent("manifest.json", isDirectory: false)
        try fileSystem.writeData(manifestData, to: stagedManifestURL)
        let stagedMetaURL = stagingURL.appendingPathComponent(metaFilename, isDirectory: false)
        try fileSystem.writeData(metaData, to: stagedMetaURL)

        // 4. Verify staged files + fsync before atomic publish
        for entry in manifest.inventory {
            let fileURL = stagingURL.appendingPathComponent(entry.path, isDirectory: false)
            let readBack = try fileSystem.readData(at: fileURL)
            guard UInt64(readBack.count) == entry.bytes && PackageCodec.sha256Hex(readBack) == entry.sha256 else {
                throw StorageError.inventoryMismatch(member: entry.path, detail: "Staged recovery member failed verification.")
            }
            try fileSystem.fsyncBarrier(at: fileURL)
        }
        try fileSystem.fsyncBarrier(at: stagedMetaURL)
        for sub in createdSubdirs.sorted() {
            try fileSystem.fsyncBarrier(at: stagingURL.appendingPathComponent(sub, isDirectory: true))
        }
        try fileSystem.fsync(at: stagedManifestURL)
        try fileSystem.fsync(at: stagingURL)

        // 5. Atomic publish into checkpoint-<seq>-<ms>
        let seqStr = String(format: "%06llu", sequence)
        let ms = UInt64(max(0, now.timeIntervalSince1970 * 1000.0))
        let finalCheckpointURL = docDir.appendingPathComponent("checkpoint-\(seqStr)-\(ms)", isDirectory: true)
        try fileSystem.replaceItem(at: finalCheckpointURL, withItemAt: stagingURL)
        committed = true
        try? fileSystem.fsync(at: docDir)

        // 6. Enforce retention limit: retain at most 2 verified checkpoints per document
        try pruneOldCheckpoints(
            in: docDir, latest: finalCheckpointURL,
            baseDirectory: baseDirectory,
            fileSystem: fileSystem,
            limits: limits
        )

        return RecoveryCheckpointSummary(
            documentID: snapshot.documentID,
            documentName: meta.documentName,
            revision: snapshot.revision,
            sequence: sequence,
            timestamp: now,
            isUntitled: isUntitled,
            checkpointURL: finalCheckpointURL,
            blobCount: blobRefs.count
        )
    }

    static func pruneOldCheckpoints(
        in docDir: URL, latest: URL,
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws {
        let checkpoints = try Self.checkpoints(in: docDir, fileSystem: fileSystem)
        // Never swallow a verification failure for the write we are about to acknowledge.
        guard checkpoints.first?.url.lastPathComponent == latest.lastPathComponent else {
            throw StorageError.recoveryFailed(detail: "The new checkpoint is missing or superseded.")
        }
        _ = try verifyCheckpoint(at: latest, baseDirectory: baseDirectory, fileSystem: fileSystem, limits: limits)
        var verifiedKept = 1
        var removedAny = false
        for cp in checkpoints.dropFirst() {
            do {
                _ = try verifyCheckpoint(at: cp.url, baseDirectory: baseDirectory, fileSystem: fileSystem, limits: limits)
                if verifiedKept < RecoveryManager.maxRetainedCheckpointsPerDocument {
                    verifiedKept += 1
                    continue
                }
            } catch {
                // Preserve unsupported versions, transient I/O failures and budget errors.
                guard isCorrupt(error) else { continue }
            }
            try? fileSystem.removeItem(at: cp.url)
            removedAny = true
        }

        if removedAny {
            try? garbageCollectUnreferencedBlobs(baseDirectory: baseDirectory, fileSystem: fileSystem, limits: limits)
        }
    }

    private static func isCorrupt(_ error: any Error) -> Bool {
        guard let error = error as? StorageError else { return false }
        switch error {
        case .malformedJSON, .inventoryMismatch, .corruptMesh, .missingRequiredMember,
             .recoveryFailed, .schemaValidationFailed, .invalidUTF8, .duplicateJSONKey,
             .structuralCorruption, .invalidImageHeader, .symlinkRejected:
            return true
        default:
            return false
        }
    }

    static func scanRecoverableDocuments(
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws -> RecoveryScan {
        let docsDir = baseDirectory.appendingPathComponent("documents", isDirectory: true)
        let docEntries: [URL]
        do {
            docEntries = try fileSystem.contentsOfDirectory(at: docsDir)
        } catch StorageError.fileNotFound {
            return RecoveryScan(documents: [], failures: [])
        }
        var results: [RecoverableDocumentInfo] = []
        var failures: [StorageError] = []
        for docURL in docEntries {
            do {
                if let latest = try newestVerifiedCopy(in: docURL, baseDirectory: baseDirectory,
                                                       fileSystem: fileSystem, limits: limits) {
                    results.append(latest)
                }
            } catch {
                failures.append(error as? StorageError ?? .recoveryFailed(detail: error.localizedDescription))
            }
        }
        return RecoveryScan(documents: results.sorted { $0.timestamp > $1.timestamp }, failures: failures)
    }

    private static func newestVerifiedCopy(
        in docURL: URL, baseDirectory: URL, fileSystem: any StorageFileSystem, limits: StorageLimits
    ) throws -> RecoverableDocumentInfo? {
        guard let docID = DocumentID(uuidString: docURL.lastPathComponent) else { return nil }
        let attrs = try fileSystem.attributes(at: docURL)
        guard attrs.isDirectory, !attrs.isSymlink else { return nil }
        let checkpoints = try Self.checkpoints(in: docURL, fileSystem: fileSystem)
        var firstFailure: (any Error)?
        var unavailable: String?
        for cp in checkpoints {
            do {
                let meta = try verifyCheckpoint(at: cp.url, baseDirectory: baseDirectory, fileSystem: fileSystem, limits: limits)
                guard meta.documentID == docID, meta.sequence == cp.seq else {
                    throw StorageError.recoveryFailed(detail: "Checkpoint metadata does not match its directory.")
                }
                return RecoverableDocumentInfo(
                    documentID: docID,
                    documentName: meta.documentName,
                    revision: meta.revision,
                    timestamp: Date(timeIntervalSince1970: meta.timestampEpochSeconds),
                    isUntitled: meta.isUntitled,
                    checkpointURL: cp.url,
                    checkpointSequence: meta.sequence,
                    fellBackFromCorruptCheckpoint: firstFailure != nil && unavailable == nil,
                    newerCheckpointUnavailable: unavailable
                )
            } catch {
                if firstFailure == nil { firstFailure = error }
                if !isCorrupt(error), unavailable == nil { unavailable = error.localizedDescription }
            }
        }
        if let firstFailure { throw firstFailure }
        return nil
    }

    static func verifyCheckpoint(
        at checkpointURL: URL,
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws -> CheckpointMetadata {
        let attrs = try fileSystem.attributes(at: checkpointURL)
        guard attrs.isDirectory && !attrs.isSymlink else {
            throw StorageError.recoveryFailed(detail: "Invalid checkpoint directory.")
        }

        // A false itemExists can also mean a failed lstat. Use throwing
        // lookups so pruning never treats a transient I/O error as corruption.
        let metaURL = checkpointURL.appendingPathComponent(metaFilename, isDirectory: false)
        guard !(try fileSystem.isSymlink(at: metaURL)) else {
            throw StorageError.recoveryFailed(detail: "Missing checkpoint metadata.")
        }
        let metaData = try fileSystem.readData(at: metaURL)
        let meta = try decodeMetadata(from: metaData, limits: limits)

        let manifestURL = checkpointURL.appendingPathComponent("manifest.json", isDirectory: false)
        guard !(try fileSystem.isSymlink(at: manifestURL)) else {
            throw StorageError.recoveryFailed(detail: "Missing checkpoint manifest.")
        }
        let manifestData = try fileSystem.readData(at: manifestURL)
        let manifestDict = try CanonicalJSONParser.parseObject(data: manifestData, memberName: "manifest.json", limits: limits)
        var ignoredUnknowns: [String: Data] = [:]
        let (manifest, _) = try PackageCodec.decodeManifest(from: manifestDict, unknownOptionalJSON: &ignoredUnknowns, limits: limits)

        // Verify every local inventory member (size + SHA-256 + structural parse)
        for entry in manifest.inventory {
            let fileURL = checkpointURL.appendingPathComponent(entry.path, isDirectory: false)
            guard !(try fileSystem.isSymlink(at: fileURL)) else {
                throw StorageError.missingRequiredMember(member: entry.path)
            }
            let data = try fileSystem.readData(at: fileURL)
            guard UInt64(data.count) == entry.bytes && PackageCodec.sha256Hex(data) == entry.sha256 else {
                throw StorageError.inventoryMismatch(member: entry.path, detail: "Checkpoint member digest mismatch.")
            }
            if entry.path.hasSuffix(".json") {
                _ = try CanonicalJSONParser.parseObject(data: data, memberName: entry.path, limits: limits)
            } else if entry.path.hasPrefix("meshes/") && entry.path.hasSuffix(".mpmesh") {
                switch MeshHandle.decodeMPMesh(data: data, allowReadOnlyFallback: false) {
                case .success: break
                case .failure(let err):
                    throw StorageError.recoveryFailed(detail: "Corrupt mesh in checkpoint: \(err.localizedDescription)")
                }
            } else if PaintMember.materialID(entry.path) != nil {
                _ = try PaintMember.decode(data, path: entry.path)
            }
        }

        // Verify all referenced shared blobs
        let blobsDir = baseDirectory.appendingPathComponent("blobs", isDirectory: true)
        for blob in meta.blobRefs {
            try PackagePathValidator.validateRelativeMemberPath(blob.blobFileName)
            // Damaged smoke is no reason to go back to an older scene. Opening the checkpoint checks it.
            if VolumeMember.isMember(blob.relativePath) { continue }
            let blobURL = blobsDir.appendingPathComponent(blob.blobFileName, isDirectory: false)
            guard !(try fileSystem.isSymlink(at: blobURL)) else {
                throw StorageError.recoveryFailed(detail: "Missing shared file '\(blob.blobFileName)'.")
            }
            let blobData = try fileSystem.readData(at: blobURL)
            guard UInt64(blobData.count) == blob.bytes && PackageCodec.sha256Hex(blobData) == blob.sha256 else {
                throw StorageError.recoveryFailed(detail: "Corrupt shared file '\(blob.blobFileName)'.")
            }
        }

        return meta
    }

    static func openRecoveredCopy(
        from info: RecoverableDocumentInfo,
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws -> PackageLoadResult {
        let meta = try verifyCheckpoint(
            at: info.checkpointURL,
            baseDirectory: baseDirectory,
            fileSystem: fileSystem,
            limits: limits
        )

        // Assemble a temporary verified in-memory / staged view? Better: read directly using PackageReader on a
        // lightweight merged package, OR decode directly from checkpoint + blobs without writing to disk!
        let manifestURL = info.checkpointURL.appendingPathComponent("manifest.json", isDirectory: false)
        let manifestIdentity = try fileSystem.fileIdentity(at: manifestURL)
        let manifestData = try fileSystem.readData(at: manifestURL)
        let manifestDict = try CanonicalJSONParser.parseObject(data: manifestData, memberName: "manifest.json", limits: limits)

        var unknownOptionalJSON: [String: Data] = [:]
        var lossless = true
        let (manifest, mLossless) = try PackageCodec.decodeManifest(from: manifestDict, unknownOptionalJSON: &unknownOptionalJSON, limits: limits)
        lossless = lossless && mLossless

        var jsonMembers: [String: [String: CanonicalJSONValue]] = [:]
        var meshes: [MeshID: MeshHandle] = [:]
        var paintStacks: [MaterialID: PaintStack] = [:]

        for entry in manifest.inventory {
            let fileURL = info.checkpointURL.appendingPathComponent(entry.path, isDirectory: false)
            let data = try fileSystem.readData(at: fileURL)
            if entry.path.hasSuffix(".json") {
                jsonMembers[entry.path] = try CanonicalJSONParser.parseObject(data: data, memberName: entry.path, limits: limits)
            } else if entry.path.hasPrefix("meshes/") && entry.path.hasSuffix(".mpmesh") {
                let stem = String(entry.path.dropFirst("meshes/".count).dropLast(".mpmesh".count))
                guard let meshID = MeshID(uuidString: stem) else {
                    throw StorageError.invalidPath(path: entry.path, reason: "Invalid mesh filename in checkpoint.")
                }
                switch MeshHandle.decodeMPMesh(data: data, allowReadOnlyFallback: false) {
                case .success(let res): meshes[meshID] = res.mesh
                case .failure(let err):
                    throw StorageError.corruptMesh(meshID: meshID, member: entry.path, detail: err.localizedDescription)
                }
            } else if let id = PaintMember.materialID(entry.path) {
                paintStacks[id] = try PaintMember.decode(data, path: entry.path)
            }
        }

        guard let sceneDict = jsonMembers["scene.json"] else {
            throw StorageError.missingRequiredMember(member: "scene.json")
        }
        let decodedScene = try PackageCodec.decodeScene(from: sceneDict, unknownOptionalJSON: &unknownOptionalJSON, limits: limits,
            rigidWeightsDeclared: manifest.requiredFeatures.contains(PackageFeature.rigidWeights.rawValue),
            indexedShapesDeclared: manifest.requiredFeatures.contains(PackageFeature.indexedShapes.rawValue),
            standaloneIndexedShapesDeclared: manifest.requiredFeatures.contains(PackageFeature.standaloneIndexedShapes.rawValue),
            compactShapeIDsDeclared: manifest.requiredFeatures.contains(PackageFeature.compactShapeIDs.rawValue))
        lossless = lossless && decodedScene.losslessUnknowns

        guard let renderDict = jsonMembers["render.json"] else {
            throw StorageError.missingRequiredMember(member: "render.json")
        }
        var (renderSettings, rLossless) = try PackageCodec.decodeRenderSettings(from: renderDict, unknownOptionalJSON: &unknownOptionalJSON, limits: limits)
        lossless = lossless && rLossless
        if renderSettings.activeCameraID == nil { renderSettings.activeCameraID = decodedScene.activeCameraID }
        if renderSettings.activeClipID == nil { renderSettings.activeClipID = decodedScene.activeClipID }

        var descriptorsByID: [ImageID: ImageResourceDescriptor] = [:]
        var descriptorsByDigestKey: [String: ImageResourceDescriptor] = [:]
        for desc in decodedScene.imageDescriptors {
            descriptorsByID[desc.id] = desc
            descriptorsByDigestKey["\(desc.sha256).\(desc.format.fileExtension)"] = desc
        }

        var discoveredImages: [ImageID: ImageResourceDescriptor] = [:]
        var materials: [MaterialID: MaterialResource] = [:]
        for path in jsonMembers.keys.sorted() where path.hasPrefix("materials/") && path.hasSuffix(".json") {
            let stem = String(path.dropFirst("materials/".count).dropLast(".json".count))
            guard let matID = MaterialID(uuidString: stem) else { continue }
            let (mat, matLossless) = try PackageCodec.decodeMaterial(
                from: jsonMembers[path]!,
                expectedID: matID,
                imageDescriptorsByID: descriptorsByID,
                imageDescriptorsByDigestKey: descriptorsByDigestKey,
                discoveredImages: &discoveredImages,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            lossless = lossless && matLossless
            materials[matID] = mat
        }

        var clips: [ClipID: AnimationClip] = [:]
        for path in jsonMembers.keys.sorted() where path.hasPrefix("clips/") && path.hasSuffix(".json") {
            let stem = String(path.dropFirst("clips/".count).dropLast(".json".count))
            guard let clipID = ClipID(uuidString: stem) else { continue }
            let (clip, clipLossless) = try PackageCodec.decodeClip(
                from: jsonMembers[path]!,
                expectedID: clipID,
                unknownOptionalJSON: &unknownOptionalJSON,
                limits: limits
            )
            lossless = lossless && clipLossless
            clips[clipID] = clip
        }

        var skeletons: [SkeletonID: SkeletonResource] = [:]
        for path in jsonMembers.keys.sorted() where path.hasPrefix("skeletons/") && path.hasSuffix(".json") {
            let stem = String(path.dropFirst("skeletons/".count).dropLast(".json".count))
            guard let id = SkeletonID(uuidString: stem) else { throw StorageError.invalidPath(path: path, reason: "Invalid skeleton ID.") }
            let (skeleton, preserved) = try PackageCodec.decodeSkeleton(
                from: jsonMembers[path]!, expectedID: id, unknownOptionalJSON: &unknownOptionalJSON, limits: limits)
            skeletons[id] = skeleton
            lossless = lossless && preserved
        }

        // Load deduplicated image blobs from Recovery/blobs/
        var allDescriptors = descriptorsByID
        for (id, desc) in discoveredImages where allDescriptors[id] == nil {
            allDescriptors[id] = desc
        }

        let blobsDir = baseDirectory.appendingPathComponent("blobs", isDirectory: true)
        var motions: [String: MotionMember.Loaded] = [:]
        for ref in meta.blobRefs where MotionMember.isMember(ref.relativePath) {
            let id = try MotionMember.objectID(of: ref.relativePath)
            motions[ref.relativePath] = MotionMember.load(try fileSystem.readData(at: blobsDir.appendingPathComponent(ref.blobFileName, isDirectory: false)), for: id)
        }
        var volumes: [ObjectID: VolumeMember.Loaded] = [:]
        for ref in meta.blobRefs where VolumeMember.isMember(ref.relativePath) {
            volumes[try VolumeMember.objectID(of: ref.relativePath)] = VolumeMember.recover(
                from: blobsDir.appendingPathComponent(ref.blobFileName, isDirectory: false), bytes: ref.bytes, sha256: ref.sha256, fileSystem: fileSystem)
        }
        let (bakes, volumeProblems) = decodedScene.bakes(from: volumes)
        var images: [ImageID: ImageResource] = [:]
        var repairIssues: [DiagnosticItem] = []

        for imgID in allDescriptors.keys.sorted() {
            let desc = allDescriptors[imgID]!
            let blobName = "\(desc.sha256).\(desc.format.fileExtension)"
            let blobURL = blobsDir.appendingPathComponent(blobName, isDirectory: false)
            if fileSystem.itemExists(at: blobURL),
               let bytes = try? fileSystem.readData(at: blobURL),
               PackageCodec.sha256Hex(bytes) == desc.sha256,
               let header = try? ImageHeaderInspector.inspect(data: bytes, expectedFormat: desc.format, memberName: desc.relativePath, limits: limits) {
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: header.format,
                    width: header.width,
                    height: header.height,
                    encodedBytes: bytes,
                    isMissingOrCorrupt: false,
                    originalRelativePath: desc.relativePath
                )
            } else {
                images[imgID] = ImageResource(
                    id: imgID,
                    name: desc.displayName,
                    sha256: desc.sha256,
                    format: desc.format,
                    width: 0,
                    height: 0,
                    encodedBytes: Data(),
                    isMissingOrCorrupt: true,
                    originalRelativePath: desc.relativePath
                )
                repairIssues.append(DiagnosticItem(
                    code: "STORAGE_IMAGE_MISSING",
                    severity: .error,
                    message: "Recovered image blob '\(blobName)' is missing or corrupt.",
                    targetEntity: imgID.uuidString,
                    suggestedAction: "Relink or replace image '\(desc.displayName)' before saving."
                ))
            }
        }

        // CRITICAL (DOC-04): Recovered content always opens as an unsaved copy with a FRESH DocumentID
        // and generation = 0 so it never silently replaces a newer original!
        let freshDocumentID = DocumentID()
        let snapshot = try decodedScene.snapshot(
            documentID: freshDocumentID, generation: 0, revision: meta.revision,
            meshes: meshes, motions: decodedScene.motions(from: motions), bakes: bakes, materials: materials, paintStacks: paintStacks, images: images, clips: clips, skeletons: skeletons,
            renderSettings: renderSettings, unknownOptionalJSON: unknownOptionalJSON,
            readOnly: !lossless, repairIssues: repairIssues)
        try PackageFeature.validate(manifest: manifest, snapshot: snapshot, limits: limits)
        var diagnostics = repairIssues + volumeProblems
        if let reason = info.newerCheckpointUnavailable {
            diagnostics.append(DiagnosticItem(
                code: "RECOVERY_NEWER_CHECKPOINT_UNAVAILABLE",
                severity: .warning,
                message: "Recovered revision \(meta.revision). A newer checkpoint could not be read. \(reason)",
                suggestedAction: "Retry recovery when the newer checkpoint is accessible."
            ))
        } else if info.fellBackFromCorruptCheckpoint {
            diagnostics.append(DiagnosticItem(
                code: "RECOVERY_FALLBACK_OLDER_CHECKPOINT",
                severity: .warning,
                message: "The newest recovery checkpoint was corrupt; recovered from the previous verified checkpoint (revision \(meta.revision)).",
                suggestedAction: "Inspect the recovered copy and save it to a new location."
            ))
        }

        var copyManifest = manifest
        copyManifest.documentID = freshDocumentID

        return PackageLoadResult(
            snapshot: snapshot,
            manifest: copyManifest,
            fileIdentity: manifestIdentity,
            wasMigrated: false,
            migratedFromVersion: nil,
            requiresRepair: !repairIssues.isEmpty,
            diagnostics: diagnostics
        )
    }

    static func garbageCollectUnreferencedBlobs(
        baseDirectory: URL,
        fileSystem: any StorageFileSystem,
        limits: StorageLimits
    ) throws {
        let blobsDir = baseDirectory.appendingPathComponent("blobs", isDirectory: true)
        guard fileSystem.itemExists(at: blobsDir) else { return }

        var referencedBlobs = Set<String>()
        let docsDir = baseDirectory.appendingPathComponent("documents", isDirectory: true)
        // Only sweep after a complete scan. Missing or inaccessible directories
        // are not evidence that the live set is empty.
        guard fileSystem.itemExists(at: docsDir) else { return }
        for docURL in try fileSystem.contentsOfDirectory(at: docsDir) {
            let attrs = try fileSystem.attributes(at: docURL)
            guard attrs.isDirectory && !attrs.isSymlink else { continue }
            for cpURL in try fileSystem.contentsOfDirectory(at: docURL) {
                guard parseCheckpointSequence(fromDirectoryName: cpURL.lastPathComponent) != nil else { continue }
                let cp = try fileSystem.attributes(at: cpURL)
                guard cp.isDirectory && !cp.isSymlink else {
                    throw StorageError.recoveryFailed(detail: "Invalid checkpoint directory.")
                }
                let metaURL = cpURL.appendingPathComponent(metaFilename, isDirectory: false)
                guard !(try fileSystem.isSymlink(at: metaURL)) else {
                    throw StorageError.symlinkRejected(path: metaURL.path)
                }
                let meta = try decodeMetadata(from: fileSystem.readData(at: metaURL), limits: limits)
                for ref in meta.blobRefs { referencedBlobs.insert(ref.blobFileName) }
            }
        }

        let existingBlobs = try fileSystem.contentsOfDirectory(at: blobsDir)
        for blobURL in existingBlobs {
            let name = blobURL.lastPathComponent
            if name.hasPrefix(".macpoly-staging-") { continue }
            if !referencedBlobs.contains(name) {
                try? fileSystem.removeItem(at: blobURL)
            }
        }
    }

    // MARK: - Metadata JSON Codec

    private static func encodeMetadata(_ meta: CheckpointMetadata, limits: StorageLimits) throws -> Data {
        let obj: [String: CanonicalJSONValue] = [
            "documentUUID": .string(meta.documentID.uuidString),
            "documentName": .string(meta.documentName),
            "revision": .decimalString(meta.revision),
            "generation": .decimalString(meta.generation),
            "sequence": .decimalString(meta.sequence),
            "timestampEpochSeconds": .double(meta.timestampEpochSeconds),
            "isUntitled": .bool(meta.isUntitled),
            "blobRefs": .array(meta.blobRefs.map { ref in
                .object([
                    "relativePath": .string(ref.relativePath),
                    "blobFileName": .string(ref.blobFileName),
                    "bytes": .uint64(ref.bytes),
                    "sha256": .string(ref.sha256)
                ])
            })
        ]
        return try CanonicalJSONEncoder.encode(.object(obj), memberName: metaFilename, limits: limits)
    }

    private static func decodeMetadata(from data: Data, limits: StorageLimits) throws -> CheckpointMetadata {
        let dict = try CanonicalJSONParser.parseObject(data: data, memberName: metaFilename, limits: limits)
        guard let docStr = dict["documentUUID"]?.stringValue,
              let docID = DocumentID(uuidString: docStr),
              let docName = dict["documentName"]?.stringValue,
              let revStr = dict["revision"]?.stringValue,
              let rev = CanonicalJSONValue.parseUInt64DecimalString(revStr),
              let genStr = dict["generation"]?.stringValue,
              let gen = CanonicalJSONValue.parseUInt64DecimalString(genStr),
              let seqStr = dict["sequence"]?.stringValue,
              let seq = CanonicalJSONValue.parseUInt64DecimalString(seqStr),
              let ts = dict["timestampEpochSeconds"]?.doubleValue,
              let isUntitled = dict["isUntitled"]?.boolValue,
              let blobsArr = dict["blobRefs"]?.arrayValue else {
            throw StorageError.recoveryFailed(detail: "Malformed checkpoint metadata.")
        }

        var refs: [RecoveryBlobReference] = []
        for item in blobsArr {
            guard let bObj = item.objectValue,
                  let rel = bObj["relativePath"]?.stringValue,
                  let name = bObj["blobFileName"]?.stringValue,
                  let bytes = bObj["bytes"]?.uint64Value,
                  let sha = bObj["sha256"]?.stringValue,
                  PackageCodec.isValidSHA256Hex(sha) else {
                throw StorageError.recoveryFailed(detail: "Malformed blob reference in checkpoint metadata.")
            }
            refs.append(RecoveryBlobReference(relativePath: rel, blobFileName: name, bytes: bytes, sha256: sha))
        }

        return CheckpointMetadata(
            documentID: docID,
            documentName: docName,
            revision: rev,
            generation: gen,
            sequence: seq,
            timestampEpochSeconds: ts,
            isUntitled: isUntitled,
            blobRefs: refs
        )
    }
}

/// Two windows can edit independent packages with the same persistent document ID
/// (Save As, Finder duplication). Only the checkpoint copy uses this session key.
/// The on-disk document and its library and object identities remain unchanged.
public struct RecoverySession: Sendable {
    public let id = DocumentID()
    private var lastRequestedRevision: UInt64?
    private var hasRequestedCheckpoint = false

    public init() {}

    /// Coalesce timer and lifecycle requests only within a single edit history.
    public mutating func requestCheckpoint(_ scene: DocumentSnapshot) -> DocumentSnapshot? {
        guard lastRequestedRevision != scene.revision else { return nil }
        lastRequestedRevision = scene.revision
        hasRequestedCheckpoint = true
        return checkpoint(scene)
    }

    /// A clean save can cancel a pending checkpoint or retry. Undo must be able
    /// to request that same revision again. A stale save leaves protection intact.
    public mutating func recordSave(writtenRevision: UInt64, currentRevision: UInt64) -> Bool {
        guard writtenRevision == currentRevision else { return false }
        lastRequestedRevision = nil
        return true
    }

    /// A replacement history can reuse revision numbers. Return a previous key
    /// only if it could have pending or persisted recovery data.
    public mutating func beginNewHistory() -> DocumentID? {
        let previous = hasRequestedCheckpoint ? id : nil
        self = RecoverySession()
        return previous
    }

    public func checkpoint(_ scene: DocumentSnapshot) -> DocumentSnapshot {
        var copy = scene
        copy.documentID = id
        copy.relocatePackage(to: nil)
        return copy
    }
}
