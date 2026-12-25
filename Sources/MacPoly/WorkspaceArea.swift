import PolyCore
import SwiftUI

/// The primary viewport keeps its SwiftUI identity when this sibling is replaced.
struct WorkspaceArea: View {
    @Bindable var editor: DocumentEditorState
    let edge: WorkspaceSplit.Edge
    let size: Double
    let available: Double
    @State private var initial: Double?
    @FocusState private var focused: Bool

    var body: some View {
        let horizontal = edge == .right
        let layout = horizontal ? AnyLayout(HStackLayout(spacing: 0)) : AnyLayout(VStackLayout(spacing: 0))
        layout {
            grip(horizontal)
            VStack(spacing: 0) {
                HStack(spacing: 6) {
                    Picker("Editor", selection: $editor.workspaceSplit.content) {
                        ForEach(WorkspaceSplit.Content.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                    }
                    .labelsHidden().accessibilityLabel("Area editor").focused($focused)
                    .accessibilityIdentifier("macpoly.area.type")
                    Spacer(minLength: 0)
                    Menu {
                        Button(horizontal ? "Move Below" : "Move Right") {
                            editor.workspaceSplit.split(horizontal ? .below : .right)
                        }
                        Button("Smaller") { resize(-40) }
                        Button("Larger") { resize(40) }
                    } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("Area options") }
                    .menuStyle(.borderlessButton).fixedSize()
                    Button("Join Area", systemImage: "xmark", action: join)
                        .labelStyle(.iconOnly).help("Join Area and return to the viewport")
                        .accessibilityIdentifier("macpoly.area.join")
                }
                .padding(8)
                Divider()
                content.frame(maxWidth: .infinity, maxHeight: .infinity).clipped()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
        }
        .frame(width: horizontal ? size : nil, height: horizontal ? nil : size)
        .clipped()
        .onAppear { focused = true }
        .accessibilityIdentifier("macpoly.area")
    }

    @ViewBuilder private var content: some View {
        switch editor.workspaceSplit.content {
        case .blank:
            VStack(spacing: 8) {
                Image(systemName: "rectangle.split.2x1").font(.title2)
                Text("Choose an editor above").font(.callout)
            }.foregroundStyle(.secondary)
        case .scene: SceneTreeView(editorState: editor)
        case .properties: InspectorView(editorState: editor)
        case .reports:
            List(editor.sessionReports.entries.reversed()) { entry in
                VStack(alignment: .leading) {
                    Text(entry.title).font(.headline)
                    Text("r\(entry.revision) · \(entry.kind.rawValue) · \(entry.detail)").font(.caption)
                }.textSelection(.enabled)
            }
            .overlay {
                if editor.sessionReports.entries.isEmpty { Text("No operations yet").foregroundStyle(.secondary) }
            }
        }
    }

    private func join() { editor.workspaceSplit.join() }

    private func resize(_ delta: Double) {
        editor.workspaceSplit.resize(size - WorkspaceSplit.grip + delta, available: available)
    }

    private func grip(_ horizontal: Bool) -> some View {
        Rectangle().fill(Color.secondary.opacity(0.18))
            .frame(width: horizontal ? WorkspaceSplit.grip : nil, height: horizontal ? nil : WorkspaceSplit.grip)
            .contentShape(Rectangle())
            .gesture(DragGesture(coordinateSpace: .global)
                .onChanged { value in
                    if initial == nil { initial = size - WorkspaceSplit.grip }
                    let offset = horizontal ? value.translation.width : value.translation.height
                    editor.workspaceSplit.resize((initial ?? 0) - offset, available: available)
                }.onEnded { _ in initial = nil })
            .accessibilityLabel("Area size")
            .accessibilityValue("\(Int(size - WorkspaceSplit.grip)) points")
            .accessibilityAdjustableAction { resize($0 == .increment ? 20 : -20) }
    }
}
