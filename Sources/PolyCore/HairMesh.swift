import Foundation
import simd

/// Shaped locks: closed, tapered forms with a ridge, over a cap that hides the scalp.
struct HairMesh {
    var points: [SIMD3<Double>] = [], faces: [[Int]] = [], uvs: [SIMD2<Float>] = []
    /// Of each face: 0 is hair and 1 the band.
    var slots: [UInt32] = []

    private mutating func add(_ point: SIMD3<Double>) -> Int { points.append(point); return points.count - 1 }
    private mutating func face(_ corners: [Int], _ marks: [SIMD2<Float>], slot: UInt32 = 0) {
        // A quad that is twisted becomes two triangles.
        if corners.count == 4 {
            let p = corners.map { points[$0] }, turns = (0..<4).map { simd_cross(p[($0 + 1) % 4] - p[$0], p[($0 + 2) % 4] - p[($0 + 1) % 4]) }, all = turns.reduce(.zero, +)
            if turns.contains(where: { simd_dot($0, all) <= 0.8 * simd_length($0) * simd_length(all) }) {
                for k in [[0, 1, 2], [0, 2, 3]] { faces.append(k.map { corners[$0] }); uvs += k.map { marks[$0] }; slots.append(slot) }
                return
            }
        }
        faces.append(corners)
        uvs += marks
        slots.append(slot)
    }

    mutating func add(_ lock: HairLock) {
        let last = lock.points.count - 1, isBand = lock.part == .band
        guard last > 0 else { return }
        /// Narrow at the root, widest at a third, and closing toward the tip.
        func size(_ share: Double) -> Double {
            if isBand { return 1 }
            let grow = 0.72 + 0.28 * min(1, share / 0.35), close = max(0, (share - 0.35) / 0.65)
            return grow * (1 - (1 - lock.blunt) * pow(close, 1.6))
        }
        var before: [Int] = []
        for i in 0...last {
            let share = Double(i) / Double(last), way = simd_normalize(lock.points[min(i + 1, last)] - lock.points[max(i - 1, 0)])
            var out = lock.outs[i] - way * simd_dot(lock.outs[i], way)
            out = simd_length(out) > 1e-6 ? simd_normalize(out) : simd_normalize(simd_cross(way, [0.3, 0.5, 0.8]))
            let side = simd_cross(way, out), scale = size(share), wide = side * lock.width * scale, thick = out * lock.thickness * scale, at = lock.points[i]
            if i == last, lock.blunt < 0.05 {
                let tip = add(at)
                for k in 0..<4 { face([before[k], before[(k + 1) % 4], tip], [[Float(k) / 4, 0.8], [Float(k + 1) / 4, 0.8], [Float(k) / 4 + 0.125, 1]]) }
                return
            }
            let ring = [add(at - wide), add(at + thick), add(at + wide), add(at - thick * 0.45)]
            if i == 0 { face(ring.reversed(), Array(repeating: [0, 0], count: 4), slot: isBand ? 1 : 0) } else {
                let a = Float(i - 1) / Float(last), b = Float(share)
                for k in 0..<4 { face([before[k], before[(k + 1) % 4], ring[(k + 1) % 4], ring[k]], [[Float(k) / 4, a], [Float(k + 1) / 4, a], [Float(k + 1) / 4, b], [Float(k) / 4, b]], slot: isBand ? 1 : 0) }
            }
            before = ring
        }
        face(before, Array(repeating: [0, 1], count: 4), slot: isBand ? 1 : 0)
    }

    /// A shell from the crown to the hairline, whose edge goes back into the skin.
    mutating func addCap(on head: HairHead, gap: Double, turns: Int = 14, rings: Int = 4) {
        let crown = add([0, head.radius([0, 1, 0]) + gap, 0])
        var before: [Int] = []
        for ring in 1...(rings + 1) {
            let row = (0..<turns).map { k -> Int in
                let turn = Double(k) / Double(turns) * 2 * .pi, low = HairGrowth.hairline(turn)
                let tilt = ring > rings ? low - 2 : 90 + (low - 90) * Double(ring) / Double(rings), way = HairHead.way(turn, tilt * .pi / 180)
                return add(way * (head.radius(way) + (ring > rings ? -0.02 : gap)))
            }
            for k in 0..<turns {
                let n = (k + 1) % turns, a = Float(k) / Float(turns), b = Float(k + 1) / Float(turns), v = Float(ring) / Float(rings + 1), u = Float(ring - 1) / Float(rings + 1)
                if ring == 1 { face([crown, row[k], row[n]], [[a, 0], [a, v], [b, v]]) } else { face([before[k], row[k], row[n], before[n]], [[a, u], [a, v], [b, v], [b, u]]) }
            }
            before = row
        }
    }
}

public extension HairStyle {
    struct Made: Sendable {
        /// In the space of the head's mesh. Slot 0 is hair and slot 1 the band, when the cut has one.
        public let mesh: MeshHandle
        public let hasBand: Bool
        public let triangles: Int
    }

    /// Shaped locks for low meshes.
    func locks(on head: HairHead, meshID: MeshID = MeshID()) throws -> Made {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        var growth = HairGrowth(self, on: head), mesh = HairMesh()
        mesh.addCap(on: head, gap: 0.03)
        for lock in growth.locks() { mesh.add(lock) }
        let built = try MeshHandle.buildFromRaw(id: meshID, positions: mesh.points.map(head.place.transformPoint), faceCornerCounts: mesh.faces.map { UInt32($0.count) },
                                                faceVertexIndices: mesh.faces.flatMap { $0.map(UInt32.init) }, cornerUVs: mesh.uvs, faceMaterialSlots: mesh.slots).get().mesh
        return Made(mesh: built, hasBand: mesh.slots.contains(1), triangles: mesh.faces.reduce(0) { $0 + $1.count - 2 })
    }
}
