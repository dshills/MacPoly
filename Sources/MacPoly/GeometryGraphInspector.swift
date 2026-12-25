import PolyCore
import PolyEvaluation
import SwiftUI

/// The settings a graph shows on its object, ready graphs, and sharing one graph between objects.
struct GeometryGraphInspector: View {
    let editor: DocumentEditorState
    let object: SceneObject
    let graph: GeometryNodeGraph?
    @State private var edited: String?
    @State private var dragged: (id: String, value: NodeValue)?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let graph {
                GeometryPanelList(panels: graph.settingPanels(), owner: object.id.rawValue) { input in row(input, graph) }
                if graph.inputs.isEmpty {
                    StudioHint("Settings you choose to show on the object appear here. In the node editor, use Show on Object on a node.")
                }
                sharing(graph)
            } else {
                StudioHint("Ready Graphs")
                ForEach(GeometryStarter.allCases) { starter in
                    Button { editor.applyGeometryStarter(starter) } label: {
                        VStack(alignment: .leading, spacing: 1) {
                            Text(starter.title).font(.system(size: 12, weight: .medium))
                            Text(starter.summary).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        .multilineTextAlignment(.leading).padding(.horizontal, 9).padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.07), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(starter.title).accessibilityHint(starter.summary)
                    .accessibilityIdentifier("macpoly.inspector.geometryNodes.starter.\(starter.rawValue)")
                }
            }
            GeometryGroupMenu(editor: editor)
        }
    }

    // MARK: Inputs

    private func row(_ input: GeometryGraphInput, _ graph: GeometryNodeGraph) -> some View {
        let chosen = graph.inputValues[input.id] != nil, keyed = editor.hasKeys(input, graph: graph, of: object.id)
        let value = dragged?.id == input.id ? dragged!.value : shown(input, graph)
        return HStack(spacing: 4) {
            GeometryValueControl(title: input.name, value: value, range: span(graph.narrowed(input)), reference: reference(input, graph),
                                 help: keyed ? "\(input.name) is keyed. A change sets the key at the playhead." : chosen ? "\(input.name), set for this object" : "\(input.name), the graph’s default",
                                 identifier: "macpoly.inspector.geometryNodes.input.\(input.id)", labelWidth: 92,
                                 host: object.id, editor: editor) { value, moving in
                if keyed {
                    dragged = moving ? (input.id, graph.clamped(value, for: input)) : nil
                    if !moving { editor.keyGeometryInput(input, value: graph.clamped(value, for: input), of: object.id) }
                    return
                }
                var next = graph
                next.choose(graph.clamped(value, for: input), for: input.id)
                editor.changeGeometryGraph(next, for: object.id, moving: moving)
            }
            if keyed { Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundStyle(.tint).accessibilityLabel("Keyed") }
            Spacer(minLength: 0)
            GeometryPaletteMenu(input: input, graph: graph, objectID: object.id, editor: editor)
            Menu {
                Button("Reset to Default") { change(graph) { $0.choose(nil, for: input.id) } }.disabled(!chosen)
                let keys = GeometryNodeGraph.animationKeys(of: input)
                Button(keys.isEmpty ? "Cannot Be Keyed" : "Add Key at Frame \(editor.currentFrame)") { editor.keyGeometryInput(input, value: value, of: object.id) }
                    .disabled(keys.isEmpty)
                Divider()
                Button("Name, Range and Heading…") { edited = input.id }
                Button("Stop Showing") { change(graph) { $0.removeInput(input.id) } }
            } label: { Image(systemName: "ellipsis.circle").accessibilityLabel("More for \(input.name)") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for \(input.name)")
            .accessibilityIdentifier("macpoly.inspector.geometryNodes.inputMenu.\(input.id)")
        }
        .popover(isPresented: Binding(get: { edited == input.id }, set: { if !$0 { edited = nil } })) {
            GeometryInputForm(input: input, graph: graph) { changed in
                edited = nil
                change(graph) { draft in
                    guard let i = draft.inputs.firstIndex(where: { $0.id == input.id }) else { return }
                    draft.inputs[i] = changed
                    draft.inputs[i].value = draft.clamped(changed.value, for: changed)
                    if let value = draft.inputValues[input.id] { draft.inputValues[input.id] = draft.clamped(value, for: changed) }
                }
            }
        }
    }

    /// A keyed value follows the playhead.
    private func shown(_ input: GeometryGraphInput, _ graph: GeometryNodeGraph) -> NodeValue {
        guard let pose = editor.currentPacket?.evaluatedPose.propertyValues, !pose.isEmpty else { return graph.value(of: input) }
        var live = graph
        for key in GeometryNodeGraph.animationKeys(of: input) {
            if let number = pose[.init(object.id.rawValue, .geometryInput, element: graph.id.rawValue, key: key)] { live.animate(key, to: number) }
        }
        return live.value(of: input)
    }

    private func span(_ input: GeometryGraphInput) -> ClosedRange<Double>? {
        guard input.minimum != nil || input.maximum != nil else { return nil }
        let low = input.minimum ?? -1e9, high = input.maximum ?? 1e9
        return low <= high ? low...high : nil
    }

    private func reference(_ input: GeometryGraphInput, _ graph: GeometryNodeGraph) -> GeometryValueControl.Reference? {
        switch input.kind {
        case .collection: return .collection
        case .object:
            let curve = input.targets.contains { target in
                target.place == .setting && graph.nodes.first { $0.id == target.nodeID }.flatMap { graph.parameter(target.key, of: $0) }?.reference == .curve
            }
            return curve ? .curve : .object
        default: return nil
        }
    }

    private func change(_ graph: GeometryNodeGraph, _ edit: (inout GeometryNodeGraph) -> Void) {
        var draft = graph
        edit(&draft)
        if draft != graph { editor.changeGeometryGraph(draft, for: object.id, moving: false) }
    }

    // MARK: Sharing

    @ViewBuilder private func sharing(_ graph: GeometryNodeGraph) -> some View {
        let doc = editor.snapshot
        let others = doc.objectsSharingGeometryGraph(with: object.id)
        let stale = others.filter { doc.objects[$0]?.kind.meshData?.geometryGraph.map { $0 != $0.adoptingStructure(of: graph) } ?? false }
        let picked = editor.selection.selectedObjectIDs.filter { $0 != object.id && doc.objects[$0]?.kind.meshData != nil }
        if !stale.isEmpty {
            StudioHint("\(others.count == 1 ? "Another object uses" : "\(others.count) other objects use") this graph in an older form.")
            Button("Update \(stale.count == 1 ? "It" : "Them")") { editor.shareGeometryGraph(from: object.id, to: stale) }
                .controlSize(.small).help("Give the other objects this graph. They keep their own values.")
                .accessibilityIdentifier("macpoly.inspector.geometryNodes.updateSharing")
        }
        Button("Use on Other Selected Objects") { editor.shareGeometryGraph(from: object.id, to: Array(picked)) }
            .controlSize(.small).disabled(picked.isEmpty)
            .help(picked.isEmpty ? "Select more objects with geometry first." : "Give them this graph. Each object can choose its own values.")
            .accessibilityIdentifier("macpoly.inspector.geometryNodes.share")
        AssetMenuButton(editor: editor, target: .nodes(graph.id)).controlSize(.small)
            .help("Use these nodes on objects in all your projects").accessibilityIdentifier("macpoly.inspector.geometryNodes.asset")
        if !graph.directGroups.isEmpty {
            Menu("Add Group to Library") {
                ForEach(graph.directGroups) { group in
                    Button(doc.asset(.group(group.id)) == nil ? "Add “\(group.name)”…" : "Edit “\(group.name)”…") { editor.editAsset(.group(group.id)) }
                }
            }
            .controlSize(.small).fixedSize().disabled(editor.hasActivePreview || doc.isReadOnly)
            .help("Keep one group of these nodes, and add it to objects in all your projects").accessibilityIdentifier("macpoly.inspector.geometryNodes.groupAsset")
        }
    }
}

struct GeometryInputForm: View {
    let input: GeometryGraphInput
    let graph: GeometryNodeGraph
    let save: (GeometryGraphInput) -> Void
    @State private var name = ""
    @State private var minimum = ""
    @State private var maximum = ""
    @State private var heading = ""

    private var ranged: Bool { input.kind == .float || input.kind == .int }

    private var result: GeometryGraphInput? {
        var next = input
        next.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        next.panel = GeometryNodeGraph.cleanHeading(heading)
        guard !next.name.isEmpty, heading.count <= GeometryNodeGraph.headingLimit else { return nil }
        guard ranged else { return next }
        func number(_ text: String) -> Double?? { text.isEmpty ? .some(nil) : Double(text).map { .some($0) } }
        guard let low = number(minimum), let high = number(maximum), low ?? -.infinity < high ?? .infinity else { return nil }
        next.minimum = low
        next.maximum = high
        next.value = next.clamped(next.value)
        return next
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("Name", text: $name).accessibilityLabel("Input name")
            if ranged {
                HStack {
                    TextField("Lowest", text: $minimum).accessibilityLabel("Lowest value")
                    TextField("Highest", text: $maximum).accessibilityLabel("Highest value")
                }
                StudioHint("Leave a field empty for no limit.")
            }
            headingField
            StudioHint(inherited == nil ? "Settings with the same heading are shown together." : "This heading comes from the group. Type here for another one on this object.")
            HStack {
                Spacer()
                Button("Save") { if let result { save(result) } }.keyboardShortcut(.defaultAction).disabled(result == nil)
                    .help(result == nil ? "Enter a name, a lowest value below the highest, and a short heading." : "Save the name, range and heading")
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.small).padding(12).frame(width: 230)
        .onAppear {
            name = input.name
            minimum = input.minimum.map { "\($0)" } ?? ""
            maximum = input.maximum.map { "\($0)" } ?? ""
            heading = input.panel ?? ""
        }
    }

    /// The heading it has when it does not have its own.
    private var inherited: String? {
        var plain = input
        plain.panel = nil
        return graph.heading(of: plain)
    }

    private var headingField: some View {
        let known = graph.settingPanels().compactMap(\.title)
        return HStack(spacing: 4) {
            TextField(inherited ?? "Heading", text: $heading).accessibilityLabel("Heading")
                .help("Leave it empty to show this setting \(inherited.map { "under “\($0)”, as in its group" } ?? "at the top").")
                .accessibilityIdentifier("macpoly.geometryInput.heading")
            if !known.isEmpty {
                Menu { ForEach(known, id: \.self) { title in Button(title) { heading = title } } } label: { Image(systemName: "chevron.down").accessibilityLabel("Headings in use") }
                    .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
                    .help("Use a heading that is already there")
            }
        }
    }
}

extension DocumentEditorState {
    func shareGeometryGraph(from id: ObjectID, to targets: [ObjectID]) {
        do { commitGeometryGraphs(try snapshot.geometryGraphs(sharedBy: id, with: targets), label: "Share Geometry Nodes") }
        catch { reportTransientError(error.localizedDescription) }
    }

    func hasKeys(_ input: GeometryGraphInput, graph: GeometryNodeGraph, of id: ObjectID) -> Bool {
        guard let clip = activeClip, let curves = snapshot.propertyAnimation?.curves, !curves.isEmpty else { return false }
        let paths = Set(GeometryNodeGraph.animationKeys(of: input).map { AnimatedPath(id.rawValue, .geometryInput, element: graph.id.rawValue, key: $0) })
        return curves.contains { $0.clipID == clip.id && paths.contains($0.target) }
    }

    /// Key every part of an input at the playhead, as one undo step.
    func keyGeometryInput(_ input: GeometryGraphInput, value: NodeValue, of id: ObjectID) {
        do {
            guard activeClip == nil else {
                _ = commit(try snapshot.keyingGeometryInput(input.id, to: value, of: id, clip: activeClip!.id, tick: activeClip!.tick(atFrame: currentFrame)))
                return
            }
            // The first key of a scene brings its clip along, as in the timeline.
            var scene = snapshot
            scene.clips[firstClip.id] = firstClip
            let key = try scene.keyingGeometryInput(input.id, to: value, of: id, clip: firstClip.id, tick: firstClip.tick(atFrame: currentFrame))
            _ = commit(.batch(commands: [.createClip(clip: firstClip), key], label: "Key \(input.name)"))
        }
        catch { reportTransientError(error.localizedDescription) }
    }
}
