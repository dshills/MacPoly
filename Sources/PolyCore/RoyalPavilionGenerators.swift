import Foundation
import simd
import PolyGeometry

// ============================================================================
// V6.0 Grand Milestone Royal Pavilion & Studio Stage Generators
// Watertight, manifold Art-Nouveau Gazebo, Imperial Moon Bridge & Studio Cyclorama
// ============================================================================

public enum RoyalPavilionGenerators {

    /// Generates a watertight, manifold 3-slot Belle-Époque / Alhambra Octagonal Pavilion Gazebo resting on Y = 0.
    /// - Slot 0: Two-tier stepped octagonal marble dais, 8 column plinths & 6 carved parapet balustrade walls (open ±Z entrances).
    /// - Slot 1: 8 slender pavilion columns with base/capital collars, octagonal frieze ring, 8 decorative scroll arch ribs & suspended central lantern rod.
    /// - Slot 2: Ribbed curved ogee/bell cupola dome roof crowned with a slender spire finial.
    public static func artNouveauGazebo(
        radius: Double = 2.6,
        height: Double = 4.8
    ) throws -> MeshHandle {
        let R = max(1.0, min(radius, 12.0))
        let H = max(2.2, min(height, 18.0))
        let daisH = min(0.36, H * 0.085)
        let eaveY = H * 0.60

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, smooth: Bool = true) {
            let axis = p1 - p0
            let len = simd_length(axis)
            guard len > 1e-6 else { return }
            let dir = axis / len
            let upRef = abs(dir.y) < 0.92 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let right = simd_normalize(simd_cross(upRef, dir))
            let fwd = simd_cross(dir, right)
            let c0 = UInt32(positions.count); positions.append(p0)
            let c1 = UInt32(positions.count); positions.append(p1)
            let ring0 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p0 + (right * cos(a) + fwd * sin(a)) * r0)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p1 + (right * cos(a) + fwd * sin(a)) * r1)
            }
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(smooth)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendOrientedBeam(p0: SIMD3<Double>, p1: SIMD3<Double>, width: Double, height: Double, slot: UInt32) {
            let axis = p1 - p0
            let len = simd_length(axis)
            guard len > 1e-6 else { return }
            let dir = axis / len
            let upRef = abs(dir.y) < 0.95 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let side = simd_normalize(simd_cross(upRef, dir)) * (width * 0.5)
            let up = simd_normalize(simd_cross(dir, side)) * (height * 0.5)
            let base = UInt32(positions.count)
            let corners: [SIMD3<Double>] = [
                p0 - side - up, p0 + side - up, p0 + side + up, p0 - side + up,
                p1 - side - up, p1 + side - up, p1 + side + up, p1 - side + up
            ]
            for c in corners { positions.append(c) }
            let quads: [[UInt32]] = [
                [base+0, base+3, base+2, base+1],
                [base+4, base+5, base+6, base+7],
                [base+0, base+1, base+5, base+4],
                [base+3, base+7, base+6, base+2],
                [base+0, base+4, base+7, base+3],
                [base+1, base+2, base+6, base+5]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4); faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs); faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Two-Tier Stepped Octagonal Marble Dais (Slot 0)
        appendCylinder(p0: SIMD3(0, 0, 0), p1: SIMD3(0, daisH * 0.5, 0), r0: R * 1.16, r1: R * 1.14, sides: 8, slot: 0, smooth: false)
        appendCylinder(p0: SIMD3(0, daisH * 0.5, 0), p1: SIMD3(0, daisH, 0), r0: R * 1.04, r1: R * 1.02, sides: 8, slot: 0, smooth: false)

        // 2. Eight Slender Columns, Plinths, Balustrades (open ±Z entrances) & Decorative Upper Arches (Slots 0 & 1)
        let colCount = 8
        let colR = R * 0.88
        var colPts: [SIMD3<Double>] = []
        for k in 0..<colCount {
            // Offset by pi/8 so sides 1 (+Z) and 5 (-Z) are flat cardinal entrances!
            let a = (Double(k) + 0.5) / Double(colCount) * 2.0 * .pi
            let p = SIMD3<Double>(cos(a) * colR, daisH, sin(a) * colR)
            colPts.append(p)
            // Marble plinth pedestal (Slot 0)
            appendCylinder(p0: p, p1: p + SIMD3(0, 0.24, 0), r0: R * 0.082, r1: R * 0.072, sides: 8, slot: 0, smooth: false)
            // Slender iron/bronze column shaft + capital collar (Slot 1)
            appendCylinder(p0: p + SIMD3(0, 0.24, 0), p1: SIMD3(p.x, eaveY - 0.14, p.z), r0: R * 0.046, r1: R * 0.040, sides: 12, slot: 1)
            appendCylinder(p0: SIMD3(p.x, eaveY - 0.16, p.z), p1: SIMD3(p.x, eaveY, p.z), r0: R * 0.044, r1: R * 0.078, sides: 12, slot: 1)
        }

        for k in 0..<colCount {
            let pA = colPts[k]
            let pB = colPts[(k + 1) % colCount]
            // Upper octagonal eave frieze beam (Slot 1)
            appendOrientedBeam(
                p0: SIMD3(pA.x, eaveY + 0.06, pA.z),
                p1: SIMD3(pB.x, eaveY + 0.06, pB.z),
                width: R * 0.11, height: 0.16, slot: 1
            )
            // Decorative arched wrought-iron filigree spandrel ribs under the frieze (Slot 1)
            let archSteps = 6
            let archDrop = (eaveY - daisH) * 0.24
            for s in 0..<archSteps {
                let t0 = Double(s) / Double(archSteps)
                let t1 = Double(s + 1) / Double(archSteps)
                let q0 = simd_mix(pA, pB, SIMD3(repeating: t0))
                let q1 = simd_mix(pA, pB, SIMD3(repeating: t1))
                let y0 = eaveY - 0.02 - archDrop * (1.0 - sin(t0 * .pi))
                let y1 = eaveY - 0.02 - archDrop * (1.0 - sin(t1 * .pi))
                appendCylinder(p0: SIMD3(q0.x, y0, q0.z), p1: SIMD3(q1.x, y1, q1.z), r0: R * 0.020, r1: R * 0.020, sides: 8, slot: 1)
            }
            // Leave sides k=1 (+Z) and k=5 (-Z) open as welcoming entryways; build stone balustrades on the other 6 sides!
            if k != 1 && k != 5 {
                let railH = daisH + 0.72
                appendOrientedBeam(p0: SIMD3(pA.x, daisH + 0.12, pA.z), p1: SIMD3(pB.x, daisH + 0.12, pB.z), width: R * 0.07, height: 0.20, slot: 0)
                appendOrientedBeam(p0: SIMD3(pA.x, railH, pA.z), p1: SIMD3(pB.x, railH, pB.z), width: R * 0.085, height: 0.08, slot: 0)
                for b in 1...4 {
                    let t = Double(b) / 5.0
                    let bp = simd_mix(pA, pB, SIMD3(repeating: t))
                    appendCylinder(p0: SIMD3(bp.x, daisH + 0.20, bp.z), p1: SIMD3(bp.x, railH, bp.z), r0: R * 0.024, r1: R * 0.020, sides: 8, slot: 1)
                }
            }
        }

        // 3. Curved Scalloped Ogee Cupola Dome Roof (Slot 2) — closed manifold revolved shell
        let domeBaseY = eaveY + 0.12
        let domeH = H - domeBaseY - H * 0.10
        let rings = 12
        let sides = 24
        let botCenter = UInt32(positions.count); positions.append(SIMD3(0, domeBaseY, 0))
        let topCenter = UInt32(positions.count); positions.append(SIMD3(0, domeBaseY + domeH, 0))
        var domeRings: [UInt32] = []
        for r in 0...rings {
            let t = Double(r) / Double(rings)
            // Classic Belle-Époque curved bell/ogee dome silhouette
            let rad: Double
            if r == rings {
                rad = R * 0.06
            } else {
                let bell = cos(t * .pi * 0.5)
                let ogee = pow(bell, 0.82) * (1.0 + 0.08 * sin(t * .pi * 2.0))
                rad = max(R * 0.06, R * 1.06 * ogee)
            }
            let y = domeBaseY + domeH * pow(t, 0.88)
            let rStart = UInt32(positions.count)
            domeRings.append(rStart)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                let rib = 1.0 + 0.025 * abs(cos(a * 4.0))
                positions.append(SIMD3(cos(a) * rad * rib, y, sin(a) * rad * rib))
            }
        }
        for r in 0..<rings {
            let r0 = domeRings[r], r1 = domeRings[r + 1]
            let v0 = Float(r) / Float(rings), v1 = Float(r + 1) / Float(rings)
            for s in 0..<sides {
                let sn = (s + 1) % sides
                let u0 = Float(s) / Float(sides), u1 = Float(s + 1) / Float(sides)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                faceSlots.append(2); faceSmooth.append(true)
            }
        }
        for s in 0..<sides {
            let sn = (s + 1) % sides
            faceCounts.append(3)
            faceIndices.append(contentsOf: [botCenter, domeRings[0] + UInt32(sn), domeRings[0] + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 0), SIMD2(0, 0)])
            faceSlots.append(2); faceSmooth.append(false)

            faceCounts.append(3)
            faceIndices.append(contentsOf: [topCenter, domeRings[rings] + UInt32(s), domeRings[rings] + UInt32(sn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 1), SIMD2(1, 1)])
            faceSlots.append(2); faceSmooth.append(false)
        }
        // Spire finial crown atop cupola + suspended central pendant rod (Slot 1)
        appendCylinder(p0: SIMD3(0, domeBaseY + domeH - 0.04, 0), p1: SIMD3(0, H, 0), r0: R * 0.065, r1: R * 0.010, sides: 12, slot: 1)
        appendCylinder(p0: SIMD3(0, domeBaseY, 0), p1: SIMD3(0, eaveY - 0.55, 0), r0: R * 0.016, r1: R * 0.016, sides: 8, slot: 1)

        var mesh = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get().mesh
        mesh = try mesh.recalculateNormals(outward: true).get().mesh
        let faceIDs = mesh.faces.map(\.id)
        for slotIdx in UInt32(0)...UInt32(2) {
            let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
            if !matching.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
            }
        }
        let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Imperial Japanese Moon-Arch Timber Footbridge (Taiko-bashi) resting on Y = 0, spanning along X.
    /// - Slot 0: Curved planked timber arched deck, underside structural arch beams & stone bank abutments.
    /// - Slot 1: Sweeping vermilion-lacquered curved top & middle railings + 14 carved square balustrade posts.
    /// - Slot 2: 14 turned gilded bronze Giboshi onion-cap finials crowning every post & center bridge crest medallions.
    public static func japanesePagodaBridge(
        span: Double = 6.8,
        width: Double = 2.0,
        archHeight: Double = 1.45
    ) throws -> MeshHandle {
        let L = max(2.5, min(span, 24.0))
        let W = max(0.9, min(width, 8.0))
        let H = max(0.35, min(archHeight, 8.0))
        let halfL = L * 0.5
        let halfW = W * 0.5
        let deckThick = max(0.14, L * 0.028)

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func archY(_ t: Double) -> Double {
            // Smooth elevated Taiko-bashi moon curve resting at y = deckThick at ends, peaking at H + deckThick
            return deckThick + H * pow(sin(t * .pi), 1.25)
        }

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts { positions.append(center + p) }
            let quads: [[UInt32]] = [
                [base+0, base+3, base+2, base+1],
                [base+4, base+5, base+6, base+7],
                [base+0, base+1, base+5, base+4],
                [base+3, base+7, base+6, base+2],
                [base+0, base+4, base+7, base+3],
                [base+1, base+2, base+6, base+5]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                faceCounts.append(4); faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs); faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32) {
            let axis = p1 - p0
            let len = simd_length(axis)
            guard len > 1e-6 else { return }
            let dir = axis / len
            let upRef = abs(dir.y) < 0.92 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let right = simd_normalize(simd_cross(upRef, dir))
            let fwd = simd_cross(dir, right)
            let c0 = UInt32(positions.count); positions.append(p0)
            let c1 = UInt32(positions.count); positions.append(p1)
            let ring0 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p0 + (right * cos(a) + fwd * sin(a)) * r0)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p1 + (right * cos(a) + fwd * sin(a)) * r1)
            }
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        /// Closed lofted curved rectangular ribbon along X (used for arched deck + curved top & mid handrails).
        func appendCurvedRibbon(
            stations: Int,
            zCenter: Double,
            zHalf: Double,
            yOffset: Double,
            thick: Double,
            slot: UInt32
        ) {
            var rings: [UInt32] = []
            for i in 0...stations {
                let t = Double(i) / Double(stations)
                let x = -halfL + t * L
                let yTop = archY(t) + yOffset
                let yBot = yTop - thick
                let base = UInt32(positions.count)
                rings.append(base)
                // 4 corners in YZ plane: 0=(-z,bot), 1=(+z,bot), 2=(+z,top), 3=(-z,top)
                positions.append(SIMD3(x, yBot, zCenter - zHalf))
                positions.append(SIMD3(x, yBot, zCenter + zHalf))
                positions.append(SIMD3(x, yTop, zCenter + zHalf))
                positions.append(SIMD3(x, yTop, zCenter - zHalf))
            }
            for i in 0..<stations {
                let r0 = rings[i], r1 = rings[i + 1]
                let u0 = Float(i) / Float(stations), u1 = Float(i + 1) / Float(stations)
                // Bottom, Front (+Z), Top, Back (-Z)
                let sidePairs: [(UInt32, UInt32)] = [(0, 1), (1, 2), (2, 3), (3, 0)]
                for (a, b) in sidePairs {
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + a, r1 + a, r1 + b, r0 + b])
                    cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                    faceSlots.append(slot); faceSmooth.append(false)
                }
            }
            // End caps at -X (rFirst) and +X (rLast) matching consistent manifold half-edge orientation
            let rFirst = rings[0]
            let rLast = rings[stations]
            faceCounts.append(4)
            faceIndices.append(contentsOf: [rFirst + 0, rFirst + 1, rFirst + 2, rFirst + 3])
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
            faceSlots.append(slot); faceSmooth.append(false)

            faceCounts.append(4)
            faceIndices.append(contentsOf: [rLast + 0, rLast + 3, rLast + 2, rLast + 1])
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
            faceSlots.append(slot); faceSmooth.append(false)
        }

        // 1. Curved Timber Arch Deck, Underside Beams & Bank Abutments (Slot 0)
        appendCurvedRibbon(stations: 20, zCenter: 0.0, zHalf: halfW, yOffset: 0.0, thick: deckThick, slot: 0)
        for zSign in [-1.0, 1.0] {
            appendCurvedRibbon(stations: 20, zCenter: zSign * (halfW - 0.14), zHalf: 0.08, yOffset: -deckThick, thick: deckThick * 1.15, slot: 0)
        }
        // Bank approach stone abutments resting cleanly on Y = 0
        for xSign in [-1.0, 1.0] {
            appendBox(center: SIMD3(xSign * (halfL + 0.14), deckThick * 0.55, 0), size: SIMD3(0.36, deckThick * 1.10, W * 1.12), slot: 0)
        }

        // 2. Sweeping Vermilion-Lacquered Curved Handrails, 14 Balustrade Posts & Gilded Giboshi Onion Finials (Slots 1 & 2)
        let railH = 0.88
        for zSign in [-1.0, 1.0] {
            let rz = zSign * (halfW - 0.07)
            // Sweeping top rail & mid rail (Slot 1 lacquer)
            appendCurvedRibbon(stations: 20, zCenter: rz, zHalf: 0.055, yOffset: railH, thick: 0.075, slot: 1)
            appendCurvedRibbon(stations: 20, zCenter: rz, zHalf: 0.040, yOffset: railH * 0.48, thick: 0.055, slot: 1)
            // 7 carved vertical posts per side = 14 posts total!
            let postCount = 7
            for p in 0..<postCount {
                let t = Double(p) / Double(postCount - 1)
                let px = -halfL + t * L
                let pyBase = archY(t) - 0.04
                let pyTop = pyBase + railH + 0.14
                appendBox(center: SIMD3(px, (pyBase + pyTop) * 0.5, rz), size: SIMD3(0.11, pyTop - pyBase, 0.11), slot: 1)
                // Ornate turned gilded bronze Giboshi onion finial cap (Slot 2)
                appendCylinder(p0: SIMD3(px, pyTop, rz), p1: SIMD3(px, pyTop + 0.07, rz), r0: 0.068, r1: 0.058, sides: 12, slot: 2)
                appendCylinder(p0: SIMD3(px, pyTop + 0.07, rz), p1: SIMD3(px, pyTop + 0.15, rz), r0: 0.058, r1: 0.072, sides: 12, slot: 2)
                appendCylinder(p0: SIMD3(px, pyTop + 0.15, rz), p1: SIMD3(px, pyTop + 0.24, rz), r0: 0.072, r1: 0.012, sides: 12, slot: 2)
            }
            // Center arch crest gilded medallion (Slot 2)
            appendCylinder(
                p0: SIMD3(0, archY(0.5) - deckThick * 0.5, rz + zSign * 0.05),
                p1: SIMD3(0, archY(0.5) - deckThick * 0.5, rz + zSign * 0.10),
                r0: 0.13, r1: 0.11, sides: 14, slot: 2
            )
        }

        var mesh = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get().mesh
        mesh = try mesh.recalculateNormals(outward: true).get().mesh
        let faceIDs = mesh.faces.map(\.id)
        for slotIdx in UInt32(0)...UInt32(2) {
            let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
            if !matching.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
            }
        }
        let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        return mesh
    }

    /// Generates a watertight thick seamless studio photography cyclorama L-curve sweep resting on Y = 0, facing +Z.
    public static func studioCycloramaBackdrop(
        width: Double = 14.0,
        depth: Double = 12.0,
        height: Double = 8.0,
        coveRadius: Double = 2.6
    ) throws -> MeshHandle {
        let W = max(2.0, min(width, 60.0))
        let D = max(2.0, min(depth, 60.0))
        let H = max(1.5, min(height, 40.0))
        let R = min(max(0.35, coveRadius), min(D * 0.45, H * 0.45))
        let halfW = W * 0.5
        let thick = 0.08

        // Profile polyline in YZ plane: front floor (+Z) -> curved cove at back (-Z) -> vertical back wall (+Y)
        var profile: [(y: Double, z: Double, ny: Double, nz: Double)] = []
        let frontZ = D * 0.5
        let backZ = -D * 0.5
        let coveCenterZ = backZ + R
        let coveCenterY = R

        // Front floor strip
        profile.append((y: 0.0, z: frontZ, ny: 1.0, nz: 0.0))
        profile.append((y: 0.0, z: coveCenterZ + (frontZ - coveCenterZ) * 0.5, ny: 1.0, nz: 0.0))
        // Smooth quarter-circle cove (12 segments)
        let coveSegs = 12
        for i in 0...coveSegs {
            let t = Double(i) / Double(coveSegs)
            let ang = -Double.pi * 0.5 - t * (Double.pi * 0.5) // -pi/2 (bottom) -> -pi (back)
            let z = coveCenterZ + cos(ang) * R
            let y = coveCenterY + sin(ang) * R
            let nz = -cos(ang)
            let ny = -sin(ang)
            profile.append((y: y, z: z, ny: ny, nz: nz))
        }
        // Vertical back wall up to H
        profile.append((y: H, z: backZ, ny: 0.0, nz: 1.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSmooth: [Bool] = []

        // Each profile station creates a 4-vertex closed loop across -halfW .. +halfW (front surface + offset back shell)
        var rings: [UInt32] = []
        for p in profile {
            let base = UInt32(positions.count)
            rings.append(base)
            // 0: (-W/2, front), 1: (+W/2, front), 2: (+W/2, back), 3: (-W/2, back)
            positions.append(SIMD3(-halfW, p.y, p.z))
            positions.append(SIMD3( halfW, p.y, p.z))
            positions.append(SIMD3( halfW, p.y - p.ny * thick, p.z - p.nz * thick))
            positions.append(SIMD3(-halfW, p.y - p.ny * thick, p.z - p.nz * thick))
        }
        for i in 0..<(profile.count - 1) {
            let r0 = rings[i], r1 = rings[i + 1]
            let v0 = Float(i) / Float(profile.count - 1), v1 = Float(i + 1) / Float(profile.count - 1)
            let pairs: [(UInt32, UInt32, Bool)] = [(0, 1, true), (1, 2, false), (2, 3, true), (3, 0, false)]
            for (a, b, sm) in pairs {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + a, r0 + b, r1 + b, r1 + a])
                cornerUVs.append(contentsOf: [SIMD2(0, v0), SIMD2(1, v0), SIMD2(1, v1), SIMD2(0, v1)])
                faceSmooth.append(sm)
            }
        }
        // End caps at front floor edge & top wall edge
        let r0 = rings[0], rL = rings[profile.count - 1]
        faceCounts.append(4)
        faceIndices.append(contentsOf: [r0 + 0, r0 + 3, r0 + 2, r0 + 1])
        cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
        faceSmooth.append(false)

        faceCounts.append(4)
        faceIndices.append(contentsOf: [rL + 0, rL + 1, rL + 2, rL + 3])
        cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
        faceSmooth.append(false)

        var mesh = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get().mesh
        mesh = try mesh.recalculateNormals(outward: true).get().mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        return mesh
    }
}
