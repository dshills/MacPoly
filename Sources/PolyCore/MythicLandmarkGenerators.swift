import Foundation
import simd

/// V7.5 Grand Milestone Landmark & Sci-Fi Monument Generators
/// - `eiffelIronTower`: Iconic Parisian wrought-iron Eiffel Tower with 4 sweeping curved piers, grand arches, 2 observation decks & glowing summit beacon.
/// - `crystalAstralPortal`: Monumental stepped obsidian Stargate/astral portal ring with 9 gilded chevrons & swirling quantum aurora energy vortex disc.
public enum MythicLandmarkGenerators {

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

        mutating func addFrustumY(centerBottom: SIMD3<Double>, rBottom: Double, rTop: Double, height: Double, sides: Int, slot: UInt32) {
            let n = max(6, sides)
            let base = positions.count
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rBottom, 0, sin(a) * rBottom))
            }
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rTop, height, sin(a) * rTop))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            if rBottom > 1e-4 {
                faces.append((0..<n).reversed().map { base + $0 })
                faceSlots.append(slot)
            }
            if rTop > 1e-4 {
                faces.append((0..<n).map { base + n + $0 })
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

    // MARK: - 1. Iconic Parisian Eiffel Tower (3 material slots: 0=wrought iron lattice, 1=gilded deck trim, 2=champagne beacon lights)

    public static func eiffelIronTower(height: Double = 17.5) throws -> MeshHandle {
        let H = max(8.0, min(42.0, height))
        let baseHalf = H * 0.21
        var b = Builder()

        // Exponential Eiffel curve profile: half-width at normalized height t in [0, 1]
        func profileRadius(_ t: Double) -> Double {
            if t < 0.88 {
                return baseHalf * exp(-2.75 * t) + H * 0.016
            }
            return H * 0.022 * (1.0 - (t - 0.88) / 0.14)
        }

        // 4 stone masonry corner footings (slot 1)
        let corners: [(Double, Double)] = [(-1, -1), (1, -1), (1, 1), (-1, 1)]
        for (sx, sz) in corners {
            let p = SIMD3<Double>(sx * baseHalf, H * 0.018, sz * baseHalf)
            b.addBox(center: p, size: SIMD3(H * 0.068, H * 0.036, H * 0.068), slot: 1)
        }

        // 4 sweeping lattice corner piers rising through 12 exponential segments with X-bracing on all 4 faces!
        let nSegs = 12
        for i in 0..<nSegs {
            let t0 = Double(i) / Double(nSegs) * 0.88
            let t1 = Double(i + 1) / Double(nSegs) * 0.88
            let y0 = t0 * H
            let y1 = t1 * H
            let r0 = profileRadius(t0)
            let r1 = profileRadius(t1)
            let legR0 = H * (0.024 * (1.0 - 0.65 * t0))
            let legR1 = H * (0.024 * (1.0 - 0.65 * t1))

            var ring0: [SIMD3<Double>] = []
            var ring1: [SIMD3<Double>] = []
            for (sx, sz) in corners {
                let p0 = SIMD3<Double>(sx * r0, y0, sz * r0)
                let p1 = SIMD3<Double>(sx * r1, y1, sz * r1)
                ring0.append(p0)
                ring1.append(p1)
                b.addTube(from: p0, to: p1, rA: legR0, rB: legR1, sides: 6, slot: 0)
            }
            // Horizontal ring + criss-cross X-bracing above the base arches (i >= 2)
            if i >= 2 {
                let braceR = max(H * 0.0055, legR0 * 0.42)
                for c in 0..<4 {
                    let next = (c + 1) % 4
                    b.addTube(from: ring0[c], to: ring0[next], rA: braceR, rB: braceR, sides: 5, slot: 0)
                    b.addTube(from: ring0[c], to: ring1[next], rA: braceR * 0.8, rB: braceR * 0.8, sides: 5, slot: 0)
                    b.addTube(from: ring0[next], to: ring1[c], rA: braceR * 0.8, rB: braceR * 0.8, sides: 5, slot: 0)
                }
            }
        }

        // 4 iconic decorative semicircular wrought-iron base arches spanning between the legs (slot 0 + gilded rim slot 1)
        let archBaseY = H * 0.055
        let archPeakY = H * 0.165
        let archSpanR = profileRadius(0.10)
        for side in 0..<4 {
            let c0 = corners[side]
            let c1 = corners[(side + 1) % 4]
            let pStart = SIMD3<Double>(c0.0 * archSpanR, archBaseY, c0.1 * archSpanR)
            let pEnd   = SIMD3<Double>(c1.0 * archSpanR, archBaseY, c1.1 * archSpanR)
            var prev = pStart
            for s in 1...8 {
                let f = Double(s) / 8.0
                let basePt = pStart * (1.0 - f) + pEnd * f
                let cur = SIMD3<Double>(basePt.x, archBaseY + sin(f * .pi) * (archPeakY - archBaseY), basePt.z)
                b.addTube(from: prev, to: cur, rA: H * 0.011, rB: H * 0.011, sides: 6, slot: 1)
                prev = cur
            }
        }

        // 1st Observation Deck (20% height) & 2nd Observation Deck (38% height) with glowing champagne edge lights!
        for (tDeck, deckScale) in [(0.20, 2.38), (0.39, 2.35)] {
            let yD = tDeck * H
            let rD = profileRadius(tDeck) * deckScale
            b.addBox(center: SIMD3(0, yD, 0), size: SIMD3(rD, H * 0.026, rD), slot: 0)
            b.addBox(center: SIMD3(0, yD + H * 0.018, 0), size: SIMD3(rD * 1.05, H * 0.014, rD * 1.05), slot: 1)
            // Sparkling champagne deck light strip (slot 2)
            b.addBox(center: SIMD3(0, yD - H * 0.015, 0), size: SIMD3(rD * 1.02, H * 0.008, rD * 1.02), slot: 2)
        }

        // 3rd Summit Observation Crown (87% height) + Glowing Lighthouse Beacon + Broadcast Spire Antenna!
        let sumY = H * 0.87
        let sumW = H * 0.072
        b.addBox(center: SIMD3(0, sumY, 0), size: SIMD3(sumW, H * 0.036, sumW), slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, sumY + H * 0.018, 0), rBottom: sumW * 0.44, rTop: sumW * 0.28, height: H * 0.045, sides: 10, slot: 2)
        b.addFrustumY(centerBottom: SIMD3(0, sumY + H * 0.063, 0), rBottom: H * 0.012, rTop: H * 0.003, height: H * 0.085, sides: 8, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, sumY + H * 0.142, 0), rBottom: H * 0.018, rTop: H * 0.018, height: H * 0.022, sides: 10, slot: 2)

        return try b.build()
    }

    // MARK: - 2. Monumental Astral Portal Ring Gate (3 material slots: 0=carved stone/Art-Nouveau ring, 1=gilded chevron housings, 2=aurora plasma vortex)

    public static func crystalAstralPortal(radius: Double = 3.2) throws -> MeshHandle {
        let R = max(1.4, min(10.0, radius))
        let centerY = R + R * 0.22
        var b = Builder()

        // Stepped ceremonial obsidian staircase & dais plinth cradling the ring gate (slot 0 + gold trim slot 1)
        b.addBox(center: SIMD3(0, R * 0.06, 0), size: SIMD3(R * 2.55, R * 0.12, R * 1.25), slot: 0)
        b.addBox(center: SIMD3(0, R * 0.16, 0), size: SIMD3(R * 2.15, R * 0.10, R * 0.96), slot: 0)
        b.addBox(center: SIMD3(0, R * 0.22, 0), size: SIMD3(R * 2.18, R * 0.03, R * 0.99), slot: 1)
        // Grand front approach steps
        b.addBox(center: SIMD3(0, R * 0.04, R * 0.78), size: SIMD3(R * 1.35, R * 0.08, R * 0.44), slot: 0)
        b.addBox(center: SIMD3(0, R * 0.11, R * 0.56), size: SIMD3(R * 1.15, R * 0.07, R * 0.34), slot: 1)

        // Concentric outer & inner carved portal torus ring built from 24 faceted architectural arch segments (slot 0)
        let segs = 24
        let ringThick = R * 0.17
        let ringDepth = R * 0.24
        for i in 0..<segs {
            let a0 = Double(i) / Double(segs) * 2.0 * .pi
            let a1 = Double(i + 1) / Double(segs) * 2.0 * .pi
            let rIn = R - ringThick * 0.5
            let rOut = R + ringThick * 0.5
            let pIn0 = SIMD3<Double>(cos(a0) * rIn, centerY + sin(a0) * rIn, 0)
            let pIn1 = SIMD3<Double>(cos(a1) * rIn, centerY + sin(a1) * rIn, 0)
            let pOut0 = SIMD3<Double>(cos(a0) * rOut, centerY + sin(a0) * rOut, 0)
            let pOut1 = SIMD3<Double>(cos(a1) * rOut, centerY + sin(a1) * rOut, 0)
            let dz = SIMD3<Double>(0, 0, ringDepth * 0.5)
            let base = b.positions.count
            b.positions.append(contentsOf: [
                pIn0 + dz, pOut0 + dz, pOut1 + dz, pIn1 + dz,
                pIn0 - dz, pOut0 - dz, pOut1 - dz, pIn1 - dz
            ])
            b.faces.append(contentsOf: [
                [base+0, base+1, base+2, base+3], // front
                [base+7, base+6, base+5, base+4], // back
                [base+1, base+5, base+6, base+2], // outer rim
                [base+3, base+7, base+4, base+0]  // inner rim
            ])
            for _ in 0..<4 { b.faceSlots.append(0) }
        }

        // 9 Ornate Gilded Chevron Locking Housings + Luminous Energy Crystals around the ring (slot 1 + slot 2)
        for k in 0..<9 {
            let ang = Double(k) / 9.0 * 2.0 * .pi + .pi * 0.5
            let cx = cos(ang) * (R + ringThick * 0.12)
            let cy = centerY + sin(ang) * (R + ringThick * 0.12)
            b.addBox(center: SIMD3(cx, cy, 0), size: SIMD3(R * 0.24, R * 0.24, ringDepth * 1.28), slot: 1)
            let gx = cos(ang) * (R - ringThick * 0.06)
            let gy = centerY + sin(ang) * (R - ringThick * 0.06)
            b.addBox(center: SIMD3(gx, gy, 0), size: SIMD3(R * 0.11, R * 0.11, ringDepth * 1.38), slot: 2)
        }

        // Shimmering Double-Sided Quantum Aurora Energy Event-Horizon Disc spanning the interior aperture (slot 2!)
        let discR = R - ringThick * 0.44
        let centerFront = b.positions.count
        b.positions.append(SIMD3(0, centerY, 0.02))
        let centerBack = b.positions.count
        b.positions.append(SIMD3(0, centerY, -0.02))
        let ringStart = b.positions.count
        for i in 0..<segs {
            let a = Double(i) / Double(segs) * 2.0 * .pi
            b.positions.append(SIMD3(cos(a) * discR, centerY + sin(a) * discR, 0.02))
            b.positions.append(SIMD3(cos(a) * discR, centerY + sin(a) * discR, -0.02))
        }
        for i in 0..<segs {
            let next = (i + 1) % segs
            b.faces.append([centerFront, ringStart + i * 2, ringStart + next * 2])
            b.faceSlots.append(2)
            b.faces.append([centerBack, ringStart + next * 2 + 1, ringStart + i * 2 + 1])
            b.faceSlots.append(2)
        }

        return try b.build()
    }
}
