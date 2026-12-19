import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.1 Palace & Grand Library Architectural Generators
// Watertight, manifold Versailles Grand Bookshelf & Carved Marble Fireplace
// ============================================================================

public enum PalaceAtelierGenerators {

    /// Generates a watertight, manifold 3-slot Versailles / Victorian Grand Library Bookshelf resting on Y = 0, facing +Z.
    /// - Slot 0: Carved walnut cabinet frame, stepped plinth base, fluted Ionic side pilasters, back panel, thick shelves & deep overhanging crown cornice.
    /// - Slot 1: Deterministically varied rows of upright, leaning & stacked leather-bound library volumes with embossed spine bands across every tier.
    /// - Slot 2: Gilded brass rolling library ladder rail, angled rolling ladder with rungs & decorative brass bookends.
    public static func grandBookshelf(
        width: Double = 2.6,
        height: Double = 3.2,
        depth: Double = 0.54,
        tiers: Int = 5
    ) throws -> MeshHandle {
        let W = max(1.0, min(width, 10.0))
        let H = max(1.4, min(height, 10.0))
        let D = max(0.30, min(depth, 1.8))
        let shelfCount = max(3, min(tiers, 8))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, tiltZ: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(tiltZ), s = sin(tiltZ)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                let rx = p.x * c - p.y * s
                let ry = p.x * s + p.y * c
                positions.append(center + SIMD3(rx, ry, p.z))
            }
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
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot); faceSmooth.append(false)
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

        // --- Slot 0: Carved Walnut Cabinet Frame ---
        let plinthH = H * 0.065
        let crownH = H * 0.085
        let sideW = max(0.08, W * 0.055)
        let backThick = D * 0.10
        let shelfThick = max(0.032, H * 0.014)

        // Stepped plinth base
        appendBox(center: SIMD3(0, plinthH * 0.40, 0.015), size: SIMD3(W * 1.03, plinthH * 0.80, D * 1.06), slot: 0)
        appendBox(center: SIMD3(0, plinthH * 0.90, 0.008), size: SIMD3(W * 1.005, plinthH * 0.22, D * 1.02), slot: 0)

        // Full solid back panel
        let bodyH = H - plinthH - crownH
        let bodyMidY = plinthH + bodyH * 0.5
        appendBox(center: SIMD3(0, bodyMidY, -D * 0.5 + backThick * 0.5), size: SIMD3(W - sideW * 0.4, bodyH + 0.01, backThick), slot: 0)

        // Left & right side walls + fluted front pilasters with base/capital moldings
        for sx in [-1.0, 1.0] {
            let xSide = sx * (W * 0.5 - sideW * 0.5)
            appendBox(center: SIMD3(xSide, bodyMidY, 0), size: SIMD3(sideW, bodyH, D), slot: 0)
            // Raised fluted pilaster front
            appendBox(center: SIMD3(xSide, bodyMidY, D * 0.5 + 0.014), size: SIMD3(sideW * 0.86, bodyH * 0.96, 0.032), slot: 0)
            // Capital & base trim blocks
            appendBox(center: SIMD3(xSide, plinthH + 0.045, D * 0.5 + 0.022), size: SIMD3(sideW * 1.05, 0.09, 0.045), slot: 0)
            appendBox(center: SIMD3(xSide, H - crownH - 0.055, D * 0.5 + 0.024), size: SIMD3(sideW * 1.08, 0.11, 0.050), slot: 0)
        }
        // Center vertical divider stiles if wide (>= 2.1m)
        let hasCenterStile = W >= 2.1
        let centerStileW = sideW * 0.72
        if hasCenterStile {
            appendBox(center: SIMD3(0, bodyMidY, -0.01), size: SIMD3(centerStileW, bodyH, D * 0.92), slot: 0)
            appendBox(center: SIMD3(0, bodyMidY, D * 0.5 + 0.008), size: SIMD3(centerStileW * 0.85, bodyH * 0.96, 0.022), slot: 0)
        }

        // Stepped overhanging Versailles crown cornice
        let crownY0 = H - crownH
        appendBox(center: SIMD3(0, crownY0 + crownH * 0.22, 0.016), size: SIMD3(W * 1.02, crownH * 0.44, D * 1.06), slot: 0)
        appendBox(center: SIMD3(0, crownY0 + crownH * 0.58, 0.034), size: SIMD3(W * 1.06, crownH * 0.30, D * 1.13), slot: 0)
        appendBox(center: SIMD3(0, crownY0 + crownH * 0.86, 0.048), size: SIMD3(W * 1.09, crownH * 0.28, D * 1.18), slot: 0)

        // Horizontal shelves + populated leather-bound books (Slot 1)
        let innerW = W - 2.0 * sideW
        let tierSpan = bodyH / Double(shelfCount)
        let shelfD = D - backThick - 0.012
        let shelfZ = -D * 0.5 + backThick + shelfD * 0.5

        var rng: UInt64 = 0x517CC1B727220A95
        func nextRand() -> Double {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            return Double((rng >> 33) & 0xFFFF) / 65535.0
        }

        let bays: [(Double, Double)] = hasCenterStile
            ? [(-W * 0.5 + sideW + 0.012, -centerStileW * 0.5 - 0.012),
               (centerStileW * 0.5 + 0.012, W * 0.5 - sideW - 0.012)]
            : [(-innerW * 0.5 + 0.012, innerW * 0.5 - 0.012)]

        for t in 0..<shelfCount {
            let shelfTopY = plinthH + Double(t) * tierSpan + shelfThick
            if t > 0 {
                appendBox(center: SIMD3(0, shelfTopY - shelfThick * 0.5, shelfZ), size: SIMD3(innerW + 0.01, shelfThick, shelfD), slot: 0)
            }
            let clearH = tierSpan - shelfThick - 0.025
            for (bayIdx, bay) in bays.enumerated() {
                var cursor = bay.0 + 0.018
                let bayEnd = bay.1 - 0.018
                // Occasional horizontal book stack at one end of select tiers
                let hasStack = ((t + bayIdx) % 3 == 1)
                let stackLimit = hasStack ? (bayEnd - 0.26) : bayEnd

                while cursor < stackLimit - 0.048 {
                    let bThick = 0.024 + nextRand() * 0.032
                    if cursor + bThick > stackLimit { break }
                    let bHeight = clearH * (0.64 + nextRand() * 0.25)
                    let bDepth = shelfD * (0.64 + nextRand() * 0.18)
                    let zOffset = shelfZ + (shelfD * 0.5 - bDepth * 0.5) - 0.022 - nextRand() * 0.025
                    let xCenter = cursor + bThick * 0.5
                    let yCenter = shelfTopY + bHeight * 0.5
                    appendBox(center: SIMD3(xCenter, yCenter, zOffset), size: SIMD3(bThick * 0.94, bHeight, bDepth), slot: 1)
                    // Raised gold-stamped spine bands on taller folios
                    if bHeight > clearH * 0.76 && bThick > 0.036 {
                        for frac in [0.24, 0.76] {
                            appendBox(
                                center: SIMD3(xCenter, shelfTopY + bHeight * frac, zOffset + bDepth * 0.5 + 0.003),
                                size: SIMD3(bThick * 0.88, 0.008, 0.006),
                                slot: 2
                            )
                        }
                    }
                    cursor += bThick + 0.002
                }

                // Leaning final volume + brass pyramid bookend or horizontal folio stack
                if hasStack {
                    var stackY = shelfTopY
                    for k in 0..<3 {
                        let sh = 0.036 + nextRand() * 0.014
                        let sw = 0.20 - Double(k) * 0.014
                        let sd = shelfD * 0.70
                        appendBox(center: SIMD3(bayEnd - 0.12, stackY + sh * 0.5, shelfZ + 0.01), size: SIMD3(sw, sh, sd), slot: 1)
                        stackY += sh + 0.001
                    }
                } else if cursor + 0.09 < bayEnd {
                    let bH = clearH * 0.74
                    let bD = shelfD * 0.72
                    appendBox(center: SIMD3(cursor + 0.055, shelfTopY + bH * 0.48, shelfZ + 0.02), size: SIMD3(0.032, bH, bD), tiltZ: -0.22, slot: 1)
                    // Brass L-bookend
                    appendBox(center: SIMD3(bayEnd - 0.03, shelfTopY + 0.055, shelfZ + 0.03), size: SIMD3(0.045, 0.11, 0.11), slot: 2)
                }
            }
        }

        // --- Slot 2: Gilded Brass Rolling Library Ladder & Top Rail ---
        let railY = H - crownH - 0.055
        let railZ = D * 0.5 + 0.078
        appendCylinder(p0: SIMD3(-W * 0.49, railY, railZ), p1: SIMD3(W * 0.49, railY, railZ), r0: 0.014, r1: 0.014, sides: 12, slot: 2)
        // Wall rail brackets
        for bx in [-W * 0.42, 0.0, W * 0.42] {
            appendCylinder(p0: SIMD3(bx, railY, D * 0.5), p1: SIMD3(bx, railY, railZ), r0: 0.010, r1: 0.010, sides: 10, slot: 2)
        }
        // Angled rolling ladder positioned stylishly to the right side of the bookcase
        let ladX = W * 0.24
        let ladW = min(0.36, W * 0.16)
        let footZ = railZ + H * 0.17
        for sx in [-1.0, 1.0] {
            let x = ladX + sx * ladW * 0.5
            let pBot = SIMD3(x, 0.01, footZ)
            let pTop = SIMD3(x, railY + 0.02, railZ)
            appendCylinder(p0: pBot, p1: pTop, r0: 0.016, r1: 0.015, sides: 10, slot: 2)
            // Brass top hook collar around rolling rail
            appendCylinder(p0: SIMD3(x, railY, railZ - 0.025), p1: SIMD3(x, railY, railZ + 0.025), r0: 0.022, r1: 0.022, sides: 10, slot: 2)
            // Floor wheel caster foot
            appendCylinder(p0: SIMD3(x - 0.012, 0.024, footZ), p1: SIMD3(x + 0.012, 0.024, footZ), r0: 0.024, r1: 0.024, sides: 10, slot: 2)
        }
        let rungCount = max(5, Int(H / 0.34))
        for r in 1...rungCount {
            let frac = Double(r) / Double(rungCount + 1)
            let ry = 0.04 + frac * (railY - 0.14)
            let rz = footZ + frac * (railZ - footZ)
            appendBox(center: SIMD3(ladX, ry, rz), size: SIMD3(ladW - 0.015, 0.018, 0.046), slot: 2)
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSmooth.count && faceSmooth[idx]) ? fid : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Carved Carrara Marble Palace Fireplace & Blazing Hearth resting on Y = 0, facing +Z.
    /// - Slot 0: Sculpted marble hearth slab, fluted Ionic jamb pilasters, lintel frieze with trapezoidal keystone, overhanging molded mantelshelf & arched overmantel surround.
    /// - Slot 1: Cast-iron fireback & covings, forged iron grate bars, twin finial andirons & stacked rustic hearth firewood logs.
    /// - Slot 2: Sculpted glowing ember coal bed & flickering upward-tapered fire tongues (for blazing warm emissive hearth firelight!).
    public static func ornateFireplace(
        width: Double = 2.4,
        height: Double = 2.6,
        depth: Double = 0.72
    ) throws -> MeshHandle {
        let W = max(1.2, min(width, 8.0))
        let H = max(1.4, min(height, 8.0))
        let D = max(0.45, min(depth, 2.4))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, rotY: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(rotY), s = sin(rotY)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                let rx = p.x * c + p.z * s
                let rz = -p.x * s + p.z * c
                positions.append(center + SIMD3(rx, p.y, rz))
            }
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
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot); faceSmooth.append(false)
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

        func appendSphere(center: SIMD3<Double>, rx: Double, ry: Double, rz: Double, rings: Int, sectors: Int, slot: UInt32) {
            let topIdx = UInt32(positions.count)
            positions.append(center + SIMD3(0, ry, 0))
            let botIdx = UInt32(positions.count)
            positions.append(center + SIMD3(0, -ry, 0))
            var ringStarts: [UInt32] = []
            for r in 1..<rings {
                let phi = (Double(r) / Double(rings)) * .pi
                let sp = sin(phi), cp = cos(phi)
                ringStarts.append(UInt32(positions.count))
                for s in 0..<sectors {
                    let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                    positions.append(center + SIMD3(cos(th) * sp * rx, cp * ry, sin(th) * sp * rz))
                }
            }
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, ringStarts[0] + UInt32(sn), ringStarts[0] + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,1), SIMD2(1,0.8), SIMD2(0,0.8)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
            for r in 0..<(ringStarts.count - 1) {
                let r0 = ringStarts[r], r1 = ringStarts[r + 1]
                for s in 0..<sectors {
                    let sn = (s + 1) % sectors
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            let lastR = ringStarts[ringStarts.count - 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botIdx, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0), SIMD2(0,0.2), SIMD2(1,0.2)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
        }

        // Proportions
        let hearthH = 0.085
        let mantelY = H * 0.56
        let fireW = W * 0.52
        let fireH = mantelY - hearthH - H * 0.12
        let jambW = (W - fireW) * 0.5

        // --- Slot 0: Sculpted Carrara Marble Surround ---
        // Extended stepped hearth slab
        appendBox(center: SIMD3(0, hearthH * 0.5, D * 0.24), size: SIMD3(W * 1.16, hearthH, D * 1.48), slot: 0)

        // Left & right marble jambs with fluted Ionic columns
        let jambBodyH = mantelY - hearthH - H * 0.075
        let jambMidY = hearthH + jambBodyH * 0.5
        for sx in [-1.0, 1.0] {
            let xJ = sx * (fireW * 0.5 + jambW * 0.5)
            appendBox(center: SIMD3(xJ, jambMidY, 0), size: SIMD3(jambW, jambBodyH, D), slot: 0)
            // Plinth & capital blocks
            appendBox(center: SIMD3(xJ, hearthH + 0.075, D * 0.5 + 0.03), size: SIMD3(jambW * 0.96, 0.15, 0.12), slot: 0)
            appendBox(center: SIMD3(xJ, hearthH + jambBodyH - 0.075, D * 0.5 + 0.035), size: SIMD3(jambW * 1.02, 0.15, 0.13), slot: 0)
            // Engaged marble column on front of each jamb
            let colR = min(jambW * 0.28, 0.11)
            appendCylinder(
                p0: SIMD3(xJ, hearthH + 0.15, D * 0.5 + 0.03),
                p1: SIMD3(xJ, hearthH + jambBodyH - 0.15, D * 0.5 + 0.03),
                r0: colR, r1: colR * 0.92, sides: 16, slot: 0
            )
        }

        // Carved marble lintel frieze + raised keystone medallion
        let lintelH = (mantelY - H * 0.055) - (hearthH + fireH)
        let lintelMidY = hearthH + fireH + lintelH * 0.5
        appendBox(center: SIMD3(0, lintelMidY, 0.015), size: SIMD3(W * 1.01, lintelH, D * 1.04), slot: 0)
        // Raised carved trapezoidal keystone
        appendBox(center: SIMD3(0, lintelMidY, D * 0.5 + 0.042), size: SIMD3(fireW * 0.18, lintelH * 0.88, 0.065), slot: 0)
        // Recessed frieze side tablets
        for sx in [-1.0, 1.0] {
            appendBox(center: SIMD3(sx * fireW * 0.30, lintelMidY, D * 0.5 + 0.030), size: SIMD3(fireW * 0.32, lintelH * 0.52, 0.035), slot: 0)
        }

        // Deeply overhanging stepped mantelshelf
        let shelfH = H * 0.058
        appendBox(center: SIMD3(0, mantelY - shelfH * 0.65, 0.055), size: SIMD3(W * 1.07, shelfH * 0.55, D * 1.15), slot: 0)
        appendBox(center: SIMD3(0, mantelY - shelfH * 0.15, 0.085), size: SIMD3(W * 1.13, shelfH * 0.55, D * 1.24), slot: 0)

        // Overmantel chimney breast & framed portrait/mirror surround above mantelshelf
        let overH = H - mantelY
        let overMidY = mantelY + overH * 0.5
        let overW = W * 0.90
        let overD = D * 0.72
        appendBox(center: SIMD3(0, overMidY, -D * 0.5 + overD * 0.5), size: SIMD3(overW, overH, overD), slot: 0)
        // Raised decorative frame rails on front of overmantel
        let frameZ = -D * 0.5 + overD + 0.025
        let frameT = 0.085
        appendBox(center: SIMD3(0, mantelY + overH - frameT * 0.5, frameZ), size: SIMD3(overW * 0.82, frameT, 0.055), slot: 0)
        appendBox(center: SIMD3(0, mantelY + frameT * 0.6, frameZ), size: SIMD3(overW * 0.82, frameT, 0.055), slot: 0)
        for sx in [-1.0, 1.0] {
            appendBox(center: SIMD3(sx * (overW * 0.41 - frameT * 0.5), overMidY, frameZ), size: SIMD3(frameT, overH * 0.92, 0.055), slot: 0)
        }
        // Top chimney cornice cap
        appendBox(center: SIMD3(0, H - 0.04, -D * 0.5 + overD * 0.5 + 0.03), size: SIMD3(overW * 1.06, 0.085, overD * 1.12), slot: 0)

        // --- Slot 1: Cast-Iron Fireback, Grate, Twin Andirons & Hearth Firewood ---
        let boxBackZ = -D * 0.5 + 0.06
        appendBox(center: SIMD3(0, hearthH + fireH * 0.5, boxBackZ), size: SIMD3(fireW + 0.06, fireH + 0.04, 0.08), slot: 1)
        // Firebox ceiling hood
        appendBox(center: SIMD3(0, hearthH + fireH + 0.015, -0.02), size: SIMD3(fireW + 0.06, 0.05, D * 0.85), slot: 1)
        // Forged iron basket grate
        let grateW = fireW * 0.68
        let grateD = D * 0.50
        let grateY = hearthH + 0.11
        let grateZ = 0.03
        appendBox(center: SIMD3(0, grateY, grateZ), size: SIMD3(grateW, 0.026, grateD), slot: 1)
        for k in 0..<7 {
            let fx = -grateW * 0.46 + (Double(k) / 6.0) * grateW * 0.92
            appendCylinder(p0: SIMD3(fx, grateY, grateZ + grateD * 0.5), p1: SIMD3(fx, grateY + 0.15, grateZ + grateD * 0.5 + 0.025), r0: 0.011, r1: 0.009, sides: 8, slot: 1)
        }
        // Twin brass/iron finial andiron dogs
        for sx in [-1.0, 1.0] {
            let ax = sx * (grateW * 0.54)
            let az = grateZ + grateD * 0.5 + 0.09
            appendCylinder(p0: SIMD3(ax, hearthH, az), p1: SIMD3(ax, hearthH + 0.34, az), r0: 0.028, r1: 0.020, sides: 12, slot: 1)
            appendSphere(center: SIMD3(ax, hearthH + 0.38, az), rx: 0.046, ry: 0.046, rz: 0.046, rings: 8, sectors: 12, slot: 1)
            // Horizontal bar back into firebox
            appendCylinder(p0: SIMD3(ax, hearthH + 0.10, az), p1: SIMD3(ax, hearthH + 0.10, boxBackZ + 0.08), r0: 0.018, r1: 0.018, sides: 8, slot: 1)
        }
        // Stacked split firewood logs on grate
        appendCylinder(p0: SIMD3(-grateW * 0.42, grateY + 0.06, grateZ + 0.04), p1: SIMD3(grateW * 0.42, grateY + 0.06, grateZ + 0.02), r0: 0.058, r1: 0.052, sides: 10, slot: 1)
        appendCylinder(p0: SIMD3(-grateW * 0.38, grateY + 0.07, grateZ - 0.07), p1: SIMD3(grateW * 0.40, grateY + 0.08, grateZ - 0.05), r0: 0.055, r1: 0.058, sides: 10, slot: 1)
        appendCylinder(p0: SIMD3(-grateW * 0.28, grateY + 0.14, grateZ - 0.04), p1: SIMD3(grateW * 0.26, grateY + 0.19, grateZ + 0.06), r0: 0.048, r1: 0.044, sides: 10, slot: 1)

        // --- Slot 2: Blazing Glowing Ember Bed & Sculpted Fire Tongues ---
        appendSphere(center: SIMD3(0, grateY + 0.05, grateZ), rx: grateW * 0.38, ry: 0.055, rz: grateD * 0.34, rings: 8, sectors: 14, slot: 2)
        let tongues: [(Double, Double, Double, Double, Double)] = [
            ( 0.00, 0.00, 0.10, 0.40,  0.03),
            (-0.14, 0.02, 0.08, 0.30, -0.04),
            ( 0.13, 0.01, 0.08, 0.32,  0.05),
            (-0.06, -0.04, 0.07, 0.35, 0.02),
            ( 0.07, -0.03, 0.07, 0.28, -0.03)
        ]
        for (fx, fz, rad, fh, sway) in tongues {
            let p0 = SIMD3(fx * fireW * 0.7, grateY + 0.09, grateZ + fz)
            let pMid = SIMD3(fx * fireW * 0.7 + sway * 0.5, grateY + 0.09 + fh * 0.55, grateZ + fz)
            let pTip = SIMD3(fx * fireW * 0.7 + sway, grateY + 0.09 + fh, grateZ + fz - 0.02)
            appendCylinder(p0: p0, p1: pMid, r0: rad, r1: rad * 0.62, sides: 10, slot: 2)
            appendCylinder(p0: pMid, p1: pTip, r0: rad * 0.62, r1: 0.006, sides: 10, slot: 2)
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSmooth.count && faceSmooth[idx]) ? fid : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }
}
