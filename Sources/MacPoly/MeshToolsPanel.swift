import PolyCore
import PolyGeometry
import SwiftUI
import simd

/// One tool of the More panel. The picture is made by running the tool on a small shape.
struct MeshToolItem: Identifiable {
    enum Action {
        case tool(MeshTool)
        /// Tools that act at once, with a function that makes their picture.
        case instant(MeshToolSketch, @MainActor (DocumentEditorState) -> Void)
    }

    let id: String
    let title: String
    let help: String
    let action: Action

    static func tool(_ tool: MeshTool, _ title: String? = nil) -> MeshToolItem {
        MeshToolItem(id: tool.rawValue, title: title ?? tool.title, help: tool.summary + " " + tool.prompt, action: .tool(tool))
    }

    static func instant(_ id: String, _ title: String, _ help: String, _ sketch: @autoclosure () throws -> MeshToolSketch,
                        _ run: @escaping @MainActor (DocumentEditorState) -> Void) -> MeshToolItem {
        MeshToolItem(id: id, title: title, help: help, action: .instant((try? sketch()) ?? MeshToolSketch(), run))
    }

    var sketch: MeshToolSketch {
        switch action {
        case .tool(let tool): return (try? .of(tool)) ?? MeshToolSketch()
        case .instant(let sketch, _): return sketch
        }
    }
}

/// Tools in the order of what they do to the shape, the most useful first.
@MainActor
enum MeshToolGroups {
    struct Group: Identifiable {
        let id: String
        let items: [MeshToolItem]
    }

    static let all: [Group] = [
        Group(id: "Pull and Thicken", items: [
            .tool(.pushPull), .tool(.solidifyFaces, "Solidify"), .tool(.wireframeFaces, "Wireframe"), .tool(.shear),
            .instant("inflate", "Inflate", "Swell the selection outward.", try .ball { try $0.shrinkFatten(vertexIDs: $1, distance: 0.18).get() }) { $0.shrinkFattenSelectedVertices(distance: 0.08) },
            .instant("deflate", "Deflate", "Draw the selection inward.", try .ball { try $0.shrinkFatten(vertexIDs: $1, distance: -0.25).get() }) { $0.shrinkFattenSelectedVertices(distance: -0.08) },
            .instant("spike", "Spike", "Raise a point in the middle of each selected face.", try .cube { try $0.pokeFaces(faceIDs: [MeshToolSketch.top(of: $0)], offset: 0.6).get() }) { $0.pokeSelectedFaces(offset: 0.25) },
            .instant("spin", "Spin", "Turn the selected faces all the way around Y.", try .spin()) { $0.spinSelectedFaces(axis: .y, angleDegrees: 360, steps: 8) }
        ]),
        Group(id: "Round", items: [
            .tool(.bevelVertices, "Bevel Points"),
            .instant("smooth", "Smooth", "Even out bumps in the selection.", try .cube(cuts: 2) { try $0.smoothVertices(vertexIDs: nil, factor: 0.5, iterations: 4).get() }) { $0.smoothSelectedVertices(factor: 0.5, iterations: 4) },
            .instant("round", "Make Round", "Move the selected points onto a ball.", try .cube(cuts: 3) { try $0.toSphere(vertexIDs: nil).get() }) { $0.toSphereSelectedVertices(factor: 1) }
        ]),
        Group(id: "Cut and Open", items: [
            .instant("knife", "Knife", "Click a line across the surface to cut it.", try .knife()) { $0.executeCommand(id: "model.knifePath") },
            .tool(.rip), .tool(.offsetEdgeLoops, "Offset Loops"), .tool(.intersect, "Intersect"),
            .instant("divide2", "Divide in 2", "Split each selected face into 2 by 2.", try .cube { try $0.subdivideFaces(faceIDs: nil, cuts: 1).get() }) { $0.subdivideSelectedFaces(cuts: 1) },
            .instant("divide3", "Divide in 3", "Split each selected face into 3 by 3.", try .cube { try $0.subdivideFaces(faceIDs: nil, cuts: 2).get() }) { $0.subdivideSelectedFaces(cuts: 2) },
            .instant("poke", "Poke", "Join the middle of each selected face to its corners.", try .cube { try $0.pokeFaces(faceIDs: nil, offset: 0).get() }) { $0.pokeSelectedFaces(offset: 0) }
        ]),
        Group(id: "Simplify", items: [
            .tool(.collapse), .tool(.deleteLoop), .tool(.dissolveFlat, "Flat Areas"), .tool(.trianglesToQuads, "Tris to Quads"), .tool(.reduceSubdivision, "Coarser")
        ]),
        Group(id: "Mirror the Whole Object", items: [
            .instant("mirrorRight", "+X to −X", "Replace the left half with a mirror image of the right half.", try .mirror(true)) { $0.symmetrizeActiveMesh(axis: .x, positiveToNegative: true) },
            .instant("mirrorLeft", "−X to +X", "Replace the right half with a mirror image of the left half.", try .mirror(false)) { $0.symmetrizeActiveMesh(axis: .x, positiveToNegative: false) }
        ])
    ]
}

struct MeshToolsPanel: View {
    let editor: DocumentEditorState
    let close: () -> Void
    private let columns = Array(repeating: GridItem(.fixed(86), spacing: 6), count: 4)

    var body: some View {
        StudioPanelFrame("More Tools", subtitle: hint, width: 394) {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(MeshToolGroups.all) { group in
                        VStack(alignment: .leading, spacing: 6) {
                            StudioCaption(group.id)
                            LazyVGrid(columns: columns, alignment: .leading, spacing: 6) {
                                ForEach(group.items) { MeshToolTile(item: $0, run: run) }
                            }
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .frame(height: 500)
        }
    }

    private var hint: String {
        editor.selection.totalComponentCount > 0
            ? "Each one works on what is selected. Point at a tool to see what it does."
            : "Nothing is selected yet. Choose a tool and MacPoly says what to click first."
    }

    private func run(_ item: MeshToolItem) {
        close()
        // Typed values and Return belong to the tool from the start.
        editor.workspaceSplit.focusViewport()
        switch item.action {
        case .instant(_, let run): run(editor)
        case .tool(let tool): editor.startMeshTool(tool)
        }
    }
}

private struct MeshToolTile: View {
    let item: MeshToolItem
    let run: (MeshToolItem) -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button { run(item) } label: {
            VStack(spacing: 2) {
                MeshToolPicture(sketch: item.sketch).frame(width: 78, height: 52)
                Text(item.title).font(.system(size: 11, weight: .medium)).lineLimit(1).minimumScaleFactor(0.85)
            }
            .frame(width: 86, height: 78)
            .background(Color.primary.opacity(hovering ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            .overlay { if hovering { RoundedRectangle(cornerRadius: 9, style: .continuous).strokeBorder(colors.accent, lineWidth: 1) } }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(item.help)
        .accessibilityLabel(item.title)
        .accessibilityHint(item.help)
        .accessibilityIdentifier("macpoly.meshTools.\(item.id)")
    }
}

extension DocumentEditorState {
    /// Starts a tool, or gets the artist ready for it: the right kind of part to click, and what to click.
    func startMeshTool(_ tool: MeshTool) {
        if selection.mode == .edit, !hasActivePreview, tool.refusal(selection) != nil {
            if !tool.domains.contains(selection.domain), let domain = tool.domains.last { setComponentDomain(domain) }
            statusBannerMessage = "\(tool.prompt) Then choose \(tool.title) again."
            return
        }
        beginMeshTool(tool)
    }
}

// MARK: - Pictures

/// A mesh seen from above one corner, with the part that the tool made in the accent color.
struct MeshToolSketch: Sendable {
    struct Shape: Sendable {
        let points: [CGPoint]
        let light: Double
        let isNew: Bool
    }

    private(set) var faces: [Shape] = []
    private(set) var lines: [(CGPoint, CGPoint)] = []

    init() {}

    init(_ mesh: MeshHandle, newFaces: Set<UInt64> = [], newEdges: Set<UInt64> = []) {
        let across = simd_normalize(SIMD3(1, 0, -0.75)), eye = simd_normalize(SIMD3(0.55, 0.62, 0.74)), up = simd_normalize(simd_cross(eye, across))
        var place: [UInt64: SIMD3<Double>] = [:]
        for v in mesh.vertices {
            let p = SIMD3(v.position.x, v.position.y, v.position.z)
            place[v.id] = [simd_dot(p, across), -simd_dot(p, up), simd_dot(p, eye)]
        }
        guard let first = place.values.first else { return }
        let low = place.values.reduce(first, simd_min), high = place.values.reduce(first, simd_max)
        let size = max((high.x - low.x) / 1.5, high.y - low.y, 1e-9), middle = (low + high) / 2
        func point(_ p: SIMD3<Double>) -> CGPoint { CGPoint(x: (p.x - middle.x) / size, y: (p.y - middle.y) / size) }
        let corners = mesh.corners
        var drawn: [(Double, Shape)] = [], visible: Set<UInt64> = []
        for face in mesh.faces {
            let loop = corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)]
            let spots = loop.compactMap { place[$0.vertexID] }, normal = mesh.faceNormal(faceID: face.id)
            let facing = simd_dot(normal, eye)
            if facing > 0 { visible.formUnion(loop.map(\.edgeID)) }
            let light = 0.35 + 0.65 * abs(simd_dot(normal, simd_normalize(SIMD3(0.2, 0.9, 0.45)))) - (facing < 0 ? 0.25 : 0)
            drawn.append((spots.reduce(0) { $0 + $1.z } / Double(spots.count), Shape(points: spots.map(point), light: light, isNew: newFaces.contains(face.id))))
        }
        faces = drawn.sorted { $0.0 < $1.0 }.map(\.1)
        lines = mesh.edges.filter { newEdges.contains($0.id) && visible.contains($0.id) }.compactMap { edge in
            guard let a = place[edge.v0], let b = place[edge.v1] else { return nil }
            return (point(a), point(b))
        }
    }

    static func top(of mesh: MeshHandle) -> UInt64 { mesh.faces.max { mesh.faceNormal(faceID: $0.id).y < mesh.faceNormal(faceID: $1.id).y }?.id ?? 0 }

    /// Highlights every face that was not there before.
    static func change(_ before: MeshHandle, _ edit: (MeshHandle) throws -> MeshHandle) throws -> MeshToolSketch {
        let after = try edit(before), old = Set(before.faces.map(\.id)), fresh = Set(after.faces.map(\.id)).subtracting(old)
        return MeshToolSketch(after, newFaces: fresh.isEmpty || fresh.count == after.faceCount ? Set(after.faces.map(\.id)) : fresh)
    }

    static func cube(cuts: Int = 0, _ edit: (MeshHandle) throws -> MeshHandle) throws -> MeshToolSketch {
        try change(cuts == 0 ? .cube() : MeshHandle.cube().subdivideFaces(faceIDs: nil, cuts: cuts).get(), edit)
    }

    /// Edits the upper part of a ball.
    static func ball(_ edit: (MeshHandle, [UInt64]) throws -> MeshHandle) throws -> MeshToolSketch {
        let ball = try MeshHandle.cube(size: [1.4, 1.4, 1.4]).subdivideFaces(faceIDs: nil, cuts: 3).get().toSphere(vertexIDs: nil).get()
        let upper = Set(ball.vertices.filter { $0.position.y > 0.3 }.map(\.id))
        let fresh = ball.faces.filter { face in
            ball.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].allSatisfy { upper.contains($0.vertexID) }
        }
        return MeshToolSketch(try edit(ball, Array(upper)), newFaces: Set(fresh.map(\.id)))
    }

    static func spin() throws -> MeshToolSketch {
        let strip = try MeshHandle.buildFromRaw(positions: [[0.7, -0.35, 0], [1.2, -0.35, 0], [1.2, 0.35, 0], [0.7, 0.35, 0]],
                                                faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3]).get().mesh
        return try change(strip) { try $0.spinFaces(faceIDs: nil, axis: .y, angleDegrees: 300, steps: 12).get() }
    }

    static func knife() throws -> MeshToolSketch {
        let after = try MeshHandle.cube().bisect(planeOrigin: [0.1, 0, 0.1], planeNormal: simd_normalize([1, 0.35, -0.5]), clearInner: false, clearOuter: false, fillCap: false).get()
        let cube = MeshHandle.cube(), old = withExtendedLifetime(cube) { Set(cube.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) }) }
        let fresh = Set(after.vertices.filter { !old.contains(SIMD3($0.position.x, $0.position.y, $0.position.z)) }.map(\.id))
        return MeshToolSketch(after, newEdges: Set(after.edges.filter { fresh.contains($0.v0) && fresh.contains($0.v1) }.map(\.id)))
    }

    static func mirror(_ right: Bool) throws -> MeshToolSketch {
        let wedge = try MeshHandle.buildFromRaw(
            positions: [[0, -0.5, -0.5], [1.2, -0.5, -0.5], [1.2, -0.5, 0.5], [0, -0.5, 0.5], [0, 0.7, -0.5], [1.2, 0, -0.5], [1.2, 0, 0.5], [0, 0.7, 0.5]],
            faceCornerCounts: [4, 4, 4, 4, 4], faceVertexIndices: [0, 1, 2, 3, 4, 7, 6, 5, 0, 4, 5, 1, 3, 2, 6, 7, 1, 5, 6, 2]).get().mesh
        let half = right ? wedge : try wedge.symmetrize(axis: .x, positiveToNegative: true).get().bisect(planeOrigin: .zero, planeNormal: [1, 0, 0], clearInner: false, clearOuter: true, fillCap: false).get()
        let whole = try half.symmetrize(axis: .x, positiveToNegative: right).get()
        let fresh = whole.faces.filter { face in
            let x = whole.corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].compactMap { whole.findVertex(id: $0.vertexID)?.position.x }.reduce(0, +)
            return right ? x < 0 : x > 0
        }
        return MeshToolSketch(whole, newFaces: Set(fresh.map(\.id)))
    }

    /// The real tool on a shape that shows what it does.
    static func of(_ tool: MeshTool) throws -> MeshToolSketch {
        let sheet = MeshHandle.plane(segX: 4, segZ: 4)
        func edges(_ mesh: MeshHandle, _ keep: (SIMD3<Double>, SIMD3<Double>) -> Bool) -> [UInt64] {
            mesh.edges.filter { edge in
                guard let a = mesh.findVertex(id: edge.v0)?.position, let b = mesh.findVertex(id: edge.v1)?.position else { return false }
                return keep([a.x, a.y, a.z], [b.x, b.y, b.z])
            }.map(\.id)
        }
        func made(_ mesh: MeshHandle, _ domain: ComponentDomain, _ ids: [UInt64], _ values: [String: Double] = [:]) throws -> MeshToolSketch {
            let (result, shown) = try tool.run(on: mesh, domain: domain, ids: ids, values: MeshToolValues(values))
            let selected = Set(result.remap.selectedResult)
            return MeshToolSketch(result.mesh, newFaces: shown == .face ? selected : [], newEdges: shown == .edge ? selected : [])
        }
        let cube = MeshHandle.cube()
        switch tool {
        case .bevelVertices: return try made(cube, .vertex, cube.vertices.map(\.id), ["width": 0.55, "segments": 4])
        case .pushPull, .shear:
            let tall = try MeshHandle.cube(size: [1.4, 1.4, 1.4]).subdivideFaces(faceIDs: nil, cuts: 1).get()
            let cap = tall.faces.filter { tall.faceNormal(faceID: $0.id).y > 0.9 }.map(\.id)
            let (result, _) = try tool.run(on: tall, domain: .face, ids: tool == .pushPull ? cap : tall.faces.map(\.id),
                                           values: MeshToolValues(tool == .pushPull ? ["distance": 0.5] : ["angle": 32]))
            return MeshToolSketch(result.mesh, newFaces: Set(cap))
        case .solidifyFaces:
            let panel = MeshHandle.plane(segX: 2, segZ: 2)
            return try made(panel, .face, panel.faces.map(\.id), ["thickness": 0.35])
        case .wireframeFaces:
            return try made(cube, .face, cube.faces.map(\.id), ["width": 0.16, "thickness": 0.16])
        case .deleteLoop:
            let line = edges(sheet) { abs($0.z) < 1e-9 && abs($1.z) < 1e-9 }
            return try made(sheet, .edge, [line[0]])
        case .rip:
            let line = edges(sheet) { abs($0.z) < 1e-9 && abs($1.z) < 1e-9 }
            let (result, _) = try tool.run(on: sheet, domain: .edge, ids: line, values: MeshToolValues(["distance": 0.3]))
            let old = Set(sheet.edges.map(\.id))
            return MeshToolSketch(result.mesh, newEdges: Set(result.mesh.edges.map(\.id)).subtracting(old).union(line))
        case .offsetEdgeLoops: return try made(sheet, .edge, edges(sheet) { abs($0.z) < 1e-9 && abs($1.z) < 1e-9 }, ["width": 0.2])
        case .intersect:
            let floor = MeshHandle.plane(width: 2.4, depth: 2.4), known = Set(floor.faces.map(\.id))
            let joined = try floor.join(secondary: .cube(size: [1.1, 1.1, 1.1]), secondaryToPrimary: Transform(translation: [0, 0.25, 0]).matrix, materialSlotOffset: 0).get().mesh
            return try made(joined, .face, joined.faces.map(\.id).filter { !known.contains($0) })
        case .collapse:
            let middle = edges(sheet) { simd_length($0) < 0.6 && simd_length($1) < 0.6 }
            let (result, _) = try tool.run(on: sheet, domain: .edge, ids: middle, values: .init())
            let hub = Set(result.remap.selectedResult)
            return MeshToolSketch(result.mesh, newEdges: Set(result.mesh.edges.filter { hub.contains($0.v0) || hub.contains($0.v1) }.map(\.id)))
        case .dissolveFlat:
            let fine = try cube.subdivideFaces(faceIDs: nil, cuts: 2).get()
            return try made(fine, .face, fine.faces.filter { fine.faceNormal(faceID: $0.id).y > 0.9 }.map(\.id))
        case .trianglesToQuads:
            let split = try MeshHandle.plane(segX: 3, segZ: 3).commitTriangulate().get().mesh
            return try made(split, .face, split.faces.map(\.id).filter { ($0 * 7) % 5 != 0 })
        case .reduceSubdivision:
            let fine = try cube.subdivideFaces(faceIDs: nil, cuts: 3).get()
            return try made(fine, .face, fine.faces.map(\.id), ["levels": 1])
        }
    }
}

struct MeshToolPicture: View {
    let sketch: MeshToolSketch
    @Environment(\.studioColors) private var colors
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Canvas { context, size in
            let scale = min(size.width / 1.5, size.height) * 0.88
            func place(_ p: CGPoint) -> CGPoint { CGPoint(x: size.width / 2 + p.x * scale, y: size.height / 2 + p.y * scale) }
            let line = Color.primary.opacity(0.55)
            for face in sketch.faces {
                var path = Path()
                path.addLines(face.points.map(place))
                path.closeSubpath()
                let grey = scheme == .dark ? 0.22 + 0.5 * face.light : 0.45 + 0.5 * face.light
                context.fill(path, with: .color(Color(white: grey)))
                if face.isNew { context.fill(path, with: .color(colors.accent.opacity(0.35 + 0.5 * face.light))) }
                context.stroke(path, with: .color(line), style: StrokeStyle(lineWidth: 0.6, lineJoin: .round))
            }
            var marks = Path()
            for (a, b) in sketch.lines { marks.move(to: place(a)); marks.addLine(to: place(b)) }
            context.stroke(marks, with: .color(colors.accent), style: StrokeStyle(lineWidth: 2.2, lineCap: .round))
        }
        .accessibilityHidden(true)
    }
}
