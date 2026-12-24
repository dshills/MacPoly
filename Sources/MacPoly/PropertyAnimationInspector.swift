import SwiftUI
import PolyCore
import PolyEvaluation

struct PropertyAnimationInspector: View {
    @Bindable var editor: DocumentEditorState
    let host: ObjectID

    var body: some View {
        StudioSection("Animate a Value", systemImage: "waveform.path") {
            PropertyControls(editor: editor, host: host)
        }
    }
}

private struct PropertyChoice: Identifiable {
    let id: AnimatedPath
    let label: String

    static func list(in doc: DocumentSnapshot, host: ObjectID) -> [Self] {
        var items = [Self]()
        func add(_ owner: UUID, _ name: String, _ channels: [AnimatedChannel], element: UUID? = nil, key: String? = nil, label: String? = nil) {
            for channel in channels {
                items.append(Self(id: .init(owner, channel, element: element, key: key), label: "\(name) · \(label ?? key ?? channel.rawValue)"))
            }
        }
        for id in [host] + doc.objectOrder.filter({ $0 != host }) {
            guard let object = doc.objects[id] else { continue }
            let owner = id.rawValue
            for (index, constraint) in object.constraints.enumerated() {
                if constraint.kind.influenceTakesKeys {
                    add(owner, object.name + " · " + constraint.shownName + " #\(index + 1)", [.constraintInfluence], element: constraint.id)
                }
            }
            add(owner, object.name, [.locationX, .locationY, .locationZ, .scaleX, .scaleY, .scaleZ])
            switch object.kind {
            case .light: add(owner, object.name, [.lightIntensity, .lightRed, .lightGreen, .lightBlue])
            case .camera(let camera):
                if case .perspective = camera.projection { add(owner, object.name, [.cameraFocalLength]) }
                add(owner, object.name, CameraOptics.animatedChannels.filter { camera.optics.value(of: $0) != nil })
            case .mesh(let data):
                for shape in data.shapeKeys {
                    add(owner, object.name + " · " + shape.name, [.shapeWeight], element: shape.id.rawValue)
                }
                for control in data.faceControls {
                    let reach = control.reach
                    let channels = [(AnimatedChannel.faceControlX, reach.x), (.faceControlY, reach.y)].filter { $0.1.lowerBound < $0.1.upperBound }.map(\.0)
                    add(owner, object.name + " · " + control.name, channels, element: control.id)
                }
                for (i, modifier) in data.modifiers.enumerated() {
                    let name = object.name + " · Modifier \(i+1)"
                    switch modifier.kind {
                    case .bevel: add(owner, name, [.bevelWidth], element: modifier.id.rawValue)
                    case .solidify: add(owner, name, [.thickness], element: modifier.id.rawValue)
                    case .simpleDeform: add(owner, name, [.deformFactor], element: modifier.id.rawValue)
                    default: break
                    }
                    for number in modifier.numbers {
                        add(owner, object.name + " · " + modifier.name, [.modifierNumber], element: modifier.id.rawValue, key: number.key, label: number.label)
                    }
                }
                if let graph = data.geometryGraph {
                    for input in graph.inputs {
                        for key in GeometryNodeGraph.animationKeys(of: input) {
                            add(owner, object.name + " · " + input.name, [.geometryInput], element: graph.id.rawValue, key: key)
                        }
                    }
                }
                for node in data.geometryGraph?.nodes ?? [] {
                    for key in node.parameters.keys.sorted() {
                        // A setting offered on the object is listed there. The node's own copy is not read.
                        guard case .float = node.parameters[key],
                              data.geometryGraph?.inputs.contains(where: { $0.targets.contains(.init(node.id, key: key)) }) != true else { continue }
                        add(owner, object.name + " · " + node.name, [.geometryInput], element: node.id.rawValue, key: key)
                    }
                }
            case .empty: break
            }
            for item in doc.propertyAnimation?.custom ?? [] where item.path.owner == owner {
                add(owner, object.name, [.custom], key: item.path.key)
            }
        }
        for id in doc.materials.keys.sorted() {
            guard let material = doc.materials[id] else { continue }
            add(id.rawValue, material.name, [.baseRed, .baseGreen, .baseBlue, .opacity, .metallic, .roughness,
                                             .emissionRed, .emissionGreen, .emissionBlue])
            if let program = material.shaderGraph?.program, !program.baked {
                for node in program.nodes where node.op == .constant {
                    if case .float = node.value { add(id.rawValue, material.name, [.shaderInput], key: node.id) }
                }
            }
        }
        for id in doc.skeletons.keys.sorted() {
            guard let rig = doc.skeletons[id] else { continue }
            for joint in rig.joints {
                add(id.rawValue, rig.name + " · " + joint.name, [.jointX, .jointY, .jointZ, .jointAngle], element: joint.id.rawValue)
            }
        }
        return items
    }
}

private struct PropertyControls: View {
    @Bindable var editor: DocumentEditorState
    let host: ObjectID
    @State private var selected: AnimatedPath?
    @State private var value = 0.0
    @State private var mode = InterpolationMode.linear
    @State private var custom = ""
    @State private var expression = ""
    @State private var variables: [String: AnimatedPath] = [:]

    private var animation: PropertyAnimation { editor.snapshot.propertyAnimation ?? .init() }
    private var target: AnimatedPath { selected ?? .init(host.rawValue, .locationX) }
    private var currentDriver: PropertyDriver? { animation.drivers.first { $0.target == target } }

    private func commit(_ update: (inout PropertyAnimation) -> Void) {
        var next = animation
        update(&next)
        if editor.commit(.setPropertyAnimation(next)) { load() }
    }

    /// The first key of a scene brings its clip along, as in the timeline.
    private func firstKey() {
        let clip = editor.firstClip
        var next = animation
        next.curves.append(PropertyCurve(clipID: clip.id, target: target, keys: [.init(tick: clip.tick(atFrame: editor.currentFrame), value: .scalar(value), interpolation: mode)]))
        if editor.commit(.batch(commands: [.createClip(clip: clip), .setPropertyAnimation(next)], label: "Key Property")) { load() }
    }

    private func load() {
        expression = currentDriver?.expression ?? ""
        variables = currentDriver?.variables ?? [:]
        let rest = try? target.defaultValue(in: editor.snapshot, custom: animation.custom)
        value = editor.currentPacket?.evaluatedPose.propertyValues[target] ?? rest ?? 0
    }

    var body: some View {
        let options = PropertyChoice.list(in: editor.snapshot, host: host)
        VStack(alignment: .leading, spacing: 7) {
            Picker("Target", selection: Binding(get: { target }, set: { selected = $0 })) {
                ForEach(options.filter { $0.id.channel != .jointAngle }) { option in Text(option.label).tag(option.id) }
            }
            if let live = editor.currentPacket?.evaluatedPose.propertyValues[target] {
                Text("Evaluated  \(live.formatted())").font(.caption).monospacedDigit()
            }
            TextField("Value", value: $value, format: .number)
            if let clip = editor.activeClip {
                keyControls(clip: clip)
            } else {
                Button("Key frame \(editor.currentFrame)", action: firstKey)
            }
            Divider()
            driverControls(options: options)
            Divider()
            HStack {
                TextField("Custom property name", text: $custom)
                Button("Set value") {
                    let item = CustomProperty(objectID: host, key: custom, value: value)
                    commit { data in
                        data.custom.removeAll { $0.path == item.path }
                        data.custom.append(item)
                    }
                    if animation.custom.contains(item) { selected = item.path }
                }.disabled(custom.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if target.channel == .custom {
                Button("Remove custom property") {
                    commit { $0.custom.removeAll { $0.path == target } }
                    if !animation.custom.contains(where: { $0.path == target }) { selected = nil }
                }
            }
        }
        .controlSize(.small)
        .onChange(of: target, initial: true) { load() }
        .onChange(of: editor.snapshot.propertyAnimation) { load() }
    }

    @ViewBuilder private func keyControls(clip: AnimationClip) -> some View {
        let tick = clip.tick(atFrame: editor.currentFrame)
        let curve = animation.curves.first { $0.target == target && $0.clipID == clip.id }
        Picker("Interpolation", selection: $mode) {
            ForEach(InterpolationMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        HStack {
            Button("Key frame \(editor.currentFrame)") {
                commit { data in
                    var next = curve ?? PropertyCurve(clipID: clip.id, target: target, keys: [])
                    if let i = next.keys.firstIndex(where: { $0.tick == tick }) {
                        next.keys[i].value = .scalar(value)
                        next.keys[i].interpolation = mode
                    } else {
                        next.keys.append(.init(tick: tick, value: .scalar(value), interpolation: mode))
                        next.keys.sort { $0.tick < $1.tick }
                    }
                    data.curves.removeAll { $0.id == next.id }
                    data.curves.append(next)
                }
            }
            if let curve {
                Menu("Remove") {
                    if let key = curve.keys.first(where: { $0.tick == tick }) {
                        Button("Current key") {
                            commit { data in
                                var next = curve
                                next.keys.removeAll { $0.id == key.id }
                                next.channel?.handles.removeAll { $0.keyID == key.id }
                                data.curves.removeAll { $0.id == next.id }
                                if !next.keys.isEmpty { data.curves.append(next) }
                            }
                        }
                    }
                    Button("Curve") { commit { $0.curves.removeAll { $0.id == curve.id } } }
                }
            }
        }
        if let curve { Text("\(clip.name) · \(curve.keys.count) keys").font(.caption) }
    }

    @ViewBuilder private func driverControls(options: [PropertyChoice]) -> some View {
        TextField("Expression, e.g. sin(time) + x", text: $expression)
        Text("Time in seconds uses time. Use tick for integer ticks and pi for π. Joint angles use radians.").font(.caption)
        if !expression.isEmpty {
            switch Result(catching: { try DriverExpression(expression) }) {
            case .failure(let error): Text(error.localizedDescription).font(.caption).foregroundStyle(.orange)
            case .success(let syntax):
                let inputs = syntax.variables.subtracting(["tick","time"]).sorted()
                ForEach(inputs, id: \.self) { name in
                    Picker(name, selection: Binding(get: { variables[name] }, set: { variables[name] = $0 })) {
                        Text("Select input").tag(nil as AnimatedPath?)
                        ForEach(options.filter { $0.id != target }) { item in Text(item.label).tag(Optional(item.id)) }
                    }
                }
                Button("Apply driver") {
                    commit { data in
                        data.drivers.removeAll { $0.target == target }
                        let inputs = variables.filter { syntax.variables.contains($0.key) }
                        data.drivers.append(.init(target: target, expression: expression, variables: inputs))
                    }
                }.disabled(inputs.contains { variables[$0] == nil })
            }
        }
        if currentDriver != nil {
            Button("Remove driver") { commit { $0.drivers.removeAll { $0.target == target } } }
        }
    }
}
