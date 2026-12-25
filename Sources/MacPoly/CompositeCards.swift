import PolyCore
import PolyMetal
import SwiftUI

/// One operation: what it makes, what it reads and its settings.
struct CompositeNodeCard: View {
    struct Actions {
        var set: @MainActor (_ key: String, NodeValue, NodeEditPhase) -> Void
        var change: @MainActor (NodeEditPhase, (inout CompositeEffect) -> Void) -> Void
        var press: @MainActor (NodeSocketID) -> Void
        var pull: @MainActor (NodeSocketID, DragGesture.Value, _ ended: Bool) -> Void
        var move: @MainActor (DragGesture.Value, _ ended: Bool) -> Void
        var choose: @MainActor () -> Void
        var show: @MainActor () -> Void
        var mute: @MainActor () -> Void
        var duplicate: @MainActor () -> Void
        var disconnect: @MainActor () -> Void
        var remove: @MainActor () -> Void
    }

    @Environment(\.studioColors) private var colors
    let id: NodeID
    /// Drags start from here.
    let place: SIMD2<Double>
    /// Nil for the finished picture.
    let node: CompositeNode?
    let title: String
    let layout: CompositeCardLayout
    let linkedInputs: Set<String>
    let isUsed: Bool
    let picture: CompositeMade?
    let showsPicture: Bool
    var isShown = false
    var isMuted = false
    var isChosen = false
    var isInLoop = false
    var source: NodeSocketID?
    var isListed = false
    /// Rows for sources, passes and chosen objects, which need to know the project.
    let editor: DocumentEditorState
    let graph: CompositeGraph
    let actions: Actions

    static let prefix = "macpoly.compositing"
    private var kind: String { node?.operation.typeName ?? "output" }
    private var tint: Color { node?.operation.info.category.tint ?? Color(red: 0.90, green: 0.32, blue: 0.44) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            VStack(alignment: .leading, spacing: 0) {
                header
                top.frame(width: CompositeCardLayout.width, height: layout.top)
            }
            ForEach(layout.rows) { row in
                content(row)
                    .padding(.horizontal, CompositeCardLayout.inset)
                    .frame(width: CompositeCardLayout.width, height: row.height)
                    .offset(y: row.y)
                    .opacity(isMuted ? 0.45 : 1)
            }
        }
        .modifier(NodeCardFrame(size: layout.size, isChosen: isChosen, hasProblem: isInLoop))
        .overlay(alignment: .topLeading) { dots }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(title) card" + (isMuted ? ", off" : ""))
        .accessibilityIdentifier("\(Self.prefix).node.\(kind)")
    }

    private var header: some View {
        HStack(spacing: 7) {
            NodeBadge(symbol: node?.operation.symbol ?? "photo.artframe", tint: isMuted ? .gray : tint)
            Text(title).font(.system(size: 12, weight: .semibold)).lineLimit(1).strikethrough(isMuted).foregroundStyle(isMuted ? .secondary : .primary)
            Spacer(minLength: 4)
            if let node {
                if !node.operation.ports.isEmpty {
                    button(isMuted ? "Turn On" : "Turn Off", isMuted ? "circle" : "power", size: 10.5, action: actions.mute)
                        .help(isMuted ? "Use this step again" : "Leave this step out. The picture passes through unchanged.")
                        .accessibilityIdentifier("\(Self.prefix).mute.\(kind)")
                }
                button("Remove", "xmark", size: 9, action: actions.remove).help("Remove this card").accessibilityLabel("Remove \(title)")
            }
        }
        .padding(.leading, 7).padding(.trailing, 6)
        .frame(width: CompositeCardLayout.width, height: CompositeCardLayout.header)
        .background((isMuted ? Color.gray : tint).opacity(colors.isLight ? 0.16 : 0.20))
        .contentShape(Rectangle())
        .help(node?.operation.info.help ?? "What the render shows after all steps")
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(NodeBoardState.space))
            .onChanged { actions.move($0, false) }.onEnded { actions.move($0, true) }, including: isListed ? .subviews : .all)
        .simultaneousGesture(TapGesture().onEnded { actions.choose() })
        .contextMenu {
            Button("Show This Result", systemImage: "eye", action: actions.show)
            if let node {
                Button(isMuted ? "Turn On" : "Turn Off", systemImage: "power", action: actions.mute).disabled(node.operation.ports.isEmpty)
                Button("Duplicate", systemImage: "plus.square.on.square", action: actions.duplicate)
                Button("Disconnect", systemImage: "scissors", action: actions.disconnect).disabled(linkedInputs.isEmpty)
                Divider()
                Button("Remove", systemImage: "trash", role: .destructive, action: actions.remove)
            }
        }
        .accessibilityIdentifier("\(Self.prefix).header.\(kind)")
    }

    private func button(_ label: String, _ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(label, systemImage: symbol, action: action)
            .labelStyle(.iconOnly).font(.system(size: size, weight: .bold)).foregroundStyle(.secondary).buttonStyle(.plain)
            .frame(width: 20, height: 20).contentShape(Rectangle())
    }

    private var top: some View {
        HStack(alignment: .top, spacing: 8) {
            if showsPicture {
                Button(action: actions.show) { CompositeThumbnail(made: picture, symbol: node?.operation.symbol ?? "photo.artframe", isShown: isShown) }
                    .buttonStyle(.plain).frame(width: CompositeCardLayout.picture.width, height: CompositeCardLayout.picture.height)
                    .help("Show this result large").accessibilityHidden(true)
            }
            Spacer(minLength: 0)
            VStack(alignment: .trailing, spacing: 0) {
                if let output = layout.output {
                    Text(output.plainName.capitalized).font(.system(size: 11)).foregroundStyle(.primary.opacity(0.85)).frame(height: 26).accessibilityHidden(true)
                } else { Color.clear.frame(width: 1, height: 26) }
                Spacer(minLength: 0)
                Button(action: actions.show) {
                    HStack(spacing: 4) {
                        Image(systemName: "eye").font(.system(size: 9.5, weight: .semibold))
                        Text(isShown ? "Shown" : "Show").font(.system(size: 10.5, weight: .semibold))
                    }
                    .fixedSize()
                        .foregroundStyle(isShown ? colors.onAccent : .primary.opacity(0.8))
                        .padding(.horizontal, 7).frame(height: 20)
                        .background(isShown ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule())
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain).help("Show this result large")
                .accessibilityLabel("Show the result of \(title)").accessibilityAddTraits(isShown ? .isSelected : [])
                .accessibilityIdentifier("\(Self.prefix).show.\(kind)")
            }
            .frame(height: layout.top - 12)
        }
        .padding(.horizontal, CompositeCardLayout.inset).padding(.vertical, 6)
        .opacity(isMuted ? 0.55 : 1)
    }

    @ViewBuilder private func content(_ row: CompositeCardLayout.Row) -> some View {
        switch row.content {
        case .setting(let setting): control(setting)
        case .input(let port, let setting):
            if let setting, !linkedInputs.contains(port.name) { control(setting) } else {
                HStack {
                    Text(port.label).foregroundStyle(.primary.opacity(0.85))
                    Spacer()
                    if port.name == "Mask", !linkedInputs.contains(port.name) { Text("Everywhere").foregroundStyle(.tertiary) }
                }
                .font(.system(size: 11))
                .help(port.name == "Mask" ? "Where this step works. Connect a mask to limit it." : "Takes a \(port.socket.plainName)")
            }
        case .ramp:
            if case .effect(let effect)? = node?.operation {
                MaterialRampEditor(ramp: effect.materialRamp, blend: .init(rawValue: effect.text("interpolation")) ?? .linear) { ramp, phase in
                    actions.change(phase) { $0.materialRamp = ramp }
                }
            }
        case .curves:
            if case .effect(let effect)? = node?.operation {
                MaterialCurveEditor(curves: effect.materialCurves) { curves, phase in actions.change(phase) { $0.materialCurves = curves } }
            }
        case .targets(let setting): CompositeTargetRow(editor: editor, graph: graph, id: id, setting: setting)
        case .source(let setting): CompositeSourceRow(editor: editor, graph: graph, id: id, setting: setting)
        case .pass: CompositePassRow(editor: editor, graph: graph, id: id)
        case .tone: CompositeToneRow(editor: editor, graph: graph)
        case .output(let name):
            Text(graph.outputs.count > 1 ? name : "Picture").font(.system(size: 11)).foregroundStyle(.primary.opacity(0.85)).frame(maxWidth: .infinity, alignment: .leading)
                .help("Connect what the render should show")
        }
    }

    private func control(_ setting: CompositeSetting) -> some View {
        // Multiply and Raise work on red, green and blue.
        NodeSettingControl(setting: setting, value: node?.operation.value(setting.key) ?? setting.standard, name: Self.prefix, parts: ["R", "G", "B"]) { value, phase in
            actions.set(setting.key, value, phase)
        }
    }

    private var dots: some View {
        let card = layout.card(id, at: .zero)
        return ZStack(alignment: .topLeading) {
            ForEach(card.outputs, id: \.name) { dot($0, output: true) }
            ForEach(card.inputs, id: \.name) { dot($0, output: false) }
        }
        .frame(width: layout.size.width, height: layout.size.height, alignment: .topLeading)
    }

    private func dot(_ socket: NodeBoardCard.Socket, output: Bool) -> some View {
        let port = node?.operation.info.ports.first { $0.name == socket.name }
        let kindOf = output ? layout.output : port?.socket ?? .color
        return NodeSocketButton(id: .init(node: id, socket: socket.name, output: output), color: socket.color, card: title, label: output ? "Result" : port?.label ?? "Picture",
                                carries: kindOf?.plainName ?? "picture", isLinked: output ? isUsed : node == nil || linkedInputs.contains(socket.name), source: source,
                                isListed: isListed, identifier: "\(Self.prefix).\(output ? "output" : "input").\(kind).\(socket.name)", press: actions.press, pull: actions.pull)
            .position(socket.point)
    }
}

/// A slider step changes one card, so the others are not worked out again. The actions read the present graph when they run.
extension CompositeNodeCard: @MainActor Equatable {
    static func == (a: Self, b: Self) -> Bool {
        a.id == b.id && a.place == b.place && a.node == b.node && a.title == b.title && a.linkedInputs == b.linkedInputs && a.isUsed == b.isUsed
            && a.picture?.image === b.picture?.image && a.showsPicture == b.showsPicture && a.isShown == b.isShown && a.isMuted == b.isMuted && a.isChosen == b.isChosen
            && a.isInLoop == b.isInLoop && a.source == b.source && a.isListed == b.isListed && a.editor === b.editor && a.graph.canvas == b.graph.canvas
            && a.graph.outputs == b.graph.outputs && (!a.layout.readsProject || a.graph == b.graph)
    }
}

/// The small picture on a card or a look, on a checkered ground where it is see-through.
struct CompositeThumbnail: View {
    @Environment(\.studioColors) private var colors
    let made: CompositeMade?
    let symbol: String
    var isShown = false
    var corner: CGFloat = 7

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: corner, style: .continuous)
        ZStack {
            colors.field
            if let made {
                Image(decorative: made.image, scale: 2).resizable().interpolation(.high).scaledToFit().background(CheckerPattern())
            } else {
                Image(systemName: symbol).font(.system(size: 20, weight: .light)).foregroundStyle(.tertiary)
            }
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(isShown ? colors.accent : Color.primary.opacity(0.14), lineWidth: isShown ? 2 : 1))
    }
}

/// Whether the finished picture gets the light of the scene or keeps the colors of its files.
struct CompositeToneRow: View {
    let editor: DocumentEditorState
    let graph: CompositeGraph

    var body: some View {
        let now = graph.displayTone
        HStack(spacing: 6) {
            Text("Color").frame(width: 48, alignment: .leading)
            Menu {
                ForEach(CompositeTone.allCases, id: \.self) { tone in
                    Toggle(isOn: Binding(get: { tone == now }, set: { _ in editor.compositing.edit { $0.tone = tone } })) {
                        Text(tone.title)
                        Text(tone == .scene ? "With the brightness and contrast of the scene" : "Pictures keep the colors they have")
                    }
                }
            } label: { Text(now.title).lineLimit(1) }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Color").accessibilityIdentifier("macpoly.compositing.tone")
        }
        .font(.system(size: 11)).controlSize(.small)
        .help(now == .scene ? "The picture gets the brightness and contrast of the scene, like every render." : "Pictures and files keep the colors they have. The light of the scene does not change them.")
    }
}

/// What a source stands for: this shot, another camera, scene or layer, or a picture.
struct CompositeSourceRow: View {
    let editor: DocumentEditorState
    let graph: CompositeGraph
    let id: NodeID
    let setting: CompositeSetting

    var body: some View {
        let scene = editor.snapshot, name = graph.node(id)?.operation.value(setting.key).stringValue ?? "", binding = graph.binding(of: name)
        let isMask = if case .input? = graph.node(id)?.operation { false } else { true }
        let session = editor.compositing, node = graph.node(id), file = session.file(of: node, in: graph)
        let missing = node.flatMap { session.missingFile(of: $0, in: graph) }, readers = graph.inputs.count { $0.source == name }
        HStack(spacing: 6) {
            if missing != nil {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange).accessibilityHidden(true)
                Text("\(name) is missing").lineLimit(1).truncationMode(.middle).layoutPriority(-1)
                Spacer(minLength: 0)
                Button("Choose File…") { session.openPicture(on: id, editor: editor) }.fixedSize()
                    .help("Choose the picture or EXR file for ‘\(name)’").accessibilityIdentifier("macpoly.compositing.chooseFile")
            } else { Text("Reads").frame(width: 48, alignment: .leading) }
            Menu {
                item("This Shot", "video", .shot, binding)
                Menu("Another Camera", systemImage: "video.badge.ellipsis") {
                    ForEach(cameras(scene), id: \.id) { camera in item(camera.name, "video", .render(scene: nil, layer: nil, camera: camera.id), binding) }
                }
                .disabled(cameras(scene).isEmpty)
                if let layout = scene.sceneLayout {
                    ForEach(layout.scenes) { place in
                        Menu(place.name, systemImage: "square.3.layers.3d") {
                            item("All of It", "square.stack", .render(scene: place.id, layer: nil, camera: nil), binding)
                            ForEach(place.layers, id: \.id) { layer in item(layer.name, "square", .render(scene: place.id, layer: layer.id, camera: nil), binding) }
                        }
                    }
                }
                if !isMask {
                    Section("Pictures in This Project") {
                        ForEach(images(scene)) { image in item(image.name, "photo", .picture(image.id), binding) }
                        Button("Open File…", systemImage: "folder") { session.openPicture(on: id, editor: editor) }
                        if binding != nil, readers > 1 {
                            Button("Open File for All \(readers) Cards That Read This…", systemImage: "folder.badge.plus") { session.openPicture(on: id, everywhere: true, editor: editor) }
                        }
                    }
                }
            } label: {
                if missing != nil { Label("Other Sources", systemImage: "ellipsis").labelStyle(.iconOnly) } else {
                    Text(file?.name ?? Self.title(binding, in: scene) ?? "Choose…").lineLimit(1).truncationMode(.middle)
                }
            }
            .frame(maxWidth: missing == nil ? .infinity : 34, alignment: .trailing)
            .accessibilityLabel("Source").accessibilityIdentifier("macpoly.compositing.source")
        }
        .font(.system(size: 11)).controlSize(.small)
        .help(file.map { "\($0.name), \($0.film.width) × \($0.film.height). It stays chosen until the project closes." }
            ?? (binding == nil ? "‘\(name)’ stands for nothing yet. Choose a file, a render or a picture." : "What this card reads"))
    }

    private func item(_ title: String, _ symbol: String, _ source: CompositeSource, _ now: CompositeSource?) -> some View {
        Toggle(isOn: Binding(get: { now == source }, set: { _ in editor.compositing.edit { try $0.use(source, named: title, on: id) } })) { Label(title, systemImage: symbol) }
    }

    private func cameras(_ scene: DocumentSnapshot) -> [SceneObject] {
        scene.objectOrder.compactMap { scene.objects[$0] }.filter { $0.kind.cameraData != nil && scene.belongsToSelectedScene($0.id) }
    }

    private func images(_ scene: DocumentSnapshot) -> [PolyCore.ImageResource] {
        let made = Set(scene.materials.values.flatMap { $0.shaderGraph?.maps?.images ?? [] })
        return scene.images.values.filter { !made.contains($0.id) && !$0.isMissingOrCorrupt }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    static func title(_ source: CompositeSource?, in scene: DocumentSnapshot) -> String? {
        switch source {
        case .picture(let id): scene.images[id]?.name ?? "Missing Picture"
        case .render(let place, let layer, let camera):
            if let camera { scene.objects[camera]?.name ?? "Missing Camera" } else if let place {
                scene.sceneLayout?.scenes.first { $0.id == place }.map { found in layer.flatMap { id in found.layers.first { $0.id == id }?.name } ?? found.name } ?? "Missing Scene"
            } else { "This Shot" }
        case nil: nil
        }
    }
}

struct CompositePassRow: View {
    let editor: DocumentEditorState
    let graph: CompositeGraph
    let id: NodeID

    var body: some View {
        let passes = CompositeRenderPass.all(custom: editor.snapshot.shaderAOVs), isQuick = editor.renderEngine != .pathTracer
        let reference: CompositeReference? = if case .input(let read)? = graph.node(id)?.operation { read } else { nil }
        let file = editor.compositing.file(of: graph.node(id), in: graph), part = reference.flatMap { file?.part(of: $0) }
        let now = file == nil ? passes.first { $0.pass == reference?.pass && $0.socket == reference?.socket } : nil
        // The separate passes stay without it. Quick adds the glow after the last card.
        let hasGlow = now?.pass == "Combined" && !isQuick && editor.pathTracerSettings.sceneGlow && editor.snapshot.environment.postProcess.bloomEnabled
        HStack(spacing: 6) {
            Text("Shows").frame(width: 48, alignment: .leading)
            Menu {
                // A file has its own parts.
                ForEach(file?.parts ?? []) { item in Toggle(item.title, isOn: Binding(get: { item == part }, set: { _ in editor.compositing.read(item, on: id) })) }
                ForEach(file == nil ? passes : []) { pass in
                    Toggle(isOn: Binding(get: { pass == now }, set: { _ in editor.compositing.edit { try $0.read(pass, on: id) } })) {
                        Text(pass.title)
                        if pass.needsRealistic, isQuick { Text("Needs Realistic") }
                    }
                }
            } label: { Text((part?.title ?? now?.title ?? reference?.pass ?? "") + (hasGlow ? ", with glow" : "")).lineLimit(1) }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .accessibilityLabel("Part of the source").accessibilityIdentifier("macpoly.compositing.pass")
        }
        .font(.system(size: 11)).controlSize(.small)
        .help(now?.needsRealistic == true && isQuick ? "Needs Realistic. Quick renders have colors and distances only."
            : hasGlow ? "The glow of the scene is already in this picture. The other parts do not have it." : "Which part of the render or file this card reads")
    }
}

/// The objects or materials of a mask, chosen by name or by clicking the picture.
struct CompositeTargetRow: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    let graph: CompositeGraph
    let id: NodeID
    let setting: CompositeSetting

    var body: some View {
        let scene = editor.snapshot, isObjects = setting.control == .objects, isPicking = editor.compositing.picking == id
        let chosen: [UUID] = if case .effect(let effect)? = graph.node(id)?.operation { effect.targets } else { [] }
        let all: [(id: UUID, name: String)] = isObjects
            ? scene.objectOrder.compactMap { scene.objects[$0] }.filter { $0.kind.meshData != nil && scene.belongsToSelectedScene($0.id) }.map { ($0.id.rawValue, $0.name) }
            : scene.materials.values.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }.map { ($0.id.rawValue, $0.name) }
        let names = chosen.map { id in all.first { $0.id == id }?.name ?? "Missing" }
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(setting.label)
                Spacer(minLength: 0)
                Button { editor.compositing.picking = isPicking ? nil : id } label: {
                    Label(isPicking ? "Done" : "Click in Picture", systemImage: "cursorarrow.click.2").font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(isPicking ? colors.onAccent : .primary.opacity(0.85))
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(isPicking ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.08)), in: Capsule()).contentShape(Capsule())
                }
                .buttonStyle(.plain).help("Then click \(isObjects ? "objects" : "materials") in the picture above").accessibilityIdentifier("macpoly.compositing.pick")
            }
            Menu {
                if all.isEmpty { Text(isObjects ? "No Objects" : "No Materials") }
                ForEach(all, id: \.id) { item in
                    Toggle(item.name, isOn: Binding(get: { chosen.contains(item.id) }, set: { _ in editor.compositing.edit { try $0.toggleTarget(item.id, on: id) } }))
                }
                // Something that was deleted can still be taken off the list.
                ForEach(chosen.filter { id in !all.contains { $0.id == id } }, id: \.self) { gone in
                    Button("Remove Missing Item", systemImage: "trash") { editor.compositing.edit { try $0.toggleTarget(gone, on: id) } }
                }
            } label: {
                Text(names.isEmpty ? "Choose \(setting.label)…" : names.formatted(.list(type: .and))).lineLimit(1).truncationMode(.tail)
            }
            .frame(maxWidth: .infinity).accessibilityLabel(setting.label).accessibilityIdentifier("macpoly.compositing.targets")
        }
        .font(.system(size: 11)).controlSize(.small)
    }
}
