import Foundation
import simd
import PolyCore

typealias V = SIMD3<Double>
typealias P = SIMD2<Double>
let tau = 2.0 * Double.pi

// Counterclockwise contours in XY, progressing from -Z to +Z.
func loft(_ rings:[[V]], smooth:Bool = false) throws -> MeshHandle {
    let n = rings[0].count
    var counts = [UInt32(n)]
    var indices = Array((0..<UInt32(n)).reversed())
    for j in 1..<rings.count {
        precondition(rings[j].count == n)
        for i in 0..<n {
            let a = (j-1)*n+i, b = (j-1)*n+(i+1)%n
            counts.append(4)
            indices += [a,b,b+n,a+n].map(UInt32.init)
        }
    }
    counts.append(UInt32(n))
    indices += (0..<n).map { UInt32(n*(rings.count-1)+$0) }
    let m = try MeshHandle.buildFromRaw(positions:rings.flatMap{$0},faceCornerCounts:counts,
                                        faceVertexIndices:indices).get().mesh
    return smooth ? try m.setFaceAttributes(faceIDs:m.faces.map(\.id),smooth:true).get().mesh : m
}

func disk(_ r:Double, _ length:Double, _ bevel:Double, _ sides:Int = 96) throws -> MeshHandle {
    let d = length/2, b = min(min(bevel,d*0.8),r*0.8)
    let path = b == 0 ? [P(r,-d),P(r,d)] : [P(r-b,-d),P(r,-d+b),P(r,d-b),P(r-b,d)]
    return try loft(path.map { p in
        (0..<sides).map { i in
            let a = tau*Double(i)/Double(sides)
            return V(cos(a)*p.x,sin(a)*p.x,p.y)
        }
    })
}
