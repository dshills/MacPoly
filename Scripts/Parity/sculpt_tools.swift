// CPU time of one dab, its preview and the edits of the sculpt tools, away from display and tablet.
import Foundation
import simd
import PolyCore
import PolyStorage

@main struct SculptToolsProbe {
    static func ms<T>(_ work: () throws -> T) rethrows -> (T, Double) {
        // Time on this thread, so that other programs do not count. Sculpting uses no other thread.
        let start = clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID)
        let result = try work()
        return (result, Double(clock_gettime_nsec_np(CLOCK_THREAD_CPUTIME_ID) - start) / 1e6)
    }

    static func main() throws {
        setvbuf(stdout, nil, _IOLBF, 0)
        let doc = try PackageReader().read(at: URL(fileURLWithPath: CommandLine.arguments[1])).snapshot
        guard let (id, sculpt) = doc.sculpts.first, let cage = doc.meshes[id] else { throw PolyCoreError.invalidOperation("Expected a sculpt.") }
        let dense = try sculpt.activeMesh.commitTriangulate().get().mesh
        print("asset \(sculpt.activeMesh.faceCount) faces in levels, \(dense.faceCount) triangles")
        let surfaces: [(String, SculptStroke.Surface)] = [("levels", .levels(sculpt, cage: cage)), ("triangles", .mesh(dense))]
        var cases = SculptBrushKind.allCases.map { ($0.rawValue, MultiresBrush(kind: $0, radius: 0.19, strength: 0.1, symmetryX: true)) }
        for placement in [SculptStamp.Placement.upright, .rolled] {
            cases.append(("draw+stamp " + placement.rawValue, MultiresBrush(kind: .draw, radius: 0.19, strength: 0.1, symmetryX: true,
                options: SculptBrushOptions(stamp: SculptStamp(pattern: .scales, placement: placement)))))
        }
        cases.append(("draw+protect all", MultiresBrush(kind: .draw, radius: 0.19, strength: 0.1, symmetryX: true, options: SculptBrushOptions(autoMask: .all))))
        for (surfaceName, surface) in surfaces {
            for (name, brush) in cases {
                let (stroke, begin) = try ms { try SculptStroke(surface, brush: brush, seed: 1) }
                var dabs: [Double] = [], previews: [Double] = [], last = SIMD3<Double>(0, 0.04, 1.053)
                for k in 0..<100 {
                    let angle = Double(k) * .pi / 50, p = SIMD3(0.08 * sin(angle), 0.04 * cos(angle), 1.053)
                    let sample = SculptSample(position: p, normal: SIMD3(0, 0, 1), pressure: 0.8, delta: p - last)
                    last = p
                    dabs.append(try ms { try stroke.dab(sample, view: SIMD3(0, 0, -1)) }.1)
                    if k % 4 == 0 { previews.append(try ms { try stroke.snapshot() }.1) }
                }
                let (result, end) = ms { Result { try stroke.finish() } }
                var note = ""
                if case .failure(let error) = result { note = " REFUSED: \(error.localizedDescription.prefix(80))" }
                func p95(_ v: [Double]) -> Double { v.sorted()[Int(Double(v.count - 1) * 0.95)] }
                print(String(format: "%@ %@ begin %.2f dab p95 %.2f max %.2f preview p95 %.2f finish %.1f ms", surfaceName,
                             name.padding(toLength: 20, withPad: " ", startingAt: 0), begin, p95(dabs), dabs.max()!, p95(previews), end) + note)
            }
        }
        let marked = try dense.settingFaceSetValues((0..<dense.faceCount).map { $0 % 10 == 0 ? 2 << 8 : 0 })
        let summary = DocumentSnapshot(rootCollectionID: doc.rootCollectionID, collections: doc.collections, meshes: [marked.meshID: marked])
        let hidden = try summary.sculptSurface(marked.meshID).editing(.hide(2))
        if case .replaceMesh(_, let mesh, _, _) = hidden {
            var view = try mesh.hidingSculptedFaces()
            let build = try (0..<5).map { _ in try ms { try mesh.hidingSculptedFaces() }.1 }.sorted()[2]
            let stroke = try SculptStroke(.mesh(mesh), brush: MultiresBrush(kind: .draw, radius: 0.19, strength: 0.1))
            let follow = try (0..<40).map { _ in
                try stroke.dab(SculptSample(position: SIMD3(0, 0.04, 1.053), normal: SIMD3(0, 0, 1), pressure: 0.8), view: SIMD3(0, 0, -1))
                let now = try stroke.snapshot()
                return try ms { view = try now.hidingSculptedFaces(after: view) }.1
            }.sorted()
            print(String(format: "triangles with hidden faces: view built in %.1f ms, followed per preview p95 %.2f ms", build, follow[37]))
        }
        print(String(format: "list of face sets: %.1f ms", try ms { try summary.sculptSurface(marked.meshID).faceSets }.1))
    }
}
