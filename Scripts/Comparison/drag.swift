// Invoked by drag.py, once per grid, gesture and evaluation path.
import Darwin
import Foundation
import PolyCore
import PolyGeometry
import PolyEvaluation
import simd

struct Gesture: Decodable {
    let n: Int
    let axis: Int
    let dense: Bool?
    let offsets: [Double]
    // Opt in to the cancellation probe. Normal timing runs still start cold.
    let cache_limit_bytes: Int?
}

func peakRSS() -> Int {
    var usage = rusage()
    precondition(getrusage(RUSAGE_SELF, &usage) == 0)
    return usage.ru_maxrss // bytes on Darwin
}

struct Sample: Encodable {
    let ms, edit_ms: Double
    let peak_bytes, cage_faces, vertices, faces: Int
    let mesh_hits, prefix_stages, display_hits, cache_bytes: Int?
    let mesh_evals, display_builds, transform_hits, mesh_bytes, display_bytes: Int?
    let probe: Double
}

struct Face: Encodable {
    let v: [Int]
    let uv: [SIMD2<Float>]
    let normal: SIMD3<Double>
}

struct Surface: Encodable {
    let positions: [SIMD3<Double>]
    let faces: [Face]

    init(_ mesh: MeshHandle) {
        let indices = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, $0) })
        positions = mesh.vertices.map { SIMD3(pgVec3d: $0.position) }
        let corners = mesh.corners
        faces = mesh.faces.map { f in
            let start = Int(f.cornerStart)
            let loop = corners[start..<(start + Int(f.cornerCount))]
            return Face(v: loop.map { indices[$0.vertexID]! }, uv: loop.map { [$0.uv.x, $0.uv.y] },
                        normal: mesh.faceNormal(faceID: f.id))
        }
    }
}

struct Report: Encodable {
    let setup_peak_bytes: Int
    let samples: [Sample]
    let repeat_hits, repeat_display_hits, repeat_mesh_evals, repeat_display_builds: Int?
    let committed_bytes, cancel_bytes, cancel_mesh_hits, cancel_display_hits: Int?
    let surface: Surface?
}

// Move a vertex on the center UV seam. Author split normals at the outer
// quarter boundaries so their local frames stay fixed through the slide.
func seamedPlane(_ n: Int) throws -> MeshHandle {
    var points = [SIMD3<Double>](), indices = [UInt32]()
    var uv = [SIMD2<Float>](), normals = [SIMD3<Float>]()
    for z in 0...n {
        for x in 0...n {
            points.append([1 + 2 * Double(x) / Double(n), 0, -1 + 2 * Double(z) / Double(n)])
            guard x < n, z < n else { continue }
            let i = z * (n + 1) + x, right = x >= n / 2
            let flat = (n/4 ..< 3*n/4).contains(x)
            for j in [i, i + n + 1, i + n + 2, i + 1] {
                indices.append(UInt32(j))
                uv.append([Float(j % (n + 1)) / Float(n) + (right ? 0.25 : 0), Float(j / (n + 1)) / Float(n)])
                normals.append(flat ? [0, 1, 0] : [right ? 0.6 : -0.6, 0.8, 0])
            }
        }
    }
    let grid = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: .init(repeating: 4, count: n*n),
                                           faceVertexIndices: indices, cornerUVs: uv, cornerNormals: normals).get().mesh
    let center = Set(grid.vertices.filter { $0.position.x == 2 }.map(\.id))
    let seam = grid.edges.filter { center.contains($0.v0) && center.contains($0.v1) }.map(\.id)
    precondition(seam.count == n)
    return try grid.setEdgeFlags(edgeIDs: seam, setFlags: UInt32(PG_EDGE_SEAM.rawValue)).get().mesh
}

// Fixed-width, little-endian arrays consumed by drag_blender.py. Keep one
// attribute at a time and never retain a series of evaluated surfaces.
func capture(_ mesh: MeshHandle, n: Int, at path: String) throws {
    let url = URL(fileURLWithPath: path)
    try Data().write(to: url)
    let file = try FileHandle(forWritingTo: url)
    defer { try? file.close() }
    func write<T>(_ values: [T]) throws {
        try values.withUnsafeBytes { try file.write(contentsOf: $0) }
    }
    precondition(mesh.cornerCount == 4 * mesh.faceCount)
    var xyz = [Double]()
    xyz.reserveCapacity(mesh.vertexCount * 3)
    for v in mesh.vertices {
        xyz.append(v.position.x); xyz.append(v.position.y); xyz.append(v.position.z)
    }
    try write(xyz)
    let seams = Set(mesh.edges.filter { $0.flags & UInt32(PG_EDGE_SEAM.rawValue) != 0 }.map(\.id))
    precondition(seams.count == 8 * n)
    var faceNormals = [Float]()
    faceNormals.reserveCapacity(mesh.faceCount * 3)
    for f in mesh.faces {
        precondition(f.cornerCount == 4 && Int(f.cornerStart) == faceNormals.count / 3 * 4)
        let normal = mesh.faceNormal(faceID: f.id)
        faceNormals.append(Float(normal.x)); faceNormals.append(Float(normal.y)); faceNormals.append(Float(normal.z))
    }
    try write(faceNormals)
    try write(mesh.corners.map { pg_mesh_vertex_index(mesh.rawRef, $0.vertexID) })
    try write(mesh.corners.map { UInt8(seams.contains($0.edgeID) ? 1 : 0) })
    try write(mesh.corners.map { SIMD2<Float>($0.uv.x, $0.uv.y) })
    var split = [Float]()
    split.reserveCapacity(mesh.cornerCount * 3)
    for c in mesh.corners {
        precondition(c.flags & UInt32(PG_CORNER_HAS_SPLIT_NORMAL.rawValue) != 0)
        split.append(c.splitNormal.x); split.append(c.splitNormal.y); split.append(c.splitNormal.z)
    }
    try write(split)
}

@main
struct Drag {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let input = try JSONDecoder().decode(Gesture.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let scenePath = args[2] == "scene"
        let dense = input.dense == true
        precondition((0...1).contains(input.axis))
        if dense {
            precondition([8, 32].contains(input.n) || (input.n == 128 && input.axis == 0))
        } else {
            precondition((4...64).contains(input.n))
        }
        let n = UInt32(input.n)
        let base = try dense ? seamedPlane(input.n) : MeshHandle.plane(segX: n, segZ: n)
            .applyTransform(Transform(translation: [2, 0, 0]).matrix).get().mesh
        let center = base.vertices.first { SIMD3<Double>(pgVec3d: $0.position) == [2, 0, 0] }!.id
        let modifiers: [ModifierSpec] = [
            .init(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false)),
            .init(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true)),
            .init(kind: .array(count: 2, offset: [8, 0, 0], rotationDegrees: .zero, scale: .one))
        ]
        var doc = DocumentSnapshot.makeEmpty()
        let obj = SceneObject(name: "Grid", collectionID: doc.rootCollectionID,
                              kind: .mesh(.init(meshID: base.meshID, modifiers: modifiers)))
        doc.objects[obj.id] = obj
        doc.objectOrder.append(obj.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        doc.meshes[base.meshID] = base
        let selection = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: [obj.id],
                                       activeObjectID: obj.id, selectedVertexIDs: [center], activeElementID: center)
        let history = TransactionHistory(initialSnapshot: doc, initialSelection: selection)
        let evaluator = SceneEvaluator(maxCacheBytes: input.cache_limit_bytes ?? SceneEvaluator.defaultMaxCacheBytes)
        let committed = scenePath && input.cache_limit_bytes != nil
            ? evaluator.evaluate(snapshot: doc, selection: selection).stats.estimatedCacheBytes : nil
        try history.beginPreview(label: "Drag").get()
        let setup = peakRSS()
        var samples = [Sample]()
        var last: MeshHandle?
        for offset in input.offsets {
            var delta = SIMD3<Double>.zero
            delta[input.axis] = offset
            let start = DispatchTime.now().uptimeNanoseconds
            _ = try MeshEditOperation.transform(.init(.move(delta), pivot: .zero)).preview(in: history)
            let snapshot = history.effectiveSnapshot
            let cage = snapshot.meshes[base.meshID]!
            let edited = DispatchTime.now().uptimeNanoseconds
            let mesh: MeshHandle
            var stats: EvaluationStats?
            if scenePath {
                let packet = evaluator.evaluate(snapshot: snapshot, quality: .viewport, selection: history.effectiveSelection,
                                                meshPreview: history.hasMeshPreview)
                guard !packet.hasBlockingErrors, let instance = packet.instances.first,
                      !instance.hasInvalidModifier, !instance.usedReducedViewportLevel,
                      instance.editCageContentKey != nil, let evaluated = packet.meshes[instance.contentKey] else {
                    fatalError("Missing edit cage or invalid scene: \(packet.diagnostics)")
                }
                mesh = evaluated.meshHandle
                stats = packet.stats
            } else {
                let result = ModifierStackEvaluator.evaluate(baseMesh: cage, modifiers: modifiers, quality: .viewport)
                guard result.isValid, !result.usedViewportReducedLevel else { fatalError("\(result.allDiagnostics)") }
                mesh = result.mesh
            }
            let end = DispatchTime.now().uptimeNanoseconds
            let peak = peakRSS()
            // Outside the timer, check that the evaluated surface actually follows the drag.
            let origin = SIMD3<Double>(2, 0, 0)
            var distance = Double.infinity, probe = 0.0
            for v in mesh.vertices {
                let p = SIMD3<Double>(pgVec3d: v.position)
                let d = simd_distance_squared(p, origin)
                if d < distance { distance = d; probe = p[input.axis] - origin[input.axis] }
            }
            samples.append(Sample(ms: Double(end - start) / 1e6, edit_ms: Double(edited - start) / 1e6,
                                  peak_bytes: peak, cage_faces: cage.faceCount, vertices: mesh.vertexCount, faces: mesh.faceCount,
                                  mesh_hits: stats?.meshCacheHits, prefix_stages: stats?.reusedModifierStages,
                                  display_hits: stats?.displayCacheHits, cache_bytes: stats?.estimatedCacheBytes,
                                  mesh_evals: stats?.meshEvaluations, display_builds: stats?.displayTriangulations,
                                  transform_hits: stats?.transformCacheHits, mesh_bytes: stats?.allocatedMeshBytes,
                                  display_bytes: stats?.allocatedDisplayBytes, probe: probe))
            if samples.count == input.offsets.count { last = mesh }
        }
        // Identical input is a positive control for the real scene cache, never a warm drag sample.
        let control = scenePath ? evaluator.evaluate(snapshot: history.effectiveSnapshot, selection: history.effectiveSelection,
                                                   meshPreview: history.hasMeshPreview).stats : nil
        history.cancelPreview()
        let cancel = committed == nil ? nil : evaluator.evaluate(snapshot: history.effectiveSnapshot,
                                                                 selection: history.effectiveSelection).stats
        if dense { try capture(last!, n: input.n, at: args[3] + ".bin") }
        let report = Report(setup_peak_bytes: setup, samples: samples, repeat_hits: control?.meshCacheHits,
                            repeat_display_hits: control?.displayCacheHits, repeat_mesh_evals: control?.meshEvaluations,
                            repeat_display_builds: control?.displayTriangulations,
                            committed_bytes: committed, cancel_bytes: cancel?.estimatedCacheBytes,
                            cancel_mesh_hits: cancel?.meshCacheHits, cancel_display_hits: cancel?.displayCacheHits,
                            surface: dense ? nil : Surface(last!))
        try JSONEncoder().encode(report).write(to: URL(fileURLWithPath: args[3]))
    }
}
