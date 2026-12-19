import SwiftUI
import PolyCore
import PolyEvaluation

// MARK: - Timeline, Dope Sheet & Value Curves Workspace (ANIM-01 / ANIM-02)

public struct TimelineWorkspaceView: View {
    @Bindable var editorState: DocumentEditorState
    @State private var showValueCurves: Bool = false
    @State private var replaceCollidingKeys: Bool = true
    @State private var newClipName: String = "Turn"
    @State private var showingCreateClipPopover: Bool = false

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            transportBar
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
        .background(Color(nsColor: .controlBackgroundColor))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.timeline.root")
    }

    // MARK: - Transport & Clip Bar

    private var transportBar: some View {
        let clips = Array(editorState.snapshot.clips.values).sorted { $0.name < $1.name }
        let active = editorState.activeClip
        let startF = active?.startFrame ?? 0
        let endF = active?.endFrame ?? 47
        let fps = active?.fps ?? 24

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
                    Text("\(clip.name) (\(clip.startFrame)…\(clip.endFrame) @ \(clip.fps)fps)")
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
                        Button("Cancel") { showingCreateClipPopover = false }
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
                .buttonStyle(.borderless).help("First Frame")
            Button { editorState.stepFrame(by: -1) } label: { Image(systemName: "backward.frame.fill") }
                .buttonStyle(.borderless).help("Previous Frame")
            Button { editorState.togglePlayback() } label: {
                Image(systemName: editorState.isPlaying ? "pause.fill" : "play.fill")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .help("Play / Pause (Space)")
            .accessibilityIdentifier("macpoly.timeline.playPause")
            Button { editorState.stepFrame(by: 1) } label: { Image(systemName: "forward.frame.fill") }
                .buttonStyle(.borderless).help("Next Frame")
            Button { editorState.currentFrame = endF } label: { Image(systemName: "forward.end.fill") }
                .buttonStyle(.borderless).help("Last Frame")

            // Current Frame readout
            HStack(spacing: 4) {
                Text("Frame").font(.caption).foregroundStyle(.secondary)
                TextField("Frame", value: $editorState.currentFrame, format: .number)
                    .textFieldStyle(.roundedBorder)
                    .controlSize(.small)
                    .frame(width: 52)
                    .accessibilityIdentifier("macpoly.timeline.currentFrameField")
                Text("/ \(endF)").font(.caption.monospacedDigit()).foregroundStyle(.secondary)
            }

            if editorState.isPlaying {
                Text(String(format: "%.1f fps (target %d)", editorState.actualFPS, fps))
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
                    let delta = TimeClock.frameToTicks(frame: 1, fps: clip.fps)
                    _ = editorState.commit(.moveKeyframes(clipID: clip.id, keyIDs: editorState.selectedKeyIDs, deltaTicks: delta, replaceCollisions: replaceCollidingKeys))
                }
                .controlSize(.small)
                Button("Scale ×1.25") {
                    let pivot = TimeClock.frameToTicks(frame: editorState.currentFrame, fps: clip.fps)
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
        let fps = clip?.fps ?? 24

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
                            dopeSheetTrackRow(track: track, clip: clip, startF: startF, endF: endF, fps: fps)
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

    private func dopeSheetTrackRow(track: AnimationTrack, clip: AnimationClip, startF: Int, endF: Int, fps: Int) -> some View {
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
                .onTapGesture { editorState.selectedTrackID = track.id }

                ZStack(alignment: .leading) {
                    Color.clear
                    // Playhead line
                    let playX = trackWidth * CGFloat(min(max(editorState.currentFrame, startF), endF) - startF) / CGFloat(max(1, endF - startF))
                    Rectangle().fill(Color.accentColor.opacity(0.5)).frame(width: 1).position(x: playX + 8, y: 12)

                    // Keyframe diamonds
                    ForEach(track.keyframes, id: \.id) { key in
                        let framePos = TimeClock.ticksToFrame(key.tick, fps: fps)
                        let frac = (framePos - Double(startF)) / Double(max(1, endF - startF))
                        let x = 8 + trackWidth * CGFloat(min(max(frac, 0), 1.04))
                        let isSelKey = editorState.selectedKeyIDs.contains(key.id)

                        Image(systemName: isSelKey ? "diamond.fill" : "diamond")
                            .font(.system(size: 10))
                            .foregroundStyle(isSelKey ? Color.yellow : Color.orange)
                            .position(x: x, y: 12)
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
                                if case .objectRotation = track.target {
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

    // MARK: - Value Curves & Tangent Editor (ANIM-02)

    private var valueCurvesView: some View {
        let clip = editorState.activeClip
        let track = clip?.tracks.first(where: { $0.id == editorState.selectedTrackID }) ?? clip?.tracks.first
        let startF = clip?.startFrame ?? 0
        let endF = max(startF + 1, clip?.endFrame ?? 47)
        let fps = clip?.fps ?? 24

        return VStack(spacing: 0) {
            if let clip, let track {
                HStack(spacing: 10) {
                    Text("Curve: \(editorState.snapshot.objects[track.target.objectID]?.name ?? "Object") · \(targetDisplayName(track.target))")
                        .font(.caption.weight(.semibold))
                    if let firstSelKeyID = editorState.selectedKeyIDs.first,
                       let key = track.keyframes.first(where: { $0.id == firstSelKeyID }) {
                        Picker("Interpolation", selection: Binding(
                            get: { key.interpolation },
                            set: { mode in
                                _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, interpolation: mode))
                            }
                        )) {
                            Text("Step").tag(InterpolationMode.step)
                            Text("Linear").tag(InterpolationMode.linear)
                            if case .objectRotation = track.target {
                                // Quaternion cubic disabled per ANIM-02
                            } else {
                                Text("Cubic Hermite").tag(InterpolationMode.cubicHermite)
                            }
                        }
                        .controlSize(.mini)
                        .frame(width: 190)

                        if key.interpolation == .cubicHermite {
                            let curOut = key.outTangent?.first ?? 0.0
                            HStack(spacing: 4) {
                                Text("Out Slope").font(.caption2)
                                Slider(value: Binding(
                                    get: { curOut },
                                    set: { v in
                                        let count = track.target.expectedComponentCount
                                        let vec = Array(repeating: v, count: count)
                                        _ = editorState.commit(.updateKeyframeTangents(clipID: clip.id, keyID: key.id, outTangent: .some(vec)))
                                    }
                                ), in: -10...10)
                                .frame(width: 100)
                                Text(String(format: "%.1f", curOut)).font(.caption2.monospacedDigit())
                            }
                        }
                    }
                    Spacer()
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 4)

                Divider()

                Canvas { context, size in
                    let padX: CGFloat = 20
                    let padY: CGFloat = 14
                    let w = max(20, size.width - padX * 2)
                    let h = max(20, size.height - padY * 2)

                    // Grid midline
                    var zeroLine = Path()
                    zeroLine.move(to: CGPoint(x: padX, y: padY + h * 0.5))
                    zeroLine.addLine(to: CGPoint(x: padX + w, y: padY + h * 0.5))
                    context.stroke(zeroLine, with: .color(.secondary.opacity(0.35)), lineWidth: 1)

                    // Sample curve across 64 subdivisions
                    let samples = 64
                    var minV = -1.0
                    var maxV = 1.0
                    var sampledValues: [[Double]] = []
                    for i in 0...samples {
                        let frac = Double(i) / Double(samples)
                        let f = Double(startF) + frac * Double(endF - startF)
                        let tick = TimeClock.secondsToTicks(f / Double(fps))
                        let vals: [Double]
                        switch track.target {
                        case .objectTranslation, .objectScale, .jointTranslation:
                            let v = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: .zero)
                            vals = [v.x, v.y, v.z]
                        case .lightIntensity, .cameraFocalLength, .shapeKeyWeight:
                            let s = AnimationEvaluator.sampleScalar(track: track, at: tick, defaultValue: 0)
                            vals = [s]
                        case .objectRotation, .jointRotation:
                            let q = AnimationEvaluator.sampleQuaternion(track: track, at: tick, defaultValue: .identity)
                            let deg = q.toEulerXYZDegrees()
                            vals = [deg.x, deg.y, deg.z]
                        }
                        for v in vals where v.isFinite {
                            minV = min(minV, v)
                            maxV = max(maxV, v)
                        }
                        sampledValues.append(vals)
                    }

                    let span = max(maxV - minV, 0.01)
                    let colors: [Color] = [.red, .green, .blue]
                    let compCount = sampledValues.first?.count ?? 1

                    for comp in 0..<compCount {
                        var curvePath = Path()
                        for i in 0...samples {
                            let x = padX + w * CGFloat(i) / CGFloat(samples)
                            let val = sampledValues[i][comp]
                            let normY = (val - minV) / span
                            let y = padY + h * CGFloat(1.0 - normY)
                            if i == 0 { curvePath.move(to: CGPoint(x: x, y: y)) } else { curvePath.addLine(to: CGPoint(x: x, y: y)) }
                        }
                        context.stroke(curvePath, with: .color(colors[comp % colors.count]), lineWidth: 1.75)
                    }

                    // Keyframe dots + tangent handles
                    for key in track.keyframes {
                        let fPos = TimeClock.ticksToFrame(key.tick, fps: fps)
                        let x = padX + w * CGFloat((fPos - Double(startF)) / Double(max(1, endF - startF)))
                        let firstVal: Double
                        switch key.value {
                        case .scalar(let s): firstVal = s
                        case .vec3(let v): firstVal = v.x
                        case .quat(let q): firstVal = q.toEulerXYZDegrees().x
                        }
                        let y = padY + h * CGFloat(1.0 - (firstVal - minV) / span)
                        let rect = CGRect(x: x - 4, y: y - 4, width: 8, height: 8)
                        context.fill(Path(ellipseIn: rect), with: .color(.yellow))

                        if key.interpolation == .cubicHermite, let outT = key.outTangent?.first {
                            var handle = Path()
                            handle.move(to: CGPoint(x: x, y: y))
                            handle.addLine(to: CGPoint(x: x + 22, y: y - CGFloat(outT / span) * 20))
                            context.stroke(handle, with: .color(.orange), lineWidth: 1.2)
                        }
                    }

                    // Playhead
                    let playX = padX + w * CGFloat(Double(editorState.currentFrame - startF) / Double(max(1, endF - startF)))
                    var ph = Path()
                    ph.move(to: CGPoint(x: playX, y: padY))
                    ph.addLine(to: CGPoint(x: playX, y: padY + h))
                    context.stroke(ph, with: .color(.accentColor), lineWidth: 1.5)
                }
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            let padX: CGFloat = 20
                            let w = max(20.0, 560.0)
                            let frac = max(0.0, min(1.0, Double((value.location.x - padX) / w)))
                            let targetFrame = startF + Int((frac * Double(max(1, endF - startF))).rounded())
                            if editorState.currentFrame != targetFrame {
                                editorState.currentFrame = targetFrame
                                editorState.reevaluateScene()
                            }
                        }
                )
            } else {
                Text("Select an animated track to inspect its value curves.")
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
