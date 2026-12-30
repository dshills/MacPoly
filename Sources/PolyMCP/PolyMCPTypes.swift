import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage

// MARK: - Module Metadata

public enum PolyMCPModule {
    public static let version = PolyCoreModule.version
    public static let protocolVersion = "2025-03-26"
}

// MARK: - History Summary

public struct MCPHistorySummary: Sendable, Codable, Equatable {
    public let canUndo: Bool
    public let canRedo: Bool
    public let undoActionName: String?
    public let redoActionName: String?
    public let undoCount: Int
    public let redoCount: Int
    public let isDirty: Bool

    public init(
        canUndo: Bool,
        canRedo: Bool,
        undoActionName: String?,
        redoActionName: String?,
        undoCount: Int,
        redoCount: Int,
        isDirty: Bool
    ) {
        self.canUndo = canUndo
        self.canRedo = canRedo
        self.undoActionName = undoActionName
        self.redoActionName = redoActionName
        self.undoCount = undoCount
        self.redoCount = redoCount
        self.isDirty = isDirty
    }
}

// MARK: - Document Host Protocol

/// A Save As may finish after the agent has switched projects. Two open
/// documents can share a persistent ID, so bind completion at snapshot time.
public struct MCPSaveContext: Sendable {
    public let snapshot: DocumentSnapshot
    public let source: URL?
    public let didSave: @Sendable (PackageWriteResult) async -> Void

    public init(snapshot: DocumentSnapshot, source: URL?,
                didSave: @escaping @Sendable (PackageWriteResult) async -> Void) {
        self.snapshot = snapshot
        self.source = source
        self.didSave = didSave
    }
}

public protocol MCPDocumentHost: Sendable {
    func beginSave() async throws -> MCPSaveContext
    func readSnapshot() async -> DocumentSnapshot
    func readSelection() async -> SelectionState
    func readFileURL() async -> URL?
    func readHistorySummary() async -> MCPHistorySummary
    func applyCommand(_ command: DocumentCommand, label: String?) async throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem])
    func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState)
    func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState)
    /// Makes another project the one tools work in. A host with windows keeps the open project as it is.
    func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) async throws
    func setSelection(_ selection: SelectionState) async
    /// Adopts a completed save so that later saves expect its generation. Not called for saved copies.
    func recordSave(_ result: PackageWriteResult) async
    /// The newest action that can be made again, and whether its values can still be changed.
    func readLastAction() async -> (action: LastAction, canChange: Bool)?
    /// Changes values of the newest action within its undo step.
    func changeLastAction(_ values: [(String, Double)]) async throws -> LastAction
    func repeatLastAction() async throws -> LastAction
    func readHistorySteps() async -> (undo: [String], redo: [String])
    /// Goes to the state after the first `count` steps.
    func goToHistory(step count: Int) async throws
    /// Reads the state of the project without counting as a look at it. Nil without a project.
    func sceneMark() async -> SceneMark?
}

/// For a host that keeps no steps a person could go back to, such as the one for scripts.
public extension MCPDocumentHost {
    func beginSave() async throws -> MCPSaveContext {
        MCPSaveContext(snapshot: await readSnapshot(), source: await readFileURL()) { await self.recordSave($0) }
    }

    func readLastAction() async -> (action: LastAction, canChange: Bool)? { nil }
    func changeLastAction(_ values: [(String, Double)]) async throws -> LastAction { throw noSteps }
    func repeatLastAction() async throws -> LastAction { throw noSteps }
    func readHistorySteps() async -> (undo: [String], redo: [String]) { ([], []) }
    func goToHistory(step count: Int) async throws { throw noSteps }

    func sceneMark() async -> SceneMark? { SceneMark(await readSnapshot()) }

    private var noSteps: MCPToolError {
        MCPToolError(code: "NO_HISTORY", message: "There are no earlier steps to change here.", suggestedAction: "Make a new edit instead.")
    }
}

// MARK: - In-Memory Document Host

public actor InMemoryMCPDocumentHost: MCPDocumentHost {
    private var history: TransactionHistory
    private var fileURL: URL?
    private var last: (action: LastAction, step: UInt64?)?

    public init(
        initialSnapshot: DocumentSnapshot = DocumentSnapshot.makeDefault(),
        fileURL: URL? = nil,
        undoBudgetBytes: Int = TransactionHistory.defaultBudgetBytes
    ) {
        self.history = TransactionHistory(initialSnapshot: initialSnapshot, budgetBytes: undoBudgetBytes)
        self.fileURL = fileURL
    }

    public func readSnapshot() async -> DocumentSnapshot {
        history.committedSnapshot
    }

    public func readSelection() async -> SelectionState {
        history.currentSelection
    }

    public func readFileURL() async -> URL? {
        fileURL
    }

    public func readHistorySummary() async -> MCPHistorySummary {
        MCPHistorySummary(
            canUndo: history.canUndo,
            canRedo: history.canRedo,
            undoActionName: history.undoLabel,
            redoActionName: history.redoLabel,
            undoCount: history.undoCount,
            redoCount: history.redoCount,
            isDirty: history.isDirty
        )
    }

    public func applyCommand(
        _ command: DocumentCommand,
        label: String? = nil
    ) async throws -> (snapshot: DocumentSnapshot, selection: SelectionState, diagnostics: [DiagnosticItem]) {
        _ = label
        try ServedCall.current?.mayApply()
        let scene = history.committedSnapshot
        switch history.commit(command: HairMotion.settling(BoneAttachmentMotion.releasing(command, in: scene, at: .first(of: scene)), in: scene), policy: .warn) {
        case .committed(_, _, let outcome):
            if let action = LastAction(command) { last = (action, history.newestStep) }
            return (outcome.snapshot, outcome.selection, outcome.diagnostics)
        case .requiresConfirmation(let warning):
            throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error):
            throw error
        }
    }

    public func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        try ServedCall.current?.mayApply()
        switch history.undo() {
        case .success:
            return (history.committedSnapshot, history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    public func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        try ServedCall.current?.mayApply()
        switch history.redo() {
        case .success:
            return (history.committedSnapshot, history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    public func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) async throws {
        try ServedCall.current?.mayApply()
        self.history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection, budgetBytes: history.budgetBytes)
        last = nil
        self.fileURL = fileURL
    }

    public func readLastAction() -> (action: LastAction, canChange: Bool)? {
        last.map { ($0.action, $0.step != nil && $0.step == history.newestStep) }
    }

    public func changeLastAction(_ values: [(String, Double)]) throws -> LastAction {
        guard let last, let step = last.step else { throw PolyCoreError.invalidOperation("There is nothing to adjust yet.") }
        let next = try values.reduce(last.action) { try $0.setting($1.0, to: $1.1) }
        try ServedCall.current?.mayApply()
        switch history.replaceNewestStep(step, with: { try next.command(in: $0, selection: $1, at: .first(of: $0)) }) {
        case .committed:
            self.last = (next, history.newestStep)
            return next
        case .requiresConfirmation(let warning): throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error): throw error
        }
    }

    public func repeatLastAction() async throws -> LastAction {
        guard let last else { throw PolyCoreError.invalidOperation("There is nothing to repeat yet.") }
        let next = try last.action.again(selection: history.currentSelection)
        _ = try await applyCommand(next.command(in: history.currentSnapshot, selection: history.currentSelection, at: .first(of: history.currentSnapshot)))
        self.last = (next, history.newestStep)
        return next
    }

    public func readHistorySteps() -> (undo: [String], redo: [String]) { history.stepLabels }

    public func goToHistory(step count: Int) throws {
        try ServedCall.current?.mayApply()
        while history.undoCount > count { _ = try history.undo().get() }
        while history.undoCount < count { _ = try history.redo().get() }
    }

    public func setSelection(_ selection: SelectionState) async {
        history.updateSelection(selection)
    }

    public func beginSave() async throws -> MCPSaveContext {
        let owner = history
        let order = owner.beginSave()
        return MCPSaveContext(snapshot: owner.committedSnapshot, source: fileURL) { [weak self] result in
            await self?.completeSave(result, owner: owner, order: order)
        }
    }

    private func completeSave(_ result: PackageWriteResult, owner: TransactionHistory, order: UInt64) {
        guard history === owner, owner.committedSnapshot.documentID == result.documentID,
              owner.markSaved(revision: result.writtenRevision, newGeneration: result.generation,
                              packageURL: result.url, request: order) else { return }
        fileURL = result.url
    }

    public func recordSave(_ result: PackageWriteResult) {
        completeSave(result, owner: history, order: history.beginSave())
    }
}
