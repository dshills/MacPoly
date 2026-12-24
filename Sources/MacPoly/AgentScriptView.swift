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

    /// The allowed script that this one was changed from.
    @State private var earlier: (approval: ApprovedScript, changes: [ApprovedScripts.LineChange])?

    private var lines: Int { run.script.text.reduce(1) { $1.isNewline ? $0 + 1 : $0 } }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Run a script from \(agent.session.name)?").font(.system(size: 14, weight: .semibold))
                Text("\u{201C}\(run.script.label)\u{201D}").font(.system(size: 12.5)).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            if let earlier { changed(earlier.approval, earlier.changes) }
            TextStudioBuffer(text: .constant(run.script.text), language: ScriptDesk.Language(rawValue: run.script.language.rawValue)?.coloring, commands: commands,
                             help: "Read the script before you run it.", label: "Script from \(agent.session.name)", identifier: "macpoly.agent.script.source",
                             indents: true, isEditable: false)
                .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.10)))
                .frame(height: min(earlier == nil ? 320 : 220, max(90, CGFloat(lines) * 17 + 24)))
            HStack(alignment: .center, spacing: 12) {
                Text("\(run.script.language.title), \(lines == 1 ? "1 line" : "\(lines) lines"). It can change this project, but can\u{2019}t use your files or the internet. You can watch, stop it, and undo it in one step.")
                    .font(.system(size: 11.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }
            HStack(spacing: 10) {
                Spacer(minLength: 0)
                Button("Don\u{2019}t Run") { agent.answerScript(.no) }
                    .accessibilityIdentifier("macpoly.agent.script.decline")
                Button("Always Allow This Script") { agent.answerScript(.always) }
                    .disabled(!isReady || editor.hasActivePreview)
                    .help("Run it now, and from now on without asking until it changes. You can take this back in Settings, Agents.")
                    .accessibilityIdentifier("macpoly.agent.script.allow")
                Button("Run Once", systemImage: "play.fill") { agent.answerScript(.once) }
                    .buttonStyle(.studioPrimary)
                    .disabled(!isReady || editor.hasActivePreview)
                    .help(editor.hasActivePreview ? "Finish or cancel your current edit first" : "Run this script now, and ask again next time")
                    .accessibilityIdentifier("macpoly.agent.script.run")
            }
        }
        .padding(14)
        .frame(maxWidth: 680)
        .fixedSize(horizontal: false, vertical: true)
        .studioGlassPanel(cornerRadius: 16)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Script from \(agent.session.name)")
        .onAppear { earlier = agent.approvals.earlier(than: run.script) }
        .onAppear { AccessibilityNotification.Announcement("\(agent.session.name) asks to run a script").post() }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isReady = true
        }
    }

    private func changed(_ approval: ApprovedScript, _ changes: [ApprovedScripts.LineChange]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(changes.isEmpty ? "You allowed this script on \(approval.allowed.formatted(date: .abbreviated, time: .omitted)). It stopped early, or what scripts may do has changed since, so MacPoly asks again."
                                  : "Changed since you allowed it on \(approval.allowed.formatted(date: .abbreviated, time: .omitted))",
                  systemImage: changes.isEmpty ? "arrow.counterclockwise" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !changes.isEmpty {
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 2) {
                        ForEach(changes) { change in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(change.isAdded ? "+" : "\u{2212}") \(change.line)").foregroundStyle(change.isAdded ? .green : .red).frame(width: 44, alignment: .trailing)
                                Text(change.text.isEmpty ? "(empty line)" : change.shown).strikethrough(!change.isAdded).foregroundStyle(change.isAdded ? .primary : .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(change.isAdded ? "Added" : "Removed") line \(change.line): \(change.text)")
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: min(120, CGFloat(changes.count) * 18 + 6))
            }
        }
        .padding(10)
        .background(.orange.opacity(0.10), in: shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.agent.script.changes")
    }
}
