import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.3 Mastercraft Armory & Scholarly Atelier Generators
// Watertight, manifold Japanese Katana on Lacquer Kake Stand & Antique Brass Globe
// ============================================================================

public enum MasterCraftGenerators {

    /// Generates a watertight, manifold 3-slot Master-Forged Japanese Katana resting on a two-tier lacquered Kake stand at Y = 0.
    /// - Slot 0: Curved shinogi-zukuri katana blade with diamond spine ridge & sharp kissaki tip (engineered for V5.3 `damascusSteel`!).
    /// - Slot 1: Gilt-bronze oval tsuba handguard, habaki collar, fuchi/kashira caps & wrapped tsuka-ito hilt diamonds.
    /// - Slot 2: Glossy black-lacquered wooden katana-kake display stand & matching curved saya scabbard resting on the lower tier.
    public static func katanaSword(
        bladeLength: Double = 0.78,
        standIncluded: Bool = true
    ) throws -> MeshHandle {
        let bLen = max(0.45, min(bladeLength, 2.5))
        let hLen = bLen * 0.34
        let totalLen = bLen + hLen
        let standY = standIncluded ? bLen * 0.44 : bLen * 0.08
        let sori = bLen * 0.042

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, rotZ: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(rotZ), s = sin(rotZ)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                positions.append(center + SIMD3(p.x * c - p.y * s, p.x * s + p.y * c, p.z))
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
                faceCounts.append(4); faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs); faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, scaleY: Double = 1.0, scaleZ: Double = 1.0) {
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
                let off = (right * cos(a) * scaleZ + fwd * sin(a) * scaleY) * r0
                positions.append(p0 + off)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                let off = (right * cos(a) * scaleZ + fwd * sin(a) * scaleY) * r1
                positions.append(p1 + off)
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

        // Sword centerline along X: hilt on left (-X), tsuba at xTsuba, blade sweeping right (+X) with upward sori curve!
        let xOrigin = -totalLen * 0.5
        let xTsuba = xOrigin + hLen
        func curveY(_ x: Double) -> Double {
            let u = (x - xTsuba) / bLen
            // Gentle authentic Japanese katana sori (cutting edge facing UP in display orientation!)
            return standY + sori * (u * u * 1.15 - 0.12)
        }

        // --- Slot 0: Curved Shinogi-Zukuri Forged Katana Blade ---
        let bladeSegs = 28
        let bladeBaseH = bLen * 0.044
        let bladeHalfThick = bLen * 0.0068
        var bladeRings: [UInt32] = []
        // 6-point hexagonal/diamond shinogi-zukuri profile around each station (edge UP at +Y, spine DOWN at -Y)
        for i in 0...bladeSegs {
            let t = Double(i) / Double(bladeSegs)
            let x = xTsuba + 0.015 + t * (bLen - 0.015)
            let cy = curveY(x)
            // Taper width & thickness smoothly toward razor kissaki tip
            let widthScale = (t < 0.88) ? (1.0 - 0.22 * t) : max(0.08, (1.0 - (t - 0.88) / 0.12) * 0.80)
            let thickScale = (t < 0.86) ? (1.0 - 0.28 * t) : max(0.06, (1.0 - (t - 0.86) / 0.14) * 0.72)
            let halfH = bladeBaseH * 0.5 * widthScale
            let halfT = bladeHalfThick * thickScale
            // Curve blade edge up slightly faster at kissaki tip
            let tipLift = (t > 0.88) ? ((t - 0.88) / 0.12) * halfH * 0.65 : 0.0
            let ringStart = UInt32(positions.count)
            bladeRings.append(ringStart)
            // 0: razor edge (+Y), 1: shinogi +Z, 2: mune corner +Z, 3: spine center (-Y), 4: mune corner -Z, 5: shinogi -Z
            let prof: [SIMD3<Double>] = [
                SIMD3(x, cy + halfH + tipLift, 0.0),
                SIMD3(x, cy - halfH * 0.12 + tipLift * 0.5,  halfT),
                SIMD3(x, cy - halfH * 0.82 + tipLift * 0.2,  halfT * 0.88),
                SIMD3(x, cy - halfH + tipLift * 0.1,         0.0),
                SIMD3(x, cy - halfH * 0.82 + tipLift * 0.2, -halfT * 0.88),
                SIMD3(x, cy - halfH * 0.12 + tipLift * 0.5, -halfT)
            ]
            positions.append(contentsOf: prof)
        }
        // Tip apex point
        let tipX = xTsuba + bLen + bLen * 0.014
        let tipY = curveY(xTsuba + bLen) + bladeBaseH * 0.22
        let tipIdx = UInt32(positions.count); positions.append(SIMD3(tipX, tipY, 0.0))
        let baseCenterIdx = UInt32(positions.count); positions.append(SIMD3(xTsuba + 0.015, curveY(xTsuba + 0.015), 0.0))

        for i in 0..<bladeSegs {
            let r0 = bladeRings[i], r1 = bladeRings[i + 1]
            let u0 = Float(i) / Float(bladeSegs), u1 = Float(i + 1) / Float(bladeSegs)
            for k in 0..<6 {
                let kn = (k + 1) % 6
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(k), r1 + UInt32(k), r1 + UInt32(kn), r0 + UInt32(kn)])
                cornerUVs.append(contentsOf: [SIMD2(u0, Float(k)/6.0), SIMD2(u1, Float(k)/6.0), SIMD2(u1, Float(kn)/6.0), SIMD2(u0, Float(kn)/6.0)])
                faceSlots.append(0); faceSmooth.append(false) // Crisp faceted shinogi ridge & razor edge!
            }
        }
        // Cap kissaki tip & blade base (opposite winding to adjacent quad edges for manifold consistency)
        let lastRing = bladeRings[bladeSegs]
        for k in 0..<6 {
            let kn = (k + 1) % 6
            faceCounts.append(3); faceIndices.append(contentsOf: [tipIdx, lastRing + UInt32(kn), lastRing + UInt32(k)])
            cornerUVs.append(contentsOf: [SIMD2(1,0.5), SIMD2(1,1), SIMD2(1,0)])
            faceSlots.append(0); faceSmooth.append(false)
            faceCounts.append(3); faceIndices.append(contentsOf: [baseCenterIdx, bladeRings[0] + UInt32(k), bladeRings[0] + UInt32(kn)])
            cornerUVs.append(contentsOf: [SIMD2(0,0.5), SIMD2(0,0), SIMD2(0,1)])
            faceSlots.append(0); faceSmooth.append(false)
        }

        // --- Slot 1: Gilded Bronze Tsuba Handguard, Habaki Collar & Wrapped Tsuka Hilt ---
        let tsubaY = curveY(xTsuba)
        // Habaki brass blade collar right in front of tsuba
        appendBox(center: SIMD3(xTsuba + 0.019, tsubaY, 0), size: SIMD3(0.032, bladeBaseH * 1.18, bladeHalfThick * 2.9), slot: 1)
        // Sculpted oval Tsuba handguard disc
        appendCylinder(
            p0: SIMD3(xTsuba - 0.004, tsubaY, 0),
            p1: SIMD3(xTsuba + 0.005, tsubaY, 0),
            r0: bLen * 0.056, r1: bLen * 0.056, sides: 24, slot: 1, scaleY: 1.08, scaleZ: 0.88
        )
        // Fuchi & Kashira hilt collars
        let hiltSegs = 12
        for i in 0..<hiltSegs {
            let t0 = Double(i) / Double(hiltSegs)
            let t1 = Double(i + 1) / Double(hiltSegs)
            let x0 = xTsuba - 0.006 - t0 * hLen
            let x1 = xTsuba - 0.006 - t1 * hLen
            let p0 = SIMD3(x0, curveY(x0), 0)
            let p1 = SIMD3(x1, curveY(x1), 0)
            let rH = bLen * 0.020
            // Alternating cord-wrapped tsuka core (slot 2 dark lacquer/silk) & gilded menuki/ito bands (slot 1)
            let isFittings = (i == 0 || i == hiltSegs - 1)
            appendCylinder(p0: p0, p1: p1, r0: rH, r1: rH, sides: 14, slot: isFittings ? 1 : 2, scaleY: 1.24, scaleZ: 0.78)
            if !isFittings {
                // Raised gold diamond cord wrap ring
                let xm = (x0 + x1) * 0.5
                appendCylinder(p0: SIMD3(xm - 0.004, curveY(xm), 0), p1: SIMD3(xm + 0.004, curveY(xm), 0), r0: rH * 1.12, r1: rH * 1.12, sides: 14, slot: 1, scaleY: 1.26, scaleZ: 0.82)
            }
        }

        // --- Slot 2: Glossy Lacquered Katana-Kake Display Stand & Curved Saya Scabbard ---
        if standIncluded {
            let standW = bLen * 0.62
            let footD = bLen * 0.24
            let uprightX = standW * 0.44
            // Horizontal base tie bar + lower decorative rail
            appendBox(center: SIMD3(0, 0.022, 0), size: SIMD3(standW * 0.96, 0.036, 0.032), slot: 2)
            appendBox(center: SIMD3(0, standY * 0.36, 0), size: SIMD3(standW * 0.88, 0.026, 0.024), slot: 2)
            // Left & right swept feet + vertical notched stand uprights
            for sx in [-1.0, 1.0] {
                let x = sx * uprightX
                appendBox(center: SIMD3(x, 0.016, 0), size: SIMD3(0.044, 0.032, footD), slot: 2)
                // Upright pillar reaching up to support both lower saya & upper katana blade
                let topY = curveY(x) - bladeBaseH * 0.48
                appendBox(center: SIMD3(x, topY * 0.5 + 0.016, 0), size: SIMD3(0.038, topY - 0.016, 0.030), slot: 2)
                // Cradle wings around blade
                appendBox(center: SIMD3(x, topY + 0.012,  0.022), size: SIMD3(0.042, 0.036, 0.014), slot: 2)
                appendBox(center: SIMD3(x, topY + 0.012, -0.022), size: SIMD3(0.042, 0.036, 0.014), slot: 2)
            }
            // Matching curved glossy lacquered Saya scabbard resting on the lower tier!
            let sayaYOffset = -standY * 0.44
            let sayaSegs = 16
            for i in 0..<sayaSegs {
                let t0 = Double(i) / Double(sayaSegs)
                let t1 = Double(i + 1) / Double(sayaSegs)
                let x0 = xTsuba - 0.02 + t0 * (bLen + 0.05)
                let x1 = xTsuba - 0.02 + t1 * (bLen + 0.05)
                let p0 = SIMD3(x0, curveY(x0) + sayaYOffset, 0)
                let p1 = SIMD3(x1, curveY(x1) + sayaYOffset, 0)
                let isKojiriCap = (i == 0 || i == sayaSegs - 1)
                appendCylinder(p0: p0, p1: p1, r0: bLen * 0.024, r1: bLen * 0.023, sides: 14, slot: isKojiriCap ? 1 : 2, scaleY: 1.28, scaleZ: 0.68)
            }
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

    /// Generates a watertight, manifold 3-slot Renaissance Brass Armillary & Library Terrestrial Globe resting on Y = 0.
    /// - Slot 0: Turned walnut tripod pedestal, baluster column & wide circular horizon zodiac ring with 4 support brackets.
    /// - Slot 1: Graduated brass meridian C-ring arc, polar axis pins, equatorial brass band & base compass medallion.
    /// - Slot 2: 23.5° tilted terrestrial globe sphere.
    public static func antiqueGlobe(
        radius: Double = 0.34,
        height: Double = 1.15
    ) throws -> MeshHandle {
        let R = max(0.16, min(radius, 2.0))
        let H = max(R * 2.6, min(height, 5.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        func appendRing(center: SIMD3<Double>, majorR: Double, minorR: Double, majorSegs: Int, minorSegs: Int, axisTiltZ: Double, arcStart: Double, arcEnd: Double, slot: UInt32, flatPlaneXZ: Bool) {
            let ct = cos(axisTiltZ), st = sin(axisTiltZ)
            let isClosed = abs((arcEnd - arcStart) - 2.0 * .pi) < 1e-4
            let rings = isClosed ? majorSegs : (majorSegs + 1)
            var ringStarts: [UInt32] = []
            for i in 0..<rings {
                let t = Double(i) / Double(majorSegs)
                let a = arcStart + t * (arcEnd - arcStart)
                let ca = cos(a), sa = sin(a)
                let ringPosLocal: SIMD3<Double> = flatPlaneXZ ? SIMD3(ca * majorR, 0, sa * majorR) : SIMD3(ca * majorR, sa * majorR, 0)
                let radDirLocal: SIMD3<Double>  = flatPlaneXZ ? SIMD3(ca, 0, sa) : SIMD3(ca, sa, 0)
                let binDirLocal: SIMD3<Double>  = flatPlaneXZ ? SIMD3(0, 1, 0) : SIMD3(0, 0, 1)
                ringStarts.append(UInt32(positions.count))
                for j in 0..<minorSegs {
                    let b = (Double(j) / Double(minorSegs)) * 2.0 * .pi
                    let pLocal = ringPosLocal + (radDirLocal * cos(b) + binDirLocal * sin(b)) * minorR
                    let pRot = SIMD3(pLocal.x * ct - pLocal.y * st, pLocal.x * st + pLocal.y * ct, pLocal.z)
                    positions.append(center + pRot)
                }
            }
            for i in 0..<majorSegs {
                let r0 = ringStarts[i]
                let r1 = ringStarts[(i + 1) % rings]
                for j in 0..<minorSegs {
                    let jn = (j + 1) % minorSegs
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(j), r1 + UInt32(j), r1 + UInt32(jn), r0 + UInt32(jn)])
                    cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            if !isClosed {
                // Cap both ends of open C-ring cleanly
                for endIdx in [0, rings - 1] {
                    let t = (endIdx == 0) ? 0.0 : 1.0
                    let a = arcStart + t * (arcEnd - arcStart)
                    let pLocal: SIMD3<Double> = flatPlaneXZ ? SIMD3(cos(a) * majorR, 0, sin(a) * majorR) : SIMD3(cos(a) * majorR, sin(a) * majorR, 0)
                    let pRot = SIMD3(pLocal.x * ct - pLocal.y * st, pLocal.x * st + pLocal.y * ct, pLocal.z)
                    let cIdx = UInt32(positions.count); positions.append(center + pRot)
                    let rs = ringStarts[endIdx]
                    for j in 0..<minorSegs {
                        let jn = (j + 1) % minorSegs
                        faceCounts.append(3)
                        if endIdx == 0 {
                            faceIndices.append(contentsOf: [cIdx, rs + UInt32(j), rs + UInt32(jn)])
                        } else {
                            faceIndices.append(contentsOf: [cIdx, rs + UInt32(jn), rs + UInt32(j)])
                        }
                        cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                        faceSlots.append(slot); faceSmooth.append(false)
                    }
                }
            }
        }

        func appendSphere(center: SIMD3<Double>, rad: Double, rings: Int, sectors: Int, tiltZ: Double, slot: UInt32) {
            let ct = cos(tiltZ), st = sin(tiltZ)
            func xform(_ p: SIMD3<Double>) -> SIMD3<Double> {
                center + SIMD3(p.x * ct - p.y * st, p.x * st + p.y * ct, p.z)
            }
            let topIdx = UInt32(positions.count); positions.append(xform(SIMD3(0, rad, 0)))
            let botIdx = UInt32(positions.count); positions.append(xform(SIMD3(0, -rad, 0)))
            var ringStarts: [UInt32] = []
            for r in 1..<rings {
                let phi = (Double(r) / Double(rings)) * .pi
                let sp = sin(phi), cp = cos(phi)
                ringStarts.append(UInt32(positions.count))
                for s in 0..<sectors {
                    let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                    positions.append(xform(SIMD3(cos(th) * sp * rad, cp * rad, sin(th) * sp * rad)))
                }
            }
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [topIdx, ringStarts[0] + UInt32(sn), ringStarts[0] + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,1), SIMD2(1,0.8), SIMD2(0,0.8)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
            for r in 0..<(ringStarts.count - 1) {
                let r0 = ringStarts[r], r1 = ringStarts[r + 1]
                for s in 0..<sectors {
                    let sn = (s + 1) % sectors
                    faceCounts.append(4); faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                    cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            let lastR = ringStarts[ringStarts.count - 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(3); faceIndices.append(contentsOf: [botIdx, lastR + UInt32(s), lastR + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0), SIMD2(0,0.2), SIMD2(1,0.2)])
                faceSlots.append(slot); faceSmooth.append(true)
            }
        }

        let globeY = H - R * 1.18
        let globeCenter = SIMD3<Double>(0, globeY, 0)
        let horizonR = R * 1.24
        let tiltRad = 23.5 * (.pi / 180.0)

        // --- Slot 0: Turned Walnut Tripod Base, Baluster Column & Zodiac Horizon Ring ---
        // Stepped base plinth + tripod legs
        appendCylinder(p0: SIMD3(0, 0.0, 0), p1: SIMD3(0, 0.045, 0), r0: R * 0.92, r1: R * 0.84, sides: 24, slot: 0)
        // Brass compass rose medallion recessed on pedestal base (Slot 1)
        appendCylinder(p0: SIMD3(0, 0.045, 0), p1: SIMD3(0, 0.062, 0), r0: R * 0.42, r1: R * 0.38, sides: 20, slot: 1)
        // Turned central baluster pedestal column
        let colTopY = globeY - R * 1.18
        appendCylinder(p0: SIMD3(0, 0.045, 0), p1: SIMD3(0, colTopY * 0.42, 0), r0: R * 0.19, r1: R * 0.11, sides: 18, slot: 0)
        appendCylinder(p0: SIMD3(0, colTopY * 0.42, 0), p1: SIMD3(0, colTopY * 0.72, 0), r0: R * 0.11, r1: R * 0.17, sides: 18, slot: 0)
        appendCylinder(p0: SIMD3(0, colTopY * 0.72, 0), p1: SIMD3(0, colTopY, 0), r0: R * 0.17, r1: R * 0.13, sides: 18, slot: 0)
        // Wide beveled walnut Zodiac Horizon Ring encircling the equator
        appendRing(center: globeCenter, majorR: horizonR, minorR: R * 0.075, majorSegs: 32, minorSegs: 10, axisTiltZ: 0.0, arcStart: 0.0, arcEnd: 2.0 * .pi, slot: 0, flatPlaneXZ: true)
        // 4 Curved wooden quadrant struts connecting column top to horizon ring
        for q in 0..<4 {
            let a = Double(q) * (.pi * 0.5) + (.pi * 0.25)
            let pBot = SIMD3(cos(a) * R * 0.12, colTopY, sin(a) * R * 0.12)
            let pMid = SIMD3(cos(a) * horizonR * 0.65, colTopY + (globeY - colTopY) * 0.35, sin(a) * horizonR * 0.65)
            let pTop = SIMD3(cos(a) * horizonR, globeY - R * 0.05, sin(a) * horizonR)
            appendCylinder(p0: pBot, p1: pMid, r0: R * 0.045, r1: R * 0.040, sides: 10, slot: 0)
            appendCylinder(p0: pMid, p1: pTop, r0: R * 0.040, r1: R * 0.036, sides: 10, slot: 0)
        }

        // --- Slot 1: Graduated Brass Meridian C-Ring Arc, Polar Axis Pins & Equatorial Band ---
        // Full 210° curved brass meridian cradle hugging the tilted globe
        appendRing(center: globeCenter, majorR: R * 1.11, minorR: R * 0.036, majorSegs: 28, minorSegs: 10, axisTiltZ: -tiltRad, arcStart: -.pi * 0.55, arcEnd: .pi * 0.58, slot: 1, flatPlaneXZ: false)
        // Brass polar axis rod piercing globe poles
        let poleDir = SIMD3<Double>(sin(tiltRad), cos(tiltRad), 0)
        appendCylinder(p0: globeCenter - poleDir * (R * 1.15), p1: globeCenter + poleDir * (R * 1.17), r0: R * 0.024, r1: R * 0.024, sides: 12, slot: 1)
        // Top brass finial spire at North Pole
        appendCylinder(p0: globeCenter + poleDir * (R * 1.16), p1: globeCenter + poleDir * (R * 1.32), r0: R * 0.042, r1: 0.004, sides: 12, slot: 1)
        // Subtle brass equatorial band around globe
        appendRing(center: globeCenter, majorR: R * 1.015, minorR: R * 0.015, majorSegs: 32, minorSegs: 8, axisTiltZ: -tiltRad, arcStart: 0.0, arcEnd: 2.0 * .pi, slot: 1, flatPlaneXZ: true)
        // Brass mounting yoke from column top to bottom of meridian ring
        appendCylinder(p0: SIMD3(0, colTopY, 0), p1: globeCenter - SIMD3(0, R * 1.11, 0), r0: R * 0.055, r1: R * 0.042, sides: 14, slot: 1)

        // --- Slot 2: 23.5° Tilted Terrestrial Library Globe Sphere ---
        appendSphere(center: globeCenter, rad: R, rings: 18, sectors: 32, tiltZ: -tiltRad, slot: 2)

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
