import Foundation
import simd
import PolyGeometry

// ============================================================================
// V6.2 Jazz Age & Mid-Century Café Atelier Generators
// Watertight, manifold 1946 Wurlitzer Jukebox & 1950s Italian Lever Espresso Machine
// ============================================================================

public enum JazzAgeAtelierGenerators {

    /// Generates a watertight, manifold 3-slot 1946 Wurlitzer 1015 Cathedral-Arch Bubbler Jukebox resting on Y = 0, facing +Z.
    /// - Slot 0: Curved walnut/mahogany cabinet base, kick plinth & arched upper cathedral dome housing.
    /// - Slot 1: Art-Deco chrome speaker grille ribs, selector button panel, coin slot & vertical pilaster trim.
    /// - Slot 2: Sweeping glowing neon cathedral-arch bubbler tube pilasters, illuminated song-title window & turntable backlight.
    public static func vintageJukebox(
        height: Double = 1.56,
        width: Double = 0.84
    ) throws -> MeshHandle {
        let H = max(0.8, min(height, 4.0))
        let W = max(0.42, min(width, 2.2))
        let D = W * 0.72
        let halfW = W * 0.5
        let halfD = D * 0.5
        let archCenterY = H - halfW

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

        // 1. Stepped Base Plinth, Main Cabinet Body & Semicircular Cathedral Arch Dome (Slot 0)
        appendBox(center: SIMD3(0, 0.05, 0), size: SIMD3(W * 1.04, 0.10, D * 1.04), slot: 0)
        appendBox(center: SIMD3(0, 0.10 + (archCenterY - 0.10) * 0.5, -D * 0.02), size: SIMD3(W, archCenterY - 0.10, D * 0.96), slot: 0)
        // Semicircular cathedral dome extruded along Z
        appendCylinder(
            p0: SIMD3(0, archCenterY, -halfD * 0.96),
            p1: SIMD3(0, archCenterY,  halfD * 0.92),
            r0: halfW, r1: halfW, sides: 24, slot: 0
        )

        // 2. Art-Deco Chrome Speaker Grille, Waist Trim & Selector Keyboard Strip (Slot 1)
        let frontZ = halfD * 0.96
        // Chrome plinth kick bumper & waist molding
        appendBox(center: SIMD3(0, 0.11, frontZ), size: SIMD3(W * 0.98, 0.04, 0.05), slot: 1)
        appendBox(center: SIMD3(0, H * 0.48, frontZ + 0.02), size: SIMD3(W * 0.86, 0.06, 0.08), slot: 1)
        // 7 vertical chrome speaker grille ribs across lower front bay
        for i in -3...3 {
            let gx = Double(i) * (W * 0.085)
            appendBox(center: SIMD3(gx, H * 0.29, frontZ + 0.015), size: SIMD3(0.024, H * 0.32, 0.04), slot: 1)
        }
        // Horizontal chrome crossbars on speaker grille
        for frac in [0.19, 0.29, 0.39] {
            appendBox(center: SIMD3(0, H * frac, frontZ + 0.025), size: SIMD3(W * 0.58, 0.022, 0.03), slot: 1)
        }
        // Chrome selector button bezel & 10 selection keys
        appendBox(center: SIMD3(0, H * 0.54, frontZ + 0.03), size: SIMD3(W * 0.64, 0.08, 0.07), slot: 1)
        for k in 0..<8 {
            let kx = (-0.26 + Double(k) * 0.074) * W
            appendBox(center: SIMD3(kx, H * 0.54, frontZ + 0.072), size: SIMD3(0.032, 0.032, 0.03), slot: 2)
        }

        // 3. Sweeping Illuminated Neon Cathedral-Arch Bubbler Tubes & Turntable Showcase Window (Slot 2)
        let tubeR = W * 0.052
        // Vertical glowing neon side pilasters running up both sides
        for sign in [-1.0, 1.0] {
            let tx = sign * (halfW - tubeR * 0.5)
            appendCylinder(p0: SIMD3(tx, 0.14, frontZ + 0.01), p1: SIMD3(tx, archCenterY, frontZ + 0.01), r0: tubeR, r1: tubeR, sides: 12, slot: 2)
            // Chrome collar bands clasping each neon column
            for frac in [0.22, 0.44, 0.66] {
                appendCylinder(p0: SIMD3(tx, H * frac - 0.015, frontZ + 0.01), p1: SIMD3(tx, H * frac + 0.015, frontZ + 0.01), r0: tubeR * 1.24, r1: tubeR * 1.24, sides: 12, slot: 1)
            }
        }
        // Curved neon cathedral arch tube tracing the entire top semicircle!
        let archSegs = 14
        let archR = halfW - tubeR * 0.5
        for i in 0..<archSegs {
            let a0 = (Double(i) / Double(archSegs)) * .pi
            let a1 = (Double(i + 1) / Double(archSegs)) * .pi
            let p0 = SIMD3(cos(a0) * archR, archCenterY + sin(a0) * archR, frontZ + 0.01)
            let p1 = SIMD3(cos(a1) * archR, archCenterY + sin(a1) * archR, frontZ + 0.01)
            appendCylinder(p0: p0, p1: p1, r0: tubeR, r1: tubeR, sides: 10, slot: 2)
        }
        // Illuminated upper record-changer arch showcase panel + central glowing crest
        appendCylinder(
            p0: SIMD3(0, archCenterY + 0.02, frontZ - 0.04),
            p1: SIMD3(0, archCenterY + 0.02, frontZ + 0.005),
            r0: halfW * 0.62, r1: halfW * 0.60, sides: 20, slot: 2
        )
        // Chrome center arch keystone medallion over illuminated window
        appendBox(center: SIMD3(0, H - tubeR * 1.2, frontZ + 0.055), size: SIMD3(W * 0.14, W * 0.16, 0.05), slot: 1)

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

    /// Generates a watertight, manifold 3-slot 1950s Italian Chrome Lever Café Espresso Machine resting on Y = 0, facing +Z.
    /// - Slot 0: Stainless drip tray, vertical chrome boiler body, curved top canopy, twin brew groups, portafilter baskets & steam wand.
    /// - Slot 1: Polished brass dome finial crown, twin spring-lever arms, cup-warmer top rail & pressure gauge bezel.
    /// - Slot 2: Warm bakelite/walnut turned lever grips, portafilter handles & ivory pressure dial face.
    public static func classicEspressoMachine(
        width: Double = 0.64,
        height: Double = 0.56
    ) throws -> MeshHandle {
        let W = max(0.32, min(width, 2.0))
        let H = max(0.28, min(height, 1.8))
        let D = W * 0.72
        let baseH = H * 0.14
        let bodyH = H * 0.62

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

        // 1. Slotted Stainless Drip-Tray Base, Corner Feet & Chrome Boiler Chassis (Slot 0)
        appendBox(center: SIMD3(0, baseH * 0.5, 0.03 * D), size: SIMD3(W, baseH, D * 1.05), slot: 0)
        // Brass decorative drip-tray louver strip on front
        appendBox(center: SIMD3(0, baseH * 0.52, D * 0.56), size: SIMD3(W * 0.92, baseH * 0.34, 0.012), slot: 1)
        // Main rear vertical chrome boiler cabinet
        let bodyCenterZ = -D * 0.14
        appendBox(center: SIMD3(0, baseH + bodyH * 0.5, bodyCenterZ), size: SIMD3(W * 0.94, bodyH, D * 0.66), slot: 0)
        // Curved rounded horizontal chrome boiler drum crowning the top
        let topY = baseH + bodyH
        appendCylinder(
            p0: SIMD3(-W * 0.45, topY, bodyCenterZ),
            p1: SIMD3( W * 0.45, topY, bodyCenterZ),
            r0: D * 0.30, r1: D * 0.30, sides: 20, slot: 0
        )

        // 2. Brass Cup-Warmer Gallery Railing & Central Italian Crown Finial (Slot 1)
        let railY = topY + D * 0.31
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                appendCylinder(
                    p0: SIMD3(sx * W * 0.40, topY + D * 0.22, bodyCenterZ + sz * D * 0.22),
                    p1: SIMD3(sx * W * 0.40, railY + 0.04 * H, bodyCenterZ + sz * D * 0.22),
                    r0: 0.008 * W, r1: 0.008 * W, sides: 8, slot: 1
                )
            }
        }
        appendBox(center: SIMD3(0, railY + 0.035 * H, bodyCenterZ - D * 0.22), size: SIMD3(W * 0.82, 0.012 * W, 0.012 * W), slot: 1)
        appendBox(center: SIMD3(-W * 0.40, railY + 0.035 * H, bodyCenterZ), size: SIMD3(0.012 * W, 0.012 * W, D * 0.45), slot: 1)
        appendBox(center: SIMD3( W * 0.40, railY + 0.035 * H, bodyCenterZ), size: SIMD3(0.012 * W, 0.012 * W, D * 0.45), slot: 1)
        // Central brass orb finial crown on boiler dome
        appendCylinder(p0: SIMD3(0, topY + D * 0.28, bodyCenterZ), p1: SIMD3(0, H, bodyCenterZ), r0: 0.048 * W, r1: 0.022 * W, sides: 14, slot: 1)

        // 3. Central Brass Pressure Gauge Dial + Twin Lever Brew Groups, Portafilters & Steam Wand (Slots 0, 1, 2)
        let frontFaceZ = bodyCenterZ + D * 0.33
        // Central pressure gauge bezel (brass) + ivory dial face (slot 2)
        appendCylinder(p0: SIMD3(0, baseH + bodyH * 0.64, frontFaceZ), p1: SIMD3(0, baseH + bodyH * 0.64, frontFaceZ + 0.035 * D), r0: 0.075 * W, r1: 0.075 * W, sides: 16, slot: 1)
        appendCylinder(p0: SIMD3(0, baseH + bodyH * 0.64, frontFaceZ + 0.032 * D), p1: SIMD3(0, baseH + bodyH * 0.64, frontFaceZ + 0.040 * D), r0: 0.060 * W, r1: 0.060 * W, sides: 16, slot: 2)

        // Twin E61 Chrome Brew Group Heads + Spring Pull Levers + Turned Portafilters
        for sign in [-1.0, 1.0] {
            let gx = sign * W * 0.25
            let gy = baseH + bodyH * 0.54
            let gz = frontFaceZ + D * 0.20
            // Horizontal group bridge & vertical brew cylinder (Slot 0)
            appendBox(center: SIMD3(gx, gy, frontFaceZ + D * 0.10), size: SIMD3(0.14 * W, 0.14 * H, D * 0.22), slot: 0)
            appendCylinder(p0: SIMD3(gx, gy - 0.14 * H, gz), p1: SIMD3(gx, gy + 0.16 * H, gz), r0: 0.075 * W, r1: 0.068 * W, sides: 16, slot: 0)
            // Portafilter basket + angled bakelite handle (Slots 0 & 2)
            appendCylinder(p0: SIMD3(gx, gy - 0.20 * H, gz), p1: SIMD3(gx, gy - 0.13 * H, gz), r0: 0.070 * W, r1: 0.078 * W, sides: 16, slot: 0)
            appendCylinder(p0: SIMD3(gx, gy - 0.17 * H, gz + 0.06 * W), p1: SIMD3(gx, gy - 0.19 * H, gz + 0.28 * W), r0: 0.020 * W, r1: 0.028 * W, sides: 12, slot: 2)
            // Iconic pull-down brass lever arm + turned bakelite grip (Slots 1 & 2)
            appendCylinder(p0: SIMD3(gx, gy + 0.14 * H, gz), p1: SIMD3(gx, gy + 0.42 * H, gz + 0.18 * W), r0: 0.014 * W, r1: 0.012 * W, sides: 10, slot: 1)
            appendCylinder(p0: SIMD3(gx, gy + 0.40 * H, gz + 0.16 * W), p1: SIMD3(gx, gy + 0.52 * H, gz + 0.26 * W), r0: 0.022 * W, r1: 0.028 * W, sides: 12, slot: 2)
        }
        // Articulated chrome steam wand & brass valve knob on right side
        appendCylinder(p0: SIMD3(W * 0.40, baseH + bodyH * 0.72, frontFaceZ), p1: SIMD3(W * 0.40, baseH + bodyH * 0.72, frontFaceZ + 0.06 * D), r0: 0.036 * W, r1: 0.040 * W, sides: 12, slot: 2)
        appendCylinder(p0: SIMD3(W * 0.40, baseH + bodyH * 0.68, frontFaceZ + 0.04 * D), p1: SIMD3(W * 0.44, baseH + bodyH * 0.24, frontFaceZ + 0.22 * D), r0: 0.010 * W, r1: 0.012 * W, sides: 10, slot: 0)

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
