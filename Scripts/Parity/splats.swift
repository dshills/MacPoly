import Foundation
import PolyCore
import PolyExchange
import simd

let source = try SplatImport.source(URL(fileURLWithPath: CommandLine.arguments[1]))
let cloud = try source.cloud()
let meta = cloud.info
let count = min(meta.count, 257)
var rows = [[Float]]()
for j in 0..<count {
    let index = j * (meta.count - 1) / max(1, count - 1)
    let p = cloud.sample(index)!
    var row = [Float(index)]
    func vector(_ v: SIMD3<Float>) { row += [v.x, v.y, v.z] }
    // MacPoly +Y up to Blender +Z up. Transform the Gaussian's axes
    // along with its center. The scale remains in the Gaussian's frame.
    vector([p.center.x, -p.center.z, p.center.y])
    vector(p.sigma)
    vector(p.dc)
    row.append(p.opacity)
    let q = simd_quatf(angle: .pi / 2, axis: [1,0,0]) * p.rotation
    row.append(q.real)
    vector(q.imag)
    if meta.degree != 0 {
        vector(cloud.coefficient(1, at: index)!)
        vector(-cloud.coefficient(0, at: index)!)
        vector(cloud.coefficient(2, at: index)!)
    }
    rows.append(row)
}
let report: [String: Any] = ["version": meta.version, "count": meta.count, "degree": meta.degree, "rows": rows]
try JSONSerialization.data(withJSONObject: report, options: .sortedKeys)
    .write(to: URL(fileURLWithPath: CommandLine.arguments[2]))
