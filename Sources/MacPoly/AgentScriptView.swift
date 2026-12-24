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

    init(agent: LiveAgent, run: AgentScriptRun, editor: DocumentEditorState) {
        (self.agent, self.run, self.editor) = (agent, run, editor)
        // Known before the text is drawn, so the marks are there from the start.
        _lookAlikes = State(initialValue: LookAlike.all(in: run.script.text))
        _earlier = State(initialValue: agent.approvals.earlier(than: run.script))
    }

    /// The allowed script that this one was changed from.
    @State private var earlier: (approval: ApprovedScript, changes: [ApprovedScripts.LineChange], endings: Bool)?

    @State private var lookAlikes: [LookAlike] = []

    private var lines: Int { run.script.text.reduce(1) { $1.isNewline ? $0 + 1 : $0 } }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 9, style: .continuous) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Run a script from \(agent.session.name)?").font(.system(size: 14, weight: .semibold))
                Text("\u{201C}\(run.script.label)\u{201D}").font(.system(size: 12.5)).lineLimit(2)
            }
            .accessibilityElement(children: .combine)
            if let earlier { changed(earlier.approval, earlier.changes, endings: earlier.endings) }
            TextStudioBuffer(text: .constant(run.script.text), language: ScriptDesk.Language(rawValue: run.script.language.rawValue)?.coloring, commands: commands,
                             help: "Read the script before you run it.", label: "Script from \(agent.session.name)", identifier: "macpoly.agent.script.source",
                             indents: true, isEditable: false, marks: lookAlikes.map(\.range))
                .clipShape(shape).overlay(shape.strokeBorder(.primary.opacity(0.10)))
                .frame(height: min(earlier == nil ? 320 : 220, max(90, CGFloat(lines) * 17 + 24)))
            if let first = lookAlikes.first {
                Label("Line \(first.line): \u{201C}\(first.name)\u{201D} contains a \(first.alphabet) \u{201C}\(first.letter)\u{201D}, which can pass for another letter."
                      + (lookAlikes.count > 1 ? " \(lookAlikes.count - 1) more \(lookAlikes.count == 2 ? "name is" : "names are") marked." : ""), systemImage: "character.magnify")
                    .font(.system(size: 12)).fixedSize(horizontal: false, vertical: true)
                    .accessibilityIdentifier("macpoly.agent.script.lookAlikes")
            }
            wants
            HStack(alignment: .center, spacing: 12) {
                Text("\(run.script.language.title), \(lines == 1 ? "1 line" : "\(lines) lines"). It gets nothing else, and can\u{2019}t use your files or the internet. You can watch, stop it, and undo it in one step.")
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
        .onAppear { AccessibilityNotification.Announcement("\(agent.session.name) asks to run a script").post() }
        .task {
            try? await Task.sleep(for: .milliseconds(700))
            isReady = true
        }
    }

    /// The list a yes covers, with the line that needs each part.
    private var wants: some View {
        let needs = run.script.needs.list, before = earlier.flatMap(\.approval.permissions)
        return VStack(alignment: .leading, spacing: 5) {
            Text(needs.isEmpty ? "It doesn\u{2019}t ask to look at or change anything in this project." : "It asks to").font(.system(size: 12, weight: .semibold))
            Grid(alignment: .leadingFirstTextBaseline, horizontalSpacing: 24, verticalSpacing: 4) {
                ForEach(Array(stride(from: 0, to: needs.count, by: 2)), id: \.self) { start in
                    GridRow {
                        ForEach(needs[start..<min(start + 2, needs.count)], id: \.permission) { need in
                            let isNew = before.map { !$0.contains(need.permission) } ?? false
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                Text(need.words)
                                Text("line \(need.line)").foregroundStyle(.secondary)
                                if isNew { Text("New").fontWeight(.semibold).foregroundStyle(.orange) }
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(need.words), line \(need.line)\(isNew ? ", new" : "")")
                        }
                    }
                }
            }
            .font(.system(size: 12))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.agent.script.wants")
    }

    /// Why a script that did not change needs another yes.
    private func again(_ approval: ApprovedScript, _ day: String) -> String {
        guard let known = approval.permissions else { return "You allowed this script on \(day). MacPoly now shows what a script asks for, so it asks you once more." }
        return Set(known).isSuperset(of: run.script.needs.permissions)
            ? "You allowed this script on \(day). It stopped early, or what scripts may do has changed since, so MacPoly asks again."
            : "You allowed this script on \(day). MacPoly now finds more that it asks for, so it asks again."
    }

    /// The line with its difference picked out.
    private func words(_ change: ApprovedScripts.LineChange) -> AttributedString {
        guard !change.text.isEmpty else { return AttributedString("(empty line)") }
        let pieces = change.pieces
        var middle = AttributedString(pieces.changed)
        middle.backgroundColor = (change.isAdded ? Color.green : .red).opacity(0.28)
        if !change.isAdded { middle.strikethroughStyle = .single }
        return AttributedString(pieces.before) + middle + AttributedString(pieces.after)
    }

    private func changed(_ approval: ApprovedScript, _ changes: [ApprovedScripts.LineChange], endings: Bool) -> some View {
        let day = approval.allowed.formatted(date: .abbreviated, time: .omitted), isSame = changes.isEmpty && !endings
        return VStack(alignment: .leading, spacing: 6) {
            Label(isSame ? again(approval, day)
                  : changes.isEmpty ? "Only the line endings changed since you allowed it on \(day)"
                  : "Changed since you allowed it on \(day)" + (endings ? ". The line endings changed, too." : ""),
                  systemImage: isSame ? "arrow.counterclockwise" : "exclamationmark.triangle.fill")
                .font(.system(size: 12, weight: .semibold))
                .fixedSize(horizontal: false, vertical: true)
            if !changes.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 2) {
                        ForEach(changes.prefix(200)) { change in
                            HStack(alignment: .firstTextBaseline, spacing: 8) {
                                Text("\(change.isAdded ? "+" : "\u{2212}") \(change.line)").foregroundStyle(change.isAdded ? .green : .red).frame(width: 44, alignment: .trailing)
                                Text(words(change)).foregroundStyle(change.isAdded ? .primary : .secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            .accessibilityElement(children: .ignore)
                            .accessibilityLabel("\(change.isAdded ? "Added" : "Removed") line \(change.line): \(change.text)")
                        }
                    }
                    .font(.system(size: 12, design: .monospaced))
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(maxHeight: 150)
                .fixedSize(horizontal: false, vertical: true)
                if changes.count > 200 { Text("\(changes.count - 200) more lines differ.").font(.system(size: 11.5)).foregroundStyle(.secondary) }
            }
        }
        .padding(10)
        .background(.orange.opacity(0.10), in: shape)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.agent.script.changes")
    }
}
