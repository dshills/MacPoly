import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.9 Cathedral Heritage & Acoustic Architecture Generators
// Watertight, manifold Grand Cathedral Pipe Organ & Gothic Tracery Rose Window
// ============================================================================

public enum CathedralHeritageGenerators {

    /// Generates a watertight, manifold 3-slot Grand Cathedral Pipe Organ resting on Y = 0, facing +Z.
    /// - Slot 0: Carved Gothic timber organ casework, twin flanking pedal pipe towers with pinnacle spires, central crowned prospect bay & organist bench.
    /// - Slot 1: 35 graduated cylindrical organ pipes with conical feet across the outer towers, flanking flats & central V-arch prospect.
    /// - Slot 2: 3-manual tiered ivory/ebony keyboards, draw-knob stop jambs, gilded cornice finials & music desk.
    public static func grandPipeOrgan(
        width: Double = 5.4,
        height: Double = 7.2,
        depth: Double = 2.0
    ) throws -> MeshHandle {
        let W = max(2.4, min(width, 16.0))
        let H = max(3.2, min(height, 22.0))
        let D = max(0.9, min(depth, 6.0))
        let halfW = W * 0.5
        let halfD = D * 0.5
        let baseH = H * 0.30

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

        func appendOrganPipe(x: Double, z: Double, yBase: Double, totalH: Double, radius: Double) {
            let footH = min(totalH * 0.16, radius * 5.2)
            // Conical pipe foot
            appendCylinder(
                p0: SIMD3(x, yBase, z),
                p1: SIMD3(x, yBase + footH, z),
                r0: radius * 0.24, r1: radius, sides: 12, slot: 1
            )
            // Cylindrical speaking resonator body
            appendCylinder(
                p0: SIMD3(x, yBase + footH, z),
                p1: SIMD3(x, yBase + totalH, z),
                r0: radius, r1: radius * 0.98, sides: 12, slot: 1
            )
            // Crisp labial mouth collar trim (Slot 2)
            appendBox(
                center: SIMD3(x, yBase + footH + radius * 0.35, z + radius * 0.85),
                size: SIMD3(radius * 1.15, radius * 0.42, radius * 0.30),
                slot: 2
            )
        }

        // 1. Monumental Lower Carved Casework Pedestal & Windchest Plinth (Slot 0)
        appendBox(center: SIMD3(0, baseH * 0.5, -halfD * 0.12), size: SIMD3(W * 0.96, baseH, D * 0.86), slot: 0)
        // Stepped windchest cornice molding supporting the pipe facade
        appendBox(center: SIMD3(0, baseH + 0.08, 0.0), size: SIMD3(W * 1.02, 0.18, D * 0.98), slot: 0)
        // Recessed rear soundbox behind pipes
        appendBox(center: SIMD3(0, baseH + (H - baseH) * 0.42, -halfD * 0.46), size: SIMD3(W * 0.90, (H - baseH) * 0.82, D * 0.44), slot: 0)

        // Vertical Gothic case pilasters dividing the 5 prospect bays + crowning entablature
        let pilasterXs: [Double] = [-halfW * 0.95, -halfW * 0.56, -halfW * 0.22, halfW * 0.22, halfW * 0.56, halfW * 0.95]
        for (idx, px) in pilasterXs.enumerated() {
            let isOuter = (idx == 0 || idx == 5)
            let isCenter = (idx == 2 || idx == 3)
            let topY = isOuter ? H * 0.90 : (isCenter ? H * 0.84 : H * 0.74)
            appendBox(center: SIMD3(px, baseH + (topY - baseH) * 0.5, halfD * 0.14), size: SIMD3(W * 0.048, topY - baseH, D * 0.42), slot: 0)
            // Gothic carved finial spire atop each pilaster (Slot 2 gilded)
            appendCylinder(p0: SIMD3(px, topY, halfD * 0.16), p1: SIMD3(px, topY + H * 0.095, halfD * 0.16), r0: W * 0.028, r1: W * 0.004, sides: 8, slot: 2)
        }

        // Crowning Carved Tower Caps (Outer Pedal Towers + Central Crown Canopy)
        for sign in [-1.0, 1.0] {
            let tx = sign * halfW * 0.755
            appendBox(center: SIMD3(tx, H * 0.91, halfD * 0.18), size: SIMD3(W * 0.24, H * 0.055, D * 0.50), slot: 0)
            appendCylinder(p0: SIMD3(tx, H * 0.935, halfD * 0.22), p1: SIMD3(tx, H * 1.02, halfD * 0.22), r0: W * 0.065, r1: W * 0.008, sides: 8, slot: 2)
        }
        // Central crowned prospect canopy
        appendBox(center: SIMD3(0, H * 0.85, halfD * 0.14), size: SIMD3(W * 0.48, H * 0.055, D * 0.48), slot: 0)
        appendCylinder(p0: SIMD3(0, H * 0.875, halfD * 0.18), p1: SIMD3(0, H * 0.97, halfD * 0.18), r0: W * 0.075, r1: W * 0.010, sides: 8, slot: 2)

        // 2. 35 Graduated Gleaming Organ Pipes across 5 Symmetrical Cathedral Bays (Slot 1)
        let pipeBaseY = baseH + 0.17
        let pipeZ = halfD * 0.16

        // Left & Right Outer Bass Pedal Towers (5 tall pipes each, tallest in center of tower = 10 pipes)
        for sign in [-1.0, 1.0] {
            let centerX = sign * halfW * 0.755
            let span = W * 0.16
            for i in 0..<5 {
                let u = Double(i) / 4.0 - 0.5 // -0.5 .. +0.5
                let arch = 1.0 - abs(u) * 0.36
                let px = centerX + u * span
                let pz = pipeZ + (0.5 - abs(u)) * D * 0.14
                let pH = (H * 0.88 - pipeBaseY) * arch
                appendOrganPipe(x: px, z: pz, yBase: pipeBaseY, totalH: pH, radius: W * 0.0175 * (0.85 + 0.25 * arch))
            }
        }
        // Left & Right Intermediate Choir Flats (7 pipes each, rising smoothly toward center = 14 pipes)
        for sign in [-1.0, 1.0] {
            let xInner = sign * halfW * 0.265
            let xOuter = sign * halfW * 0.515
            for i in 0..<7 {
                let t = Double(i) / 6.0 // 0 = inner, 1 = outer
                let px = xInner + (xOuter - xInner) * t
                let arch = 0.72 + 0.28 * sin(t * .pi)
                let pH = (H * 0.73 - pipeBaseY) * arch
                appendOrganPipe(x: px, z: pipeZ - D * 0.04, yBase: pipeBaseY, totalH: pH, radius: W * 0.0125)
            }
        }
        // Central Great Organ Prospect Bay (11 pipes in a majestic cathedral V-crown = 11 pipes -> 35 total!)
        for i in 0..<11 {
            let u = Double(i) / 10.0 - 0.5 // -0.5 .. +0.5
            let px = u * (W * 0.38)
            let arch = 1.0 - abs(u) * 0.48
            let pz = pipeZ + (0.5 - abs(u)) * D * 0.12
            let pH = (H * 0.82 - pipeBaseY) * arch
            appendOrganPipe(x: px, z: pz, yBase: pipeBaseY, totalH: pH, radius: W * 0.0145 * (0.85 + 0.22 * arch))
        }

        // 3. Organist Console Niche, 3-Manual Tiered Keyboards, Stop Jambs & Bench (Slots 0 & 2)
        let consoleZ = halfD * 0.44
        let consoleW = min(W * 0.36, 1.75)
        // Side cheeks of console
        for sign in [-1.0, 1.0] {
            appendBox(center: SIMD3(sign * consoleW * 0.52, baseH * 0.44, consoleZ), size: SIMD3(0.08, baseH * 0.86, D * 0.36), slot: 0)
            // Angled stop jamb panel with gilded draw-knobs (Slot 2)
            for row in 0..<4 {
                let ky = baseH * 0.48 + Double(row) * 0.085
                appendCylinder(
                    p0: SIMD3(sign * consoleW * 0.45, ky, consoleZ + D * 0.06),
                    p1: SIMD3(sign * consoleW * 0.45, ky, consoleZ + D * 0.13),
                    r0: 0.018, r1: 0.022, sides: 8, slot: 2
                )
            }
        }
        // 3 Tiered Ivory/Ebony Manual Keyboards (Slot 2)
        for m in 0..<3 {
            let my = baseH * 0.42 + Double(m) * 0.085
            let mz = consoleZ + D * 0.12 - Double(m) * 0.085
            appendBox(center: SIMD3(0, my, mz), size: SIMD3(consoleW * 0.82, 0.045, 0.18), slot: 2)
            appendBox(center: SIMD3(0, my + 0.028, mz - 0.03), size: SIMD3(consoleW * 0.78, 0.020, 0.09), slot: 0)
        }
        // Gilded Carved Music Desk above top manual
        appendBox(center: SIMD3(0, baseH * 0.74, consoleZ - D * 0.05), size: SIMD3(consoleW * 0.58, baseH * 0.22, 0.04), slot: 2)
        // Pedalboard on floor + Organist Bench
        appendBox(center: SIMD3(0, 0.035, consoleZ + D * 0.18), size: SIMD3(consoleW * 0.78, 0.07, D * 0.36), slot: 0)
        let benchZ = consoleZ + D * 0.50
        appendBox(center: SIMD3(0, baseH * 0.28, benchZ), size: SIMD3(consoleW * 0.84, 0.06, 0.34), slot: 0)
        for sign in [-1.0, 1.0] {
            appendBox(center: SIMD3(sign * consoleW * 0.38, baseH * 0.14, benchZ), size: SIMD3(0.06, baseH * 0.28, 0.32), slot: 0)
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

    /// Generates a watertight, manifold 3-slot Monumental Gothic Tracery Rose Window resting on Y = 0 (center at Y = radius), facing +Z.
    /// - Slot 0: Deep molded ashlar stone circular outer frame, inner concentric tracery ring, 12 radiating mullions & central boss ring.
    /// - Slot 1: Gilded inner filigree collar & 12 outer rosette tracery medallions.
    /// - Slot 2: Thin watertight solid stained-glass disc inside the tracery (projects V5.9 colored stained-glass caustic shadows when given a transmissive `stainedGlass` material!).
    public static func gothicRoseWindow(
        radius: Double = 2.6,
        depth: Double = 0.42
    ) throws -> MeshHandle {
        let R = max(0.6, min(radius, 12.0))
        let D = max(0.12, min(depth, 2.5))
        let cy = R

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        /// Closed hollow ring (rectangular cross-section) in the XY plane centered at (0, cy, zCenter).
        func appendRing(rInner: Double, rOuter: Double, zHalf: Double, segments: Int, slot: UInt32, smooth: Bool = true) {
            let ringStart = UInt32(positions.count)
            // 4 corners per segment in local (r, z): 0=(rOut,+z), 1=(rOut,-z), 2=(rIn,-z), 3=(rIn,+z)
            for s in 0..<segments {
                let a = (Double(s) / Double(segments)) * 2.0 * .pi
                let ca = cos(a), sa = sin(a)
                positions.append(SIMD3(ca * rOuter, cy + sa * rOuter,  zHalf))
                positions.append(SIMD3(ca * rOuter, cy + sa * rOuter, -zHalf))
                positions.append(SIMD3(ca * rInner, cy + sa * rInner, -zHalf))
                positions.append(SIMD3(ca * rInner, cy + sa * rInner,  zHalf))
            }
            for s in 0..<segments {
                let sn = (s + 1) % segments
                let b0 = ringStart + UInt32(s * 4)
                let b1 = ringStart + UInt32(sn * 4)
                let u0 = Float(s) / Float(segments), u1 = Float(s + 1) / Float(segments)
                // 4 quads wrapping the cross-section
                let pairs: [(UInt32, UInt32)] = [(0, 1), (1, 2), (2, 3), (3, 0)]
                for (cA, cB) in pairs {
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [b0 + cA, b1 + cA, b1 + cB, b0 + cB])
                    cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                    faceSlots.append(slot)
                    faceSmooth.append(smooth && (cA == 0 || cA == 2))
                }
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

        // 1. Deep Molded Stone Outer Wheel Frame & Concentric Gothic Tracery Rings (Slot 0)
        appendRing(rInner: R * 0.88, rOuter: R,        zHalf: D * 0.50, segments: 36, slot: 0)
        appendRing(rInner: R * 0.82, rOuter: R * 0.90, zHalf: D * 0.34, segments: 36, slot: 0)
        appendRing(rInner: R * 0.54, rOuter: R * 0.60, zHalf: D * 0.24, segments: 36, slot: 0)
        appendRing(rInner: R * 0.22, rOuter: R * 0.27, zHalf: D * 0.24, segments: 24, slot: 0)

        // 2. 12 Radiating Gothic Stone Tracery Spokes + Outer Petals + Gilded Medallion Collars (Slots 0 & 1)
        let spokes = 12
        for k in 0..<spokes {
            let a = (Double(k) / Double(spokes)) * 2.0 * .pi
            let dir = SIMD3<Double>(cos(a), sin(a), 0)
            let pStart = SIMD3<Double>(0, cy, 0) + dir * (R * 0.24)
            let pEnd   = SIMD3<Double>(0, cy, 0) + dir * (R * 0.89)
            appendCylinder(p0: pStart, p1: pEnd, r0: R * 0.022, r1: R * 0.028, sides: 8, slot: 0)

            // Secondary outer petal sub-spoke midway between primary spokes (from mid-ring to outer frame)
            let aMid = a + (.pi / Double(spokes))
            let dirMid = SIMD3<Double>(cos(aMid), sin(aMid), 0)
            let pM0 = SIMD3<Double>(0, cy, 0) + dirMid * (R * 0.57)
            let pM1 = SIMD3<Double>(0, cy, 0) + dirMid * (R * 0.89)
            appendCylinder(p0: pM0, p1: pM1, r0: R * 0.018, r1: R * 0.022, sides: 8, slot: 0)

            // Gilded Gothic medallion boss along outer trefoil ring (Slot 1)
            let medCenter = SIMD3<Double>(0, cy, 0) + dirMid * (R * 0.72)
            appendCylinder(
                p0: medCenter + SIMD3(0, 0, -D * 0.18),
                p1: medCenter + SIMD3(0, 0,  D * 0.18),
                r0: R * 0.042, r1: R * 0.042, sides: 10, slot: 1
            )
        }
        // Gilded inner hub fillet collar (Slot 1)
        appendRing(rInner: R * 0.20, rOuter: R * 0.23, zHalf: D * 0.28, segments: 24, slot: 1)

        // 3. Watertight Solid Stained-Glass Pane Disc spanning the entire tracery aperture (Slot 2)
        // Thin closed cylinder centered at (0, cy, 0) -> casts vivid V5.9 colored stained-glass caustic shadows!
        appendCylinder(
            p0: SIMD3(0, cy, -D * 0.07),
            p1: SIMD3(0, cy,  D * 0.07),
            r0: R * 0.87, r1: R * 0.87, sides: 36, slot: 2
        )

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
}
