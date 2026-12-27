import Foundation
import simd
import PolyCore

/// Bounded, stable-ID ordered pages shared by the node editor and automation.
/// Mesh rows inspect the selected distribution node's actual input surface.
/// Points and instances inspect evaluated placement data, without realization.
public struct GeometrySpreadsheet: Sendable {
    public struct Row: Identifiable, Sendable, Equatable {
        public let id: UInt64
        public let values: [String: NodeValue]
    }

    public let columns: [String]
    public let total: Int
    public let offset: Int
    public let rows: [Row]
    public let checkpoint: GeometryFieldCheckpoint?

    /// Prepare a rooted Fields editor draft at the frame shown in the sheet.
    public static func previewInputs(for host: ObjectID, draft: GeometryNodeGraph, snapshot: DocumentSnapshot,
                                     frame: Int, evaluator: SceneEvaluator) throws -> (graph: GeometryNodeGraph, scene: GeometryNodeScene?) {
        let clipID = snapshot.shownClip?.id
        var graph = draft
        if snapshot.propertyAnimation != nil, var mesh = snapshot.objects[host]?.kind.meshData {
            // Sample playback on the document, then project onto a copy containing the unsaved fields.
            // Keyed sockets take precedence in the preview only. Apply keeps the authored values.
            let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame)
            var preview = snapshot
            mesh.geometryGraph = draft
            preview.objects[host]?.kind = .mesh(mesh)
            graph = pose.projectedSnapshot(from: preview).objects[host]?.kind.meshData?.geometryGraph ?? draft
        }
        // Scene references evaluate their own pose from the original document.
        let scene = try evaluator.geometryScene(for: host, graph: graph, snapshot: snapshot, clipID: clipID, frame: frame)
        return (graph, scene)
    }

    public static func inspect(graph: GeometryNodeGraph, input: MeshHandle, nodeID: NodeID,
                               domain: GeometryFieldDomain, frame: Int = 0,
                               resume: GeometryFieldCheckpoint? = nil,
                               offset: Int = 0, limit: Int = 64, stableID: UInt64? = nil,
                               simulationCache: SimulationCache? = nil, scene: GeometryNodeScene? = nil) throws -> Self {
        guard (1...256).contains(limit), offset >= 0, frame >= 0 else {
            throw PolyCoreError.invalidOperation("Enter a nonnegative frame and offset and a page size of 1–256.")
        }
        let graph = try graph.resolvedForEvaluation()
        let lookups = GeometrySurfaceLookups(scene, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles)
        guard let node = graph.nodes.first(where: { $0.id == nodeID }) else {
            throw PolyCoreError.invalidOperation("No matching geometry node.")
        }
        guard resume == nil || simulationCache == nil else {
            throw SimulationCacheError("Choose either a manual checkpoint or a disk bake.")
        }
        switch domain {
        case .point, .instance:
            let source: NodeID?
            if domain == .point {
                if node.kind.outputSockets["Points"] != nil {
                    source = node.id
                } else if node.kind == .instanceOnPoints,
                          let edge = graph.links.first(where: { $0.toNodeID == node.id && $0.toSocket == "Points" }) {
                    source = edge.fromNodeID
                } else {
                    throw PolyCoreError.invalidOperation("Choose a connected point distribution or instance node.")
                }
            } else { source = nil }
            let pointFields = domain == .point && node.kind == .instanceOnPoints ? node.fields : nil
            guard (resume == nil && simulationCache == nil) || pointFields != nil else {
                throw PolyCoreError.invalidOperation("Resume a simulation on its field domain.")
            }
            let evaluated: GeometryGraphEvaluationResult
            let realization: GeometryNodeEvaluator.RealizationPlan?
            if domain == .instance, node.kind == .realizeInstances, node.fields != nil {
                // A preview must include the copies that this node will remove.
                guard let upstream = try geometryInput(of: node, graph: graph, base: input, frame: frame, scene: scene) else {
                    return Self(columns: [], total: 0, offset: offset, rows: [], checkpoint: nil)
                }
                evaluated = upstream
                let inspector = GeometrySceneNodes(scene: scene, frame: frame, maxTriangles: ModifierStackEvaluator.defaultMaxTriangles)
                inspector.lookups.stored = { upstream.held ?? .init() }
                realization = try .init(node, upstream.instanceSets, inspector)
            } else {
                evaluated = try GeometryNodeEvaluator.evaluate(graph: graph, inputMesh: input, frame: frame,
                                                               inspectionNodeID: source, scene: scene).get()
                realization = nil
            }
            if domain == .point {
                let points = evaluated.distributedPoints
                if let pointFields {
                    let fields: GeometryFieldResult
                    if let simulationCache {
                        let solver = try GeometryZoneSolver(program: pointFields, points: points, scene: scene)
                        fields = try solver.result(at: simulationCache.bake(solver, through: frame).state)
                    } else {
                        let context = try GeometryFieldContext(points: points)
                        context.lookups = lookups
                        fields = try GeometryFieldInterpreter.evaluate(pointFields, context: context, domain: .instance,
                                                                       frame: frame, resume: resume)
                    }
                    let columns = ["position", "normal"] + fields.columnNames.map { "field." + $0 }
                    return try page(ids: fields.ids, columns: columns, offset: offset, limit: limit,
                                    stableID: stableID, checkpoint: fields.checkpoint) { index in
                        var values: [String: NodeValue] = ["position": .vec3(points[index].position),
                                                          "normal": .vec3(points[index].normal)]
                        for name in fields.columnNames { values["field." + name] = fields.value(name, at: index) }
                        return values
                    }
                }
                let stored = evaluated.held?.rows.layers ?? [:], names = stored.keys.sorted()
                return try page(ids: points.map(\.stableID), columns: ["position", "normal", "scale", "rotationY"] + names.map { "stored." + $0 },
                                offset: offset, limit: limit, stableID: stableID) { index in
                    let point = points[index]
                    var values: [String: NodeValue] = ["position": .vec3(point.position), "normal": .vec3(point.normal),
                                                      "scale": .float(point.scale), "rotationY": .float(point.rotationY)]
                    for name in names { values["stored." + name] = stored[name]?.value(point.stableID) }
                    return values
                }
            }
            // Avoid copying all placement transforms for a page of at most 256 rows.
            let sets = evaluated.instanceSets
            var ids: [UInt64] = []
            ids.reserveCapacity(sets.reduce(0) { $0 + $1.placements.count })
            var ends: [Int] = []
            for set in sets {
                for placement in set.placements { ids.append(placement.stableID) }
                ends.append(ids.count)
            }
            let stored = evaluated.held?.rows.layers ?? [:], names = stored.keys.sorted()
            let preview = realization == nil ? [] : ["index", "levels", "realized"]
            return try page(ids: ids, columns: preview + ["position", "scale", "color", "depth"] + names.map { "stored." + $0 },
                            offset: offset, limit: limit, stableID: stableID) { index in
                var low = 0, high = ends.count
                while low < high {
                    let mid = (low + high) / 2
                    if ends[mid] <= index { low = mid + 1 } else { high = mid }
                }
                let item = sets[low].placements[index - (low > 0 ? ends[low - 1] : 0)]
                let m = item.localMatrix
                let p = m.columns.3
                let scale = SIMD3(simd_length(m.columns.0), simd_length(m.columns.1), simd_length(m.columns.2))
                var values: [String: NodeValue] = ["position": .vec3(SIMD3(Double(p.x), Double(p.y), Double(p.z))),
                        "scale": .vec3(SIMD3<Double>(scale)), "color": .color(SIMD4<Double>(item.color)),
                        "depth": .int(sets[low].depth)]
                if let realization {
                    let levels = realization.consume(index)
                    values["index"] = .int(index)
                    values["levels"] = .int(min(levels, sets[low].depth))
                    values["realized"] = .bool(levels >= sets[low].depth)
                }
                for name in names { values["stored." + name] = stored[name]?.value(item.stableID) }
                return values
            }
        case .face, .edge, .vertex, .corner:
            guard let program = node.fields, readsMesh(node) else {
                throw PolyCoreError.invalidOperation("Choose a node whose fields read a mesh. Copies are listed under Instance.")
            }
            let incoming = try geometryInput(of: node, graph: graph, base: input, frame: frame, scene: scene)
            let surface = incoming?.mesh ?? input
            let held = incoming?.held ?? .init()
            let fields: GeometryFieldResult
            if let simulationCache {
                let solver = try GeometryZoneSolver(program: program, mesh: surface, domain: domain, scene: scene)
                fields = try solver.result(at: simulationCache.bake(solver, through: frame).state)
            } else {
                let context = GeometryFieldContext(mesh: surface)
                let reading = lookups
                reading.stored = { held }
                context.lookups = reading
                fields = try GeometryFieldInterpreter.evaluate(program, context: context, domain: domain, frame: frame, resume: resume)
            }
            let context = GeometryFieldContext(mesh: surface)
            let stored = try (held.mesh?.layers ?? [:]).mapValues { try context.adapt($0.column, from: $0.domain, to: domain) }
            let columns = fields.columnNames + stored.keys.sorted().map { "stored." + $0 }
            return try page(ids: fields.ids, columns: columns, offset: offset, limit: limit,
                            stableID: stableID, checkpoint: fields.checkpoint) { index in
                var values: [String: NodeValue] = [:]
                for column in fields.columnNames { values[column] = fields.value(column, at: index) }
                for (name, column) in stored { values["stored." + name] = column[index] }
                return values
            }
        }
    }

    /// Nodes whose fields run on the faces, edges or points of the mesh that comes in.
    public static func readsMesh(_ node: GeometryNode) -> Bool {
        guard let domain = node.fieldDomain else { return false }
        return domain != .instance && domain != .point
    }

    private static func geometryInput(of node: GeometryNode, graph: GeometryNodeGraph,
                                      base: MeshHandle, frame: Int, scene: GeometryNodeScene?) throws -> GeometryGraphEvaluationResult? {
        guard let link = graph.links.first(where: { $0.toNodeID == node.id && $0.toSocket == "Geometry" }),
              let source = graph.nodes.first(where: { $0.id == link.fromNodeID }), source.kind != .groupInput
        else { return nil }
        let incoming = Dictionary(grouping: graph.links, by: \.toNodeID)
        var required = Set<NodeID>()
        var stack = [source.id]
        while let id = stack.popLast() {
            guard required.insert(id).inserted else { continue }
            for edge in incoming[id] ?? [] { stack.append(edge.fromNodeID) }
        }
        var subgraph = graph
        subgraph.nodes.removeAll { !required.contains($0.id) }
        subgraph.links.removeAll { !required.contains($0.toNodeID) }
        let output = GeometryNode(name: "Inspection", kind: .groupOutput)
        subgraph.nodes.append(output)
        subgraph.links.append(NodeLink(fromNodeID: source.id, fromSocket: link.fromSocket,
                                       toNodeID: output.id, toSocket: "Geometry"))
        return try GeometryNodeEvaluator.evaluate(graph: subgraph, inputMesh: base, frame: frame, scene: scene).get()
    }

    private static func page(ids: [UInt64], columns: [String], offset: Int, limit: Int,
                             stableID: UInt64?, checkpoint: GeometryFieldCheckpoint? = nil,
                             values: (Int) -> [String: NodeValue]) throws -> Self {
        let indices: [Int]
        if let stableID {
            guard let index = ids.firstIndex(of: stableID) else {
                throw PolyCoreError.invalidOperation("The requested stable ID is not present at this frame.")
            }
            indices = [index]
        } else {
            let sorted = ids.indices.sorted { ids[$0] == ids[$1] ? $0 < $1 : ids[$0] < ids[$1] }
            indices = Array(sorted.dropFirst(offset).prefix(limit))
        }
        let rows = try indices.map { index in
            try Task.checkCancellation()
            return Row(id: ids[index], values: values(index))
        }
        return Self(columns: columns, total: ids.count, offset: offset, rows: rows, checkpoint: checkpoint)
    }
}
