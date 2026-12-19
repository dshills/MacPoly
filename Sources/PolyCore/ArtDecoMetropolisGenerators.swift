import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.7 Art-Deco Metropolis & Retro-Futuristic Aerospace Generators
// Watertight, manifold Stepped Art-Deco Skyscraper & Streamliner Retro Rocket
// ============================================================================

public enum ArtDecoMetropolisGenerators {

    /// Generates a watertight, manifold 3-slot Stepped Art-Deco Skyscraper resting on Y = 0.
    /// - Slot 0: Stepped limestone/granite masonry tiers, vertical fluted pilasters & chamfered corner piers.
    /// - Slot 1: Recessed glowing vertical Art-Deco window ribbon strips on all 4 facades.
    /// - Slot 2: Brushed chrome/gold terraced sunburst crown & soaring needle radio spire.
    public static func artDecoSkyscraper(
        width: Double = 4.6,
        depth: Double = 4.6,
        height: Double = 18.0,
        tiers: Int = 4
    ) throws -> MeshHandle {
        let W = max(1.6, min(width, 24.0))
        let D = max(1.6, min(depth, 24.0))
        let H = max(5.0, min(height, 80.0))
        let tierCount = max(2, min(tiers, 6))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local { positions.append(center + p) }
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

        func appendCylinderY(cx: Double, cz: Double, y0: Double, y1: Double, r0: Double, r1: Double, sides: Int, slot: UInt32) {
            let c0 = UInt32(positions.count); positions.append(SIMD3(cx, y0, cz))
            let c1 = UInt32(positions.count); positions.append(SIMD3(cx, y1, cz))
            let ring0 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(SIMD3(cx + r0 * cos(a), y0, cz + r0 * sin(a)))
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(SIMD3(cx + r1 * cos(a), y1, cz + r1 * sin(a)))
            }
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring1 + UInt32(s), ring1 + UInt32(sn), ring0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(s), ring0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Stepped Art-Deco Podium & Setback Tiers (Slots 0 & 1 & 2)
        let bodyH = H * 0.78
        var curY = 0.0
        var topTierW = W
        var topTierD = D

        for t in 0..<tierCount {
            let frac = Double(t) / Double(tierCount)
            let tierH = (t == 0) ? (bodyH * 0.34) : (bodyH * 0.66 / Double(max(1, tierCount - 1)))
            let scale = 1.0 - frac * 0.54
            let tw = W * scale
            let td = D * scale
            topTierW = tw
            topTierD = td

            // Main masonry setback core (Slot 0)
            appendBox(center: SIMD3(0.0, curY + tierH * 0.5, 0.0), size: SIMD3(tw, tierH, td), slot: 0)

            // Signature Art-Deco stepped corner piers & metallic cornice trim (Slot 0 & Slot 2)
            let pierW = tw * 0.14
            let pierD = td * 0.14
            for sx in [-1.0, 1.0] {
                for sz in [-1.0, 1.0] {
                    appendBox(
                        center: SIMD3(sx * (tw * 0.5 - pierW * 0.35), curY + tierH * 0.52, sz * (td * 0.5 - pierD * 0.35)),
                        size: SIMD3(pierW, tierH * 1.04, pierD),
                        slot: 0
                    )
                }
            }
            // Gold/Chrome Art-Deco Cornice Band crowning each setback tier (Slot 2)
            appendBox(center: SIMD3(0.0, curY + tierH - 0.08, 0.0), size: SIMD3(tw * 1.04, 0.18, td * 1.04), slot: 2)

            // Illuminated Vertical Art-Deco Window Ribbons on Front (+Z), Back (-Z), Left (-X), Right (+X) (Slot 1)
            let winCols = max(2, 5 - t)
            let winH = tierH * 0.78
            let winY = curY + tierH * 0.50
            let spanW = tw * 0.66
            let spanD = td * 0.66
            for ci in 0..<winCols {
                let u = (winCols == 1) ? 0.0 : (-0.5 + Double(ci) / Double(winCols - 1))
                let wx = u * spanW
                let wz = u * spanD
                let stripW = (spanW / Double(winCols)) * 0.44
                let stripD = (spanD / Double(winCols)) * 0.44
                // +Z and -Z facades
                appendBox(center: SIMD3(wx, winY,  td * 0.502), size: SIMD3(stripW, winH, 0.08), slot: 1)
                appendBox(center: SIMD3(wx, winY, -td * 0.502), size: SIMD3(stripW, winH, 0.08), slot: 1)
                // +X and -X facades
                appendBox(center: SIMD3( tw * 0.502, winY, wz), size: SIMD3(0.08, winH, stripD), slot: 1)
                appendBox(center: SIMD3(-tw * 0.502, winY, wz), size: SIMD3(0.08, winH, stripD), slot: 1)
            }

            curY += tierH
        }

        // 2. Slot 2: Iconic Chrysler-Style Terraced Chrome/Gold Sunburst Crown & Needle Spire!
        let crownLevels = 3
        let crownTotalH = H * 0.12
        for cl in 0..<crownLevels {
            let f = Double(cl) / Double(crownLevels)
            let ch = crownTotalH / Double(crownLevels)
            let cw = topTierW * (0.86 - f * 0.48)
            let cd = topTierD * (0.86 - f * 0.48)
            appendBox(center: SIMD3(0.0, curY + ch * 0.5, 0.0), size: SIMD3(cw, ch, cd), slot: 2)
            // Illuminated sunburst crown accent band (Slot 1)
            appendBox(center: SIMD3(0.0, curY + ch * 0.55, 0.0), size: SIMD3(cw * 1.03, ch * 0.28, cd * 1.03), slot: 1)
            curY += ch
        }
        // Soaring tapered needle antenna spire (Slot 2)
        let spireH = H - curY
        appendCylinderY(cx: 0.0, cz: 0.0, y0: curY - 0.1, y1: curY + spireH * 0.45, r0: min(topTierW, topTierD) * 0.18, r1: min(topTierW, topTierD) * 0.08, sides: 16, slot: 2)
        appendCylinderY(cx: 0.0, cz: 0.0, y0: curY + spireH * 0.42, y1: H, r0: min(topTierW, topTierD) * 0.08, r1: 0.025, sides: 12, slot: 2)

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

    /// Generates a watertight, manifold 3-slot 1930s Art-Deco Chrome Streamliner Rocket Ship standing upright on 3 swept tail fins resting on Y = 0!
    /// - Slot 0: Sculpted aerodynamic ogive fuselage & 3 swept Art-Deco delta landing fins.
    /// - Slot 1: Brushed brass/crimson fuselage racing bands, nose needle spire, porthole bezel collar & engine nozzle casing.
    /// - Slot 2: Illuminated sapphire cabin porthole glass & incandescent plasma thruster core!
    public static func retroRocketShip(
        height: Double = 6.2,
        radius: Double = 0.92,
        segments: Int = 36
    ) throws -> MeshHandle {
        let H = max(2.0, min(height, 25.0))
        let R = max(0.30, min(radius, 5.0))
        let segs = max(16, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func addRevolvedShell(profile: [(r: Double, y: Double)], slot: UInt32, smooth: Bool = true) {
            let nP = profile.count
            let botIdx = UInt32(positions.count); positions.append(SIMD3(0.0, profile[0].y, 0.0))
            let rStart = UInt32(positions.count)
            for pt in profile {
                for s in 0..<segs {
                    let a = (Double(s) / Double(segs)) * 2.0 * .pi
                    positions.append(SIMD3(pt.r * cos(a), pt.y, pt.r * sin(a)))
                }
            }
            let topIdx = UInt32(positions.count); positions.append(SIMD3(0.0, profile[nP - 1].y, 0.0))

            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botIdx, rStart + UInt32(s), rStart + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 0), SIMD2(1, 0)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
            for j in 0..<(nP - 1) {
                let r0 = rStart + UInt32(j * segs)
                let r1 = rStart + UInt32((j + 1) * segs)
                let v0 = Float(j) / Float(max(1, nP - 1))
                let v1 = Float(j + 1) / Float(max(1, nP - 1))
                for s in 0..<segs {
                    let sn = (s + 1) % segs
                    let u0 = Float(s) / Float(segs)
                    let u1 = Float(s + 1) / Float(segs)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot); faceSmooth.append(smooth)
                }
            }
            let lastR = rStart + UInt32((nP - 1) * segs)
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topIdx, lastR + UInt32(sn), lastR + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 1), SIMD2(0, 1)])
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

        // 1. Slot 0: Classic Teardrop/Ogive Streamliner Rocket Fuselage hovering cleanly above Y = 0 on its 3 fins!
        let hullBotY = H * 0.14
        let hullTopY = H * 0.87
        let hullLen = hullTopY - hullBotY
        var hullProfile: [(r: Double, y: Double)] = []
        let hullSamples = 18
        for i in 0..<hullSamples {
            let t = Double(i) / Double(hullSamples - 1)
            let y = hullBotY + t * hullLen
            // Sleek aerodynamic ogive curve: tapers to nozzle at bottom (0.42*R), swells to max R at t=0.40, tapers smoothly to nose at t=1.0
            let rCur: Double
            if t < 0.40 {
                let u = t / 0.40
                rCur = R * (0.44 + 0.56 * sin(u * .pi * 0.5))
            } else {
                let u = (t - 0.40) / 0.60
                rCur = max(R * 0.07, R * pow(cos(u * .pi * 0.5), 0.72))
            }
            hullProfile.append((rCur, y))
        }
        addRevolvedShell(profile: hullProfile, slot: 0)

        // 2. Slot 1: Crimson/Brass Art-Deco Nose Needle Spire, Racing Belly Bands & Flared Engine Nozzle Bell!
        let noseProfile: [(r: Double, y: Double)] = [
            (R * 0.12, hullTopY - 0.04),
            (R * 0.08, hullTopY + H * 0.03),
            (R * 0.02, H)
        ]
        addRevolvedShell(profile: noseProfile, slot: 1)

        // Two proud Art-Deco fuselage accent bands around upper & lower belly (Slot 1)
        for bandT in [0.22, 0.74] {
            let by = hullBotY + bandT * hullLen
            let br: Double = (bandT < 0.40)
                ? R * (0.44 + 0.56 * sin((bandT / 0.40) * .pi * 0.5))
                : R * pow(cos(((bandT - 0.40) / 0.60) * .pi * 0.5), 0.72)
            let bandProfile: [(r: Double, y: Double)] = [
                (br * 0.99, by - H * 0.022),
                (br * 1.045, by - H * 0.016),
                (br * 1.045, by + H * 0.016),
                (br * 0.99, by + H * 0.022)
            ]
            addRevolvedShell(profile: bandProfile, slot: 1)
        }

        // Flared Engine Nozzle Bell (Slot 1) & Glowing Plasma Thruster Core (Slot 2)
        let nozzleProfile: [(r: Double, y: Double)] = [
            (R * 0.50, hullBotY - H * 0.065),
            (R * 0.42, hullBotY - H * 0.02),
            (R * 0.45, hullBotY + 0.02)
        ]
        addRevolvedShell(profile: nozzleProfile, slot: 1)
        let plasmaProfile: [(r: Double, y: Double)] = [
            (R * 0.18, hullBotY - H * 0.115),
            (R * 0.36, hullBotY - H * 0.070),
            (R * 0.38, hullBotY - H * 0.030)
        ]
        addRevolvedShell(profile: plasmaProfile, slot: 2)

        // 3. Slot 0 & Slot 1: Three Swept Art-Deco Streamliner Tail Fins touching Y = 0 with landing pods!
        for fi in 0..<3 {
            let ang = (Double(fi) / 3.0) * 2.0 * .pi + .pi / 6.0
            let radDir = SIMD3<Double>(cos(ang), 0.0, sin(ang))
            let tanDir = SIMD3<Double>(-sin(ang), 0.0, cos(ang))
            let finHalfT = R * 0.065

            // Build each swept aerodynamic fin as a closed 6-point extruded slab (root top -> root bot -> outer toe -> outer knee -> outer crest -> root top)
            let finOutline: [(rad: Double, y: Double)] = [
                (R * 0.80, hullBotY + hullLen * 0.40),
                (R * 1.48, hullBotY + hullLen * 0.14),
                (R * 1.68, 0.02),
                (R * 1.38, 0.02),
                (R * 1.15, hullBotY + hullLen * 0.02),
                (R * 0.42, hullBotY + hullLen * 0.04)
            ]
            let nF = finOutline.count
            let sideA = UInt32(positions.count)
            for pt in finOutline {
                positions.append(radDir * pt.rad + SIMD3(0, pt.y, 0) + tanDir * finHalfT)
            }
            let sideB = UInt32(positions.count)
            for pt in finOutline {
                positions.append(radDir * pt.rad + SIMD3(0, pt.y, 0) - tanDir * finHalfT)
            }
            // Side A & B fan triangles from centroid
            var cA = SIMD3<Double>.zero, cB = SIMD3<Double>.zero
            for i in 0..<nF {
                cA += positions[Int(sideA) + i]
                cB += positions[Int(sideB) + i]
            }
            cA /= Double(nF); cB /= Double(nF)
            let centA = UInt32(positions.count); positions.append(cA)
            let centB = UInt32(positions.count); positions.append(cB)
            for i in 0..<nF {
                let inx = (i + 1) % nF
                faceCounts.append(3)
                faceIndices.append(contentsOf: [centA, sideA + UInt32(i), sideA + UInt32(inx)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(0); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [centB, sideB + UInt32(inx), sideB + UInt32(i)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(0); faceSmooth.append(false)
                // Edge quad stitching side A & side B
                faceCounts.append(4)
                faceIndices.append(contentsOf: [sideA + UInt32(inx), sideA + UInt32(i), sideB + UInt32(i), sideB + UInt32(inx)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(0); faceSmooth.append(false)
            }
            // Streamlined Art-Deco Fin-Tip Landing Pod resting cleanly on Y = 0 (Slot 1)
            appendCylinder(
                p0: radDir * (R * 1.54) + SIMD3(0, 0.0, 0),
                p1: radDir * (R * 1.54) + SIMD3(0, H * 0.14, 0),
                r0: R * 0.12,
                r1: R * 0.06,
                sides: 12,
                slot: 1
            )
        }

        // 4. Slot 1 & Slot 2: Twin Front & Rear Circular Cabin Porthole Bezels + Glowing Sapphire Glass!
        let portY = hullBotY + hullLen * 0.56
        let portR = R * 0.25
        for zSign in [1.0, -1.0] {
            let pIn = SIMD3<Double>(0.0, portY, zSign * R * 0.72)
            let pRim = SIMD3<Double>(0.0, portY, zSign * R * 0.96)
            let pGlass = SIMD3<Double>(0.0, portY, zSign * R * 0.99)
            appendCylinder(p0: pIn, p1: pRim, r0: portR * 1.24, r1: portR * 1.22, sides: 20, slot: 1)
            appendCylinder(p0: pIn, p1: pGlass, r0: portR * 0.94, r1: portR * 0.92, sides: 20, slot: 2)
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

// ============================================================================
// V4.7 Bounds-Calibrated One-Click Cinema Lighting Auto-Director
// Shared identically between MacPoly Studio UI (`Sky` popover) and MCP `scene_auto_light`
// ============================================================================

public enum CinemaLightingMood: String, CaseIterable, Codable, Sendable {
    case dramaticNoir
    case goldenCinema
    case arcticAurora
    case productStudio
    case neonCyberpunk

    public var displayName: String {
        switch self {
        case .dramaticNoir: return "Dramatic Noir"
        case .goldenCinema: return "Golden Cinema"
        case .arcticAurora: return "Arctic Aurora"
        case .productStudio: return "Product Studio"
        case .neonCyberpunk: return "Neon Cyberpunk"
        }
    }
}

public enum CinemaAutoLightRig {
    public struct BuildResult: Sendable {
        public let commands: [DocumentCommand]
        public let lightNames: [String]
        public let subjectCenter: SIMD3<Double>
        public let subjectRadius: Double
    }

    /// Computes a physically-calibrated 3-point cinema lighting rig (Key, Rim, Fill Rect Area Lights + matching HDRI & AgX Post-FX)
    /// mathematically scaled to the active scene's visible mesh bounding sphere!
    public static func buildRigCommands(
        for snapshot: DocumentSnapshot,
        mood: CinemaLightingMood,
        replaceExistingLights: Bool = false
    ) -> BuildResult {
        // Compute world bounding box of all visible mesh objects
        var minP = SIMD3<Double>(repeating: .greatestFiniteMagnitude)
        var maxP = SIMD3<Double>(repeating: -.greatestFiniteMagnitude)
        var hasBounds = false
        for id in snapshot.objectOrder {
            guard let obj = snapshot.objects[id], obj.viewportVisible,
                  let meshID = obj.kind.meshData?.meshID,
                  let mesh = snapshot.meshes[meshID] else { continue }
            let b = mesh.bounds
            let mat = snapshot.worldMatrix(objectID: id)
            let corners: [SIMD3<Double>] = [
                SIMD3(b.min.x, b.min.y, b.min.z), SIMD3(b.max.x, b.min.y, b.min.z),
                SIMD3(b.min.x, b.max.y, b.min.z), SIMD3(b.max.x, b.max.y, b.min.z),
                SIMD3(b.min.x, b.min.y, b.max.z), SIMD3(b.max.x, b.min.y, b.max.z),
                SIMD3(b.min.x, b.max.y, b.max.z), SIMD3(b.max.x, b.max.y, b.max.z)
            ]
            for c in corners {
                let w4 = mat * SIMD4<Double>(c.x, c.y, c.z, 1.0)
                let w = SIMD3<Double>(w4.x, w4.y, w4.z)
                minP = simd_min(minP, w)
                maxP = simd_max(maxP, w)
                hasBounds = true
            }
        }
        let center: SIMD3<Double> = hasBounds ? ((minP + maxP) * 0.5) : SIMD3<Double>(0.0, 0.8, 0.0)
        let radius: Double = hasBounds ? max(0.8, simd_length(maxP - minP) * 0.5) : 2.5

        var cmds: [DocumentCommand] = []
        if replaceExistingLights {
            let existingLights = snapshot.objectOrder.filter { snapshot.objects[$0]?.kind.lightData != nil }
            if !existingLights.isEmpty {
                cmds.append(.deleteObjects(objectIDs: existingLights, keepChildren: false))
            }
        }

        // Scale area-light dimensions and inverse-square intensity cleanly with scene radius!
        let distScale = radius * 1.95
        let softboxW = max(0.6, radius * 0.95)
        let softboxH = max(0.45, radius * 0.65)
        let powerScale = max(1.0, (distScale * distScale) * 0.55)

        var env = snapshot.environment
        let keyColor: SIMD3<Double>
        let rimColor: SIMD3<Double>
        let fillColor: SIMD3<Double>
        let keyMult: Double
        let rimMult: Double
        let fillMult: Double

        switch mood {
        case .dramaticNoir:
            env.preset = .keyFillRim
            env.exposureStops = -0.20
            env.ambientIntensity = 0.16
            env.hdriVisibleInBackground = false
            env.backgroundColor = SIMD3(0.012, 0.015, 0.022)
            env.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomIntensity: 0.34, fxaaEnabled: true, vignetteIntensity: 0.24, toneMapper: .agx, anamorphicGlare: 0.45, chromaticAberration: 0.12)
            keyColor = SIMD3(1.0, 0.90, 0.74); keyMult = 1.65
            rimColor = SIMD3(0.38, 0.68, 1.0); rimMult = 1.45
            fillColor = SIMD3(0.28, 0.36, 0.55); fillMult = 0.38
        case .goldenCinema:
            env.preset = .sunset
            env.exposureStops = -0.15
            env.ambientIntensity = 0.32
            env.hdriVisibleInBackground = true
            env.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomIntensity: 0.36, fxaaEnabled: true, vignetteIntensity: 0.18, toneMapper: .agx, anamorphicGlare: 0.52, chromaticAberration: 0.14)
            keyColor = SIMD3(1.0, 0.72, 0.36); keyMult = 1.75
            rimColor = SIMD3(1.0, 0.52, 0.26); rimMult = 1.25
            fillColor = SIMD3(0.46, 0.62, 0.92); fillMult = 0.50
        case .arcticAurora:
            env.preset = .auroraNight
            env.exposureStops = 0.05
            env.ambientIntensity = 0.38
            env.hdriVisibleInBackground = true
            env.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomIntensity: 0.35, fxaaEnabled: true, vignetteIntensity: 0.16, toneMapper: .agx, anamorphicGlare: 0.42, chromaticAberration: 0.10)
            keyColor = SIMD3(1.0, 0.84, 0.58); keyMult = 1.35
            rimColor = SIMD3(0.14, 0.98, 0.72); rimMult = 1.55
            fillColor = SIMD3(0.55, 0.24, 0.95); fillMult = 0.65
        case .productStudio:
            env.preset = .studio
            env.exposureStops = 0.0
            env.ambientIntensity = 0.42
            env.hdriVisibleInBackground = false
            env.backgroundColor = SIMD3(0.14, 0.145, 0.155)
            env.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomIntensity: 0.22, fxaaEnabled: true, vignetteIntensity: 0.10, toneMapper: .neutral, anamorphicGlare: 0.0, chromaticAberration: 0.0)
            keyColor = SIMD3(1.0, 0.98, 0.95); keyMult = 1.50
            rimColor = SIMD3(0.86, 0.93, 1.0); rimMult = 1.15
            fillColor = SIMD3(0.95, 0.96, 0.98); fillMult = 0.75
        case .neonCyberpunk:
            env.preset = .keyFillRim
            env.exposureStops = -0.15
            env.ambientIntensity = 0.18
            env.hdriVisibleInBackground = false
            env.backgroundColor = SIMD3(0.015, 0.012, 0.032)
            env.postProcess = PostProcessSettings(ssaoEnabled: true, bloomEnabled: true, bloomIntensity: 0.48, fxaaEnabled: true, vignetteIntensity: 0.26, toneMapper: .agx, anamorphicGlare: 0.72, chromaticAberration: 0.28)
            keyColor = SIMD3(0.12, 0.88, 1.0); keyMult = 1.65
            rimColor = SIMD3(1.0, 0.16, 0.62); rimMult = 1.75
            fillColor = SIMD3(0.42, 0.22, 1.0); fillMult = 0.65
        }
        cmds.append(.updateEnvironment(env))

        let specs: [(String, SIMD3<Double>, SIMD3<Double>, Double, Bool)] = [
            ("AutoKey_\(mood.rawValue)",  center + SIMD3( distScale * 0.82, distScale * 0.78,  distScale * 0.72), keyColor,  powerScale * keyMult,  true),
            ("AutoRim_\(mood.rawValue)",  center + SIMD3(-distScale * 0.88, distScale * 0.72, -distScale * 0.82), rimColor,  powerScale * rimMult,  false),
            ("AutoFill_\(mood.rawValue)", center + SIMD3(-distScale * 0.76, distScale * 0.45,  distScale * 0.86), fillColor, powerScale * fillMult, false)
        ]

        var names: [String] = []
        for (idx, spec) in specs.enumerated() {
            let lightObj = SceneObject(
                id: ObjectID(),
                name: spec.0,
                collectionID: snapshot.rootCollectionID,
                parentID: nil,
                childOrder: snapshot.objectOrder.count + idx,
                transform: CameraMath.cameraWorldTransform(eye: spec.1, target: center),
                viewportVisible: true,
                renderVisible: true,
                locked: false,
                kind: .light(LightData(
                    kind: .area(width: softboxW, height: softboxH),
                    color: spec.2,
                    intensity: spec.3,
                    range: nil,
                    castsShadows: spec.4
                ))
            )
            cmds.append(.addObject(object: lightObj))
            names.append(spec.0)
        }

        return BuildResult(commands: cmds, lightNames: names, subjectCenter: center, subjectRadius: radius)
    }
}
