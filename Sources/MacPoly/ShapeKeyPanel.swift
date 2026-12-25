import PolyCore
import SwiftUI
import simd

/// The shapes of a mesh as pictures, each with its slider. The first picture is the base shape.
struct ShapeKeyPanel: View {
    @Bindable var editor: DocumentEditorState
    let object: SceneObject
    @Environment(\.studioColors) private var colors
    @State private var renaming: ShapeKeyID?
    @State private var draft = ""
    @FocusState private var typing: Bool

    private var tool: ShapeKeyTool { editor.shapes }
    /// The document and not the stand-in that the canvas shows while a key is shaped.
    private var data: MeshObjectData? { editor.committedSnapshot.objects[object.id]?.kind.meshData }
    private var keys: [ShapeKey] { editor.history.effectiveSnapshot.objects[object.id]?.kind.meshData?.shapeKeys ?? [] }
    private var worn: [MaterialResource?] { data?.materialSlots.map { $0.flatMap { editor.committedSnapshot.materials[$0] } } ?? [] }
    private var mesh: MeshHandle? { data.flatMap { editor.committedSnapshot.meshes[$0.meshID] } }

    var body: some View {
        StudioSection("Shape Keys", systemImage: "face.smiling", count: keys.count) {
            if keys.isEmpty {
                StudioHint("Make a smile, a blink or any other shape. The base shape stays as it is, and a slider mixes each new shape in.")
                HStack {
                    newShape(prominent: true)
                    presets
                }
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)], spacing: 12) {
                    baseTile
                    ForEach(keys) { tile($0) }
                }
                HStack { newShape(prominent: false); presets; Spacer(minLength: 0) }
                if let key = tool.chosen.flatMap(keys.key) { details(key) }
                sliders
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.inspector.shapeKeys")
    }

    @ViewBuilder
    private func newShape(prominent: Bool) -> some View {
        let button = Button { tool.addAndShape(object.id, editor: editor) } label: { Label("New Shape", systemImage: "plus") }
            .help("Add a shape and start moving its points. Switch to Sculpt to use brushes")
            .accessibilityIdentifier("macpoly.inspector.shapeKeys.new")
        if prominent { button.buttonStyle(.studioPrimary) } else { button.controlSize(.small) }
    }

    private var presets: some View {
        Menu {
            let mix = keys.effective(keys.map { tool.weight($0, editor: editor) })
            if mix.contains(where: { $0 != 0 }) {
                Button("New Shape from This Mix") {
                    tool.perform(.add(name: "Mix", mix: Dictionary(uniqueKeysWithValues: zip(keys.map(\.id), mix))), on: object.id, editor: editor)
                }
                Divider()
            }
            Button("Inflate") { editor.addInflateShapeKeyToActiveMesh() }.accessibilityIdentifier("macpoly.inspector.shapeKeys.addInflate")
            Button("Taper") { editor.addTaperShapeKeyToActiveMesh() }.accessibilityIdentifier("macpoly.inspector.shapeKeys.addTaper")
        } label: { Text("Start From") }
            .menuStyle(.borderlessButton).fixedSize().controlSize(.small)
            .help("Start from a ready-made shape, or from the shapes that are mixed in now")
    }

    // MARK: - Tiles

    private var baseTile: some View {
        let active = editor.selection.activeObjectID == object.id && editor.selection.mode != .object && !tool.isShaping(editor)
        return VStack(spacing: 5) {
            picture(nil, badge: active ? "Editing" : nil, chosen: active) {
                if tool.isShaping(editor) { tool.finishShaping(editor, leavingMode: false) } else if editor.selection.mode == .object { editor.setInteractionMode(.edit) }
            }
            .help("The base shape. Click to edit it. Every shape key builds on it")
            Text("Base").font(.system(size: 11, weight: .semibold))
            Text("Always on").font(.system(size: 10.5)).foregroundStyle(.tertiary).frame(height: 18)
        }
        .accessibilityElement(children: .contain).accessibilityIdentifier("macpoly.inspector.shapeKeys.base")
    }

    private func tile(_ key: ShapeKey) -> some View {
        let shaping = tool.shapedKey(editor)?.id == key.id, driven = tool.isDriven(key.id, of: object.id, editor: editor)
        let weight = tool.weight(key, editor: editor), total = tool.total(key, editor: editor), helped = abs(total - weight) > 0.005 && !tool.isShaping(editor)
        let off = key.isMuted || keys.contains { $0.isSolo && $0.id != key.id }
        return VStack(spacing: 5) {
            picture(key, badge: shaping ? "Editing" : key.isSolo ? "Alone" : key.isMuted ? "Off" : nil, chosen: shaping || tool.chosen == key.id) {
                tool.chosen = tool.chosen == key.id && !shaping ? nil : key.id
            }
            .simultaneousGesture(TapGesture(count: 2).onEnded { tool.shape(key.id, of: object.id, editor: editor) })
            .opacity(off ? 0.5 : 1)
            .contextMenu { actions(key) }
            .help("\(key.name). Click for its settings, or double-click to edit the shape")
            name(key)
            HStack(spacing: 4) {
                Slider(value: Binding(get: { weight }, set: { tool.setWeight($0, of: key, on: object.id, editor: editor) }), in: key.range) {
                    if $0 { tool.beginDrag() } else { tool.endDrag(editor) }
                }
                .controlSize(.mini)
                .overlay(alignment: .bottomLeading) {
                    if helped {
                        GeometryReader { geo in
                            let span = key.range.upperBound - key.range.lowerBound
                            Capsule().fill(Color.orange).frame(width: max(3, geo.size.width * min(1, max(0, (total - key.range.lowerBound) / span))), height: 2.5)
                        }
                        .frame(height: 2.5).offset(y: 3).allowsHitTesting(false)
                    }
                }
                .disabled(driven || off || tool.isShaping(editor))
                .help(driven ? "A driver sets this shape" : tool.isShaping(editor) ? "Choose Done above the canvas to mix shapes again" : helped ? "\(Int((weight * 100).rounded()))% here, \(Int((total * 100).rounded()))% with the face sliders" : "\(Int((weight * 100).rounded()))%")
                .accessibilityLabel(key.name).accessibilityValue("\(Int((weight * 100).rounded())) percent")
                .accessibilityIdentifier("macpoly.inspector.shapeKeys.slider.\(key.name)")
                KeyDiamond(here: tool.isKeyed(key.id, of: object.id, here: true, editor: editor),
                           elsewhere: tool.isKeyed(key.id, of: object.id, here: false, editor: editor), name: key.name, frame: editor.currentFrame) {
                    tool.setWeight(weight, of: key, on: object.id, key: true, editor: editor)
                }
                .disabled(tool.isShaping(editor))
                .accessibilityIdentifier("macpoly.inspector.shapeKeys.keyframe.\(key.name)")
            }
            .frame(height: 18)
        }
    }

    private func picture(_ key: ShapeKey?, badge: String?, chosen: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Group {
                if let mesh, let base = data?.shownShapeKeys() {
                    let mark = tool.signature(key.flatMap { base.key($0.id) }, keys: base, mesh: mesh, revision: editor.committedSnapshot.revision)
                    let sculpt = data.flatMap { editor.committedSnapshot.sculpts[$0.meshID] }.flatMap { $0.activeLevel > 0 ? $0 : nil }
                    StudioThumbnail(key: "shape.\(mark).\(base.count).\(worn.hashValue).\(sculpt?.surface.contentHashHex ?? "")", group: "shape.\(object.id.uuidString).\(key?.id.uuidString ?? "base")", symbol: "face.smiling") {
                        let id = key?.id
                        let used = worn.reduce(into: Set<ImageID>()) { if let material = $1 { $0.formUnion(material.referencedImageIDs) } }
                        return .shape({
                            guard let sculpt else { return try Self.shaped(mesh, base, id) }
                            return try Self.shaped(sculpt.surface, sculpt.carrying(base, cage: mesh, onto: sculpt.surface), id)
                        }, around: Self.region(mesh, base), slots: worn,
                                      images: editor.committedSnapshot.images.filter { used.contains($0.key) })
                    }
                }
            }
            .padding(3)
            .frame(height: 92)
            .background(Color.primary.opacity(0.055))
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .strokeBorder(chosen ? colors.accent : Color.primary.opacity(0.07), lineWidth: chosen ? 2.5 : 1)
            }
            .overlay(alignment: .topLeading) {
                if let badge {
                    Text(badge).font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(badge == "Editing" ? colors.onAccent : Color.primary)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(badge == "Editing" ? AnyShapeStyle(colors.accent) : AnyShapeStyle(.regularMaterial), in: Capsule())
                        .padding(5)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(key?.name ?? "Base Shape").accessibilityValue(badge ?? "")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }

    nonisolated private static func shaped(_ mesh: MeshHandle, _ keys: [ShapeKey], _ id: ShapeKeyID?) throws -> MeshHandle {
        guard let id else { return mesh }
        let full = keys.fullShape(id)
        guard let bent = mesh.bent(to: mesh.vertices.map({ SIMD3(pgVec3d: $0.position) + (full[$0.id] ?? .zero) })) else {
            throw PolyCoreError.invalidOperation("This shape folds the surface flat, so it has no picture.")
        }
        return bent
    }

    /// The part of the mesh that its shapes change, so that a face on a whole body fills the picture.
    nonisolated private static func region(_ mesh: MeshHandle, _ keys: [ShapeKey]) -> BoundingBox3d {
        let ids = keys.reduce(into: Set<UInt64>()) { $0.formUnion($1.vertexDeltas.keys) }
        let all = mesh.bounds, box = BoundingBox3d(points: mesh.vertices.compactMap { ids.contains($0.id) ? SIMD3(pgVec3d: $0.position) : nil })
        guard !ids.isEmpty, box.isValid else { return all }
        let room = SIMD3(repeating: max(simd_length(box.max - box.min) * 0.45, all.diagonal * 0.04))
        return BoundingBox3d(min: simd_max(box.min - room, all.min), max: simd_min(box.max + room, all.max))
    }

    @ViewBuilder
    private func name(_ key: ShapeKey) -> some View {
        if renaming == key.id {
            TextField("Name", text: $draft).textFieldStyle(.roundedBorder).controlSize(.small).font(.system(size: 11)).focused($typing)
                .onSubmit { finishRenaming(key) }
                .onExitCommand { renaming = nil }
                .onChange(of: typing) { if !typing { finishRenaming(key) } }
                .onAppear { typing = true }
        } else {
            Text(key.name).font(.system(size: 11, weight: .medium)).lineLimit(1).truncationMode(.middle)
                .onTapGesture(count: 2) { rename(key) }
                .help("Double-click to rename")
        }
    }

    private func rename(_ key: ShapeKey) { draft = key.name; renaming = key.id }
    private func finishRenaming(_ key: ShapeKey) {
        guard renaming == key.id else { return }
        renaming = nil
        if draft != key.name { tool.perform(.rename(key.id, draft), on: object.id, editor: editor) }
    }

    // MARK: - What can be done with a shape

    @ViewBuilder
    private func actions(_ key: ShapeKey) -> some View {
        let run = { (action: ShapeKeyAction) in _ = tool.perform(action, on: object.id, editor: editor) }
        Button("Edit Shape") { tool.shape(key.id, of: object.id, editor: editor) }
        Button("Rename") { rename(key) }
        Button("Duplicate") { run(.duplicate(key.id)) }
        Button("Mirror to the Other Side") { run(.mirror(key.id)) }
        Divider()
        Button(key.isMuted ? "Turn On" : "Turn Off") { run(.mute(key.id, !key.isMuted)) }
        Button(key.isSolo ? "Show with the Others" : "Show Alone") { run(.solo(key.id, !key.isSolo)) }
        if let i = keys.firstIndex(where: { $0.id == key.id }) {
            Button("Move Earlier") { run(.move(key.id, to: i - 1)) }.disabled(i == 0)
            Button("Move Later") { run(.move(key.id, to: i + 1)) }.disabled(i == keys.count - 1)
        }
        Divider()
        Menu("Blend Into") {
            Button("Base Shape") { run(.blend(key.id, into: nil, amount: share(key))) }
            Divider()
            ForEach(keys.filter { $0.id != key.id }) { other in
                Button(other.name) { run(.blend(key.id, into: other.id, amount: share(key))) }
            }
        }
        let others = editor.selection.selectedObjectIDs.filter { $0 != object.id && editor.snapshot.objects[$0]?.kind.meshData != nil }
        Button(others.isEmpty ? "Copy to Another Object (select it too)" : "Copy to Selected Objects") { run(.copy([key.id], to: Array(others))) }
            .disabled(others.isEmpty)
        Button("Add Face Slider") { tool.addSliders(for: [key.id], on: object.id, editor: editor) }
        Divider()
        Button("Reset to Base") { run(.clear(key.id)) }
        Button("Delete", role: .destructive) { run(.remove([key.id])) }
            .accessibilityIdentifier("macpoly.inspector.shapeKeys.remove.\(key.name)")
    }

    /// As much as its slider shows now, or all of it when the slider is at zero.
    private func share(_ key: ShapeKey) -> Double {
        let shown = tool.weight(key, editor: editor)
        return abs(shown) < 1e-6 ? 1 : shown
    }

    private func details(_ key: ShapeKey) -> some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 8) {
                Text(key.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                Spacer(minLength: 4)
                Menu { actions(key) } label: { Image(systemName: "ellipsis.circle") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("More for \(key.name)").accessibilityLabel("More for \(key.name)")
            }
            HStack(spacing: 8) {
                if tool.shapedKey(editor)?.id == key.id {
                    Button("Done") { tool.finishShaping(editor) }.buttonStyle(.studioPrimary)
                } else {
                    Button("Edit Shape") { tool.shape(key.id, of: object.id, editor: editor) }.controlSize(.small)
                        .accessibilityIdentifier("macpoly.inspector.shapeKeys.edit")
                }
                Button("Mirror") { tool.perform(.mirror(key.id), on: object.id, editor: editor) }.controlSize(.small)
                    .help("Make the same shape on the other side, such as Smile Right from Smile Left")
                    .accessibilityIdentifier("macpoly.inspector.shapeKeys.mirror")
                Spacer(minLength: 0)
            }
            HStack(spacing: 8) {
                StudioCaption("Slider from")
                limit(key.range.lowerBound) { low in tool.perform(.setRange(key.id, min(low, key.range.upperBound - 0.01)...key.range.upperBound), on: object.id, editor: editor) }
                    .accessibilityLabel("Lowest value in percent")
                StudioCaption("to")
                limit(key.range.upperBound) { high in tool.perform(.setRange(key.id, key.range.lowerBound...max(high, key.range.lowerBound + 0.01)), on: object.id, editor: editor) }
                    .accessibilityLabel("Highest value in percent")
                Spacer(minLength: 0)
            }
            .help("Below 0% turns the shape around. Above 100% exaggerates it")
            if keys.count > 1 {
                HStack(spacing: 8) {
                    StudioCaption("Builds on")
                    Picker("Builds on", selection: Binding(get: { key.basis }, set: { tool.perform(.build(key.id, on: $0), on: object.id, editor: editor) })) {
                        Text("Base").tag(ShapeKeyID?.none)
                        ForEach(keys.filter { other in !keys.chain(other.id).contains { $0.id == key.id } }) { Text($0.name).tag(Optional($0.id)) }
                    }
                    .labelsHidden().controlSize(.small)
                }
                .help("A shape that builds on another adds only its own difference")
            }
            area(key)
        }
        .padding(10)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }

    @ViewBuilder
    private func area(_ key: ShapeKey) -> some View {
        let groups = data?.vertexGroups ?? [], group = key.area.flatMap { area in groups.first { $0.id == area.group } }
        HStack(spacing: 8) {
            StudioCaption("Works on")
            Menu(group?.name ?? "Whole Shape") {
                Button("Whole Shape") { tool.perform(.limit(key.id, to: .everywhere), on: object.id, editor: editor) }
                Divider()
                if !editor.selectedPoints(of: object.id).isEmpty {
                    Button("Only the Selection") { tool.limitToSelection(key.id, on: object.id, editor: editor) }
                }
                Button("Paint an Area…") { tool.paintArea(of: key.id, on: object.id, editor: editor) }.disabled(key.area != nil)
                if !groups.isEmpty {
                    Section("Groups") {
                        ForEach(groups) { other in
                            Button(other.name) { tool.perform(.limit(key.id, to: .group(other.id, inverted: key.area?.inverted ?? false)), on: object.id, editor: editor) }
                        }
                    }
                }
            }
            .controlSize(.small).fixedSize()
            .accessibilityLabel("Area of \(key.name)").accessibilityIdentifier("macpoly.inspector.shapeKeys.area")
            Spacer(minLength: 0)
        }
        .help("Let this shape change only one part of the mesh")
        if let group, let area = key.area {
            HStack(spacing: 8) {
                Button("Paint") { tool.paintArea(of: key.id, on: object.id, editor: editor) }
                    .help("Paint where this shape works").accessibilityIdentifier("macpoly.inspector.shapeKeys.area.paint")
                Button("Softer Edge") { editor.softenGroup(group.id, of: object.id) }.disabled(group.weights.isEmpty)
                    .help("Let the shape fade out further around the area").accessibilityIdentifier("macpoly.inspector.shapeKeys.area.soften")
                Spacer(minLength: 0)
            }
            .controlSize(.small)
            Toggle("Everywhere else", isOn: Binding(get: { area.inverted }, set: { tool.perform(.limit(key.id, to: .group(group.id, inverted: $0)), on: object.id, editor: editor) }))
                .toggleStyle(.checkbox).font(.system(size: 11.5)).help("Change what is outside the area instead")
                .accessibilityIdentifier("macpoly.inspector.shapeKeys.area.invert")
            if group.weights.isEmpty {
                StudioHint("This area is empty, so nothing changes yet. Paint it, or select points in Edit mode.")
            } else if tool.shapedKey(editor)?.id == key.id {
                StudioHint("While you edit, the whole shape shows. The area counts again when you are done.")
            }
        }
    }

    private func limit(_ value: Double, _ change: @escaping (Double) -> Void) -> some View {
        TextField("", value: Binding(get: { value * 100 }, set: { change(min(1000, max(-1000, $0)) / 100) }), format: .number.precision(.fractionLength(0...1)))
            .textFieldStyle(.roundedBorder).controlSize(.small).multilineTextAlignment(.trailing).frame(width: 56)
            .overlay(alignment: .leading) { Text("%").font(.system(size: 10)).foregroundStyle(.tertiary).padding(.leading, 5).allowsHitTesting(false) }
    }

    // MARK: - Face sliders

    @ViewBuilder
    private var sliders: some View {
        let controls = data?.faceControls ?? []
        Divider()
        HStack {
            StudioCaption("Face Sliders")
            Spacer(minLength: 0)
            if !controls.isEmpty {
                @Bindable var tool = tool
                Toggle("Arrange", isOn: $tool.arrangesSliders).toggleStyle(.button).controlSize(.small)
                    .help("Drag the sliders on the canvas to another place")
                Toggle("Show", isOn: $tool.showsSliders).toggleStyle(.switch).controlSize(.mini).font(.system(size: 11.5))
                    .help("Show the sliders beside the object")
            }
        }
        if controls.isEmpty { StudioHint("Put sliders beside the face and animate it right on the canvas.") }
        if data?.blinking != nil || data?.blinkKeys.isEmpty == false {
            VStack(alignment: .leading, spacing: 3) {
                Toggle(isOn: Binding(get: { data?.blinking != nil }, set: { tool.setBlinking($0, on: object.id, editor: editor) })) {
                    Text("Blinks by Itself").font(.system(size: 12)).frame(maxWidth: .infinity, alignment: .leading)
                }
                .toggleStyle(.switch).controlSize(.mini)
                .help("Close the eyes for a moment about every four seconds. Your own blinks and poses still work")
                .accessibilityIdentifier("macpoly.inspector.shapeKeys.blinks")
                if data?.blinking != nil {
                    if let clip = editor.activeClip {
                        if clip.blinkLength < Blinking.shortestClip { StudioHint("“\(clip.name)” is shorter than two seconds, so the eyes stay open in it.") }
                    } else if !editor.isPlaying {
                        StudioHint("Press Space over the canvas to see it.")
                    }
                }
            }
        }
        ForEach(controls) { FaceSliderSettings(editor: editor, objectID: object.id, control: $0, keys: keys) }
        let linked = Set(controls.flatMap { $0.links.map(\.shapeKeyID) })
        if keys.contains(where: { !linked.contains($0.id) }) {
            Button { tool.addSliders(for: keys.map(\.id), on: object.id, editor: editor) } label: {
                Label(controls.isEmpty ? "Add Sliders for All Shapes" : "Add Sliders for New Shapes", systemImage: "slider.horizontal.below.square.filled.and.square")
            }
            .controlSize(.small)
            .accessibilityIdentifier("macpoly.inspector.shapeKeys.addSliders")
        }
    }
}

/// The key button beside a value. Filled at a key, outlined when the value has keys elsewhere.
struct KeyDiamond: View {
    let here: Bool
    let elsewhere: Bool
    let name: String
    let frame: Int
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Image(systemName: here ? "diamond.fill" : "diamond").font(.system(size: 10, weight: elsewhere ? .bold : .regular))
                .foregroundStyle(here || elsewhere ? Color.orange : Color.secondary).frame(width: 16, height: 16).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(here ? "\(name) has a key at frame \(frame). Click to update it" : "Add a key for \(name) at frame \(frame)")
        .accessibilityLabel("Key \(name)").accessibilityValue(here ? "Key here" : elsewhere ? "Has keys" : "No keys")
    }
}

/// What one face slider moves in each direction.
private struct FaceSliderSettings: View {
    let editor: DocumentEditorState
    let objectID: ObjectID
    let control: FaceControl
    let keys: [ShapeKey]
    @State private var isOpen = false
    @State private var name = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Button { isOpen.toggle(); name = control.name } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "chevron.right").font(.system(size: 9, weight: .bold)).foregroundStyle(.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
                        Text(control.name).font(.system(size: 12)).lineLimit(1)
                        Spacer(minLength: 0)
                    }.contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityValue(isOpen ? "Open" : "Closed")
                Button { change("Remove \(control.name)") { $0.removeAll { $0.id == control.id } } } label: { Image(systemName: "trash").font(.system(size: 11)) }
                    .buttonStyle(.borderless).help("Remove this slider. Its shapes stay").accessibilityLabel("Remove \(control.name)")
            }
            if isOpen {
                TextField("Name", text: $name).textFieldStyle(.roundedBorder).controlSize(.small)
                    .onSubmit {
                        let clean = name.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !clean.isEmpty, clean != control.name { edit("Rename Face Slider") { $0.name = clean } }
                    }
                ForEach(FaceControl.Direction.allCases, id: \.self) { side in
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        StudioCaption(side.rawValue.capitalized).frame(width: 40, alignment: .leading)
                        let links = control.links.filter { $0.direction == side }
                        Menu(links.isEmpty ? "Nothing" : links.compactMap { keys.key($0.shapeKeyID)?.name }.joined(separator: ", ")) {
                            ForEach(keys) { key in
                                let on = links.contains { $0.shapeKeyID == key.id }
                                Toggle(key.name, isOn: Binding(get: { on }, set: { wanted in
                                    edit("Change Face Slider") {
                                        if wanted { $0.links.append(.init(key.id, side, amount: key.range.upperBound)) }
                                        else { $0.links.removeAll { $0.shapeKeyID == key.id && $0.direction == side } }
                                        $0.value = $0.limited($0.value)
                                    }
                                }))
                            }
                        }
                        .controlSize(.small)
                        .accessibilityLabel("\(side.rawValue.capitalized) moves")
                    }
                }
            }
        }
    }

    private func change(_ label: String, _ body: (inout [FaceControl]) -> Void) {
        guard !editor.hasActivePreview, var all = editor.committedSnapshot.objects[objectID]?.kind.meshData?.faceControls else { return }
        body(&all)
        editor.shapes.setSliders(all, on: objectID, label: label, editor: editor)
    }

    private func edit(_ label: String, _ body: (inout FaceControl) -> Void) {
        change(label) { if let i = $0.firstIndex(where: { $0.id == control.id }) { body(&$0[i]) } }
    }
}

/// Says above the canvas whether the base shape or a key is being changed.
struct ShapeKeyHUD: View {
    let editor: DocumentEditorState
    @Environment(\.studioColors) private var colors

    static func owns(_ editor: DocumentEditorState) -> Bool {
        guard editor.selection.mode != .object, editor.workspace != .render, let id = editor.selection.activeObjectID else { return false }
        return editor.committedSnapshot.objects[id]?.kind.meshData?.shapeKeys.isEmpty == false
    }

    var body: some View {
        let tool = editor.shapes, key = tool.shapedKey(editor)
        HStack(spacing: 10) {
            Image(systemName: key == nil ? "cube" : "face.smiling").font(.system(size: 14, weight: .medium))
                .foregroundStyle(key == nil ? Color.secondary : colors.accent)
            VStack(alignment: .leading, spacing: 1) {
                Text(key.map { "Editing \($0.name)" } ?? "Editing the Base Shape").font(.caption.weight(.bold)).lineLimit(1).truncationMode(.middle)
                    .accessibilityIdentifier("macpoly.shapes.summary")
                Text(key == nil ? "Every shape key changes with it" : "The base shape stays as it is").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: 200, alignment: .leading).fixedSize()
            Menu("Switch") {
                Button("Base Shape") { tool.finishShaping(editor, leavingMode: false) }.disabled(key == nil)
                Divider()
                if let id = editor.selection.activeObjectID {
                    ForEach(editor.committedSnapshot.objects[id]?.kind.meshData?.shapeKeys ?? []) { other in
                        Button(other.name) { tool.shape(other.id, of: id, editor: editor) }.disabled(other.id == key?.id)
                    }
                }
            }
            .menuStyle(.borderlessButton).fixedSize().help("Edit another shape").accessibilityIdentifier("macpoly.shapes.switch")
            if key != nil {
                Button("Done") { tool.finishShaping(editor) }.buttonStyle(.studioPrimary).help("Keep the shape and go back to its slider")
                    .accessibilityIdentifier("macpoly.shapes.done")
            }
        }
        .controlSize(.small)
        .disabled(editor.hasActivePreview)
        .padding(.horizontal, 10).padding(.vertical, 7)
        .fixedSize()
        .studioGlassPanel(cornerRadius: 11)
        .overlay { RoundedRectangle(cornerRadius: 11, style: .continuous).strokeBorder(colors.accent, lineWidth: key == nil ? 0 : 1.5).allowsHitTesting(false) }
        .accessibilityElement(children: .contain).accessibilityLabel("Shape Being Edited")
        .accessibilityIdentifier("macpoly.viewport.shapesHUD")
    }
}
