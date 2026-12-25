import SwiftUI
import PolyMCP

/// The caption under the canvas while an agent is connected: who is building, what is happening, and how to step in.
struct LiveAgentCaption: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioColors) private var colors
    @Bindable var agent: LiveAgent
    let editor: DocumentEditorState
    @State private var showsSteps = true

    private var session: AgentSession { agent.session }
    /// The smoke that this agent bakes, also after its call has ended.
    private var bake: String? {
        guard editor.volumes.starter.isAgent(agent), let id = editor.volumes.running else { return nil }
        return editor.snapshot.objects[id]?.name ?? "smoke"
    }

    var body: some View {
        VStack(spacing: 10) {
            if let run = agent.script, agent.asksAboutScript {
                AgentScriptQuestion(agent: agent, run: run, editor: editor)
                    .id(ObjectIdentifier(run))
                    .padding(.horizontal, 16)
                    .transition(.opacity.combined(with: .move(edge: .bottom)))
            }
            caption
        }
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: agent.asksAboutScript)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 10) {
            if showsSteps, !agent.asksAboutScript, !session.steps.isEmpty { AgentStepList(steps: session.steps) }
            HStack(spacing: 12) {
                AgentPulse(isBusy: (session.current != nil || agent.runsScript || bake != nil) && session.control.agentMayBuild)
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    Text(detail).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1)
                        .contentTransition(.opacity)
                }
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier("macpoly.agent.status")
                Spacer(minLength: 16)
                if let bake {
                    Button("Stop Bake", systemImage: "stop.fill") { editor.volumes.cancel() }
                        .labelStyle(.iconOnly)
                        .help("Stop baking \(bake). Nothing changes")
                        .accessibilityIdentifier("macpoly.agent.stopBake")
                }
                if agent.isQuiet {
                    Toggle("Follow", systemImage: "viewfinder", isOn: $agent.follows)
                        .toggleStyle(.button).labelStyle(.iconOnly)
                        .help("Keep the whole scene in view as it grows")
                        .onChange(of: agent.follows) { if agent.follows { agent.followWork() } }
                        .accessibilityIdentifier("macpoly.agent.follow")
                }
                if !session.steps.isEmpty {
                    Toggle("Steps", systemImage: "list.bullet", isOn: $showsSteps)
                        .toggleStyle(.button).labelStyle(.iconOnly)
                        .help("Show what \(session.name) did")
                        .accessibilityIdentifier("macpoly.agent.steps")
                }
                // The words give way in a narrow window, and never the buttons.
                buttons.lineLimit(1).fixedSize()
            }
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .frame(maxWidth: agent.runsScript ? 720 : 620)
        .fixedSize(horizontal: false, vertical: true)
        .studioGlassPanel(cornerRadius: 16)
        .padding(.horizontal, 16).padding(.bottom, agent.isQuiet ? 16 : 58)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.steps.last)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: session.control)
        .animation(reduceMotion ? nil : .smooth(duration: 0.3), value: showsSteps)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Agent")
        .onChange(of: session.control) { AccessibilityNotification.Announcement(title).post() }
    }

    private var title: String {
        if agent.runsScript, session.control.agentMayBuild { return "\(session.name)\u{2019}s script is running" }
        return controlTitle
    }

    private var controlTitle: String {
        switch session.control {
        case .watching: "\(session.name) is building"
        case .together: "You and \(session.name)"
        case .paused: "\(session.name) is paused"
        case .yours: "You're editing"
        }
    }

    private var detail: String {
        if agent.asksAboutScript { return "Waiting for your answer" }
        if let run = agent.script, agent.runsScript { return run.isApproved ? "You allowed this script: \(run.script.label)" : run.script.label }
        if let bake {
            if editor.volumes.isHeld { return "\(bake) is baked and waits until \(session.name) goes on" }
            return "Baking \(bake), \(Int(((editor.volumes.progress ?? 0) * 100).rounded()))%"
        }
        return controlDetail
    }

    private var controlDetail: String {
        switch session.control {
        case .watching, .together: session.current?.text ?? (session.steps.isEmpty ? "Ready when you ask for something" : showsSteps ? "Waiting for the next step" : session.steps.last!.line)
        case .paused: agent.isWaiting ? "Waiting to go on" : "Nothing changes until you resume"
        case .yours: agent.isWaiting ? "\(session.name) is waiting for you to hand back" : "Hand back when you're ready"
        }
    }

    @ViewBuilder private var buttons: some View {
        if agent.runsScript {
            Button("Stop", systemImage: "stop.fill") { agent.stopScript() }
                .help("End the script and leave the project as it was")
                .accessibilityIdentifier("macpoly.agent.script.stop")
        }
        switch session.control {
        case .watching, .together:
            Button("Pause", systemImage: "pause.fill") { agent.pause() }
                .help("Stop \(session.name) before its next change")
                .accessibilityIdentifier("macpoly.agent.pause")
            if session.control == .watching || agent.runsScript {
                Button("Take Over", systemImage: "hand.raised.fill") { agent.takeOver() }
                    .buttonStyle(.studioPrimary)
                    .help("Edit by hand while \(session.name) waits")
                    .accessibilityIdentifier("macpoly.agent.takeOver")
            }
        case .paused:
            Button("Take Over", systemImage: "hand.raised.fill") { agent.takeOver() }
                .accessibilityIdentifier("macpoly.agent.takeOver")
            Button("Resume", systemImage: "play.fill") { agent.handBack() }
                .buttonStyle(.studioPrimary)
                .accessibilityIdentifier("macpoly.agent.resume")
        case .yours:
            if session.returnsTo == .watching {
                Button("Build Together") { agent.buildTogether() }
                    .help("\(session.name) goes on while you edit too")
                    .accessibilityIdentifier("macpoly.agent.together")
            }
            Button("Hand Back", systemImage: "arrow.uturn.forward") { agent.handBack() }
                .buttonStyle(.studioPrimary)
                .disabled(editor.hasActivePreview)
                .help(editor.hasActivePreview ? "Finish or cancel your current edit first" : "Let \(session.name) go on from here")
                .accessibilityIdentifier("macpoly.agent.handBack")
        }
    }
}

/// The last few steps, newest at the bottom, with the agent's own words set apart from what MacPoly saw it do.
private struct AgentStepList: View {
    let steps: [AgentStep]

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(steps.suffix(4)) { step in
                HStack(spacing: 8) {
                    Image(systemName: step.isRemark ? "quote.opening" : step.state == .failed ? "exclamationmark.circle" : step.state == .stopped ? "stop.circle" : "checkmark")
                        .font(.system(size: 9.5, weight: .semibold)).foregroundStyle(.secondary).frame(width: 14)
                    Text(step.line).font(step.isRemark ? .system(size: 12).italic() : .system(size: 12)).lineLimit(2)
                }
                .foregroundStyle(step.id == steps.last?.id ? .primary : .secondary)
                .transition(.opacity.combined(with: .move(edge: .bottom)))
                .accessibilityElement(children: .combine)
                .accessibilityLabel(step.state == .failed ? "Did not work: \(step.text)" : step.line)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .clipped()
        .accessibilityIdentifier("macpoly.agent.stepList")
    }
}

private struct AgentPulse: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.studioColors) private var colors
    let isBusy: Bool

    var body: some View {
        Image(systemName: "sparkles")
            .font(.system(size: 15, weight: .medium))
            .foregroundStyle(isBusy ? AnyShapeStyle(colors.accent) : AnyShapeStyle(.secondary))
            .symbolEffect(.pulse, isActive: isBusy && !reduceMotion)
            .frame(width: 22)
            .accessibilityHidden(true)
    }
}
