import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.2 Automotive Industrial Design Generators
// Watertight, manifold, multi-slot parametric Concept Hypercar & Alloy Wheel
// ============================================================================

public enum AutomotiveDesignGenerators {

    /// Generates a watertight, manifold 4-slot Concept Electric Hypercar Coupe body aligned along +Z (nose at +Z, tail at -Z).
    /// - Slot 0: Sculpted double-curved clearcoat metallic monocoque bodywork & integrated ducktail wing.
    /// - Slot 1: Flush wrap-around tinted panoramic cockpit glass canopy.
    /// - Slot 2: Razor-thin signature front & rear LED lightbar blades.
    /// - Slot 3: Carbon-fiber front aero splitter, side skirts, rear diffuser & GT wing struts.
    public static func conceptSupercar(
        length: Double = 4.65,
        width: Double = 2.04,
        height: Double = 1.16,
        segments: Int = 26
    ) throws -> MeshHandle {
        let L = max(2.8, min(length, 8.0))
        let W = max(1.4, min(width, 3.6))
        let H = max(0.85, min(height, 2.2))
        let nz = max(14, min(segments, 40))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(
            center: SIMD3<Double>,
            size: SIMD3<Double>,
            slot: UInt32,
            smooth: Bool = false,
            pitchX: Double = 0.0
        ) {
            let hx = size.x * 0.5
            let hy = size.y * 0.5
            let hz = size.z * 0.5
            let cP = cos(pitchX)
            let sP = sin(pitchX)
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local {
                let ry = p.y * cP - p.z * sP
                let rz = p.y * sP + p.z * cP
                positions.append(center + SIMD3(p.x, ry, rz))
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
                faceSlots.append(slot)
                faceSmooth.append(smooth)
            }
        }

        // Helper to loft a closed 12-point superellipse cross-section along Z (from tail t=0 to nose t=1)
        func loftShell(
            zStart: Double,
            zEnd: Double,
            stepsZ: Int,
            ringPts: Int,
            profileFn: (Double) -> (halfW: Double, yBot: Double, yTop: Double, crownBias: Double, sidePinch: Double),
            slot: UInt32,
            smooth: Bool
        ) {
            let nR = max(8, ringPts)
            let startIdx = UInt32(positions.count)
            for iz in 0...stepsZ {
                let t = Double(iz) / Double(stepsZ)
                let z = zStart + (zEnd - zStart) * t
                let prof = profileFn(t)
                let yMid = 0.5 * (prof.yBot + prof.yTop)
                let ry = max(0.015, 0.5 * (prof.yTop - prof.yBot))
                let rx = max(0.025, prof.halfW)
                for ir in 0..<nR {
                    let a = (Double(ir) / Double(nR)) * 2.0 * .pi
                    let ca = cos(a)
                    let sa = sin(a)
                    // Superellipse exponent for sleek automotive shoulder crease
                    let signX = ca >= 0 ? 1.0 : -1.0
                    let signY = sa >= 0 ? 1.0 : -1.0
                    let expN = (sa > 0) ? prof.crownBias : 0.65
                    let xNorm = signX * pow(abs(ca), 0.72)
                    let yNorm = signY * pow(abs(sa), expN)
                    // Slight inward upper greenhouse tumblehome
                    let tumble = (sa > 0.15) ? (1.0 - prof.sidePinch * pow(sa, 1.5)) : 1.0
                    let x = xNorm * rx * tumble
                    let y = yMid + yNorm * ry
                    positions.append(SIMD3(x, y, z))
                }
            }
            let tailCap = UInt32(positions.count)
            let pTail = profileFn(0.0)
            positions.append(SIMD3(0.0, 0.5 * (pTail.yBot + pTail.yTop), zStart))
            let noseCap = UInt32(positions.count)
            let pNose = profileFn(1.0)
            positions.append(SIMD3(0.0, 0.5 * (pNose.yBot + pNose.yTop), zEnd))

            for iz in 0..<stepsZ {
                let r0 = startIdx + UInt32(iz * nR)
                let r1 = startIdx + UInt32((iz + 1) * nR)
                let v0 = Float(iz) / Float(stepsZ)
                let v1 = Float(iz + 1) / Float(stepsZ)
                for ir in 0..<nR {
                    let irn = (ir + 1) % nR
                    let u0 = Float(ir) / Float(nR)
                    let u1 = Float(ir + 1) / Float(nR)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(ir), r0 + UInt32(irn), r1 + UInt32(irn), r1 + UInt32(ir)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                    faceSlots.append(slot)
                    faceSmooth.append(smooth)
                }
            }
            // Tail cap (-Z)
            for ir in 0..<nR {
                let irn = (ir + 1) % nR
                faceCounts.append(3)
                faceIndices.append(contentsOf: [tailCap, startIdx + UInt32(irn), startIdx + UInt32(ir)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
            // Nose cap (+Z)
            let lastR = startIdx + UInt32(stepsZ * nR)
            for ir in 0..<nR {
                let irn = (ir + 1) % nR
                faceCounts.append(3)
                faceIndices.append(contentsOf: [noseCap, lastR + UInt32(ir), lastR + UInt32(irn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
                faceSlots.append(slot)
                faceSmooth.append(false)
            }
        }

        // 1. Slot 0: Sculpted Lower Monocoque Bodywork (tail z=-L/2 -> nose z=+L/2)
        // Pinched neatly at front & rear wheel axles (t ~ 0.215 and t ~ 0.785) so wheels sit cleanly in arches!
        let clearance = H * 0.165
        loftShell(
            zStart: -L * 0.48,
            zEnd: L * 0.48,
            stepsZ: nz,
            ringPts: 20,
            profileFn: { t in
                let endTaper = sin(pow(t, 0.88) * .pi)
                let baseW = (W * 0.46) * (0.58 + 0.42 * pow(max(0.04, endTaper), 0.36))
                // Sculpted wheel-well tuck at rear (t~0.21) & front (t~0.79) axles so rims never clip bodywork!
                let rearWellCut  = -0.145 * W * exp(-pow((t - 0.21) / 0.085, 2.0))
                let frontWellCut = -0.145 * W * exp(-pow((t - 0.79) / 0.085, 2.0))
                let midBodyFlare =  0.045 * W * exp(-pow((t - 0.50) / 0.16, 2.0))
                let halfW = max(W * 0.24, baseW + rearWellCut + frontWellCut + midBodyFlare)

                let yBot = clearance + (t < 0.10 ? (0.10 - t) * H * 0.85 : 0.0) + (t > 0.90 ? (t - 0.90) * H * 0.50 : 0.0)
                let deckSlope = H * (0.76 - 0.31 * pow(t, 1.32))
                let rearBulge = H * 0.10 * exp(-pow((t - 0.22) / 0.14, 2.0))
                let frontArch = H * 0.09 * exp(-pow((t - 0.78) / 0.11, 2.0))
                let noseDrop = (t > 0.86) ? -H * 0.20 * pow((t - 0.86) / 0.14, 1.5) : 0.0
                let yTop = max(yBot + 0.14, deckSlope + rearBulge + frontArch + noseDrop)
                return (halfW, yBot, yTop, 0.84, 0.16)
            },
            slot: 0,
            smooth: true
        )

        // 2. Slot 1: Flush Wrap-Around Panoramic Teardrop Cockpit Glass Canopy
        loftShell(
            zStart: -L * 0.26,
            zEnd: L * 0.28,
            stepsZ: 18,
            ringPts: 18,
            profileFn: { t in
                let arc = sin(t * .pi)
                let halfW = (W * 0.345) * pow(max(0.05, arc), 0.58)
                let yBot = H * (0.58 - 0.06 * t)
                let roofPeak = H * (0.47 * pow(max(0.0, sin(pow(t, 0.82) * .pi)), 0.72))
                let yTop = yBot + max(0.06, roofPeak)
                return (halfW, yBot, yTop, 0.92, 0.28)
            },
            slot: 1,
            smooth: true
        )

        // 3. Slot 3: Carbon-Fiber Front Aero Splitter, Side Skirts, Rear Diffuser & Active GT Wing!
        appendBox(center: SIMD3(0.0, clearance * 0.82, L * 0.385), size: SIMD3(W * 0.66, 0.040, L * 0.15), slot: 3)
        appendBox(center: SIMD3(-W * 0.43, clearance * 0.94, 0.0), size: SIMD3(0.095, 0.070, L * 0.42), slot: 3)
        appendBox(center: SIMD3( W * 0.43, clearance * 0.94, 0.0), size: SIMD3(0.095, 0.070, L * 0.42), slot: 3)
        appendBox(center: SIMD3(0.0, clearance * 1.08, -L * 0.42), size: SIMD3(W * 0.68, 0.15, L * 0.15), slot: 3)
        // Rear Carbon GT Spoiler Wing + Twin Swan-Neck Pylons
        appendBox(center: SIMD3(0.0, H * 0.94, -L * 0.44), size: SIMD3(W * 0.86, 0.042, 0.28), slot: 3, smooth: false, pitchX: 0.10)
        appendBox(center: SIMD3(-W * 0.43, H * 0.94, -L * 0.44), size: SIMD3(0.028, 0.15, 0.34), slot: 3)
        appendBox(center: SIMD3( W * 0.43, H * 0.94, -L * 0.44), size: SIMD3(0.028, 0.15, 0.34), slot: 3)
        appendBox(center: SIMD3(-W * 0.19, H * 0.82, -L * 0.41), size: SIMD3(0.042, 0.22, 0.13), slot: 3)
        appendBox(center: SIMD3( W * 0.19, H * 0.82, -L * 0.41), size: SIMD3(0.042, 0.22, 0.13), slot: 3)

        // 4. Slot 2: Flush Razor-Sharp Emissive Front & Rear Signature LED Lightbar Blades
        appendBox(center: SIMD3(0.0, H * 0.34, L * 0.455), size: SIMD3(W * 0.42, 0.036, 0.065), slot: 2)
        appendBox(center: SIMD3(0.0, H * 0.62, -L * 0.468), size: SIMD3(W * 0.56, 0.042, 0.065), slot: 2)

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let smoothIDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSmooth.count && faceSmooth[idx]) ? f.id : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2, 3] {
            let sIDs = faces.enumerated().compactMap { idx, f in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? f.id : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Forged Performance Alloy Wheel & Tire resting on Y = 0 (axle along X).
    /// - Slot 0: Rounded-shoulder radial rubber tire carcass.
    /// - Slot 1: Deep concave forged brushed-alloy rim barrel, split-spoke star & center hub.
    /// - Slot 2: Ventilated brake rotor & performance brake caliper.
    public static func alloyWheel(
        radius: Double = 0.36,
        width: Double = 0.28,
        spokes: Int = 5,
        segments: Int = 32
    ) throws -> MeshHandle {
        let r = max(0.18, min(radius, 1.2))
        let w = max(0.10, min(width, 0.8))
        let nSpokes = max(5, min(spokes, 12))
        let segs = max(16, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        // Revolve profile around X axis centered at (0, r, 0) so wheel rests cleanly on Y = 0!
        func addRevolvedWheelRing(profile: [(x: Double, rad: Double)], slot: UInt32) {
            let nP = profile.count
            let startIdx = UInt32(positions.count)
            for pt in profile {
                for s in 0..<segs {
                    let a = (Double(s) / Double(segs)) * 2.0 * .pi
                    let y = r + pt.rad * cos(a)
                    let z = pt.rad * sin(a)
                    positions.append(SIMD3(pt.x, y, z))
                }
            }
            for j in 0..<nP {
                let jn = (j + 1) % nP
                let r0 = startIdx + UInt32(j * segs)
                let r1 = startIdx + UInt32(jn * segs)
                let v0 = Float(j) / Float(nP)
                let v1 = Float(j + 1) / Float(nP)
                for s in 0..<segs {
                    let sn = (s + 1) % segs
                    let u0 = Float(s) / Float(segs)
                    let u1 = Float(s + 1) / Float(segs)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot)
                }
            }
        }

        func addCylinderX(x0: Double, x1: Double, rad: Double, slot: UInt32) {
            let c0 = UInt32(positions.count); positions.append(SIMD3(x0, r, 0))
            let c1 = UInt32(positions.count); positions.append(SIMD3(x1, r, 0))
            let r0 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(x0, r + rad * cos(a), rad * sin(a)))
            }
            let r1 = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                positions.append(SIMD3(x1, r + rad * cos(a), rad * sin(a)))
            }
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, r0 + UInt32(s), r0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(slot)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot)
            }
        }

        func addSpokeBox(angle: Double, xPos: Double, radialStart: Double, radialEnd: Double, thickX: Double, thickTang: Double, slot: UInt32) {
            let dirY = cos(angle), dirZ = sin(angle)
            let tanY = -sin(angle), tanZ = cos(angle)
            let hx = thickX * 0.5
            let ht = thickTang * 0.5
            let pList: [SIMD3<Double>] = [
                SIMD3(xPos - hx, r + dirY * radialStart - tanY * ht, dirZ * radialStart - tanZ * ht),
                SIMD3(xPos + hx, r + dirY * radialStart - tanY * ht, dirZ * radialStart - tanZ * ht),
                SIMD3(xPos + hx, r + dirY * radialEnd   - tanY * ht * 0.72, dirZ * radialEnd - tanZ * ht * 0.72),
                SIMD3(xPos - hx, r + dirY * radialEnd   - tanY * ht * 0.72, dirZ * radialEnd - tanZ * ht * 0.72),
                SIMD3(xPos - hx, r + dirY * radialStart + tanY * ht, dirZ * radialStart + tanZ * ht),
                SIMD3(xPos + hx, r + dirY * radialStart + tanY * ht, dirZ * radialStart + tanZ * ht),
                SIMD3(xPos + hx, r + dirY * radialEnd   + tanY * ht * 0.72, dirZ * radialEnd + tanZ * ht * 0.72),
                SIMD3(xPos - hx, r + dirY * radialEnd   + tanY * ht * 0.72, dirZ * radialEnd + tanZ * ht * 0.72)
            ]
            let base = UInt32(positions.count)
            positions.append(contentsOf: pList)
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
                faceSlots.append(slot)
            }
        }

        let hw = w * 0.5
        let rimR = r * 0.73

        // 1. Slot 0: Performance Low-Profile Tire Carcass (closed torus-like rectangular cross-section)
        let tireProfile: [(x: Double, rad: Double)] = [
            (-hw * 0.90, rimR * 0.96),
            (-hw * 1.00, r * 0.88),
            (-hw * 0.92, r * 0.99),
            ( hw * 0.92, r * 0.99),
            ( hw * 1.00, r * 0.88),
            ( hw * 0.90, rimR * 0.96)
        ]
        addRevolvedWheelRing(profile: tireProfile, slot: 0)

        // 2. Slot 1: Forged Alloy Rim Barrel + Hub + Split-Spoke Star
        let rimProfile: [(x: Double, rad: Double)] = [
            (-hw * 0.86, rimR * 0.88),
            (-hw * 0.92, rimR * 1.00),
            ( hw * 0.92, rimR * 1.00),
            ( hw * 0.86, rimR * 0.88)
        ]
        addRevolvedWheelRing(profile: rimProfile, slot: 1)
        addCylinderX(x0: -hw * 0.45, x1: hw * 0.56, rad: r * 0.21, slot: 1)
        for k in 0..<nSpokes {
            let baseA = (Double(k) / Double(nSpokes)) * 2.0 * .pi
            // Twin Y-split forged spokes on BOTH wheel faces (+X and -X)
            for delta in [-0.14, 0.14] {
                addSpokeBox(angle: baseA + delta, xPos:  hw * 0.48, radialStart: r * 0.16, radialEnd: rimR * 0.93, thickX: w * 0.14, thickTang: r * 0.085, slot: 1)
                addSpokeBox(angle: baseA + delta, xPos: -hw * 0.48, radialStart: r * 0.16, radialEnd: rimR * 0.93, thickX: w * 0.14, thickTang: r * 0.085, slot: 1)
            }
        }

        // 3. Slot 2: Ventilated Brake Rotor + Caliper Accent inside the rim
        addCylinderX(x0: -hw * 0.18, x1: hw * 0.18, rad: rimR * 0.72, slot: 2)
        addSpokeBox(angle: 0.45, xPos: 0.0, radialStart: rimR * 0.48, radialEnd: rimR * 0.82, thickX: w * 0.36, thickTang: r * 0.22, slot: 2)

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let allIDs = faces.map(\.id)
        if !allIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faces.enumerated().compactMap { idx, f in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? f.id : nil
            }
            if !sIDs.isEmpty {
                mesh = (try? mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh) ?? mesh
            }
        }
        return mesh
    }
}
