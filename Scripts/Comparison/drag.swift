// Invoked by drag.py, once per grid, gesture and evaluation path.
import Darwin
import Foundation
import PolyCore
import PolyEvaluation
import simd

struct Gesture: Decodable {
    let n: Int
    let axis: Int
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
    let repeat_hits: Int?
    let committed_bytes, cancel_bytes, cancel_mesh_hits, cancel_display_hits: Int?
    let surface: Surface
}

@main
struct Drag {
    @MainActor static func main() throws {
        let args = CommandLine.arguments
        let input = try JSONDecoder().decode(Gesture.self, from: Data(contentsOf: URL(fileURLWithPath: args[1])))
        let scenePath = args[2] == "scene"
        let n = UInt32(input.n)
        let plane = MeshHandle.plane(segX: n, segZ: n)
        let base = try plane.applyTransform(Transform(translation: [2, 0, 0]).matrix).get().mesh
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
                                  display_hits: stats?.displayCacheHits, cache_bytes: stats?.estimatedCacheBytes, probe: probe))
            if samples.count == input.offsets.count { last = mesh }
        }
        // Identical input is a positive control for the real scene cache, never a warm drag sample.
        let hits = scenePath ? evaluator.evaluate(snapshot: history.effectiveSnapshot, selection: history.effectiveSelection,
                                                   meshPreview: history.hasMeshPreview).stats.meshCacheHits : nil
        history.cancelPreview()
        let cancel = committed == nil ? nil : evaluator.evaluate(snapshot: history.effectiveSnapshot,
                                                                 selection: history.effectiveSelection).stats
        let report = Report(setup_peak_bytes: setup, samples: samples, repeat_hits: hits,
                            committed_bytes: committed, cancel_bytes: cancel?.estimatedCacheBytes,
                            cancel_mesh_hits: cancel?.meshCacheHits, cancel_display_hits: cancel?.displayCacheHits,
                            surface: Surface(last!))
        try JSONEncoder().encode(report).write(to: URL(fileURLWithPath: args[3]))
    }
}
