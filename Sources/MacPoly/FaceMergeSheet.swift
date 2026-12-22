import SwiftUI
import PolyCore

struct FaceMergeSheet: View {
    let editor: DocumentEditorState
    @State private var settings: FaceMergeSettings
    @State private var selection: SelectionState
    @State private var revision: UInt64
    @Environment(\.dismiss) private var dismiss

    init(editor: DocumentEditorState, mode: FaceMergeMode) {
        self.editor = editor
        _settings = State(initialValue: FaceMergeSettings(mode))
        _selection = State(initialValue: editor.selection)
        _revision = State(initialValue: editor.committedSnapshot.revision)
    }

    private var stale: Bool {
        editor.selection != selection || editor.committedSnapshot.revision != revision || editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(settings.mode.title).font(.title2.bold())
            Text(settings.mode == .trianglesToQuads
                ? "Pair adjacent triangles. Narrow the shape limit to favor right angles."
                : "Remove internal edges in each selected region. The perimeter stays intact.")
            Form {
                Section("Angles") {
                    angle("Maximum face angle", value: $settings.faceAngleDegrees, maximum: 180)
                    if settings.mode == .trianglesToQuads {
                        angle("Deviation from 90°", value: $settings.shapeAngleDegrees, maximum: 90)
                    }
                }
                Section("Keep boundaries") {
                    Toggle("UV discontinuities and pins", isOn: $settings.compareUVs)
                    Toggle("Color discontinuities", isOn: $settings.compareColors)
                    Toggle("Marked seams", isOn: $settings.compareSeams)
                    Toggle("Sharp edges, creases and split normals", isOn: $settings.compareSharp)
                    Toggle("Material changes", isOn: $settings.compareMaterials)
                }
                if settings.mode == .trianglesToQuads {
                    Toggle("Deselect new quads", isOn: $settings.deselectJoined)
                }
            }
            .formStyle(.grouped)
            .frame(height: settings.mode == .trianglesToQuads ? 390 : 310)
            if stale {
                Text("The selection or document changed. Reopen the command.").foregroundStyle(.red)
            } else {
                Text("Disabling a boundary can remove its data. A quad keeps the second material. A dissolved region keeps the first.")
                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            HStack {
                Text("\(selection.componentCount(in: .face)) faces selected").foregroundStyle(.secondary)
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button(settings.mode.title) {
                    guard !stale else { return }
                    dismiss()
                    editor.applyMeshOperation(.mergeFaces(settings), label: settings.mode.title)
                }
                .disabled(stale)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 470)
    }

    private func angle(_ label: String, value: Binding<Double>, maximum: Double) -> some View {
        LabeledContent(label) {
            Slider(value: value, in: 0...maximum, step: 1).accessibilityLabel(label)
            Text("\(Int(value.wrappedValue))°").monospacedDigit().frame(width: 44, alignment: .trailing)
        }
    }
}

struct MeshJoinRequest: Identifiable {
    let id = UUID()
    let bridge: Bool
    let stamp: HistoryRequest
    let selection: SelectionState
}

struct MeshJoinSheet: View {
    let editor: DocumentEditorState
    let request: MeshJoinRequest
    @Environment(\.dismiss) private var dismiss
    @State private var distance = "0.001"
    @State private var twist = "0"
    @State private var cuts = 0
    @State private var prepared: MeshEditOperation.Output?
    @State private var preparedInput: String?
    @State private var issue: String?

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    private var title: String { request.bridge ? "Bridge Edge Loops" : "Weld by Distance" }
    private var input: String { request.bridge ? "\(cuts)/\(twist)" : distance }

    private var operation: MeshEditOperation? {
        if request.bridge {
            guard let shift = Int32(twist.trimmingCharacters(in: .whitespacesAndNewlines)) else { return nil }
            return .bridge(twist: shift, cuts: UInt32(cuts))
        }
        guard let value = Double(distance.trimmingCharacters(in: .whitespacesAndNewlines)),
              value.isFinite, value >= 0 else { return nil }
        return .weld(distance: value)
    }

    private func summary(_ result: MeshEditOperation.Output) -> String {
        if request.bridge {
            let vertices = result.remaps.values.reduce(0) { $0 + $1.createdVertices.count }
            let faces = result.remaps.values.reduce(0) { $0 + $1.createdFaces.count }
            return "Vertices added  \(vertices)     •     Faces added  \(faces)"
        }
        let removed = result.remaps.values.reduce(0) { $0 + $1.mergedCount }
        let faces = result.remaps.values.reduce(0) { $0 + $1.deletedFaces.count }
        return "Vertices removed  \(removed)     •     Faces removed  \(faces)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.title2.bold())
            if request.bridge {
                Text("Connect two closed boundary loops with equal edge counts on each mesh.")
                LabeledContent("Twist in edges") {
                    TextField("0", text: $twist).frame(width: 110).accessibilityLabel("Twist in edges")
                }
                Stepper("Intermediate cuts   \(cuts)", value: $cuts, in: 0...64).monospacedDigit()
                Text("Zero twist finds the closest alignment. Positive or negative steps shift the second loop. Warped quads split into triangles.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            } else {
                let count = request.selection.componentCount(in: .vertex)
                Text(count == 0 ? "No vertices selected. This affects every vertex on the edited meshes."
                                 : "Merge nearby vertices among the \(count) selected vertices.")
                LabeledContent("Distance in local meters") {
                    TextField("0.001", text: $distance).frame(width: 120)
                        .accessibilityLabel("Weld distance in local meters")
                }
                Text("Use 0 for exact duplicates. Each cluster moves to its average position. Welding clears custom split normals.")
                    .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Divider()
            Group {
                if stale {
                    Text("The document or selection changed. Reopen this command.").foregroundStyle(.red)
                } else if operation == nil {
                    Text(request.bridge ? "Enter a signed whole number for twist." : "Enter a finite, nonnegative distance.").foregroundStyle(.red)
                } else if preparedInput != input {
                    ProgressView("Checking geometry…").controlSize(.small)
                } else if let issue {
                    Text(issue).foregroundStyle(.red)
                } else if let prepared {
                    Text(summary(prepared)).monospacedDigit()
                }
            }.frame(minHeight: 24)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard !stale, input == preparedInput, let prepared else { return }
                    if editor.commit(prepared.command) {
                        editor.statusBannerMessage = summary(prepared)
                        dismiss()
                    }
                }.keyboardShortcut(.defaultAction)
                    .disabled(stale || input != preparedInput || prepared == nil)
            }
        }
        .padding(20).frame(width: 450)
        .task(id: input) {
            let key = input
            preparedInput = nil
            prepared = nil
            issue = nil
            guard !stale, let operation else { return }
            let base = editor.committedSnapshot, selection = request.selection, label = title
            do {
                try await Task.sleep(for: .milliseconds(170))
                let output = try await Task.detached(priority: .userInitiated) {
                    try operation.prepare(label: label, snapshot: base, selection: selection)
                }.value
                guard !Task.isCancelled, !stale, key == input else { return }
                prepared = output
            } catch {
                guard !Task.isCancelled, key == input else { return }
                issue = error.localizedDescription
            }
            preparedInput = key
        }
    }
}
