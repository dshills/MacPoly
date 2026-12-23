import AppKit
import PolyCore
import PolyStorage
import SwiftUI

/// The look of a number or text that can be typed on a card.
struct MaterialNodeField: ViewModifier {
    @Environment(\.studioColors) private var colors
    let width: CGFloat
    func body(content: Content) -> some View {
        content.textFieldStyle(.plain).labelsHidden().multilineTextAlignment(.trailing).monospacedDigit()
            .font(.system(size: 11)).padding(.horizontal, 5).frame(width: width, height: 19)
            .background(colors.field, in: RoundedRectangle(cornerRadius: 5, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 5, style: .continuous).strokeBorder(Color.primary.opacity(0.12), lineWidth: 1))
    }
}

/// One setting with the control that fits its type.
struct MaterialNodeSettingControl: View {
    let setting: ShaderNodeSetting
    let value: NodeValue
    let change: @MainActor (NodeValue, MaterialNodeSession.Phase) -> Void
    @State private var held: ClosedRange<Double>?
    @State private var latest: NodeValue?
    static let label: CGFloat = 80

    var body: some View {
        content
            .font(.system(size: 11)).controlSize(.small)
            .help(setting.help.isEmpty ? setting.label : setting.help)
            .accessibilityIdentifier("macpoly.nodeEditor.setting.\(setting.key)")
            .onDisappear { if let latest, held != nil { change(latest, .done) } }
    }

    @ViewBuilder private var content: some View {
        switch value {
        case .float(let x): number(x)
        case .int(let n):
            HStack(spacing: 6) {
                title
                Spacer(minLength: 0)
                field(Double(n)) { .int(Int(fit($0.rounded()))) }
                Stepper(setting.label, value: Binding(get: { n }, set: { change(.int(Int(fit(Double($0)))), .done) }),
                        in: Int(setting.range?.lowerBound ?? -1e6)...Int(setting.range?.upperBound ?? 1e6)).labelsHidden()
            }
        case .bool(let on):
            Toggle(setting.label, isOn: Binding(get: { on }, set: { change(.bool($0), .done) })).toggleStyle(.checkbox)
                .frame(maxWidth: .infinity, alignment: .leading)
        case .color(let color):
            HStack(spacing: 6) {
                title
                Spacer(minLength: 0)
                ColorPicker(setting.label, selection: Binding(get: { Color(graph: SIMD4(color.x, color.y, color.z, 1)) }, set: { picked in
                    guard var next = picked.graphColor else { return }
                    next.w = color.w
                    if !next.isNear(color) { change(.color(next), .streaming) }
                }), supportsOpacity: false).labelsHidden()
            }
        case .vec3(let v):
            VStack(alignment: .leading, spacing: 3) {
                title.frame(height: 18)
                HStack(spacing: 5) {
                    ForEach(0..<3, id: \.self) { i in
                        let axis = ["X", "Y", "Z"][i]
                        HStack(spacing: 3) {
                            Text(axis).font(.system(size: 9.5, weight: .bold, design: .rounded))
                                .foregroundStyle([AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][i])
                            TextField("\(setting.label) \(axis)", value: Binding(get: { v[i] }, set: { typed in
                                guard typed.isFinite else { return }
                                var next = v
                                next[i] = min(1e6, max(-1e6, typed))
                                if next != v { change(.vec3(next), .done) }
                            }), format: .number.precision(.fractionLength(0...3)).grouping(.never))
                            .modifier(MaterialNodeField(width: 55))
                        }
                    }
                }
            }
        case .string(let text):
            HStack(spacing: 6) {
                title
                Picker(setting.label, selection: Binding(get: { text }, set: { change(.string($0), .done) })) {
                    ForEach(setting.choices, id: \.value) { Text($0.label).tag($0.value) }
                    if !setting.choices.contains(where: { $0.value == text }) { Text("Unknown").tag(text) }
                }
                .labelsHidden().frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
    }

    private var title: some View { Text(setting.label).lineLimit(1).minimumScaleFactor(0.8).frame(width: Self.label, alignment: .leading) }

    private func fit(_ x: Double) -> Double {
        guard x.isFinite else { return 0 }
        // Without a range of its own a number still has to fit an Int.
        let range = setting.range ?? -1e6...1e6
        return min(range.upperBound, max(range.lowerBound, x))
    }

    /// A setting may allow a thousand, but a slider that long cannot be aimed. It grows with the value.
    private func reach(_ x: Double) -> ClosedRange<Double> {
        let range = setting.range ?? -1e6...1e6
        guard range.upperBound - range.lowerBound > 20 else { return range }
        var top = 1.0
        while top <= max(abs(x), abs(setting.standard.floatValue ?? 0)), top < 1e7 { top *= 10 }
        return max(range.lowerBound, -top)...min(range.upperBound, top)
    }

    private func number(_ x: Double) -> some View {
        let span = held ?? reach(x)
        return HStack(spacing: 6) {
            title
            Slider(value: Binding(get: { min(span.upperBound, max(span.lowerBound, x)) }, set: { moved in
                let next = NodeValue.float(fit(tidy(moved, in: span)))
                guard next != value else { return }
                latest = next
                // A click on the track or a key press has no drag around it.
                change(next, held == nil ? .streaming : .moving)
            }), in: span) { Text(setting.label) } onEditingChanged: { moving in
                if moving { (held, latest) = (span, nil) } else {
                    held = nil
                    if let latest { change(latest, .done) }
                    latest = nil
                }
            }
            .labelsHidden().controlSize(.mini).accessibilityLabel(setting.label)
            field(x) { .float(fit($0)) }
        }
    }

    /// Slider positions are rounded to what can be told apart.
    private func tidy(_ x: Double, in span: ClosedRange<Double>) -> Double {
        let step = pow(10, floor(log10(max(1e-9, span.upperBound - span.lowerBound)))) / 1000
        return (x / step).rounded() * step
    }

    private func field(_ x: Double, make: @escaping (Double) -> NodeValue) -> some View {
        TextField("\(setting.label) value", value: Binding(get: { x }, set: { typed in
            guard typed.isFinite else { return }
            let next = make(typed)
            if next != value { change(next, .done) }
        }), format: .number.precision(.fractionLength(0...3)).grouping(.never))
        .modifier(MaterialNodeField(width: 50))
    }
}

/// A dot that a wire starts or ends at. It can be clicked or dragged, and pressed from the keyboard in the node list.
struct MaterialNodeDot: View {
    enum State { case idle, linked, source, target }
    @Environment(\.studioColors) private var colors
    let type: NodeSocketType
    let state: State

    var body: some View {
        Circle()
            .fill(state == .idle || state == .target ? colors.field : type.wire)
            .overlay(Circle().strokeBorder(type.wire, lineWidth: 2))
            .overlay { if state == .source || state == .target { Circle().inset(by: -3).strokeBorder(colors.accent, lineWidth: 1.5) } }
            .frame(width: MaterialNodeLayout.dot, height: MaterialNodeLayout.dot)
            .frame(width: 24, height: 22)
            .contentShape(Rectangle())
    }
}

/// One node: its picture, its connections and only the settings that matter right now.
struct MaterialNodeCard: View {
    @Environment(\.studioColors) private var colors
    let node: ShaderNode
    let layout: MaterialNodeLayout
    let linkedInputs: Set<String>
    let linkedOutputs: Set<String>
    let picture: CGImage?
    var isDrawingPicture = false
    let showsPicture: Bool
    let image: PolyCore.ImageResource?
    let projectImages: [PolyCore.ImageResource]
    var isChosen = false
    var isInLoop = false
    /// The output that a wire is being drawn from.
    var source: MaterialSocketID?
    /// Uses buttons, which the keyboard can reach, instead of dots that can be dragged.
    var isListed = false
    let actions: Actions

    struct Actions {
        var set: @MainActor (_ key: String, NodeValue, MaterialNodeSession.Phase) -> Void
        var change: @MainActor (_ label: String, MaterialNodeSession.Phase, (inout ShaderNode) -> Void) -> Void
        var press: @MainActor (MaterialSocketID) -> Void
        var pull: @MainActor (MaterialSocketID, DragGesture.Value, _ ended: Bool) -> Void
        var move: @MainActor (DragGesture.Value, _ ended: Bool) -> Void
        var choose: @MainActor () -> Void
        var openImage: @MainActor () -> Void
        var useImage: @MainActor (ImageID) -> Void
        var duplicate: @MainActor () -> Void
        var disconnect: @MainActor () -> Void
        var remove: @MainActor () -> Void
    }

    private var tint: Color { node.kind.category.tint }

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 11, style: .continuous)
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                header
                top.frame(height: layout.top)
            }
            ForEach(layout.rows) { row in
                content(row)
                    .padding(.horizontal, MaterialNodeLayout.inset)
                    .frame(width: MaterialNodeLayout.width, height: row.height)
                    .offset(y: row.y)
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
        .background(colors.sidebar)
        .clipShape(shape)
        .overlay(shape.strokeBorder(isInLoop ? Color.red : isChosen ? colors.accent : Color.primary.opacity(colors.isLight ? 0.14 : 0.16),
                                    lineWidth: isInLoop || isChosen ? 2 : 1).allowsHitTesting(false))
        .background(shape.fill(colors.sidebar).shadow(color: .black.opacity(colors.isLight ? 0.13 : 0.38), radius: isChosen ? 11 : 6, y: 3))
        .overlay(alignment: .topLeading) { dots }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(node.name) node")
        .accessibilityIdentifier("macpoly.nodeEditor.node.\(node.kind.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 7) {
            Image(systemName: node.kind.symbol).font(.system(size: 11, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 20, height: 20).background(tint.gradient, in: RoundedRectangle(cornerRadius: 5.5, style: .continuous))
            Text(node.name).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 4)
            if node.kind != .principledOutput {
                Button("Remove Node", systemImage: "xmark", action: actions.remove)
                    .labelStyle(.iconOnly).font(.system(size: 9, weight: .bold)).foregroundStyle(.secondary).buttonStyle(.plain)
                    .frame(width: 20, height: 20).contentShape(Rectangle())
                    .help("Remove this node").accessibilityLabel("Remove node \(node.name)")
            }
        }
        .padding(.leading, 7).padding(.trailing, 6)
        .frame(width: MaterialNodeLayout.width, height: MaterialNodeLayout.header)
        .background(tint.opacity(colors.isLight ? 0.16 : 0.20))
        .contentShape(Rectangle())
        .help(node.kind.summary)
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(MaterialNodeEditor.space))
            .onChanged { actions.move($0, false) }.onEnded { actions.move($0, true) }, including: isListed ? .subviews : .all)
        .simultaneousGesture(TapGesture().onEnded { actions.choose() })
        .contextMenu {
            Button("Duplicate", systemImage: "plus.square.on.square", action: actions.duplicate).disabled(node.kind == .principledOutput)
            Button("Disconnect", systemImage: "scissors", action: actions.disconnect).disabled(linkedInputs.isEmpty && linkedOutputs.isEmpty)
            Divider()
            Button("Remove", systemImage: "trash", role: .destructive, action: actions.remove).disabled(node.kind == .principledOutput)
        }
    }

    private var top: some View {
        HStack(spacing: 10) {
            if showsPicture {
                let shape = RoundedRectangle(cornerRadius: 7, style: .continuous)
                ZStack {
                    colors.field
                    if let picture { Image(decorative: picture, scale: 2).resizable().interpolation(.medium) } else {
                        Image(systemName: node.kind.symbol).font(.system(size: 18, weight: .light)).foregroundStyle(.tertiary)
                            .symbolEffect(.pulse, isActive: isDrawingPicture)
                    }
                }
                .frame(width: MaterialNodeLayout.picture, height: MaterialNodeLayout.picture)
                .clipShape(shape).overlay(shape.strokeBorder(Color.primary.opacity(0.14), lineWidth: 1))
                .help("What this node makes").accessibilityHidden(true)
            }
            if layout.outputs.isEmpty {
                Text("The finished surface. Connect what should drive each part.")
                    .font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                ForEach(layout.outputs) { socket in
                    Text(socket.label).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.85)).frame(height: MaterialNodeLayout.outputRow)
                }
            }
            .accessibilityHidden(true)
        }
        .padding(.horizontal, MaterialNodeLayout.inset)
        .frame(width: MaterialNodeLayout.width)
    }

    @ViewBuilder private func content(_ row: MaterialNodeLayout.Row) -> some View {
        switch row.content {
        case .setting(let setting): control(setting)
        case .input(let socket, let setting):
            if let setting, !linkedInputs.contains(socket.name) { control(setting) } else {
                Text(setting?.label ?? socket.label).font(.system(size: 11)).frame(maxWidth: .infinity, alignment: .leading)
                    .foregroundStyle(.primary.opacity(0.85))
                    .help(setting?.help.isEmpty == false ? setting?.help ?? "" : "Takes a \(socket.type.plainName)")
            }
        case .ramp:
            MaterialRampEditor(ramp: node.ramp, blend: .init(rawValue: node.setting("interpolation").stringValue ?? "") ?? .linear) { ramp, phase in
                actions.change("Edit Color Ramp", phase) { $0.ramp = ramp }
            }
        case .curves:
            MaterialCurveEditor(curves: node.curves) { curves, phase in actions.change("Edit Color Curves", phase) { $0.curves = curves } }
        case .image: imageRow
        }
    }

    private func control(_ setting: ShaderNodeSetting) -> some View {
        MaterialNodeSettingControl(setting: setting, value: node.value(of: setting)) { value, phase in actions.set(setting.key, value, phase) }
    }

    private var imageRow: some View {
        VStack(alignment: .leading, spacing: 3) {
            Menu {
                Button("Open File…", systemImage: "folder", action: actions.openImage)
                if !projectImages.isEmpty {
                    Section("In This Project") {
                        ForEach(projectImages) { item in Button(item.name) { actions.useImage(item.id) } }
                    }
                }
            } label: { Text(image?.name ?? "Choose Image…").lineLimit(1).truncationMode(.middle) }
                .controlSize(.small)
                .help("Use a picture of this project, or open a PNG, JPEG, TIFF or HEIC file")
                .accessibilityIdentifier("macpoly.nodeEditor.chooseImage")
            Group {
                if let image, !image.isMissingOrCorrupt { Text("\(String(image.width)) × \(String(image.height)) pixels").foregroundStyle(.secondary) }
                else {
                    Label(node.texture == nil ? "No image yet, so this node is empty." : "The image is missing. Choose it again.",
                          systemImage: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                }
            }
            .font(.system(size: 10.5)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    // MARK: - Sockets

    private var dots: some View {
        ZStack(alignment: .topLeading) {
            ForEach(Array(layout.outputs.enumerated()), id: \.element.id) { i, socket in
                dot(socket, output: true, at: CGPoint(x: MaterialNodeLayout.width, y: layout.outputY(i)), linked: linkedOutputs.contains(socket.name))
            }
            ForEach(layout.inputs) { socket in
                dot(socket, output: false, at: layout.point(of: socket.name, output: false), linked: linkedInputs.contains(socket.name))
            }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    @ViewBuilder private func dot(_ socket: ShaderNodeSocket, output: Bool, at point: CGPoint, linked: Bool) -> some View {
        let id = MaterialSocketID(node: node.id, socket: socket.name, output: output)
        let label = node.kind.settings.first { $0.socket == socket.name && !output }?.label ?? socket.label
        let isTarget = source.map { $0.node != node.id && $0.output != output } ?? false
        let state: MaterialNodeDot.State = source == id ? .source : isTarget ? .target : linked ? .linked : .idle
        let hint = source != nil && isTarget ? "Finish the connection" : output ? "Start a connection" : linked ? "Disconnect" : "Start a connection from here"
        Group {
            if isListed {
                Button { actions.press(id) } label: { MaterialNodeDot(type: socket.type, state: state) }.buttonStyle(.plain)
            } else {
                MaterialNodeDot(type: socket.type, state: state)
                    .onTapGesture { actions.press(id) }
                    .gesture(DragGesture(minimumDistance: 3, coordinateSpace: .named(MaterialNodeEditor.space))
                        .onChanged { actions.pull(id, $0, false) }.onEnded { actions.pull(id, $0, true) })
                    .accessibilityElement()
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction { actions.press(id) }
            }
        }
        .help(output ? "\(label): drag to where it should go, or click it and then an input." : linked ? "\(label): click to disconnect, or drag the wire elsewhere." : "\(label) takes a \(socket.type.plainName).")
        .accessibilityLabel("\(node.name), \(output ? "output" : "input") \(label), \(socket.type.plainName)")
        .accessibilityValue(source == id ? "Connecting" : linked ? "Connected" : "Not connected")
        .accessibilityHint(hint)
        .accessibilityIdentifier("macpoly.nodeEditor.\(output ? "output" : "input").\(node.kind.rawValue).\(socket.name)")
        .position(point)
    }
}

extension MaterialNodeSession {
    /// Asks for a picture file and puts it on an Image node. The new image and its use are one undo step.
    func openImage(for node: NodeID, of id: MaterialID) {
        let panel = NSOpenPanel()
        panel.title = "Choose an Image"
        panel.prompt = "Use Image"
        panel.allowedContentTypes = ReferenceImageFile.types
        guard panel.runModal() == .OK, let url = panel.url else { return }
        Task { [weak self] in
            let result = await Task.detached(priority: .userInitiated) { Swift.Result { try ReferenceImageFile.load(from: url) } }.value
            guard let self, let editor else { return }
            switch result {
            case .failure(let error): editor.reportTransientError(error.localizedDescription)
            case .success(let image): use(image, on: node, of: id)
            }
        }
    }

    func use(_ image: PolyCore.ImageResource, on node: NodeID, of id: MaterialID) {
        guard var graph = graph(for: id), let i = graph.nodes.firstIndex(where: { $0.id == node }), graph.nodes[i].kind == .imageTexture else { return }
        // The same picture is stored once.
        let known = images(for: id).values.first { $0.sha256 == image.sha256 && !$0.isMissingOrCorrupt }
        graph.nodes[i].texture = TextureBinding(imageID: known?.id ?? image.id)
        apply(graph, to: id, label: "Choose Image", setup: known == nil ? [.addImage(image: image)] : [])
    }
}
