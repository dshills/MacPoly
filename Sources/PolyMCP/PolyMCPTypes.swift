import Foundation
import PolyCore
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

public protocol MCPDocumentHost: Sendable {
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
}

// MARK: - In-Memory Document Host

public actor InMemoryMCPDocumentHost: MCPDocumentHost {
    private var history: TransactionHistory
    private var fileURL: URL?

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
        switch history.commit(command: command, policy: .warn) {
        case .committed(_, _, let outcome):
            return (outcome.snapshot, outcome.selection, outcome.diagnostics)
        case .requiresConfirmation(let warning):
            throw PolyCoreError.invalidOperation(warning.message)
        case .failed(let error):
            throw error
        }
    }

    public func undo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        switch history.undo() {
        case .success:
            return (history.committedSnapshot, history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    public func redo() async throws -> (snapshot: DocumentSnapshot, selection: SelectionState) {
        switch history.redo() {
        case .success:
            return (history.committedSnapshot, history.currentSelection)
        case .failure(let error):
            throw error
        }
    }

    public func replaceDocument(snapshot: DocumentSnapshot, selection: SelectionState, fileURL: URL?) async {
        self.history = TransactionHistory(initialSnapshot: snapshot, initialSelection: selection, budgetBytes: history.budgetBytes)
        self.fileURL = fileURL
    }

    public func setSelection(_ selection: SelectionState) async {
        history.updateSelection(selection)
    }

    public func recordSave(_ result: PackageWriteResult) {
        guard history.committedSnapshot.documentID == result.documentID else { return }
        history.markSaved(revision: result.writtenRevision, newGeneration: result.generation)
        fileURL = result.url
    }
}
