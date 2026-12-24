import Foundation
import PolyCore
import simd

extension VolumeBake {
    /// For each stored frame, the densest gas that touches an open side, as a share of the densest gas anywhere in it, from 0 to 1.
    /// The bottom is left out, since the box keeps its floor when it grows. Decodes every frame, so keep the result. Empty when a frame is damaged.
    public func gasAtEdge(openSides: Set<GasSettings.Side>) -> [Double] {
        let sides = openSides.subtracting([.bottom])
        guard !sides.isEmpty else { return [Double](repeating: 0, count: frameCount) }
        let (x, y, z) = (Int(dimensions.x), Int(dimensions.y), Int(dimensions.z))
        var cells = [UInt32](repeating: 0, count: cellCount), shares: [Double] = []
        shares.reserveCapacity(frameCount)
        for frame in 0..<frameCount {
            guard (try? cells.withUnsafeMutableBytes({ try decode(frame: frame, into: $0) })) != nil else { return [] }
            let found = cells.withUnsafeBufferPointer { cells -> (most: UInt16, edge: UInt16) in
                // Positive half floats sort like whole numbers. Infinity, NaN and anything below zero are damage and count as nothing.
                func gas(_ at: Int) -> UInt16 {
                    let bits = UInt16(truncatingIfNeeded: UInt32(littleEndian: cells[at]))
                    return bits < 0x7c00 ? bits : 0
                }
                var most: UInt16 = 0, edge: UInt16 = 0
                for at in cells.indices { most = max(most, gas(at)) }
                guard most > 0 else { return (0, 0) }
                func look(_ side: GasSettings.Side, _ a: Int, _ b: Int, _ place: (Int, Int) -> Int) {
                    guard sides.contains(side) else { return }
                    for j in 0..<b { for i in 0..<a { edge = max(edge, gas(place(i, j))) } }
                }
                look(.left, y, z) { x * ($0 + y * $1) }
                look(.right, y, z) { x - 1 + x * ($0 + y * $1) }
                look(.top, x, z) { $0 + x * (y - 1 + y * $1) }
                look(.back, x, y) { $0 + x * $1 }
                look(.front, x, y) { $0 + x * ($1 + y * (z - 1)) }
                return (most, edge)
            }
            shares.append(found.most > 0 ? Double(Float16(bitPattern: found.edge)) / Double(Float16(bitPattern: found.most)) : 0)
        }
        return shares
    }
}
