import Foundation
import Observation
import SwiftUI
import PolyCore

struct SelectionSetError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}

/// A set records object identity and order. Availability is resolved in the
/// current scene at recall time, without changing the saved membership.
@MainActor
@Observable
final class SavedSelectionSets {
    struct Entry: Identifiable, Codable, Equatable {
        let id: UUID
        var name: String
        var objects: [ObjectID]
        var active: ObjectID
    }

    static let limit = 32
    private static let memberLimit = 16_384
    private let key: String
    private let defaults: UserDefaults
    private(set) var entries: [Entry] = []

    init(documentID: DocumentID, defaults: UserDefaults) {
        self.key = "macpoly.sceneTree.selectionSets.v1.\(documentID.uuidString)"
        self.defaults = defaults
        guard let data = defaults.data(forKey: key), data.count <= 1_048_576,
              let saved = try? JSONDecoder().decode([Entry].self, from: data),
              (try? Self.validate(saved)) != nil else { return }
        entries = saved
    }

    private static func validate(_ sets: [Entry]) throws {
        guard sets.count <= limit else {
            throw SelectionSetError("This document has \(limit) sets. Delete one before saving another.")
        }
        var ids = Set<UUID>(), names = Set<String>()
        var count = 0
        for entry in sets {
            count += entry.objects.count
            guard count <= memberLimit else {
                throw SelectionSetError("Save fewer objects. All sets together can hold up to \(memberLimit) members.")
            }
            guard !entry.name.isEmpty, entry.name.count <= 64, entry.name.utf8.count <= 256,
                  entry.name == entry.name.trimmingCharacters(in: .whitespacesAndNewlines),
                  entry.name.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
                throw SelectionSetError("Use a single line of 1–64 characters for the set name.")
            }
            guard names.insert(entry.name.lowercased()).inserted else {
                throw SelectionSetError("A selection set with this name already exists.")
            }
            guard ids.insert(entry.id).inserted, entry.objects.contains(entry.active),
                  Set(entry.objects).count == entry.objects.count else {
                throw SelectionSetError("Select distinct objects with one active object.")
            }
        }
    }

    fileprivate func change(_ edit: (inout [Entry]) -> Void) throws {
        var next = entries
        edit(&next)
        try Self.validate(next)
        if next.isEmpty {
            defaults.removeObject(forKey: key)
        } else {
            defaults.set(try JSONEncoder().encode(next), forKey: key)
        }
        entries = next
    }

    fileprivate func index(_ id: UUID) throws -> Int {
        guard let index = entries.firstIndex(where: { $0.id == id }) else {
            throw SelectionSetError("This selection set is no longer available in this document.")
        }
        return index
    }

    struct Recall {
        var members: [ObjectID] = []
        var removed = 0
        var outside = 0
        var hidden = 0
        var locked = 0

        init(_ entry: Entry, in scene: DocumentSnapshot) {
            for id in entry.objects {
                if scene.objects[id] == nil { removed += 1 }
                else if !scene.belongsToSelectedScene(id) { outside += 1 }
                else if !scene.effectiveViewportVisible(objectID: id) { hidden += 1 }
                else if scene.effectiveLocked(objectID: id) { locked += 1 }
                else { members.append(id) }
            }
        }

        var message: String {
            let skipped = [(removed, "removed"), (outside, "outside this scene"),
                           (hidden, "hidden"), (locked, "locked")]
                .filter { $0.0 > 0 }.map { "\($0.0) \($0.1)" }.joined(separator: ", ")
            let summary = members.isEmpty ? "Selection unchanged." : "Selected \(members.count)."
            return skipped.isEmpty ? summary : "\(summary) Skipped \(skipped)."
        }
    }
}

extension DocumentEditorState {
    var selectionSets: SavedSelectionSets { preferences.selectionSets(for: snapshot.documentID) }

    var selectionSetBlock: String? {
        if hasActivePreview { return "Apply or cancel the preview before using selection sets." }
        if workspace == .render { return "Leave Render Studio to use selection sets." }
        if isTexturePaintModeEnabled { return "Leave texture paint mode to use selection sets." }
        if selection.mode != .object { return "Switch to Object Mode to use selection sets." }
        return nil
    }

    private func requireSelectionSets() throws {
        if let reason = selectionSetBlock { throw SelectionSetError(reason) }
    }

    private func captureSelectionSet(id: UUID, name: String) throws -> SavedSelectionSets.Entry {
        try requireSelectionSets()
        let objects = selection.selectedObjectIDs
        guard let active = selection.activeObjectID ?? objects.last else {
            throw SelectionSetError("Select at least one object first.")
        }
        guard objects.allSatisfy({ snapshot.belongsToSelectedScene($0) }) else {
            throw SelectionSetError("Select objects in the current scene.")
        }
        return SavedSelectionSets.Entry(id: id, name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                                        objects: objects, active: active)
    }

    @discardableResult
    func saveSelectionSet(named name: String) throws -> UUID {
        let entry = try captureSelectionSet(id: UUID(), name: name)
        try selectionSets.change { $0.append(entry) }
        return entry.id
    }

    func updateSelectionSet(_ id: UUID) throws {
        let i = try selectionSets.index(id)
        let entry = try captureSelectionSet(id: id, name: selectionSets.entries[i].name)
        try selectionSets.change { $0[i] = entry }
    }

    func renameSelectionSet(_ id: UUID, to name: String) throws {
        try requireSelectionSets()
        let i = try selectionSets.index(id)
        try selectionSets.change { $0[i].name = name.trimmingCharacters(in: .whitespacesAndNewlines) }
    }

    func deleteSelectionSet(_ id: UUID) throws {
        try requireSelectionSets()
        let i = try selectionSets.index(id)
        try selectionSets.change { $0.remove(at: i) }
    }

    @discardableResult
    func recallSelectionSet(_ id: UUID) throws -> SavedSelectionSets.Recall {
        try requireSelectionSets()
        let entry = selectionSets.entries[try selectionSets.index(id)]
        let result = SavedSelectionSets.Recall(entry, in: snapshot)
        if let fallback = result.members.last {
            updateSelection {
                $0.clearComponentSelection()
                $0.activePlacementID = nil
                $0.selectedObjectIDs = result.members
                $0.activeObjectID = result.members.contains(entry.active) ? entry.active : fallback
            }
        }
        statusBannerMessage = result.message
        return result
    }
}

struct SelectionSetsButton: View {
    @Bindable var editor: DocumentEditorState
    @State private var showingSets = false

    var body: some View {
        Button {
            showingSets.toggle()
        } label: {
            Image(systemName: "square.stack.3d.up")
                .frame(width: 18, height: 18)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help(editor.selectionSetBlock ?? "Save and recall object selections")
        .accessibilityLabel("Selection Sets")
        .accessibilityIdentifier("macpoly.sceneTree.selectionSets")
        .disabled(editor.selectionSetBlock != nil)
        .popover(isPresented: $showingSets, arrowEdge: .bottom) {
            SelectionSetsPopover(editor: editor)
                .id(editor.snapshot.documentID)
        }
    }
}

private struct SelectionSetsPopover: View {
    @Bindable var editor: DocumentEditorState
    @State private var name = ""
    @State private var draft: Draft?
    @State private var feedback: String?
    @State private var error: String?
    @FocusState private var naming: Bool

    private enum Draft { case new, rename(UUID) }
    private var entries: [SavedSelectionSets.Entry] { editor.selectionSets.entries }
    private var empty: Bool { editor.selection.selectedObjectIDs.isEmpty }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack {
                Text("Selection Sets").font(.headline).accessibilityAddTraits(.isHeader)
                Spacer()
                Button("Save Selection…", systemImage: "plus") {
                    begin(.new, name: "")
                }
                .disabled(empty || draft != nil || entries.count >= SavedSelectionSets.limit)
                .accessibilityIdentifier("macpoly.selectionSets.add")
            }
            Text("Saved on this Mac for this document. Recall selects visible, unlocked objects in the current scene.")
                .font(.caption).foregroundStyle(.secondary)
            if let draft {
                HStack {
                    TextField("Set name", text: $name).focused($naming)
                        .onSubmit { submit(draft) }
                        .accessibilityIdentifier("macpoly.selectionSets.name")
                    Button("Cancel") { self.draft = nil; error = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Save") { submit(draft) }
                        .buttonStyle(.borderedProminent)
                        .disabled(name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
            if !entries.isEmpty {
                ScrollView {
                    LazyVStack(spacing: 5) {
                        ForEach(entries) { entry in row(entry) }
                    }
                }
                .frame(height: min(272, CGFloat(entries.count) * 36))
                .disabled(draft != nil)
            }
            if let error {
                Text(error).foregroundStyle(.red)
            } else if let feedback {
                Text(feedback)
            } else if entries.count >= SavedSelectionSets.limit {
                Text("Delete a set to save another.")
            } else if empty && draft == nil {
                Text("Select objects to save a new set.")
            }
        }
        .disabled(editor.selectionSetBlock != nil)
        .font(.callout)
        .controlSize(.small)
        .fixedSize(horizontal: false, vertical: true)
        .padding(14)
        .frame(width: 340)
    }

    private func row(_ entry: SavedSelectionSets.Entry) -> some View {
        HStack(spacing: 6) {
            Button {
                perform { feedback = try editor.recallSelectionSet(entry.id).message }
            } label: {
                HStack {
                    Text(entry.name).lineLimit(1)
                    Spacer()
                    Text("\(entry.objects.count)").monospacedDigit().foregroundStyle(.secondary)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help("Recall \(entry.name)")
            .accessibilityIdentifier("macpoly.selectionSets.recall.\(entry.id)")
            Menu {
                Button("Rename…") { begin(.rename(entry.id), name: entry.name) }
                Button("Update from Selection") {
                    perform { try editor.updateSelectionSet(entry.id) }
                }
                .disabled(empty)
                Divider()
                Button("Delete Selection Set", role: .destructive) {
                    perform { try editor.deleteSelectionSet(entry.id) }
                }
            } label: {
                Image(systemName: "ellipsis.circle")
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .accessibilityLabel("Actions for \(entry.name)")
        }
        .padding(.horizontal, 8)
        .frame(height: 31)
        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 6))
    }

    private func begin(_ draft: Draft, name: String) {
        self.name = name
        self.draft = draft
        feedback = nil
        error = nil
        naming = true
    }

    private func submit(_ draft: Draft) {
        perform {
            switch draft {
            case .new: try editor.saveSelectionSet(named: name)
            case .rename(let id): try editor.renameSelectionSet(id, to: name)
            }
            self.draft = nil
        }
    }

    private func perform(_ operation: () throws -> Void) {
        error = nil
        feedback = nil
        do { try operation() } catch { self.error = error.localizedDescription }
    }
}
