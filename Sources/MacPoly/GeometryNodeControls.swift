import PolyCore
import PolyEvaluation
import SwiftUI

/// One value of a graph: a slider, number, switch, color or picker that fits its type.
/// A slider shows its result while it moves and becomes one undo step when it stops.
struct GeometryValueControl: View {
    enum Reference { case object, curve, collection }
    /// `moving` is false for the last call of a drag and for every other kind of change.
    typealias Change = @MainActor (_ value: NodeValue, _ moving: Bool) -> Void

    let title: String
    let value: NodeValue
    var range: ClosedRange<Double>?
    var choices: [GeometryNodeParameter.Choice] = []
    var reference: Reference?
    var help = ""
    var identifier = ""
    var labelWidth: CGFloat = 104
    let host: ObjectID
    let editor: DocumentEditorState
    let change: Change
    @State private var dragRange: ClosedRange<Double>?
    @State private var latest: NodeValue?

    var body: some View {
        content
            .help(help.isEmpty ? title : help)
            .accessibilityIdentifier(identifier)
    }

    @ViewBuilder private var content: some View {
        switch value {
        case .float(let x):
            slider(x, step: nil) { .float($0) }
        case .int(let n):
            slider(Double(n), step: 1) { .int(Int(max(-1e15, min(1e15, $0)).rounded())) }
        case .bool(let on):
            Toggle(title, isOn: Binding(get: { on }, set: { change(.bool($0), false) })).font(.system(size: 12)).toggleStyle(.checkbox)
        case .vec3(let v):
            row {
                ForEach(0..<3, id: \.self) { i in
                    TextField(["X", "Y", "Z"][i], value: Binding(get: { v[i] }, set: { number in
                        var next = v
                        next[i] = fit(number)
                        if next != v { change(.vec3(next), false) }
                    }), format: .number.precision(.fractionLength(0...5)))
                    .textFieldStyle(.roundedBorder).accessibilityLabel("\(title) \(["X", "Y", "Z"][i])")
                }
            }
        case .color(let c):
            row {
                ColorPicker(title, selection: Binding(
                    get: { Color(.sRGBLinear, red: c.x, green: c.y, blue: c.z, opacity: c.w) },
                    set: { picked in
                        guard let rgb = NSColor(picked).usingColorSpace(.sRGB) else { return }
                        // Points show linear colors, so the well has to match them.
                        change(.color(SIMD4(ColorPaintTool.linear(SIMD3(rgb.redComponent, rgb.greenComponent, rgb.blueComponent)), rgb.alphaComponent)), false)
                    })).labelsHidden()
                Spacer(minLength: 0)
            }
        case .string(let text):
            row {
                if let reference { picker(reference, text) } else {
                    Picker(title, selection: Binding(get: { text }, set: { change(.string($0), false) })) {
                        ForEach(choices, id: \.value) { Text($0.label).tag($0.value) }
                    }.labelsHidden()
                }
            }
        }
    }

    private func row<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        HStack(spacing: 6) {
            Text(title).font(.system(size: 12)).lineLimit(1).frame(width: labelWidth, alignment: .leading)
            content()
        }
    }

    private func fit(_ x: Double) -> Double { range.map { min($0.upperBound, max($0.lowerBound, x)) } ?? x }

    /// A setting may allow a million, but a slider that long cannot be aimed.
    private func reach(_ x: Double) -> ClosedRange<Double> {
        if let range, range.upperBound - range.lowerBound <= 1000 { return range }
        var top = 2.0
        if case .int = value { top = 100 }
        while top <= abs(x) { top *= 10 }
        let low = max(range?.lowerBound ?? -.infinity, -top), high = min(range?.upperBound ?? .infinity, top)
        return low < high ? low...high : low...(low + 1)
    }

    private func slider(_ x: Double, step: Double?, make: @escaping (Double) -> NodeValue) -> some View {
        let span = dragRange ?? reach(x)
        return row {
            Slider(value: Binding(get: { min(span.upperBound, max(span.lowerBound, x)) }, set: { number in
                let next = make(fit(step == nil ? number : number.rounded()))
                guard next != value || dragRange != nil else { return }
                latest = next
                change(next, dragRange != nil)
            }), in: span) { Text(title) } onEditingChanged: { moving in
                if moving { dragRange = span; latest = nil } else {
                    dragRange = nil
                    if let latest { change(latest, false) }
                    latest = nil
                }
            }
            .labelsHidden().controlSize(.small).accessibilityLabel(title)
            TextField(title, value: Binding(get: { x }, set: { number in
                let next = make(fit(step == nil ? number : number.rounded()))
                if next != value { change(next, false) }
            }), format: .number.precision(.fractionLength(0...5)).grouping(.never))
            .textFieldStyle(.roundedBorder).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
            .frame(width: 58).accessibilityLabel("\(title) value")
        }
    }

    private struct Item: Identifiable { let id: String, name: String }

    private func picker(_ reference: Reference, _ text: String) -> some View {
        let doc = editor.snapshot
        let items: [Item] = switch reference {
        case .object:
            doc.objectOrder.compactMap { id in
                guard id != host, let object = doc.objects[id], object.kind.meshData != nil else { return nil }
                return Item(id: id.uuidString, name: object.name)
            }
        case .curve:
            doc.objectOrder.compactMap { id in
                guard id != host, let object = doc.objects[id], doc.curveSource(for: id) != nil else { return nil }
                return Item(id: id.uuidString, name: object.name)
            }
        case .collection:
            doc.collections.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
                .map { Item(id: $0.id.uuidString, name: $0.name) }
        }
        let known = text.isEmpty || items.contains { $0.id == text }
        let empty = switch reference {
        case .object: items.isEmpty ? "No Other Objects" : "Choose an Object"
        case .curve: doc.curveSource(for: host) != nil ? "This Object’s Curve" : items.isEmpty ? "No Curves in the Scene" : "Choose a Curve"
        case .collection: "Choose a Collection"
        }
        return Picker(title, selection: Binding(get: { text }, set: { change(.string($0), false) })) {
            Text(empty).tag("")
            if !known { Text("Missing").tag(text) }
            ForEach(items) { Text($0.name).tag($0.id) }
        }.labelsHidden()
    }
}

/// The settings of a node on its card.
struct GeometryNodeSettings: View {
    let node: GeometryNode
    let host: ObjectID
    let editor: DocumentEditorState
    /// The settings of a group are in the graph around it.
    var graph: GeometryNodeGraph?
    let change: @MainActor (String, NodeValue, Bool) -> Void

    /// Settings that do nothing with the current choices stay out of the way.
    private func applies(_ key: String) -> Bool {
        let mode = node.setting("mode").stringValue
        switch (node.kind, key) {
        case (.translateInstances, "translation"): return node.fields?.outputs["translation"] == nil
        case (.translateInstances, "local"), (.rotateInstances, "local"), (.scaleInstances, "local"):
            return node.fields?.outputs["local"] == nil
        case (.scaleInstances, "scale"): return node.fields?.outputs["scale"] == nil && node.fields?.outputs["axes"] == nil
        case (.rotateInstances, "rotation"): return node.fields?.outputs["rotation"] == nil
        case (.scaleInstances, "pivot"), (.rotateInstances, "pivot"): return node.fields?.outputs["pivot"] == nil
        case (.resampleCurve, "count"), (.curveToPoints, "count"): return mode == "count"
        case (.storeValue, "value"), (.storeOnPoints, "value"), (.storeOnCurve, "value"): return node.fields?.outputs["value"] == nil
        case (.storeValue, "pointColors"): return node.setting("on") != .string("instance")
        case (.resampleCurve, "length"), (.curveToPoints, "length"): return mode == "length" || mode == "blenderLength"
        default: return true
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            if node.kind == .rotateInstances, node.fields?.outputs["local"] == nil, node.parameters["local"] == .bool(false),
               node.parameters["pivot"] == nil, node.fields?.outputs["pivot"] == nil {
                Button("Use Object Origin as Pivot") { change("pivot", .vec3(.zero), false) }
                    .help("This older node turns each copy in place. Set a pivot to orbit around one point.")
            }
            if node.kind == .primitiveCube,
               graph?.inputs.contains(where: { $0.targets.contains(.init(node.id, key: "size")) }) != true {
                if let axes = node.setting("size").vec3Value {
                    Button("Use X for All Axes") { change("size", .float(axes.x), false) }
                        .help("Set all three sides to the X length and show a single size.")
                        .accessibilityIdentifier("macpoly.nodeEditor.cube.uniform")
                } else if let side = node.setting("size").floatValue {
                    Button("Separate X, Y, Z") { change("size", .vec3(.init(repeating: side)), false) }
                        .help("Start with the current size on each axis.")
                        .accessibilityIdentifier("macpoly.nodeEditor.cube.separate")
                }
            }
            GeometryPanelList(panels: panels, owner: node.id.rawValue) { setting in
                if node.kind.storesValue, setting.key == "name" {
                    StoredValueNameField(title: setting.label, name: node.setting("name").stringValue ?? "", names: []) { change("name", .string($0), false) }
                } else {
                GeometryValueControl(title: setting.label, value: graph?.setting(setting.key, of: node) ?? node.setting(setting.key), range: range(setting), choices: setting.choices,
                                     reference: setting.reference.map { $0 == .object ? .object : $0 == .curve ? .curve : .collection },
                                     help: setting.help, identifier: "macpoly.nodeEditor.setting.\(setting.key)", labelWidth: node.kind == .group ? 86 : 62,
                                     host: host, editor: editor) { value, moving in change(setting.key, value, moving) }
                }
            }
        }
        .font(.system(size: 11)).controlSize(.mini).environment(\.colorScheme, .dark)
    }

    private var panels: [GeometrySettingPanel<GeometryNodeParameter>] {
        if node.kind == .group, let graph {
            // Settings that differ from part to part are listed with the choice of parts.
            return graph.settingPanels(of: node).map { panel in
                .init(title: panel.title, items: panel.items.filter { node.each?.settings[$0.key] == nil })
            }.filter { !$0.items.isEmpty }
        }
        return [.init(title: nil, items: (graph?.parameters(of: node) ?? node.kind.parameterList).filter { applies($0.key) })]
    }

    private func range(_ setting: GeometryNodeParameter) -> ClosedRange<Double>? {
        if node.kind == .trimCurve, node.setting("mode") == .string("factor") { return 0...1 }
        return setting.range
    }
}

/// Every node by purpose, with a search over names and descriptions.
struct GeometryNodeMenu: View {
    var snapshot: DocumentSnapshot?
    var addGroup: (NodeGroupID, String) -> Void = { _, _ in }
    var addEachPart: (() -> Void)?
    let add: (GeometryNodeKind) -> Void
    @State private var search = ""
    @FocusState private var searching: Bool

    nonisolated static func matches(_ text: String) -> [(category: GeometryNodeCategory, kinds: [GeometryNodeKind])] {
        let words = text.lowercased().split(separator: " ")
        return GeometryNodeCategory.allCases.compactMap { category in
            let kinds = GeometryNodeKind.allCases.filter { kind in
                guard kind.category == category else { return false }
                let whole = "\(kind.title) \(kind.summary) \(category.rawValue)".lowercased()
                return words.allSatisfy { whole.contains($0) }
            }.sorted { a, b in
                func leads(_ kind: GeometryNodeKind) -> Bool { !words.isEmpty && kind.title.lowercased().hasPrefix(words[0]) }
                return leads(a) && !leads(b)
            }
            return kinds.isEmpty ? nil : (category, kinds)
        }
    }

    private static let eachPart = "Runs the nodes inside once for every copy, face or piece, so each can be different."
    private var offersParts: Bool {
        let whole = "for each part \(Self.eachPart) repeat loop".lowercased()
        return search.lowercased().split(separator: " ").allSatisfy { whole.contains($0) }
    }

    var body: some View {
        let groups = Self.matches(search), named = snapshot.map { GeometryGroupRows.items($0, matching: search) } ?? []
        VStack(alignment: .leading, spacing: 8) {
            StudioSearchField(prompt: "Find a node", text: $search)
                .focused($searching)
                .onSubmit {
                    let all = groups.flatMap(\.kinds)
                    let word = search.lowercased()
                    if !word.isEmpty, let kind = all.first(where: { $0.title.lowercased().hasPrefix(word) }) ?? all.first { add(kind) }
                    else if !word.isEmpty, let group = named.first { addGroup(group.id, group.name) }
                    else if !word.isEmpty, offersParts { addEachPart?() }
                }
                .accessibilityIdentifier("macpoly.nodeEditor.nodeSearch")
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    if let snapshot { GeometryGroupRows(snapshot: snapshot, search: search, add: addGroup) }
                    ForEach(groups, id: \.category) { group in
                        StudioCaption(group.category.rawValue).padding(.top, 6)
                        ForEach(group.kinds, id: \.self) { kind in GeometryMenuRow(title: kind.title, about: kind.summary, identifier: "macpoly.nodeEditor.add.\(kind.rawValue)") { add(kind) } }
                    }
                    if let addEachPart, offersParts {
                        StudioCaption("Repeat").padding(.top, 6)
                        GeometryMenuRow(title: "For Each Part", about: Self.eachPart, identifier: "macpoly.nodeEditor.add.forEachPart", action: addEachPart)
                    }
                    if groups.isEmpty && named.isEmpty && !(addEachPart != nil && offersParts) { StudioHint("No node matches “\(search)”.").padding(.vertical, 12) }
                }
            }
        }
        .padding(12).frame(width: 330, height: 440)
        .onAppear { searching = true }
    }
}

struct GeometryMenuRow: View {
    let title: String
    let about: String
    let identifier: String
    let action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 1) {
                Text(title).font(.system(size: 12.5, weight: .medium))
                Text(about).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 8).padding(.vertical, 4).frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(title).accessibilityHint(about)
        .accessibilityIdentifier(identifier)
    }
}

/// Offers the settings of one node on the object, or takes them back.
struct GeometryOfferMenu: View {
    let node: GeometryNode
    let graph: GeometryNodeGraph
    let apply: @MainActor (GeometryNodeGraph) -> Void
    let fail: @MainActor (String) -> Void

    private struct Item: Identifiable {
        let id: GeometryGraphInput.Target
        let name: String
    }

    private var items: [Item] {
        graph.parameters(of: node).map { Item(id: .init(node.id, key: $0.key), name: $0.label) }
            + (node.fields?.sockets.map { Item(id: .init(node.id, .field, key: $0.id), name: $0.name) } ?? [])
            + (node.fields?.nodes.filter { $0.op.looksUpObject }.map { Item(id: .init(node.id, .lookup, key: $0.id), name: "Object for \($0.op.title)") } ?? [])
    }

    var body: some View {
        let items = items.filter { graph.accepted(by: $0.id) != nil }
        if !items.isEmpty {
            Menu(graph.isGroupBody ? "Show on Group" : "Show on Object") {
                ForEach(items) { item in
                    let known = graph.inputs.first { $0.targets.contains(item.id) }
                    Toggle(item.name, isOn: Binding(get: { known != nil }, set: { on in
                        var draft = graph
                        do {
                            if on { try draft.expose(item.id, name: item.name) } else if let known { draft.removeInput(known.id) }
                            apply(draft)
                        } catch { fail(error.localizedDescription) }
                    }))
                }
            }
            .fixedSize().controlSize(.mini).environment(\.colorScheme, .dark)
            .help(graph.isGroupBody ? "Choose which settings the group shows on the outside, so each object can have its own values."
                  : "Choose which settings appear in the inspector, so the object can be adjusted without opening this graph.")
            .accessibilityIdentifier("macpoly.nodeEditor.offerInputs")
        }
    }
}
