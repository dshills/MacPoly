import Foundation
import simd

/// V7.8 Kyoto Zen Garden Architecture & Botanical Generators
/// - `japaneseTeaHouse`: Lakeside Chashitsu Zen teahouse raised on cedar pilings with engawa veranda, backlit shoji lattice walls & upturned swept roof.
/// - `sakuraCherryTree`: Sculptural gnarled Japanese weeping cherry blossom tree with spreading boughs & lush cloud-like pink sakura canopy clusters.
public enum JapaneseGardenGenerators {

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let b = positions.count
            positions.append(contentsOf: [
                center + SIMD3(-hx, -hy, -hz), center + SIMD3( hx, -hy, -hz),
                center + SIMD3( hx,  hy, -hz), center + SIMD3(-hx,  hy, -hz),
                center + SIMD3(-hx, -hy,  hz), center + SIMD3( hx, -hy,  hz),
                center + SIMD3( hx,  hy,  hz), center + SIMD3(-hx,  hy,  hz)
            ])
            faces.append(contentsOf: [
                [b+4, b+5, b+6, b+7], [b+1, b+0, b+3, b+2],
                [b+5, b+1, b+2, b+6], [b+0, b+4, b+7, b+3],
                [b+7, b+6, b+2, b+3], [b+0, b+1, b+5, b+4]
            ])
            for _ in 0..<6 { faceSlots.append(slot) }
        }

        mutating func addTube(from a: SIMD3<Double>, to b: SIMD3<Double>, rA: Double, rB: Double, sides: Int, slot: UInt32) {
            let dir = b - a
            let len = simd_length(dir)
            guard len > 1e-5 else { return }
            let axis = dir / len
            let upRef: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(upRef, axis))
            let v = simd_cross(axis, u)
            let n = max(5, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
        }

        mutating func addSphere(center: SIMD3<Double>, rx: Double, ry: Double, rz: Double, rings: Int = 6, sectors: Int = 10, slot: UInt32) {
            let base = positions.count
            let topIdx = base
            positions.append(center + SIMD3(0, ry, 0))
            for ri in 1..<rings {
                let phi = Double(ri) / Double(rings) * .pi
                let sp = sin(phi), cp = cos(phi)
                for si in 0..<sectors {
                    let th = Double(si) / Double(sectors) * 2.0 * .pi
                    positions.append(center + SIMD3(cos(th) * sp * rx, cp * ry, sin(th) * sp * rz))
                }
            }
            let botIdx = positions.count
            positions.append(center + SIMD3(0, -ry, 0))
            for si in 0..<sectors {
                let next = (si + 1) % sectors
                faces.append([topIdx, base + 1 + next, base + 1 + si])
                faceSlots.append(slot)
            }
            for ri in 0..<(rings - 2) {
                let row0 = base + 1 + ri * sectors
                let row1 = row0 + sectors
                for si in 0..<sectors {
                    let next = (si + 1) % sectors
                    faces.append([row0 + si, row0 + next, row1 + next, row1 + si])
                    faceSlots.append(slot)
                }
            }
            let lastRow = base + 1 + (rings - 2) * sectors
            for si in 0..<sectors {
                let next = (si + 1) % sectors
                faces.append([botIdx, lastRow + si, lastRow + next])
                faceSlots.append(slot)
            }
        }

        func build() throws -> MeshHandle {
            var faceCornerCounts: [UInt32] = []
            var faceVertexIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            faceCornerCounts.reserveCapacity(faces.count)
            for f in faces {
                faceCornerCounts.append(UInt32(f.count))
                for (ci, vi) in f.enumerated() {
                    faceVertexIndices.append(UInt32(vi))
                    cornerUVs.append(SIMD2<Float>((ci == 1 || ci == 2) ? 1 : 0, (ci >= 2) ? 1 : 0))
                }
            }
            var mesh = try MeshHandle.buildFromRaw(
                id: MeshID(),
                positions: positions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get().mesh
            mesh = try mesh.recalculateNormals(outward: true).get().mesh
            let faceIDs = mesh.faces.map(\.id)
            if faceIDs.count == faceSlots.count {
                for slotIdx in UInt32(0)...UInt32(2) {
                    let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return mesh
        }
    }

    // MARK: - 1. Kyoto Lakeside Zen Teahouse (3 material slots: 0=hinoki cedar timber, 1=swept slate roof, 2=backlit shoji lattice screens)

    public static func japaneseTeaHouse(width: Double = 6.2, height: Double = 4.6) throws -> MeshHandle {
        let W = max(3.6, min(14.0, width))
        let H = max(2.8, min(9.5, height))
        let D = W * 0.78
        let deckY = H * 0.16
        let wallH = H * 0.44
        let eaveY = deckY + wallH
        var b = Builder()

        // Cedar lake pilings supporting the raised engawa veranda deck (slot 0)
        for ix in -1...1 {
            for iz in -1...1 {
                let px = Double(ix) * (W * 0.44)
                let pz = Double(iz) * (D * 0.44)
                b.addBox(center: SIMD3(px, deckY * 0.5, pz), size: SIMD3(0.20, deckY, 0.20), slot: 0)
            }
        }

        // Raised wrap-around wooden engawa veranda platform + perimeter handrail (slot 0)
        b.addBox(center: SIMD3(0, deckY, 0), size: SIMD3(W * 1.06, 0.16, D * 1.06), slot: 0)
        // Veranda corner & mid roof support pillars
        let colXs = [-W * 0.48, 0.0, W * 0.48]
        let colZs = [-D * 0.48, D * 0.48]
        for cx in colXs {
            for cz in colZs {
                if abs(cx) < 0.1 && cz > 0 { continue } // leave front entrance open!
                b.addBox(center: SIMD3(cx, deckY + wallH * 0.5, cz), size: SIMD3(0.16, wallH, 0.16), slot: 0)
            }
        }
        // Veranda cedar top & bottom beams
        b.addBox(center: SIMD3(0, eaveY,  D * 0.48), size: SIMD3(W * 1.04, 0.16, 0.16), slot: 0)
        b.addBox(center: SIMD3(0, eaveY, -D * 0.48), size: SIMD3(W * 1.04, 0.16, 0.16), slot: 0)
        b.addBox(center: SIMD3(-W * 0.48, eaveY, 0), size: SIMD3(0.16, 0.16, D * 1.04), slot: 0)
        b.addBox(center: SIMD3( W * 0.48, eaveY, 0), size: SIMD3(0.16, 0.16, D * 1.04), slot: 0)

        // Glowing Backlit Shoji Lattice Pavilion Core recessed cleanly inside the Engawa! (slot 2)
        b.addBox(center: SIMD3(0, deckY + 0.08 + wallH * 0.48, 0), size: SIMD3(W * 0.72, wallH * 0.96, D * 0.68), slot: 2)
        // Dark timber corner trim & vertical sliding-door frames hugging the shoji core (slot 0)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                b.addBox(center: SIMD3(sx * W * 0.365, deckY + wallH * 0.5, sz * D * 0.345), size: SIMD3(0.14, wallH, 0.14), slot: 0)
            }
        }
        // Horizontal wooden dado wainscot below shoji screens (slot 0)
        b.addBox(center: SIMD3(0, deckY + wallH * 0.14, 0), size: SIMD3(W * 0.74, wallH * 0.24, D * 0.70), slot: 0)

        // Sweeping Upturned Kyoto Irimoya Pagoda Roof built in 6 gracefully concave stacked courses (slot 1 + cedar ridge beam slot 0)
        let roofH = H - eaveY
        for t in 0..<6 {
            let f = Double(t) / 6.0
            let scale = 1.32 - 0.88 * pow(f, 0.68) // wide concave upturned flared eaves!
            let ry = eaveY + 0.08 + f * roofH * 0.88
            let courseH = roofH * 0.165
            b.addBox(center: SIMD3(0, ry, 0), size: SIMD3(W * scale, courseH, D * scale), slot: 1)
        }
        // Ornate roof ridge beam (mune) with upturned ornamental end tiles (onigawara) (slot 0)
        b.addBox(center: SIMD3(0, H - 0.06, 0), size: SIMD3(W * 0.68, 0.22, 0.26), slot: 0)
        b.addBox(center: SIMD3(-W * 0.35, H + 0.06, 0), size: SIMD3(0.18, 0.32, 0.30), slot: 0)
        b.addBox(center: SIMD3( W * 0.35, H + 0.06, 0), size: SIMD3(0.18, 0.32, 0.30), slot: 0)

        return try b.build()
    }

    // MARK: - 2. Sculptural Japanese Sakura Cherry Blossom Tree (3 material slots: 0=gnarled cherry bark, 1=soft sakura canopy, 2=blush blossom highlights)

    public static func sakuraCherryTree(height: Double = 4.8) throws -> MeshHandle {
        let H = max(2.4, min(11.0, height))
        var b = Builder()

        // Gnarled, gently curving cherry trunk rising to 52% height (slot 0)
        let p0 = SIMD3<Double>(0, 0, 0)
        let p1 = SIMD3<Double>(H * 0.05, H * 0.22, H * 0.02)
        let p2 = SIMD3<Double>(-H * 0.03, H * 0.44, -H * 0.03)
        let p3 = SIMD3<Double>(H * 0.02, H * 0.56, 0.0)
        b.addTube(from: p0, to: p1, rA: H * 0.062, rB: H * 0.048, sides: 8, slot: 0)
        b.addTube(from: p1, to: p2, rA: H * 0.048, rB: H * 0.040, sides: 8, slot: 0)
        b.addTube(from: p2, to: p3, rA: H * 0.040, rB: H * 0.032, sides: 8, slot: 0)

        // 5 Spreading Weeping Boughs + Lush Cloud-Like Overlapping Sakura Blossom Clusters!
        let branches: [(dir: SIMD3<Double>, len: Double, rCloud: Double)] = [
            (SIMD3( 0.85, 0.52,  0.32), H * 0.42, H * 0.28),
            (SIMD3(-0.82, 0.48,  0.40), H * 0.44, H * 0.30),
            (SIMD3( 0.28, 0.60, -0.82), H * 0.40, H * 0.27),
            (SIMD3(-0.46, 0.56, -0.70), H * 0.38, H * 0.26),
            (SIMD3( 0.08, 0.92,  0.14), H * 0.34, H * 0.32)
        ]

        for (idx, br) in branches.enumerated() {
            let d = simd_normalize(br.dir)
            let start = (idx % 2 == 0) ? p2 : p3
            let mid = start + d * (br.len * 0.58)
            let end = start + d * br.len
            b.addTube(from: start, to: mid, rA: H * 0.030, rB: H * 0.020, sides: 6, slot: 0)
            b.addTube(from: mid, to: end, rA: H * 0.020, rB: H * 0.011, sides: 6, slot: 0)

            // Primary flattened sakura cloud cluster (slot 1)
            b.addSphere(center: end + SIMD3(0, br.rCloud * 0.22, 0), rx: br.rCloud * 1.25, ry: br.rCloud * 0.72, rz: br.rCloud * 1.18, rings: 6, sectors: 10, slot: 1)
            // Secondary overhanging blush blossom puff (slot 2)
            let subOff = SIMD3<Double>(d.x * br.rCloud * 0.65, -br.rCloud * 0.14, d.z * br.rCloud * 0.65)
            b.addSphere(center: end + subOff, rx: br.rCloud * 0.85, ry: br.rCloud * 0.56, rz: br.rCloud * 0.85, rings: 5, sectors: 8, slot: 2)
        }

        // Lush central crown blossom cloud unifying the silhouette (slot 1)
        b.addSphere(center: SIMD3(0, H * 0.84, 0), rx: H * 0.38, ry: H * 0.22, rz: H * 0.36, rings: 6, sectors: 10, slot: 1)

        return try b.build()
    }
}
