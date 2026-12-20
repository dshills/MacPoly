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
                Text("The edit cage or selection changed. Reopen this command.").foregroundStyle(.red)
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
