import SwiftUI
import PolyCore
import PolyAutomation

// MARK: - Searchable Command Palette (Cmd-Shift-P, UI-02)

public struct CommandPaletteView: View {
    @Bindable var editorState: DocumentEditorState
    @Environment(\.dismiss) private var dismiss
    @State private var query: String = ""
    @State private var selectedIndex: Int = 0
    @FocusState private var searchFocused: Bool

    public init(editorState: DocumentEditorState, query: String = "") {
        self.editorState = editorState
        _query = State(initialValue: query)
    }

    public var body: some View {
        let preferences = editorState.preferences
        let results = preferences.commandRegistry.paletteResults(query: query, keymap: preferences.keymap) + editorState.geometryGroupCommands(matching: query)
        let selected = results.indices.contains(selectedIndex) ? results[selectedIndex] : nil
        let context = editorState.currentCommandContext

        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .foregroundStyle(.secondary)
                    TextField("Type a MacPoly command…", text: $query)
                        .textFieldStyle(.plain)
                        .font(.title3)
                        .focused($searchFocused)
                        .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                            guard !results.isEmpty else { return .handled }
                            let step = press.key == .upArrow ? -1 : 1
                            selectedIndex = min(max(0, selectedIndex + step), results.count - 1)
                            return .handled
                        }
                        .onSubmit {
                            if let selected { run(selected, context: context) }
                        }
                        .accessibilityHint(selected.map { "Return runs \($0.title)" } ?? "No matching commands")
                        .accessibilityIdentifier("macpoly.commandPalette.searchField")
                }
                .padding(8)
                .background(.background, in: RoundedRectangle(cornerRadius: 8))
                .overlay {
                    RoundedRectangle(cornerRadius: 8)
                        .strokeBorder(searchFocused ? Color.accentColor : .secondary.opacity(0.4),
                                      lineWidth: searchFocused ? 2 : 1)
                }
                Button("Close") { dismiss() }
                    .keyboardShortcut(.escape, modifiers: [])
            }
            .padding(12)

            Divider()

            ScrollViewReader { reader in
                List(Array(results.enumerated()), id: \.element.id) { index, command in
                    commandRow(command, index: index, context: context)
                        .id(command.id)
                }
                .listStyle(.plain)
                .overlay {
                    if results.isEmpty {
                        ContentUnavailableView("No matching commands", systemImage: "magnifyingglass",
                            description: Text("Try a command name, category or shortcut."))
                    }
                }
                .onChange(of: query) { _, _ in
                    selectedIndex = 0
                    if let first = results.first { reader.scrollTo(first.id, anchor: .top) }
                }
                .onChange(of: selectedIndex) { _, _ in
                    if let selected { reader.scrollTo(selected.id) }
                }
            }

            Divider()
            HStack(spacing: 16) {
                Text("↑↓ Select")
                Text("↩ Run")
                Text("Esc Close")
                Spacer()
                Text("\(selected == nil ? 0 : selectedIndex + 1) of \(results.count)")
                    .monospacedDigit()
                    .accessibilityIdentifier("macpoly.commandPalette.position")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
        }
        .frame(width: 560, height: 420)
        .onAppear {
            searchFocused = true
            selectedIndex = 0
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.commandPalette.root")
    }

    private func commandRow(_ command: CommandDescriptor, index: Int, context: CommandContext) -> some View {
        let availability = editorState.geometryGroupAvailability(command.id) ?? editorState.preferences.commandRegistry.evaluateAvailability(commandID: command.id, context: context)
        let isSelected = index == selectedIndex
        return Button {
            selectedIndex = index
            run(command, context: context)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 8) {
                        Text(command.title)
                            .font(.body.weight(isSelected ? .semibold : .regular))
                        Text(command.category)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if let reason = availability.disabledReason {
                        Text(reason).font(.caption).foregroundStyle(.orange)
                    } else {
                        Text(command.tooltip).font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if let shortcut = editorState.preferences.keymap.shortcut(for: command.id) {
                    Text(shortcut.displayString)
                        .font(.caption.monospaced())
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 4))
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(isSelected ? Color.accentColor.opacity(0.16) : .clear, in: RoundedRectangle(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(!availability.isEnabled)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityIdentifier("macpoly.commandPalette.item.\(command.id)")
    }

    private func run(_ cmd: CommandDescriptor, context: CommandContext) {
        let avail = editorState.geometryGroupAvailability(cmd.id) ?? editorState.preferences.commandRegistry.evaluateAvailability(commandID: cmd.id, context: context)
        if case .disabled(let reason) = avail {
            editorState.reportTransientError(reason)
            return
        }
        dismiss()
        if !editorState.runGeometryGroupCommand(cmd.id) { editorState.executeCommand(id: cmd.id) }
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
                                    let shortcuts = cmd.id == "app.commandPalette"
                                        ? preferences.keymap.commandPaletteShortcuts
                                        : [preferences.keymap.shortcut(for: cmd.id)].compactMap { $0 }
                                    shortcutRow(cmd.title, shortcuts.isEmpty ? "—" : shortcuts.map(\.displayString).joined(separator: " / "))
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
