import PolyCore
import PolyMCP
import SwiftUI

/// An agent's script and the question whether to run it. Only these buttons answer, and no key does by accident.
struct AgentScriptQuestion: View {
    @Bindable var agent: LiveAgent
    let run: AgentScriptRun
    let editor: DocumentEditorState
    @State private var commands = TextStudioCommands()
    /// A click meant for the canvas must not run a script that has just appeared.
    @State private var isReady = false

    private var lines: Int { run.script.text.reduce(1) { $1.isNewline ? $0 + 1 : $0 } }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Run a script from \(agent.session.name)?").font(.system(size: 14, weight: .semibold))
                Text("\u{201C}\(run.script.label)\u{201D}").font(.system(size: 12.5)).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            TextStudioBuffer(text: .constant(run.script.text), language: ScriptDesk.Language(rawValue: run.script.language.rawValue)?.coloring, commands: commands,
                             help: "Read the script before you run it.", label: "Script from \(agent.session.name)", identifier: "macpoly.agent.script.source",
                             indents: true, isEditable: false)
                .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.10)))
                .frame(height: min(320, max(90, CGFloat(lines) * 17 + 24)))
            HStack(alignment: .center, spacing: 12) {
                Text("\(run.script.language.title), \(lines == 1 ? "1 line" : "\(lines) lines"). It can change this project, but can\u{2019}t use your files or the internet. You can watch, stop it, and undo it in one step.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 8)
                Button("Don\u{2019}t Run") { agent.answerScript(false) }
                    .accessibilityIdentifier("macpoly.agent.script.decline")
                Button("Run", systemImage: "play.fill") { agent.answerScript(true) }
                    .buttonStyle(.studioPrimary)
                    .disabled(!isReady || editor.hasActivePreview)
                    .help(editor.hasActivePreview ? "Finish or cancel your current edit first" : "Run this script once")
                    .accessibilityIdentifier("macpoly.agent.script.run")
            }
        }
        .padding(14)
        .frame(maxWidth: 680)
        .fixedSize(horizontal: false, vertical: true)
        .studioGlassPanel(cornerRadius: 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Script from \(agent.session.name)")
        .onAppear { AccessibilityNotification.Announcement("\(agent.session.name) asks to run a script").post() }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isReady = true
        }
    }
}
