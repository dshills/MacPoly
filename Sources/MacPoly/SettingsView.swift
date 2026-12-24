import AppKit
import Observation
import SwiftUI
import PolyCore
import PolyMCP

// MARK: - Settings Tab Selection

public enum SettingsTab: String, Hashable, Sendable {
    case general
    case keymap
    case accessibilityDiagnostics
    case mcp
}

@MainActor
@Observable
public final class SettingsNavigationState {
    public var selectedTab: SettingsTab

    public init(selectedTab: SettingsTab = .general) {
        self.selectedTab = selectedTab
    }
}

// MARK: - Standard macOS Settings Window (PLAT-02 / UI-02)

public struct SettingsView: View {
    @Bindable var preferences: UserPreferences
    @Bindable var navigationState: SettingsNavigationState
    @Bindable var mcpBridge: LiveMCPBridgeCoordinator

    @State private var searchQuery: String = ""
    @State private var editingCommandID: String?
    @State private var keyInputText: String = ""
    @State private var useCommandMod: Bool = false
    @State private var useShiftMod: Bool = false
    @State private var useOptionMod: Bool = false
    @State private var useControlMod: Bool = false
    @State private var keymapError: String?

    public init(
        preferences: UserPreferences = .shared,
        navigationState: SettingsNavigationState = SettingsNavigationState(),
        mcpBridge: LiveMCPBridgeCoordinator = .shared
    ) {
        self.preferences = preferences
        self.navigationState = navigationState
        self.mcpBridge = mcpBridge
    }

    public var body: some View {
        TabView(selection: $navigationState.selectedTab) {
            generalTab
                .tabItem { Label("General", systemImage: "gearshape") }
                .tag(SettingsTab.general)
            keymapTab
                .tabItem { Label("Keymap", systemImage: "keyboard") }
                .tag(SettingsTab.keymap)
            accessibilityDiagnosticsTab
                .tabItem { Label("Accessibility & Diagnostics", systemImage: "accessibility") }
                .tag(SettingsTab.accessibilityDiagnostics)
            AgentSettingsView(preferences: preferences, bridge: mcpBridge)
                .tabItem { Label("Agents", systemImage: "sparkles") }
                .tag(SettingsTab.mcp)
        }
        .frame(width: 620, height: 480)
        .padding(12)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.settings.root")
    }

    private var generalTab: some View {
        Form {
            Picker("Workspace Theme", selection: $preferences.appearance) {
                ForEach(StudioAppearance.allCases, id: \.self) { theme in
                    Text(theme.title).tag(theme)
                }
            }
            .help("Changes the editor colors across all windows. Scene and render colors stay unchanged.")
            .accessibilityIdentifier("macpoly.settings.appearance")

            Picker("Default Display Unit", selection: $preferences.defaultDisplayUnit) {
                ForEach(LengthUnit.allCases, id: \.self) { unit in
                    Text("\(unit.rawValue.capitalized) (\(unit.symbol))").tag(unit)
                }
            }
            .accessibilityIdentifier("macpoly.settings.defaultUnit")

            Section("Document Windows & Tabs") {
                Picker("Open Documents In", selection: $preferences.openDocumentsInTabs) {
                    Text("Tabs (Default)").tag(true)
                    Text("Separate Windows").tag(false)
                }
                .pickerStyle(.segmented)
                Text("You can always use File → New Tab (⌘T), File → New Window (⌥⌘N), or Window → Move Tab to New Window at any time.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Workspace Layout") {
                Toggle("Show Scene Tree Sidebar by Default", isOn: $preferences.showLeftSidebar)
                Toggle("Show Inspector Sidebar by Default", isOn: $preferences.showInspector)
                Toggle("Show Timeline Drawer by Default", isOn: $preferences.showTimeline)
                Button("Reset Workspace Layout to Defaults") {
                    preferences.resetLayoutToDefaults()
                }
            }
        }
        .formStyle(.grouped)
    }

    private var keymapTab: some View {
        let commands = preferences.commandRegistry.search(query: searchQuery)

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                TextField("Filter commands…", text: $searchQuery)
                    .textFieldStyle(.roundedBorder)
                Button("Reset Keymap to Defaults") {
                    preferences.resetKeymapToDefaults()
                    keymapError = nil
                }
                .accessibilityIdentifier("macpoly.settings.resetKeymap")
            }

            if let err = keymapError {
                Label(err, systemImage: "exclamationmark.triangle.fill")
                    .font(.caption)
                    .foregroundStyle(.red)
                    .accessibilityIdentifier("macpoly.settings.keymapError")
            }

            List(commands, id: \.id) { cmd in
                let bound = preferences.keymap.shortcut(for: cmd.id)
                VStack(alignment: .leading, spacing: 4) {
                    HStack {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(cmd.title).font(.callout.weight(.medium))
                            Text("\(cmd.category) · Scope: \(cmd.scope.rawValue)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text(bound?.displayString ?? "Unbound")
                            .font(.caption.monospaced())
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color.secondary.opacity(0.16), in: RoundedRectangle(cornerRadius: 4))
                        Button("Rebind") {
                            editingCommandID = cmd.id
                            keyInputText = bound?.key ?? ""
                            useCommandMod = bound?.modifiers.contains(.command) ?? false
                            useShiftMod = bound?.modifiers.contains(.shift) ?? false
                            useOptionMod = bound?.modifiers.contains(.option) ?? false
                            useControlMod = bound?.modifiers.contains(.control) ?? false
                            keymapError = nil
                        }
                        .controlSize(.small)
                    }

                    if editingCommandID == cmd.id {
                        HStack(spacing: 6) {
                            TextField("Key (e.g. g, f, tab)", text: $keyInputText)
                                .textFieldStyle(.roundedBorder)
                                .frame(width: 90)
                            Toggle("⌘", isOn: $useCommandMod).toggleStyle(.button).controlSize(.mini)
                            Toggle("⇧", isOn: $useShiftMod).toggleStyle(.button).controlSize(.mini)
                            Toggle("⌥", isOn: $useOptionMod).toggleStyle(.button).controlSize(.mini)
                            Toggle("⌃", isOn: $useControlMod).toggleStyle(.button).controlSize(.mini)
                            Spacer()
                            Button("Save") {
                                applyRebind(for: cmd)
                            }
                            .buttonStyle(.studioPrimary)
                            .controlSize(.small)
                            Button("Cancel") {
                                editingCommandID = nil
                            }
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .listStyle(.bordered)
        }
    }

    private func applyRebind(for cmd: CommandDescriptor) {
        let trimmed = keyInputText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let shortcut: KeyShortcut?
        if trimmed.isEmpty {
            shortcut = nil
        } else {
            var mods: KeyModifiers = []
            if useCommandMod { mods.insert(.command) }
            if useShiftMod { mods.insert(.shift) }
            if useOptionMod { mods.insert(.option) }
            if useControlMod { mods.insert(.control) }
            shortcut = KeyShortcut(key: trimmed, modifiers: mods)
        }

        do {
            try preferences.bindShortcut(commandID: cmd.id, shortcut: shortcut, scope: cmd.scope)
            keymapError = nil
            editingCommandID = nil
        } catch {
            keymapError = error.localizedDescription
        }
    }

    private var accessibilityDiagnosticsTab: some View {
        Form {
            Section("Visual Accessibility (UI-03)") {
                Toggle("High-Contrast Viewport Overlays & Outlines", isOn: $preferences.highContrastOverlays)
                Toggle("Reduce Motion in Studio Transitions", isOn: $preferences.reduceMotionOverride)
                Text("MacPoly automatically respects macOS System Settings for Increase Contrast, Differentiate Without Color, and Reduce Motion.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Section("Local Telemetry & Diagnostics (ARCH-03)") {
                Toggle("Show Opt-In Local Diagnostics Panel", isOn: $preferences.showDiagnosticsPanel)
                Text("Displays peak memory, cache hits/misses, frame time, triangle count, and last evaluation time. No telemetry ever leaves this Mac.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .formStyle(.grouped)
    }
}
