import Foundation
import PolyCore
import simd

extension VolumeBake {
    /// Gas as dense as this at a side is cut off there: a share of the usual densest gas of the bake.
    /// Chosen before it was tried on 30 new bakes. None of 18 in ordinary boxes went beyond 0.18, and all 6 from a cube in a box that is
    /// too narrow did. From a flat source 3 of 6 did: its smoke is so thin at the sides that no limit tells it from an ordinary plume.
    static let dense = 0.35

    /// Whether gas is dense at one of these sides for half a second on end. Decodes every frame, so keep the answer.
    public func staysAtEdge(openSides sides: Set<GasSettings.Side>) -> Bool {
        let wanted = max(1, Int((fps / 2).rounded(.up)))
        var held = 0
        for share in gasAtEdge(openSides: sides) {
            held = share > Self.dense ? held + 1 : 0
            if held >= wanted { return true }
        }
        return false
    }

    /// For each stored frame, the densest gas that touches one of these sides. 1 is as dense as the densest gas usually is: the middle
    /// value of all frames that hold any. A single frame would not do, because the last wisps of a fire are its own densest gas.
    /// Empty when a frame is damaged.
    func gasAtEdge(openSides sides: Set<GasSettings.Side>) -> [Double] {
        guard !sides.isEmpty else { return [Double](repeating: 0, count: frameCount) }
        let (x, y, z) = (Int(dimensions.x), Int(dimensions.y), Int(dimensions.z))
        var cells = [UInt32](repeating: 0, count: cellCount), edges: [Double] = [], peaks: [Double] = []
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
                look(.bottom, x, z) { $0 + x * y * $1 }
                look(.top, x, z) { $0 + x * (y - 1 + y * $1) }
                look(.back, x, y) { $0 + x * $1 }
                look(.front, x, y) { $0 + x * ($1 + y * (z - 1)) }
                return (most, edge)
            }
            edges.append(Double(Float16(bitPattern: found.edge)))
            if found.most > 0 { peaks.append(Double(Float16(bitPattern: found.most))) }
        }
        guard !peaks.isEmpty else { return edges }
        let usual = peaks.sorted()[peaks.count / 2]
        return edges.map { $0 / usual }
    }
}
