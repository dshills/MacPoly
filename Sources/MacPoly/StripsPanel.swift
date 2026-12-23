import PolyCore
import SwiftUI

/// Layers of strips. Each strip plays another clip, or this clip's own keys, for a while.
struct StripsPanel: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    @State private var tool = StripTool()
    @State private var showsDetails = false

    var body: some View {
        if let clip = editor.activeClip {
            let layers = clip.action?.layers ?? []
            VStack(spacing: 0) {
                if layers.isEmpty { empty(clip) } else {
                    bar(clip)
                    Divider()
                    ScrollView(.vertical) {
                        HStack(alignment: .top, spacing: 0) {
                            VStack(spacing: 0) {
                                Color.clear.frame(height: StripRows.lane)
                                ForEach(layers.reversed()) { layer in
                                    StripLayerName(layer: layer, tool: tool, editor: editor).frame(height: StripRows.height)
                                }
                            }
                            .frame(width: TimelineViewState.labelWidth)
                            StripCanvas(editor: editor, tool: tool, colors: colors)
                                .frame(height: max(StripRows.height(layers: layers.count), 80))
                                .clipped()
                        }
                    }
                    .scrollIndicators(.automatic)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            .onDisappear { tool.cancel(editor: editor) }
        } else {
            message("No animation yet", "Add a key or an animation first. Then you can mix it with others here.") { EmptyView() }
        }
    }

    private func message(_ title: String, _ text: String, @ViewBuilder _ action: () -> some View) -> some View {
        VStack(spacing: 7) {
            Text(title).font(.system(size: 13, weight: .semibold))
            StudioHint(text).multilineTextAlignment(.center).frame(maxWidth: 460)
            action()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func empty(_ clip: AnimationClip) -> some View {
        message("Mix animations here", "A strip plays an animation for a while. Put strips one after another, or on layers to blend a wave over a walk. The keys of ‘\(clip.name)’ stay as the bottom layer.") {
            addMenu(clip, title: "Add Strip").buttonStyle(.studioPrimary).fixedSize()
        }
    }

    // MARK: - Actions

    private func addMenu(_ clip: AnimationClip, title: String) -> some View {
        Menu {
            Section("Play on a new layer, from frame \(editor.currentFrame)") {
                ForEach(editor.snapshot.clips.values.sorted { ($0.name, $0.id) < ($1.name, $1.id) }) { source in
                    Button(source.id == clip.id ? "\(source.name) (its own keys)" : source.name) {
                        tool.perform(.add(source.id, layer: nil, at: clip.tick(atFrame: editor.currentFrame)), editor: editor)
                    }
                }
            }
        } label: { Label(title, systemImage: "plus") }
        .menuIndicator(.hidden)
        .help("Play another animation inside this one")
        .accessibilityIdentifier("macpoly.strips.add")
    }

    private func bar(_ clip: AnimationClip) -> some View {
        let chosen = tool.strips(in: clip), none = chosen.isEmpty
        func button(_ title: String, _ symbol: String, _ help: String, icons: Bool, _ action: @escaping () -> Void) -> some View {
            Button(action: action) {
                HStack(spacing: 4) {
                    Image(systemName: symbol)
                    if !icons { Text(title) }
                }
            }
            .help(help).accessibilityLabel(title).disabled(none)
            .accessibilityIdentifier("macpoly.strips.\(title.lowercased().replacingOccurrences(of: " ", with: ""))")
        }
        func content(icons: Bool) -> some View {
            HStack(spacing: 8) {
                addMenu(clip, title: "Add Strip").fixedSize()
                Divider().frame(height: 16)
                button("Split", "scissors", "Cut the selected strip at the playhead", icons: icons) {
                    tool.perform(.split(tool.selection, at: clip.tick(atFrame: editor.currentFrame)), editor: editor)
                }
                button("Duplicate", "plus.square.on.square", "Place a copy after the selected strip", icons: icons) {
                    tool.perform(.duplicate(tool.selection), editor: editor)
                }
                button("Delete", "trash", "Remove the selected strip. The animation it plays stays.", icons: icons) {
                    tool.perform(.delete(tool.selection), editor: editor)
                }
                Spacer(minLength: 8)
                if none, !icons { StudioHint("Select a strip to change it.").fixedSize() }
                button("Details", "slider.horizontal.3", "Exact times, strength, speed and repeats", icons: false) { showsDetails = true }
                    .popover(isPresented: $showsDetails, arrowEdge: .top) {
                        if let strip = tool.strips(in: clip).first {
                            StripDetails(strip: strip, clip: clip, editor: editor, tool: tool)
                        }
                    }
                    .disabled(chosen.count != 1)
                Button { if let strip = chosen.first { tool.editKeys(of: strip, editor: editor) } } label: { Label("Edit Keys", systemImage: "diamond") }
                    .buttonStyle(.studioPrimary)
                    .disabled(chosen.count != 1)
                    .help("Open the keys of this strip. Only this strip plays until you are done.")
                    .accessibilityIdentifier("macpoly.strips.editKeys")
            }
        }
        return ViewThatFits(in: .horizontal) { content(icons: false); content(icons: true) }
            .controlSize(.small)
            .font(.system(size: 11.5))
            .padding(.horizontal, 12)
            .frame(height: 34)
    }
}

private struct StripLayerName: View {
    @Environment(\.studioColors) private var colors
    let layer: ActionLayer
    let tool: StripTool
    let editor: DocumentEditorState
    @State private var name = ""
    @FocusState private var editing: Bool

    var body: some View {
        HStack(spacing: 5) {
            TextField("Layer", text: $name)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5, weight: .semibold))
                .focused($editing)
                .onSubmit { rename() }
                .onChange(of: editing) { _, now in if !now { rename() } }
                .onChange(of: layer.name, initial: true) { _, now in name = now }
                .opacity(layer.muted ? 0.5 : 1)
                .accessibilityLabel("Layer name")
            toggle("Mute", layer.muted, .orange, "Silence this layer") { .muteLayer(layer.id, $0) }
            toggle("Solo", layer.solo, .yellow, "Play only this layer") { .soloLayer(layer.id, $0) }
        }
        .padding(.leading, 12).padding(.trailing, 8)
        .frame(maxHeight: .infinity)
        .overlay(alignment: .bottom) { Rectangle().fill(.primary.opacity(0.09)).frame(height: 1) }
    }

    private func rename() {
        guard name != layer.name else { return }
        if !tool.perform(.renameLayer(layer.id, name), editor: editor) { name = layer.name }
    }

    private func toggle(_ title: String, _ on: Bool, _ color: Color, _ help: String, _ edit: @escaping (Bool) -> StripEdit) -> some View {
        Button { tool.perform(edit(!on), editor: editor) } label: {
            Text(title).font(.system(size: 10, weight: .semibold))
                .foregroundStyle(on ? Color.black : .secondary)
                .padding(.horizontal, 6).frame(height: 18)
                .background(on ? color : Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain).help(help)
        .accessibilityLabel("\(title) \(layer.name)").accessibilityValue(on ? "On" : "Off")
    }
}

/// Exact values of one strip.
struct StripDetails: View {
    let strip: ActionStrip
    let clip: AnimationClip
    let editor: DocumentEditorState
    let tool: StripTool
    @State private var strength = 1.0

    private var source: AnimationClip? { editor.snapshot.clips[strip.clipID] }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(source?.name ?? "Strip").font(.system(size: 13, weight: .semibold))
            Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
                GridRow { frame("Start", strip.start) { change, tick in change.end += tick - change.start; change.start = tick }
                    frame("End", strip.end) { $0.end = $1 } }
                GridRow { frame("Fade in", strip.blendIn) { $0.blendIn = $1 }; frame("Fade out", strip.blendOut) { $0.blendOut = $1 } }
                GridRow {
                    Text("Repeats").foregroundStyle(.secondary)
                    Stepper("\(strip.repeats)", value: value(\.repeats), in: 1...4096).accessibilityLabel("Repeats")
                    Text("Direction").foregroundStyle(.secondary)
                    Toggle("Backwards", isOn: value(\.reversed)).toggleStyle(.checkbox).fixedSize()
                }
                GridRow {
                    Text("Blend").foregroundStyle(.secondary)
                    Picker("Blend", selection: value(\.mix)) {
                        ForEach(ActionMix.allCases, id: \.self) { Text($0.rawValue.capitalized).tag($0) }
                    }.labelsHidden().frame(width: 110)
                    Text("Playback").foregroundStyle(.secondary)
                    Toggle("Muted", isOn: value(\.muted)).toggleStyle(.checkbox)
                }
                GridRow {
                    Text("Strength").foregroundStyle(.secondary)
                    Slider(value: $strength, in: 0...1) { if !$0 { commit { $0.influence = strength } } }
                        .gridCellColumns(2).accessibilityLabel("Strength")
                    Text("\(Int((strength * 100).rounded()))%").monospacedDigit()
                }
            }
            if let source { sourceRows(source) }
            StudioHint(strip.mix == .replace ? "Replace covers the layers below while this strip plays." : "This strip blends with the layers below.")
        }
        .font(.system(size: 12))
        .controlSize(.small)
        .padding(16)
        .frame(width: 400)
        .onChange(of: strip.influence, initial: true) { _, now in strength = now }
    }

    /// Which part of the animation plays, and on which object.
    @ViewBuilder private func sourceRows(_ source: AnimationClip) -> some View {
        Divider()
        Text("From ‘\(source.name)’").font(.system(size: 11.5, weight: .semibold))
        Grid(alignment: .leading, horizontalSpacing: 10, verticalSpacing: 8) {
            GridRow {
                frame("First frame", strip.sourceStart, in: source) { $0.sourceStart = $1 }
                frame("Last frame", strip.sourceEnd, in: source) { $0.sourceEnd = $1 }
            }
            GridRow {
                Text("Moves").foregroundStyle(.secondary)
                Menu(slotName) {
                    Button("Everything It Animates") { commit { $0.slot = nil } }
                    ForEach(Set(source.tracks.map(\.target.objectID)).filter { editor.snapshot.objects[$0] != nil }.sorted(), id: \.self) { from in
                        Menu("Put the Motion of \(name(from)) On") {
                            ForEach(editor.snapshot.objectOrder, id: \.self) { target in
                                Button(name(target)) { commit { $0.slot = .init(source: from, target: target) } }
                            }
                        }
                    }
                }
                .gridCellColumns(3)
                .accessibilityLabel("Moves").accessibilityValue(slotName)
                .accessibilityIdentifier("macpoly.strips.slot")
            }
            GridRow {
                Text("Grow").foregroundStyle(.secondary)
                Toggle("Strength rises over the whole strip", isOn: Binding(get: { !strip.influenceKeys.isEmpty }, set: { on in
                    commit { $0.influenceKeys = on ? [.init(offset: 0, value: 0), .init(offset: $0.end - $0.start, value: 1)] : [] }
                }))
                .toggleStyle(.checkbox).gridCellColumns(3)
            }
        }
    }

    private func name(_ id: ObjectID) -> String { editor.snapshot.objects[id]?.name ?? "Missing object" }
    private var slotName: String { strip.slot.map { "\(name($0.source)) → \(name($0.target))" } ?? "Everything It Animates" }

    private func commit(_ change: (inout ActionStrip) -> Void) {
        var next = strip
        change(&next)
        if next != strip { tool.perform(.update(next), editor: editor) }
    }

    private func value<Value>(_ path: WritableKeyPath<ActionStrip, Value>) -> Binding<Value> {
        Binding(get: { strip[keyPath: path] }, set: { new in commit { $0[keyPath: path] = new } })
    }

    @ViewBuilder private func frame(_ title: String, _ tick: Int64, in timing: AnimationClip? = nil, _ change: @escaping (inout ActionStrip, Int64) -> Void) -> some View {
        let clip = timing ?? self.clip
        Text(title).foregroundStyle(.secondary)
        TextField(title, value: Binding(get: { clip.nearestFrame(atTick: tick) }, set: { frame in
            // Typing the frame that already shows keeps a time between frames.
            guard frame != clip.nearestFrame(atTick: tick) else { return }
            commit { change(&$0, clip.tick(atFrame: min(max(frame, -1_000_000), 1_000_000_000))) }
        }), format: .number.grouping(.never))
        .textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 74)
    }
}

/// Shows while the keys of a strip are open, whichever tab is in front.
struct OpenStripBanner: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState

    var body: some View {
        if let clip = editor.activeClip, let strip = clip.openStrip {
            let name = editor.snapshot.clips[strip.clipID]?.name ?? "this strip"
            let uses = editor.snapshot.clips.values.flatMap { $0.action?.layers.flatMap(\.strips) ?? [] }.filter { $0.clipID == strip.clipID }.count
            let sharing = uses == 2 ? " Both strips that play it change." : uses > 2 ? " All \(uses) strips that play it change." : ""
            HStack(spacing: 9) {
                Image(systemName: "diamond.fill").font(.system(size: 11))
                Text("Only this strip plays").font(.system(size: 12.5, weight: .semibold))
                Text("You are editing the keys of ‘\(name)’.\(sharing)")
                    .font(.system(size: 11.5)).opacity(0.85).lineLimit(1)
                Spacer(minLength: 8)
                Button { done(clip) } label: {
                    Text("Done").font(.system(size: 12, weight: .semibold)).foregroundStyle(colors.accent)
                        .padding(.horizontal, 14).frame(height: 22)
                        .background(colors.onAccent, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                }
                .buttonStyle(.plain)
                .help("Play all strips again")
                .accessibilityIdentifier("macpoly.strips.done")
            }
            .foregroundStyle(colors.onAccent)
            .padding(.horizontal, 12).frame(height: 32)
            .background(colors.accent)
            .accessibilityElement(children: .contain)
            .accessibilityIdentifier("macpoly.strips.banner")
        }
    }

    private func done(_ clip: AnimationClip) {
        do {
            if editor.commit(try editor.snapshot.command(for: .editKeys(nil), clipID: clip.id).command) { editor.timeline.tab = .strips }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }
}
