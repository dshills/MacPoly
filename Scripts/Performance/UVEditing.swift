import Foundation
import simd
import PolyCore

// CPU time of the work behind one step on the UV canvas, on a flat grid of 50,176 quads in one piece.
let side: UInt32 = 224
let plane = MeshHandle.plane(width: 1, depth: 1, segX: side, segZ: side)
var flat = plane.corners.map { SIMD2($0.uv.x, $0.uv.y) }
for i in flat.indices { flat[i].x += sin(flat[i].y * 20) * 0.02 }
let bent = try plane.replacingActiveUVs(flat)
let layout = try UVLayout(bent)

func cpu() -> Double {
    var t = timespec()
    clock_gettime(CLOCK_PROCESS_CPUTIME_ID, &t)
    return Double(t.tv_sec) * 1e3 + Double(t.tv_nsec) / 1e6
}
func measure(_ name: String, _ count: Int, _ body: (Int) throws -> Void) rethrows {
    var times = [Double]()
    for i in 0..<count {
        let start = cpu()
        try body(i)
        times.append(cpu() - start)
    }
    times.sort()
    print(String(format: "%@ median %.2f ms, p95 %.2f ms", name, times[count / 2], times[min(count - 1, count * 95 / 100)]))
}

print("\(bent.faceCount) faces, \(layout.points.count) points")
let all = [Bool](repeating: true, count: layout.points.count)
let snap = UVSnap(target: .grid, step: 1 / 64, reach: 0.02, radians: 0.1, scale: 0.1)
for kind in [UVDrag.Kind.move, .turn, .scale] {
    let drag = UVDrag(kind, points: layout.points, marks: all, start: SIMD2(0.7, 0.7), axis: nil)!
    measure("Drag \(kind), everything selected.", 200) { i in _ = drag.places(at: SIMD2<Float>(0.7 + Float(i) * 0.001, 0.72), snap: snap) }
}
var half = all
for i in half.indices { half[i] = layout.points[i].x < 0.5 }
let points = UVDrag(.move, points: layout.points, marks: half, start: SIMD2(0.4, 0.4), axis: nil)!
let near = UVSnap(target: .points, step: 1 / 64, reach: 0.02, radians: 0.1, scale: 0.1)
measure("Drag move, half selected, snap to points.", 200) { i in _ = points.places(at: SIMD2<Float>(0.4 + Float(i) * 0.0005, 0.41), snap: near) }

var brushed = layout.points
let kept = layout.points.indices.map { layout.isBorder($0) }
for radius in [Float(0.05), 0.15] {
    measure("Relax brush, radius \(radius).", 200) { i in
        brushed = layout.relaxing(brushed, at: SIMD2<Float>(0.2 + Float(i) * 0.003, 0.5), radius: radius, strength: 0.5, kept: kept)
    }
}
measure("3D preview mesh, in the background.", 60) { i in _ = try! layout.mesh(withPoints: brushed) }
measure("Overlap analysis after an edit.", 20) { _ in _ = try! layout.mesh.uvAnalyze().get() }
measure("Reading the map after an edit.", 20) { _ in _ = try! UVLayout(layout.mesh) }
measure("Stretch colors.", 60) { _ in _ = layout.stretch(.angle) }

func corner(_ u: Float, _ v: Float) -> UInt32 { UInt32(layout.points.indices.min { simd_distance(layout.points[$0], SIMD2(u, v)) < simd_distance(layout.points[$1], SIMD2(u, v)) }!) }
let pins = [corner(0, 0), corner(1, 1)]
var movable = all
for p in pins { movable[Int(p)] = false }
let solver = try UVSolver(layout, movable: movable, scales: true)
measure("Live Unfold, one step in the background.", 100) { i in
    try! solver.move(pins, to: [layout.points[Int(pins[0])], layout.points[Int(pins[1])] + SIMD2<Float>(Float(i) * 0.002, 0)])
    _ = try! solver.step(rounds: 2, inner: 12)
    _ = solver.points(guarded: false)
}
