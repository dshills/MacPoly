#if DEBUG
import AppKit
import PolyCore
import PolyEvaluation
import SwiftUI

extension InterfacePicture {
    /// Enough nodes to show every kind of control: two patterns, a ramp with stops, curves, a blend and bumps.
    private static func richGraph() -> ShaderNodeGraph {
        func make(_ kind: ShaderNodeKind, _ x: Double, _ y: Double, _ values: [String: NodeValue] = [:]) -> ShaderNode {
            var node = kind.fresh(at: [x, y])
            node.parameters.merge(values) { $1 }
            return node
        }
        let mapping = make(.mapping, 0, 40, ["scale": .vec3([1, 2, 1])])
        let noise = make(.noiseTexture, 312, -120, ["scale": .float(6), "detail": .int(6), "distortion": .float(0.8)])
        let cells = make(.voronoiTexture, 312, 230, ["feature": .string("edge"), "scale": .float(9)])
        var ramp = make(.colorRamp, 624, -190)
        ramp.ramp = ShaderColorRamp(stops: [.init(0, [0.02, 0.05, 0.06, 1]), .init(0.42, [0.05, 0.22, 0.20, 1]), .init(0.6, [0.55, 0.30, 0.09, 1]), .init(1, [0.85, 0.72, 0.45, 1])])
        let range = make(.mapRange, 624, 110, ["fromMax": .float(0.2)])
        let mix = make(.mixColor, 936, -160, ["mode": .string("multiply"), "colorB": .color([0.2, 0.16, 0.12, 1])])
        let bump = make(.bump, 936, 160, ["strength": .float(0.7)])
        let surface = make(.principledOutput, 1248, -80, ["roughness": .float(0.38)])
        func link(_ a: ShaderNode, _ output: String, _ b: ShaderNode, _ input: String) -> NodeLink {
            NodeLink(fromNodeID: a.id, fromSocket: output, toNodeID: b.id, toSocket: input)
        }
        return ShaderNodeGraph(name: "Weathered Copper", nodes: [mapping, noise, cells, ramp, range, mix, bump, surface], links: [
            link(mapping, "Vector", noise, "Vector"), link(mapping, "Vector", cells, "Vector"), link(noise, "Fac", ramp, "Fac"),
            link(cells, "Distance", range, "Value"), link(ramp, "Color", mix, "ColorA"), link(range, "Value", mix, "Fac"),
            link(range, "Value", bump, "Height"), link(mix, "Color", surface, "BaseColor"), link(bump, "Normal", surface, "Normal"),
            link(noise, "Fac", surface, "Roughness")
        ], maps: ShaderNodeMaps(resolution: 512))
    }

    /// A ball with a material of its own.
    private static func ball(_ state: DocumentEditorState) -> MaterialID {
        let old = state.snapshot.objectOrder.filter { state.snapshot.objects[$0]?.kind.meshData != nil }
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), material = MaterialResource(name: "Copper")
        let object = SceneObject(name: "Ball", collectionID: state.snapshot.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        _ = state.commit(.batch(commands: [.deleteObjects(objectIDs: old, keepChildren: false), .createMaterial(material: material),
                                           .addObject(object: object, mesh: mesh), .selectObjects(ids: [object.id])], label: "Set Up Picture"))
        state.frameVisibleScene()
        state.shadingMode = .materialPreview
        return material.id
    }

    private static func editor(_ name: String, light: Bool, size: NSSize = NSSize(width: 1728, height: 1080), stage: WorkspaceKind? = nil,
                               _ prepare: @escaping @MainActor (DocumentEditorState, MaterialID) async throws -> Void) -> InterfacePicture {
        InterfacePicture("matnodes-\(name)" + (light ? "-light" : ""), size: size, appearance: light ? .light : .dark, settle: 1500, stage: stage) { controller in
            let state = controller.macPolyDocument.editorState, id = ball(state)
            try await prepare(state, id)
            await state.materialNodes.settled()
            InterfaceSnapshots.isReady = ready(state, id, starters: name == "empty" ? 12 : 0)
        }
    }

    /// Card pictures of a graph and the first ready materials have been drawn.
    private static func ready(_ state: DocumentEditorState, _ id: MaterialID?, starters: Int) -> @MainActor () -> Bool {
        { [weak state] in
            let hasCards = id.flatMap { id in state?.materialNodes.graph(for: id).map { _ in state?.materialNodes.pictures[id] != nil } } ?? true
            return (hasCards || starters > 0) && MaterialNodeStarter.allCases.prefix(starters).allSatisfy { StudioThumbnails.shared.picture("nodes.\($0.rawValue)") != nil }
        }
    }

    /// One view in a window of its own. A real popover needs a visible anchor, which nothing off screen has.
    private static func alone(_ name: String, _ size: NSSize, light: Bool, starters: Int = 0,
                              _ view: @escaping @MainActor (DocumentEditorState, MaterialID) async -> AnyView) -> InterfacePicture {
        InterfacePicture("matnodes-\(name)" + (light ? "-light" : ""), size: NSSize(width: max(1024, size.width + 60), height: max(760, size.height + 40)),
                         appearance: light ? .light : .dark, settle: 1500) { controller in
            let state = controller.macPolyDocument.editorState, id = ball(state)
            let content = await view(state, id), palette = state.preferences.appearance.palette(scheme: light ? .light : .dark)
            let host = NSHostingController(rootView: content.frame(width: size.width, height: size.height, alignment: .top)
                .background(palette.sidebar).environment(\.studioColors, palette).tint(palette.accent))
            let window = NSWindow(contentViewController: host)
            window.styleMask = [.borderless]
            window.appearance = NSAppearance(named: light ? .aqua : .darkAqua)
            window.setFrame(NSRect(origin: NSPoint(x: InterfaceSnapshots.origin.x + 30, y: InterfaceSnapshots.origin.y + 20), size: size), display: true)
            window.isReleasedWhenClosed = false
            window.orderFront(nil)
            InterfaceSnapshots.cutout = NSRect(origin: NSPoint(x: 30, y: 20), size: size)
            InterfaceSnapshots.isReady = ready(state, id, starters: starters)
        }
    }

    /// Every kind of node as a card, to look at the controls closely.
    private static func cards(_ state: DocumentEditorState, _ id: MaterialID, _ kinds: [ShaderNodeKind], columns: Int) async -> AnyView {
        var nodes: [ShaderNode] = [], heights = Array(repeating: 24.0, count: columns)
        for kind in kinds {
            var node = kind.fresh()
            if kind == .colorCurves { node.curves[.combined] = [[0, 0.04], [0.3, 0.2], [0.7, 0.86], [1, 1]]; node.curves[.red] = [[0, 0.1], [1, 0.9]] }
            if kind == .colorRamp { node.ramp = ShaderColorRamp(stops: [.init(0.08, [0.6, 0.02, 0.05, 1]), .init(0.5, [0.9, 0.5, 0.05, 0.4]), .init(0.92, [0.02, 0.1, 0.5, 1])]) }
            let column = heights.indices.min { heights[$0] < heights[$1] } ?? 0
            node.canvasPosition = [24 + Double(column) * 268, heights[column]]
            heights[column] += Double(MaterialNodeLayout(node, linked: [], picture: true).size.height) + 22
            nodes.append(node)
        }
        state.activeNodeShaderMaterialID = id
        state.materialNodes.apply(ShaderNodeGraph(name: "Cards", nodes: nodes, maps: ShaderNodeMaps(resolution: 256)), to: id)
        await state.materialNodes.settled()
        state.nodeEditorMode = .shader
        return AnyView(NodeGraphEditorView(editorState: state))
    }

    static let materialNodeKeys = InterfacePicture("matnodes-keys", settle: 200) { controller in
        try await MaterialNodeKeyCheck.run(controller, ball(controller.macPolyDocument.editorState))
    }

    static let materialNodes: [InterfacePicture] = [false, true].flatMap { light -> [InterfacePicture] in
        [
            editor("rich", light: light) { state, id in
                state.materialNodes.apply(richGraph(), to: id)
                state.openNodeEditor(mode: .shader, materialID: id)
            },
            editor("empty", light: light) { state, id in state.openNodeEditor(mode: .shader, materialID: id) },
            alone("editor", NSSize(width: 1660, height: 860), light: light) { state, id in
                state.materialNodes.apply(richGraph(), to: id)
                await state.materialNodes.settled()
                state.activeNodeShaderMaterialID = id
                state.nodeEditorMode = .shader
                return AnyView(NodeGraphEditorView(editorState: state))
            },
            alone("cards", NSSize(width: 1160, height: 1000), light: light) { state, id in
                await cards(state, id, [.colorRamp, .colorCurves, .imageTexture, .mapping, .brickTexture, .math, .texCoord, .principledOutput], columns: 4)
            },
            alone("list", NSSize(width: 1100, height: 700), light: light) { state, id in
                state.materialNodes.apply(richGraph(), to: id)
                await state.materialNodes.settled()
                state.activeNodeShaderMaterialID = id
                state.nodeEditorMode = .shader
                return AnyView(MaterialNodeEditor(editor: state, isList: true))
            },
            alone("menu", NSSize(width: 340, height: 460), light: light) { _, _ in AnyView(MaterialNodeMenu { _ in }) },
            alone("ready", NSSize(width: 500, height: 420), light: light, starters: 12) { _, _ in AnyView(MaterialStarterMenu { _ in }) },
            alone("start", NSSize(width: 1100, height: 340), light: light, starters: 12) { state, id in
                AnyView(MaterialNodesEmptyState(material: state.snapshot.materials[id], choose: { _ in }, begin: {}))
            },
            alone("notices", NSSize(width: 420, height: 420), light: light) { state, id in
                AnyView(VStack(spacing: 14) { MaterialNodeNotices.samples(state, id) }.padding(16))
            },
            InterfacePicture("matnodes-panel" + (light ? "-light" : ""), appearance: light ? .light : .dark, settle: 2500, stage: .uvMaterials) { controller in
                let state = controller.macPolyDocument.editorState, id = ball(state), defaults = UserPreferences.shared.defaults
                for closed in ["Color and Finish", "Ready-Made Looks"] { defaults.set(false, forKey: "macpoly.section.open.\(closed)") }
                defaults.set(true, forKey: "macpoly.section.open.Material Nodes")
                state.materialNodes.apply(richGraph(), to: id)
                await state.materialNodes.settled()
                state.shadingMode = .materialPreview
                InterfaceSnapshots.isReady = ready(state, nil, starters: 6)
            }
        ]
    }
}

private extension MaterialNodeNotices {
    /// The messages that are hard to reach on purpose.
    @ViewBuilder static func samples(_ state: DocumentEditorState, _ id: MaterialID) -> some View {
        let sample = MaterialNodeNotices(editor: state, id: id)
        sample.unwrapOffer("‘Ball’ has no UV map in which every face has its own place.")
        sample.failure("Choose an image size of 256, 512, 1024, 2048 or 4096.")
        sample.outOfDate
    }
}
#endif
