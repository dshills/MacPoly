import AppKit
import PolyCore
import PolyStorage
import SwiftUI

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
    var source: NodeSocketID?
    /// Uses buttons, which the keyboard can reach, instead of dots that can be dragged.
    var isListed = false
    let actions: Actions

    struct Actions {
        var set: @MainActor (_ key: String, NodeValue, NodeEditPhase) -> Void
        var change: @MainActor (_ label: String, NodeEditPhase, (inout ShaderNode) -> Void) -> Void
        var press: @MainActor (NodeSocketID) -> Void
        var pull: @MainActor (NodeSocketID, DragGesture.Value, _ ended: Bool) -> Void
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
        .modifier(NodeCardFrame(size: layout.size, isChosen: isChosen, hasProblem: isInLoop))
        .overlay(alignment: .topLeading) { dots }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("\(node.name) node")
        .accessibilityIdentifier("macpoly.nodeEditor.node.\(node.kind.rawValue)")
    }

    private var header: some View {
        HStack(spacing: 7) {
            NodeBadge(symbol: node.kind.symbol, tint: tint)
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
        .gesture(DragGesture(minimumDistance: 2, coordinateSpace: .named(NodeBoardState.space))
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
        NodeSettingControl(setting: setting, value: node.value(of: setting), name: "macpoly.nodeEditor") { value, phase in actions.set(setting.key, value, phase) }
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

    private func dot(_ socket: ShaderNodeSocket, output: Bool, at point: CGPoint, linked: Bool) -> some View {
        NodeSocketButton(id: .init(node: node.id, socket: socket.name, output: output), color: socket.type.wire, card: node.name,
                         label: node.kind.settings.first { $0.socket == socket.name && !output }?.label ?? socket.label, carries: socket.type.plainName,
                         isLinked: linked, source: source, isListed: isListed,
                         identifier: "macpoly.nodeEditor.\(output ? "output" : "input").\(node.kind.rawValue).\(socket.name)", press: actions.press, pull: actions.pull)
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
