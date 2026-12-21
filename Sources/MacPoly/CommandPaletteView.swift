import SwiftUI
import PolyCore

// MARK: - Searchable Command Palette (Cmd-Shift-P, UI-02)

public struct CommandPaletteView: View {
    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        let registry = editorState.preferences.commandRegistry
        let results = registry.search(query: query)
        let ctx = editorState.currentCommandContext

        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("Type a MacPoly command…", text: $query)
                    .textFieldStyle(.plain)
                    .font(.title3)
                    .focused($searchFocused)
                    .onSubmit {
                        if results.indices.contains(selectedIndex) {
                            run(results[selectedIndex], context: ctx)
                        }
                    }
                    .accessibilityIdentifier("macpoly.commandPalette.searchField")
                Button("Close") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(12)

            Divider()

            List(Array(results.enumerated()), id: \.element.id) { idx, cmd in
                let avail = registry.evaluateAvailability(commandID: cmd.id, context: ctx)
                let shortcut = editorState.preferences.keymap.shortcut(for: cmd.id) ?? cmd.defaultShortcut
                let isSelected = idx == selectedIndex

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(cmd.title)
                                .font(.body.weight(isSelected ? .semibold : .regular))
                                .foregroundStyle(avail.isEnabled ? .primary : .secondary)
                            Text(cmd.category)
                                .font(.caption2)
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(.secondary.opacity(0.16), in: Capsule())
                        }
                        if let reason = avail.disabledReason {
                            Text(reason)
                                .font(.caption2)
                                .foregroundStyle(.orange)
                        } else {
                            Text(cmd.tooltip)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    if let sc = shortcut {
                        Text(sc.displayString)
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.18), in: RoundedRectangle(cornerRadius: 4))
                    }
                }
                .padding(.vertical, 3)
                .contentShape(Rectangle())
                .onTapGesture {
                    selectedIndex = idx
                    run(cmd, context: ctx)
                }
                .accessibilityIdentifier("macpoly.commandPalette.item.\(cmd.id)")
            }
            .listStyle(.plain)
        }
        .frame(width: 540, height: 380)
        .onAppear {
            searchFocused = true
            selectedIndex = 0
        }
        .onChange(of: query) { _, _ in selectedIndex = 0 }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.commandPalette.root")
    }

    private func run(_ cmd: CommandDescriptor, context: CommandContext) {
        let avail = editorState.preferences.commandRegistry.evaluateAvailability(commandID: cmd.id, context: context)
        if case .disabled(let reason) = avail {
            editorState.reportTransientError(reason)
            return
        }
        dismiss()
        editorState.executeCommand(id: cmd.id)
    }
}

// MARK: - Keyboard Shortcuts Overlay (UI-04)

public struct ShortcutOverlayView: View {
    @Bindable var preferences: UserPreferences
    @Environment(\.dismiss) private var dismiss

    public init(preferences: UserPreferences = .shared) {
        self.preferences = preferences
    }

    public var body: some View {
        let commands = preferences.commandRegistry.allCommands
        let grouped = Dictionary(grouping: commands, by: \.category)
        let sortedCategories = grouped.keys.sorted()

        VStack(spacing: 0) {
            HStack {
                Label("MacPoly Keyboard Shortcuts", systemImage: "keyboard")
                    .font(.headline)
                Spacer()
                Button("Done") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(12)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Navigation gestures summary (trackpad + mouse)
                    GroupBox("Viewport Navigation (Trackpad & 2-Button Mouse)") {
                        VStack(alignment: .leading, spacing: 4) {
                            shortcutRow("Orbit about focus", "⌥ + Drag (or Middle-Drag)")
                            shortcutRow("Pan in view plane", "Two-Finger Scroll or ⇧⌥ + Drag")
                            shortcutRow("Zoom about cursor", "Pinch or Scroll Wheel")
                            shortcutRow("Quad Edge Loop Select", "Double-Click Edit Edge")
                            shortcutRow("Box Select", "Drag Empty Space")
                        }
                    }

                    ForEach(sortedCategories, id: \.self) { category in
                        GroupBox(category) {
                            VStack(alignment: .leading, spacing: 4) {
                                ForEach(grouped[category] ?? [], id: \.id) { cmd in
                                    let sc = preferences.keymap.shortcut(for: cmd.id) ?? cmd.defaultShortcut
                                    shortcutRow(cmd.title, sc?.displayString ?? "—")
                                }
                            }
                        }
                    }
                }
                .padding(12)
            }
        }
        .frame(width: 520, height: 480)
        .accessibilityIdentifier("macpoly.shortcutOverlay.root")
    }

    private func shortcutRow(_ title: String, _ keys: String) -> some View {
        HStack {
            Text(title).font(.callout)
            Spacer()
            Text(keys)
                .font(.caption.monospaced())
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
        }
    }
}
