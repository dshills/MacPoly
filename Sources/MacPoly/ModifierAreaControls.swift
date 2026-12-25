import PolyCore
import PolyEvaluation
import simd
import SwiftUI

/// Where a modifier works and in which pictures it shows. It sits at the foot of every modifier card.
struct ModifierAreaControls: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let modifier: ModifierSpec
    @Environment(\.studioColors) private var colors

    private var data: MeshObjectData? { object.kind.meshData }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if modifier.kind.reachStyle != nil { place }
            shown
        }
        .font(.caption)
    }

    // MARK: Where

    private func set(_ reach: ModifierReach?) { editor.changeModifier(modifier, on: object.id) { $0.reach = reach } }
    private func set(_ source: ModifierReach.Source) { set(ModifierReach(source, inverted: modifier.reach?.inverted ?? false)) }

    private var name: String {
        switch modifier.reach?.source {
        case nil: "Whole Object"
        case .group(let id)?: data?.vertexGroups.first { $0.id == id }?.name ?? "Missing Group"
        case .bone(let id)?: data?.skinBinding.flatMap { editor.snapshot.skeletons[$0.skeletonID] }?.joints.first { $0.id == id }?.name ?? "Missing Bone"
        case .mask?: "Sculpt Mask"
        case .height?: "Above a Height"
        case .near?: "Near an Object"
        case .picture?: "By a Picture"
        }
    }

    @ViewBuilder private var place: some View {
        HStack(spacing: 6) {
            Text("Where")
            if editor.sharing.objects(in: editor).count > 1 { OnlyActiveNote() }
            Spacer(minLength: 8)
            Menu(name) { menu }
                .controlSize(.small).fixedSize().help("Limit \(modifier.name) to part of the mesh").accessibilityIdentifier("macpoly.modifier.where")
            if modifier.reach != nil {
                let isLit = editor.areas.lit == modifier.id
                Button { editor.areas.light(isLit ? nil : modifier.id, editor: editor) } label: { Image(systemName: isLit ? "lightbulb.fill" : "lightbulb") }
                    .buttonStyle(.borderless).foregroundStyle(isLit ? colors.accent : Color.secondary)
                    .help(isLit ? "Stop showing the area" : "Light up the area on the mesh").accessibilityLabel("Show Area")
                    .accessibilityIdentifier("macpoly.modifier.where.light")
            }
        }
        if let reach = modifier.reach {
            switch reach.source {
            case .group(let id):
                HStack {
                    Button("Paint") { editor.rig.startArea(id, editor: editor) }.accessibilityIdentifier("macpoly.modifier.where.paint")
                    if editor.selection.mode == .edit {
                        Button("Add Selection") { editor.assignSelection(to: id, of: object.id, weight: 1) }
                        Button("Remove") { editor.assignSelection(to: id, of: object.id, weight: 0) }.help("Take the selected points out of the group")
                    }
                }
                .controlSize(.small)
                if data?.vertexGroups.first(where: { $0.id == id })?.weights.isEmpty == true {
                    StudioHint("This group is empty, so nothing changes yet. Paint it, or select points in Edit mode and add them.")
                }
            case .height(let area):
                Picker("Up", selection: Binding(get: { area.axis }, set: { axis in
                    set(.height(.suggested(for: bounds, axis: axis)))
                })) { ForEach(Axis3D.allCases, id: \.self) { Text($0.rawValue.uppercased()).tag($0) } }
                    .pickerStyle(.segmented)
                numbers
            case .near(let area):
                ObjectRow(editor: editor, title: "Object", host: object.id, selection: Binding(get: { area.object }, set: { id in
                    guard let id else { set(nil as ModifierReach?); return }
                    var copy = area
                    copy.object = id
                    set(.near(copy))
                }))
                numbers
            case .picture(let area):
                PictureRow(editor: editor, title: "Picture", image: area.image, use: use)
                UVMapRow(editor: editor, object: object, selection: Binding(get: { area.uvLayer }, set: { layer in
                    var copy = area
                    copy.uvLayer = layer
                    set(.picture(copy))
                }))
            case .bone, .mask: EmptyView()
            }
            Toggle("Everywhere else", isOn: Binding(get: { reach.inverted }, set: { set(ModifierReach(reach.source, inverted: $0)) }))
                .toggleStyle(.checkbox).help("Change what is outside the area instead").accessibilityIdentifier("macpoly.modifier.where.invert")
        }
    }

    private var bounds: BoundingBox3d { data.flatMap { editor.snapshot.meshes[$0.meshID] }?.bounds ?? BoundingBox3d(points: []) }

    private var numbers: some View {
        ForEach(modifier.numbers.filter { $0.key.hasPrefix("area.") }, id: \.key) { ModifierNumberField(editor: editor, object: object.id, modifier: modifier, number: $0) }
    }

    private func use(_ image: ImageID, _ setup: [DocumentCommand]) {
        var next = modifier
        next.reach = ModifierReach(.picture(.init(image: image)), inverted: modifier.reach?.inverted ?? false)
        _ = editor.commit(.batch(commands: setup + [.updateModifier(objectID: object.id, modifier: next)], label: "Limit \(modifier.name)"))
        editor.areas.light(modifier.id, editor: editor)
    }

    private func choose(_ source: ModifierReach.Source) {
        set(source)
        editor.areas.light(modifier.id, editor: editor)
    }

    @ViewBuilder private var menu: some View {
        Button("Whole Object") { set(nil as ModifierReach?); editor.areas.light(nil, editor: editor) }
        Divider()
        if !editor.selectedPoints(of: object.id).isEmpty {
            Button("Only the Selection") {
                if editor.addGroup(to: object.id, name: modifier.name, limiting: modifier) != nil { editor.areas.light(modifier.id, editor: editor) }
            }
        }
        Button("Paint an Area…") {
            if let group = editor.addGroup(to: object.id, name: modifier.name, weights: .empty, limiting: modifier) { editor.rig.startArea(group, editor: editor) }
        }
        if let groups = data?.vertexGroups, !groups.isEmpty {
            Section("Groups") { ForEach(groups) { group in Button(group.name) { choose(.group(group.id)) } } }
        }
        Section("Measured on the Mesh") {
            Button("Above a Height") { choose(.height(.suggested(for: bounds))) }
            Menu("Near an Object") {
                ForEach(editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.id != object.id }) { other in
                    Button(other.name) {
                        choose(.near(.suggested(other.id, for: bounds)))
                    }
                }
            }
            Menu("By a Picture") {
                Button("Open a File…") { editor.choosePicture(use) }
                ForEach(editor.snapshot.images.values.sorted { $0.name < $1.name }) { picture in Button(picture.name) { use(picture.id, []) } }
            }
        }
        Button("Sculpt Mask") { choose(.mask) }
        if let rig = data?.skinBinding.flatMap({ editor.snapshot.skeletons[$0.skeletonID] }) {
            Menu("Follow a Bone's Area") { ForEach(rig.joints) { bone in Button(bone.name) { choose(.bone(bone.id)) } } }
        }
    }

    // MARK: Shown in

    private var shown: some View {
        HStack(spacing: 4) {
            Text("Shown in").shared("hiddenIn")
            Spacer(minLength: 8)
            eye(.canvas, "cube", "the canvas")
            eye(.editMode, "square.and.pencil", "Edit mode")
            eye(.finalRender, "camera", "final pictures")
        }
    }

    private func eye(_ place: ModifierPlaces, _ symbol: String, _ name: String) -> some View {
        let isOn = !(modifier.hiddenIn ?? []).contains(place)
        return Button {
            editor.changeModifier(modifier, on: object.id) { copy in
                var hidden = copy.hiddenIn ?? []
                if isOn { hidden.insert(place) } else { hidden.remove(place) }
                copy.hiddenIn = hidden.isEmpty ? nil : hidden
            }
        } label: { Image(systemName: symbol).frame(width: 22, height: 18).opacity(isOn ? 1 : 0.35) }
            .buttonStyle(.borderless).foregroundStyle(isOn ? colors.accent : Color.secondary)
            .help(isOn ? "Shown in \(name). Click to leave it out there" : "Left out of \(name). Click to show it there")
            .accessibilityLabel("Show in \(name)").accessibilityValue(isOn ? "On" : "Off")
            .accessibilityIdentifier("macpoly.modifier.shown.\(symbol)")
    }
}

/// The named, painted areas of a mesh.
struct VertexGroupsSection: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let data: MeshObjectData

    var body: some View {
        StudioSection("Groups", systemImage: "circle.dotted.circle", count: data.vertexGroups.count) {
            Button("Add") {
                let picked = !editor.selectedPoints(of: object.id).isEmpty
                StudioSectionStore.defaults.set(true, forKey: "macpoly.section.open.Groups")
                if let id = editor.addGroup(to: object.id), !picked { editor.rig.startArea(id, editor: editor) }
            }
            .controlSize(.small).help("Make a group from the selected points, or paint a new one").accessibilityIdentifier("macpoly.inspector.addGroup")
        } content: {
            VStack(alignment: .leading, spacing: 6) {
                if data.vertexGroups.isEmpty {
                    StudioHint("A group is a named part of the mesh, for example where moss grows. Paint one, or select points in Edit mode and press Add. Modifiers can then work only there.")
                }
                ForEach(data.vertexGroups) { group in row(group) }
            }
            .font(.caption)
        }
    }

    private var bounds: BoundingBox3d { editor.snapshot.meshes[data.meshID]?.bounds ?? BoundingBox3d(points: []) }

    private func fill(_ group: VertexGroup, _ source: ModifierReach.Source) {
        do {
            var groups = data.vertexGroups
            guard let place = groups.firstIndex(where: { $0.id == group.id }) else { return }
            groups[place].weights = try ModifierAreaPreview.measure(source, on: object.id, snapshot: editor.snapshot)
            if editor.commit(.setVertexGroups(objectID: object.id, groups: groups, label: "Fill Group")) { editor.rig.startArea(group.id, editor: editor) }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    private func row(_ group: VertexGroup) -> some View {
        HStack(spacing: 6) {
            GroupNameField(name: group.name) { name in
                var groups = data.vertexGroups
                guard let place = groups.firstIndex(where: { $0.id == group.id }) else { return }
                groups[place].name = name
                _ = editor.commit(.setVertexGroups(objectID: object.id, groups: groups, label: "Rename Group"))
            }
            Text(group.weights.isEmpty ? "Empty" : "\(group.weights.ids.count.formatted()) points").foregroundStyle(.secondary).monospacedDigit().fixedSize()
            Button { editor.rig.startArea(group.id, editor: editor) } label: { Image(systemName: "paintbrush.pointed") }
                .help("Paint this group").accessibilityLabel("Paint \(group.name)").accessibilityIdentifier("macpoly.group.paint")
            Menu {
                Button("Add Selection") { editor.assignSelection(to: group.id, of: object.id, weight: 1) }
                Button("Remove Selection") { editor.assignSelection(to: group.id, of: object.id, weight: 0) }
                Menu("Give Selection a Weight") {
                    ForEach([25, 50, 75], id: \.self) { percent in
                        Button("\(percent)%") { editor.assignSelection(to: group.id, of: object.id, weight: Float(percent) / 100) }
                    }
                }
                Button("Soften Edge") { editor.softenGroup(group.id, of: object.id) }.disabled(group.weights.isEmpty)
                Menu("Fill") {
                    Button("Above a Height") { fill(group, .height(.suggested(for: bounds))) }
                    Menu("Near an Object") {
                        ForEach(editor.snapshot.objectOrder.compactMap { editor.snapshot.objects[$0] }.filter { $0.id != object.id }) { other in
                            Button(other.name) { fill(group, .near(.suggested(other.id, for: bounds))) }
                        }
                    }
                    Menu("By a Picture") {
                        ForEach(editor.snapshot.images.values.sorted { $0.name < $1.name }) { picture in Button(picture.name) { fill(group, .picture(.init(image: picture.id))) } }
                    }
                    .disabled(editor.snapshot.images.isEmpty)
                }
                Divider()
                Button("Remove Group", role: .destructive) { editor.removeGroup(group.id, of: object.id) }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("More for \(group.name)") }
                .menuIndicator(.hidden).fixedSize()
        }
        .buttonStyle(.borderless)
    }
}

private struct GroupNameField: View {
    let name: String
    let rename: (String) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        TextField("Name", text: $text).textFieldStyle(.plain).focused($focused)
            .onAppear { text = name }
            .onChange(of: name) { text = name }
            .onSubmit(send)
            .onChange(of: focused) { if !focused { send() } }
            .accessibilityLabel("Group Name")
    }

    private func send() {
        let next = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if next.isEmpty { text = name } else if next != name { rename(next); text = name }
    }
}

private extension NearArea {
    /// Full close to the other object and gone half an object away.
    static func suggested(_ other: ObjectID, for bounds: BoundingBox3d) -> NearArea {
        let size = bounds.isValid ? max(1e-3, simd_reduce_max(bounds.max - bounds.min)) : 1
        return .init(object: other, full: size * 0.1, end: size * 0.5)
    }
}
