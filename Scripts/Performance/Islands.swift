import Foundation
import simd
import CoreGraphics
import PolyCore

// Two 32 x 32 quad UV islands on one contiguous piece of geometry.
let plane = MeshHandle.plane(width: 2, depth: 1, segX: 64, segZ: 32)
var uv = plane.uvCoordinates()!
var targets = [SIMD2<Float>]()
var expected = Set<UInt64>()
var expectedCorners = Set<UInt64>()
for f in plane.faces {
    let start = Int(f.cornerStart)
    let center = uv[start..<(start+4)].reduce(.zero, +) / 4
    if center.x < 0.5 {
        targets.append(center)
        expected.insert(f.id)
        for i in start..<(start+4) { expectedCorners.insert(plane.corners[i].id) }
    } else {
        for i in start..<(start+4) { uv[i].x += 1 }
    }
}
let mesh = try plane.replacingUVLayer(plane.activeUVLayerID, coordinates: uv)
precondition(targets.count == 1024)
let islandCount = try mesh.uvGetIslands().get().count
precondition(islandCount == 2)

#if BASELINE
// Reproduce the UV canvas face scan at known centroids. Skip drawing, event
// routing, path allocation outside the candidate bounds and scene updates.
func pick(_ point: SIMD2<Float>) -> (UInt64, [UInt64]) {
    let corners = mesh.corners
    for face in mesh.faces {
        let start = Int(face.cornerStart), end = start + Int(face.cornerCount)
        var lo = SIMD2<Float>(repeating: .infinity), hi = -lo
        for i in start..<end {
            let p = SIMD2(corners[i].uv.x, corners[i].uv.y)
            lo = simd_min(lo, p)
            hi = simd_max(hi, p)
        }
        guard lo.x <= point.x, lo.y <= point.y, hi.x >= point.x, hi.y >= point.y else { continue }
        let path = CGMutablePath()
        for i in start..<end {
            let p = CGPoint(x: CGFloat(corners[i].uv.x), y: CGFloat(corners[i].uv.y))
            if i == start { path.move(to: p) } else { path.addLine(to: p) }
        }
        path.closeSubpath()
        if path.contains(CGPoint(x: CGFloat(point.x), y: CGFloat(point.y))) {
            return (face.id, corners[start..<end].map(\.id))
        }
    }
    fatalError("No face at centroid")
}

#endif

var times = [Double]()
for run in -1..<9 {
    let start = DispatchTime.now().uptimeNanoseconds
    #if BASELINE
    var faces = Set<UInt64>(), corners = Set<UInt64>()
    for target in targets {
        let (face, ids) = pick(target)
        faces.insert(face)
        corners.formUnion(ids)
    }
    let picks = targets.count
    #else
    let result = try mesh.uvPick(at: targets[0], mode: .island, radius: 0)!
    let faces = result.faces, corners = result.corners
    let picks = 1
    #endif
    let ms = Double(DispatchTime.now().uptimeNanoseconds - start) / 1e6
    precondition(faces == expected && corners == expectedCorners)
    if run == 0 { print("picks", picks, "matched faces", faces.count, "corners", corners.count) }
    if run >= 0 { times.append(ms) }
}
print("median selection CPU ms", times.sorted()[4])
