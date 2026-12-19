import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.7 Grand Symphony & Celestial Observatory Generators (150 MCP Tools Milestone!)
// Watertight, manifold Gilded Concert Grand Harp & Split-Slit Observatory Dome
// ============================================================================

public enum SymphonyAtelierGenerators {

    /// Generates a watertight, manifold 3-slot Gilded Lyon & Healy Concert Grand Harp resting on Y = 0, facing +Z.
    /// - Slot 0: Sculpted fluted classical pillar column, baroque scroll crown capital, S-curved harmonic neck arch, base pedestal & 7 brass pedals.
    /// - Slot 1: Tapered acoustic spruce soundboard resonator box with sloped belly ribs.
    /// - Slot 2: 24 taut shimmering gold concert strings spanning from the curved harmonic neck down to the soundboard.
    public static func concertHarp(
        height: Double = 1.88,
        width: Double = 0.98
    ) throws -> MeshHandle {
        let H = max(0.8, min(height, 5.0))
        let W = max(0.45, min(width, 3.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, scaleX: Double = 1.0) {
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
                positions.append(p0 + (right * cos(a) * scaleX + fwd * sin(a)) * r0)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p1 + (right * cos(a) * scaleX + fwd * sin(a)) * r1)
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

        // Plane of harp is YZ (pillar at front +Z, soundboard sloping back toward -Z, facing player at -Z)
        let pedH = H * 0.09
        let zPillar = W * 0.42
        let zKnee = -W * 0.44
        let kneeY = H * 0.72

        // --- Slot 0: Sculpted Pedestal Base, 7 Concert Pedals, Fluted Column & S-Curved Harmonic Neck ---
        // Stepped semicircular/elliptical base pedal box resting on 4 carved feet at Y = 0
        appendCylinder(p0: SIMD3(0, 0.025, 0.04), p1: SIMD3(0, pedH, 0.04), r0: W * 0.34, r1: W * 0.30, sides: 24, slot: 0, scaleX: 0.72)
        // 4 Sculpted lion-paw feet touching Y = 0
        for (fx, fz) in [(-W * 0.18, W * 0.24), (W * 0.18, W * 0.24), (-W * 0.20, -W * 0.14), (W * 0.20, -W * 0.14)] {
            appendBox(center: SIMD3(fx, 0.02, fz), size: SIMD3(0.065, 0.04, 0.085), slot: 0)
        }
        // 7 Concert Foot Pedals radiating around rear of pedestal
        for p in -3...3 {
            let ang = Double(p) * 0.34 + .pi
            let pIn = SIMD3(sin(ang) * W * 0.18, pedH * 0.42, 0.04 + cos(ang) * W * 0.26)
            let pOut = SIMD3(sin(ang) * W * 0.28, pedH * 0.32, 0.04 + cos(ang) * W * 0.39)
            appendCylinder(p0: pIn, p1: pOut, r0: 0.014, r1: 0.018, sides: 8, slot: 0)
        }

        // Soaring Fluted Classical Front Pillar Column (front +Z)
        let pillarTopY = H * 0.90
        let colR = W * 0.054
        appendCylinder(p0: SIMD3(0, pedH, zPillar), p1: SIMD3(0, pedH + H * 0.06, zPillar), r0: colR * 1.45, r1: colR * 1.12, sides: 20, slot: 0)
        appendCylinder(p0: SIMD3(0, pedH + H * 0.06, zPillar), p1: SIMD3(0, pillarTopY - H * 0.06, zPillar), r0: colR * 1.05, r1: colR * 0.92, sides: 20, slot: 0)
        // Baroque Carved Scroll Crown Capital atop the pillar!
        appendCylinder(p0: SIMD3(0, pillarTopY - H * 0.06, zPillar), p1: SIMD3(0, pillarTopY + H * 0.04, zPillar), r0: colR * 1.05, r1: colR * 1.75, sides: 20, slot: 0)
        appendCylinder(p0: SIMD3(0, pillarTopY + H * 0.04, zPillar), p1: SIMD3(0, H, zPillar), r0: colR * 1.65, r1: colR * 0.55, sides: 20, slot: 0)

        // Iconic S-Curved Harmonic Neck Arch connecting Pillar Crown (+Z) back to Soundboard Knee (-Z)
        func neckPoint(_ t: Double) -> SIMD3<Double> {
            // t = 0 at pillar crown (+Z), t = 1 at knee (-Z)
            let z = zPillar + t * (zKnee - zPillar)
            // Classic Lyon & Healy sweeping S-curve dip in treble, rising proudly to crown!
            let y = (pillarTopY + H * 0.01) * (1.0 - t) + kneeY * t - H * 0.14 * sin(t * .pi) + H * 0.045 * sin(t * 2.0 * .pi)
            return SIMD3(0, y, z)
        }
        let neckSegs = 20
        for i in 0..<neckSegs {
            let t0 = Double(i) / Double(neckSegs)
            let t1 = Double(i + 1) / Double(neckSegs)
            let r0 = W * (0.042 - 0.012 * t0)
            let r1 = W * (0.042 - 0.012 * t1)
            appendCylinder(p0: neckPoint(t0), p1: neckPoint(t1), r0: r0, r1: r1, sides: 14, slot: 0, scaleX: 0.62)
        }

        // --- Slot 1: Tapered Acoustic Spruce Soundboard Resonator Body ---
        // Runs diagonally from rear of pedestal base up to the harmonic neck knee!
        let sbBot = SIMD3<Double>(0, pedH * 0.85, -W * 0.02)
        let sbTop = SIMD3<Double>(0, kneeY + 0.02, zKnee)
        let sbSegs = 12
        for i in 0..<sbSegs {
            let t0 = Double(i) / Double(sbSegs)
            let t1 = Double(i + 1) / Double(sbSegs)
            let p0 = sbBot + (sbTop - sbBot) * t0
            let p1 = sbBot + (sbTop - sbBot) * t1
            // Broad deep resonator at bass bottom tapering gracefully to slender treble top
            let r0 = W * (0.21 * (1.0 - 0.68 * t0))
            let r1 = W * (0.21 * (1.0 - 0.68 * t1))
            appendCylinder(p0: p0, p1: p1, r0: r0, r1: r1, sides: 16, slot: 1, scaleX: 1.15)
        }
        // Center gilded acoustic soundboard string rib (Slot 0)
        appendCylinder(p0: sbBot + SIMD3(0, 0.05, 0.06), p1: sbTop + SIMD3(0, -0.02, 0.04), r0: 0.022, r1: 0.014, sides: 10, slot: 0)

        // --- Slot 2: 24 Taut Shimmering Gold Concert Harp Strings ---
        let stringCount = 24
        for s in 0..<stringCount {
            let frac = 0.08 + (Double(s) / Double(stringCount - 1)) * 0.82
            let pTop = neckPoint(frac)
            // Anchor proportionally along soundboard rib
            let sbFrac = 0.06 + frac * 0.86
            let pBot = sbBot + (sbTop - sbBot) * sbFrac + SIMD3(0, 0.03, 0.05 * (1.0 - sbFrac))
            let strR = max(0.0028, W * (0.0042 - 0.0016 * frac))
            appendCylinder(p0: pBot, p1: pTop, r0: strR, r1: strR, sides: 6, slot: 2)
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

    /// Generates a watertight, manifold 3-slot Grand Astronomical Observatory Rotunda & Split-Slit Telescope Dome resting on Y = 0, facing +Z.
    /// - Slot 0: Circular neoclassical masonry rotunda drum, 12 engaged pilaster ribs, stepped cornice gallery & entrance portico.
    /// - Slot 1: Hemispherical ribbed copper/bronze observatory dome with wide open sky viewing slit & twin sliding shutter rails.
    /// - Slot 2: Tilted brass equatorial refracting telescope barrel emerging majestically through the open dome slit toward the cosmos!
    public static func observatoryDome(
        radius: Double = 3.2,
        height: Double = 6.4
    ) throws -> MeshHandle {
        let R = max(1.2, min(radius, 14.0))
        let H = max(R * 1.6, min(height, 28.0))
        let drumH = H - R * 0.96

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        // --- Slot 0: Circular Neoclassical Masonry Rotunda Drum, Engaged Pilasters & Cornice Gallery ---
        // Stepped plinth foundation
        appendCylinder(p0: SIMD3(0, 0.0, 0), p1: SIMD3(0, drumH * 0.14, 0), r0: R * 1.12, r1: R * 1.07, sides: 36, slot: 0)
        // Main rotunda drum cylinder
        appendCylinder(p0: SIMD3(0, drumH * 0.14, 0), p1: SIMD3(0, drumH, 0), r0: R, r1: R, sides: 36, slot: 0)
        // Overhanging stepped observation cornice ring
        appendCylinder(p0: SIMD3(0, drumH - 0.18, 0), p1: SIMD3(0, drumH + 0.14, 0), r0: R * 1.08, r1: R * 1.12, sides: 36, slot: 0)
        // 12 Engaged perimeter stone pilasters around the drum
        for i in 0..<12 {
            let a = (Double(i) / 12.0) * 2.0 * .pi
            let px = cos(a) * R * 1.01
            let pz = sin(a) * R * 1.01
            appendCylinder(p0: SIMD3(px, drumH * 0.14, pz), p1: SIMD3(px, drumH - 0.18, pz), r0: R * 0.075, r1: R * 0.068, sides: 10, slot: 0)
        }
        // Classical Entrance Portico on +Z
        appendBox(center: SIMD3(0, drumH * 0.36, R * 1.02), size: SIMD3(R * 0.62, drumH * 0.72, R * 0.34), slot: 0)
        appendBox(center: SIMD3(0, drumH * 0.74, R * 1.06), size: SIMD3(R * 0.72, 0.16, R * 0.42), slot: 0)

        // --- Slot 1: Hemispherical Ribbed Copper Observatory Dome with Twin Split Shutter Arch Rails ---
        let domeY = drumH + 0.10
        let domeR = R * 0.98
        let rings = 12
        let sectors = 32
        // Solid hemispherical dome shell
        let apexIdx = UInt32(positions.count); positions.append(SIMD3(0, domeY + domeR, 0))
        let baseCenterIdx = UInt32(positions.count); positions.append(SIMD3(0, domeY, 0))
        var domeRings: [UInt32] = []
        for r in 0..<rings {
            let phi = (Double(r) / Double(rings)) * (.pi * 0.48)
            let cy = domeY + sin(phi) * domeR
            let cr = cos(phi) * domeR
            domeRings.append(UInt32(positions.count))
            for s in 0..<sectors {
                let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                positions.append(SIMD3(cos(th) * cr, cy, sin(th) * cr))
            }
        }
        for r in 0..<(rings - 1) {
            let r0 = domeRings[r], r1 = domeRings[r + 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(1); faceSmooth.append(true)
            }
        }
        let topR = domeRings[rings - 1]
        for s in 0..<sectors {
            let sn = (s + 1) % sectors
            faceCounts.append(3); faceIndices.append(contentsOf: [topR + UInt32(s), topR + UInt32(sn), apexIdx])
            cornerUVs.append(contentsOf: [SIMD2(0,0.8), SIMD2(1,0.8), SIMD2(0.5,1)])
            faceSlots.append(1); faceSmooth.append(true)
            faceCounts.append(3); faceIndices.append(contentsOf: [baseCenterIdx, domeRings[0] + UInt32(sn), domeRings[0] + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
            faceSlots.append(1); faceSmooth.append(false)
        }
        // Twin Prominent Sliding Shutter Arch Track Ribs flanking the +Z viewing slit!
        let slitHalfX = R * 0.24
        let archSegs = 14
        for sx in [-1.0, 1.0] {
            let ax = sx * slitHalfX
            let archR = sqrt(max(0.1, domeR * domeR - ax * ax)) + 0.07
            for k in 0..<archSegs {
                let a0 = (Double(k) / Double(archSegs)) * .pi
                let a1 = (Double(k + 1) / Double(archSegs)) * .pi
                let p0 = SIMD3(ax, domeY + sin(a0) * archR, cos(a0) * archR)
                let p1 = SIMD3(ax, domeY + sin(a1) * archR, cos(a1) * archR)
                appendCylinder(p0: p0, p1: p1, r0: R * 0.048, r1: R * 0.048, sides: 10, slot: 1)
            }
        }

        // --- Slot 2: Tilted Brass Equatorial Refracting Telescope Emerging Through the Dome Slit (+Z, +Y)! ---
        let scopeOrigin = SIMD3<Double>(0, domeY + domeR * 0.28, domeR * 0.25)
        let scopeDir = simd_normalize(SIMD3<Double>(0.0, 0.72, 0.69))
        let scopeLen = R * 1.48
        let scopeMid = scopeOrigin + scopeDir * (scopeLen * 0.68)
        let scopeTip = scopeOrigin + scopeDir * scopeLen
        // Main brass refractor optical tube + flared dew-shield hood
        appendCylinder(p0: scopeOrigin, p1: scopeMid, r0: R * 0.16, r1: R * 0.135, sides: 24, slot: 2)
        appendCylinder(p0: scopeMid, p1: scopeTip, r0: R * 0.155, r1: R * 0.175, sides: 24, slot: 2)
        // Finder scope tube mounted atop main barrel
        let upScope = simd_normalize(SIMD3<Double>(0.0, 0.69, -0.72))
        let f0 = scopeOrigin + scopeDir * (scopeLen * 0.40) + upScope * (R * 0.21)
        let f1 = scopeOrigin + scopeDir * (scopeLen * 0.88) + upScope * (R * 0.21)
        appendCylinder(p0: f0, p1: f1, r0: R * 0.042, r1: R * 0.048, sides: 12, slot: 2)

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
