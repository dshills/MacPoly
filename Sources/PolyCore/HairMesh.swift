import Foundation
import simd

/// Shaped locks: closed, tapered forms with a ridge, over a cap that hides the scalp.
struct HairMesh {
    var points: [SIMD3<Double>] = [], outs: [SIMD3<Double>] = [], faces: [[Int]] = [], uvs: [SIMD2<Float>] = []
    /// Of each face: 0 is hair, 1 the band and 2 the dark roots under fine hair.
    var slots: [UInt32] = []

    private mutating func add(_ point: SIMD3<Double>, out: SIMD3<Double>) -> Int { points.append(point); outs.append(out); return points.count - 1 }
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
            let grow = lock.root + (1 - lock.root) * min(1, share / 0.35), close = max(0, (share - 0.35) / 0.65)
            return grow * (1 - (1 - lock.blunt) * pow(close, 1.6))
        }
        var before: [Int] = []
        for i in 0...last {
            let share = Double(i) / Double(last), way = simd_normalize(lock.points[min(i + 1, last)] - lock.points[max(i - 1, 0)])
            var out = lock.outs[i] - way * simd_dot(lock.outs[i], way)
            out = simd_length(out) > 1e-6 ? simd_normalize(out) : simd_normalize(simd_cross(way, [0.3, 0.5, 0.8]))
            let side = simd_cross(way, out), scale = size(share), wide = side * lock.width * scale, thick = out * lock.thickness * scale, at = lock.points[i]
            if i == last, lock.blunt < 0.05 {
                let tip = add(at, out: way)
                for k in 0..<4 { face([before[k], before[(k + 1) % 4], tip], [[Float(k) / 4, 0.8], [Float(k + 1) / 4, 0.8], [Float(k) / 4 + 0.125, 1]]) }
                return
            }
            let ring = [add(at - wide, out: -side), add(at + thick, out: out), add(at + wide, out: side), add(at - thick * 0.45, out: -out)]
            if i == 0 { face(ring.reversed(), Array(repeating: [0, 0], count: 4), slot: isBand ? 1 : 0) } else {
                let a = Float(i - 1) / Float(last), b = Float(share)
                for k in 0..<4 { face([before[k], before[(k + 1) % 4], ring[(k + 1) % 4], ring[k]], [[Float(k) / 4, a], [Float(k + 1) / 4, a], [Float(k + 1) / 4, b], [Float(k) / 4, b]], slot: isBand ? 1 : 0) }
            }
            before = ring
        }
        face(before, Array(repeating: [0, 1], count: 4), slot: isBand ? 1 : 0)
    }

    /// Where the picture of strands is solid, for closed forms among cards.
    static let solidPart: Float = 0.125

    /// Moves the marks of all faces since `first` into the solid part of the picture.
    mutating func useSolidPart(from first: Int) { for i in first..<uvs.count { uvs[i].x = 0.008 + (uvs[i].x - uvs[i].x.rounded(.down)) * (Self.solidPart - 0.016) } }

    /// Light falls on cards as on one round head of hair, not on each flat strip. Below the ears that head is a column.
    private static func lit(_ out: SIMD3<Double>, at: SIMD3<Double>) -> SIMD3<Double> {
        simd_normalize(out * 0.4 + simd_normalize(SIMD3(at.x, max(at.y + 0.1, 0), at.z)) * 0.7)
    }

    /// A strip that arches over the head. The picture lets its edges and its end run out into single strands.
    mutating func addCard(_ lock: HairLock, column: Int) {
        let last = lock.points.count - 1
        guard last > 0 else { return }
        let part = (1 - Self.solidPart) / 4, left = Self.solidPart + part * Float(column % 4) + 0.004, wide = part - 0.008
        var before: [Int] = []
        for i in 0...last {
            let share = Double(i) / Double(last), way = simd_normalize(lock.points[min(i + 1, last)] - lock.points[max(i - 1, 0)])
            var out = lock.outs[i] - way * simd_dot(lock.outs[i], way)
            out = simd_length(out) > 1e-6 ? simd_normalize(out) : simd_normalize(simd_cross(way, [0.3, 0.5, 0.8]))
            let side = simd_cross(way, out) * lock.width * (0.95 + 0.25 * sin(share * .pi)) * (1 - 0.45 * (1 - lock.blunt) * share * share), rise = out * lock.thickness * 0.55, at = lock.points[i]
            let lit = Self.lit(out, at: at), edge = simd_normalize(side) * 0.25
            let row = [add(at - side - rise * 0.5, out: simd_normalize(lit - edge)), add(at + rise, out: lit), add(at + side - rise * 0.5, out: simd_normalize(lit + edge))]
            if i > 0 {
                let a = Float(i - 1) / Float(last), b = Float(share)
                for k in 0..<2 {
                    let u = left + wide * Float(k) / 2, v = u + wide / 2
                    face([before[k], before[k + 1], row[k + 1], row[k]], [[u, a], [v, a], [v, b], [u, b]])
                }
            }
            before = row
        }
    }

    /// A shell from the crown to the hairline. It slopes into the skin along an uneven edge, which the roots of the hair cover.
    /// `showsStrands` repeats the painted strands around the head, for cards that let the shell show between them.
    mutating func addCap(on head: HairHead, above line: (Double) -> Double, gap: Double, turns: Int = 14, rings: Int = 4, uneven: Double = 3.5, slot: UInt32 = 0, showsStrands: Bool = false) {
        /// Every other piece is mirrored, so that no seam shows.
        func marks(_ k: Int) -> (Float, Float) {
            guard showsStrands else { return (Float(k) / Float(turns), Float(k + 1) / Float(turns)) }
            let left: Float = 0.008, right = Self.solidPart - 0.008
            return k % 2 == 0 ? (left, right) : (right, left)
        }
        /// Ring 0 is the crown, and the last ring lies inside the skin.
        var shell = (0...(rings + 1)).map { ring in
            (0..<turns).map { k -> SIMD3<Double> in
                let turn = Double(k) / Double(turns) * 2 * .pi, low = line(turn) + (k % 2 == 0 ? 0 : uneven)
                let tilt = ring > rings ? low - 1 : 90 + (low + 8 - 90) * Double(ring) / Double(rings), way = HairHead.way(turn, tilt * .pi / 180)
                return way * (head.radius(way) + (ring > rings ? -0.025 : ring == rings ? gap * 0.7 : gap))
            }
        }
        // Flat pieces cut through a round head, and through the edges of a simple one. Those that do are moved out.
        var grown = shell.map { $0.map { _ in 1.0 } }
        for ring in 0..<rings {
            for k in 0..<turns {
                let n = (k + 1) % turns, corners = [(ring, k), (ring, n), (ring + 1, k), (ring + 1, n)]
                var most = 1.0
                for a in [0.0, 0.25, 0.5, 0.75, 1] {
                    for b in [0.0, 0.25, 0.5, 0.75, 1] {
                        let top = shell[ring][k] * (1 - a) + shell[ring][n] * a, bottom = shell[ring + 1][k] * (1 - a) + shell[ring + 1][n] * a
                        let at = top * (1 - b) + bottom * b, far = simd_length(at)
                        most = max(most, min(1.12, (head.radius(at / far) + 0.012) / far))
                    }
                }
                for (r, c) in corners { grown[r][c] = max(grown[r][c], most) }
            }
        }
        for ring in 0...rings { for k in 0..<turns { shell[ring][k] *= ring == 0 ? grown[0].max()! : grown[ring][k] } }
        let crown = add(shell[0][0], out: [0, 1, 0])
        var before: [Int] = []
        for ring in 1...(rings + 1) {
            let row = shell[ring].map { at in add(at, out: showsStrands ? Self.lit(simd_normalize(at), at: at) : simd_normalize(at)) }
            for k in 0..<turns {
                let n = (k + 1) % turns, around = marks(k), a = around.0, b = around.1, v = Float(ring) / Float(rings + 1), u = Float(ring - 1) / Float(rings + 1)
                if ring == 1 { face([crown, row[k], row[n]], [[a, 0], [a, v], [b, v]], slot: slot) } else { face([before[k], row[k], row[n], before[n]], [[a, u], [a, v], [b, v], [b, u]], slot: slot) }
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
        /// Fine hair lets the dark roots show, in slot 2.
        public let hasRoots: Bool
        /// Drawn hair has a band of light across its locks, in slot 3, and a darker tone, in slot 4.
        public var hasShine = false, hasShade = false
        public let triangles: Int
        /// Fine hairs that grow from the mesh.
        public let groom: GroomResource?
        /// The lowest points of the head and the measure of it, to tell what follows the head and what the chest.
        let place: simd_double4x4
        /// Where each vertex of drawn hair lies along its guide, or nil on the cap. Empty for other hair.
        var places: [HairLayerMesh.Place?] = []
    }

    func make(on head: HairHead, meshID: MeshID = MeshID()) throws -> Made {
        if let problem { throw PolyCoreError.invalidOperation(problem) }
        if let layers { return try drawn(layers, on: head, meshID: meshID) }
        var style = self
        if finish == .cards { style.density = min(4, density * 1.9) }
        var growth = HairGrowth(style, on: head), mesh = HairMesh()
        let isFine = finish == .strands
        let line = growth.low
        // Under fine hair the cap ends inside the hairline, and it is fine enough to follow the ridges of a simple head.
        switch finish {
        case .strands: mesh.addCap(on: head, above: { line($0) + 4 }, gap: 0.022, turns: 48, rings: 9, uneven: 1.5, slot: 2)
        // Cards let the cap show between them, so it lies close and covers all of the paint.
        case .cards: mesh.addCap(on: head, above: { min(line($0), head.paint($0)) }, gap: 0.014, turns: 22, rings: 5, uneven: 2, showsStrands: true)
        case .locks: mesh.addCap(on: head, above: line, gap: 0.03)
        }
        let locks = growth.locks() + (isFine ? growth.under() : [])
        for (i, lock) in locks.enumerated() {
            let first = mesh.uvs.count, isWoven = lock.part == .band || lock.part == .tail && cut != .ponytail
            switch finish {
            case .locks: mesh.add(lock)
            case .cards where !isWoven: mesh.addCard(lock, column: i)
            case .cards:
                mesh.add(lock)
                mesh.useSolidPart(from: first)
            case .strands: if lock.part == .band { mesh.add(lock) }
            }
        }
        let built = try MeshHandle.buildFromRaw(id: meshID, positions: mesh.points.map(head.place.transformPoint), faceCornerCounts: mesh.faces.map { UInt32($0.count) },
                                                faceVertexIndices: mesh.faces.flatMap { $0.map(UInt32.init) }, cornerUVs: mesh.uvs,
                                                cornerNormals: finish == .locks ? nil : mesh.faces.flatMap { $0.map { SIMD3<Float>(simd_normalize(head.place.transformDirection(mesh.outs[$0]))) } }, faceMaterialSlots: mesh.slots).get().mesh
        return Made(mesh: built, hasBand: mesh.slots.contains(1), hasRoots: isFine, triangles: mesh.faces.reduce(0) { $0 + $1.count - 2 },
                    groom: isFine ? try GroomResource.hairs(on: built, lines: hairs(in: locks, head), radius: 0.0018 * simd_length(head.place.transformDirection([0, 1, 0])), shape: GroomShape(frizz: Float(mess) * 0.35)) : nil, place: head.place)
    }

    /// Several hairs through every lock, closer together toward the tip.
    private func hairs(in locks: [HairLock], _ head: HairHead) -> [[SIMD3<Double>]] {
        var sampler = GroomSampler(state: seed &+ 77), lines: [[SIMD3<Double>]] = []
        let tails = max(1, locks.count { $0.part == .tail }), isTied = [.ponytail, .bun, .braid].contains(cut)
        for lock in locks where lock.part != .band {
            // Smooth curves, also where a lock has few bends.
            let steps = min(32, max(8, lock.points.count * 5 / 4)), centers = GroomShape.resampled(lock.points, steps), outs = GroomShape.resampled(lock.outs, steps)
            for _ in 0..<(lock.part == .tail ? max(20, 1200 / tails) : lock.part == .under ? 5 : isTied ? 36 : 22) {
                // Hairs start at different places, so that rows of roots do not show.
                let begin = lock.part != .head || isTied ? 0 : Int(sampler.uniform() * 0.25 * Double(steps)), points = Array(centers[begin...]), last = points.count - 1
                let across = sampler.uniform() * 2 - 1, over = (sampler.uniform() - 0.3) * (1 - abs(across) * 0.6), stray = (sampler.uniform() - 0.5) * 0.16 * mess
                lines.append((0...last).map { i in
                    let share = Double(i) / Double(last), way = simd_normalize(points[min(i + 1, last)] - points[max(i - 1, 0)]), up = outs[begin + i]
                    let raw = up - way * simd_dot(up, way), out = simd_length(raw) > 1e-6 ? simd_normalize(raw) : simd_normalize(simd_cross(way, [0.3, 0.5, 0.8]))
                    let close = 1 - (0.75 - 0.6 * lock.blunt) * share, side = simd_cross(way, out)
                    return head.place.transformPoint(points[i] + side * (lock.width * across * close + stray * share) + out * (lock.thickness * over * close + stray * 0.5 * share))
                })
            }
        }
        return lines
    }
}

extension GroomResource {
    /// Hairs along given lines, rooted at the nearest places of a mesh.
    static func hairs(on mesh: MeshHandle, lines: [[SIMD3<Double>]], radius: Double, children: Int = 5, shape: GroomShape = .plain) throws -> GroomResource {
        // One groomed hair holds up to 32 pieces.
        let lines = lines.map { $0.count > 33 ? GroomShape.resampled($0, 32) : $0 }
        let index = try mesh.makeSurfaceIndex().get(), rooted = lines.compactMap { line in line.first.flatMap { index.nearest(to: $0) }.map { ($0, line) } }
        let planted = try empty(on: mesh, children: children, clump: 0.15).planting(on: mesh, hits: rooted.map(\.0), length: 1, radius: radius, segments: 1)
        var guides = planted.guides
        for (i, (_, line)) in rooted.enumerated() {
            let frame = try GroomFrame(mesh: mesh, guide: guides[i]), back = frame.basis.transpose, shift = frame.origin - line[0]
            // The root sits on the skin, and the rest of the hair keeps its place.
            guides[i].points = line.indices.dropFirst().map { k in SIMD3<Float>(back * (line[k] + shift * max(0, 1 - Double(k) / 2) - frame.origin)) }
        }
        // Very dense hair gets fewer hairs around each of its guides, to stay within what one object can hold.
        let pieces = guides.reduce(0) { $0 + shape.segments($1.points.count) }, children = max(0, min(children, 450_000 / max(pieces, 1) - 1))
        return try GroomResource(guides: guides, children: children, clump: 0.15, materialSlot: 0, shape: shape)
    }
}
