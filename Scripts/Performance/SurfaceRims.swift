import Foundation
import simd

// Only the classifier's input types are needed for this standalone measurement.
struct GPUSubmeshRange { let materialSlot: UInt32, indexOffset: Int, indexCount: Int }
struct PTVertex { let positionAndU: SIMD4<Float> }

print("fixture,triangles,median_ms")
for kind in ["cloth", "closed", "ribbons", "petals"] {
    let n = 224
    var vertices = [SIMD3<Float>](), indices = [UInt32]()
    for y in 0...n {
        for x in 0...n {
            let fold = sin(Float(x)/7 + Float(y)*0.012) * 0.012
            vertices.append([Float(x)*0.01, Float(y)*0.01, fold])
        }
    }
    for y in 0..<n {
        if kind == "ribbons" && y % 9 == 0 { continue }
        for x in 0..<n {
            if kind == "petals" && (x % 2 == 0 || y % 2 == 0) { continue }
            let i = UInt32(y*(n+1)+x), j = i + UInt32(n)+1
            indices.append(contentsOf: [i,i+1,j, j,i+1,j+1])
        }
    }
    if kind == "closed" { indices.append(contentsOf: Array(indices.reversed())) }
    var samples = [Double]()
    let ranges = [GPUSubmeshRange(materialSlot: 3, indexOffset: 0, indexCount: indices.count)]
    for _ in 0..<7 {
        let start = DispatchTime.now().uptimeNanoseconds
        let open = indices.withUnsafeBufferPointer { buffer in
            OpenSurfaces.slots(count: vertices.count, indices: buffer, submeshes: ranges) { vertices[$0] }
        }
        let elapsed = Double(DispatchTime.now().uptimeNanoseconds - start) / 1.0e6
        precondition(open == (kind == "closed" ? [] : [3]))
        samples.append(elapsed)
    }
    print(kind, indices.count/3, samples.sorted()[3], separator: ",")
}
