import PolyCore
import PolyEvaluation
import SwiftUI

/// Every node by purpose, with a search over names and descriptions.
struct MaterialNodeMenu: View {
    /// A wire that waits for its other end needs a node with a socket on that side.
    var accepts: (ShaderNodeKind) -> Bool = { _ in true }
    let add: (ShaderNodeKind) -> Void
    @State private var search = ""
    /// The row the arrow keys are on. Without one, Return takes the best match.
    @State private var picked: ShaderNodeKind?
    @FocusState private var searching: Bool

    nonisolated static func matches(_ text: String, _ accepts: (ShaderNodeKind) -> Bool = { _ in true }) -> [(category: ShaderNodeCategory, kinds: [ShaderNodeKind])] {
        let words = text.lowercased().split(separator: " ")
        func leads(_ kind: ShaderNodeKind) -> Bool { !words.isEmpty && kind.title.lowercased().hasPrefix(words[0]) }
        return ShaderNodeCategory.allCases.compactMap { category in
            let kinds = ShaderNodeKind.allCases.filter { kind in
                guard kind.category == category, accepts(kind) else { return false }
                let whole = "\(kind.title) \(kind.summary) \(category.rawValue)".lowercased()
                return words.allSatisfy { whole.contains($0) }
            }
            return kinds.isEmpty ? nil : (category, kinds.filter(leads) + kinds.filter { !leads($0) })
        }
    }

    private var kinds: [ShaderNodeKind] { Self.matches(search, accepts).flatMap(\.kinds) }
    /// Keys ask for the row when they are pressed. The text field keeps its first onSubmit, so a row worked out
    /// in body would stay the one from before the arrow keys.
    private var current: ShaderNodeKind? {
        let kinds = kinds
        return picked.flatMap { kinds.contains($0) ? $0 : nil } ?? kinds.best(for: search)
    }

    var body: some View {
        let groups = Self.matches(search, accepts), current = current
        VStack(alignment: .leading, spacing: 8) {
            StudioSearchField(prompt: "Find a node", text: $search)
                .focused($searching)
                .onKeyPress(keys: [.upArrow, .downArrow]) { press in
                    picked = kinds.step(from: self.current, by: press.key == .upArrow ? -1 : 1)
                    return .handled
                }
                .onChange(of: search) { picked = nil }
                .onSubmit { if let row = self.current { add(row) } }
                .accessibilityIdentifier("macpoly.nodeEditor.shaderNodeSearch")
            ScrollViewReader { reader in ScrollView {
                LazyVStack(alignment: .leading, spacing: 2) {
                    ForEach(groups, id: \.category) { group in
                        StudioCaption(group.category.rawValue).padding(.top, 8).padding(.leading, 8).accessibilityAddTraits(.isHeader)
                        ForEach(group.kinds, id: \.self) { kind in MaterialNodeMenuRow(kind: kind, isPicked: kind == current) { add(kind) }.id(kind) }
                    }
                    if groups.isEmpty { StudioHint("No node matches “\(search)”.").padding(8) }
                }
            }
            .onChange(of: current) { _, row in if let row { reader.scrollTo(row) } }
            }
        }
        .padding(12).frame(width: 340, height: 460)
        .onAppear { searching = true }
    }
}

private struct MaterialNodeMenuRow: View {
    let kind: ShaderNodeKind
    let isPicked: Bool
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 9) {
                Image(systemName: kind.symbol).font(.system(size: 12, weight: .semibold)).foregroundStyle(.white)
                    .frame(width: 24, height: 24).background(kind.category.tint.gradient, in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 1) {
                    Text(kind.title).font(.system(size: 12.5, weight: .medium))
                    Text(kind.summary).font(.system(size: 11)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                .multilineTextAlignment(.leading)
            }
            .padding(.horizontal, 8).padding(.vertical, 5).frame(maxWidth: .infinity, alignment: .leading)
            .background(isPicked ? colors.accent.opacity(0.28) : Color.primary.opacity(hovering ? 0.08 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).onHover { hovering = $0 }
        .accessibilityLabel(kind.title).accessibilityHint(kind.summary).accessibilityAddTraits(isPicked ? .isSelected : [])
        .accessibilityIdentifier("macpoly.nodeEditor.addShader.\(kind.rawValue)")
    }
}

/// Finished materials made of nodes. Each picture is the material itself on a ball.
struct MaterialStarterGrid: View {
    var minimum: CGFloat = 92
    /// Set where the rows should come out even.
    var columns: Int?
    var height: CGFloat = 76
    let choose: (MaterialNodeStarter) -> Void

    var body: some View {
        LazyVGrid(columns: columns.map { Array(repeating: GridItem(.flexible(), spacing: 10), count: $0) }
            ?? [GridItem(.adaptive(minimum: minimum), spacing: 10)], spacing: 12) {
            ForEach(MaterialNodeStarter.allCases) { starter in
                StudioTile(title: starter.title, key: "nodes.\(starter.rawValue)", symbol: "circle.hexagongrid", height: height, help: starter.summary) {
                    .ball { try Self.scene(starter) }
                } action: { choose(starter) }
                .accessibilityHint(starter.summary)
                .accessibilityIdentifier("macpoly.nodeEditor.ready.\(starter.rawValue)")
            }
        }
    }

    nonisolated static func scene(_ starter: MaterialNodeStarter) throws -> DocumentSnapshot {
        var scene = DocumentSnapshot.makeEmpty(name: "Picture")
        let mesh = MeshHandle.uvSphere(radius: 1, segments: 64, rings: 32), material = MaterialResource(name: starter.title)
        let ball = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[material.id] = material
        scene.objects[ball.id] = ball
        scene.objectOrder = [ball.id]
        scene.collections[scene.rootCollectionID]?.objectIDs = [ball.id]
        var graph = starter.graph()
        // On the shape of the ball, so no seam of its UV map shows.
        graph.maps = ShaderNodeMaps(resolution: 512, surface: .init(objectID: ball.id))
        let made = try MaterialNodeBaker.bake(graph, for: material.id, in: scene, unwrap: true)
        return try DocumentReducer.apply(command: made.command(), to: scene, selection: SelectionState()).get().snapshot
    }
}

struct MaterialStarterMenu: View {
    let choose: (MaterialNodeStarter) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Ready Materials").font(.system(size: 14, weight: .semibold)).accessibilityAddTraits(.isHeader)
                StudioHint("Each one is made of nodes that you can change. It takes the place of the present nodes. Undo brings them back.")
            }
            ScrollView { MaterialStarterGrid(choose: choose).padding(.bottom, 4) }
        }
        .padding(14).frame(width: 500, height: 420)
    }
}

/// What the canvas shows before a material has nodes.
struct MaterialNodesEmptyState: View {
    let material: MaterialResource?
    let choose: (MaterialNodeStarter) -> Void
    let begin: () -> Void

    /// As many as fit, in even rows.
    static func columns(in width: CGFloat) -> Int {
        [12, 6, 4, 3, 2].first { CGFloat($0) * 108 - 10 <= min(1330, width - 40) } ?? 1
    }

    /// Tiles shrink until all of them fit in a low drawer. Below a readable size the rest scrolls.
    static func tileHeight(in room: CGSize) -> CGFloat {
        let rows = ceil(CGFloat(MaterialNodeStarter.allCases.count) / CGFloat(columns(in: room.width)))
        return min(96, max(46, (room.height - 98 - (rows - 1) * 12) / rows - 22))
    }

    var body: some View {
        GeometryReader { room in
            content(Self.columns(in: room.size.width), Self.tileHeight(in: room.size))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.nodeEditor.shaderEmpty")
    }

    private func content(_ columns: Int, _ height: CGFloat) -> some View {
        ScrollView {
            VStack(spacing: 16) {
                HStack(spacing: 16) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(material.map { "Build ‘\($0.name)’ from Nodes" } ?? "Build a Material from Nodes").font(.system(size: 17, weight: .semibold))
                        Text("Pick a material to start with and change anything you like, or begin with a blank surface.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer(minLength: 0)
                    // Beside the title, because the drawer is often too low to show anything under the pictures.
                    Button("Start with a Blank Surface", systemImage: "plus", action: begin)
                        .controlSize(.large)
                        .help("Adds the Surface node with the present color and finish of the material")
                        .accessibilityIdentifier("macpoly.nodeEditor.startBlank")
                }
                MaterialStarterGrid(columns: columns, height: height, choose: choose)
            }
            .frame(maxWidth: 1330)
            .padding(20).frame(maxWidth: .infinity)
        }
        .scrollIndicatorsFlash(onAppear: true)
    }
}
