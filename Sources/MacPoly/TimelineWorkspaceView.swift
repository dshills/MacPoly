import SwiftUI
import PolyCore
import PolyEvaluation

// MARK: - Timeline, Dope Sheet & Value Curves Workspace (ANIM-01 / ANIM-02)

public struct TimelineWorkspaceView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @State private var showValueCurves: Bool = false
    @State private var showChannelX: Bool = true
    @State private var showChannelY: Bool = true
    @State private var showChannelZ: Bool = true
    @State private var replaceCollidingKeys: Bool = true
    @State private var newClipName: String = "Turn"
    @State private var browsingKeys = false
    @FocusState private var keyButtonFocused: Bool
    @State private var editingAction = false
    @State private var showingCreateClipPopover: Bool = false

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                transportBar(stacked: false)
                transportBar(stacked: true)
                ScrollView(.horizontal) { transportBar(stacked: true) }
            }
            .fixedSize(horizontal: false, vertical: true)
            PhysicsTimelineStrip(editor: editorState)
            if let warn = editorState.pendingTemporaryPoseWarning {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(.orange)
                    Text(warn).font(.caption)
                    Spacer()
                    Button("Add Key") { editorState.insertKeyframeForActiveSelection() }
                        .controlSize(.mini)
                        .buttonStyle(.studioPrimary)
                    Button("Dismiss") { editorState.pendingTemporaryPoseWarning = nil }
                        .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.14))
            }

            if showValueCurves {
                valueCurvesView
            } else {
                dopeSheetView
            }
        }
        .background(colors.sidebar)
        .onChange(of: editorState.activeClip?.id) { _, _ in
            editorState.selectedTrackID = nil
            editorState.selectedKeyIDs.removeAll()
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.timeline.root")
    }

    // MARK: - Transport & Clip Bar

    /// One row, or two when the window is narrow.
    private func transportBar(stacked: Bool) -> some View {
        let clips = Array(editorState.snapshot.clips.values).sorted { $0.name < $1.name }
        let active = editorState.activeClip
        let startF = active?.startFrame ?? 0
        let endF = active?.endFrame ?? 47
        let fps = active?.preciseFPS ?? 24
        let layout = stacked ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 8))

        return layout {
            HStack(spacing: 8) {
                Picker("Clip", selection: Binding<ClipID?>(
                    get: { active?.id },
                    set: { cid in
                        var rs = editorState.snapshot.renderSettings
                        rs.activeClipID = cid
                        _ = editorState.commit(.updateRenderSettings(rs))
                    }
                )) {
                    if clips.isEmpty { Text("No Animation").tag(ClipID?.none) }
                    ForEach(clips, id: \.id) { clip in Text(clip.name).tag(ClipID?.some(clip.id)) }
                }
                .labelsHidden()
                .fixedSize()
                .help(active.map { "\($0.endFrame - $0.startFrame + 1) frames at \($0.preciseFPS.formatted(.number.precision(.fractionLength(0...3)))) frames a second" }
                      ?? "Animations in this project")
                .accessibilityIdentifier("macpoly.timeline.clipPicker")

                Button("New Animation", systemImage: "plus") {
                    newClipName = "Animation \(clips.count + 1)"
                    showingCreateClipPopover = true
                }
                .labelStyle(.iconOnly)
                .help("Start a new animation")
                .popover(isPresented: $showingCreateClipPopover) {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("New Animation").font(.headline)
                        TextField("Name", text: $newClipName)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 180)
                        HStack {
                            Spacer()
                            Button("Cancel") { showingCreateClipPopover = false }.keyboardShortcut(.cancelAction)
                            Button("Create") {
                                let clip = AnimationClip(name: newClipName.isEmpty ? "Animation" : newClipName, fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
                                if editorState.commit(.createClip(clip: clip)) {
                                    var rs = editorState.snapshot.renderSettings
                                    rs.activeClipID = clip.id
                                    _ = editorState.commit(.updateRenderSettings(rs))
                                }
                                showingCreateClipPopover = false
                            }
                            .buttonStyle(.studioPrimary)
                        }
                    }
                    .padding(12)
                }

                Spacer(minLength: 12)

                HStack(spacing: 4) {
                    transport("First Frame", "backward.end.fill") { editorState.currentFrame = startF }
                    transport("Previous Frame", "backward.frame.fill") { editorState.stepFrame(by: -1) }
                    Button { editorState.togglePlayback() } label: {
                        Image(systemName: editorState.isPlaying ? "pause.fill" : "play.fill")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(colors.onAccent)
                            .frame(width: 40, height: 30)
                            .background(colors.accent, in: Capsule())
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .help("Play or pause (Space)")
                    .accessibilityLabel(editorState.isPlaying ? "Pause animation" : "Play animation")
                    .accessibilityIdentifier("macpoly.timeline.playPause")
                    transport("Next Frame", "forward.frame.fill") { editorState.stepFrame(by: 1) }
                    transport("Last Frame", "forward.end.fill") { editorState.currentFrame = endF }
                }

                HStack(spacing: 5) {
                    Text("Frame").foregroundStyle(.secondary)
                    TextField("Frame", value: Binding(get: { editorState.currentFrame }, set: { frame in
                        editorState.stopPlayback()
                        editorState.currentFrame = max(-1_000_000_000, min(frame, 1_000_000_000))
                    }), format: .number.grouping(.never))
                        .accessibilityLabel("Current animation frame")
                        // Return gives the keyboard back to the canvas, so that G does not land in the field.
                        .onSubmit { editorState.workspaceSplit.focusViewport() }
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 52)
                        .accessibilityIdentifier("macpoly.timeline.currentFrameField")
                    Text("of \(String(endF))").foregroundStyle(.secondary)
                    Text(String(format: "%.2f s", Double(editorState.currentFrame - startF) / max(fps, 0.001)))
                        .foregroundStyle(.tertiary).frame(width: 52, alignment: .leading)
                        .help(editorState.isPlaying ? String(format: "Playing at %.1f of %.3f frames a second", editorState.actualFPS, fps) : "Time from the start")
                }
                .font(.system(size: 12).monospacedDigit())
                .fixedSize()
            }

            HStack(spacing: 8) {
                if !stacked { StudioHairlineDivider(length: 18) }

                Button { editorState.insertKeyframeForActiveSelection() } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "diamond.fill").font(.system(size: 9))
                        Text("Add Key")
                        StudioKeycap("K")
                    }
                }
                .help("Remember the pose of the selected object at this frame")
                .accessibilityLabel("Add Key")
                .accessibilityIdentifier("macpoly.timeline.insertKey")

                Toggle(isOn: $editorState.autoKeyEnabled) {
                    Label("Record", systemImage: "record.circle")
                        .foregroundStyle(editorState.autoKeyEnabled ? Color.white : Color.primary)
                        .padding(.horizontal, 9).frame(height: 24)
                        // A tinted button is only pale pink here, too light for white text.
                        .background(editorState.autoKeyEnabled ? Color(red: 0.76, green: 0.09, blue: 0.09) : Color.primary.opacity(0.08), in: Capsule())
                        .contentShape(Capsule())
                }
                .toggleStyle(.button)
                .buttonStyle(.plain)
                .help("While this is on, moving an object adds a key for you")
                .accessibilityIdentifier("macpoly.timeline.autoKeyToggle")

                Spacer(minLength: 12)

                if !editorState.selectedKeyIDs.isEmpty, let clip = active {
                    let count = editorState.selectedKeyIDs.count
                    Menu(count == 1 ? "1 Key Selected" : "\(count) Keys Selected") {
                        Button("Move One Frame Later") {
                            _ = editorState.commit(.moveKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs,
                                                                  deltaTicks: clip.tick(atFrame: 1), replaceCollisions: replaceCollidingKeys))
                        }
                        Button("Spread Out by a Quarter") {
                            _ = editorState.commit(.scaleKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs,
                                                                   pivotTick: clip.tick(atFrame: editorState.currentFrame), factor: 1.25,
                                                                   replaceCollisions: replaceCollidingKeys))
                        }
                        Divider()
                        Button("Delete", role: .destructive) {
                            _ = editorState.commit(.deleteKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs))
                            editorState.selectedKeyIDs.removeAll()
                        }
                    }
                    .fixedSize()
                }

                Menu {
                    Button("Turn the Camera Around the Scene") { editorState.createTurntableAnimation(mode: .orbitCamera) }
                    Button("Spin the Selected Object") { editorState.createTurntableAnimation(mode: .spinObject) }
                } label: {
                    Label("Turntable", systemImage: "rotate.3d")
                }
                .fixedSize()
                .help("Make a full turn that loops, in one click")
                .accessibilityIdentifier("macpoly.timeline.turntableMenu")

                TrailButton(editor: editorState)

                if let clip = active {
                    Button("Keys…") {
                        editorState.stopPlayback()
                        browsingKeys = true
                    }
                    .focused($keyButtonFocused)
                    .keyboardShortcut("k", modifiers: [.command, .option])
                    .disabled(clip.tracks.isEmpty)
                    .help("Find, move and type exact values for keys (⌥⌘K)")
                    .accessibilityIdentifier("macpoly.timeline.keyframes")
                    .sheet(isPresented: $browsingKeys, onDismiss: { keyButtonFocused = true }) {
                        KeyframeBrowser(editor: editorState, clip: clip)
                    }
                    Button("Mix…") { editingAction = true }
                        .help("Mix and layer animations")
                        .accessibilityIdentifier("macpoly.timeline.actions")
                        .sheet(isPresented: $editingAction) {
                            ActionEditor(editor: editorState, clip: clip)
                        }
                }

                StudioSegments(items: [.init(value: false, title: "Keys", systemImage: "diamond", help: "When things change"),
                                       .init(value: true, title: "Curves", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                             help: "How fast things change")],
                               selection: showValueCurves, height: 22) { showValueCurves = $0 }
                    .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                    .fixedSize()
                    .accessibilityIdentifier("macpoly.timeline.viewModePicker")
            }
        }
        .font(.system(size: 12))
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
    }

    private func transport(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.primary.opacity(0.8))
        .help(name).accessibilityLabel(name)
    }

    // MARK: - Dope Sheet View

    private var dopeSheetView: some View {
        let clip = editorState.activeClip
        let startF = clip?.startFrame ?? 0
        let endF = max(startF + 1, clip?.endFrame ?? 47)

        return VStack(spacing: 0) {
            // Frame Scrubber Ruler
            GeometryReader { geo in
                let labelWidth: CGFloat = 190
                let trackWidth = max(100, geo.size.width - labelWidth - 16)

                HStack(spacing: 0) {
                    Text("What Moves")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(.leading, 12)
                        .frame(width: labelWidth, alignment: .leading)

                    ZStack(alignment: .leading) {
                        Rectangle().fill(colors.field)
                        // Frame ticks
                        let step = max(1, (endF - startF) / 12)
                        ForEach(Array(stride(from: startF, through: endF, by: step)), id: \.self) { f in
                            let x = trackWidth * CGFloat(f - startF) / CGFloat(max(1, endF - startF))
                            Text("\(f)")
                                .font(.system(size: 10).monospacedDigit())
                                .foregroundStyle(.secondary)
                                .position(x: x + 8, y: 13)
                        }
                        // Playhead
                        let playX = trackWidth * CGFloat(min(max(editorState.currentFrame, startF), endF) - startF) / CGFloat(max(1, endF - startF))
                        Text(String(editorState.currentFrame))
                            .font(.system(size: 10, weight: .bold).monospacedDigit())
                            .foregroundStyle(colors.onAccent)
                            .padding(.horizontal, 6).frame(minWidth: 24, minHeight: 18)
                            .background(colors.accent, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                            .fixedSize()
                            .position(x: playX + 8, y: 13)
                    }
                    .frame(width: trackWidth + 16, height: 26)
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0).onChanged { val in
                            let frac = max(0, min(1, (val.location.x - 8) / trackWidth))
                            let frame = startF + Int((frac * CGFloat(endF - startF)).rounded())
                            editorState.stopPlayback()
                            editorState.currentFrame = frame
                        }
                    )
                }
            }
            .frame(height: 26)

            Divider()

            if let clip, !clip.tracks.isEmpty {
                ScrollView {
                    VStack(spacing: 0) {
                        ForEach(clip.tracks, id: \.id) { track in
                            dopeSheetTrackRow(track: track, clip: clip, startF: startF, endF: endF)
                            Divider()
                        }
                    }
                }
            } else {
                VStack(spacing: 5) {
                    Text("Nothing moves yet").font(.system(size: 13, weight: .semibold))
                    StudioHint("Select an object and add a key. Go to another frame, move the object and add another key. MacPoly fills in the motion between them.")
                        .multilineTextAlignment(.center).frame(maxWidth: 460)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func dopeSheetTrackRow(track: AnimationTrack, clip: AnimationClip, startF: Int, endF: Int) -> some View {
        let objName = editorState.snapshot.objects[track.target.objectID]?.name ?? "Object"
        let channelLabel = targetDisplayName(track.target)
        let isSelectedTrack = editorState.selectedTrackID == track.id

        return GeometryReader { geo in
            let labelWidth: CGFloat = 190
            let trackWidth = max(100, geo.size.width - labelWidth - 16)

            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text(objName).font(.system(size: 11.5, weight: .semibold)).lineLimit(1)
                    Text(channelLabel).font(.system(size: 11.5)).foregroundStyle(.secondary).lineLimit(1).layoutPriority(1)
                    Spacer()
                }
                .padding(.leading, 12)
                .frame(width: labelWidth, height: 28, alignment: .leading)
                .background(isSelectedTrack ? colors.accent.opacity(0.16) : Color.clear)
                .contentShape(Rectangle())
                .accessibilityAddTraits(isSelectedTrack ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { editorState.selectedTrackID = track.id }
                .onTapGesture { editorState.selectedTrackID = track.id }

                ZStack(alignment: .leading) {
                    Color.clear
                    // Playhead line
                    let playX = trackWidth * CGFloat(min(max(editorState.currentFrame, startF), endF) - startF) / CGFloat(max(1, endF - startF))
                    Rectangle().fill(colors.accent.opacity(0.6)).frame(width: 1.5, height: 28).position(x: playX + 8, y: 14)

                    // Keyframe diamonds
                    ForEach(track.keyframes, id: \.id) { key in
                        let framePos = clip.frame(atTick: key.tick)
                        let frac = (framePos - Double(startF)) / Double(max(1, endF - startF))
                        let x = 8 + trackWidth * CGFloat(min(max(frac, 0), 1.04))
                        let isSelKey = editorState.selectedKeyIDs.contains(key.id)

                        Image(systemName: "diamond.fill")
                            .font(.system(size: isSelKey ? 14 : 12))
                            .foregroundStyle(isSelKey ? Color.orange : Color.primary.opacity(0.75))
                            .frame(width: 20, height: 24).contentShape(Rectangle())
                            .position(x: x, y: 14)
                            .accessibilityLabel("\(objName), \(channelLabel), frame \(framePos), \(key.interpolation.rawValue)")
                            .accessibilityAddTraits(isSelKey ? [.isButton, .isSelected] : .isButton)
                            .accessibilityAction {
                                editorState.selectedTrackID = track.id
                                editorState.selectedKeyIDs = [key.id]
                            }
                            .onTapGesture {
                                editorState.selectedTrackID = track.id
                                if NSEvent.modifierFlags.contains(.shift) {
                                    if editorState.selectedKeyIDs.contains(key.id) {
                                        editorState.selectedKeyIDs.remove(key.id)
                                    } else {
                                        editorState.selectedKeyIDs.insert(key.id)
                                    }
                                } else {
                                    editorState.selectedKeyIDs = [key.id]
                                }
                            }
                            .contextMenu {
                                Button("Jump at This Key") {
                                    _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .step))
                                }
                                Button("Move at an Even Speed") {
                                    _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .linear))
                                }
                                if track.target.expectedComponentCount == 4 {
                                    // Cubic Hermite is unsupported for quaternions per ANIM-02
                                } else {
                                    Button("Speed Up and Slow Down Smoothly") {
                                        _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .cubicHermite))
                                    }
                                }
                                Divider()
                                Button("Delete Key", role: .destructive) {
                                    _ = editorState.commit(.deleteKeyframes(clipID: clip.id, keyIDs: [key.id]))
                                    editorState.selectedKeyIDs.remove(key.id)
                                }
                            }
                    }
                }
                .frame(width: trackWidth + 16, height: 28)
            }
        }
        .frame(height: 28)
    }

    // MARK: - V9.2 Interactive Multi-Channel F-Curve Graph Editor (ANIM-02)

    private var valueCurvesView: some View {
        let clip = editorState.activeClip
        let track = clip?.tracks.first(where: { $0.id == editorState.selectedTrackID }) ?? clip?.tracks.first
        let startF = clip?.startFrame ?? 0
        let endF = max(startF + 1, clip?.endFrame ?? 47)

        return VStack(spacing: 0) {
            if let clip, let track {
                HStack(spacing: 8) {
                    // Track Picker
                    Picker("Track", selection: Binding<TrackID?>(
                        get: { track.id },
                        set: { editorState.selectedTrackID = $0 }
                    )) {
                        ForEach(clip.tracks, id: \.id) { t in
                            Text("\(editorState.snapshot.objects[t.target.objectID]?.name ?? "Object") · \(targetDisplayName(t.target))")
                                .tag(TrackID?.some(t.id))
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 200)

                    // Channel visibility toggles (X / Y / Z)
                    if track.target.expectedComponentCount >= 3 {
                        HStack(spacing: 3) {
                            Toggle("X", isOn: $showChannelX).toggleStyle(.button).tint(.red).controlSize(.small)
                            Toggle("Y", isOn: $showChannelY).toggleStyle(.button).tint(.green).controlSize(.small)
                            Toggle("Z", isOn: $showChannelZ).toggleStyle(.button).tint(.blue).controlSize(.small)
                        }
                    }

                    // 1-Click F-Curve Easing Presets
                    Menu {
                        ForEach(FCurveEasingPreset.allCases, id: \.self) { preset in
                            Button(preset.displayName) {
                                _ = editorState.commit(.applyTrackEasing(clipID: clip.id, trackID: track.id, preset: preset))
                            }
                        }
                    } label: {
                        Label("Easing", systemImage: "point.topleft.down.to.point.bottomright.curvepath")
                    }
                    .controlSize(.small)
                    .help("Change how every key on this line speeds up and slows down")

                    // Extrapolation Mode
                    Picker("Extrapolation", selection: Binding(
                        get: { track.extrapolation },
                        set: { mode in
                            _ = editorState.commit(.setTrackExtrapolation(clipID: clip.id, trackID: track.id, extrapolation: mode))
                        }
                    )) {
                        ForEach(TrackExtrapolation.allCases, id: \.self) { mode in
                            Text(mode.displayName).tag(mode)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .fixedSize()

                    if let key = track.keyframes.first(where: { editorState.selectedKeyIDs.contains($0.id) }) {
                        Picker("Interpolation", selection: Binding(
                            get: { key.interpolation },
                            set: { mode in
                                _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: mode))
                            }
                        )) {
                            Text("Jump").tag(InterpolationMode.step)
                            Text("Even Speed").tag(InterpolationMode.linear)
                            if track.target.expectedComponentCount == 4 {
                                // Quaternion cubic disabled per ANIM-02
                            } else {
                                Text("Smooth").tag(InterpolationMode.cubicHermite)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.small)
                        .fixedSize()

                        if key.interpolation == .cubicHermite {
                            let curOut = key.outTangent?.first ?? 0.0
                            HStack(spacing: 4) {
                                Text("Slope").font(.caption2).foregroundStyle(.secondary)
                                Slider(value: Binding(
                                    get: { curOut },
                                    set: { v in
                                        let count = track.target.expectedComponentCount
                                        let vec = Array(repeating: v, count: count)
                                        _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, outTangent: .some(vec)))
                                    }
                                ), in: -10...10)
                                .accessibilityLabel("Outgoing slope for all components")
                                .frame(width: 78)
                                Text(String(format: "%.1f", curOut)).font(.caption2.monospacedDigit())
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)

                Divider()

                GeometryReader { geo in
                    let padX: CGFloat = 34
                    let padY: CGFloat = 14
                    let plotW = max(20, geo.size.width - padX - 16)
                    let plotH = max(20, geo.size.height - padY * 2)
                    let channelMask = [showChannelX, showChannelY, showChannelZ]

                    Canvas { context, _ in
                        // Background subtle grid lines (5 horizontal rules)
                        for row in 0...4 {
                            let y = padY + plotH * CGFloat(row) / 4.0
                            var grid = Path()
                            grid.move(to: CGPoint(x: padX, y: y))
                            grid.addLine(to: CGPoint(x: padX + plotW, y: y))
                            context.stroke(grid, with: .color(.secondary.opacity(row == 2 ? 0.30 : 0.14)), lineWidth: row == 2 ? 1.0 : 0.6)
                        }

                        // Sample curve across 96 subdivisions for smooth visual accuracy
                        let samples = 96
                        var minV = -1.0
                        var maxV = 1.0
                        var sampledValues: [[Double]] = []
                        sampledValues.reserveCapacity(samples + 1)
                        for i in 0...samples {
                            let frac = Double(i) / Double(samples)
                            let f = Double(startF) + frac * Double(endF - startF)
                            let tick = TimeClock.secondsToTicks(f / clip.preciseFPS)
                            let vals: [Double]
                            switch track.target {
                            case .objectTranslation, .objectScale, .jointTranslation, .jointScale:
                                let v = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: .zero, channel: clip.action?.channels.first { $0.trackID == track.id })
                                vals = [v.x, v.y, v.z]
                            case .lightIntensity, .cameraFocalLength, .shapeKeyWeight:
                                let s = AnimationEvaluator.sampleScalar(track: track, at: tick, defaultValue: 0, channel: clip.action?.channels.first { $0.trackID == track.id })
                                vals = [s]
                            case .objectRotation, .jointRotation:
                                let q = AnimationEvaluator.sampleQuaternion(track: track, at: tick, defaultValue: .identity)
                                let deg = q.toEulerXYZDegrees()
                                vals = [deg.x, deg.y, deg.z]
                            }
                            for (ci, v) in vals.enumerated() where v.isFinite {
                                if vals.count == 1 || channelMask[ci % 3] {
                                    minV = min(minV, v)
                                    maxV = max(maxV, v)
                                }
                            }
                            sampledValues.append(vals)
                        }

                        let span = max(maxV - minV, 0.01)
                        // Draw Y-axis max / min labels
                        context.draw(
                            Text(String(format: "%.1f", maxV)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                            at: CGPoint(x: 16, y: padY + 4)
                        )
                        context.draw(
                            Text(String(format: "%.1f", minV)).font(.system(size: 8.5, design: .monospaced)).foregroundStyle(.secondary),
                            at: CGPoint(x: 16, y: padY + plotH - 4)
                        )

                        let colors: [Color] = [AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ]
                        let compCount = sampledValues.first?.count ?? 1

                        for comp in 0..<compCount {
                            if compCount >= 3 && !channelMask[comp % 3] { continue }
                            var curvePath = Path()
                            for i in 0...samples {
                                let x = padX + plotW * CGFloat(i) / CGFloat(samples)
                                let val = sampledValues[i][comp]
                                let normY = (val - minV) / span
                                let y = padY + plotH * CGFloat(1.0 - normY)
                                if i == 0 { curvePath.move(to: CGPoint(x: x, y: y)) } else { curvePath.addLine(to: CGPoint(x: x, y: y)) }
                            }
                            context.stroke(curvePath, with: .color(colors[comp % colors.count]), lineWidth: 1.9)
                        }

                        // Keyframe diamonds on ALL visible channels + tangent handles
                        for key in track.keyframes {
                            let fPos = clip.frame(atTick: key.tick)
                            let x = padX + plotW * CGFloat((fPos - Double(startF)) / Double(max(1, endF - startF)))
                            let vals: [Double]
                            switch key.value {
                            case .scalar(let s): vals = [s]
                            case .vec3(let v): vals = [v.x, v.y, v.z]
                            case .quat(let q): let e = q.toEulerXYZDegrees(); vals = [e.x, e.y, e.z]
                            }
                            let isSelected = editorState.selectedKeyIDs.contains(key.id)
                            for (ci, kv) in vals.enumerated() {
                                if vals.count >= 3 && !channelMask[ci % 3] { continue }
                                let y = padY + plotH * CGFloat(1.0 - (kv - minV) / span)
                                let sz: CGFloat = isSelected ? 5.0 : 3.8
                                var diamond = Path()
                                diamond.move(to: CGPoint(x: x, y: y - sz))
                                diamond.addLine(to: CGPoint(x: x + sz, y: y))
                                diamond.addLine(to: CGPoint(x: x, y: y + sz))
                                diamond.addLine(to: CGPoint(x: x - sz, y: y))
                                diamond.closeSubpath()
                                context.fill(diamond, with: .color(isSelected ? .yellow : colors[ci % colors.count]))
                                context.stroke(diamond, with: .color(.black.opacity(0.6)), lineWidth: 0.75)

                                if isSelected && key.interpolation == .cubicHermite,
                                   let outT = key.outTangent, ci < outT.count {
                                    var handle = Path()
                                    handle.move(to: CGPoint(x: x, y: y))
                                    handle.addLine(to: CGPoint(x: x + 24, y: y - CGFloat(outT[ci] / span) * 24))
                                    context.stroke(handle, with: .color(.orange), lineWidth: 1.3)
                                }
                            }
                        }

                        // Playhead
                        let playX = padX + plotW * CGFloat(Double(editorState.currentFrame - startF) / Double(max(1, endF - startF)))
                        var ph = Path()
                        ph.move(to: CGPoint(x: playX, y: padY))
                        ph.addLine(to: CGPoint(x: playX, y: padY + plotH))
                        context.stroke(ph, with: .color(.accentColor), lineWidth: 1.6)
                    }
                    .accessibilityLabel("\(targetDisplayName(track.target)) curves")
                    .accessibilityValue("Frame \(editorState.currentFrame), \(track.keyframes.count) keys")
                    .accessibilityHint("Use Keys to select keys and edit values or slopes.")
                    .contentShape(Rectangle())
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let frac = max(0.0, min(1.0, Double((value.location.x - padX) / plotW)))
                                let targetFrame = startF + Int((frac * Double(max(1, endF - startF))).rounded())
                                // Snap-select nearest keyframe within 1 frame if clicked
                                if let hitKey = track.keyframes.first(where: { abs(clip.frame(atTick: $0.tick) - Double(targetFrame)) <= 0.8 }) {
                                    editorState.selectedKeyIDs = [hitKey.id]
                                }
                                if editorState.currentFrame != targetFrame {
                                    editorState.currentFrame = targetFrame
                                    editorState.reevaluateScene()
                                }
                            }
                    )
                }
            } else {
                Text("Add a key to an object to see how its motion speeds up and slows down.")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
    }

    private func targetDisplayName(_ target: TrackTarget) -> String {
        switch target {
        case .objectTranslation: return "Position"
        case .objectRotation: return "Rotation"
        case .objectScale: return "Scale"
        case .lightIntensity: return "Light Intensity"
        case .cameraFocalLength: return "Focal Length"
        case .jointTranslation: return "Joint Position"
        case .jointRotation: return "Joint Rotation"
        case .jointScale: return "Joint Scale"
        case .shapeKeyWeight: return "Shape Key"
        }
    }
}
