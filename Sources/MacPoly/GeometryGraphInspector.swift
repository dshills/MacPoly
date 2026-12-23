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
                ForEach(graph.inputs) { input in row(input, graph) }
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
        }
    }

    // MARK: Inputs

    private func row(_ input: GeometryGraphInput, _ graph: GeometryNodeGraph) -> some View {
        let chosen = graph.inputValues[input.id] != nil, keyed = editor.hasKeys(input, graph: graph, of: object.id)
        let value = dragged?.id == input.id ? dragged!.value : shown(input, graph)
        return HStack(spacing: 4) {
            GeometryValueControl(title: input.name, value: value, range: span(input), reference: reference(input, graph),
                                 help: keyed ? "\(input.name) is keyed. A change sets the key at the playhead." : chosen ? "\(input.name), set for this object" : "\(input.name), the graph’s default",
                                 identifier: "macpoly.inspector.geometryNodes.input.\(input.id)", labelWidth: 92,
                                 host: object.id, editor: editor) { value, moving in
                if keyed {
                    dragged = moving ? (input.id, input.clamped(value)) : nil
                    if !moving { editor.keyGeometryInput(input, value: input.clamped(value), graph: graph, of: object.id) }
                    return
                }
                var next = graph
                next.inputValues[input.id] = input.clamped(value)
                editor.changeGeometryGraph(next, for: object.id, moving: moving)
            }
            if keyed { Image(systemName: "diamond.fill").font(.system(size: 8)).foregroundStyle(.tint).accessibilityLabel("Keyed") }
            Spacer(minLength: 0)
            Menu {
                Button("Reset to Default") { change(graph) { $0.inputValues[input.id] = nil } }.disabled(!chosen)
                let keys = GeometryNodeGraph.animationKeys(of: input)
                Button(keys.isEmpty ? "Cannot Be Keyed" : "Add Key at Frame \(editor.currentFrame)") { editor.keyGeometryInput(input, value: value, graph: graph, of: object.id) }
                    .disabled(keys.isEmpty)
                Divider()
                Button("Name and Range…") { edited = input.id }
                Button("Stop Showing") { change(graph) { $0.removeInput(input.id) } }
            } label: { Image(systemName: "ellipsis.circle") }
            .menuStyle(.borderlessButton).menuIndicator(.hidden).fixedSize()
            .help("More for \(input.name)").accessibilityLabel("More for \(input.name)")
            .accessibilityIdentifier("macpoly.inspector.geometryNodes.inputMenu.\(input.id)")
        }
        .popover(isPresented: Binding(get: { edited == input.id }, set: { if !$0 { edited = nil } })) {
            GeometryInputForm(input: input) { changed in
                edited = nil
                change(graph) { draft in
                    guard let i = draft.inputs.firstIndex(where: { $0.id == input.id }) else { return }
                    draft.inputs[i] = changed
                    if let value = draft.inputValues[input.id] { draft.inputValues[input.id] = changed.clamped(value) }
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
                target.place == .setting && graph.nodes.first { $0.id == target.nodeID }?.kind.parameter(target.key)?.reference == .curve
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
    }
}

private struct GeometryInputForm: View {
    let input: GeometryGraphInput
    let save: (GeometryGraphInput) -> Void
    @State private var name = ""
    @State private var minimum = ""
    @State private var maximum = ""

    private var ranged: Bool { input.kind == .float || input.kind == .int }

    private var result: GeometryGraphInput? {
        var next = input
        next.name = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !next.name.isEmpty else { return nil }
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
            HStack {
                Spacer()
                Button("Save") { if let result { save(result) } }.keyboardShortcut(.defaultAction).disabled(result == nil)
                    .help(result == nil ? "Enter a name, and a lowest value below the highest." : "Save the name and range")
            }
        }
        .textFieldStyle(.roundedBorder).controlSize(.small).padding(12).frame(width: 230)
        .onAppear {
            name = input.name
            minimum = input.minimum.map { "\($0)" } ?? ""
            maximum = input.maximum.map { "\($0)" } ?? ""
        }
    }
}

extension DocumentEditorState {
    func shareGeometryGraph(from id: ObjectID, to targets: [ObjectID]) {
        guard let command = snapshot.sharingGeometryGraph(from: id, to: targets) else { return }
        _ = commit(command)
    }

    func hasKeys(_ input: GeometryGraphInput, graph: GeometryNodeGraph, of id: ObjectID) -> Bool {
        guard let clip = activeClip, let curves = snapshot.propertyAnimation?.curves, !curves.isEmpty else { return false }
        let paths = Set(GeometryNodeGraph.animationKeys(of: input).map { AnimatedPath(id.rawValue, .geometryInput, element: graph.id.rawValue, key: $0) })
        return curves.contains { $0.clipID == clip.id && paths.contains($0.target) }
    }

    /// Key every part of an input at the playhead, as one undo step.
    func keyGeometryInput(_ input: GeometryGraphInput, value: NodeValue, graph: GeometryNodeGraph, of id: ObjectID) {
        guard let clip = activeClip else { return reportTransientError("Create a clip in the timeline to key this value.") }
        let tick = clip.tick(atFrame: currentFrame)
        var data = snapshot.propertyAnimation ?? .init()
        var graph = graph
        graph.inputValues[input.id] = value
        for key in GeometryNodeGraph.animationKeys(of: input) {
            guard let number = graph.animatedValue(key) else { continue }
            let path = AnimatedPath(id.rawValue, .geometryInput, element: graph.id.rawValue, key: key)
            var curve = data.curves.first { $0.target == path && $0.clipID == clip.id } ?? PropertyCurve(clipID: clip.id, target: path, keys: [])
            if let i = curve.keys.firstIndex(where: { $0.tick == tick }) { curve.keys[i].value = .scalar(number) } else {
                curve.keys.append(.init(tick: tick, value: .scalar(number), interpolation: input.kind == .bool ? .step : .linear))
                curve.keys.sort { $0.tick < $1.tick }
            }
            data.curves.removeAll { $0.id == curve.id }
            data.curves.append(curve)
        }
        _ = commit(.setPropertyAnimation(data))
    }
}
