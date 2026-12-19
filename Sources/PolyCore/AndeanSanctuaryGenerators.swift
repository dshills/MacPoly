import Foundation
import simd

/// V7.6 Andean Inca Architecture & Mountain Chasm Engineering Generators
/// - `incaSunTemple`: Iconic Machu Picchu curved Torreon Temple of the Sun with trapezoidal windows, stepped masonry plinth, Intihuatana sundial & beaten-gold sun disc.
/// - `suspensionRopeBridge`: Authentic Andean/Himalayan catenary woven-fiber suspension footbridge with twin carved stone anchor towers, sagging main ropes & timber deck slats.
public enum AndeanSanctuaryGenerators {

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

    // MARK: - 1. Machu Picchu Inca Temple of the Sun (3 material slots: 0=Inca polygonal masonry, 1=stepped terrace/altar stone, 2=beaten Inca 24k sun-gold)

    public static func incaSunTemple(width: Double = 9.2, height: Double = 5.6) throws -> MeshHandle {
        let W = max(5.0, min(20.0, width))
        let H = max(3.2, min(14.0, height))
        var b = Builder()

        // 3 Stepped Trapezoidal Inca Foundation Terraces + Grand Central Ceremonial Stairway (slot 1)
        let t1H = H * 0.14, t2H = H * 0.14, t3H = H * 0.12
        let platY = t1H + t2H + t3H
        b.addBox(center: SIMD3(0, t1H * 0.5, 0), size: SIMD3(W * 1.15, t1H, W * 0.88), slot: 1)
        b.addBox(center: SIMD3(0, t1H + t2H * 0.5, -0.2), size: SIMD3(W * 0.96, t2H, W * 0.72), slot: 1)
        b.addBox(center: SIMD3(0, t1H + t2H + t3H * 0.5, -0.35), size: SIMD3(W * 0.78, t3H, W * 0.58), slot: 1)

        // Central stone steps ascending front (+Z) of the terraces (slot 1)
        for s in 0..<7 {
            let sy = (Double(s) + 0.5) / 7.0 * platY
            let sz = W * 0.44 - Double(s) * (W * 0.032)
            b.addBox(center: SIMD3(0, sy * 0.5, sz), size: SIMD3(W * 0.24, sy, W * 0.045), slot: 1)
        }

        // Iconic Curved Horseshoe Torreon Sanctuary Wall built from 14 battered Inca masonry segments (slot 0)
        // Sweeps cleanly around the back (-Z: angle -0.10*pi -> -0.90*pi) leaving the front (+Z) ceremonial portal & golden Inti sun disc wide open!
        let wallH = H * 0.56
        let wallR = W * 0.34
        let wallThick = W * 0.085
        let nSegs = 14
        for i in 0..<nSegs {
            let a0 = (-0.10 - Double(i) / Double(nSegs) * 0.80) * .pi
            let a1 = (-0.10 - Double(i + 1) / Double(nSegs) * 0.80) * .pi
            let aMid = (a0 + a1) * 0.5
            let cx = cos(aMid) * wallR
            let cz = -0.35 + sin(aMid) * wallR
            let isWindowBay = (i == 3 || i == 7 || i == 10)
            let segW = (wallR * .pi * 0.80) / Double(nSegs) * 1.24
            if isWindowBay {
                // Lower sill + upper lintel leaving open sky window!
                b.addBox(center: SIMD3(cx, platY + wallH * 0.20, cz), size: SIMD3(segW, wallH * 0.40, wallThick), slot: 0)
                b.addBox(center: SIMD3(cx, platY + wallH * 0.88, cz), size: SIMD3(segW, wallH * 0.24, wallThick), slot: 0)
                // Gilded solar frame sill inside solstice window (slot 2)
                b.addBox(center: SIMD3(cx, platY + wallH * 0.41, cz), size: SIMD3(segW * 0.72, 0.08, wallThick * 1.12), slot: 2)
            } else {
                b.addBox(center: SIMD3(cx, platY + wallH * 0.50, cz), size: SIMD3(segW, wallH, wallThick), slot: 0)
            }
        }

        // Flanking Inca Trapezoidal Portal Pillars & Heavy Monolithic Stone Lintel framing the Front Entrance (slot 0 + gold frieze slot 2)
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * W * 0.20, platY + wallH * 0.52, W * 0.14), size: SIMD3(W * 0.11, wallH * 1.04, W * 0.12), slot: 0)
        }
        b.addBox(center: SIMD3(0, platY + wallH * 1.06, W * 0.14), size: SIMD3(W * 0.56, H * 0.085, W * 0.15), slot: 0)
        b.addBox(center: SIMD3(0, platY + wallH * 1.12, W * 0.14), size: SIMD3(W * 0.52, H * 0.028, W * 0.16), slot: 2)

        // Sacred Intihuatana Carved Solar Altar & Radiant Beaten-Gold Inti Sun-Disc Monument at Center! (slot 1 + slot 2)
        b.addBox(center: SIMD3(0, platY + H * 0.08, -0.35), size: SIMD3(W * 0.22, H * 0.16, W * 0.18), slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, platY + H * 0.16, -0.35), rBottom: W * 0.065, rTop: W * 0.048, height: H * 0.22, sides: 8, slot: 1)
        // Radiant Beaten 24k Gold Inti Sun Disc & 12 Solar Rays mounted above the Intihuatana! (slot 2)
        let sunY = platY + H * 0.52
        let sunR = W * 0.13
        b.addBox(center: SIMD3(0, sunY, -0.35), size: SIMD3(sunR * 1.65, sunR * 1.65, 0.14), slot: 2)
        for r in 0..<12 {
            let ang = Double(r) / 12.0 * 2.0 * .pi
            let p0 = SIMD3<Double>(cos(ang) * sunR * 0.72, sunY + sin(ang) * sunR * 0.72, -0.35)
            let p1 = SIMD3<Double>(cos(ang) * sunR * 1.48, sunY + sin(ang) * sunR * 1.48, -0.35)
            b.addTube(from: p0, to: p1, rA: 0.065, rB: 0.014, sides: 5, slot: 2)
        }

        return try b.build()
    }

    // MARK: - 2. Andean Catenary Suspension Rope Bridge (3 material slots: 0=stone anchor towers, 1=weathered timber planks, 2=braided suspension ropes)

    public static func suspensionRopeBridge(span: Double = 14.0) throws -> MeshHandle {
        let L = max(6.0, min(36.0, span))
        let deckW = 1.65
        let towerH = 3.2
        let sag = L * 0.095
        var b = Builder()

        // Twin Stone Anchor Portal Towers at x = -L/2 and +L/2 (slot 0)
        for sx in [-1.0, 1.0] {
            let tx = sx * L * 0.5
            for sz in [-1.0, 1.0] {
                b.addBox(center: SIMD3(tx, towerH * 0.5, sz * (deckW * 0.62)), size: SIMD3(0.75, towerH, 0.65), slot: 0)
            }
            // Cross stone cap lintel above tower piers
            b.addBox(center: SIMD3(tx, towerH + 0.18, 0), size: SIMD3(0.84, 0.36, deckW * 1.55), slot: 0)
        }

        // Sagging Catenary Timber Deck Planks + Left/Right Main Handrail Ropes & Vertical Suspenders!
        let nPlanks = max(14, Int(round(L * 2.1)))
        var prevDeckL: SIMD3<Double>?
        var prevDeckR: SIMD3<Double>?
        var prevRailL: SIMD3<Double>?
        var prevRailR: SIMD3<Double>?

        for i in 0...nPlanks {
            let u = Double(i) / Double(nPlanks) // 0..1
            let x = (u - 0.5) * L
            let s = 4.0 * u * (1.0 - u) // 0 at towers, 1 at midspan
            let deckY = 0.85 - sag * s
            let railY = (towerH - 0.35) - (sag * 1.25) * s

            let dL = SIMD3<Double>(x, deckY, -deckW * 0.52)
            let dR = SIMD3<Double>(x, deckY,  deckW * 0.52)
            let rL = SIMD3<Double>(x, railY, -deckW * 0.56)
            let rR = SIMD3<Double>(x, railY,  deckW * 0.56)

            if i < nPlanks {
                let plankX = x + (L / Double(nPlanks)) * 0.5
                b.addBox(center: SIMD3(plankX, deckY, 0), size: SIMD3((L / Double(nPlanks)) * 0.78, 0.08, deckW), slot: 1)
            }
            if let pDL = prevDeckL, let pDR = prevDeckR, let pRL = prevRailL, let pRR = prevRailR {
                b.addTube(from: pDL, to: dL, rA: 0.048, rB: 0.048, sides: 6, slot: 2)
                b.addTube(from: pDR, to: dR, rA: 0.048, rB: 0.048, sides: 6, slot: 2)
                b.addTube(from: pRL, to: rL, rA: 0.055, rB: 0.055, sides: 6, slot: 2)
                b.addTube(from: pRR, to: rR, rA: 0.055, rB: 0.055, sides: 6, slot: 2)
            }
            if i % 2 == 0 {
                b.addTube(from: dL, to: rL, rA: 0.022, rB: 0.022, sides: 5, slot: 2)
                b.addTube(from: dR, to: rR, rA: 0.022, rB: 0.022, sides: 5, slot: 2)
            }
            prevDeckL = dL; prevDeckR = dR; prevRailL = rL; prevRailR = rR
        }

        return try b.build()
    }
}
