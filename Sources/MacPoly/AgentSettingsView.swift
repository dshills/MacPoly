import AppKit
import PolyCore
import PolyAutomation
import PolyMCP
import SwiftUI

/// Settings, Agents: turn agents on, connect one, and see who is connected.
struct AgentSettingsView: View {
    let preferences: UserPreferences
    let bridge: LiveMCPBridgeCoordinator
    /// Tests show a home folder of their own.
    var home = FileManager.default.homeDirectoryForCurrentUser
    @State private var asking: AgentApp?
    @State private var note: String?
    @State private var problem: String?
    @State private var changes = 0

    private var approvals: ApprovedScripts { LiveAgents.approvals }
    private var helper: String { LiveMCPBridgeCoordinator.resolvedCLIBinaryPath() }

    var body: some View {
        Form {
            Section {
                Toggle("Let agents build in MacPoly", isOn: Binding(
                    get: { preferences.mcpBridgeEnabled },
                    set: { bridge.setEnabled($0, preferences: preferences) }
                ))
                .accessibilityIdentifier("macpoly.settings.mcpToggle")
                ForEach(LiveAgents.shared.all) { agent in
                    LabeledContent(agent.session.name, value: agent.document?.displayName ?? "Connected")
                }
                Toggle("Let agents run scripts", isOn: Binding(
                    get: { preferences.agentScripts },
                    set: { on in
                        preferences.agentScripts = on
                        if !on { for agent in LiveAgents.shared.all { agent.stopScript() } }
                    }
                ))
                .disabled(!preferences.mcpBridgeEnabled)
                .accessibilityIdentifier("macpoly.settings.agentScripts")
                if let error = bridge.lastError {
                    Label(error, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                }
            } footer: {
                Text("Only programs you run on this Mac can connect. You can pause an agent or take over at any time. MacPoly shows you every script and asks before it runs, unless you allowed exactly that script. Scripts can\u{2019}t use your files or the internet.")
            }

            if !approvals.all.isEmpty {
                Section {
                    ForEach(approvals.all) { script in
                        DisclosureGroup {
                            if let permissions = script.permissions, !permissions.isEmpty {
                                Text("It may \(permissions.map(ScriptNeeds.words).formatted(.list(type: .and))).").font(.system(size: 12))
                            } else {
                                Text(script.permissions == nil ? "MacPoly asks once more, to show you what it wants to do." : "It may not look at or change anything in a project.").font(.system(size: 12))
                            }
                            ScrollView {
                                Text(script.text).font(.system(size: 11.5, design: .monospaced)).textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .frame(maxHeight: 180)
                        } label: {
                            LabeledContent {
                                Button("Remove") { approvals.remove(script.id) }
                                    .help("Ask again the next time an agent sends this script")
                                    .accessibilityLabel("Remove \(script.label)")
                            } label: {
                                Text(script.label)
                                Text("\(script.language.title) from \(script.agent), allowed \(script.allowed.formatted(date: .abbreviated, time: .omitted))")
                            }
                        }
                    }
                    if approvals.all.count > 1 {
                        Button("Remove All") { approvals.removeAll() }.accessibilityIdentifier("macpoly.settings.scripts.removeAll")
                    }
                } header: {
                    Text("Scripts You Allowed")
                } footer: {
                    Text("These run without asking, for any agent, until they change. They stay on this Mac and are never saved in a project.")
                }
                .accessibilityIdentifier("macpoly.settings.scripts")
            }

            Section {
                ForEach(AgentApp.allCases) { row($0).id("\($0.id)\(changes)") }
            } header: {
                Text("Connect an Agent")
            } footer: {
                if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle.fill").foregroundStyle(.red)
                } else {
                    Text(note ?? "Then ask it for something, such as \u{201C}Build me a small cabin at sunset in MacPoly.\u{201D} MacPoly opens by itself.")
                }
            }
        }
        .formStyle(.grouped)
        .accessibilityIdentifier("macpoly.settings.mcpTab")
        .confirmationDialog("Connect \(asking?.name ?? "")?", isPresented: Binding(get: { asking != nil }, set: { if !$0 { asking = nil } }),
                            presenting: asking) { agent in
            Button("Connect") { connect(agent) }
            Button("Cancel", role: .cancel) {}
        } message: { agent in
            if case .file(let file) = agent.way(helper: helper, home: home) {
                Text("MacPoly adds itself to \(agent.name)'s settings in \((file.path as NSString).abbreviatingWithTildeInPath). Your other settings stay, and a copy of the old file is kept beside it.")
            }
        }
    }

    private func row(_ agent: AgentApp) -> some View {
        LabeledContent {
            switch agent.way(helper: helper, home: home) {
            case .command(let line):
                Button("Copy Command") { copy(line, "Paste the command in Terminal and press Return. Then start \(agent.name) again.") }
            case .link(let link):
                Button("Add in \(agent.name)") {
                    if NSWorkspace.shared.open(link) { say("\(agent.name) asks you to confirm.") } else { fail("\(agent.name) is not installed on this Mac.") }
                }
            case .file(let file):
                if AgentSetup.isConnected(file, helper: helper) {
                    Label("Connected", systemImage: "checkmark").foregroundStyle(.secondary)
                } else {
                    Button("Connect…") { asking = agent }
                }
            case .text(let text):
                Button("Copy Settings") { copy(text, "Paste the settings where your agent lists its MCP servers.") }
            }
        } label: {
            Text(agent.name)
        }
        .accessibilityIdentifier("macpoly.settings.agent.\(agent.id)")
    }

    private func connect(_ agent: AgentApp) {
        guard case .file(let file) = agent.way(helper: helper, home: home) else { return }
        do {
            try AgentSetup.connect(file, helper: helper)
            changes += 1
            say("Connected. Quit and reopen \(agent.name) to start.")
        } catch { fail(error.localizedDescription) }
    }

    private func copy(_ text: String, _ next: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        say("Copied. \(next)")
    }
    private func say(_ text: String) { (note, problem) = (text, nil) }
    private func fail(_ text: String) { problem = text }
}
