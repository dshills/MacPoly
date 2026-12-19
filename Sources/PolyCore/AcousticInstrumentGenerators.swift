import Foundation
import simd

// MARK: - V3.6 Watertight Concert Grand Piano & Tufted Concert Bench Generators

public enum AcousticInstrumentGenerators {

    /// Helper: appends a watertight extruded 2D XZ polygon from `yMin` to `yMax` with exact outward CCW winding.
    private static func appendExtrudedXZPolygon(
        xzOutline: [SIMD2<Double>],
        yMin: Double,
        yMax: Double,
        slot: UInt32,
        tiltPitchAboutZ: Double? = nil,
        tiltRollAboutX: Double? = nil,
        pivot: SIMD3<Double> = .zero,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        let m = xzOutline.count
        guard m >= 3 else { return }

        // Compute signed area in (x, -z) so increasing index is strictly CCW viewed from +Y
        var area2 = 0.0
        for i in 0..<m {
            let a = xzOutline[i]
            let b = xzOutline[(i + 1) % m]
            area2 += a.x * (-b.y) - b.x * (-a.y)
        }
        let ordered = area2 > 0 ? xzOutline : Array(xzOutline.reversed())

        func transform(_ p: SIMD3<Double>) -> SIMD3<Double> {
            var q = p - pivot
            if let roll = tiltRollAboutX {
                let c = cos(roll), s = sin(roll)
                q = SIMD3<Double>(q.x, q.y * c - q.z * s, q.y * s + q.z * c)
            }
            if let pitch = tiltPitchAboutZ {
                let c = cos(pitch), s = sin(pitch)
                q = SIMD3<Double>(q.x * c - q.y * s, q.x * s + q.y * c, q.z)
            }
            return q + pivot
        }

        var botRing: [UInt32] = []
        var topRing: [UInt32] = []
        botRing.reserveCapacity(m)
        topRing.reserveCapacity(m)
        for p in ordered {
            botRing.append(UInt32(positions.count)); positions.append(transform(SIMD3<Double>(p.x, yMin, p.y)))
            topRing.append(UInt32(positions.count)); positions.append(transform(SIMD3<Double>(p.x, yMax, p.y)))
        }

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.x * 0.5 + 0.5), Float(p.z * 0.5 + 0.5))
        }

        // Top cap (+Y outward)
        faceCounts.append(UInt32(m)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: topRing)
        cornerUVs.append(contentsOf: topRing.map(uvFor))

        // Bottom cap (-Y outward)
        let botRev = Array(botRing.reversed())
        faceCounts.append(UInt32(m)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: botRev)
        cornerUVs.append(contentsOf: botRev.map(uvFor))

        // Side perimeter quads
        for i in 0..<m {
            let next = (i + 1) % m
            faceCounts.append(4); faceSlots.append(slot); faceSmooth.append(true)
            let q = [botRing[i], botRing[next], topRing[next], topRing[i]]
            faceIndices.append(contentsOf: q)
            cornerUVs.append(contentsOf: q.map(uvFor))
        }
    }

    private static func appendBox(
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        slot: UInt32,
        smooth: Bool = false,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
        let base = UInt32(positions.count)
        let pts: [SIMD3<Double>] = [
            center + SIMD3(-hx, -hy,  hz), center + SIMD3( hx, -hy,  hz),
            center + SIMD3( hx,  hy,  hz), center + SIMD3(-hx,  hy,  hz),
            center + SIMD3(-hx, -hy, -hz), center + SIMD3( hx, -hy, -hz),
            center + SIMD3( hx,  hy, -hz), center + SIMD3(-hx,  hy, -hz)
        ]
        positions.append(contentsOf: pts)
        let quads: [[UInt32]] = [
            [0, 1, 2, 3], [5, 4, 7, 6], [4, 0, 3, 7],
            [1, 5, 6, 2], [3, 2, 6, 7], [4, 5, 1, 0]
        ]
        for q in quads {
            faceCounts.append(4); faceSlots.append(slot); faceSmooth.append(smooth)
            faceIndices.append(contentsOf: q.map { base + $0 })
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
        }
    }

    private static func appendCylinder(
        from p0: SIMD3<Double>,
        to p1: SIMD3<Double>,
        r0: Double,
        r1: Double,
        sides: Int,
        slot: UInt32,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        let axis = p1 - p0
        let len = simd_length(axis)
        guard len > 1e-6 else { return }
        let up = axis / len
        let ref = abs(up.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        let right = simd_normalize(simd_cross(up, ref))
        let fwd = simd_normalize(simd_cross(right, up))

        let n = max(8, sides)
        let step = (2.0 * .pi) / Double(n)
        var ring0: [UInt32] = []
        var ring1: [UInt32] = []
        for i in 0..<n {
            let a = Double(i) * step
            let dir = right * cos(a) + fwd * sin(a)
            ring0.append(UInt32(positions.count)); positions.append(p0 + dir * r0)
            ring1.append(UInt32(positions.count)); positions.append(p1 + dir * r1)
        }
        faceCounts.append(UInt32(n)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: ring0)
        for i in 0..<n { cornerUVs.append(SIMD2(Float(i) / Float(n), 0)) }
        for i in 0..<n {
            let next = (i + 1) % n
            faceCounts.append(4); faceSlots.append(slot); faceSmooth.append(true)
            faceIndices.append(contentsOf: [ring0[i], ring1[i], ring1[next], ring0[next]])
            cornerUVs.append(contentsOf: [
                SIMD2(Float(i) / Float(n), 0), SIMD2(Float(i) / Float(n), 1),
                SIMD2(Float(i + 1) / Float(n), 1), SIMD2(Float(i + 1) / Float(n), 0)
            ])
        }
        let topRev = Array(ring1.reversed())
        faceCounts.append(UInt32(n)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: topRev)
        for i in 0..<n { cornerUVs.append(SIMD2(Float(i) / Float(n), 1)) }
    }

    private static func finalizeMultiSlotMesh(
        id: MeshID,
        positions: [SIMD3<Double>],
        faceCounts: [UInt32],
        faceIndices: [UInt32],
        cornerUVs: [SIMD2<Float>],
        faceSlots: [UInt32],
        faceSmooth: [Bool]
    ) throws -> MeshHandle {
        let built = try MeshHandle.buildFromRaw(
            id: id,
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
            mesh = (try? mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh) ?? mesh
        }
        for slotValue: UInt32 in [1, 2] {
            let slotIDs = faces.enumerated().compactMap { idx, f in
                (idx < faceSlots.count && faceSlots[idx] == slotValue) ? f.id : nil
            }
            if !slotIDs.isEmpty {
                mesh = (try? mesh.setFaceAttributes(faceIDs: slotIDs, materialSlot: slotValue).get().mesh) ?? mesh
            }
        }
        return mesh
    }

    // MARK: - 1. Concert Grand Piano (3 Material Slots: 0=EbonyBody, 1=GoldHarpAndBrass, 2=IvoryKeys)

    /// Generates a watertight Steinway-style Concert Grand Piano resting cleanly on `Y = 0`, facing `+Z` (keyboard front).
    /// Material slots: `0 = EbonyLacquer`, `1 = CastGoldHarp & BrassHardware`, `2 = IvoryKeys`.
    public static func concertGrandPiano(
        id: MeshID = MeshID(),
        length: Double = 2.25,
        width: Double = 1.52,
        lidAngleDegrees: Double = 36.0
    ) throws -> MeshHandle {
        let len = max(1.2, length)
        let w = max(1.0, width)
        let halfW = w * 0.5
        let caseBottomY = 0.66
        let caseTopY = 0.98
        let lidAngleRad = max(0.0, min(55.0, lidAngleDegrees)) * (.pi / 180.0)

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        // 1. Iconic S-curved Grand Piano bentwood rim footprint (front keyboard edge at z = +0.55, tail at z = +0.55 - len)
        let zFront = 0.52
        let zTail = zFront - len
        let rimOutline: [SIMD2<Double>] = [
            SIMD2(-halfW,         zFront),                   // front-left bass cheek
            SIMD2( halfW,         zFront),                   // front-right treble cheek
            SIMD2( halfW,         zFront - len * 0.24),      // treble straight side
            SIMD2( halfW * 0.72,  zFront - len * 0.36),      // S-curve bentside inward waist
            SIMD2( halfW * 0.36,  zFront - len * 0.50),      // bentside deep inflection
            SIMD2( halfW * 0.20,  zFront - len * 0.68),      // tail curve start
            SIMD2( halfW * 0.08,  zFront - len * 0.86),      // tail curve right
            SIMD2(-halfW * 0.16,  zTail),                    // tail apex
            SIMD2(-halfW * 0.52,  zTail + len * 0.03),       // tail round back
            SIMD2(-halfW * 0.82,  zTail + len * 0.12),       // bass tail corner
            SIMD2(-halfW,         zTail + len * 0.26)        // straight bass spine
        ]

        // Main acoustic rim body (Slot 0: EbonyLacquer)
        appendExtrudedXZPolygon(
            xzOutline: rimOutline,
            yMin: caseBottomY,
            yMax: caseTopY,
            slot: 0,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // Gleaming Cast-Gold Acoustic Harp Plate nested on top of the soundboard (Slot 1: Brass/Gold)
        let harpOutline = rimOutline.map { SIMD2<Double>($0.x * 0.84 - halfW * 0.06, $0.y * 0.88 - 0.05) }
        appendExtrudedXZPolygon(
            xzOutline: harpOutline,
            yMin: caseTopY - 0.01,
            yMax: caseTopY + 0.025,
            slot: 1,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // Open Angled Grand Piano Lid hinged along the straight left bass spine (x = -halfW, y = caseTopY)!
        // Note: positive pitch about Z tilts (+X) UPWARD into (+Y)!
        appendExtrudedXZPolygon(
            xzOutline: rimOutline,
            yMin: caseTopY,
            yMax: caseTopY + 0.036,
            slot: 0,
            tiltPitchAboutZ: lidAngleRad,
            pivot: SIMD3<Double>(-halfW, caseTopY, 0.0),
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // Polished Brass Lid Prop Stick holding the grand lid open (Slot 1)
        if lidAngleRad > 0.05 {
            let stickBase = SIMD3<Double>(halfW * 0.72, caseTopY, zFront - len * 0.28)
            let dx = stickBase.x - (-halfW)
            let stickTop = SIMD3<Double>(
                -halfW + dx * cos(lidAngleRad),
                caseTopY + dx * sin(lidAngleRad),
                stickBase.z
            )
            appendCylinder(
                from: stickBase, to: stickTop, r0: 0.014, r1: 0.011, sides: 12, slot: 1,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }

        // 2. Extended Keybed & Cheek Blocks + Recessed Ivory & Ebony Keyboard (front +Z)
        let keybedW = w * 0.94
        let keybedD = 0.34
        let keybedZ = zFront + keybedD * 0.45
        appendBox(
            center: SIMD3(0.0, caseBottomY + 0.055, keybedZ),
            size: SIMD3(keybedW, 0.09, keybedD),
            slot: 0,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        // Left & Right Cheek blocks framing the keys
        for sx in [-1.0, 1.0] {
            appendBox(
                center: SIMD3(sx * (keybedW * 0.475), caseBottomY + 0.14, keybedZ),
                size: SIMD3(keybedW * 0.06, 0.14, keybedD),
                slot: 0,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }
        // White Ivory Natural Keys bed (Slot 2: IvoryKeys)
        let keysSpanW = keybedW * 0.86
        appendBox(
            center: SIMD3(0.0, caseBottomY + 0.115, keybedZ + 0.01),
            size: SIMD3(keysSpanW, 0.032, 0.22),
            slot: 2,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        // Raised Black Ebony Sharp/Flat Keys in classic 2-3 octave groupings across 5 octaves! (Slot 0)
        let octaves = 5
        let octW = keysSpanW / Double(octaves)
        let sharpOffsets = [0.13, 0.28, 0.56, 0.71, 0.86]
        for oct in 0..<octaves {
            let xStart = -keysSpanW * 0.5 + Double(oct) * octW
            for off in sharpOffsets {
                let kx = xStart + off * octW
                appendBox(
                    center: SIMD3(kx, caseBottomY + 0.142, keybedZ - 0.035),
                    size: SIMD3(octW * 0.085, 0.026, 0.13),
                    slot: 0,
                    positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                    cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
                )
            }
        }
        // Folding Music Desk standing above the fallboard (Slot 0)
        appendBox(
            center: SIMD3(0.0, caseTopY + 0.14, zFront - 0.08),
            size: SIMD3(w * 0.58, 0.26, 0.025),
            slot: 0,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // 3. Three Tapered Concert Legs with Gleaming Brass Casters resting cleanly on Y = 0
        let legCoords: [SIMD2<Double>] = [
            SIMD2(-halfW * 0.82, zFront - 0.10),
            SIMD2( halfW * 0.82, zFront - 0.10),
            SIMD2(-halfW * 0.36, zTail + 0.26)
        ]
        for lc in legCoords {
            // Brass caster cup resting flush at Y = 0
            appendCylinder(
                from: SIMD3(lc.x, 0.0, lc.y), to: SIMD3(lc.x, 0.075, lc.y),
                r0: 0.034, r1: 0.030, sides: 14, slot: 1,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
            // Tapered lacquered leg rising to case bottom
            appendCylinder(
                from: SIMD3(lc.x, 0.07, lc.y), to: SIMD3(lc.x, caseBottomY + 0.02, lc.y),
                r0: 0.036, r1: 0.068, sides: 16, slot: 0,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }

        // 4. Pedal Lyre Assembly + 3 Gleaming Brass Concert Pedals!
        let lyreZ = zFront - 0.18
        for sx in [-0.14, 0.14] {
            appendCylinder(
                from: SIMD3(sx, 0.09, lyreZ), to: SIMD3(sx, caseBottomY + 0.01, lyreZ),
                r0: 0.022, r1: 0.026, sides: 12, slot: 0,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }
        // Pedal box & 3 gleaming brass pedals (Slot 1)
        appendBox(
            center: SIMD3(0.0, 0.095, lyreZ),
            size: SIMD3(0.36, 0.08, 0.11),
            slot: 0,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        for px in [-0.095, 0.0, 0.095] {
            appendBox(
                center: SIMD3(px, 0.075, lyreZ + 0.085),
                size: SIMD3(0.032, 0.018, 0.13),
                slot: 1,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }

        return try finalizeMultiSlotMesh(
            id: id,
            positions: positions,
            faceCounts: faceCounts,
            faceIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceSlots: faceSlots,
            faceSmooth: faceSmooth
        )
    }

    // MARK: - 2. Tufted Concert Piano Bench (2 Slots: 0=WoodFrame, 1=LeatherCushion)

    /// Generates a watertight tufted concert piano bench resting cleanly on `Y = 0`.
    public static func pianoBench(
        id: MeshID = MeshID(),
        width: Double = 0.86,
        depth: Double = 0.38,
        height: Double = 0.49
    ) throws -> MeshHandle {
        let w = max(0.45, width)
        let d = max(0.28, depth)
        let h = max(0.35, height)
        let cushionH = 0.095
        let apronH = 0.065
        let legTopY = h - cushionH

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        // 4 tapered legs resting on Y = 0 (Slot 0)
        let lx = w * 0.43, lz = d * 0.38
        for (sx, sz) in [(-1.0, -1.0), (1.0, -1.0), (-1.0, 1.0), (1.0, 1.0)] {
            appendCylinder(
                from: SIMD3(sx * lx, 0.0, sz * lz),
                to: SIMD3(sx * lx, legTopY, sz * lz),
                r0: 0.018, r1: 0.028, sides: 14, slot: 0,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }
        // Wooden frame apron (Slot 0)
        appendBox(
            center: SIMD3(0, legTopY - apronH * 0.5, 0),
            size: SIMD3(w * 0.96, apronH, d * 0.92),
            slot: 0,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        // Plush beveled leather seat cushion (Slot 1)
        let cushion = try ParametricMeshGenerators.roundedBox(
            width: w,
            height: cushionH,
            depth: d,
            bevelRadius: 0.032,
            segments: 2
        )
        let baseIdx = UInt32(positions.count)
        let verts = cushion.vertices
        let corners = cushion.corners
        var idToIdx: [UInt64: UInt32] = [:]
        for (i, v) in verts.enumerated() {
            positions.append(SIMD3<Double>(v.position.x, v.position.y + legTopY + cushionH * 0.5, v.position.z))
            idToIdx[v.id] = baseIdx + UInt32(i)
        }
        for f in cushion.faces where f.cornerCount >= 3 {
            faceCounts.append(f.cornerCount)
            faceSlots.append(1)
            faceSmooth.append(true)
            let start = Int(f.cornerStart)
            for ci in start..<(start + Int(f.cornerCount)) {
                let c = corners[ci]
                faceIndices.append(idToIdx[c.vertexID] ?? baseIdx)
                cornerUVs.append(SIMD2<Float>(c.uv.x, c.uv.y))
            }
        }

        return try finalizeMultiSlotMesh(
            id: id,
            positions: positions,
            faceCounts: faceCounts,
            faceIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceSlots: faceSlots,
            faceSmooth: faceSmooth
        )
    }
}
