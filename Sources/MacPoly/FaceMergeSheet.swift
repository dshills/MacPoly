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
