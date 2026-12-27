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
    private struct Query: Equatable, Sendable {
        let criterion: MeshSimilarity
        let comparison: SimilarityComparison
        let tolerance: String
    }
    @State private var comparison: SimilarityComparison = .equal
    @State private var preview: SelectionState?
    @State private var measured: Query?
    @Environment(\.dismiss) private var dismiss

    init(editor: DocumentEditorState, request: VertexPathRequest) {
        self.editor = editor
        self.request = request
        let available = MeshSimilarity.allCases.filter { $0.domain == request.selection.domain }
        options = available
        _criterion = State(initialValue: available[0])
    }

    private var query: Query {
        Query(criterion: criterion, comparison: criterion.supportsOrdering ? comparison : .equal,
              tolerance: criterion.toleranceLabel == nil ? "0" : tolerance)
    }

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    private var guidance: String {
        if query.comparison == .equal {
            return "Match any selected reference on each mesh. Measurements use local coordinates."
        }
        if criterion.toleranceLabel == nil {
            return comparison == .greater
                ? "Add counts above the smallest selected count on each mesh. Keep the original selection."
                : "Add counts below the largest selected count on each mesh. Keep the original selection."
        }
        return comparison == .greater
            ? "Include the smallest selected value and above on each mesh. Tolerance extends the range downward."
            : "Include the largest selected value and below on each mesh. Tolerance extends the range upward."
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Select Similar").font(.title2.bold())
            Picker("Match", selection: $criterion) {
                ForEach(options, id: \.self) { option in Text(option.title).tag(option) }
            }
            if criterion.supportsOrdering {
                Picker("Compare", selection: $comparison) {
                    Text("Equal").tag(SimilarityComparison.equal)
                    Text("Greater").tag(SimilarityComparison.greater)
                    Text("Less").tag(SimilarityComparison.less)
                }.pickerStyle(.segmented)
            }
            if let label = criterion.toleranceLabel {
                LabeledContent(label) {
                    TextField("0 for exact matches", text: $tolerance).frame(width: 165).accessibilityLabel(label)
                }
            }
            Text(guidance).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            if stale { Text("The mesh or selection changed. Reopen this command.").foregroundStyle(.red) }
            else if let issue { Text(issue).foregroundStyle(.red) }
            else if let preview, measured == query {
                Text("\(request.selection.totalComponentCount) selected → \(preview.totalComponentCount) total")
                    .monospacedDigit()
            } else { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Select") {
                    guard !stale, measured == query, let preview else { return }
                    editor.updateSelection { $0 = preview }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(stale || measured != query || preview == nil)
            }
        }
        .padding(20).frame(width: 430)
        .task(id: query) {
            preview = nil
            issue = nil
            let input = query
            guard !stale else { return }
            guard let value = Double(input.tolerance.trimmingCharacters(in: .whitespacesAndNewlines)) else {
                issue = "Enter a numeric tolerance."
                return
            }
            let base = editor.committedSnapshot, seeds = request.selection
            do {
                try await Task.sleep(for: .milliseconds(120))
                let output = try await Task.detached(priority: .userInitiated) {
                    var result = seeds
                    try result.selectSimilar(in: base, by: input.criterion, tolerance: value, comparison: input.comparison)
                    return result
                }.value
                guard !Task.isCancelled, !stale else { return }
                preview = output
                measured = input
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

struct LinkedFlatSheet: View {
    let editor: DocumentEditorState
    let request: VertexPathRequest
    @State private var angle = 5.0
    @State private var preview: SelectionState?
    @State private var measured: Double?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Linked Flat Faces").font(.title2.bold())
            Text("Grow across adjoining faces. Each bend is measured from the previous face. Hidden faces stop the selection.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Text("Angle limit")
                Slider(value: $angle, in: 0...180, step: 0.1).accessibilityLabel("Angle limit in degrees")
                Text("\(angle, specifier: "%.1f")°").monospacedDigit().frame(width: 58, alignment: .trailing)
                Stepper("Angle limit", value: $angle, in: 0...180, step: 0.1).labelsHidden()
            }
            HStack {
                ForEach([1, 5, 15, 30, 60, 90], id: \.self) { preset in
                    Button("\(preset)°") { angle = Double(preset) }
                }
            }
            if stale { Text("Selection changed. Reopen Linked Flat Faces.").foregroundStyle(.red) }
            else if let issue { Text(issue).foregroundStyle(.red) }
            else if let preview, measured == angle {
                Text("\(request.selection.componentCount(in: .face)) faces → \(preview.componentCount(in: .face)) selected")
                    .monospacedDigit()
            } else { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Select") {
                    guard !stale, measured == angle, let preview else { return }
                    editor.updateSelection { $0 = preview }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(stale || measured != angle || preview == nil)
            }
        }
        .padding(20).frame(width: 430)
        .task(id: angle) {
            preview = nil
            issue = nil
            guard !stale else { return }
            let input = request.selection, scene = editor.committedSnapshot, limit = angle
            do {
                try await Task.sleep(for: .milliseconds(120))
                let output = try await Task.detached(priority: .userInitiated) {
                    var result = input
                    try result.selectLinkedFlatFaces(in: scene, angleDegrees: limit)
                    return result
                }.value
                guard !Task.isCancelled, !stale else { return }
                preview = output
                measured = limit
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}

struct AxisSelectionRequest: Identifiable {
    let id = UUID()
    let mirror: Bool
    let stamp: HistoryRequest
    let selection: SelectionState
}

struct AxisSelectionSheet: View {
    private struct Options: Equatable, Sendable {
        var axis = 0
        var extend = false
        var side = VertexSide.positive
        var threshold = 0.0001
    }

    let editor: DocumentEditorState
    let request: AxisSelectionRequest
    @State private var options = Options()
    @State private var result: (Options, SelectionState)?
    @State private var issue: String?
    @Environment(\.dismiss) private var dismiss

    private var stale: Bool {
        !editor.history.accepts(request.stamp) || editor.selection != request.selection || editor.hasActivePreview
    }

    private var preview: SelectionState? {
        guard let (measured, selection) = result, measured == options, !stale else { return nil }
        return selection
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(request.mirror ? "Select Mirror" : "Side of Active").font(.title2.bold())
            Text(request.mirror
                 ? "Find matching components across the local origin of each mesh."
                 : "Extend the selection from the active vertex on each mesh.")
                .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Picker("Local axis", selection: $options.axis) {
                Text("X").tag(0)
                Text("Y").tag(1)
                Text("Z").tag(2)
            }.pickerStyle(.segmented)
            if request.mirror {
                Toggle("Keep original selection", isOn: $options.extend)
            } else {
                Picker("Side", selection: $options.side) {
                    Text("Negative").tag(VertexSide.negative)
                    Text("Aligned").tag(VertexSide.aligned)
                    Text("Positive").tag(VertexSide.positive)
                }.pickerStyle(.segmented)
                HStack {
                    TextField("Threshold", value: $options.threshold,
                              format: .number.precision(.fractionLength(0...8)))
                        .frame(width: 200)
                    Text("Local units").foregroundStyle(.secondary)
                }
            }
            if stale { Text("Selection changed. Reopen this command.").foregroundStyle(.red) }
            else if let issue { Text(issue).foregroundStyle(.red) }
            else if let preview {
                let domain = request.selection.domain
                Text("\(request.selection.componentCount(in: domain)) → \(preview.componentCount(in: domain)) selected")
                    .monospacedDigit()
            } else { ProgressView().controlSize(.small) }
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Select") {
                    guard let preview else { return }
                    editor.updateSelection { $0 = preview }
                    dismiss()
                }.keyboardShortcut(.defaultAction).disabled(preview == nil)
            }
        }
        .padding(20).frame(width: 420)
        .task(id: options) {
            result = nil
            issue = nil
            guard !stale else { return }
            let input = request.selection, scene = editor.committedSnapshot, query = options, mirror = request.mirror
            do {
                try await Task.sleep(for: .milliseconds(100))
                let output = try await Task.detached(priority: .userInitiated) {
                    var next = input
                    if mirror {
                        try next.selectMirror(in: scene, axis: query.axis, extend: query.extend)
                    } else {
                        try next.selectSideOfActive(in: scene, axis: query.axis, side: query.side, threshold: query.threshold)
                    }
                    return next
                }.value
                guard !Task.isCancelled, !stale else { return }
                result = (query, output)
            } catch {
                if !Task.isCancelled { issue = error.localizedDescription }
            }
        }
    }
}
