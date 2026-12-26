import AppKit
import SwiftUI
import PolyCore
import PolyEvaluation
import PolyJobs

/// The line at the bottom of the window: what is selected, what to do next, and how the scene is doing.
struct StudioGuideBar: View {
    @Bindable var editor: DocumentEditorState
    @Bindable var chrome: StudioChrome
    let jobs: RenderJobManager
    @Environment(\.studioColors) private var colors

    private var guide: StudioGuide {
        var now = StudioGuide.Situation()
        now.workspace = editor.workspace
        now.mode = editor.selection.mode
        now.domain = editor.selection.domain
        now.componentCount = editor.selection.totalComponentCount
        now.sceneIsEmpty = editor.snapshot.objects.isEmpty
        now.toolPreview = editor.modalSession?.title
        if case .volumeMesh(let session) = editor.modalSession {
            now.toolDrag = session.makesFog ? "Drag sideways to set how soft it is" : "Drag sideways to set how much to keep"
        }
        if case .tool(let tool, _, _) = editor.modalSession {
            now.toolTakesValue = editor.meshToolField != nil
            now.toolHasChoices = !tool.parameters.isEmpty
        }
        now.drawsLocks = editor.hairDraw.owns(editor)
        now.shapesLocks = editor.hairShape.owns(editor) ? editor.hairShape.chosen != nil : nil
        now.sculptOutline = editor.sculptTool.owns(editor) ? editor.sculptTool.gesture?.result : nil
        now.knifePoints = editor.knife.owns(editor) ? editor.knife.pointCount : nil
        now.canAttach = editor.boneAttach.couldAttach(editor)
        now.frame = editor.currentFrame
        if editor.boneAttach.hasMoments(editor) {
            now.isHeld = editor.boneAttach.shownObject(editor).map { editor.boneAttach.holder(of: $0.object.id, editor) != nil }
        }
        if editor.boneAttach.owns(editor) {
            let names = editor.boneAttach.names(editor)
            if editor.boneAttach.choosesTarget { now.followerNames = names } else { now.boneFor = names }
        }
        if editor.rig.owns(editor) {
            now.rig = switch editor.rig.stage {
            case .pose: .pose(bones: editor.rig.bones.count)
            case .weights: .weights(gradient: editor.rig.weights.brush == .gradient)
            case .area: .area(gradient: editor.rig.weights.brush == .gradient)
            case .human: .human
            case nil: nil
            }
        }
        now.shapeKey = editor.shapes.shapedKey(editor)?.name
        now.hasFaceSliders = !editor.shapes.shown(editor).isEmpty
        if editor.curve.pieces.isActive {
            now.curve = .pieces(name: editor.curve.pieces.piece?.name ?? "line", holding: editor.curve.pieces.isHolding)
        } else if editor.curve.draw.isActive {
            now.curve = .drawing(points: editor.curve.draw.pointCount, freehand: editor.curve.draw.settings.mode == .freehand)
        } else if editor.curve.isAdjusting {
            now.curve = .adjusting
        } else if editor.curve.owns(editor) { now.curve = .editing(editor.curves.situation(editor)) }
        now.viewingCamera = editor.viewedCameraID.flatMap { editor.snapshot.objects[$0]?.name }
        now.movesCamera = editor.viewedCameraID.flatMap { editor.snapshot.objects[$0]?.kind.cameraData?.lockedToView } ?? false
        now.isPainting = editor.isTexturePaintModeEnabled
        now.isUnwrapping = chrome.surfaceTask == .unwrap
        now.tool = editor.activeGizmoToolDisplayName
        now.shortcut = { editor.shortcut($0) }
        now.physicsRun = editor.physics.state.runTitle.map { $0 == "Try Again" ? "Simulate" : $0 }
        now.hasPhysics = editor.activeObject?.physics != nil
        if let id = editor.activeVolume?.id, !editor.volumes.isRunning {
            now.hasVolumeOffer = editor.volumes.offer(of: id, in: editor.snapshot) != nil
            now.volumeRun = editor.volumes.state(of: id, in: editor.snapshot)?.bakeTitle.map { $0 == "Try Again" ? "Bake" : $0 }
        }
        now.canPin = editor.activeObject?.physics?.isDeformable == true
        if let object = editor.activeObject, !editor.selection.selectedObjectIDs.isEmpty {
            now.subject = switch object.kind {
            case .mesh: editor.curves.active(editor) == nil ? .mesh : .curve
            case .camera: .camera
            case .light: .light
            case .empty where object.forceField != nil: .force(turns: object.forceField?.kind.turning != nil)
            default: object.volume.map { $0.needsBake ? .smoke : .fog } ?? .other
            }
        }
        if let picture = editor.references.selected(in: editor) { now.subject = picture.isLocked ? .lockedPicture : .picture }
        if let joint = editor.physicsCanvas.selected(in: editor) { now.subject = joint.hasTwoEnds ? .spring : .joint }
        if editor.effectsCanvas.isChoosingPoint(in: editor) { now.breaking = editor.activeObject?.name }
        return StudioGuide(now)
    }

    var body: some View {
        let _ = RefreshCount.add("guide")
        HStack(spacing: 14) {
            Text(editor.selectionSummaryText)
                .font(.system(size: 12, weight: .semibold))
                .lineLimit(1)
                .accessibilityIdentifier("macpoly.status.selection")
            StudioHairlineDivider(length: 16)
            next.layoutPriority(-1)
            Spacer(minLength: 8)
            state
        }
        .padding(.horizontal, 14)
        .frame(height: AppleStudioMetrics.statusHeight)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.status.strip")
        .task(id: editor.snapshot.revision) {
            editor.physics.refresh(from: editor)
            editor.volumes.refresh(from: editor)
            editor.effects.follow(editor)
        }
    }

    @ViewBuilder private var next: some View {
        if let message = editor.statusBannerMessage {
            HStack(spacing: 7) {
                Image(systemName: "info.circle.fill").foregroundStyle(colors.accent)
                Text(message).font(.system(size: 12)).lineLimit(1).help(message)
                    .accessibilityIdentifier("macpoly.status.message")
                if let offer = editor.statusBannerOffer, offer.message == message {
                    Button(offer.title) { offer.act(editor) }
                        .controlSize(.small).fixedSize().help(offer.help)
                        .accessibilityIdentifier("macpoly.status.offer")
                }
            }
        } else {
            HStack(spacing: 14) {
                ForEach(Array(guide.steps.enumerated()), id: \.offset) { _, step in
                    if let command = step.command {
                        Button { editor.executeCommand(id: command) } label: { content(step) }
                            .buttonStyle(.plain).help("\(step.text)")
                    } else { content(step) }
                }
            }
            .lineLimit(1)
        }
    }

    private func content(_ step: StudioGuide.Step) -> some View {
        HStack(spacing: 5) {
            if let key = step.key { StudioKeycap(key) }
            Text(step.text).font(.system(size: 12)).foregroundStyle(step.command == nil ? .secondary : .primary)
        }
        .contentShape(Rectangle())
    }

    @ViewBuilder private var state: some View {
        if editor.isTurntableActive {
            Button("Stop Turning", systemImage: "stop.circle") { editor.stopTurntable() }
                .controlSize(.small).accessibilityIdentifier("macpoly.status.turntableBadge")
        }
        if let job = jobs.primaryActiveJob {
            HStack(spacing: 8) {
                ProgressView(value: job.fractionCompleted).frame(width: 80).controlSize(.small)
                if let notice = jobs.resetNotices[job.id], notice.isShown {
                    Text("Continuing after a graphics reset").help(notice.text)
                } else {
                    Text("Rendering frame \(min(job.completedFrames + 1, job.totalFrames)) of \(job.totalFrames)").monospacedDigit()
                }
                Button("Cancel") { jobs.cancel(jobID: job.id) }.controlSize(.small)
            }
            .font(.system(size: 11.5))
            .accessibilityIdentifier("macpoly.status.renderProgress")
        }
        if chrome.width >= 1240 {
            SceneCount(editor: editor)
        }
        if let agent = LiveAgents.shared.all.last(where: \.isConnected) {
            Button { (NSApp.delegate as? AppDelegate)?.openSettingsWindow(tab: .mcp) } label: {
                HStack(spacing: 5) {
                    Circle().fill(.green).frame(width: 6, height: 6)
                    Text("\(agent.session.name) connected").font(.system(size: 11.5)).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain).fixedSize()
            .help("It can work in your projects. Click for settings.")
            .accessibilityIdentifier("macpoly.status.mcpPill")
        }
        history
        problems
        if editor.workspace != .animate && editor.workspace != .render {
            StudioDirectorPillButton(chrome.width >= 1120 ? "Timeline" : "", systemImage: "timeline.selection", isOn: editor.showTimeline) {
                editor.showTimeline.toggle()
                editor.preferences.showTimeline = editor.showTimeline
            }
            .fixedSize()
            .help(editor.showTimeline ? "Hide the timeline" : "Show the timeline")
            .accessibilityLabel("Timeline")
        }
    }

    private var history: some View {
        Button { chrome.toggle(.history) } label: {
            Image(systemName: "clock.arrow.circlepath").font(.system(size: 12)).foregroundStyle(.secondary).contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .help("Go back to any earlier step (⌥⌘Z)")
        .accessibilityLabel("History")
        .accessibilityIdentifier("macpoly.status.history")
        .studioPanel(.history, editor: editor, chrome: chrome, edge: .top)
        .onChange(of: editor.lastAction.historyRequests) { chrome.panel = .history }
    }

    private var problems: some View {
        let errors = editor.diagnostics.count { $0.severity == .error }
        let warnings = SurfacePreflight.sceneWarnings(editor.diagnostics).count
        return Button { chrome.toggle(.problems) } label: {
            HStack(spacing: 5) {
                Image(systemName: errors > 0 ? "xmark.octagon.fill" : warnings > 0 ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(errors > 0 ? .red : warnings > 0 ? .orange : .green)
                Text(StudioGuide.problemText(errors: errors, warnings: warnings)).font(.system(size: 11.5)).foregroundStyle(.secondary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).fixedSize()
        .help("Check the scene")
        .accessibilityIdentifier("macpoly.status.diagnosticsBadge")
        .studioPanel(.problems, editor: editor, chrome: chrome, edge: .top)
    }
}

/// On its own, because its count changes with every frame that plays.
private struct SceneCount: View {
    let editor: DocumentEditorState

    var body: some View {
        Text(StudioGuide.countText(objects: editor.snapshot.countedObjects, faces: shown ?? edited, edited: edited))
            .font(.system(size: 11.5).monospacedDigit()).foregroundStyle(.secondary).fixedSize()
            .help("Faces on screen, with modifiers")
            .accessibilityIdentifier("macpoly.status.sceneStats")
    }

    private var edited: Int {
        editor.snapshot.objects.values.reduce(0) { total, object in
            guard object.viewportVisible, let data = object.kind.meshData else { return total }
            return total + (editor.snapshot.meshes[data.meshID]?.faceCount ?? 0)
        }
    }

    private var shown: Int? {
        guard let packet = editor.scenePacket else { return nil }
        var total = 0
        for instance in packet.instances where instance.viewportVisible { total += faces(instance, in: packet) }
        for batch in packet.instanceBatches where batch.prototype.viewportVisible { total += faces(batch.prototype, in: packet) * batch.placements.count }
        return total
    }

    private func faces(_ instance: RenderInstance, in packet: RenderPacket) -> Int {
        packet.meshes[instance.contentKey]?.meshHandle.faceCount ?? 0
    }
}

/// What the status bar offers beside one of its messages.
struct StatusOffer {
    let message: String
    let title: String
    let help: String
    let act: @MainActor (DocumentEditorState) -> Void
}
