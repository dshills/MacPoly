import PolyCore
import SwiftUI
import simd

/// Exact values for the selected edges, typed for all of them at once.
struct SelectedEdgesSection: View {
    let editor: DocumentEditorState
    let object: SceneObject

    var body: some View {
        if editor.selection.mode == .edit, editor.selection.domain == .edge, let mesh = editor.activeMeshHandle,
           let summary = mesh.edgeSummary(editor.selection.selectedEdgeIDs, world: editor.currentPacket?.worldMatrices[object.id] ?? editor.snapshot.worldMatrix(objectID: object.id)) {
            let unit = editor.snapshot.displayUnit
            StudioSection("Selected Edges", systemImage: "line.diagonal", count: summary.count, open: true) {
                VStack(alignment: .leading, spacing: 8) {
                    TypedValueField(title: "Length", suffix: unit.symbol, value: MeshEdgeSummary.shared(summary.lengths).map(unit.fromMeters), identifier: "macpoly.edges.length",
                                   help: "Give every selected edge this length. Each connected group stays centered.") {
                        apply(.init(length: unit.toMeters($0)), "Set Edge Length")
                    }
                    TypedValueField(title: "Crease", suffix: "%", value: MeshEdgeSummary.shared(summary.creases).map { $0 * 100 }, identifier: "macpoly.edges.crease",
                                   help: "How sharp the edges stay when the shape is subdivided.") {
                        apply(.init(crease: $0 / 100), "Set Edge Crease")
                    }
                    TypedValueField(title: "Bevel Weight", suffix: "%", value: MeshEdgeSummary.shared(summary.bevelWeights).map { $0 * 100 }, identifier: "macpoly.edges.bevelWeight",
                                   help: "The share of the width that a Bevel modifier set to Weighted Edges gives these edges.") {
                        apply(.init(bevelWeight: $0 / 100), "Set Bevel Weight")
                    }
                    if summary.bevelWeights.upperBound > 0, !usesWeights {
                        StudioHint("To see bevel weights, add a Bevel modifier and set More > Where to Weighted Edges.")
                    }
                }
            }
        }
    }

    private var usesWeights: Bool {
        object.kind.meshData?.modifiers.contains { if case .bevel(_, _, .weight, _, _) = $0.kind { return true }; return false } ?? false
    }

    private func apply(_ values: MeshEdgeValues, _ label: String) {
        editor.applyMeshOperation(.edgeValues(values), label: label)
    }
}

/// A number that several things may not share. It is then empty until someone types one.
struct TypedValueField: View {
    let title: String, suffix: String, value: Double?, identifier: String, help: String
    /// Whole numbers in this range get arrows where the unit would be.
    var steps: ClosedRange<Int>?
    let commit: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        HStack {
            Text(title)
            Spacer(minLength: 8)
            TextField(title, text: $text, prompt: Text("Mixed"))
                .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.trailing)
                .monospacedDigit().frame(width: 92)
                .focused($focused)
                .onSubmit(send)
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
            if let steps {
                Stepper(title, value: Binding(get: { Int(value ?? 0) }, set: { commit(Double($0)) }), in: steps).labelsHidden().frame(width: 22, alignment: .leading)
            } else {
                Text(suffix).foregroundStyle(.secondary).frame(width: 22, alignment: .leading)
            }
        }
        .font(.caption)
        .help(help)
        .onAppear { text = shown }
        .onChange(of: value) { text = shown }
        .onChange(of: focused) { if !focused { send() } }
    }

    private var shown: String { value.map { (abs($0) < 0.00005 ? 0 : $0).formatted(.number.precision(.fractionLength(0...4)).grouping(.never)) } ?? "" }

    private func send() {
        guard text != shown else { return }
        guard let number = try? Double(text, format: .number) else { text = shown; return }
        commit(number)
        // A refused value goes back to what the edges have.
        if value != number { text = shown }
    }
}
