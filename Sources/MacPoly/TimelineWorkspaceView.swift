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
            ScrollView(.horizontal) {
                transportBar
            }.fixedSize(horizontal: false, vertical: true)
            Divider()
            if let warn = editorState.pendingTemporaryPoseWarning {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(.orange)
                    Text(warn).font(.caption)
                    Spacer()
                    Button("Insert Key (K)") { editorState.insertKeyframeForActiveSelection() }
                        .controlSize(.mini)
                        .buttonStyle(.borderedProminent)
                    Button("Dismiss") { editorState.pendingTemporaryPoseWarning = nil }
                        .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.14))
                Divider()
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

    private var transportBar: some View {
        let clips = Array(editorState.snapshot.clips.values).sorted { $0.name < $1.name }
        let active = editorState.activeClip
        let startF = active?.startFrame ?? 0
        let endF = active?.endFrame ?? 47
        let fps = active?.preciseFPS ?? 24

        return HStack(spacing: 8) {
            // Clip selector
            Picker("Clip", selection: Binding<ClipID?>(
                get: { active?.id },
                set: { cid in
                    var rs = editorState.snapshot.renderSettings
                    rs.activeClipID = cid
                    _ = editorState.commit(.updateRenderSettings(rs))
                }
            )) {
                if clips.isEmpty {
                    Text("No Clip").tag(ClipID?.none)
                }
                ForEach(clips, id: \.id) { clip in
                    Text("\(clip.name) (\(clip.startFrame)…\(clip.endFrame) @ \(clip.preciseFPS, specifier: "%.3f") fps)")
                        .tag(ClipID?.some(clip.id))
                }
            }
            .labelsHidden()
            .frame(maxWidth: 190)
            .controlSize(.small)
            .accessibilityIdentifier("macpoly.timeline.clipPicker")

            Button("+ Clip") {
                newClipName = "Clip \(clips.count + 1)"
                showingCreateClipPopover = true
            }
            .controlSize(.small)
            .popover(isPresented: $showingCreateClipPopover) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("New Animation Clip").font(.headline)
                    TextField("Clip Name", text: $newClipName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 180)
                    HStack {
                        Spacer()
                        Button("Cancel") { showingCreateClipPopover = false }.keyboardShortcut(.cancelAction)
                        Button("Create") {
                            let clip = AnimationClip(name: newClipName.isEmpty ? "Clip" : newClipName, fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
                            if editorState.commit(.createClip(clip: clip)) {
                                var rs = editorState.snapshot.renderSettings
                                rs.activeClipID = clip.id
                                _ = editorState.commit(.updateRenderSettings(rs))
                            }
                            showingCreateClipPopover = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(12)
            }

            Divider().frame(height: 16)

            // Transport controls
            Button { editorState.currentFrame = startF } label: { Image(systemName: "backward.end.fill") }
                .buttonStyle(.borderless).help("First Frame").accessibilityLabel("First Frame")
            Button { editorState.stepFrame(by: -1) } label: { Image(systemName: "backward.frame.fill") }
                .buttonStyle(.borderless).help("Previous Frame").accessibilityLabel("Previous Frame")
            Button { editorState.togglePlayback() } label: {
                Image(systemName: editorState.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Play / Pause (Space)")
            .accessibilityLabel(editorState.isPlaying ? "Pause animation" : "Play animation")
            .accessibilityIdentifier("macpoly.timeline.playPause")
            Button { editorState.stepFrame(by: 1) } label: { Image(systemName: "forward.frame.fill") }
                .buttonStyle(.borderless).help("Next Frame").accessibilityLabel("Next Frame")
            Button { editorState.currentFrame = endF } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(.borderless).help("Last Frame").accessibilityLabel("Last Frame")

            // Current Frame readout
            HStack(spacing: 4) {
                Text("Frame").font(.caption).foregroundStyle(.secondary)
                TextField("Frame", value: Binding(get: { editorState.currentFrame }, set: { frame in
                    editorState.stopPlayback()
                    editorState.currentFrame = max(-1_000_000_000, min(frame, 1_000_000_000))
                }), format: .number.grouping(.never))
                    .accessibilityLabel("Current animation frame")
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 52)
                    .accessibilityIdentifier("macpoly.timeline.currentFrameField")
                Text("/ \(endF)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            if editorState.isPlaying {
                Text(String(format: "%.1f fps (target %.3f)", editorState.actualFPS, fps))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            Divider().frame(height: 16)

            // Auto Key (starts OFF per ANIM-02)
            Toggle(isOn: $editorState.autoKeyEnabled) {
                Label("Auto Key", systemImage: "record.circle")
                    .foregroundStyle(editorState.autoKeyEnabled ? .red : .secondary)
            }
            .toggleStyle(.button)
            .controlSize(.small)
            .help("Automatically keyframe transform edits (starts OFF)")
            .accessibilityIdentifier("macpoly.timeline.autoKeyToggle")

            Button("Key (K)") {
                editorState.insertKeyframeForActiveSelection()
            }
            .controlSize(.small)
            .accessibilityIdentifier("macpoly.timeline.insertKey")

            if let clip = active {
                Button("Keyframes…") {
                    editorState.stopPlayback()
                    browsingKeys = true
                }
                .controlSize(.small)
                .focused($keyButtonFocused)
                .keyboardShortcut("k", modifiers: [.command, .option])
                .disabled(clip.tracks.isEmpty)
                .help("Browse tracks, select or move keys, and enter exact values and slopes")
                .accessibilityIdentifier("macpoly.timeline.keyframes")
                .sheet(isPresented: $browsingKeys, onDismiss: { keyButtonFocused = true }) {
                    KeyframeBrowser(editor: editorState, clip: clip)
                }
            }

            Menu {
                Button("360° Orbit Camera Turntable") {
                    editorState.createTurntableAnimation(mode: .orbitCamera)
                }
                Button("360° Spin Active Object") {
                    editorState.createTurntableAnimation(mode: .spinObject)
                }
            } label: {
                Label("Turntable", systemImage: "rotate.3d")
            }
            .controlSize(.small)
            .help("Generate a seamless 360° looping turntable clip in one click")
            .accessibilityIdentifier("macpoly.timeline.turntableMenu")

            if !editorState.selectedKeyIDs.isEmpty, let clip = active {
                Button("Move +1f") {
                    let delta = clip.tick(atFrame: 1)
                    _ = editorState.commit(.moveKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs, deltaTicks: delta, replaceCollisions: replaceCollidingKeys))
                }
                .controlSize(.small)
                Button("Scale ×1.25") {
                    let pivot = clip.tick(atFrame: editorState.currentFrame)
                    _ = editorState.commit(.scaleKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs, pivotTick: pivot, factor: 1.25, replaceCollisions: replaceCollidingKeys))
                }
                .controlSize(.small)
                Button("Delete Keys") {
                    _ = editorState.commit(.deleteKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs))
                    editorState.selectedKeyIDs.removeAll()
                }
                .controlSize(.small)
            }

            Spacer()

            if let clip = active {
                Button("Actions") { editingAction = true }
                    .controlSize(.small)
                    .accessibilityIdentifier("macpoly.timeline.actions")
                    .sheet(isPresented: $editingAction) {
                        ActionEditor(editor: editorState, clip: clip)
                    }
            }

            Picker("View", selection: $showValueCurves) {
                Text("Dope Sheet").tag(false)
                Text("Value Curves").tag(true)
            }
            .pickerStyle(.segmented)
            .frame(width: 170)
            .controlSize(.small)
            .accessibilityIdentifier("macpoly.timeline.viewModePicker")
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 5)
    }

    // MARK: - Dope Sheet View

    private var dopeSheetView: some View {
        let clip = editorState.activeClip
        let startF = clip?.startFrame ?? 0
        let endF = max(startF + 1, clip?.endFrame ?? 47)

        return VStack(spacing: 0) {
            // Frame Scrubber Ruler
            GeometryReader { geo in
                let labelWidth: CGFloat = 170
                let trackWidth = max(100, geo.size.width - labelWidth - 16)

                HStack(spacing: 0) {
                    Text("Track / Channel")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: labelWidth, alignment: .leading)
                        .padding(.leading, 8)

                    ZStack(alignment: .leading) {
                        Rectangle().fill(Color(nsColor: .textBackgroundColor))
                        // Frame ticks
                        let step = max(1, (endF - startF) / 12)
                        ForEach(Array(stride(from: startF, through: endF, by: step)), id: \.self) { f in
                            let x = trackWidth * CGFloat(f - startF) / CGFloat(max(1, endF - startF))
                            Text("\(f)")
                                .font(.system(size: 9, design: .monospaced))
                                .foregroundStyle(.secondary)
                                .position(x: x + 8, y: 11)
                        }
                        // Playhead
                        let playX = trackWidth * CGFloat(min(max(editorState.currentFrame, startF), endF) - startF) / CGFloat(max(1, endF - startF))
                        Rectangle()
                            .fill(Color.accentColor)
                            .frame(width: 2, height: 22)
                            .position(x: playX + 8, y: 11)
                    }
                    .frame(width: trackWidth + 16, height: 22)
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
            .frame(height: 22)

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
                VStack(spacing: 6) {
                    Text("No keyframes yet. Select an object and press K or click 'Key (K)' to record channels.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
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
            let labelWidth: CGFloat = 170
            let trackWidth = max(100, geo.size.width - labelWidth - 16)

            HStack(spacing: 0) {
                HStack(spacing: 4) {
                    Text("\(objName) · \(channelLabel)")
                        .font(.caption2.weight(isSelectedTrack ? .semibold : .regular))
                        .lineLimit(1)
                    Spacer()
                }
                .frame(width: labelWidth, alignment: .leading)
                .padding(.leading, 8)
                .background(isSelectedTrack ? Color.accentColor.opacity(0.14) : Color.clear)
                .accessibilityAddTraits(isSelectedTrack ? [.isButton, .isSelected] : .isButton)
                .accessibilityAction { editorState.selectedTrackID = track.id }
                .onTapGesture { editorState.selectedTrackID = track.id }

                ZStack(alignment: .leading) {
                    Color.clear
                    // Playhead line
                    let playX = trackWidth * CGFloat(min(max(editorState.currentFrame, startF), endF) - startF) / CGFloat(max(1, endF - startF))
                    Rectangle().fill(Color.accentColor.opacity(0.5)).frame(width: 1).position(x: playX + 8, y: 12)

                    // Keyframe diamonds
                    ForEach(track.keyframes, id: \.id) { key in
                        let framePos = clip.frame(atTick: key.tick)
                        let frac = (framePos - Double(startF)) / Double(max(1, endF - startF))
                        let x = 8 + trackWidth * CGFloat(min(max(frac, 0), 1.04))
                        let isSelKey = editorState.selectedKeyIDs.contains(key.id)

                        Image(systemName: isSelKey ? "diamond.fill" : "diamond")
                            .font(.system(size: 10))
                            .foregroundStyle(isSelKey ? Color.yellow : Color.orange)
                            .position(x: x, y: 12)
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
                                Button("Interpolation: Step") {
                                    _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .step))
                                }
                                Button("Interpolation: Linear") {
                                    _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .linear))
                                }
                                if track.target.expectedComponentCount == 4 {
                                    // Cubic Hermite is unsupported for quaternions per ANIM-02
                                } else {
                                    Button("Interpolation: Cubic Hermite") {
                                        _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: .cubicHermite))
                                    }
                                }
                                Divider()
                                Button("Delete Keyframe", role: .destructive) {
                                    _ = editorState.commit(.deleteKeyframes(clipID: clip.id, keyIDs: [key.id]))
                                    editorState.selectedKeyIDs.remove(key.id)
                                }
                            }
                    }
                }
                .frame(width: trackWidth + 16, height: 24)
            }
        }
        .frame(height: 24)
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
                    .controlSize(.mini)
                    .frame(maxWidth: 200)

                    // Channel visibility toggles (X / Y / Z)
                    if track.target.expectedComponentCount >= 3 {
                        HStack(spacing: 3) {
                            Toggle("X", isOn: $showChannelX).toggleStyle(.button).tint(.red).controlSize(.mini)
                            Toggle("Y", isOn: $showChannelY).toggleStyle(.button).tint(.green).controlSize(.mini)
                            Toggle("Z", isOn: $showChannelZ).toggleStyle(.button).tint(.blue).controlSize(.mini)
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
                    .controlSize(.mini)
                    .help("Apply an F-Curve easing preset to all keyframes on this track")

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
                    .controlSize(.mini)
                    .frame(width: 96)

                    if let key = track.keyframes.first(where: { editorState.selectedKeyIDs.contains($0.id) }) {
                        Picker("Interpolation", selection: Binding(
                            get: { key.interpolation },
                            set: { mode in
                                _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: mode))
                            }
                        )) {
                            Text("Step").tag(InterpolationMode.step)
                            Text("Linear").tag(InterpolationMode.linear)
                            if track.target.expectedComponentCount == 4 {
                                // Quaternion cubic disabled per ANIM-02
                            } else {
                                Text("Cubic").tag(InterpolationMode.cubicHermite)
                            }
                        }
                        .labelsHidden()
                        .controlSize(.mini)
                        .frame(width: 80)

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
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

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
                            case .objectTranslation, .objectScale, .jointTranslation:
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
                    .accessibilityHint("Use Keyframes to select keys and edit values or slopes.")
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
                Text("Select an animated track to inspect its F-Curve value curves.")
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
        case .shapeKeyWeight: return "Shape Key"
        }
    }
}
