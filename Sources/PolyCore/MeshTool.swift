import Foundation
import PolyGeometry
import simd

/// One value of a mesh tool. The live preview, the inspector, typed input,
/// automation and the MCP tools all read this description.
public struct MeshToolParameter: Sendable, Identifiable, Equatable {
    public enum Kind: Sendable, Equatable {
        case length(ClosedRange<Double>)
        case degrees(ClosedRange<Double>)
        case fraction
        case count(ClosedRange<Int>)
        case flag
        case choice([String])
    }

    public let id: String
    public let title: String
    public let kind: Kind
    public let initial: Double
    public let help: String

    init(_ id: String, _ title: String, _ kind: Kind, _ initial: Double, _ help: String) {
        self.id = id
        self.title = title
        self.kind = kind
        self.initial = initial
        self.help = help
    }

    /// Typed and dragged values. Flags and choices are switched instead.
    public var isContinuous: Bool {
        switch kind {
        case .length, .degrees, .fraction: return true
        case .count, .flag, .choice: return false
        }
    }

    public func clamped(_ value: Double) -> Double {
        guard value.isFinite else { return initial }
        func fit(_ range: ClosedRange<Double>) -> Double { min(range.upperBound, max(range.lowerBound, value)) }
        switch kind {
        case .length(let range), .degrees(let range): return fit(range)
        case .fraction: return fit(0...1)
        case .count(let range): return fit(Double(range.lowerBound)...Double(range.upperBound)).rounded()
        case .flag: return value == 0 ? 0 : 1
        case .choice(let names): return fit(0...Double(names.count - 1)).rounded()
        }
    }

    public func text(_ value: Double, unit: LengthUnit) -> String {
        switch kind {
        case .length: return unit.format(value)
        case .degrees: return String(format: "%.1f°", value)
        case .fraction: return String(format: "%.2f", value)
        case .count: return String(Int(value))
        case .flag: return value == 0 ? "Off" : "On"
        case .choice(let names): return names[Int(clamped(value))]
        }
    }
}

public struct MeshToolValues: Sendable, Equatable {
    private var values: [String: Double] = [:]

    public init(_ values: [String: Double] = [:]) { self.values = values }

    public subscript(_ parameter: MeshToolParameter) -> Double {
        get { values[parameter.id].map(parameter.clamped) ?? parameter.initial }
        set { values[parameter.id] = parameter.clamped(newValue) }
    }
}

/// Mesh tools with a live preview. Every step starts from the mesh as it was
/// before the tool, and applying it is one undo step.
public enum MeshTool: String, CaseIterable, Sendable {
    case bevelVertices, rip, collapse, deleteLoop, dissolveFlat, trianglesToQuads, reduceSubdivision
    case pushPull, shear, offsetEdgeLoops, solidifyFaces, wireframeFaces, intersect

    /// Commands are named like the other mesh commands.
    public var commandID: String { "model." + rawValue }

    public init?(commandID: String) {
        guard commandID.hasPrefix("model.") else { return nil }
        self.init(rawValue: String(commandID.dropFirst(6)))
    }

    /// `offset_edge_loops`, for example.
    public var snakeName: String {
        rawValue.reduce(into: "") { $0 += $1.isUppercase ? "_" + $1.lowercased() : String($1) }
    }

    public var title: String {
        switch self {
        case .bevelVertices: return "Bevel Points"
        case .rip: return "Rip"
        case .collapse: return "Collapse"
        case .deleteLoop: return "Delete Loop"
        case .dissolveFlat: return "Dissolve Flat Areas"
        case .trianglesToQuads: return "Triangles to Quads"
        case .reduceSubdivision: return "Reduce Subdivision"
        case .pushPull: return "Push/Pull"
        case .shear: return "Shear"
        case .offsetEdgeLoops: return "Offset Edge Loops"
        case .solidifyFaces: return "Solidify Faces"
        case .wireframeFaces: return "Wireframe Faces"
        case .intersect: return "Intersect Faces"
        }
    }

    public var summary: String {
        switch self {
        case .bevelVertices: return "Cut the selected points off, or round them."
        case .rip: return "Tear the surface open along the selected edges, or at the selected points."
        case .collapse: return "Shrink each connected group of selected edges or faces to one point."
        case .deleteLoop: return "Remove edge loops and join the faces on both sides."
        case .dissolveFlat: return "Remove edges and points where the surface is nearly flat."
        case .trianglesToQuads: return "Pair adjoining triangles into quads."
        case .reduceSubdivision: return "Undo even subdivision to get a coarser mesh."
        case .pushPull: return "Move the selection the same distance away from its center, or toward it."
        case .shear: return "Slant the selection along one axis."
        case .offsetEdgeLoops: return "Add an edge loop on both sides of the selected edges."
        case .solidifyFaces: return "Turn the selected faces into a panel with thickness."
        case .wireframeFaces: return "Turn the selected faces into bars along their edges."
        case .intersect: return "Cut the selected faces where they cross the rest of the mesh, or join the two."
        }
    }

    /// These only move points. All others make or remove faces.
    public var keepsFaces: Bool { self == .pushPull || self == .shear }

    public var domains: [ComponentDomain] {
        switch self {
        case .bevelVertices: return [.vertex]
        case .rip: return [.vertex, .edge]
        case .offsetEdgeLoops, .deleteLoop: return [.edge]
        case .collapse, .dissolveFlat, .reduceSubdivision, .pushPull, .shear: return [.vertex, .edge, .face]
        case .trianglesToQuads, .solidifyFaces, .wireframeFaces, .intersect: return [.face]
        }
    }

    /// Without a selection these tools take the whole mesh.
    public var takesAll: Bool { self == .dissolveFlat || self == .trianglesToQuads || self == .reduceSubdivision }

    public var prompt: String {
        switch self {
        case .bevelVertices: return "Select the points to bevel."
        case .rip: return "Select points, or a line of edges, to rip."
        case .offsetEdgeLoops: return "Select the edges to offset."
        case .collapse: return "Select connected edges or faces to collapse."
        case .deleteLoop: return "Select an edge of each loop to delete."
        case .solidifyFaces: return "Select the faces to thicken."
        case .wireframeFaces: return "Select the faces to turn into bars."
        case .trianglesToQuads: return "Select the triangles to join."
        case .intersect: return "Select the faces that cut through the others."
        case .dissolveFlat, .reduceSubdivision, .pushPull, .shear: return "Select part of a mesh."
        }
    }

    /// The reason why the tool cannot start, or nil.
    public func refusal(_ selection: SelectionState) -> String? {
        guard selection.mode == .edit else { return "Enter Edit mode first." }
        if takesAll, selection.totalComponentCount == 0 { return nil }
        return domains.contains(selection.domain) && selection.componentCount(in: selection.domain) > 0 ? nil : prompt
    }

    static let axes = ["X", "Y", "Z"]

    public var parameters: [MeshToolParameter] {
        let far = 1e-5...1e6, signed = -1e6...1e6
        switch self {
        case .bevelVertices:
            return [.init("width", "Width", .length(far), 0.08, "Distance along each edge from the point."),
                    .init("segments", "Segments", .count(1...32), 1, "Faces across the curve."),
                    .init("profile", "Profile", .fraction, 0.5, "0 is hollow, 0.25 straight, 0.5 round and 1 square."),
                    .init("corner", "Corner", .choice(["Smooth", "Flat"]), 0, "Fill the corner with a rounded patch or with one face.")]
        case .rip:
            return [.init("distance", "Distance", .length(signed), 0.05, "How far one side moves. A negative value moves the other side."),
                    .init("direction", "Direction", .count(0...63), 0, "Choose another pair of edges to open at the point."),
                    .init("fill", "Fill Gap", .flag, 0, "Close the gap with new faces.")]
        case .collapse: return []
        case .deleteLoop: return [.init("whole", "Whole Loop", .flag, 1, "Follow each selected edge around its loop.")]
        case .dissolveFlat:
            return [.init("angle", "Angle", .degrees(0...180), 5, "Largest bend that still counts as flat."),
                    .init("keepBorders", "Keep Borders", .flag, 1, "Keep edges between materials and UV islands, and seams, sharp and creased edges.")]
        case .trianglesToQuads:
            return [.init("faceAngle", "Face Angle", .degrees(0...180), 40, "Largest bend between two triangles."),
                    .init("shapeAngle", "Shape Angle", .degrees(0...180), 40, "How far a quad corner may be from square."),
                    .init("compareUVs", "Keep UV Borders", .flag, 1, "Keep edges where the UVs do not meet."),
                    .init("compareColors", "Keep Color Borders", .flag, 1, "Keep edges where the vertex colors do not meet."),
                    .init("compareSeams", "Keep Seams", .flag, 1, "Keep seam edges."),
                    .init("compareSharp", "Keep Sharp Edges", .flag, 1, "Keep sharp edges."),
                    .init("compareMaterials", "Keep Material Borders", .flag, 1, "Keep edges between materials.")]
        case .reduceSubdivision: return [.init("levels", "Levels", .count(1...8), 1, "How many subdivision steps to undo.")]
        case .pushPull: return [.init("distance", "Distance", .length(signed), 0.1, "Away from the center, or toward it with a negative value.")]
        case .shear:
            return [.init("angle", "Angle", .degrees(-89...89), 15, "How far the selection leans."),
                    .init("axis", "Slide Along", .choice(Self.axes), 0, "World axis along which the points move."),
                    .init("across", "Lean From", .choice(Self.axes), 1, "World axis along which the movement grows.")]
        case .offsetEdgeLoops: return [.init("width", "Offset", .length(far), 0.05, "Distance from the selected edges to the new loops.")]
        case .solidifyFaces: return [.init("thickness", "Thickness", .length(signed), 0.05, "Inward, or outward with a negative value.")]
        case .wireframeFaces:
            return [.init("width", "Width", .length(far), 0.05, "Width of the bars along each edge."),
                    .init("thickness", "Thickness", .length(signed), 0.05, "Inward, or outward with a negative value.")]
        case .intersect:
            return [.init("keep", "Result", .choice(["Cut", "Combine", "Subtract", "Keep Overlap"]), 0, "Only cut edges, join both parts, take the selected part away, or keep what lies in both. All but Cut need closed parts."),
                    .init("within", "Within Selection", .flag, 0, "Cut the selected faces with each other instead of with the rest. Works with Cut."),
                    .init("separate", "Separate", .flag, 0, "Also open the surface along the cut. Works with Cut.")]
        }
    }

    /// Runs the tool on a mesh that is not part of a document. The domain says what the result selects.
    public func run(on mesh: MeshHandle, domain: ComponentDomain, ids: [UInt64], values: MeshToolValues) throws -> (result: MeshEditResult, domain: ComponentDomain) {
        let vertices = Set(try mesh.componentVertices(domain, ids: ids)).compactMap { mesh.findVertex(id: $0)?.position }
        let pivot = vertices.reduce(SIMD3<Double>.zero) { $0 + SIMD3($1.x, $1.y, $1.z) } / Double(max(1, vertices.count))
        let output = try mesh.apply(self, values, domain: domain, ids: ids, world: matrix_identity_double4x4, pivot: pivot)
        return (output.result, output.domain ?? domain)
    }

    public func parameter(_ id: String) -> MeshToolParameter? { parameters.first { $0.id == id } }
}

/// The share that a vertex takes from a vertex of the mesh before the edit.
public struct MeshVertexSource: Sendable, Equatable {
    public let vertexID: UInt64
    public let sourceID: UInt64
    public let weight: Double
}

struct MeshToolOutput {
    let result: MeshEditResult
    var sources: [MeshVertexSource] = []
    var domain: ComponentDomain?
}

public enum MeshBevelCorner: String, CaseIterable, Codable, Sendable {
    case smooth, flat, point

    public var title: String {
        switch self {
        case .smooth: return "Smooth"
        case .flat: return "Flat"
        case .point: return "Point"
        }
    }

    var pgCorner: PGBevelCorner {
        switch self {
        case .smooth: return PG_BEVEL_CORNER_SMOOTH
        case .flat: return PG_BEVEL_CORNER_FLAT
        case .point: return PG_BEVEL_CORNER_POINT
        }
    }
}

extension MeshHandle {
    func runTool(_ fallback: String, _ body: (UnsafeMutablePointer<PGToolResult>) -> PGStatus) throws -> (MeshEditResult, [MeshVertexSource]) {
        var out = PGToolResult()
        defer { pg_tool_result_free(&out) }
        let status = body(&out)
        let found = extractDiagnostics(out.diagnostics)
        guard status == PG_OK, let ref = out.mesh else { throw makeGeometryError(status, diagnostics: found, fallback: fallback) }
        let mesh = MeshHandle(takingOwnership: ref)
        let sources = UnsafeBufferPointer(start: out.sources.items, count: out.sources.count).map {
            MeshVertexSource(vertexID: $0.vertexID, sourceID: $0.sourceID, weight: $0.weight)
        }
        return (MeshEditResult(mesh: mesh, remap: extractRemap(out.remap), diagnostics: found), sources)
    }

    /// Bevels edges or vertices and keeps textures, seams, creases and colors in place.
    public func bevel(_ domain: ComponentDomain, ids: [UInt64], width: Double, segments: UInt32 = 1, profile: Double = 0.5,
                      corner: MeshBevelCorner = .smooth) throws -> (result: MeshEditResult, sources: [MeshVertexSource]) {
        let options = PGBevelOptions(width: width, segments: segments, profile: profile, corner: corner.pgCorner)
        let (result, sources) = try runTool("Bevel failed") {
            pg_mesh_bevel(rawRef, MeshDomain(componentDomain: domain).pgDomain, ids, ids.count, options, $0)
        }
        return (result, sources)
    }

    /// Components whose vertices are all selected.
    func enclosed(_ target: ComponentDomain, from domain: ComponentDomain, ids: [UInt64]) throws -> [UInt64] {
        if target == domain { return ids }
        let chosen = Set(try componentVertices(domain, ids: ids))
        switch target {
        case .vertex: return chosen.sorted()
        case .edge: return edges.filter { chosen.contains($0.v0) && chosen.contains($0.v1) }.map(\.id)
        case .face:
            let corners = corners
            return faces.filter { face in
                corners[Int(face.cornerStart)..<Int(face.cornerStart + face.cornerCount)].allSatisfy { chosen.contains($0.vertexID) }
            }.map(\.id)
        }
    }

    /// What the mesh check says about faces that a too large value folded over or flattened.
    private static let foldedFaces = ["The outline of a face crosses itself", "Three neighboring corners of a face lie on one line", "A face is almost without area",
                                      "A face has no area"]

    /// `pivot` is in world space. An empty selection means the whole mesh.
    func apply(_ tool: MeshTool, _ values: MeshToolValues, domain: ComponentDomain, ids: [UInt64],
               world: simd_double4x4, pivot: SIMD3<Double>) throws -> MeshToolOutput {
        do {
            return try perform(tool, values, domain: domain, ids: ids, world: world, pivot: pivot)
        } catch let error as PolyCoreError {
            guard case .geometryFailure(_, let message, _) = error, Self.foldedFaces.contains(where: message.contains),
                  let size = tool.parameters.first(where: { if case .length = $0.kind { true } else if case .degrees = $0.kind { true } else { false } }) else { throw error }
            throw PolyCoreError.invalidOperation("The surface would fold over itself. Bring \(size.title) closer to 0.")
        }
    }

    private func perform(_ tool: MeshTool, _ values: MeshToolValues, domain: ComponentDomain, ids: [UInt64],
               world: simd_double4x4, pivot: SIMD3<Double>) throws -> MeshToolOutput {
        func value(_ id: String) -> Double { tool.parameter(id).map { values[$0] } ?? 0 }
        func flag(_ id: String) -> Bool { value(id) != 0 }
        func faceIDs() throws -> [UInt64] {
            let chosen = ids.isEmpty ? faces.map(\.id) : try enclosed(.face, from: domain, ids: ids)
            guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation("The selection does not cover a whole face.") }
            return chosen
        }
        func finish(_ domain: ComponentDomain, _ body: (UnsafeMutablePointer<PGToolResult>) -> PGStatus) throws -> MeshToolOutput {
            let (result, sources) = try runTool("\(tool.title) failed", body)
            return MeshToolOutput(result: result, sources: sources, domain: domain)
        }
        let raw = MeshDomain(componentDomain: domain).pgDomain
        switch tool {
        case .bevelVertices:
            let (result, sources) = try bevel(.vertex, ids: ids, width: value("width"), segments: UInt32(value("segments")), profile: value("profile"),
                                              corner: flag("corner") ? .flat : .smooth)
            // Rounding a corner of an open border makes no face.
            return MeshToolOutput(result: result, sources: sources, domain: result.remap.selectedResult.isEmpty ? .vertex : .face)
        case .rip:
            return try finish(domain) { pg_mesh_rip(rawRef, raw, ids, ids.count, value("distance"), UInt32(value("direction")), flag("fill"), $0) }
        case .collapse:
            let chosen = domain == .vertex ? try enclosed(.edge, from: .vertex, ids: ids) : ids
            guard !chosen.isEmpty else { throw PolyCoreError.invalidOperation(tool.prompt) }
            return try finish(.vertex) { pg_mesh_collapse(rawRef, domain == .face ? PG_DOMAIN_FACE : PG_DOMAIN_EDGE, chosen, chosen.count, $0) }
        case .dissolveFlat:
            let chosen = try faceIDs()
            return try finish(.face) { pg_mesh_limited_dissolve(rawRef, chosen, chosen.count, value("angle") * .pi / 180, flag("keepBorders"), $0) }
        case .reduceSubdivision:
            let chosen = try faceIDs()
            return try finish(.face) { pg_mesh_unsubdivide(rawRef, chosen, chosen.count, UInt32(value("levels")), $0) }
        case .trianglesToQuads:
            var settings = FaceMergeSettings(.trianglesToQuads)
            settings.faceAngleDegrees = value("faceAngle")
            settings.shapeAngleDegrees = value("shapeAngle")
            settings.compareUVs = flag("compareUVs")
            settings.compareColors = flag("compareColors")
            settings.compareSeams = flag("compareSeams")
            settings.compareSharp = flag("compareSharp")
            settings.compareMaterials = flag("compareMaterials")
            let result = try mergeFaces(faceIDs: try faceIDs(), settings: settings).get()
            guard !result.remap.deletedFaces.isEmpty else {
                throw PolyCoreError.invalidOperation("No two adjoining triangles fit these angles and borders. Raise the angles or allow more borders.")
            }
            return MeshToolOutput(result: result, domain: .face)
        case .deleteLoop:
            return try finish(.face) { pg_mesh_delete_edge_loops(rawRef, ids, ids.count, flag("whole"), $0) }
        case .wireframeFaces:
            return try finish(.face) { pg_mesh_wireframe_faces(rawRef, ids, ids.count, value("width"), value("thickness"), $0) }
        case .offsetEdgeLoops:
            return try finish(.edge) { pg_mesh_offset_edge_loops(rawRef, ids, ids.count, value("width"), $0) }
        case .solidifyFaces:
            return try finish(.face) { pg_mesh_solidify_faces(rawRef, ids, ids.count, value("thickness"), $0) }
        case .intersect:
            let keep = PGIntersectKeep(rawValue: UInt32(value("keep")))
            return try finish(.edge) { pg_mesh_intersect(rawRef, ids, ids.count, flag("within"), flag("separate"), keep, $0) }
        case .pushPull, .shear:
            return MeshToolOutput(result: try moved(tool, value, vertices: Set(try componentVertices(domain, ids: ids)), world: world, pivot: pivot))
        }
    }

    private func moved(_ tool: MeshTool, _ value: (String) -> Double, vertices chosen: Set<UInt64>,
                       world: simd_double4x4, pivot: SIMD3<Double>) throws -> MeshEditResult {
        let inverse = world.inverse
        guard inverse.isFinite, pivot.isFinite else { throw PolyCoreError.invalidOperation("This object has a size of 0. Give it a size above 0 first.") }
        let along = Int(value("axis")), across = Int(value("across")), amount = tan(value("angle") * .pi / 180)
        guard tool == .pushPull || along != across else { throw PolyCoreError.invalidOperation("Choose two different axes for the shear.") }
        let distance = value("distance")
        let reach = vertices.filter { chosen.contains($0.id) }.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) - pivot }
        let size = reach.map(simd_length).max() ?? 0
        if tool == .pushPull, size < 1e-12 { throw PolyCoreError.invalidOperation("A single point has no center to move from. Select at least two points.") }
        if tool == .shear, (reach.map { abs($0[across]) }.max() ?? 0) <= 1e-9 * size {
            throw PolyCoreError.invalidOperation("The selection is flat along \(MeshTool.axes[across]), so it cannot lean from there. Choose another axis for Lean From.")
        }
        let positions = vertices.map { vertex -> SIMD3<Double> in
            let local = SIMD3<Double>(pgVec3d: vertex.position)
            guard chosen.contains(vertex.id) else { return local }
            var place = world.transformPoint(local)
            let offset = place - pivot, reach = simd_length(offset)
            if tool == .shear { place[along] += offset[across] * amount }
            // A vertex on the center has no direction, and none goes past it.
            else if reach > 1e-12 { place = pivot + offset / reach * max(0, reach + distance) }
            return inverse.transformPoint(place)
        }
        return MeshEditResult(mesh: try rebuildingWithPositions(positions).get(), remap: extractRemap(makeEmptyRemapTable()), diagnostics: [])
    }
}

extension DocumentSnapshot {
    /// Values that do something useful with this selection from the start.
    public func startingValues(_ tool: MeshTool, for selection: SelectionState) -> MeshToolValues {
        guard tool == .shear else { return MeshToolValues() }
        var low = SIMD3<Double>(repeating: .infinity), high = -low
        for id in selection.selectedObjectIDs {
            let ids = selection.components(for: id)[selection.domain].sorted(), world = worldMatrix(objectID: id)
            guard !ids.isEmpty, let key = objects[id]?.kind.meshData?.meshID, let mesh = meshes[key],
                  let vertices = try? mesh.componentVertices(selection.domain, ids: ids) else { continue }
            for vertex in vertices.compactMap({ mesh.findVertex(id: $0) }) {
                let place = world.transformPoint(SIMD3(pgVec3d: vertex.position))
                low = simd_min(low, place)
                high = simd_max(high, place)
            }
        }
        // Lean from the ground, unless the selection has no height.
        let size = high - low, longest = (0..<3).max { size[$0] < size[$1] } ?? 1
        guard size.max() > 0, size.y < 1e-6 * size.max() else { return MeshToolValues() }
        return MeshToolValues(["across": Double(longest), "axis": longest == 0 ? 2 : 0])
    }

    /// Skin weights and shape keys for the vertices of an edited mesh, so that a
    /// tool that adds or joins vertices also works on a posed character.
    public func carryingVertexData(_ meshID: MeshID, from old: MeshHandle, to new: MeshHandle, sources: [MeshVertexSource]) -> [DocumentCommand] {
        let users = objectsUsingMesh(meshID).filter { id in
            objects[id]?.kind.meshData.map { $0.skinBinding != nil || !$0.shapeKeys.isEmpty } ?? false
        }
        guard !users.isEmpty else { return [] }
        var blends = Dictionary(grouping: sources, by: \.vertexID)
        let previous = old.vertices
        let known = Set(previous.map(\.id))
        for vertex in new.vertices where !known.contains(vertex.id) && blends[vertex.id] == nil {
            let place = SIMD3<Double>(pgVec3d: vertex.position)
            let nearest = previous.min { simd_distance_squared(SIMD3(pgVec3d: $0.position), place) < simd_distance_squared(SIMD3(pgVec3d: $1.position), place) }
            if let nearest { blends[vertex.id] = [MeshVertexSource(vertexID: vertex.id, sourceID: nearest.id, weight: 1)] }
        }
        let final = Set(new.vertices.map(\.id))
        var commands: [DocumentCommand] = []
        for id in users.sorted(by: { $0.uuidString < $1.uuidString }) {
            guard let data = objects[id]?.kind.meshData else { continue }
            if var binding = data.skinBinding {
                let before = binding.vertexWeights
                binding.vertexWeights = before.filter { final.contains($0.key) }
                for (vertex, blend) in blends where final.contains(vertex) {
                    var joints: [UInt16: Double] = [:]
                    let room = VertexSkinInfluence.room(blend.lazy.compactMap { before[$0.sourceID] })
                    for source in blend {
                        guard let influence = before[source.sourceID] else { continue }
                        for k in influence.slots where influence.share(k) > 0 { joints[influence.joint(k), default: 0] += source.weight * Double(influence.share(k)) }
                    }
                    let top = joints.filter { $0.value > 0 }.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.prefix(room)
                    guard !top.isEmpty else { continue }
                    if top.count > 4 {
                        binding.vertexWeights[vertex] = VertexSkinInfluence(shares: top.map { ($0.key, Float($0.value)) }, limit: room)
                        continue
                    }
                    var indices = SIMD4<UInt16>.zero, weights = SIMD4<Float>.zero
                    for (k, joint) in top.enumerated() { indices[k] = joint.key; weights[k] = Float(joint.value) }
                    binding.vertexWeights[vertex] = VertexSkinInfluence(jointIndices: indices, weights: weights)
                }
                commands.append(.bindMeshToSkeleton(objectID: id, binding: binding))
            }
            for var key in data.shapeKeys {
                let before = key.vertexDeltas
                key.vertexDeltas = before.filter { final.contains($0.key) }
                for (vertex, blend) in blends where final.contains(vertex) {
                    let delta = blend.reduce(SIMD3<Double>.zero) { $0 + (before[$1.sourceID] ?? .zero) * $1.weight }
                    key.vertexDeltas[vertex] = delta == .zero ? nil : delta
                }
                commands.append(.addShapeKey(objectID: id, shapeKey: key))
            }
        }
        return commands
    }
}
