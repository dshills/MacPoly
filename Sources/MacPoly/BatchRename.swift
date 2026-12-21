import SwiftUI
import PolyCore

/// Capture the selection once. Filtering the tree or changing the selection
/// elsewhere must never silently redirect an open rename sheet.
struct RenameSelection: Identifiable {
    let id = UUID()
    let documentID: DocumentID
    let revision: UInt64
    let ids: [ObjectID]

    init(scene: DocumentSnapshot, selection: SelectionState) {
        documentID = scene.documentID
        revision = scene.revision
        let selected = Set(selection.selectedObjectIDs)
        ids = scene.objectOrder.filter { selected.contains($0) }
    }
}

struct BatchRename {
    enum Mode: String, CaseIterable {
        case number = "Number", affix = "Prefix & Suffix", replace = "Find & Replace"
    }
    var mode = Mode.number
    var base = ""
    var start = "1"
    var digits = 3
    var prefix = ""
    var suffix = ""
    var find = ""
    var replacement = ""

    struct Row: Identifiable, Equatable {
        let id: ObjectID
        let before: String
        let after: String
        var changed: Bool { before != after }
    }

    struct Preview: Equatable {
        var rows: [Row] = []
        var issue: String?
        var changes: [Row] { rows.filter(\.changed) }

        var command: DocumentCommand? {
            guard issue == nil, !changes.isEmpty else { return nil }
            return .batch(commands: changes.map { .renameObject(objectID: $0.id, newName: $0.after) },
                          label: "Rename \(changes.count) Objects")
        }
    }

    func preview(_ target: RenameSelection, in scene: DocumentSnapshot, selection: SelectionState) -> Preview {
        let selected = Set(selection.selectedObjectIDs)
        guard target.documentID == scene.documentID, target.revision == scene.revision,
              selection.mode == .object, target.ids.count >= 2, Set(target.ids) == selected else {
            return Preview(issue: "The scene or selection changed. Reopen Batch Rename.")
        }
        guard !scene.isReadOnly else { return Preview(issue: "Save an editable copy first.") }
        let stem = base.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = Int(start) ?? -1
        if mode == .number {
            guard !stem.isEmpty else { return Preview(issue: "Enter a base name for the numbered objects.") }
            guard first >= 0, first <= Int.max - (target.ids.count - 1), (1...6).contains(digits) else {
                return Preview(issue: "Enter a non-negative whole number that fits the selection.")
            }
        }
        if mode == .replace && find.isEmpty { return Preview(issue: "Enter the text to find.") }

        var rows: [Row] = []
        var names = Set(scene.objects.values.lazy.filter { !selected.contains($0.id) }.map { $0.name.lowercased() })
        for (index, id) in target.ids.enumerated() {
            guard let object = scene.objects[id], scene.belongsToSelectedScene(id) else {
                return Preview(issue: "Select objects in the current scene.")
            }
            guard !scene.effectiveLocked(objectID: id) else {
                return Preview(issue: "Unlock “\(object.name)” or its collection before renaming.")
            }
            let name: String
            switch mode {
            case .number:
                let number = String(first + index)
                name = stem + " " + String(repeating: "0", count: max(0, digits - number.count)) + number
            case .affix:
                name = prefix + object.name + suffix
            case .replace:
                name = object.name.replacingOccurrences(of: find, with: replacement, options: .literal)
            }
            let row = Row(id: id, before: object.name, after: name.trimmingCharacters(in: .whitespacesAndNewlines))
            rows.append(row)
            if !row.changed { names.insert(row.before.lowercased()) }
        }
        // Ignore pre-existing duplicates unrelated to the edit. Reject only new collisions.
        for row in rows where row.changed {
            guard !row.after.isEmpty else { return Preview(rows: rows, issue: "An object name would be empty.") }
            guard names.insert(row.after.lowercased()).inserted else {
                return Preview(rows: rows, issue: "“\(row.after)” is already in use. Choose a different name or number.")
            }
        }
        return Preview(rows: rows, issue: rows.contains(where: \.changed) ? nil : "No names would change.")
    }
}

extension DocumentEditorState {
    var canBatchRename: Bool {
        preferences.commandRegistry.evaluateAvailability(commandID: "edit.batchRename", context: currentCommandContext).isEnabled
    }

    func beginBatchRename() {
        guard canBatchRename else { return }
        renameSelection = RenameSelection(scene: snapshot, selection: selection)
    }

    func applyBatchRename(_ settings: BatchRename, target: RenameSelection, preview: BatchRename.Preview) -> Bool {
        guard canBatchRename, renameSelection?.id == target.id,
              preview == settings.preview(target, in: snapshot, selection: selection),
              let command = preview.command else { return false }
        return commit(command)
    }
}

struct BatchRenameSheet: View {
    @Bindable var editor: DocumentEditorState
    let target: RenameSelection
    @Environment(\.dismiss) private var dismiss
    @State private var settings = BatchRename()
    @State private var failure: String?

    var body: some View {
        let preview = settings.preview(target, in: editor.snapshot, selection: editor.selection)
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .firstTextBaseline) {
                Text("Batch Rename").font(.title2.weight(.semibold))
                Spacer()
                Text("\(target.ids.count) selected").foregroundStyle(.secondary)
            }
            Picker("Method", selection: $settings.mode) {
                ForEach(BatchRename.Mode.allCases, id: \.self) { mode in
                    Text(mode.rawValue).tag(mode)
                }
            }
            .labelsHidden()
            .pickerStyle(.segmented)
            fields
            HStack {
                Text("Current Name").frame(maxWidth: .infinity, alignment: .leading)
                Text("New Name").frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.horizontal, 12)
            .foregroundStyle(.secondary).font(.subheadline.weight(.medium))
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(preview.rows) { row in
                        HStack {
                            Text(verbatim: row.before)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Text(verbatim: row.after)
                                .fontWeight(row.changed ? .medium : .regular)
                                .foregroundStyle(row.changed ? Color.accentColor : .secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        .lineLimit(1).truncationMode(.middle)
                        .padding(.vertical, 6)
                        .help("\(row.before) → \(row.after)")
                        Divider()
                    }
                }
                .padding(.horizontal, 12)
            }
            .frame(height: 210)
            .background(.quaternary.opacity(0.45), in: RoundedRectangle(cornerRadius: 8))

            if let issue = failure ?? preview.issue {
                Text(issue).foregroundStyle(.secondary).lineLimit(2).help(issue)
            } else {
                Text("\(preview.changes.count) names will change in document order. Undo restores them together.")
                    .foregroundStyle(.secondary)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Rename") {
                    if editor.applyBatchRename(settings, target: target, preview: preview) {
                        dismiss()
                    } else {
                        failure = "Couldn’t apply this edit. Check the selection and try again."
                    }
                }
                .keyboardShortcut(.defaultAction)
                .disabled(preview.issue != nil || !editor.canBatchRename)
                .accessibilityIdentifier("macpoly.batchRename.apply")
            }
        }
        .onChange(of: preview) { _, _ in failure = nil }
        .padding(20)
        .frame(width: 520)
        .textFieldStyle(.roundedBorder)
    }

    @ViewBuilder private var fields: some View {
        HStack {
            switch settings.mode {
            case .number:
                TextField("Base name", text: $settings.base)
                    .accessibilityIdentifier("macpoly.batchRename.base")
                Text("Start")
                TextField("Start", text: $settings.start).frame(width: 62)
                Picker("Digits", selection: $settings.digits) {
                    ForEach(1...6, id: \.self) { number in Text("\(number)").tag(number) }
                }.fixedSize()
            case .affix:
                TextField("Prefix", text: $settings.prefix)
                TextField("Suffix", text: $settings.suffix)
            case .replace:
                TextField("Find exact text", text: $settings.find)
                TextField("Replace with", text: $settings.replacement)
            }
        }
    }
}
