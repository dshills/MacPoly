import Foundation

// MARK: - Transaction History & Budget (EDIT-01)

public enum OversizedEditPolicy: Sendable, Hashable {
    /// Default safe policy: warn and require explicit Cancel or Save Copy and Continue.
    case warn
    /// User explicitly chose "Save Copy and Continue": apply edit and clear undo stack cleanly.
    case allowWithoutUndo
}

public struct OversizedEditWarning: Sendable, Equatable {
    public let label: String
    public let estimatedBytes: Int
    public let budgetBytes: Int
    public let message: String

    public init(label: String, estimatedBytes: Int, budgetBytes: Int) {
        self.label = label
        self.estimatedBytes = estimatedBytes
        self.budgetBytes = budgetBytes
        let size = Self.size(estimatedBytes), limit = Self.size(budgetBytes)
        self.message = "“\(label)” is too large to undo. Undoing it would need \(size), and MacPoly keeps up to \(limit) for that. Nothing was changed. Cancel or Save Copy and Continue."
    }

    /// Such as "626 MB". Below one megabyte it counts in KB.
    public static func size(_ bytes: Int) -> String {
        bytes >= 1 << 20 ? "\((bytes + (1 << 19)) >> 20) MB" : "\(max(1, (bytes + 512) >> 10)) KB"
    }
}

public struct HistoryEntry: Sendable {
    public fileprivate(set) var label: String
    public let changes: DocumentChangeSet
    fileprivate let delta: HistoryDelta
    public let beforeSelection: SelectionState
    public let afterSelection: SelectionState
    public let estimatedBytes: Int
    /// The agent that made this step, or nil for the person.
    public fileprivate(set) var author: String?
}

/// Common transforms and linked mesh edits retain just the changed values.
/// Structural edits fall back to the immutable full snapshot pair.
fileprivate enum HistoryDelta: Sendable {
    case sparse(oldObjects: [ObjectID: SceneObject], newObjects: [ObjectID: SceneObject],
                oldMeshes: [MeshID: MeshHandle], newMeshes: [MeshID: MeshHandle],
                oldSculpts: [MeshID: MultiresSculpt.Record], newSculpts: [MeshID: MultiresSculpt.Record])
    case complete(DocumentSnapshot, DocumentSnapshot)
    case repositioned(MeshID, PositionState, PositionState)

    struct PositionState: Sendable {
        var remainder: DocumentSnapshot
        let points: [SIMD3<Double>]
        let digest: Data

        init(_ scene: DocumentSnapshot, _ key: MeshID, _ mesh: MeshHandle) {
            remainder = scene
            remainder.meshes.removeValue(forKey: key)
            points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) }
            digest = mesh.contentHashData
        }

        func restoring(from mesh: MeshHandle) -> MeshHandle? {
            guard let rebuilt = mesh.deformed(to: points), rebuilt.contentHashData == digest else { return nil }
            return rebuilt
        }
    }

    // A dense fitted surface can exhaust the budget just by retaining the same
    // connectivity twice. Only compact an otherwise oversized edit, and prove
    // that both reconstructions retain all attributes before accepting it.
    static func compact(before: DocumentSnapshot, after: DocumentSnapshot,
                        changes: DocumentChangeSet, budget: Int) -> (HistoryDelta, Int)? {
        guard let id = changes.meshes.keys.filter({ changes.meshes[$0]?.domains == [.positions] })
                .max(by: { (before.meshes[$0]?.vertexCount ?? 0) < (before.meshes[$1]?.vertexCount ?? 0) }),
              let a = before.meshes[id], let b = after.meshes[id], a.meshID == b.meshID,
              before.sculpts[id] == nil, after.sculpts[id] == nil,
              !a.isReadOnlyPreview, !b.isReadOnlyPreview else { return nil }
        let cost = (a.vertexCount + b.vertexCount) * MemoryLayout<SIMD3<Double>>.stride + 256
        guard cost <= budget else { return nil }
        let old = PositionState(before, id, a), new = PositionState(after, id, b)
        let bytes = cost + DocumentReducer.estimateDeltaBytes(from: old.remainder, to: new.remainder)
        guard bytes <= budget, old.restoring(from: b) != nil, new.restoring(from: a) != nil else { return nil }
        return (.repositioned(id, old, new), bytes)
    }

    case paint([TilePaintPatch])
    case layers(PaintLayersDelta)

    init(before: DocumentSnapshot, after: DocumentSnapshot, changes: DocumentChangeSet) {
        let simple: Set<ChangeDomain> = [.transforms, .positions, .topology, .attributes, .bindings]
        guard before.textBlocks == after.textBlocks,
              before.referencePictures == after.referencePictures, before.assets == after.assets, before.palettes == after.palettes, before.nodeGroups == after.nodeGroups, before.keySets == after.keySets, before.drawing == after.drawing, before.grooms == after.grooms,
              before.paintStacks == after.paintStacks, before.physics == after.physics, before.meshMotions == after.meshMotions, before.shatterGroups == after.shatterGroups, before.meshCaches == after.meshCaches, before.volumeBakes == after.volumeBakes, changes.domains.isSubset(of: simple),
              changes.properties.allSatisfy({ $0.kind == .mesh || $0.kind == .object }),
              changes.objects.allSatisfy({ before.objects[$0] != nil && after.objects[$0] != nil }),
              changes.meshes.keys.allSatisfy({ before.meshes[$0] != nil && after.meshes[$0] != nil }),
              before.repairIssues == after.repairIssues, before.isReadOnly == after.isReadOnly else {
            self = .complete(before, after)
            return
        }
        let ids = changes.objects.filter { before.objects[$0] != after.objects[$0] }
        var oldObjects: [ObjectID: SceneObject] = [:]
        var newObjects: [ObjectID: SceneObject] = [:]
        oldObjects.reserveCapacity(ids.count)
        newObjects.reserveCapacity(ids.count)
        for id in ids {
            if let v = before.objects[id] { oldObjects[id] = v }
            if let v = after.objects[id] { newObjects[id] = v }
        }
        var oldMeshes: [MeshID: MeshHandle] = [:]
        var newMeshes: [MeshID: MeshHandle] = [:]
        var oldSculpts: [MeshID: MultiresSculpt.Record] = [:]
        var newSculpts: [MeshID: MultiresSculpt.Record] = [:]
        oldMeshes.reserveCapacity(changes.meshes.count)
        newMeshes.reserveCapacity(changes.meshes.count)
        for id in changes.meshes.keys {
            if let v = before.meshes[id] { oldMeshes[id] = v }
            if let v = after.meshes[id] { newMeshes[id] = v }
            if let v = before.sculpts[id] { oldSculpts[id] = v.record }
            if let v = after.sculpts[id] { newSculpts[id] = v.record }
        }
        self = .sparse(oldObjects: oldObjects, newObjects: newObjects,
                       oldMeshes: oldMeshes, newMeshes: newMeshes,
                       oldSculpts: oldSculpts, newSculpts: newSculpts)
    }

    func applying(to current: DocumentSnapshot, forward: Bool, revision: UInt64) throws -> DocumentSnapshot {
        var result = current
        switch self {
        case .paint(let patches):
            for patch in patches {
                result.images[patch.id] = try patch.applying(to: result.images[patch.id], forward: forward)
            }
        case .layers(let delta): result = try delta.applying(to: result, forward: forward)
        case .complete(let old, let new): result = forward ? new : old
        case .repositioned(let id, let old, let new):
            let state = forward ? new : old
            guard let currentMesh = current.meshes[id], let restored = state.restoring(from: currentMesh) else {
                throw PolyCoreError.invalidOperation("Could not restore the original surface for this edit.")
            }
            result = state.remainder
            result.meshes[id] = restored
        case .sparse(let oldObjects, let newObjects, let oldMeshes, let newMeshes, let oldSculpts, let newSculpts):
            for (id, value) in (forward ? newObjects : oldObjects) { result.objects[id] = value }
            let records = forward ? newSculpts : oldSculpts
            for (id, value) in (forward ? newMeshes : oldMeshes) {
                result.meshes[id] = value
                result.sculpts[id] = try records[id].map { try MultiresSculpt(cage: value, record: $0) }
            }
        }
        result.revision = revision
        result.generation = current.generation
        if let url = current.packageURL, url != result.packageURL { result.relocatePackage(to: url) }
        return result
    }
}

public struct HistoryRequest: Sendable, Hashable {
    public let documentID: DocumentID
    public let revision: UInt64
    fileprivate let owner: UUID
    fileprivate let serial: UInt64
}

public struct PreviewSession: Sendable {
    public let label: String
    public let baseRevision: UInt64
    public let baseSnapshot: DocumentSnapshot
    public let baseSelection: SelectionState
    public var latestOutcome: TransactionOutcome?
}

public enum HistoryCommitResult: Sendable {
    case committed(revision: UInt64, evictedCount: Int, outcome: TransactionOutcome)
    case requiresConfirmation(OversizedEditWarning)
    case failed(PolyCoreError)

    public var isCommitted: Bool {
        if case .committed = self { return true }
        return false
    }
}

/// Manages undo/redo stacks, 512 MiB default history byte budget, dirty state tracking,
/// and live preview sessions for one document authority (`EDIT-01`, `ARCH-02`).
public final class TransactionHistory: @unchecked Sendable {
    public static let defaultBudgetBytes: Int = 512 * 1024 * 1024

    public let budgetBytes: Int
    public private(set) var currentSnapshot: DocumentSnapshot
    public private(set) var currentSelection: SelectionState
    public private(set) var savedRevision: UInt64
    public private(set) var previewSession: PreviewSession?
    public private(set) var reports: SessionReportLog?

    /// Installed only by interactive document owners. No recording in batch jobs.
    public func enableReports(capacity: Int = 500) -> SessionReportLog {
        if let reports { return reports }
        let log = SessionReportLog(capacity:capacity)
        reports = log
        return log
    }

    private let owner = UUID()
    private var requestSerial: UInt64 = 0
    public private(set) var lastChanges: DocumentChangeSet?
    public private(set) var domainGenerations: [ChangeDomain: UInt64] = [:]

    /// Guard asynchronous publication even when Undo returns to the same revision
    /// or a second window reopens the same document UUID.
    public var request: HistoryRequest {
        HistoryRequest(documentID: currentSnapshot.documentID, revision: currentSnapshot.revision,
                       owner: owner, serial: requestSerial)
    }

    public func accepts(_ token: HistoryRequest) -> Bool { token == request }

    private func publish(_ changes: DocumentChangeSet) {
        requestSerial &+= 1
        lastChanges = changes
        for domain in changes.domains { domainGenerations[domain, default: 0] &+= 1 }
    }

    private var undoStack: [HistoryEntry] = []
    private var redoStack: [HistoryEntry] = []
    private var nextRevisionCounter: UInt64

    public init(
        initialSnapshot: DocumentSnapshot,
        initialSelection: SelectionState? = nil,
        budgetBytes: Int = TransactionHistory.defaultBudgetBytes
    ) {
        self.budgetBytes = max(budgetBytes, 1)
        self.currentSnapshot = initialSnapshot
        self.currentSelection = initialSelection ?? initialSnapshot.defaultInitialSelection
        self.savedRevision = initialSnapshot.revision
        self.nextRevisionCounter = initialSnapshot.revision + 1
    }

    // MARK: - State Accessors

    /// Always returns the last committed snapshot (never an uncommitted preview) for Save / Render (`UI-01`, `DOC-03`).
    public var committedSnapshot: DocumentSnapshot { currentSnapshot }

    /// Returns active preview snapshot if a valid preview is live, otherwise committed snapshot.
    public var effectiveSnapshot: DocumentSnapshot {
        previewSession?.latestOutcome?.snapshot ?? currentSnapshot
    }

    public var effectiveSelection: SelectionState {
        previewSession?.latestOutcome?.selection ?? currentSelection
    }

    public var hasActivePreview: Bool { previewSession != nil }

    public var isDirty: Bool {
        currentSnapshot.revision != savedRevision
    }

    public var canUndo: Bool { !undoStack.isEmpty }
    public var canRedo: Bool { !redoStack.isEmpty }
    public var undoCount: Int { undoStack.count }
    public var redoCount: Int { redoStack.count }
    public var undoLabel: String? { undoStack.last?.label }
    public var redoLabel: String? { redoStack.last?.label }
    public var undoAuthor: String? { undoStack.last?.author }

    public enum Step: Sendable { case made, undone, gone }

    /// What became of the edit that led to `revision`. It is gone after another edit took its place, or when the history is full.
    public func step(to revision: UInt64) -> Step {
        if undoStack.contains(where: { $0.changes.toRevision == revision }) { return .made }
        return redoStack.contains { $0.changes.toRevision == revision } ? .undone : .gone
    }
    public var redoAuthor: String? { redoStack.last?.author }

    public var totalHistoryBytes: Int {
        undoStack.reduce(0) { $0 + $1.estimatedBytes }
    }

    // MARK: - Non-Dirty Navigation / Selection / Save Tracking

    /// Updates selection state without modifying revision or dirty state (`EDIT-01`).
    public func updateSelection(_ selection: SelectionState) {
        requestSerial &+= 1
        currentSelection = selection
        currentSelection.dropHiddenComponents(in: currentSnapshot)
    }

    private var nextSave = UInt64(0)
    private var lastCompletedSave = UInt64(0)

    /// Save As and Undo can reuse or lower a revision number. Order writes by
    /// when they began, and let a later *successful* save supersede earlier ones.
    public func beginSave() -> UInt64 {
        nextSave += 1
        return nextSave
    }

    /// Marks the given saved revision as persisted (`DOC-03`: only marks written revision saved).
    @discardableResult
    public func markSaved(revision: UInt64, newGeneration: UInt64? = nil, packageURL: URL? = nil,
                          request: UInt64? = nil) -> Bool {
        let order = request ?? beginSave()
        guard order > lastCompletedSave, order <= nextSave else { return false }
        lastCompletedSave = order
        savedRevision = revision
        if let gen = newGeneration { currentSnapshot.generation = gen }
        if let packageURL { currentSnapshot.relocatePackage(to: packageURL) }
        // The preview is excluded from a save, but later Apply or Cancel must
        // retain the new file location and generation.
        guard let session = previewSession else { return true }
        let outcome = session.latestOutcome.map { old in
            var next = old.snapshot
            next.generation = currentSnapshot.generation
            if let packageURL { next.relocatePackage(to: packageURL) }
            let inverse = InversePatch(label: old.inversePatch.label, previousSnapshot: currentSnapshot,
                                       previousSelection: old.inversePatch.previousSelection,
                                       affectedObjectIDs: old.inversePatch.affectedObjectIDs)
            return TransactionOutcome(snapshot: next, selection: old.selection, inversePatch: inverse, label: old.label,
                                      estimatedDeltaBytes: old.estimatedDeltaBytes, diagnostics: old.diagnostics,
                                      createdObjectIDs: old.createdObjectIDs)
        }
        previewSession = PreviewSession(label: session.label, baseRevision: session.baseRevision,
                                        baseSnapshot: currentSnapshot, baseSelection: session.baseSelection,
                                        latestOutcome: outcome)
        return true
    }

    // MARK: - Direct Committed Edits

    @discardableResult
    public func commit(
        command: DocumentCommand,
        policy: OversizedEditPolicy = .warn
    ) -> HistoryCommitResult {
        let baseRevision = currentSnapshot.revision
        func recorded(_ result: HistoryCommitResult) -> HistoryCommitResult {
            reports?.completed(result,revision:baseRevision,command:command)
            return result
        }
        if previewSession != nil {
            return recorded(.failed(.invalidPreviewState("Apply or cancel the active preview before running a conflicting edit.")))
        }

        let allocatedRevision = nextRevisionCounter
        switch DocumentReducer.apply(
            command: command,
            to: currentSnapshot,
            selection: currentSelection,
            nextRevision: allocatedRevision
        ) {
        case .failure(let error):
            return recorded(.failed(error))
        case .success(let outcome):
            var delta: HistoryDelta?
            if case .paintTiles(_, let edits) = command { delta = .paint(edits) }
            if case .setPaintLayers(let change) = command {
                delta = .layers(PaintLayersDelta(change: change, before: currentSnapshot, after: outcome.snapshot))
            }
            // An import can be larger than the whole budget, and still cost nothing to undo.
            let bytes = command.bringsInFiles ? DocumentReducer.estimateReplacedBytes(from: currentSnapshot, to: outcome.snapshot) : nil
            return recorded(finalizeCommit(outcome: outcome, baseSnapshot: currentSnapshot, baseSelection: currentSelection,
                                           policy: policy, delta: delta, bytes: bytes))
        }
    }

    /// Takes over a scene that was edited apart from this history, as one undo step.
    /// Every edit in it went through the reducer there. `revision` is the one it started from.
    @discardableResult
    public func adopt(_ scene: DocumentSnapshot, selection: SelectionState, from revision: UInt64, label: String,
                      policy: OversizedEditPolicy = .warn) -> HistoryCommitResult {
        let base = currentSnapshot
        func recorded(_ result: HistoryCommitResult) -> HistoryCommitResult {
            reports?.completed(result, revision: base.revision, title: label)
            return result
        }
        guard previewSession == nil else {
            return recorded(.failed(.invalidPreviewState("Apply or cancel the active preview before running a conflicting edit.")))
        }
        guard !base.isReadOnly else { return recorded(.failed(.readOnlyDocument)) }
        guard scene.documentID == base.documentID, revision == base.revision else {
            return recorded(.failed(.staleRevision(expected: revision, actual: base.revision)))
        }
        var next = scene
        // Save As can move the package while a tool script runs without
        // changing the revision. Keep both sides of the undo step at the new URL.
        if next.packageURL != base.packageURL { next.relocatePackage(to: base.packageURL) }
        next.revision = nextRevisionCounter
        next.generation = base.generation
        let ids = Set(base.objects.keys).union(next.objects.keys)
        let inverse = InversePatch(label: label, previousSnapshot: base, previousSelection: currentSelection,
                                   affectedObjectIDs: ids.filter { base.objects[$0] != next.objects[$0] }.sorted { $0.uuidString < $1.uuidString })
        let outcome = TransactionOutcome(snapshot: next, selection: selection, inversePatch: inverse, label: label,
                                         estimatedDeltaBytes: DocumentReducer.estimateDeltaBytes(from: base, to: next),
                                         createdObjectIDs: next.objectOrder.filter { base.objects[$0] == nil })
        // A script can import files as well.
        return recorded(finalizeCommit(outcome: outcome, baseSnapshot: base, baseSelection: currentSelection, policy: policy,
                                       bytes: DocumentReducer.estimateReplacedBytes(from: base, to: next)))
    }

    // MARK: - Live Preview Lifecycle (EDIT-01)

    public func beginPreview(label: String) -> Result<Void, PolyCoreError> {
        guard previewSession == nil else {
            return .failure(.invalidPreviewState("A preview session is already active."))
        }
        guard !currentSnapshot.isReadOnly else {
            return .failure(.readOnlyDocument)
        }
        requestSerial &+= 1
        previewSession = PreviewSession(
            label: label,
            baseRevision: currentSnapshot.revision,
            baseSnapshot: currentSnapshot,
            baseSelection: currentSelection,
            latestOutcome: nil
        )
        return .success(())
    }

    /// Recomputes preview strictly from the captured base revision and selection (`EDIT-01`).
    @discardableResult
    public func updatePreview(command: DocumentCommand, for token: HistoryRequest? = nil) -> Result<TransactionOutcome, PolyCoreError> {
        if let token, !accepts(token) { return .failure(.invalidPreviewState("Preview has been superseded.")) }
        guard var session = previewSession else {
            return .failure(.invalidPreviewState("No preview session is active."))
        }
        guard session.baseRevision == currentSnapshot.revision else {
            return .failure(.staleRevision(expected: session.baseRevision, actual: currentSnapshot.revision))
        }
        let result = DocumentReducer.apply(
            command: command,
            to: session.baseSnapshot,
            selection: session.baseSelection,
            nextRevision: nextRevisionCounter
        )
        switch result {
        case .success(let outcome):
            requestSerial &+= 1
            reports?.preview(command,outcome)
            session.latestOutcome = outcome
            previewSession = session
            return .success(outcome)
        case .failure(let error):
            return .failure(error)
        }
    }

    /// Rejecting the latest sample must not leave an earlier numerical value
    /// available for commit. Keep the base capture alive for the next update.
    public func invalidatePreviewResult(for token: HistoryRequest) {
        guard accepts(token), var session = previewSession else { return }
        reports?.cancelPreview()
        session.latestOutcome = nil
        previewSession = session
        requestSerial &+= 1
    }

    @discardableResult
    public func commitPreview(policy: OversizedEditPolicy = .warn, for token: HistoryRequest? = nil) -> HistoryCommitResult {
        if let token, !accepts(token) { return .failed(.invalidPreviewState("Preview has been superseded.")) }
        guard let session = previewSession else {
            return .failed(.invalidPreviewState("No preview session is active."))
        }
        guard session.baseRevision == currentSnapshot.revision else {
            previewSession = nil
            return .failed(.staleRevision(expected: session.baseRevision, actual: currentSnapshot.revision))
        }
        guard let outcome = session.latestOutcome else {
            // No preview change produced — clean cancel
            previewSession = nil
            return .failed(.invalidPreviewState("Preview has no valid result to commit."))
        }

        let commitResult = finalizeCommit(
            outcome: outcome,
            baseSnapshot: session.baseSnapshot,
            baseSelection: session.baseSelection,
            policy: policy
        )
        if case .committed = commitResult {
            previewSession = nil
        }
        reports?.completed(commitResult,revision:session.baseRevision)
        return commitResult
    }

    /// Cancels active preview and restores exact base revision, selection, and dirty state (`EDIT-01`).
    public func cancelPreview(for token: HistoryRequest? = nil) {
        if let token, !accepts(token) { return }
        guard let session = previewSession else { return }
        requestSerial &+= 1
        let generation = currentSnapshot.generation
        currentSnapshot = session.baseSnapshot
        currentSnapshot.generation = generation
        currentSelection = session.baseSelection
        reports?.cancelPreview()
        previewSession = nil
    }

    // MARK: - Undo / Redo

    @discardableResult
    public func undo() -> Result<String, PolyCoreError> {
        if previewSession != nil {
            return .failure(.invalidPreviewState("Apply or cancel the active preview before undoing."))
        }
        guard let entry = undoStack.last else {
            return .failure(.invalidOperation("Nothing to undo."))
        }
        let prior = currentSnapshot
        do {
            currentSnapshot = try entry.delta.applying(to: prior, forward: false, revision: entry.changes.fromRevision)
        } catch {
            return .failure(.invalidOperation(error.localizedDescription))
        }
        undoStack.removeLast()
        redoStack.append(entry)
        publish(DocumentChangeSet(from: prior, to: currentSnapshot, bytes: entry.estimatedBytes))
        currentSelection = entry.beforeSelection
        reports?.moved(undo:true,from:prior.revision,to:currentSnapshot.revision)
        return .success(entry.label)
    }

    @discardableResult
    public func redo() -> Result<String, PolyCoreError> {
        if previewSession != nil {
            return .failure(.invalidPreviewState("Apply or cancel the active preview before redoing."))
        }
        guard let entry = redoStack.last else {
            return .failure(.invalidOperation("Nothing to redo."))
        }
        let prior = currentSnapshot
        do {
            currentSnapshot = try entry.delta.applying(to: prior, forward: true, revision: entry.changes.toRevision)
        } catch {
            return .failure(.invalidOperation(error.localizedDescription))
        }
        redoStack.removeLast()
        undoStack.append(entry)
        publish(entry.changes)
        currentSelection = entry.afterSelection
        reports?.moved(undo:false,from:prior.revision,to:currentSnapshot.revision)
        return .success(entry.label)
    }

    // MARK: - Steps

    /// Names of the steps that can be undone, oldest first, then of those that can be redone, next first.
    public var stepLabels: (undo: [String], redo: [String]) { (undoStack.map(\.label), redoStack.reversed().map(\.label)) }

    /// Who made each step, in the order of `stepLabels`. Nil stands for the person.
    public var stepAuthors: (undo: [String?], redo: [String?]) { (undoStack.map(\.author), redoStack.reversed().map(\.author)) }

    /// Identifies the newest step, or nil while later steps are undone. Selecting does not change it, and redoing brings it back.
    public var newestStep: UInt64? { redoStack.isEmpty ? undoStack.last?.changes.toRevision : nil }

    /// Makes the newest step again with other values. It stays one step, and nothing changes when `build` or its
    /// command fails.
    public func replaceNewestStep(_ step: UInt64, with build: (DocumentSnapshot, SelectionState) throws -> DocumentCommand) -> HistoryCommitResult {
        guard previewSession == nil else {
            return .failed(.invalidPreviewState("Apply or cancel the active preview first."))
        }
        guard let entry = undoStack.last, newestStep == step else {
            return .failed(.invalidOperation("Something else changed since. Undo it to adjust this action again."))
        }
        let prior = currentSnapshot
        do {
            let base = try entry.delta.applying(to: prior, forward: false, revision: entry.changes.fromRevision)
            let command = try build(base, entry.beforeSelection)
            let outcome = try DocumentReducer.apply(command: command, to: base, selection: entry.beforeSelection, nextRevision: nextRevisionCounter).get()
            let bytes = max(outcome.estimatedDeltaBytes, 1)
            guard bytes <= budgetBytes else {
                return .requiresConfirmation(.init(label: outcome.label, estimatedBytes: bytes, budgetBytes: budgetBytes))
            }
            undoStack[undoStack.count - 1] = HistoryEntry(label: entry.author == nil ? outcome.label : entry.label, changes: outcome.changes,
                delta: HistoryDelta(before: base, after: outcome.snapshot, changes: outcome.changes),
                beforeSelection: entry.beforeSelection, afterSelection: outcome.selection, estimatedBytes: bytes, author: entry.author)
            // What is on screen goes from the old result to the new one, not from the state before the action.
            publish(DocumentChangeSet(from: prior, to: outcome.snapshot, bytes: bytes))
            let mode = currentSelection.mode
            currentSnapshot = outcome.snapshot
            currentSelection = outcome.selection
            if mode != entry.afterSelection.mode { currentSelection.mode = mode }
            nextRevisionCounter = max(nextRevisionCounter + 1, outcome.snapshot.revision + 1)
            var evicted = 0
            while totalHistoryBytes > budgetBytes && undoStack.count > 1 {
                undoStack.removeFirst()
                evicted += 1
            }
            let result = HistoryCommitResult.committed(revision: outcome.snapshot.revision, evictedCount: evicted, outcome: outcome)
            reports?.completed(result, revision: entry.changes.fromRevision, command: command)
            return result
        } catch let error as PolyCoreError {
            return .failed(error)
        } catch {
            return .failed(.invalidOperation(error.localizedDescription))
        }
    }

    // MARK: - Steps Made by Agents

    /// Says who made the last step and what it is called. Several edits of one tool call become one step.
    public func creditLastStep(to author: String, label: String, joiningPrevious: Bool) {
        guard var last = undoStack.popLast() else { return }
        if joiningPrevious, let previous = undoStack.last,
           let middle = try? last.delta.applying(to: currentSnapshot, forward: false, revision: last.changes.fromRevision),
           let start = try? previous.delta.applying(to: middle, forward: false, revision: previous.changes.fromRevision) {
            undoStack.removeLast()
            let bytes = previous.estimatedBytes + last.estimatedBytes
            let changes = DocumentChangeSet(from: start, to: currentSnapshot, bytes: bytes)
            last = HistoryEntry(label: label, changes: changes, delta: HistoryDelta(before: start, after: currentSnapshot, changes: changes),
                                beforeSelection: previous.beforeSelection, afterSelection: last.afterSelection, estimatedBytes: bytes)
        }
        last.label = label
        last.author = author
        undoStack.append(last)
    }

    // MARK: - Internal Budget Enforcement

    private func finalizeCommit(
        outcome: TransactionOutcome,
        baseSnapshot: DocumentSnapshot,
        baseSelection: SelectionState,
        policy: OversizedEditPolicy,
        delta: HistoryDelta? = nil,
        bytes: Int? = nil
    ) -> HistoryCommitResult {
        var entryBytes = max(bytes ?? outcome.estimatedDeltaBytes, 1)
        var stored = delta
        if entryBytes > budgetBytes, stored == nil,
           let compact = HistoryDelta.compact(before: baseSnapshot, after: outcome.snapshot,
                                              changes: outcome.changes, budget: budgetBytes) {
            (stored, entryBytes) = compact
        }

        if entryBytes > budgetBytes {
            switch policy {
            case .warn:
                return .requiresConfirmation(OversizedEditWarning(
                    label: outcome.label,
                    estimatedBytes: entryBytes,
                    budgetBytes: budgetBytes
                ))
            case .allowWithoutUndo:
                // User explicitly acknowledged saving a copy and proceeding without undo for this oversized op
                let evicted = undoStack.count
                undoStack.removeAll()
                redoStack.removeAll()
                publish(outcome.changes)
                currentSnapshot = outcome.snapshot
                currentSelection = outcome.selection
                nextRevisionCounter = max(nextRevisionCounter + 1, outcome.snapshot.revision + 1)
                return .committed(revision: outcome.snapshot.revision, evictedCount: evicted, outcome: outcome)
            }
        }

        let entry = HistoryEntry(
            label: outcome.label,
            changes: outcome.changes,
            delta: stored ?? HistoryDelta(before: baseSnapshot, after: outcome.snapshot, changes: outcome.changes),
            beforeSelection: baseSelection,
            afterSelection: outcome.selection,
            estimatedBytes: entryBytes
        )

        redoStack.removeAll()
        undoStack.append(entry)
        publish(outcome.changes)
        currentSnapshot = outcome.snapshot
        currentSelection = outcome.selection
        nextRevisionCounter = max(nextRevisionCounter + 1, outcome.snapshot.revision + 1)

        // Evict oldest entries first to stay within budget (`EDIT-01`)
        var evictedCount = 0
        while totalHistoryBytes > budgetBytes && undoStack.count > 1 {
            undoStack.removeFirst()
            evictedCount += 1
        }

        return .committed(revision: outcome.snapshot.revision, evictedCount: evictedCount, outcome: outcome)
    }
}

private extension DocumentCommand {
    /// True for imports and for things from a library.
    var bringsInFiles: Bool {
        switch self {
        case .applyLibrary: true
        case .batch(let commands, _): commands.contains(where: \.bringsInFiles)
        default: false
        }
    }
}
