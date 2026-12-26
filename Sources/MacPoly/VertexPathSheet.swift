import Foundation
import SwiftUI
import PolyCore

public struct VertexPathRequest: Identifiable {
    public let id = UUID()
    let stamp: HistoryRequest
    let selection: SelectionState
}

struct VertexPathSheet: View {
    let editor: DocumentEditorState
    let request: VertexPathRequest
    @State private var paths: [ObjectID: [UInt64]]
    @Environment(\.dismiss) private var dismiss

    init(editor: DocumentEditorState, request: VertexPathRequest) {
        self.editor = editor
        self.request = request
        var orders = [ObjectID: [UInt64]]()
        for id in request.selection.selectedObjectIDs {
            let selected = request.selection.components(for: id).vertices
            if !selected.isEmpty { orders[id] = selected.sorted() }
        }
        _paths = State(initialValue: orders)
    }

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Connect Vertex Path").font(.title2.bold())
            Text("Order the selected vertices on each mesh. The initial order follows vertex IDs. Coordinates are local.")
                .fixedSize(horizontal: false, vertical: true)
            if stale {
                Text("The shape or the selection changed. Open this command again.").foregroundStyle(.red)
            } else if paths.values.contains(where: { $0.count > 256 }) {
                Text("Select at most 256 waypoints per mesh.").foregroundStyle(.red)
            } else {
                List {
                    ForEach(request.selection.selectedObjectIDs, id: \.self) { id in
                        if let order = paths[id], let object = editor.committedSnapshot.objects[id],
                           let data = object.kind.meshData, let mesh = editor.committedSnapshot.meshes[data.meshID] {
                            Section(object.name) {
                                ForEach(order.indices, id: \.self) { i in
                                    row(id, order, i, mesh)
                                }
                            }
                        }
                    }
                }
                .frame(height: 260)
            }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Connect") {
                    guard !stale else { return }
                    dismiss()
                    editor.applyMeshOperation(.edgeRoute(.connectPath, paths: paths), label: MeshEdgeRoute.connectPath.title)
                }
                .disabled(stale || paths.values.contains { $0.count > 256 })
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 480)
    }

    private func row(_ id: ObjectID, _ order: [UInt64], _ index: Int, _ mesh: MeshHandle) -> some View {
        HStack {
            Text("\(index + 1). Vertex \(order[index])")
            Spacer()
            if let p = mesh.findVertex(id: order[index])?.position {
                Text(String(format: "%.4g, %.4g, %.4g", p.x, p.y, p.z))
                    .monospacedDigit().foregroundStyle(.secondary)
            }
            Button { paths[id]?.swapAt(index, index - 1) } label: { Image(systemName: "arrow.up") }
                .disabled(index == 0).accessibilityLabel("Move waypoint earlier")
            Button { paths[id]?.swapAt(index, index + 1) } label: { Image(systemName: "arrow.down") }
                .disabled(index + 1 == order.count).accessibilityLabel("Move waypoint later")
        }
        .buttonStyle(.borderless)
    }
}

struct SimilaritySheet: View {
    let editor: DocumentEditorState
    let request: VertexPathRequest
    private let options: [MeshSimilarity]
    @State private var criterion: MeshSimilarity
    @State private var tolerance = "0.001"
    @State private var issue: String?
    @State private var matching: Task<Void, Never>?
    @Environment(\.dismiss) private var dismiss

    init(editor: DocumentEditorState, request: VertexPathRequest) {
        self.editor = editor
        self.request = request
        let available = MeshSimilarity.allCases.filter { $0.domain == request.selection.domain }
        options = available
        _criterion = State(initialValue: available[0])
    }

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Select Similar").font(.title2.bold())
            Text("Match any of the selected references on each mesh. Distances and areas use local coordinates.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Match", selection: $criterion) {
                ForEach(options, id: \.self) { option in Text(option.title).tag(option) }
            }.disabled(matching != nil).onChange(of: criterion) { issue = nil }
            if let label = criterion.toleranceLabel {
                LabeledContent(label) {
                    TextField("0 for exact matches", text: $tolerance).frame(width: 165).accessibilityLabel(label)
                }.disabled(matching != nil)
            }
            if stale { Text("The mesh or selection changed. Reopen this command.").foregroundStyle(.red) }
            else if let issue { Text(issue).foregroundStyle(.red) }
            HStack {
                if matching != nil { ProgressView().controlSize(.small) }
                Spacer()
                Button("Cancel") { matching?.cancel(); dismiss() }.keyboardShortcut(.cancelAction)
                Button("Select") { select() }.keyboardShortcut(.defaultAction).disabled(stale || matching != nil)
            }
        }
        .padding(20).frame(width: 410)
        .onDisappear { matching?.cancel() }
    }

    private func select() {
        guard !stale, matching == nil else { return }
        guard let value = criterion.toleranceLabel == nil ? 0 : Double(tolerance.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            issue = "Enter a numeric tolerance."
            return
        }
        let base = editor.committedSnapshot, seeds = request.selection, property = criterion
        issue = nil
        matching = Task {
            defer { matching = nil }
            do {
                let next = try await Task.detached(priority: .userInitiated) {
                    var result = seeds
                    try result.selectSimilar(in: base, by: property, tolerance: value)
                    return result
                }.value
                guard !Task.isCancelled, !stale else { return }
                editor.updateSelection { $0 = next }
                dismiss()
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

struct CheckerDeselectSheet: View {
    let editor: DocumentEditorState
    let request: VertexPathRequest
    @State private var keep = 1
    @State private var skip = 1
    @State private var offset = 0
    @State private var preview: SelectionState?
    @State private var measured: [Int]?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    private var options: [Int] { [keep, skip, offset] }
    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Checker Deselect").font(.title2.bold())
            Text("Count outward from the active element on each mesh. Disconnected selections stay unchanged.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Stepper("Skip  \(skip)", value: $skip, in: 1...1000)
            Stepper("Keep  \(keep)", value: $keep, in: 1...1000)
            Stepper("Offset  \(offset)", value: $offset, in: -1000...1000)
            HStack(spacing: 4) {
                ForEach(0..<18, id: \.self) { index in
                    let period = keep + skip
                    let on = (index + (offset % period) + period) % period >= skip
                    RoundedRectangle(cornerRadius: 3)
                        .fill(on ? Color.accentColor : Color.secondary.opacity(0.22))
                        .frame(height: 18)
                }
            }.accessibilityLabel("Pattern from the active element. Highlighted steps stay selected.")
            if stale { Text("Selection changed. Reopen Checker Deselect.").foregroundStyle(.red) }
            else if let issue { Text(issue).foregroundStyle(.red) }
            else if let preview, measured == options {
                Text("\(preview.totalComponentCount) of \(request.selection.totalComponentCount) remain selected")
                    .monospacedDigit()
            } else { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Apply") {
                    guard !stale, measured == options, let preview else { return }
                    editor.updateSelection { $0 = preview }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(stale || measured != options || preview == nil)
            }
        }
        .padding(20).frame(width: 410)
        .task(id: options) {
            issue = nil
            preview = nil
            let input = request.selection, scene = editor.committedSnapshot, pattern = options
            do {
                try await Task.sleep(for: .milliseconds(100))
                let output = try await Task.detached(priority: .userInitiated) {
                    var result = input
                    try result.checkerDeselect(in: scene, keep: pattern[0], skip: pattern[1], offset: pattern[2])
                    return result
                }.value
                guard !Task.isCancelled, !stale else { return }
                preview = output
                measured = pattern
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
