import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.5 Classical Luthier & Acoustic Stringed Instrument Generators
// Watertight, manifold, multi-slot Stradivarius Violin & Pernambuco Bow
// ============================================================================

public enum StringInstrumentGenerators {

    /// Generates a watertight, manifold 3-slot Stradivarius-style Classical Concert Violin
    /// standing upright on Y = 0 (soundboard facing +Z; rotate X by -90° to rest flat on a table).
    /// - Slot 0: Flamed amber-varnish arched maple/spruce hourglass soundbox, neck & spiral scroll.
    /// - Slot 1: African ebony fingerboard, chinrest, tailpiece, 4 tuning pegs, endpin & F-hole recesses.
    /// - Slot 2: Carved maple bridge, 4 taut metallic strings & gold fine-tuner hardware.
    public static func classicalViolin(
        length: Double = 1.24,
        width: Double = 0.44,
        bodyDepth: Double = 0.095,
        segments: Int = 36
    ) throws -> MeshHandle {
        let L = max(0.50, min(length, 3.0))
        let W = max(0.18, min(width, 1.2))
        let D = max(0.04, min(bodyDepth, 0.35))
        let segs = max(16, min(segments, 48))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32, smooth: Bool = false) {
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
                faceSlots.append(slot); faceSmooth.append(smooth)
            }
        }

        /// Adds a closed, watertight cylinder between arbitrary 3D points `p0` and `p1`.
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
                let u0 = Float(s) / Float(sides)
                let u1 = Float(s + 1) / Float(sides)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                faceSlots.append(slot); faceSmooth.append(true)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u1, 0), SIMD2(u0, 0)])
                faceSlots.append(slot); faceSmooth.append(false)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u0, 1), SIMD2(u1, 1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Slot 0: Sculpted Arched Stradivarius Hourglass Soundbox (Y = endpinH .. endpinH + bodyLen)
        let endpinH = L * 0.025
        let bodyLen = L * 0.585
        let bodyY0 = endpinH
        let bodyY1 = bodyY0 + bodyLen

        // Authentic lush, rounded Stradivarius figure-8 violin bout half-width envelope along t in [0, 1]
        func boutHalfWidth(_ t: Double) -> Double {
            let clamped = max(0.0, min(1.0, t))
            // Smooth piecewise-cosine interpolation through true Stradivarius control points (t, halfWidth / W):
            // Bottom edge (0.00 -> 0.00), Lower Bout crest (0.24 -> 0.50), Lower C-corner (0.43 -> 0.36),
            // C-Bout waist (0.54 -> 0.295), Upper C-corner (0.64 -> 0.345), Upper Bout crest (0.80 -> 0.415), Neck shoulder (1.00 -> 0.00)
            let knots: [(Double, Double)] = [
                (0.00, 0.00),
                (0.05, 0.28),
                (0.14, 0.455),
                (0.25, 0.500),
                (0.36, 0.445),
                (0.45, 0.335),
                (0.54, 0.285),
                (0.63, 0.330),
                (0.73, 0.405),
                (0.84, 0.415),
                (0.93, 0.315),
                (0.98, 0.165),
                (1.00, 0.00)
            ]
            for i in 0..<(knots.count - 1) {
                let (t0, w0) = knots[i]
                let (t1, w1) = knots[i + 1]
                if clamped <= t1 {
                    let u = (clamped - t0) / max(1e-6, t1 - t0)
                    let smooth = 0.5 - 0.5 * cos(u * .pi)
                    return W * (w0 + (w1 - w0) * smooth)
                }
            }
            return 0.0
        }

        // Build soundbox as watertight lofted cross-section rings along Y (each cross-section is a domed lens/rib profile in XZ!)
        let ySlices = max(24, segs)
        let ringPts = max(20, (segs / 2) * 2) // even count around XZ perimeter
        let botPole = UInt32(positions.count); positions.append(SIMD3(0.0, bodyY0, 0.0))
        let bodyRingStart = UInt32(positions.count)

        for yi in 0..<ySlices {
            // Avoid exact 0 and 1 so poles don't degenerate
            let t = 0.015 + (Double(yi) / Double(ySlices - 1)) * 0.97
            let y = bodyY0 + t * bodyLen
            let hw = max(0.012, boutHalfWidth(t))
            // Longitudinal arching of the spruce belly & maple back
            let longArch = sin(t * .pi)
            let ribHalfZ = D * 0.36
            let archHeight = D * 0.26 * longArch

            for pi in 0..<ringPts {
                let a = (Double(pi) / Double(ringPts)) * 2.0 * .pi
                let nx = cos(a)
                let nz = sin(a)
                // Superellipse ribs + domed top/back belly crest along centerline
                let x = hw * nx
                let dome = pow(max(0.0, 1.0 - nx * nx), 0.85) * archHeight
                let ribZ = (nz >= 0 ? 1.0 : -1.0) * pow(abs(nz), 0.55) * ribHalfZ
                let z = ribZ + (nz >= 0 ? dome : -dome * 0.85)
                positions.append(SIMD3(x, y, z))
            }
        }
        let topPole = UInt32(positions.count); positions.append(SIMD3(0.0, bodyY1, 0.0))

        // Bottom cap fan
        for pi in 0..<ringPts {
            let pn = (pi + 1) % ringPts
            faceCounts.append(3)
            faceIndices.append(contentsOf: [botPole, bodyRingStart + UInt32(pn), bodyRingStart + UInt32(pi)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0.0), SIMD2(Float(pi + 1) / Float(ringPts), 0.02), SIMD2(Float(pi) / Float(ringPts), 0.02)])
            faceSlots.append(0); faceSmooth.append(true)
        }
        // Lofted body quads
        for yi in 0..<(ySlices - 1) {
            let r0 = bodyRingStart + UInt32(yi * ringPts)
            let r1 = bodyRingStart + UInt32((yi + 1) * ringPts)
            let v0 = Float(yi) / Float(ySlices - 1)
            let v1 = Float(yi + 1) / Float(ySlices - 1)
            for pi in 0..<ringPts {
                let pn = (pi + 1) % ringPts
                let u0 = Float(pi) / Float(ringPts)
                let u1 = Float(pi + 1) / Float(ringPts)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(pi), r0 + UInt32(pn), r1 + UInt32(pn), r1 + UInt32(pi)])
                cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                faceSlots.append(0); faceSmooth.append(true)
            }
        }
        // Top cap fan
        let lastBodyRing = bodyRingStart + UInt32((ySlices - 1) * ringPts)
        for pi in 0..<ringPts {
            let pn = (pi + 1) % ringPts
            faceCounts.append(3)
            faceIndices.append(contentsOf: [topPole, lastBodyRing + UInt32(pi), lastBodyRing + UInt32(pn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 1.0), SIMD2(Float(pi) / Float(ringPts), 0.98), SIMD2(Float(pi + 1) / Float(ringPts), 0.98)])
            faceSlots.append(0); faceSmooth.append(true)
        }

        // 2. Slot 0: Carved Maple Neck, Heel, Pegbox & Spiral Volute Scroll Headstock
        let neckStartY = bodyY1 - L * 0.02
        let nutY = L * 0.865
        let pegboxTopY = L * 0.955
        let scrollCenterY = L * 0.968
        let neckW = W * 0.135
        let neckZ = D * 0.14

        // Neck heel & tapered shaft
        appendBox(center: SIMD3(0.0, (neckStartY + nutY) * 0.5, neckZ * 0.4), size: SIMD3(neckW, nutY - neckStartY + 0.02, D * 0.36), slot: 0, smooth: true)
        // Pegbox
        appendBox(center: SIMD3(0.0, (nutY + pegboxTopY) * 0.5, neckZ * 0.12), size: SIMD3(neckW * 1.18, pegboxTopY - nutY + 0.01, D * 0.42), slot: 0, smooth: false)
        // Spiral Volute Scroll (sculpted concentric stepped cylinders along X!)
        let scrollR = neckW * 0.72
        appendCylinder(p0: SIMD3(-neckW * 0.72, scrollCenterY, -D * 0.06), p1: SIMD3(neckW * 0.72, scrollCenterY, -D * 0.06), r0: scrollR, r1: scrollR, sides: 16, slot: 0)
        appendCylinder(p0: SIMD3(-neckW * 0.88, scrollCenterY + scrollR * 0.08, -D * 0.06), p1: SIMD3(neckW * 0.88, scrollCenterY + scrollR * 0.08, -D * 0.06), r0: scrollR * 0.58, r1: scrollR * 0.58, sides: 14, slot: 0)
        appendCylinder(p0: SIMD3(-neckW * 1.02, scrollCenterY + scrollR * 0.12, -D * 0.06), p1: SIMD3(neckW * 1.02, scrollCenterY + scrollR * 0.12, -D * 0.06), r0: scrollR * 0.30, r1: scrollR * 0.30, sides: 12, slot: 0)

        // 3. Slot 1: African Ebony Fingerboard, Tailpiece, Chinrest, Endpin, 4 Tuning Pegs & Twin Carved F-Holes
        let bellyCrestZ = D * 0.62
        // Endpin button resting cleanly on Y = 0
        appendCylinder(p0: SIMD3(0.0, 0.0, 0.0), p1: SIMD3(0.0, endpinH + 0.015, 0.0), r0: W * 0.036, r1: W * 0.028, sides: 12, slot: 1)

        // Sleek Ebony Fingerboard hovering cleanly above upper belly and running up the neck to the nut
        let fbBotY = bodyY0 + bodyLen * 0.65
        let fbTopY = nutY + 0.008
        let fbSegs = 8
        for i in 0..<fbSegs {
            let t0 = Double(i) / Double(fbSegs)
            let t1 = Double(i + 1) / Double(fbSegs)
            let tm = 0.5 * (t0 + t1)
            let ym = fbBotY + tm * (fbTopY - fbBotY)
            let segH = (fbTopY - fbBotY) / Double(fbSegs) + 0.003
            let wCur = neckW * (1.58 - 0.56 * tm)
            let zCur = (bellyCrestZ + D * 0.12) * (1.0 - tm) + (neckZ + D * 0.24) * tm
            appendBox(center: SIMD3(0.0, ym, zCur), size: SIMD3(wCur, segH, D * 0.13), slot: 1, smooth: false)
        }
        // Ebony Nut Ridge
        appendBox(center: SIMD3(0.0, nutY + 0.004, neckZ + D * 0.30), size: SIMD3(neckW * 1.05, 0.012, D * 0.10), slot: 1, smooth: false)

        // Sculpted Ebony Tailpiece on lower bout (+Z)
        let tpBotY = bodyY0 + bodyLen * 0.05
        let tpTopY = bodyY0 + bodyLen * 0.31
        for i in 0..<5 {
            let tm = (Double(i) + 0.5) / 5.0
            let ym = tpBotY + tm * (tpTopY - tpBotY)
            let segH = (tpTopY - tpBotY) / 5.0 + 0.003
            let wCur = neckW * (0.78 + 0.68 * tm)
            let zCur = bellyCrestZ * (0.65 + 0.35 * sin((0.05 + 0.26 * tm) * .pi)) + D * 0.10
            appendBox(center: SIMD3(0.0, ym, zCur), size: SIMD3(wCur, segH, D * 0.095), slot: 1, smooth: false)
        }

        // Ergonomic Ebony Chinrest nestled gracefully inside lower-left bout rim (-X, +Z)
        let crX = -W * 0.215
        let crY = bodyY0 + bodyLen * 0.165
        let crZ = bellyCrestZ * 0.86 + D * 0.11
        appendCylinder(
            p0: SIMD3(crX, crY, crZ - D * 0.10),
            p1: SIMD3(crX, crY, crZ + D * 0.055),
            r0: W * 0.135,
            r1: W * 0.142,
            sides: 18,
            slot: 1
        )

        // 4 Sculpted Ebony Tuning Pegs (2 left, 2 right of pegbox)
        let pegYs: [(Double, Double)] = [
            (nutY + (pegboxTopY - nutY) * 0.22, -1.0),
            (nutY + (pegboxTopY - nutY) * 0.44,  1.0),
            (nutY + (pegboxTopY - nutY) * 0.66, -1.0),
            (nutY + (pegboxTopY - nutY) * 0.85,  1.0)
        ]
        for (py, side) in pegYs {
            let shaftStart = SIMD3(0.0, py, neckZ * 0.12)
            let shaftEnd = SIMD3(side * neckW * 1.48, py, neckZ * 0.12)
            appendCylinder(p0: shaftStart, p1: shaftEnd, r0: neckW * 0.13, r1: neckW * 0.16, sides: 10, slot: 1)
            // Paddle head
            appendBox(center: SIMD3(side * neckW * 1.75, py, neckZ * 0.12), size: SIMD3(neckW * 0.65, neckW * 0.48, neckW * 0.18), slot: 1, smooth: false)
        }

        // Twin Iconic Acoustic F-Hole Sound Slits flanking the C-bout waist on +Z soundboard (continuous S-curve cylinders!)
        for side in [-1.0, 1.0] {
            let fSteps = 9
            var fPts: [SIMD3<Double>] = []
            for fi in 0..<fSteps {
                let u = Double(fi) / Double(fSteps - 1)
                let fy = bodyY0 + bodyLen * (0.37 + 0.23 * u)
                let fx = side * W * (0.155 + 0.038 * cos(u * .pi) + 0.014 * sin(u * 2.0 * .pi))
                let tNorm = (fy - bodyY0) / bodyLen
                let nx = min(0.95, abs(fx) / max(0.02, boutHalfWidth(tNorm)))
                let fz = D * 0.36 + D * 0.26 * sin(tNorm * .pi) * pow(max(0.0, 1.0 - nx * nx), 0.85) + 0.005
                fPts.append(SIMD3(fx, fy, fz))
            }
            // Continuous carved S-slit segments + rounded upper/lower circular eyes
            for fi in 0..<(fPts.count - 1) {
                appendCylinder(p0: fPts[fi], p1: fPts[fi + 1], r0: W * 0.012, r1: W * 0.012, sides: 8, slot: 1)
            }
            for eyePt in [fPts.first!, fPts.last!] {
                appendCylinder(p0: eyePt - SIMD3(0, 0, 0.004), p1: eyePt + SIMD3(0, 0, 0.004), r0: W * 0.024, r1: W * 0.024, sides: 10, slot: 1)
            }
        }

        // 4. Slot 2: Carved Acoustic Maple Bridge, 4 Taut Metallic Strings & Gold Fine-Tuner Bar
        let bridgeY = bodyY0 + bodyLen * 0.485
        let bridgeBaseZ = bellyCrestZ - D * 0.02
        let bridgeTopZ = bellyCrestZ + D * 0.30
        appendBox(
            center: SIMD3(0.0, bridgeY, 0.5 * (bridgeBaseZ + bridgeTopZ)),
            size: SIMD3(neckW * 1.46, L * 0.012, bridgeTopZ - bridgeBaseZ),
            slot: 2,
            smooth: false
        )
        // Gold Fine-Tuner Accent Bar on Tailpiece
        appendBox(
            center: SIMD3(0.0, tpTopY - 0.012, bellyCrestZ * 0.96 + D * 0.145),
            size: SIMD3(neckW * 1.32, L * 0.015, D * 0.055),
            slot: 2,
            smooth: false
        )

        // 4 Taut Silver/Gold Metallic Strings (G, D, A, E) running tailpiece -> bridge crown -> nut!
        let stringXs: [Double] = [-0.48, -0.16, 0.16, 0.48]
        let tailAnchorZ = bellyCrestZ * 0.96 + D * 0.155
        let nutAnchorZ = neckZ + D * 0.355
        for (si, sxNorm) in stringXs.enumerated() {
            let xTail = sxNorm * neckW * 1.05
            let xBridge = sxNorm * neckW * 1.15
            let xNut = sxNorm * neckW * 0.72
            let zBridge = bridgeTopZ + (1.0 - abs(sxNorm) * 0.35) * 0.005
            let strRad = L * (0.0024 - Double(si) * 0.00025)
            // Segment A: Tailpiece -> Bridge
            appendCylinder(
                p0: SIMD3(xTail, tpTopY - 0.01, tailAnchorZ),
                p1: SIMD3(xBridge, bridgeY, zBridge),
                r0: strRad,
                r1: strRad,
                sides: 6,
                slot: 2
            )
            // Segment B: Bridge -> Ebony Nut
            appendCylinder(
                p0: SIMD3(xBridge, bridgeY, zBridge),
                p1: SIMD3(xNut, nutY + 0.004, nutAnchorZ),
                r0: strRad,
                r1: strRad,
                sides: 6,
                slot: 2
            )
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

    /// Generates a watertight, manifold 2-slot Pernambuco Concert Violin Bow resting vertically on Y = 0 (length along +Y).
    /// - Slot 0: Gracefully cambered Pernambuco wood stick, swan-head tip & ebony frog.
    /// - Slot 1: Taut white horsehair ribbon, silver wire winding & pearl adjuster screw button.
    public static func violinBow(
        length: Double = 1.48,
        segments: Int = 18
    ) throws -> MeshHandle {
        let L = max(0.5, min(length, 3.0))
        let stickR = L * 0.0068
        let segs = max(10, min(segments, 32))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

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
                faceSlots.append(slot)
            }
        }

        // 1. Slot 0: Cambered Pernambuco Bow Stick lofted from heel (y = L*0.03) to swan tip (y = L)
        let stickSlices = segs
        let sides = 8
        let pBot = UInt32(positions.count); positions.append(SIMD3(0.0, L * 0.03, 0.0))
        let stickStart = UInt32(positions.count)
        for i in 0..<stickSlices {
            let t = Double(i) / Double(stickSlices - 1)
            let y = L * (0.03 + 0.96 * t)
            // Classic inward bow camber toward horsehair (+Z), then flaring back at tip
            let z = L * 0.018 * sin(t * .pi)
            let r = stickR * (1.10 - 0.42 * t)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(SIMD3(r * cos(a), y, z + r * sin(a)))
            }
        }
        let pTop = UInt32(positions.count); positions.append(SIMD3(0.0, L * 0.99, 0.0))

        for s in 0..<sides {
            let sn = (s + 1) % sides
            faceCounts.append(3)
            faceIndices.append(contentsOf: [pBot, stickStart + UInt32(sn), stickStart + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0), SIMD2(1, 0), SIMD2(0, 0)])
            faceSlots.append(0)
        }
        for i in 0..<(stickSlices - 1) {
            let r0 = stickStart + UInt32(i * sides)
            let r1 = stickStart + UInt32((i + 1) * sides)
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(s), r0 + UInt32(sn), r1 + UInt32(sn), r1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
                faceSlots.append(0)
            }
        }
        let lastStick = stickStart + UInt32((stickSlices - 1) * sides)
        for s in 0..<sides {
            let sn = (s + 1) % sides
            faceCounts.append(3)
            faceIndices.append(contentsOf: [pTop, lastStick + UInt32(s), lastStick + UInt32(sn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 1), SIMD2(0, 1), SIMD2(1, 1)])
            faceSlots.append(0)
        }

        // Sculpted Frog at Heel & Swan-Head Tip (Slot 0)
        let hairZ = L * 0.036
        appendBox(center: SIMD3(0.0, L * 0.085, hairZ * 0.55), size: SIMD3(stickR * 2.4, L * 0.085, hairZ * 1.05), slot: 0)
        appendBox(center: SIMD3(0.0, L * 0.985, hairZ * 0.52), size: SIMD3(stickR * 1.9, L * 0.028, hairZ * 1.05), slot: 0)

        // 2. Slot 1: Pearl/Silver Adjuster Screw Button, Silver Thumb Winding & Taut White Horsehair Ribbon
        appendBox(center: SIMD3(0.0, L * 0.015, 0.0), size: SIMD3(stickR * 2.5, L * 0.030, stickR * 2.5), slot: 1)
        appendBox(center: SIMD3(0.0, L * 0.165, L * 0.009), size: SIMD3(stickR * 2.35, L * 0.065, stickR * 2.35), slot: 1)
        // Taut Horsehair Ribbon running cleanly from Frog to Swan-Head Tip!
        appendBox(center: SIMD3(0.0, L * 0.545, hairZ), size: SIMD3(stickR * 1.95, L * 0.86, stickR * 0.42), slot: 1)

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
        if !faceIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: faceIDs, smooth: true).get().mesh
        }
        let slot1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !slot1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }
}
