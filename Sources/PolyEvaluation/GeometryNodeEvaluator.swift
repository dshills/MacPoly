import Foundation
import CryptoKit
import simd
import PolyCore
import PolyGeometry

// MARK: - Geometry Node Graph Evaluation Types (V1.6 / Track C)

public struct EvaluatedPointInstance: Sendable, Hashable {
    public let position: SIMD3<Double>
    public let normal: SIMD3<Double>
    public let rotationY: Double
    public let scale: Double
    public var stableID: UInt64 = 0
    public var color: SIMD4<Float> = .one
    /// Set for points that lie on a curve.
    public var curve: CurvePlace?

    public init(position: SIMD3<Double>, normal: SIMD3<Double>, rotationY: Double, scale: Double) {
        self.position = position
        self.normal = normal
        self.rotationY = rotationY
        self.scale = scale
    }
}

public struct GeometryGraphEvaluationResult: Sendable {
    public let mesh: MeshHandle
    public var instanceSets: [GeometryInstanceSet] = []
    public var realizedSources: [RealizedGeometry.Source] = []
    public let distributedPoints: [EvaluatedPointInstance]
    public let placementHashHex: String
    public let diagnostics: [DiagnosticItem]
    /// The values stored on the result.
    var held: StoredValueFlow.Held?

    public init(
        mesh: MeshHandle,
        distributedPoints: [EvaluatedPointInstance],
        placementHashHex: String,
        diagnostics: [DiagnosticItem]
    ) {
        self.mesh = mesh
        self.distributedPoints = distributedPoints
        self.placementHashHex = placementHashHex
        self.diagnostics = diagnostics
    }
}

// MARK: - Geometry Node Evaluator

public enum GeometryNodeEvaluator {

    /// Deterministic content hash of a geometry node graph (independent of unrelated scene state).
    public static func graphContentHash(_ graph: GeometryNodeGraph) -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        if let jsonData = try? encoder.encode(graph) {
            let digest = SHA256.hash(data: jsonData)
            return digest.hexText
        }
        // Deterministic fallback if JSONEncoder ever fails (e.g., non-finite parameter)
        var hasher = SHA256()
        hasher.update(data: Data(graph.id.uuidString.utf8))
        hasher.update(data: Data(graph.name.utf8))
        for node in graph.nodes {
            hasher.update(data: Data(node.id.uuidString.utf8))
            hasher.update(data: Data(node.kind.rawValue.utf8))
            for key in node.parameters.keys.sorted() {
                hasher.update(data: Data(key.utf8))
                hasher.update(data: Data(String(describing: node.parameters[key]).utf8))
            }
        }
        for link in graph.links {
            hasher.update(data: Data(link.fromNodeID.uuidString.utf8))
            hasher.update(data: Data(link.fromSocket.utf8))
            hasher.update(data: Data(link.toNodeID.uuidString.utf8))
            hasher.update(data: Data(link.toSocket.utf8))
        }
        let digest = hasher.finalize()
        return digest.hexText
    }

    /// Evaluates a procedural `GeometryNodeGraph` DAG against `inputMesh`.
    public static func evaluate(
        graph: GeometryNodeGraph,
        inputMesh: MeshHandle,
        maxTriangles: Int = MeshBudget.triangles,
        frame: Int = 0, inspectionNodeID: NodeID? = nil, scene: GeometryNodeScene? = nil
    ) -> Result<GeometryGraphEvaluationResult, PolyCoreError> {
        do {
            return try run(graph: graph.resolvedForEvaluation(), inputMesh: inputMesh, maxTriangles: maxTriangles, frame: frame,
                           inspectionNodeID: inspectionNodeID, scene: scene)
        } catch let issue as PolyCoreError { return .failure(issue) }
        catch { return .failure(.invalidOperation(error.localizedDescription)) }
    }

    private static func run(graph: GeometryNodeGraph, inputMesh: MeshHandle, maxTriangles: Int,
                            frame: Int, inspectionNodeID: NodeID?, scene: GeometryNodeScene?,
                            given: StoredValueFlow.Held = .init()) throws -> Result<GeometryGraphEvaluationResult, PolyCoreError> {
        let order: [NodeID]
        switch graph.topologicalOrder() {
        case .success(let ordered):
            order = ordered
        case .failure(let cycleErr):
            return .failure(.invalidOperation(cycleErr.message))
        }

        let triLimit = max(1, maxTriangles)
        let nodeByID = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })

        // Index incoming links per target node
        var incomingByNode: [NodeID: [NodeLink]] = [:]
        incomingByNode.reserveCapacity(graph.nodes.count)
        // The second output of Separate Geometry is stored under an address of its own.
        var restOutputs: [NodeID: NodeID] = [:]
        for node in graph.nodes where node.kind == .separateGeometry { restOutputs[node.id] = NodeID() }
        for link in graph.links {
            var link = link
            if link.fromSocket == "Rest", let rest = restOutputs[link.fromNodeID] { link.fromNodeID = rest }
            incomingByNode[link.toNodeID, default: []].append(link)
        }
        let sceneNodes = GeometrySceneNodes(scene: scene, frame: frame, maxTriangles: triLimit)
        var curveOutputs: [NodeID: GeometryCurveSet] = [:]

        var meshOutputs: [NodeID: MeshHandle] = [:]
        var pointOutputs: [NodeID: [EvaluatedPointInstance]] = [:]
        var diagnostics: [DiagnosticItem] = []
        var latestDistributedPoints: [EvaluatedPointInstance] = []
        var finalMesh: MeshHandle?
        var finalSets: [GeometryInstanceSet] = []
        var instanceOutputs: [NodeID: [GeometryInstanceSet]] = [:]
        var realized: [RealizedGeometry.Source] = []
        var realizedOutputs: [NodeID: [RealizedGeometry.Source]] = [:]
        var pointBudget = GeometryInstanceSet.limit * 2
        var placementBudget = GeometryInstanceSet.limit * 3

        func resolveInputMesh(for nodeID: NodeID, socketNames: [String]) -> MeshHandle? {
            let incoming = incomingByNode[nodeID] ?? []
            for targetName in socketNames {
                if let link = incoming.first(where: { $0.toSocket == targetName }),
                   let mesh = meshOutputs[link.fromNodeID] {
                    return mesh
                }
            }
            for targetName in socketNames {
                let lowered = targetName.lowercased()
                if let link = incoming.first(where: { $0.toSocket.lowercased() == lowered }),
                   let mesh = meshOutputs[link.fromNodeID] {
                    return mesh
                }
            }
            return nil
        }

        func resolveInputPoints(for nodeID: NodeID, socketNames: [String]) -> [EvaluatedPointInstance]? {
            let incoming = incomingByNode[nodeID] ?? []
            for targetName in socketNames {
                if let link = incoming.first(where: { $0.toSocket == targetName }),
                   let pts = pointOutputs[link.fromNodeID] {
                    return pts
                }
            }
            for targetName in socketNames {
                let lowered = targetName.lowercased()
                if let link = incoming.first(where: { $0.toSocket.lowercased() == lowered }),
                   let pts = pointOutputs[link.fromNodeID] {
                    return pts
                }
            }
            return nil
        }

        let flow = StoredValueFlow(nodes: nodeByID, links: incomingByNode, rests: restOutputs, given: given,
            mesh: { meshOutputs[$0] }, sets: { instanceOutputs[$0] ?? [] }, points: { pointOutputs[$0] ?? [] }, curves: { curveOutputs[$0] })

        for nodeID in order {
            guard let node = nodeByID[nodeID] else { continue }
            sceneNodes.lookups.stored = { try flow.input(of: node) }

            // Mesh content includes its UUID. Generated primitives use their
            // authoring node's ID so a clean solve produces the same prototype.
            let generatedID = MeshID(rawValue: nodeID.rawValue)
            let links = incomingByNode[nodeID] ?? []
            func sets(_ name: String) -> [GeometryInstanceSet] {
                guard let origin = links.first(where: { $0.toSocket == name }) else { return [] }
                return instanceOutputs[origin.fromNodeID] ?? []
            }
            func curve(_ name: String) -> GeometryCurveSet? {
                links.first { $0.toSocket == name }.flatMap { curveOutputs[$0.fromNodeID] }
            }
            if node.muted, node.kind.bypassSocket == "Curve" {
                curveOutputs[nodeID] = curve("Curve")
                continue
            }
            if node.muted, node.kind.bypassSocket == "Points" {
                pointOutputs[nodeID] = resolveInputPoints(for: nodeID, socketNames: ["Points"])
                latestDistributedPoints = pointOutputs[nodeID] ?? latestDistributedPoints
                continue
            }
            if node.muted, let port = node.kind.bypassSocket {
                meshOutputs[nodeID] = resolveInputMesh(for: nodeID, socketNames: [port]) ?? inputMesh
                instanceOutputs[nodeID] = sets(port)
                if let upstream = links.first(where: { $0.toSocket == port }) {
                    realizedOutputs[nodeID] = realizedOutputs[upstream.fromNodeID]
                }
                continue
            }
            if let previous = links.first(where: { realizedOutputs[$0.fromNodeID]?.isEmpty == false }) {
                if [.setPosition, .shadeSmooth, .flipFaces, .storeValue, .groupOutput, .transform, .realizeInstances].contains(node.kind) {
                    realizedOutputs[nodeID] = realizedOutputs[previous.fromNodeID]
                } else {
                    // Newer nodes may change the faces, which is fine while no copy has a color of its own.
                    guard node.kind.needsSceneGraph || node.kind == .group, realizedOutputs[previous.fromNodeID]!.allSatisfy({ $0.color == .one }) else {
                        throw PolyCoreError.invalidOperation("Move Realize Instances after '\(node.name)' to preserve face identity.")
                    }
                }
            }
            let shared = links.contains { !(instanceOutputs[$0.fromNodeID] ?? []).isEmpty }
            if shared && ![.joinGeometry, .instanceOnPoints, .realizeInstances, .transform, .groupOutput].contains(node.kind)
                && !GeometrySceneNodes.allowsShared(node) {
                throw PolyCoreError.invalidOperation("Insert Realize Instances before '\(node.name)' to edit shared topology.")
            }
            if node.kind == .group, let each = node.each, let port = graph.inputPorts(of: node).first?.id {
                let runner = GeometryPartRunner(graph: graph, node: node, each: each, id: generatedID, maxTriangles: triLimit, lookups: sceneNodes.lookups) { body, mesh, held in
                    try run(graph: body.resolvedForEvaluation(), inputMesh: mesh, maxTriangles: triLimit, frame: frame, inspectionNodeID: nil,
                            scene: scene, given: held).get()
                }
                let source = links.first { $0.toSocket == port }
                let output = try runner.run(mesh: source.flatMap { meshOutputs[$0.fromNodeID] } ?? (source == nil ? inputMesh : nil), sets: sets(port),
                                            held: source.flatMap { try flow.output($0.fromNodeID) } ?? .init(), budget: &placementBudget)
                meshOutputs[nodeID] = output.mesh
                instanceOutputs[nodeID] = output.sets
                flow.record(output.held, for: nodeID)
                continue
            }
            if node.kind == .storeOnPoints {
                let points = resolveInputPoints(for: nodeID, socketNames: ["Points"]) ?? []
                try flow.store(node, points: points, fields: sceneNodes)
                pointOutputs[nodeID] = points
                latestDistributedPoints = points
                continue
            }
            if node.kind == .storeOnCurve {
                guard let source = curve("Curve") else { throw PolyCoreError.invalidOperation("Connect a curve to “\(node.name)”.") }
                try flow.store(node, curve: source, fields: sceneNodes)
                curveOutputs[nodeID] = source
                continue
            }
            if node.kind == .storeValue {
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                instanceOutputs[nodeID] = sets("Geometry")
                meshOutputs[nodeID] = try flow.store(node, mesh: source, sets: sets("Geometry"), fields: sceneNodes)
                continue
            }
            if node.kind.needsSceneGraph {
                let second = node.kind == .switchGeometry
                let main = resolveInputMesh(for: nodeID, socketNames: [second ? "GeometryA" : "Geometry"])
                let output = try sceneNodes.run(node, id: generatedID, input: .init(
                    mesh: main ?? (second ? .empty(id: generatedID) : inputMesh), sets: sets(second ? "GeometryA" : "Geometry"),
                    otherMesh: second ? resolveInputMesh(for: nodeID, socketNames: ["GeometryB"]) : nil,
                    otherSets: second ? sets("GeometryB") : [], curve: curve("Curve"), profile: curve("Profile")),
                    pointBudget: &pointBudget, placementBudget: &placementBudget)
                if let mesh = output.mesh { meshOutputs[nodeID] = mesh }
                instanceOutputs[nodeID] = output.sets
                curveOutputs[nodeID] = output.curve
                if let rest = restOutputs[nodeID] {
                    meshOutputs[rest] = output.restMesh
                    instanceOutputs[rest] = output.restSets
                }
                if let points = output.points {
                    pointOutputs[nodeID] = points
                    latestDistributedPoints = points
                }
                continue
            }
            switch node.kind {
            case .groupInput:
                meshOutputs[nodeID] = inputMesh

            case .primitiveCube:
                let size = extractCubeSize(from: node.parameters)
                meshOutputs[nodeID] = MeshHandle.cube(id: generatedID, size: size)

            case .primitiveSphere:
                let radius = max(1e-5, finiteFloat(node.parameters["radius"], default: 1.0))
                let segments = max(3, min(256, node.parameters["segments"]?.intValue ?? 24))
                let rings = max(3, min(128, node.parameters["rings"]?.intValue ?? max(8, segments / 2)))
                meshOutputs[nodeID] = MeshHandle.uvSphere(id: generatedID,
                    radius: radius,
                    segments: UInt32(segments),
                    rings: UInt32(rings)
                )

            case .primitiveCone:
                let radiusBottom = max(
                    1e-5,
                    finiteFloat(node.parameters["radiusBottom"] ?? node.parameters["radius"], default: 1.0)
                )
                let radiusTop = max(0.0, finiteFloat(node.parameters["radiusTop"], default: 0.0))
                let height = max(1e-5, finiteFloat(node.parameters["height"], default: 2.0))
                let segments = max(3, min(256, node.parameters["segments"]?.intValue ?? 24))
                let capEnds = node.parameters["capEnds"]?.boolValue ?? true
                meshOutputs[nodeID] = MeshHandle.cone(id: generatedID,
                    radiusBottom: radiusBottom,
                    radiusTop: radiusTop,
                    height: height,
                    segments: UInt32(segments),
                    capEnds: capEnds
                )

            case .primitiveCylinder:
                let radius = max(1e-5, finiteFloat(node.parameters["radius"], default: 1.0))
                let height = max(1e-5, finiteFloat(node.parameters["height"], default: 2.0))
                let segments = max(3, min(256, node.parameters["segments"]?.intValue ?? 24))
                let capEnds = node.parameters["capEnds"]?.boolValue ?? true
                meshOutputs[nodeID] = MeshHandle.cylinder(id: generatedID,
                    radius: radius,
                    height: height,
                    segments: UInt32(segments),
                    capEnds: capEnds
                )

            case .transform:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let translation = node.parameters["translation"]?.vec3Value ?? .zero
                let rotDeg = (node.parameters["rotationDegrees"] ?? node.parameters["rotation"])?.vec3Value ?? .zero
                let scale: SIMD3<Double>
                if let v = node.parameters["scale"]?.vec3Value {
                    scale = v
                } else if let s = node.parameters["scale"]?.floatValue {
                    scale = SIMD3<Double>(s, s, s)
                } else {
                    scale = SIMD3<Double>(1, 1, 1)
                }
                guard translation.isFinite, rotDeg.isFinite, scale.isFinite else {
                    return .failure(.invalidOperation("Transform node '\(node.name)' contains non-finite parameters."))
                }
                let minScale = Transform.minScaleMagnitude
                guard abs(scale.x) >= minScale, abs(scale.y) >= minScale, abs(scale.z) >= minScale else {
                    return .failure(.invalidOperation("Transform node '\(node.name)' scale magnitude must be >= \(minScale)."))
                }
                let tf = Transform(
                    translation: translation,
                    rotation: Quatd.fromEulerXYZDegrees(rotDeg),
                    scale: scale
                )
                if shared {
                    let matrix = simd_float4x4(placement: tf.matrix)
                    instanceOutputs[nodeID] = try sets("Geometry").map { set in
                        guard set.placements.count <= placementBudget else { throw placementLimit() }
                        placementBudget -= set.placements.count
                        var transformed = try GeometryInstanceSet(prototype: set.prototype, placements: set.placements.map { p in
                            p.replacing(matrix: matrix * p.localMatrix)
                        })
                        transformed.depth = set.depth
                        return transformed
                    }
                    if source.faceCount == 0 { meshOutputs[nodeID] = source; continue }
                }
                switch source.applyTransform(tf.matrix) {
                case .success(let out):
                    diagnostics.append(contentsOf: out.diagnostics)
                    meshOutputs[nodeID] = out.mesh
                case .failure(let err):
                    return .failure(err)
                }

            case .setPositionNoise:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let seed = node.parameters["seed"]?.intValue ?? 42
                let scale = finiteFloat(node.parameters["scale"], default: 1.5)
                let amplitude = finiteFloat(node.parameters["amplitude"], default: 0.25)
                let detail = max(1, min(8, node.parameters["detail"]?.intValue ?? 3))
                switch applyPositionNoise(
                    id: generatedID,
                    to: source,
                    seed: seed,
                    scale: scale,
                    amplitude: amplitude,
                    detail: detail
                ) {
                case .success(let displaced):
                    meshOutputs[nodeID] = displaced
                case .failure(let err):
                    return .failure(err)
                }

            case .distributePointsOnFaces:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let seed = node.parameters["seed"]?.intValue ?? 421
                let requestedCount = node.parameters["count"]?.intValue ?? 24
                let count = graph.formatVersion == 1 ? max(1, min(2000, requestedCount)) : requestedCount
                guard count >= 0, count <= GeometryInstanceSet.limit, count <= pointBudget else { throw placementLimit() }
                let fields = try node.fields.map { try sceneNodes.fields($0, mesh: source, domain: .face) }
                let minScale = max(1e-4, finiteFloat(node.parameters["minScale"], default: 0.85))
                let maxScale = max(minScale, finiteFloat(node.parameters["maxScale"], default: 1.15))
                let points = try distributePointsOnFaces(
                    mesh: source,
                    seed: seed,
                    count: count,
                    minScale: minScale,
                    maxScale: maxScale, namespace: RenderPlacement.namespace(nodeID), fields: fields,
                    remaining: &pointBudget, distanceMin: node.parameters["distanceMin"]?.floatValue ?? 0
                )
                pointOutputs[nodeID] = points
                latestDistributedPoints = points

            case .instanceOnPoints:
                let points = resolveInputPoints(for: nodeID, socketNames: ["Points"]) ?? []
                guard let instanceMesh = resolveInputMesh(for: nodeID, socketNames: ["Instance", "Geometry"]) else {
                    return .failure(.invalidOperation("Instance on Points node '\(node.name)' requires an Instance mesh input."))
                }
                let seed = node.parameters["seed"]?.intValue ?? 17
                let hasMinScale = node.parameters["minScale"]?.floatValue != nil
                let hasMaxScale = node.parameters["maxScale"]?.floatValue != nil
                let minScaleParam = hasMinScale ? max(1e-4, finiteFloat(node.parameters["minScale"], default: 1.0)) : nil
                let maxScaleParam = hasMaxScale ? max(1e-4, finiteFloat(node.parameters["maxScale"], default: 1.0)) : nil
                let alignNormal = node.parameters["alignNormal"]?.boolValue ?? true

                if graph.formatVersion >= 2 {
                    let fields = try node.fields.map { try sceneNodes.fields($0, points: points) }
                    let nested = sets("Instance") + sets("Geometry")
                    let spec = try makePlacements(points: points, instances: nested, mesh: instanceMesh,
                        fields: fields, seed: seed, align: alignNormal, minScale: minScaleParam, maxScale: maxScaleParam,
                        namespace: RenderPlacement.namespace(nodeID), budget: &placementBudget)
                    instanceOutputs[nodeID] = spec
                    meshOutputs[nodeID] = MeshHandle.empty(id: generatedID)
                    latestDistributedPoints = points
                    continue
                }
                switch instantiateOnPoints(
                    id: generatedID,
                    instanceMesh: instanceMesh,
                    points: points,
                    seed: seed,
                    minScale: minScaleParam,
                    maxScale: maxScaleParam,
                    alignNormal: alignNormal,
                    maxTriangles: triLimit,
                    nodeName: node.name
                ) {
                case .success(let outcome):
                    meshOutputs[nodeID] = outcome.mesh
                    latestDistributedPoints = outcome.placedPoints
                case .failure(let err):
                    return .failure(err)
                }

            case .realizeInstances:
                let sources = sets("Geometry")
                let mesh = resolveInputMesh(for: nodeID, socketNames: ["Geometry"])
                let plan = try RealizationPlan(node, sources, sceneNodes)
                meshOutputs[nodeID] = mesh ?? .empty(id: generatedID)
                if plan.range.isEmpty || (plan.depths == nil && plan.levels == 0) {
                    instanceOutputs[nodeID] = sources
                    continue
                }
                let part = try partition(sources, plan: plan, budget: &placementBudget)
                instanceOutputs[nodeID] = part.residual
                if part.count > 0 {
                    let result = try GeometryInstanceSet.realize(part.eligible, start: part.first, count: part.count,
                                                                 base: mesh, maxTriangles: triLimit)
                    meshOutputs[nodeID] = result.mesh
                    realizedOutputs[nodeID, default: []] += result.sources
                }

            case .joinGeometry:
                if shared {
                    var joined: [GeometryInstanceSet] = []
                    var remaining = GeometryInstanceSet.limit
                    // Instance indices follow the same socket order as mesh and stored values,
                    // even if B was connected first or A was reconnected later.
                    for port in ["GeometryA", "GeometryB"] {
                        for set in sets(port) {
                            guard set.placements.count <= remaining else { throw placementLimit() }
                            remaining -= set.placements.count
                            joined.append(set)
                        }
                    }
                    try separateJoinedCopies(&joined, firstB: sets("GeometryA").count,
                                             node: nodeID, budget: &placementBudget, flow: flow)
                    instanceOutputs[nodeID] = joined
                }
                let incoming = incomingByNode[nodeID] ?? []
                var meshesToJoin: [MeshHandle] = []
                if let meshA = resolveInputMesh(for: nodeID, socketNames: ["GeometryA", "A"]) {
                    meshesToJoin.append(meshA)
                }
                if let meshB = resolveInputMesh(for: nodeID, socketNames: ["GeometryB", "B"]) {
                    meshesToJoin.append(meshB)
                }
                if meshesToJoin.isEmpty {
                    for link in incoming {
                        if let m = meshOutputs[link.fromNodeID] {
                            meshesToJoin.append(m)
                        }
                    }
                }
                // A mesh of loose vertices or wire edges is still a component.
                let nonEmpty = meshesToJoin.filter { $0.vertexCount > 0 }
                if nonEmpty.isEmpty {
                    meshOutputs[nodeID] = MeshHandle.empty(id: generatedID)
                } else {
                    var totalTris = 0
                    for m in nonEmpty {
                        totalTris += ModifierStackEvaluator.derivedTriangleCount(of: m)
                    }
                    guard totalTris <= triLimit else {
                        return .failure(.geometryFailure(
                            status: .limitExceeded,
                            message: "Join Geometry '\(node.name)' estimated \(totalTris) triangles, exceeding limit \(triLimit).",
                            diagnostics: []
                        ))
                    }
                    var acc = nonEmpty[0]
                    for idx in 1..<nonEmpty.count {
                        switch acc.join(secondary: nonEmpty[idx]) {
                        case .success(let joined):
                            diagnostics.append(contentsOf: joined.diagnostics)
                            acc = joined.mesh
                        case .failure(let err):
                            return .failure(err)
                        }
                    }
                    meshOutputs[nodeID] = acc
                }

            case .booleanOp:
                guard let meshA = resolveInputMesh(for: nodeID, socketNames: ["GeometryA", "Geometry", "A"]),
                      let meshB = resolveInputMesh(for: nodeID, socketNames: ["GeometryB", "B"]) else {
                    return .failure(.invalidOperation("Boolean node '\(node.name)' requires GeometryA and GeometryB inputs."))
                }
                let opStr = (node.parameters["operation"] ?? node.parameters["op"])?.stringValue?.lowercased() ?? "union"
                let boolOp: BooleanOperation
                switch opStr {
                case "union": boolOp = .union
                case "difference", "diff", "subtract": boolOp = .difference
                case "intersection", "intersect": boolOp = .intersection
                default:
                    return .failure(.invalidOperation("Unsupported boolean operation '\(opStr)' on node '\(node.name)'."))
                }
                switch meshA.boolean(with: meshB, op: boolOp) {
                case .success(let outMesh):
                    meshOutputs[nodeID] = outMesh
                case .failure(let err):
                    return .failure(err)
                }

            case .subdivide:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let levels = node.parameters["levels"]?.intValue ?? 1
                guard (0...MeshBudget.subdivisionLevels).contains(levels) else {
                    return .failure(.invalidOperation("Subdivision level is outside the kernel range."))
                }
                let preserveBoundaries = node.parameters["preserveBoundaries"]?.boolValue ?? true
                if levels == 0 {
                    meshOutputs[nodeID] = source
                } else {
                    let preflight = source.preflightSubdivide(levels: UInt32(levels), maxTriangles: UInt64(triLimit))
                    guard preflight.isAcceptable else {
                        return .failure(.geometryFailure(
                            status: preflight.status,
                            message: "Subdivide node '\(node.name)' rejected: estimated \(preflight.estimatedTriangles) triangles exceeds limit \(triLimit).",
                            diagnostics: []
                        ))
                    }
                    let lease: ResourceLease
                    do {
                        lease = try ResourceBroker.shared.acquire(
                            ResourceRequest(cpuScratchBytes: Int(clamping: preflight.estimatedBytes)),
                            priority: .foreground)
                    } catch {
                        return .failure(.invalidOperation(error.localizedDescription))
                    }
                    defer { lease.release() }
                    switch source.applySubdivide(
                        levels: UInt32(levels),
                        preserveBoundaries: preserveBoundaries,
                        maxTriangles: UInt64(triLimit)
                    ) {
                    case .success(let out):
                        diagnostics.append(contentsOf: out.diagnostics)
                        meshOutputs[nodeID] = out.mesh
                    case .failure(let err):
                        return .failure(err)
                    }
                }

            case .setMaterial:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let slot = max(0, (node.parameters["materialSlot"] ?? node.parameters["slot"])?.intValue ?? 0)
                let faceIDs = source.faces.map(\.id)
                if faceIDs.isEmpty {
                    meshOutputs[nodeID] = source
                } else {
                    switch source.setFaceAttributes(faceIDs: faceIDs, smooth: nil, materialSlot: UInt32(clamping: slot)) {
                    case .success(let out):
                        diagnostics.append(contentsOf: out.diagnostics)
                        meshOutputs[nodeID] = out.mesh
                    case .failure(let err):
                        return .failure(err)
                    }
                }

            case .primitiveGrid:
                let width = max(0.05, node.parameters["width"]?.floatValue ?? 4.0)
                let depth = max(0.05, node.parameters["depth"]?.floatValue ?? 4.0)
                let segX = UInt32(max(1, min(64, node.parameters["segX"]?.intValue ?? 8)))
                let segZ = UInt32(max(1, min(64, node.parameters["segZ"]?.intValue ?? 8)))
                meshOutputs[nodeID] = MeshHandle.plane(id: generatedID, width: width, depth: depth, segX: segX, segZ: segZ)

            case .primitiveTorus:
                let majorR = max(0.05, node.parameters["majorRadius"]?.floatValue ?? 1.0)
                let minorR = max(0.01, node.parameters["minorRadius"]?.floatValue ?? 0.25)
                guard majorR.isFinite, minorR.isFinite, majorR > minorR + 1e-9 else {
                    throw PolyCoreError.invalidOperation("The major radius of “\(node.name)” must be larger than its minor radius.")
                }
                let majS = UInt32(max(6, min(64, node.parameters["majorSegments"]?.intValue ?? 24)))
                let minS = UInt32(max(4, min(32, node.parameters["minorSegments"]?.intValue ?? 12)))
                meshOutputs[nodeID] = MeshHandle.torus(id: generatedID, majorRadius: majorR, minorRadius: minorR, majorSegments: majS, minorSegments: minS)

            case .curveSpline:
                let radius = max(0.1, node.parameters["radius"]?.floatValue ?? 1.2)
                let turns = max(0.5, min(6.0, node.parameters["turns"]?.floatValue ?? 2.0))
                let height = node.parameters["height"]?.floatValue ?? 2.2
                let bevel = max(0.01, node.parameters["bevelRadius"]?.floatValue ?? 0.08)
                let samples = max(8, min(48, node.parameters["samples"]?.intValue ?? 20))
                var pts: [SIMD3<Double>] = []
                pts.reserveCapacity(samples)
                for i in 0..<samples {
                    let f = Double(i) / Double(samples - 1)
                    let ang = f * turns * 2.0 * .pi
                    pts.append(SIMD3<Double>(cos(ang) * radius, f * height, sin(ang) * radius))
                }
                if case .success(let splineMesh) = SplineCurveBuilder.buildBeveledSpline(controlPoints: pts, bevelRadius: bevel, profileSides: 10, subdivisionsPerSegment: 4, cyclic: false) {
                    meshOutputs[nodeID] = splineMesh.clone(withNewID: generatedID)
                } else {
                    meshOutputs[nodeID] = inputMesh
                }

            case .extrudeMesh:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let dist = node.parameters["distance"]?.floatValue ?? 0.2
                if node.fields != nil || node.parameters["individual"] != nil {
                    let result = try sceneNodes.extrude(node, source, distance: dist)
                    diagnostics += result.diagnostics
                    meshOutputs[nodeID] = result.mesh
                    continue
                }
                if graph.formatVersion >= 2 {
                    let result = try source.extrudeRegion(faceIDs: source.faces.map(\.id), distance: dist).get()
                    diagnostics += result.diagnostics
                    meshOutputs[nodeID] = result.mesh
                    continue
                }
                switch source.pokeFaces(faceIDs: nil, offset: dist) {
                case .success(let out): meshOutputs[nodeID] = out
                case .failure: meshOutputs[nodeID] = source
                }

            case .mergeByDistance:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let dist = max(1e-6, node.parameters["distance"]?.floatValue ?? 0.01)
                if graph.formatVersion >= 2 {
                    let result = try source.weld(.init(distance: dist)).get()
                    meshOutputs[nodeID] = result.mesh
                    diagnostics += result.diagnostics
                    continue
                }
                switch source.weldByDistance(vertexIDs: nil, distance: dist) {
                case .success(let out): meshOutputs[nodeID] = out.mesh
                case .failure: meshOutputs[nodeID] = source
                }

            case .hairStrands:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let count = max(8, min(1000, node.parameters["count"]?.intValue ?? 160))
                let length = max(0.05, node.parameters["length"]?.floatValue ?? 0.35)
                let rootR = max(0.005, node.parameters["rootRadius"]?.floatValue ?? 0.025)
                let curl = node.parameters["curl"]?.floatValue ?? 0.14
                switch HairStrandBuilder.generateStrands(on: source, count: count, length: length, rootRadius: rootR, segments: 4, gravity: 0.22, curl: curl, seed: 42, keepBaseMesh: true) {
                case .success(let out): meshOutputs[nodeID] = out
                case .failure: meshOutputs[nodeID] = source
                }

            case .groupOutput:
                let out = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                meshOutputs[nodeID] = out
                finalMesh = out
                finalSets = sets("Geometry")
                realized = realizedOutputs[nodeID] ?? []

            default: break
            }
        }

        var last = order.last { nodeByID[$0]?.kind == .groupOutput }
        let resolvedMesh: MeshHandle
        if let fm = finalMesh {
            resolvedMesh = fm
        } else if let lastGeoNode = order.reversed().first(where: { meshOutputs[$0] != nil }),
                  let m = meshOutputs[lastGeoNode] {
            resolvedMesh = m
            finalSets = instanceOutputs[lastGeoNode] ?? []
            last = lastGeoNode
        } else {
            resolvedMesh = inputMesh
        }

        if let inspectionNodeID {
            guard let points = pointOutputs[inspectionNodeID] else {
                throw PolyCoreError.invalidOperation("Choose a point distribution to inspect.")
            }
            latestDistributedPoints = points
        }
        let placementHashHex = computePlacementHashHex(points: latestDistributedPoints)
        var result = GeometryGraphEvaluationResult(
            mesh: resolvedMesh,
            distributedPoints: latestDistributedPoints,
            placementHashHex: placementHashHex,
            diagnostics: diagnostics
        )
        result.instanceSets = finalSets
        result.realizedSources = realized
        result.held = try (inspectionNodeID ?? last).flatMap { try flow.output($0) }
        return .success(result)
    }

    // MARK: - Deterministic SplitMix64 PRNG

    private struct SplitMix64: Sendable {
        private var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func nextUInt64() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        /// Uniform Double in `[0, 1)`.
        mutating func nextUnitDouble() -> Double {
            let v = nextUInt64() >> 11
            return Double(v) * (1.0 / Double(UInt64(1) << 53))
        }

        mutating func nextDouble(in range: ClosedRange<Double>) -> Double {
            let lo = range.lowerBound
            let hi = range.upperBound
            guard hi > lo else { return lo }
            return lo + nextUnitDouble() * (hi - lo)
        }
    }

    // MARK: - Deterministic Placement Hash (SHA-256)

    public static func computePlacementHashHex(points: [EvaluatedPointInstance]) -> String {
        var hasher = SHA256()
        hasher.update(data: Data("macpoly.geo.points.v1".utf8))
        var countLE = UInt64(points.count).littleEndian
        withUnsafeBytes(of: &countLE) { hasher.update(bufferPointer: $0) }

        func bits(_ d: Double) -> UInt64 { (d == 0.0 ? 0.0 : d).bitPattern.littleEndian }
        // Eight words per point, in blocks: the same bytes as one update per number, with far fewer calls.
        withUnsafeTemporaryAllocation(of: UInt64.self, capacity: 512 * 8) { words in
            for start in stride(from: 0, to: points.count, by: 512) {
                let count = min(512, points.count - start)
                for i in 0..<count {
                    let pt = points[start + i], at = i * 8
                    words[at] = bits(pt.position.x)
                    words[at + 1] = bits(pt.position.y)
                    words[at + 2] = bits(pt.position.z)
                    words[at + 3] = bits(pt.normal.x)
                    words[at + 4] = bits(pt.normal.y)
                    words[at + 5] = bits(pt.normal.z)
                    words[at + 6] = bits(pt.rotationY)
                    words[at + 7] = bits(pt.scale)
                }
                hasher.update(bufferPointer: UnsafeRawBufferPointer(start: words.baseAddress, count: count * 64))
            }
        }
        let digest = hasher.finalize()
        return digest.hexText
    }

    // MARK: - 3D fBM Noise Vertex Displacement

    private static func applyPositionNoise(
        id: MeshID,
        to mesh: MeshHandle,
        seed: Int,
        scale: Double,
        amplitude: Double,
        detail: Int
    ) -> Result<MeshHandle, PolyCoreError> {
        let baseVerts = mesh.vertices
        let baseFaces = mesh.faces
        let baseCorners = mesh.corners
        let vCount = baseVerts.count
        let fCount = baseFaces.count
        let cCount = baseCorners.count
        guard vCount > 0 && fCount > 0 else { return .success(mesh) }

        var positions = [SIMD3<Double>](repeating: .zero, count: vCount)
        for i in 0..<vCount { positions[i] = SIMD3<Double>(pgVec3d: baseVerts[i].position) }

        // Accumulate area-weighted smooth vertex normals from faces
        var normalAccum = [SIMD3<Double>](repeating: .zero, count: vCount)
        var faceCornerCounts = [UInt32]()
        faceCornerCounts.reserveCapacity(fCount)
        var faceVertexIndices = [UInt32]()
        faceVertexIndices.reserveCapacity(cCount)
        var faceMaterialSlots = [UInt32]()
        faceMaterialSlots.reserveCapacity(fCount)
        var cornerUVs = [SIMD2<Float>]()
        cornerUVs.reserveCapacity(cCount)
        var hasAnyMappedUV = false
        var smoothFaceIndices = [Int]()

        for fi in 0..<fCount {
            let face = baseFaces[fi]
            faceCornerCounts.append(face.cornerCount)
            faceMaterialSlots.append(face.materialSlot)
            if (face.flags & PG_FACE_SMOOTH.rawValue) != 0 {
                smoothFaceIndices.append(fi)
            }
            let start = Int(face.cornerStart)
            let end = min(cCount, start + Int(face.cornerCount))
            let fn = mesh.faceNormal(faceID: face.id)
            let area = max(1e-12, mesh.faceArea(faceID: face.id))
            let weightedN = fn * area

            for ci in start..<end {
                let corner = baseCorners[ci]
                let vi = mesh.index(ofVertex: corner.vertexID) ?? 0
                faceVertexIndices.append(UInt32(vi))
                normalAccum[vi] += weightedN
                cornerUVs.append(SIMD2<Float>(corner.uv.x, corner.uv.y))
                if (corner.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 {
                    hasAnyMappedUV = true
                }
            }
        }

        let seedU64 = UInt64(bitPattern: Int64(seed))
        let chunk = 4096
        let displacedPositions = Array(ParallelWork.map(count: (vCount + chunk - 1) / chunk) { [positions, normalAccum] block in
            (block * chunk..<min((block + 1) * chunk, vCount)).map { i in
                let pos = positions[i]
                let n = normalAccum[i].normalized() ?? pos.normalized() ?? SIMD3<Double>(0, 1, 0)
                let fbm = fbmNoise3D(pos * scale, seed: seedU64, octaves: detail) // in [-1, 1]
                let displaced = pos + n * (fbm * amplitude)
                return displaced.isFinite ? displaced : pos
            }
        }.joined())

        return buildValidatedMesh(
            id: id,
            positions: displacedPositions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: hasAnyMappedUV ? cornerUVs : nil,
            faceMaterialSlots: faceMaterialSlots,
            smoothFaceIndices: smoothFaceIndices
        )
    }

    static func hash3D(_ ix: Int64, _ iy: Int64, _ iz: Int64, seed: UInt64) -> Double {
        var h = seed
        h ^= UInt64(bitPattern: ix) &* 0x9E37_79B9_7F4A_7C15
        h = (h ^ (h >> 30)) &* 0xBF58_476D_1CE4_E5B9
        h ^= UInt64(bitPattern: iy) &* 0x94D0_49BB_1331_11EB
        h = (h ^ (h >> 27)) &* 0x9E37_79B9_7F4A_7C15
        h ^= UInt64(bitPattern: iz) &* 0xBF58_476D_1CE4_E5B9
        h = (h ^ (h >> 31)) &* 0x94D0_49BB_1331_11EB
        h ^= (h >> 31)
        let u = Double(h >> 11) * (1.0 / Double(UInt64(1) << 53))
        return u * 2.0 - 1.0 // [-1, 1]
    }

    private static func valueNoise3D(_ p: SIMD3<Double>, seed: UInt64) -> Double {
        let fx = floor(p.x)
        let fy = floor(p.y)
        let fz = floor(p.z)
        // The lattice cannot be addressed at extreme scales, where the noise is constant.
        guard let ix = Int64(exactly: fx), let iy = Int64(exactly: fy), let iz = Int64(exactly: fz) else { return 0 }

        let tx = p.x - fx
        let ty = p.y - fy
        let tz = p.z - fz

        // Quintic smoothstep for C2 smooth surface displacement
        let ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
        let uy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
        let uz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)

        let c000 = hash3D(ix,     iy,     iz,     seed: seed)
        let c100 = hash3D(ix &+ 1, iy,     iz,     seed: seed)
        let c010 = hash3D(ix,     iy &+ 1, iz,     seed: seed)
        let c110 = hash3D(ix &+ 1, iy &+ 1, iz,     seed: seed)
        let c001 = hash3D(ix,     iy,     iz &+ 1, seed: seed)
        let c101 = hash3D(ix &+ 1, iy,     iz &+ 1, seed: seed)
        let c011 = hash3D(ix,     iy &+ 1, iz &+ 1, seed: seed)
        let c111 = hash3D(ix &+ 1, iy &+ 1, iz &+ 1, seed: seed)

        let x00 = c000 + (c100 - c000) * ux
        let x10 = c010 + (c110 - c010) * ux
        let x01 = c001 + (c101 - c001) * ux
        let x11 = c011 + (c111 - c011) * ux

        let y0 = x00 + (x10 - x00) * uy
        let y1 = x01 + (x11 - x01) * uy
        return y0 + (y1 - y0) * uz
    }

    static func fbmNoise3D(_ p: SIMD3<Double>, seed: UInt64, octaves: Int) -> Double {
        var sum = 0.0
        var amp = 1.0
        var freq = 1.0
        var norm = 0.0
        let count = max(1, min(8, octaves))
        for oct in 0..<count {
            let octSeed = seed &+ UInt64(oct) &* 0x517C_C1B7_2722_0A95
            sum += amp * valueNoise3D(p * freq, seed: octSeed)
            norm += amp
            amp *= 0.5
            freq *= 2.03
        }
        return norm > 0.0 ? (sum / norm) : 0.0
    }

    // MARK: - Area-Weighted Face Point Distribution

    private struct SampleTriangle {
        let p0: SIMD3<Double>
        let p1: SIMD3<Double>
        let p2: SIMD3<Double>
        let normal: SIMD3<Double>
        let face: Int
        let cumulativeArea: Double
    }

    private static func distributePointsOnFaces(
        mesh: MeshHandle,
        seed: Int,
        count: Int,
        minScale: Double,
        maxScale: Double,
        namespace: UInt64,
        fields: GeometryFieldResult?, remaining: inout Int, distanceMin: Double
    ) throws -> [EvaluatedPointInstance] {
        let verts = mesh.vertices
        let faces = mesh.faces
        let corners = mesh.corners
        guard verts.count > 0 && faces.count > 0 && count > 0 else { return [] }

        var posByVertexID: [UInt64: SIMD3<Double>] = [:]
        posByVertexID.reserveCapacity(verts.count)
        for v in verts {
            posByVertexID[v.id] = SIMD3<Double>(pgVec3d: v.position)
        }

        var triangles: [SampleTriangle] = []
        triangles.reserveCapacity(faces.count * 2)
        var cumulative = 0.0
        var selectedArea = 0.0

        let selection = fields?.selection
        let densities = fields?.density
        let scales = fields?.scale
        let colors = fields?.color
        func add(_ index: Int, _ p0: SIMD3<Double>, _ p1: SIMD3<Double>, _ p2: SIMD3<Double>) throws {
            guard selection?[index] != false else { return }
            let density = densities?[index] ?? 1
            guard density.isFinite, density >= 0 else {
                throw PolyCoreError.invalidOperation("Density must be finite and nonnegative.")
            }
            let cross = simd_cross(p1 - p0, p2 - p0)
            let len = simd_length(cross)
            let area = 0.5 * len
            guard area.isFinite && area > 1e-15 else { return }
            selectedArea += area
            guard density > 0 else { return }
            cumulative += area * density
            triangles.append(.init(p0: p0, p1: p1, p2: p2, normal: cross / len,
                                   face: index, cumulativeArea: cumulative))
        }
        if distanceMin > 0 {
            // Sample the evaluator's actual triangles, including concave n-gons.
            // Use the index buffer for topology and the original Double positions.
            let display = try mesh.triangulateDisplay().get().displayMesh
            defer { withExtendedLifetime(display) {} }
            let vertices = display.vertices, indices = display.indices
            let byFace = Dictionary(uniqueKeysWithValues: faces.enumerated().map { ($0.element.id, $0.offset) })
            for i in stride(from: 0, to: indices.count, by: 3) {
                let a = vertices[Int(indices[i])], b = vertices[Int(indices[i+1])], c = vertices[Int(indices[i+2])]
                guard let index = byFace[a.faceID], let p0 = posByVertexID[a.vertexID],
                      let p1 = posByVertexID[b.vertexID], let p2 = posByVertexID[c.vertexID] else {
                    throw PolyCoreError.invalidOperation("Cannot locate a scatter triangle on the source mesh.")
                }
                try add(index, p0, p1, p2)
            }
        } else {
            // Preserve the legacy fan order and random stream.
            for (index, face) in faces.enumerated() {
                let start = Int(face.cornerStart), end = min(corners.count, start + Int(face.cornerCount))
                guard end - start >= 3, let p0 = posByVertexID[corners[start].vertexID] else { continue }
                for k in 1..<(end - start - 1) {
                    guard let p1 = posByVertexID[corners[start + k].vertexID],
                          let p2 = posByVertexID[corners[start + k + 1].vertexID] else { continue }
                    try add(index, p0, p1, p2)
                }
            }
        }

        guard !triangles.isEmpty && cumulative > 0.0 else { return [] }
        guard let outputCount = Int(exactly: (Double(count) * (cumulative / selectedArea)).rounded()),
              outputCount <= min(remaining, GeometryInstanceSet.limit) else { throw placementLimit() }

        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(seed)))
        remaining -= outputCount  // Rejected darts also consume the evaluation budget.
        var grid = distanceMin > 0 ? try PoissonGrid(distanceMin, capacity: outputCount) : nil
        var result: [EvaluatedPointInstance] = []
        result.reserveCapacity(outputCount)

        for ordinal in 0..<outputCount {
            if ordinal.isMultiple(of: 4096) { try Task.checkCancellation() }
            let target = rng.nextUnitDouble() * cumulative
            let triIndex = binarySearchTriangle(triangles, targetArea: target)
            let tri = triangles[triIndex]

            let r1 = rng.nextUnitDouble()
            let r2 = rng.nextUnitDouble()
            let sr1 = sqrt(r1)
            let w0 = 1.0 - sr1
            let w1 = sr1 * (1.0 - r2)
            let w2 = sr1 * r2

            let position = tri.p0 * w0 + tri.p1 * w1 + tri.p2 * w2
            let rotationY = rng.nextDouble(in: 0.0...(2.0 * .pi))
            let scale = rng.nextDouble(in: minScale...maxScale)
            if try grid?.accept(position, in: result) == false { continue }
            var point = EvaluatedPointInstance(
                position: position,
                normal: tri.normal,
                rotationY: rotationY,
                scale: scale * (scales?[tri.face] ?? 1)
            )
            point.stableID = RenderPlacement.child(UInt64(ordinal), of: namespace)
            if let color = colors?[tri.face] { point.color = SIMD4<Float>(color) }
            result.append(point)
        }

        return result
    }

    /// Seeded Poisson disk dart throwing in local Euclidean space. A single
    /// grid spans all faces and disconnected islands. Dictionary order never
    /// participates in point selection. Chain indices refer to accepted rows.
    private struct PoissonGrid {
        private typealias Cell = SIMD3<Int>
        private let width: Double
        private let threshold: Double
        private let lease: ResourceLease
        private var head: [Cell: Int] = [:]
        private var previous: [Int] = []

        init(_ distance: Double, capacity: Int) throws {
            width = 1.25 * distance
            threshold = distance * distance
            lease = try ResourceBroker.shared.acquire(.init(cpuScratchBytes: capacity * 128))
            head.reserveCapacity(capacity)
            previous.reserveCapacity(capacity)
        }

        mutating func accept(_ p: SIMD3<Double>, in points: [EvaluatedPointInstance]) throws -> Bool {
            // The 25% margin also covers rounding at the largest supported
            // cell index. A conflicting sample is in the same or an adjacent cell.
            let q = p / width
            guard q.isFinite, simd_abs(q).max() < 0x1p49 else {
                throw PolyCoreError.invalidOperation("Distance Min is too small at this location. Recenter the mesh.")
            }
            let cell = Cell(Int(floor(q.x)), Int(floor(q.y)), Int(floor(q.z)))
            for x in -1...1 {
                for y in -1...1 {
                    for z in -1...1 {
                        var row = head[cell &+ Cell(x, y, z)] ?? -1
                        while row >= 0 {
                            if simd_distance_squared(points[row].position, p) < threshold { return false }
                            row = previous[row]
                        }
                    }
                }
            }
            previous.append(head.updateValue(points.count, forKey: cell) ?? -1)
            return true
        }
    }

    private static func binarySearchTriangle(_ triangles: [SampleTriangle], targetArea: Double) -> Int {
        var lo = 0
        var hi = triangles.count - 1
        while lo < hi {
            let mid = (lo + hi) >> 1
            if triangles[mid].cumulativeArea < targetArea {
                lo = mid + 1
            } else {
                hi = mid
            }
        }
        return lo
    }

    // MARK: - Efficient Batched Instancing

    private static func instantiateOnPoints(
        id: MeshID,
        instanceMesh: MeshHandle,
        points: [EvaluatedPointInstance],
        seed: Int,
        minScale: Double?,
        maxScale: Double?,
        alignNormal: Bool,
        maxTriangles: Int,
        nodeName: String
    ) -> Result<(mesh: MeshHandle, placedPoints: [EvaluatedPointInstance]), PolyCoreError> {
        guard !points.isEmpty else {
            return .success((MeshHandle.empty(), []))
        }

        let instVerts = instanceMesh.vertices
        let instFaces = instanceMesh.faces
        let instCorners = instanceMesh.corners
        guard instVerts.count > 0 && instFaces.count > 0 else {
            return .success((MeshHandle.empty(), points))
        }

        let instTris = ModifierStackEvaluator.derivedTriangleCount(of: instanceMesh)
        let (estimatedTris, overflow) = instTris.multipliedReportingOverflow(by: points.count)
        if overflow || estimatedTris > maxTriangles {
            return .failure(.geometryFailure(
                status: .limitExceeded,
                message: "Instance on Points '\(nodeName)' rejected before allocation: \(points.count) instances x \(instTris) triangles = \(overflow ? Int.max : estimatedTris) exceeds limit \(maxTriangles).",
                diagnostics: []
            ))
        }

        // Pre-extract instance template topology once
        let vCount = instVerts.count
        let fCount = instFaces.count
        let cCount = instCorners.count

        var templatePositions = [SIMD3<Double>](repeating: .zero, count: vCount)
        var vertexIDToIndex: [UInt64: Int] = [:]
        vertexIDToIndex.reserveCapacity(vCount)
        for i in 0..<vCount {
            templatePositions[i] = SIMD3<Double>(pgVec3d: instVerts[i].position)
            vertexIDToIndex[instVerts[i].id] = i
        }

        var templateCounts = [UInt32]()
        templateCounts.reserveCapacity(fCount)
        var templateIndices = [UInt32]()
        templateIndices.reserveCapacity(cCount)
        var templateSlots = [UInt32]()
        templateSlots.reserveCapacity(fCount)
        var templateUVs = [SIMD2<Float>]()
        templateUVs.reserveCapacity(cCount)
        var templateSmoothFlags = [Bool]()
        templateSmoothFlags.reserveCapacity(fCount)
        var hasMappedUV = false

        for fi in 0..<fCount {
            let face = instFaces[fi]
            templateCounts.append(face.cornerCount)
            templateSlots.append(face.materialSlot)
            templateSmoothFlags.append((face.flags & PG_FACE_SMOOTH.rawValue) != 0)
            let start = Int(face.cornerStart)
            let end = min(cCount, start + Int(face.cornerCount))
            for ci in start..<end {
                let corner = instCorners[ci]
                templateIndices.append(UInt32(vertexIDToIndex[corner.vertexID] ?? 0))
                templateUVs.append(SIMD2<Float>(corner.uv.x, corner.uv.y))
                if (corner.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 {
                    hasMappedUV = true
                }
            }
        }

        let totalVerts = vCount * points.count
        let totalFaces = fCount * points.count
        let totalCorners = templateIndices.count * points.count

        var allPositions = [SIMD3<Double>]()
        allPositions.reserveCapacity(totalVerts)
        var allCounts = [UInt32]()
        allCounts.reserveCapacity(totalFaces)
        var allIndices = [UInt32]()
        allIndices.reserveCapacity(totalCorners)
        var allSlots = [UInt32]()
        allSlots.reserveCapacity(totalFaces)
        var allUVs = [SIMD2<Float>]()
        if hasMappedUV { allUVs.reserveCapacity(totalCorners) }
        var smoothFaceIndices = [Int]()

        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(seed)))
        let useInstanceScaleRange = (minScale != nil || maxScale != nil)
        let loScale = max(1e-4, minScale ?? maxScale ?? 1.0)
        let hiScale = max(loScale, maxScale ?? minScale ?? loScale)

        var placedPoints = [EvaluatedPointInstance]()
        placedPoints.reserveCapacity(points.count)

        let upY = SIMD3<Double>(0, 1, 0)

        for pt in points {
            let scale = useInstanceScaleRange ? rng.nextDouble(in: loScale...hiScale) : max(1e-4, pt.scale)
            let spinY = pt.rotationY
            let unitNormal = pt.normal.normalized() ?? upY

            let qSpin = Quatd(axis: upY, angleRadians: spinY)
            let qTotal: Quatd
            if alignNormal {
                let qAlign = shortestArcQuaternion(from: upY, to: unitNormal)
                qTotal = (qAlign * qSpin).normalized() ?? .identity
            } else {
                qTotal = qSpin
            }

            let mat = Transform(
                translation: pt.position,
                rotation: qTotal,
                scale: SIMD3<Double>(scale, scale, scale)
            ).matrix

            let baseVertexIndex = UInt32(allPositions.count)
            let baseFaceIndex = allCounts.count

            for pos in templatePositions {
                allPositions.append(mat.transformPoint(pos))
            }
            allCounts.append(contentsOf: templateCounts)
            allSlots.append(contentsOf: templateSlots)
            for idx in templateIndices {
                allIndices.append(baseVertexIndex + idx)
            }
            if hasMappedUV {
                allUVs.append(contentsOf: templateUVs)
            }
            for fi in 0..<fCount where templateSmoothFlags[fi] {
                smoothFaceIndices.append(baseFaceIndex + fi)
            }

            placedPoints.append(EvaluatedPointInstance(
                position: pt.position,
                normal: unitNormal,
                rotationY: spinY,
                scale: scale
            ))
        }

        switch buildValidatedMesh(
            id: id,
            positions: allPositions,
            faceCornerCounts: allCounts,
            faceVertexIndices: allIndices,
            cornerUVs: hasMappedUV ? allUVs : nil,
            faceMaterialSlots: allSlots,
            smoothFaceIndices: smoothFaceIndices
        ) {
        case .success(let combinedMesh):
            return .success((combinedMesh, placedPoints))
        case .failure(let err):
            return .failure(err)
        }
    }

    // MARK: - Mesh Builder & Math Helpers

    static func buildValidatedMesh(
        id: MeshID,
        positions: [SIMD3<Double>],
        faceCornerCounts: [UInt32],
        faceVertexIndices: [UInt32],
        cornerUVs: [SIMD2<Float>]?,
        faceMaterialSlots: [UInt32],
        smoothFaceIndices: [Int],
        allowReadOnlyFallback: Bool = false
    ) -> Result<MeshHandle, PolyCoreError> {
        let primary = MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: cornerUVs,
            cornerNormals: nil,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: allowReadOnlyFallback
        )
        switch primary {
        case .success(let output):
            return .success(applySmoothFlags(to: output.mesh, smoothFaceIndices: smoothFaceIndices))
        case .failure:
            // Fallback: fan-triangulate warped quads/n-gons so extreme displacement stays strictly manifold.
            var triCounts = [UInt32]()
            var triIndices = [UInt32]()
            var triUVs = [SIMD2<Float>]()
            var triSlots = [UInt32]()
            var triSmoothIndices = [Int]()
            let smoothSet = Set(smoothFaceIndices)
            var offset = 0
            for fi in 0..<faceCornerCounts.count {
                let cnt = Int(faceCornerCounts[fi])
                guard cnt >= 3, offset + cnt <= faceVertexIndices.count else {
                    offset += cnt
                    continue
                }
                let isSmooth = smoothSet.contains(fi)
                let slot = faceMaterialSlots[fi]
                let v0 = faceVertexIndices[offset]
                let uv0 = cornerUVs?[offset] ?? .zero
                for k in 1..<(cnt - 1) {
                    if isSmooth {
                        triSmoothIndices.append(triCounts.count)
                    }
                    triCounts.append(3)
                    triSlots.append(slot)
                    triIndices.append(v0)
                    triIndices.append(faceVertexIndices[offset + k])
                    triIndices.append(faceVertexIndices[offset + k + 1])
                    if let uvs = cornerUVs {
                        triUVs.append(uv0)
                        triUVs.append(uvs[offset + k])
                        triUVs.append(uvs[offset + k + 1])
                    }
                }
                offset += cnt
            }
            switch MeshHandle.buildFromRaw(
                id: id,
                positions: positions,
                faceCornerCounts: triCounts,
                faceVertexIndices: triIndices,
                cornerUVs: cornerUVs != nil ? triUVs : nil,
                cornerNormals: nil,
                faceMaterialSlots: triSlots,
                allowReadOnlyFallback: allowReadOnlyFallback
            ) {
            case .success(let triOut):
                return .success(applySmoothFlags(to: triOut.mesh, smoothFaceIndices: triSmoothIndices))
            case .failure(let err):
                return .failure(err)
            }
        }
    }

    private static func applySmoothFlags(to mesh: MeshHandle, smoothFaceIndices: [Int]) -> MeshHandle {
        guard !smoothFaceIndices.isEmpty && !mesh.isReadOnlyPreview else { return mesh }
        let faces = mesh.faces
        var smoothIDs = [UInt64]()
        smoothIDs.reserveCapacity(smoothFaceIndices.count)
        for fi in smoothFaceIndices where fi < faces.count {
            smoothIDs.append(faces[fi].id)
        }
        if !smoothIDs.isEmpty, case .success(let out) = mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true) {
            return out.mesh
        }
        return mesh
    }

    private static func shortestArcQuaternion(from a: SIMD3<Double>, to b: SIMD3<Double>) -> Quatd {
        guard let ua = a.normalized(), let ub = b.normalized() else { return .identity }
        let d = simd_dot(ua, ub)
        if d >= 1.0 - 1e-12 {
            return .identity
        }
        if d <= -1.0 + 1e-12 {
            let ortho = abs(ua.x) < 0.9 ? SIMD3<Double>(1, 0, 0) : SIMD3<Double>(0, 0, 1)
            let axis = simd_cross(ua, ortho).normalized() ?? SIMD3<Double>(1, 0, 0)
            return Quatd(axis: axis, angleRadians: .pi)
        }
        let c = simd_cross(ua, ub)
        let q = Quatd(x: c.x, y: c.y, z: c.z, w: 1.0 + d)
        return q.normalized() ?? .identity
    }

    private static func extractCubeSize(from parameters: [String: NodeValue]) -> SIMD3<Double> {
        if let v = parameters["size"]?.vec3Value, v.isFinite {
            return SIMD3<Double>(max(1e-5, v.x), max(1e-5, v.y), max(1e-5, v.z))
        }
        if let s = parameters["size"]?.floatValue, s.isFinite {
            let c = max(1e-5, s)
            return SIMD3<Double>(c, c, c)
        }
        let sx = max(1e-5, finiteFloat(parameters["width"] ?? parameters["sizeX"], default: 2.0))
        let sy = max(1e-5, finiteFloat(parameters["height"] ?? parameters["sizeY"], default: 2.0))
        let sz = max(1e-5, finiteFloat(parameters["depth"] ?? parameters["sizeZ"], default: 2.0))
        return SIMD3<Double>(sx, sy, sz)
    }

    private static func finiteFloat(_ value: NodeValue?, default fallback: Double) -> Double {
        if let v = value?.floatValue, v.isFinite {
            return v
        }
        return fallback
    }
}

extension GeometryNodeEvaluator {
    private static func placementLimit() -> PolyCoreError {
        .geometryFailure(status: .limitExceeded, message: "Placement budget exceeded before allocation. Reduce point counts.", diagnostics: [])
    }

    /// Resolve against the incoming stream once so the inspector and evaluator
    /// agree, including when earlier realizations have removed some leaves.
    struct RealizationPlan {
        let range: Range<Int>
        let levels: Int
        let selection: [Bool]?
        let depths: [Double]?

        init(_ node: GeometryNode, _ sources: [GeometryInstanceSet], _ scene: GeometrySceneNodes) throws {
            let start = node.parameters["start"]?.intValue ?? 0
            let total = sources.reduce(0) { $0 + $1.placements.count }
            let amount = node.parameters["count"]?.intValue ?? (total - start)
            guard start >= 0, start <= total, amount >= 0, amount <= total - start else {
                throw PolyCoreError.invalidOperation("Realize Instances range exceeds the placement count.")
            }
            range = start..<(start + amount)
            levels = node.parameters["depth"]?.intValue ?? Int.max
            let fields = try node.fields.map { try scene.fields($0, copies: sources) }
            selection = fields?.selection
            depths = fields?.numbers("depth")
            if let depths {
                guard depths.allSatisfy({ (0...16_384).contains($0) && Int(exactly: $0) != nil }) else {
                    throw PolyCoreError.invalidOperation("Realization depth must be a whole number from 0 through 16384 for each copy.")
                }
            }
        }

        func consume(_ index: Int) -> Int {
            guard range.contains(index), selection?[index] != false else { return 0 }
            return depths.map { Int($0[index]) } ?? levels
        }
    }

    /// A node's start/count addresses the original flattened placement stream.
    /// Filter that stream by depth for the bounded mesh builder. A deeper path
    /// advances only under the selected range, retaining its already composed
    /// transform, color and ID. Subsequent realizations consume the remainder.
    private static func partition(_ sources: [GeometryInstanceSet], plan: RealizationPlan,
                                  budget: inout Int) throws -> (eligible: [GeometryInstanceSet], first: Int,
                                      count: Int, residual: [GeometryInstanceSet]) {
        var eligible = [GeometryInstanceSet](), residual = [GeometryInstanceSet]()
        var offset = 0, first = 0, count = 0
        let range = plan.range, levels = plan.levels
        for set in sources {
            let n = set.placements.count
            let lower = min(n, max(0, range.lowerBound - offset))
            let upper = min(n, max(0, range.upperBound - offset))
            offset += n
            let selected = upper - lower
            if selected == 0 { residual.append(set); continue }
            if plan.selection != nil || plan.depths != nil {
                // Group surviving placements by runs of equal remaining depth.
                // Never reorder them or split the realized mesh per selected row.
                var chosen = [RenderPlacement](), kept = [RenderPlacement]()
                var remaining = set.depth
                func flush() throws {
                    guard !kept.isEmpty else { return }
                    // An alternating partial depth on a huge nest can otherwise
                    // create a draw call and a bounds record per placement.
                    guard residual.count < 16_384 else {
                        throw PolyCoreError.invalidOperation("Too many separate nesting runs. Use a more uniform depth field.")
                    }
                    var piece = try GeometryInstanceSet(prototype: set.prototype, placements: kept)
                    piece.depth = remaining
                    residual.append(piece)
                    kept = []
                }
                guard n <= budget else { throw placementLimit() }
                budget -= n
                for (i, placement) in set.placements.enumerated() {
                    let index = offset - n + i
                    let depth = set.depth - plan.consume(index)
                    if depth <= 0 {
                        chosen.append(placement)
                    } else {
                        if remaining != depth {
                            try flush()
                            remaining = depth
                        }
                        kept.append(placement)
                    }
                }
                if kept.count == n {
                    var copy = set
                    copy.depth = remaining
                    residual.append(copy)
                } else {
                    try flush()
                }
                if !chosen.isEmpty {
                    count += chosen.count
                    eligible.append(chosen.count == n ? set :
                        try GeometryInstanceSet(prototype: set.prototype, placements: chosen))
                }
            } else if levels >= set.depth {
                eligible.append(set)
                first += lower
                count += selected
                if selected == n { continue }
                let kept = n - selected
                guard kept <= budget else { throw placementLimit() }
                budget -= kept
                var placements = set.placements
                placements.removeSubrange(lower..<upper)
                var keptSet = try GeometryInstanceSet(prototype: set.prototype, placements: placements)
                keptSet.depth = set.depth
                residual.append(keptSet)
            } else if selected == n {
                var reduced = set
                reduced.depth -= levels
                residual.append(reduced)
            } else {
                guard n <= budget else { throw placementLimit() }
                budget -= n
                for slice in [0..<lower, lower..<upper, upper..<n] where !slice.isEmpty {
                    var piece = try GeometryInstanceSet(prototype: set.prototype, placements: Array(set.placements[slice]))
                    piece.depth = slice.lowerBound == lower ? set.depth - levels : set.depth
                    residual.append(piece)
                }
            }
        }
        return (eligible, first, count, residual)
    }

    /// A single emitter can feed both inputs through different transforms or
    /// stores. Keep A's IDs and disambiguate only the repeated placements on B.
    private static func separateJoinedCopies(_ sets: inout [GeometryInstanceSet], firstB: Int,
                                             node: NodeID, budget: inout Int, flow: StoredValueFlow) throws {
        guard firstB > 0, firstB < sets.count else { return }
        var occupied = Set<UInt64>()
        var replacements = [UInt64: UInt64]()
        for (i, set) in sets.enumerated() {
            try Task.checkCancellation()
            for p in set.placements where !occupied.insert(p.stableID).inserted && i >= firstB {
                replacements[p.stableID] = p.stableID
            }
        }
        guard !replacements.isEmpty else { return }
        let namespace = RenderPlacement.namespace(node)
        for i in firstB..<sets.count {
            let set = sets[i]
            guard set.placements.contains(where: { replacements[$0.stableID] != nil }) else { continue }
            guard set.placements.count <= budget else { throw placementLimit() }
            budget -= set.placements.count
            var placements = set.placements
            for j in placements.indices {
                if j & 16383 == 0 { try Task.checkCancellation() }
                let p = placements[j]
                guard replacements[p.stableID] != nil else { continue }
                var seed = namespace
                var id = RenderPlacement.child(p.stableID, of: seed)
                while !occupied.insert(id).inserted {
                    seed &+= 1
                    id = RenderPlacement.child(p.stableID, of: seed)
                }
                replacements[p.stableID] = id
                placements[j] = p.replacing(matrix: p.localMatrix, id: id)
            }
            var updated = try GeometryInstanceSet(prototype: set.prototype, placements: placements)
            updated.depth = set.depth
            sets[i] = updated
        }
        flow.recordJoinedIDs(replacements, for: node)
    }

    private static func makePlacements(points: [EvaluatedPointInstance], instances: [GeometryInstanceSet],
                                       mesh: MeshHandle, fields: GeometryFieldResult?, seed: Int, align: Bool,
                                       minScale: Double?, maxScale: Double?, namespace: UInt64,
                                       budget: inout Int) throws -> [GeometryInstanceSet] {
        let selected = fields?.selection
        let scales = fields?.scale
        let rotations = fields?.vectors("rotation")
        let axes = fields?.vectors("axes")
        let colors = fields?.color
        let count = selected?.reduce(into: 0) { if $1 { $0 += 1 } } ?? points.count
        let multiplier = instances.reduce(mesh.vertexCount > 0 ? 1 : 0) { $0 + $1.placements.count }
        guard count > 0, multiplier > 0 else { return [] }
        guard count <= min(GeometryInstanceSet.limit, budget) / multiplier else { throw placementLimit() }
        budget -= count * multiplier
        var outer: [RenderPlacement] = []
        outer.reserveCapacity(count)
        let up = SIMD3<Double>(0,1,0)
        for (i, point) in points.enumerated() where selected?[i] != false {
            let id = RenderPlacement.child(point.stableID, of: namespace)
            var scale = point.scale
            if minScale != nil || maxScale != nil {
                var rng = SplitMix64(seed: id ^ UInt64(bitPattern: Int64(seed)))
                let lower = minScale ?? maxScale ?? 1
                scale = rng.nextDouble(in: lower...max(lower, maxScale ?? lower))
            }
            scale *= scales?[i] ?? 1
            let tilt = align ? shortestArcQuaternion(from: up, to: point.normal.normalized() ?? up) : .identity
            var rotation = align ? point.curve?.turn ?? tilt * Quatd(axis: up, angleRadians: point.rotationY)
                : tilt * Quatd(axis: up, angleRadians: point.rotationY)
            // Match a local Rotate Instances followed by a local Scale Instances.
            // Evaluate on the original points before selection or nested expansion.
            if let rotations { rotation = rotation * Quatd.fromEulerXYZDegrees(rotations[i]) }
            let transform = Transform(translation: point.position, rotation: rotation, scale: (axes?[i] ?? .one) * scale)
            try transform.validate()
            let color = colors.map { SIMD4<Float>($0[i]) } ?? .one
            outer.append(RenderPlacement(localMatrix: simd_float4x4(placement: transform.matrix),
                stableID: id, color: color * point.color))
        }
        var sets: [GeometryInstanceSet] = []
        if mesh.vertexCount > 0 { sets.append(try .init(prototype: mesh, placements: outer)) }
        for inner in instances {
            var paths: [RenderPlacement] = []
            paths.reserveCapacity(count * inner.placements.count)
            for parent in outer {
                for child in inner.placements {
                    paths.append(child.nested(in: parent))
                }
            }
            var nested = try GeometryInstanceSet(prototype: inner.prototype, placements: paths)
            nested.depth = inner.depth + 1
            sets.append(nested)
        }
        return sets
    }
}
