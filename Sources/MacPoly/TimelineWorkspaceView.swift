import SwiftUI
import PolyCore
import PolyEvaluation

// MARK: - Timeline, Dope Sheet & Value Curves Workspace (ANIM-01 / ANIM-02)

public struct TimelineWorkspaceView: View {
    @Environment(\.studioColors) private var colors
    @Bindable var editorState: DocumentEditorState
    @State private var showsEasing = false
    @State private var showsModifiers = false
    @State private var heightBefore: Double?
    @State private var newClipName: String = "Turn"
    @State private var browsingKeys = false
    @FocusState private var keyButtonFocused: Bool
    @State private var editingClip = false
    @State private var showingCreateClipPopover: Bool = false

    public init(editorState: DocumentEditorState) {
        self.editorState = editorState
    }

    public var body: some View {
        VStack(spacing: 0) {
            ViewThatFits(in: .horizontal) {
                ForEach(Room.allCases, id: \.self) { room in
                    HStack(spacing: 0) {
                        transportBar(room)
                        tabs
                    }
                }
                // In a narrow window the tools scroll and the tabs stay in reach.
                HStack(spacing: 0) {
                    ScrollView(.horizontal, showsIndicators: false) { transportBar(.small) }
                    StudioHairlineDivider(length: 18).padding(.trailing, 8)
                    tabs
                }
            }
            .fixedSize(horizontal: false, vertical: true)
            PhysicsTimelineStrip(editor: editorState)
            if let warn = editorState.pendingTemporaryPoseWarning {
                HStack(spacing: 8) {
                    Image(systemName: "key.fill").foregroundStyle(.orange)
                    Text(warn).font(.caption)
                    Spacer()
                    Button("Add Key") { editorState.insertKeyframeForActiveSelection(as: .standard) }
                        .controlSize(.mini)
                        .buttonStyle(.studioPrimary)
                    Button("Dismiss") { editorState.pendingTemporaryPoseWarning = nil }
                        .controlSize(.mini)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Color.orange.opacity(0.14))
            }

            StripBanner(editor: editorState)
            KeyRefusalBanner(editor: editorState)
            if editorState.timeline.tab != .strips { keyBar }
            rulerRow
            Divider()
            if editorState.timeline.tab == .strips { StripsTab(editor: editorState) } else { canvas }
        }
        .background(colors.sidebar)
        .overlay(alignment: .top) { resizeHandle }
        .sheet(isPresented: $browsingKeys, onDismiss: { keyButtonFocused = true }) {
            if let source = TimelineSource.keys(editorState) { KeyframeBrowser(editor: editorState, clip: source.clip) }
        }
        .background {
            // The Strips tab has no room for this button, but its shortcut works on every tab.
            if editorState.timeline.tab == .strips {
                exactValues.opacity(0).allowsHitTesting(false).accessibilityHidden(true)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.timeline.root")
    }

    // MARK: - Transport & Clip Bar

    /// What the tools leave out as the window gets narrower: first the seconds, then the words on one button.
    private enum Room: CaseIterable { case wide, medium, small }

    private func transportBar(_ room: Room) -> some View {
        let clips = Array(editorState.snapshot.clips.values).sorted { $0.name < $1.name }
        let active = editorState.activeClip
        let shown = editorState.snapshot.shownFrames, startF = shown.lowerBound, endF = shown.upperBound
        let fps = active?.preciseFPS ?? 24

        return HStack(spacing: 8) {
            Picker("Clip", selection: Binding<ClipID?>(
                get: { active?.id },
                set: { editorState.showClip($0) }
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
                            let clip = editorState.snapshot.newClip(name: newClipName.isEmpty ? "Animation" : newClipName)
                            var render = editorState.snapshot.renderSettings
                            render.activeClipID = clip.id
                            _ = editorState.commit(.batch(commands: [.createClip(clip: clip), .updateRenderSettings(render)], label: "New Animation"))
                            showingCreateClipPopover = false
                        }
                        .buttonStyle(.studioPrimary)
                    }
                }
                .padding(12)
                .escapeCloses($showingCreateClipPopover)
            }

            if let clip = active {
                Button { editingClip = true } label: {
                    if room == .small { Image(systemName: "gearshape") } else { Text("Rate and Bake…") }
                }
                    .accessibilityLabel("Rate and Bake…")
                    .help("Set the frame rate, read a motion path in numbers, or bake the mix into a new animation")
                    .accessibilityIdentifier("macpoly.timeline.actions")
                    .sheet(isPresented: $editingClip) { ActionEditor(editor: editorState, clip: clip) }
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
                // The ruler counts the frames of an open strip, this field those of the shot.
                Text(active?.openStrip == nil ? "Frame" : "Shot frame").foregroundStyle(.secondary)
                TextField("Frame", value: Binding(get: { editorState.currentFrame }, set: { editorState.goToTypedFrame($0) }), format: .number.grouping(.never))
                    // Return gives the keyboard back to the canvas, so that G does not land in the field.
                    .onSubmit { editorState.workspaceSplit.focusViewport() }
                    .accessibilityLabel("Current animation frame")
                    .textFieldStyle(.roundedBorder)
                    .multilineTextAlignment(.trailing)
                    .frame(width: 52)
                    .accessibilityIdentifier("macpoly.timeline.currentFrameField")
                Text(TimelineViewState.rangeText(shown, at: editorState.currentFrame)).foregroundStyle(.secondary)
                if room == .wide { Text(String(format: "%.2f s", Double(editorState.currentFrame - startF) / max(fps, 0.001)))
                    .foregroundStyle(.tertiary).frame(width: 52, alignment: .leading)
                    .help(editorState.isPlaying ? String(format: "Playing at %.1f of %.3f frames a second", editorState.actualFPS, fps) : "Time from the start") }
            }
            .font(.system(size: 12).monospacedDigit())
            .fixedSize()

            StudioHairlineDivider(length: 18)

            Button { editorState.insertKeyframeForActiveSelection() } label: {
                HStack(spacing: 6) {
                    Image(systemName: "diamond.fill").font(.system(size: 9))
                    Text("Add Key")
                    StudioKeycap("K")
                }
            }
            .help(editorState.keyChoice == .standard ? "Remember the pose of the selected object at this frame" : "Add a key for \(editorState.snapshot.name(of: editorState.keyChoice)) at this frame")
            .accessibilityLabel("Add Key")
            .accessibilityIdentifier("macpoly.timeline.insertKey")
            KeyChoiceMenu(editor: editorState)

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
            .help(editorState.keyChoice == .standard ? "While this is on, moving an object adds a key for you" : "While this is on, a change adds keys for \(editorState.snapshot.name(of: editorState.keyChoice))")
            .accessibilityIdentifier("macpoly.timeline.autoKeyToggle")

            Spacer(minLength: 12)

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
        }
        .font(.system(size: 12))
        .padding(.leading, 12).padding(.trailing, 8)
        .padding(.vertical, 8)
    }

    private var tabs: some View {
        StudioSegments(items: [.init(value: TimelineViewState.Tab.keys, title: "Keys", systemImage: "diamond", help: "When things change"),
                               .init(value: .curves, title: "Curves", systemImage: "point.topleft.down.to.point.bottomright.curvepath",
                                     help: "How fast things change"),
                               .init(value: .strips, title: "Strips", systemImage: "rectangle.stack", help: "Mix and layer animations")],
                       selection: editorState.timeline.tab, height: 22) { editorState.timeline.tab = $0 }
            .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .fixedSize()
            .accessibilityIdentifier("macpoly.timeline.viewModePicker")
            .font(.system(size: 12))
            .padding(.trailing, 12)
    }

    private func transport(_ name: String, _ symbol: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 12, weight: .semibold))
                .frame(width: 28, height: 28).contentShape(Rectangle())
        }
        .buttonStyle(.plain).foregroundStyle(.primary.opacity(0.8))
        .help(name).accessibilityLabel(name)
    }

    // MARK: - Time

    private var source: TimelineSource? {
        editorState.timeline.tab == .strips ? .shot(editorState) : .keys(editorState)
    }

    private var rulerRow: some View {
        let source = source
        return HStack(alignment: .top, spacing: 0) {
            Text(editorState.timeline.tab == .strips ? "Layers" : "What Moves")
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .frame(width: TimelineViewState.labelWidth, height: TimelineRuler.height, alignment: .leading)
            VStack(spacing: 0) {
                TimelineRuler(editor: editorState, source: source)
                if let source { MarkerRuler(editor: editorState, source: source) }
            }
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: {
                editorState.timeline.layout(width: $0, clip: self.source?.clip.id, frames: shownFrames)
            }
            .onChange(of: shownFrames) { layoutTime() }
            .onChange(of: source?.clip.id) { layoutTime() }
            .onChange(of: editorState.currentFrame) { _, frame in
                // The ruler of an open strip has a time of its own.
                if editorState.activeClip?.openStrip == nil { editorState.timeline.follow(frame) }
            }
        }
    }

    private func layoutTime() { editorState.timeline.layout(width: editorState.timeline.width, clip: source?.clip.id, frames: shownFrames) }

    private var shownFrames: ClosedRange<Int> { source.map { $0.clip.startFrame...max($0.clip.startFrame, $0.clip.endFrame) } ?? editorState.snapshot.shownFrames }

    // MARK: - Keys and curves

    private var keys: KeyEditSession { editorState.keys }

    private var keyBar: some View {
        @Bindable var keys = editorState.keys
        let isCurves = editorState.timeline.tab == .curves, isPosing = editorState.rig.isPosing(editorState)
        return HStack(spacing: 8) {
            Toggle(isPosing ? "Selected Bones" : "Only Selected", isOn: $keys.showsOnlySelected)
                .toggleStyle(.checkbox)
                .help(isPosing ? "Show only the keys of the bones you selected" : "Show only the keys of the objects you selected")
                .accessibilityIdentifier("macpoly.timeline.onlySelected")
                .frame(width: TimelineViewState.labelWidth - 20, alignment: .leading)

            if isCurves {
                HStack(spacing: 3) {
                    ForEach(0..<3, id: \.self) { axis in axisButton(axis) }
                }
                Toggle("Same Height", isOn: $keys.isNormalized)
                    .toggleStyle(.checkbox)
                    .help("Stretch every curve to the same height, to compare their timing")
                    .accessibilityIdentifier("macpoly.timeline.normalize")
                StudioHairlineDivider(length: 16)
            }

            Button("Easing", systemImage: "point.topleft.down.to.point.bottomright.curvepath") { showsEasing = true }
                .disabled(keys.easedSegments.isEmpty)
                .help(keys.easedSegments.isEmpty ? "Select a key first. Easing shapes the motion from it to the next key." : "How the motion gets from one key to the next")
                .popover(isPresented: $showsEasing, arrowEdge: .top) { EasingPicker(editor: editorState).environment(\.studioColors, colors).escapeCloses($showsEasing) }
                .accessibilityIdentifier("macpoly.timeline.easing")
            Button("Modifiers", systemImage: "waveform.path") { showsModifiers = true }
                .disabled(keys.clip == nil || keys.curves.isEmpty)
                .help("Add noise, waves or steps to a curve, and choose what happens after its last key")
                .popover(isPresented: $showsModifiers, arrowEdge: .top) { CurveModifierPanel(editor: editorState).environment(\.studioColors, colors).escapeCloses($showsModifiers) }
                .accessibilityIdentifier("macpoly.timeline.modifiers")

            exactValues
                .focused($keyButtonFocused)
                .accessibilityIdentifier("macpoly.timeline.keyframes")

            Text(hint(isCurves: isCurves))
                .foregroundStyle(.secondary).lineLimit(1).truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 6)
                .accessibilityIdentifier("macpoly.timeline.hint")

            Button("Fit All", systemImage: "arrow.left.and.right") { keys.fitAll() }
                .help("Show the whole animation (⇧F)")
            Button("Fit Selected", systemImage: "arrow.right.and.line.vertical.and.arrow.left") { keys.fitSelection() }
                .disabled(keys.selection.isEmpty)
                .help("Show the selected keys (F)")
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(.horizontal, 12)
        .frame(height: 30)
        .background(Color.primary.opacity(0.03))
    }

    private var exactValues: some View {
        Button("Exact Values…", systemImage: "number") {
            editorState.stopPlayback()
            browsingKeys = true
        }
        .keyboardShortcut("k", modifiers: [.command, .option])
        .disabled(TimelineSource.keys(editorState)?.clip.tracks.isEmpty ?? true)
        .help("List the keys and type exact frames and values (⌥⌘K)")
    }

    private func axisButton(_ axis: Int) -> some View {
        let isOn = keys.axes.contains(axis), name = ["X", "Y", "Z"][axis]
        let tint = Color(nsColor: KeyCanvasColors(isLight: colors.isLight).axis(axis))
        return Button {
            if isOn { keys.axes.remove(axis) } else { keys.axes.insert(axis) }
        } label: {
            Text(name).font(.system(size: 11, weight: .bold))
                .foregroundStyle(isOn ? (colors.isLight ? Color.white : .black) : tint)
                .frame(width: 22, height: 19)
                .background(isOn ? tint : tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help("Show or hide \(name)")
        .accessibilityLabel("\(name) curves")
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }

    /// One thing worth knowing now: what is selected, or what to do.
    private func hint(isCurves: Bool) -> String {
        let count = keys.selection.count
        if isCurves, keys.wantedCurves > KeyEditSession.maximumShown {
            return "Showing \(KeyEditSession.maximumShown) of \(keys.wantedCurves) curves. Click names on the left to choose."
        }
        if isCurves, count > 0, keys.selectsOnlyRotation {
            return "Rotation takes the shortest turn, so it has no handles. Drag its keys or choose an easing."
        }
        if count == 0 { return isCurves ? "Drag a key to change its time or value. Click a name to show only that curve." : "Drag keys to move them. Drag from an empty place to select several." }
        let what = count == 1 ? "1 key selected" : "\(count.formatted()) keys selected"
        if isCurves { return what + (keys.speed == .smooth ? ". Drag a handle to bend the curve, with ⌥ to bend one side." : ". Choose Smooth in Easing to get handles.") }
        return what + (count == 1 ? ". Hold ⌥ while dragging to copy." : ". Drag an end of the selection to stretch it.")
    }

    private var canvas: some View {
        KeyCanvas(editor: editorState, colors: colors)
            .overlay {
                if keys.rows.isEmpty { emptyMessage }
            }
    }

    private var emptyMessage: some View {
        VStack(spacing: 5) {
            if keys.showsOnlySelected, !keys.curves.isEmpty {
                Text("The selection has no keys").font(.system(size: 13, weight: .semibold))
                StudioHint("Select something else, or turn off \(editorState.rig.isPosing(editorState) ? "Selected Bones" : "Only Selected") to see every key.")
            } else {
                Text("Nothing moves yet").font(.system(size: 13, weight: .semibold))
                StudioHint("Select an object and add a key. Go to another frame, move the object and add another key. MacPoly fills in the motion between them.")
            }
        }
        .multilineTextAlignment(.center).frame(maxWidth: 460)
        .padding(.leading, TimelineViewState.labelWidth)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(false)
    }

    // MARK: - Height

    /// The top edge makes the timeline taller, for many rows or detailed curves.
    private var resizeHandle: some View {
        Capsule().fill(Color.primary.opacity(0.22)).frame(width: 36, height: 3)
            .frame(maxWidth: .infinity).frame(height: 7)
            .contentShape(Rectangle())
            .pointerStyle(.rowResize)
            .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { drag in
                let start = heightBefore ?? editorState.preferences.timelineHeight
                heightBefore = start
                editorState.preferences.timelineHeight = min(max(start - drag.translation.height, 180), 900)
            }.onEnded { _ in heightBefore = nil })
            .help("Drag to make the timeline taller")
            .accessibilityLabel("Timeline height")
            .accessibilityValue("\(Int(editorState.preferences.timelineHeight)) points")
            .accessibilityAdjustableAction { direction in
                let next = editorState.preferences.timelineHeight + (direction == .increment ? 40 : -40)
                editorState.preferences.timelineHeight = min(max(next, 180), 900)
            }
            .accessibilityIdentifier("macpoly.timeline.resize")
    }
}
