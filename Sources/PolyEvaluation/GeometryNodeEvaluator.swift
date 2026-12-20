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

    public init(position: SIMD3<Double>, normal: SIMD3<Double>, rotationY: Double, scale: Double) {
        self.position = position
        self.normal = normal
        self.rotationY = rotationY
        self.scale = scale
    }
}

public struct GeometryGraphEvaluationResult: Sendable {
    public let mesh: MeshHandle
    public let distributedPoints: [EvaluatedPointInstance]
    public let placementHashHex: String
    public let diagnostics: [DiagnosticItem]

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
            return digest.map { String(format: "%02x", $0) }.joined()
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
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    /// Evaluates a procedural `GeometryNodeGraph` DAG against `inputMesh`.
    public static func evaluate(
        graph: GeometryNodeGraph,
        inputMesh: MeshHandle,
        maxTriangles: Int = MeshBudget.triangles
    ) -> Result<GeometryGraphEvaluationResult, PolyCoreError> {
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
        for link in graph.links {
            incomingByNode[link.toNodeID, default: []].append(link)
        }

        var meshOutputs: [NodeID: MeshHandle] = [:]
        var pointOutputs: [NodeID: [EvaluatedPointInstance]] = [:]
        var diagnostics: [DiagnosticItem] = []
        var latestDistributedPoints: [EvaluatedPointInstance] = []
        var finalMesh: MeshHandle?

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

        for nodeID in order {
            guard let node = nodeByID[nodeID] else { continue }

            switch node.kind {
            case .groupInput:
                meshOutputs[nodeID] = inputMesh

            case .primitiveCube:
                let size = extractCubeSize(from: node.parameters)
                meshOutputs[nodeID] = MeshHandle.cube(size: size)

            case .primitiveSphere:
                let radius = max(1e-5, finiteFloat(node.parameters["radius"], default: 1.0))
                let segments = max(3, min(256, node.parameters["segments"]?.intValue ?? 24))
                let rings = max(3, min(128, node.parameters["rings"]?.intValue ?? max(8, segments / 2)))
                meshOutputs[nodeID] = MeshHandle.uvSphere(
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
                meshOutputs[nodeID] = MeshHandle.cone(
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
                meshOutputs[nodeID] = MeshHandle.cylinder(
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
                let count = max(1, min(2000, requestedCount))
                let minScale = max(1e-4, finiteFloat(node.parameters["minScale"], default: 0.85))
                let maxScale = max(minScale, finiteFloat(node.parameters["maxScale"], default: 1.15))
                let points = distributePointsOnFaces(
                    mesh: source,
                    seed: seed,
                    count: count,
                    minScale: minScale,
                    maxScale: maxScale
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

                switch instantiateOnPoints(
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

            case .joinGeometry:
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
                let nonEmpty = meshesToJoin.filter { $0.faceCount > 0 && $0.vertexCount > 0 }
                if nonEmpty.isEmpty {
                    meshOutputs[nodeID] = MeshHandle.empty()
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
                    switch source.setFaceAttributes(faceIDs: faceIDs, smooth: nil, materialSlot: UInt32(slot)) {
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
                meshOutputs[nodeID] = MeshHandle.plane(width: width, depth: depth, segX: segX, segZ: segZ)

            case .primitiveTorus:
                let majorR = max(0.05, node.parameters["majorRadius"]?.floatValue ?? 1.0)
                let minorR = max(0.01, node.parameters["minorRadius"]?.floatValue ?? 0.25)
                let majS = UInt32(max(6, min(64, node.parameters["majorSegments"]?.intValue ?? 24)))
                let minS = UInt32(max(4, min(32, node.parameters["minorSegments"]?.intValue ?? 12)))
                meshOutputs[nodeID] = MeshHandle.torus(majorRadius: majorR, minorRadius: minorR, majorSegments: majS, minorSegments: minS)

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
                    meshOutputs[nodeID] = splineMesh
                } else {
                    meshOutputs[nodeID] = inputMesh
                }

            case .extrudeMesh:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let dist = node.parameters["distance"]?.floatValue ?? 0.2
                switch source.pokeFaces(faceIDs: nil, offset: dist) {
                case .success(let out): meshOutputs[nodeID] = out
                case .failure: meshOutputs[nodeID] = source
                }

            case .mergeByDistance:
                let source = resolveInputMesh(for: nodeID, socketNames: ["Geometry"]) ?? inputMesh
                let dist = max(1e-6, node.parameters["distance"]?.floatValue ?? 0.01)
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
            }
        }

        let resolvedMesh: MeshHandle
        if let fm = finalMesh {
            resolvedMesh = fm
        } else if let lastGeoNode = order.reversed().first(where: { meshOutputs[$0] != nil }),
                  let m = meshOutputs[lastGeoNode] {
            resolvedMesh = m
        } else {
            resolvedMesh = inputMesh
        }

        let placementHashHex = computePlacementHashHex(points: latestDistributedPoints)
        return .success(GeometryGraphEvaluationResult(
            mesh: resolvedMesh,
            distributedPoints: latestDistributedPoints,
            placementHashHex: placementHashHex,
            diagnostics: diagnostics
        ))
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

        func feedDouble(_ d: Double) {
            let norm = (d == 0.0) ? 0.0 : d
            var bits = norm.bitPattern.littleEndian
            withUnsafeBytes(of: &bits) { hasher.update(bufferPointer: $0) }
        }

        for pt in points {
            feedDouble(pt.position.x)
            feedDouble(pt.position.y)
            feedDouble(pt.position.z)
            feedDouble(pt.normal.x)
            feedDouble(pt.normal.y)
            feedDouble(pt.normal.z)
            feedDouble(pt.rotationY)
            feedDouble(pt.scale)
        }
        let digest = hasher.finalize()
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: - 3D fBM Noise Vertex Displacement

    private static func applyPositionNoise(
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
        var vertexIDToIndex: [UInt64: Int] = [:]
        vertexIDToIndex.reserveCapacity(vCount)
        for i in 0..<vCount {
            let v = baseVerts[i]
            positions[i] = SIMD3<Double>(pgVec3d: v.position)
            vertexIDToIndex[v.id] = i
        }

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
                let vi = vertexIDToIndex[corner.vertexID] ?? 0
                faceVertexIndices.append(UInt32(vi))
                normalAccum[vi] += weightedN
                cornerUVs.append(SIMD2<Float>(corner.uv.x, corner.uv.y))
                if (corner.flags & PG_CORNER_UNMAPPED_UV.rawValue) == 0 {
                    hasAnyMappedUV = true
                }
            }
        }

        let seedU64 = UInt64(bitPattern: Int64(seed))
        var displacedPositions = [SIMD3<Double>](repeating: .zero, count: vCount)
        for i in 0..<vCount {
            let pos = positions[i]
            let n = normalAccum[i].normalized() ?? pos.normalized() ?? SIMD3<Double>(0, 1, 0)
            let fbm = fbmNoise3D(pos * scale, seed: seedU64, octaves: detail) // in [-1, 1]
            let displaced = pos + n * (fbm * amplitude)
            displacedPositions[i] = displaced.isFinite ? displaced : pos
        }

        return buildValidatedMesh(
            id: MeshID(),
            positions: displacedPositions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: hasAnyMappedUV ? cornerUVs : nil,
            faceMaterialSlots: faceMaterialSlots,
            smoothFaceIndices: smoothFaceIndices
        )
    }

    private static func hash3D(_ ix: Int64, _ iy: Int64, _ iz: Int64, seed: UInt64) -> Double {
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
        let ix = Int64(fx)
        let iy = Int64(fy)
        let iz = Int64(fz)

        let tx = p.x - fx
        let ty = p.y - fy
        let tz = p.z - fz

        // Quintic smoothstep for C2 smooth surface displacement
        let ux = tx * tx * tx * (tx * (tx * 6.0 - 15.0) + 10.0)
        let uy = ty * ty * ty * (ty * (ty * 6.0 - 15.0) + 10.0)
        let uz = tz * tz * tz * (tz * (tz * 6.0 - 15.0) + 10.0)

        let c000 = hash3D(ix,     iy,     iz,     seed: seed)
        let c100 = hash3D(ix + 1, iy,     iz,     seed: seed)
        let c010 = hash3D(ix,     iy + 1, iz,     seed: seed)
        let c110 = hash3D(ix + 1, iy + 1, iz,     seed: seed)
        let c001 = hash3D(ix,     iy,     iz + 1, seed: seed)
        let c101 = hash3D(ix + 1, iy,     iz + 1, seed: seed)
        let c011 = hash3D(ix,     iy + 1, iz + 1, seed: seed)
        let c111 = hash3D(ix + 1, iy + 1, iz + 1, seed: seed)

        let x00 = c000 + (c100 - c000) * ux
        let x10 = c010 + (c110 - c010) * ux
        let x01 = c001 + (c101 - c001) * ux
        let x11 = c011 + (c111 - c011) * ux

        let y0 = x00 + (x10 - x00) * uy
        let y1 = x01 + (x11 - x01) * uy
        return y0 + (y1 - y0) * uz
    }

    private static func fbmNoise3D(_ p: SIMD3<Double>, seed: UInt64, octaves: Int) -> Double {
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
        let cumulativeArea: Double
    }

    private static func distributePointsOnFaces(
        mesh: MeshHandle,
        seed: Int,
        count: Int,
        minScale: Double,
        maxScale: Double
    ) -> [EvaluatedPointInstance] {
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

        for face in faces {
            let cnt = Int(face.cornerCount)
            guard cnt >= 3 else { continue }
            let start = Int(face.cornerStart)
            let end = min(corners.count, start + cnt)
            guard end - start >= 3 else { continue }

            guard let p0 = posByVertexID[corners[start].vertexID] else { continue }
            for k in 1..<(end - start - 1) {
                guard let p1 = posByVertexID[corners[start + k].vertexID],
                      let p2 = posByVertexID[corners[start + k + 1].vertexID] else { continue }
                let cross = simd_cross(p1 - p0, p2 - p0)
                let len = simd_length(cross)
                let area = 0.5 * len
                guard area.isFinite && area > 1e-15 else { continue }
                let normal = cross / len
                cumulative += area
                triangles.append(SampleTriangle(
                    p0: p0,
                    p1: p1,
                    p2: p2,
                    normal: normal,
                    cumulativeArea: cumulative
                ))
            }
        }

        guard !triangles.isEmpty && cumulative > 0.0 else { return [] }

        var rng = SplitMix64(seed: UInt64(bitPattern: Int64(seed)))
        var result: [EvaluatedPointInstance] = []
        result.reserveCapacity(count)

        for _ in 0..<count {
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
            result.append(EvaluatedPointInstance(
                position: position,
                normal: tri.normal,
                rotationY: rotationY,
                scale: scale
            ))
        }

        return result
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
            id: MeshID(),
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

    private static func buildValidatedMesh(
        id: MeshID,
        positions: [SIMD3<Double>],
        faceCornerCounts: [UInt32],
        faceVertexIndices: [UInt32],
        cornerUVs: [SIMD2<Float>]?,
        faceMaterialSlots: [UInt32],
        smoothFaceIndices: [Int]
    ) -> Result<MeshHandle, PolyCoreError> {
        let primary = MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCornerCounts,
            faceVertexIndices: faceVertexIndices,
            cornerUVs: cornerUVs,
            cornerNormals: nil,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: false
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
                allowReadOnlyFallback: false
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
