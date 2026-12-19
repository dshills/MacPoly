import Foundation
import simd

/// V8.4 High-Altitude Himalayan & Swiss Alpine Engineering Generators
/// - `himalayanStupa`: Monumental Boudhanath / Swayambhunath Tibetan Stupa with 3-tier mandala terrace plinth, smooth hemispherical Anda dome, gilded square Harmika shrine, 13-stepped conical golden spire, jeweled parasol canopy & prayer-wheel niches.
/// - `alpineCableCar`: Iconic Swiss / Matterhorn Panoramic Aerial Gondola Cable Car cabin with curved aluminum hull, panoramic glass bay windows, roof truss, swan-neck steel hanger arm, twin pulley wheels & warm interior glow.
public enum HimalayanAlpineGenerators {

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let b = positions.count
            positions.append(contentsOf: [
                center + SIMD3(-hx, -hy, -hz), center + SIMD3( hx, -hy, -hz),
                center + SIMD3( hx,  hy, -hz), center + SIMD3(-hx,  hy, -hz),
                center + SIMD3(-hx, -hy,  hz), center + SIMD3( hx, -hy,  hz),
                center + SIMD3( hx,  hy,  hz), center + SIMD3(-hx,  hy,  hz)
            ])
            faces.append(contentsOf: [
                [b+4, b+5, b+6, b+7], [b+1, b+0, b+3, b+2],
                [b+5, b+1, b+2, b+6], [b+0, b+4, b+7, b+3],
                [b+7, b+6, b+2, b+3], [b+0, b+1, b+5, b+4]
            ])
            for _ in 0..<6 { faceSlots.append(slot) }
        }

        mutating func addCylinder(center: SIMD3<Double>, yBottom: Double, yTop: Double, rBottom: Double, rTop: Double, sides: Int, slot: UInt32) {
            let n = max(6, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * rBottom, yBottom, center.z + sin(ang) * rBottom))
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            let botC = positions.count
            positions.append(SIMD3(center.x, yBottom, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
            let topC = positions.count
            positions.append(SIMD3(center.x, yTop, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([topC, base + n + i, base + n + next])
                faceSlots.append(slot)
            }
        }

        mutating func addRevolvedProfile(center: SIMD3<Double>, rings: [(y: Double, r: Double)], sides: Int, slot: UInt32) {
            guard rings.count >= 2 else { return }
            let n = max(8, sides)
            let base = positions.count
            for ring in rings {
                for i in 0..<n {
                    let ang = Double(i) / Double(n) * 2.0 * .pi
                    let rr = max(0.008, ring.r)
                    positions.append(SIMD3(center.x + cos(ang) * rr, center.y + ring.y, center.z + sin(ang) * rr))
                }
            }
            for r in 0..<(rings.count - 1) {
                let row0 = base + r * n
                let row1 = base + (r + 1) * n
                for i in 0..<n {
                    let next = (i + 1) % n
                    faces.append([row0 + i, row0 + next, row1 + next, row1 + i])
                    faceSlots.append(slot)
                }
            }
            let botC = positions.count
            positions.append(SIMD3(center.x, center.y + rings[0].y, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
            let topRow = base + (rings.count - 1) * n
            let topC = positions.count
            positions.append(SIMD3(center.x, center.y + rings[rings.count - 1].y, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([topC, topRow + i, topRow + next])
                faceSlots.append(slot)
            }
        }

        mutating func addHorizontalWheel(center: SIMD3<Double>, axisZ: Double, radius: Double, thickness: Double, sides: Int = 14, slot: UInt32) {
            let n = max(8, sides)
            let base = positions.count
            let hz = thickness * 0.5
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * radius, center.y + sin(ang) * radius, center.z - hz))
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * radius, center.y + sin(ang) * radius, center.z + hz))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            let cBack = positions.count
            positions.append(SIMD3(center.x, center.y, center.z - hz))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([cBack, base + next, base + i])
                faceSlots.append(slot)
            }
            let cFront = positions.count
            positions.append(SIMD3(center.x, center.y, center.z + hz))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([cFront, base + n + i, base + n + next])
                faceSlots.append(slot)
            }
            _ = axisZ
        }

        func build(maxSlot: UInt32) throws -> MeshHandle {
            var faceCornerCounts: [UInt32] = []
            var faceVertexIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            faceCornerCounts.reserveCapacity(faces.count)
            for f in faces {
                faceCornerCounts.append(UInt32(f.count))
                for (ci, vi) in f.enumerated() {
                    faceVertexIndices.append(UInt32(vi))
                    cornerUVs.append(SIMD2<Float>((ci == 1 || ci == 2) ? 1 : 0, (ci >= 2) ? 1 : 0))
                }
            }
            var mesh = try MeshHandle.buildFromRaw(
                id: MeshID(),
                positions: positions,
                faceCornerCounts: faceCornerCounts,
                faceVertexIndices: faceVertexIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get().mesh
            mesh = try mesh.recalculateNormals(outward: true).get().mesh
            let faceIDs = mesh.faces.map(\.id)
            if faceIDs.count == faceSlots.count {
                for slotIdx in UInt32(0)...maxSlot {
                    let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return mesh
        }
    }

    // MARK: - 1. Monumental Himalayan Boudhanath Stupa

    /// Generates a Himalayan / Tibetan Stupa Monument:
    /// - Slot 0: Whitewashed limestone mandala terraces & smooth hemispherical Anda dome
    /// - Slot 1: Sacred gilded Tibetan mandala gold Harmika tower, 13-step spire & parasol finial
    /// - Slot 2: Crimson & turquoise painted frieze trim & ceremonial corner chortens
    /// - Slot 3: Warm glowing butter-lamp shrine niches around the mandala base
    public static func himalayanStupa(
        baseWidth: Double = 9.5,
        height: Double = 11.8
    ) throws -> MeshHandle {
        let w = max(4.5, min(24.0, baseWidth))
        let h = max(5.5, min(26.0, height))
        var b = Builder()

        // 1. Three-tier stepped mandala plinth resting cleanly on Y = 0
        let t1H = h * 0.085
        let t2H = h * 0.075
        let t3H = h * 0.065
        b.addBox(center: SIMD3(0, t1H * 0.5, 0), size: SIMD3(w, t1H, w), slot: 0)
        b.addBox(center: SIMD3(0, t1H + t2H * 0.5, 0), size: SIMD3(w * 0.84, t2H, w * 0.84), slot: 0)
        b.addBox(center: SIMD3(0, t1H + t2H + t3H * 0.5, 0), size: SIMD3(w * 0.68, t3H, w * 0.68), slot: 0)
        // Crimson mandala accent cornices
        b.addBox(center: SIMD3(0, t1H + 0.06, 0), size: SIMD3(w * 0.86, 0.12, w * 0.86), slot: 2)
        b.addBox(center: SIMD3(0, t1H + t2H + 0.06, 0), size: SIMD3(w * 0.70, 0.12, w * 0.70), slot: 2)

        // Four cardinal stairways & warm butter-lamp shrine alcoves
        for dir in [SIMD3<Double>(0, 0, 1), SIMD3<Double>(0, 0, -1), SIMD3<Double>(1, 0, 0), SIMD3<Double>(-1, 0, 0)] {
            let isZ = abs(dir.z) > 0.5
            let sx = isZ ? w * 0.24 : 0.75
            let sz = isZ ? 0.75 : w * 0.24
            b.addBox(center: SIMD3(dir.x * (w * 0.50 + 0.30), t1H * 0.45, dir.z * (w * 0.50 + 0.30)), size: SIMD3(sx, t1H * 0.9, sz), slot: 0)
            // Glowing butter-lamp niche centered on tier 2
            let nx = isZ ? w * 0.16 : 0.16
            let nz = isZ ? 0.16 : w * 0.16
            b.addBox(center: SIMD3(dir.x * (w * 0.425), t1H + t2H * 0.52, dir.z * (w * 0.425)), size: SIMD3(nx, t2H * 0.65, nz), slot: 3)
        }

        // Four miniature corner chorten turrets anchoring the terrace corners
        let cornerOff = w * 0.43
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let cx = sx * cornerOff
                let cz = sz * cornerOff
                b.addBox(center: SIMD3(cx, t1H + 0.38, cz), size: SIMD3(0.76, 0.76, 0.76), slot: 0)
                b.addCylinder(center: SIMD3(cx, 0, cz), yBottom: t1H + 0.76, yTop: t1H + 1.48, rBottom: 0.32, rTop: 0.08, sides: 10, slot: 1)
            }
        }

        // 2. Monumental smooth hemispherical Anda dome
        let domeBaseY = t1H + t2H + t3H
        let domeR = w * 0.325
        let domeH = h * 0.34
        let domeRings: [(y: Double, r: Double)] = [
            (0.00 * domeH, domeR * 1.02),
            (0.16 * domeH, domeR * 1.00),
            (0.34 * domeH, domeR * 0.94),
            (0.52 * domeH, domeR * 0.84),
            (0.68 * domeH, domeR * 0.69),
            (0.82 * domeH, domeR * 0.50),
            (0.93 * domeH, domeR * 0.30),
            (1.00 * domeH, domeR * 0.18)
        ]
        b.addRevolvedProfile(center: SIMD3(0, domeBaseY, 0), rings: domeRings, sides: 32, slot: 0)
        // Ceremonial gilded lotus collar around the dome base
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: domeBaseY, yTop: domeBaseY + 0.24, rBottom: domeR * 1.05, rTop: domeR * 1.03, sides: 32, slot: 1)

        // 3. Gilded Square Harmika Shrine Tower (All-Seeing Wisdom Eyes block)
        let harmBaseY = domeBaseY + domeH * 0.94
        let harmW = domeR * 0.72
        let harmH = h * 0.115
        b.addBox(center: SIMD3(0, harmBaseY + harmH * 0.5, 0), size: SIMD3(harmW, harmH, harmW), slot: 1)
        // Crimson cornice + glowing eye/shrine frieze band
        b.addBox(center: SIMD3(0, harmBaseY + harmH + 0.12, 0), size: SIMD3(harmW * 1.12, 0.24, harmW * 1.12), slot: 2)
        b.addBox(center: SIMD3(0, harmBaseY + harmH * 0.55, 0), size: SIMD3(harmW * 1.03, harmH * 0.22, harmW * 1.03), slot: 3)

        // 4. 13-Stepped Conical Golden Bodhisattva Spire (Bhumis)
        let spireBaseY = harmBaseY + harmH + 0.22
        let spireTotalH = h * 0.26
        let stepH = spireTotalH / 13.0
        for s in 0..<13 {
            let frac = Double(s) / 13.0
            let sw = harmW * (0.86 * (1.0 - frac * 0.72))
            let sy = spireBaseY + (Double(s) + 0.5) * stepH
            b.addBox(center: SIMD3(0, sy, 0), size: SIMD3(sw, stepH * 0.88, sw), slot: 1)
        }

        // 5. Gilded Royal Parasol Canopy (Chhatra) & Lotus Pinnacle Finial
        let canopyY = spireBaseY + spireTotalH
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: canopyY, yTop: canopyY + 0.18, rBottom: harmW * 0.58, rTop: harmW * 0.52, sides: 20, slot: 1)
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: canopyY + 0.18, yTop: canopyY + 0.30, rBottom: harmW * 0.56, rTop: harmW * 0.44, sides: 20, slot: 2)
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: canopyY + 0.28, yTop: canopyY + h * 0.10, rBottom: 0.14, rTop: 0.025, sides: 12, slot: 1)

        return try b.build(maxSlot: 3)
    }

    // MARK: - 2. Swiss / Matterhorn Panoramic Aerial Gondola Cable Car

    /// Generates a detailed Alpine Panoramic Gondola Cable Car cabin suspended from a steel grip carriage:
    /// - Slot 0: Painted aerodynamic alpine red/crimson aluminum cabin hull & bumper rail
    /// - Slot 1: Brushed aerospace steel hanger arm, roof chassis & twin cable grip wheels
    /// - Slot 2: Tinted panoramic wrap-around bay window glass
    /// - Slot 3: Warm glowing cabin interior floor & ceiling lamps
    public static func alpineCableCar(
        length: Double = 3.6,
        width: Double = 2.4,
        height: Double = 2.5
    ) throws -> MeshHandle {
        let l = max(2.2, min(8.0, length))
        let w = max(1.6, min(5.0, width))
        let h = max(1.8, min(4.5, height))
        var b = Builder()

        // 1. Lower aerodynamic painted aluminum cabin tub (resting from Y = 0 to 0.38*h)
        let lowerH = h * 0.38
        b.addBox(center: SIMD3(0, lowerH * 0.5, 0), size: SIMD3(l, lowerH, w), slot: 0)
        // Beveled lower bumper skirt
        b.addBox(center: SIMD3(0, 0.10, 0), size: SIMD3(l * 0.90, 0.20, w * 0.90), slot: 1)
        // Brushed steel side bumper trim bars
        b.addBox(center: SIMD3(0, lowerH * 0.92, w * 0.505), size: SIMD3(l * 0.98, 0.08, 0.06), slot: 1)
        b.addBox(center: SIMD3(0, lowerH * 0.92, -w * 0.505), size: SIMD3(l * 0.98, 0.08, 0.06), slot: 1)

        // 2. Panoramic wrap-around glass bay window ring & warm glowing cabin core
        let winH = h * 0.44
        let winCenterY = lowerH + winH * 0.5
        b.addBox(center: SIMD3(0, winCenterY, 0), size: SIMD3(l * 0.94, winH, w * 0.94), slot: 2)
        // Warm illuminated cabin interior core visible through panoramic glass
        b.addBox(center: SIMD3(0, winCenterY - winH * 0.06, 0), size: SIMD3(l * 0.72, winH * 0.74, w * 0.72), slot: 3)

        // Four corner aluminum window pillars + center mullion struts
        let pW = 0.11
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                b.addBox(center: SIMD3(sx * (l * 0.47), winCenterY, sz * (w * 0.47)), size: SIMD3(pW, winH + 0.04, pW), slot: 0)
            }
            b.addBox(center: SIMD3(0, winCenterY, sx * (w * 0.48)), size: SIMD3(pW * 0.8, winH, pW * 0.8), slot: 1)
        }

        // 3. Curved roof crown & brushed steel roof frame
        let roofY = lowerH + winH
        let roofH = h * 0.18
        b.addBox(center: SIMD3(0, roofY + roofH * 0.5, 0), size: SIMD3(l * 0.96, roofH, w * 0.96), slot: 0)
        b.addBox(center: SIMD3(0, roofY + roofH + 0.07, 0), size: SIMD3(l * 0.82, 0.14, w * 0.78), slot: 1)

        // 4. Brushed steel swan-neck suspension hanger mast & twin-wheel cable grip carriage
        let mastBaseY = roofY + roofH + 0.12
        let mastH = h * 0.72
        b.addBox(center: SIMD3(0, mastBaseY + mastH * 0.5, 0), size: SIMD3(0.18, mastH, 0.18), slot: 1)
        // Diagonal bracing struts
        b.addBox(center: SIMD3(-0.34, mastBaseY + mastH * 0.26, 0), size: SIMD3(0.56, 0.10, 0.12), slot: 1)
        b.addBox(center: SIMD3( 0.34, mastBaseY + mastH * 0.26, 0), size: SIMD3(0.56, 0.10, 0.12), slot: 1)
        // Horizontal carriage beam atop mast
        let carriageY = mastBaseY + mastH
        b.addBox(center: SIMD3(0, carriageY + 0.10, 0), size: SIMD3(l * 0.56, 0.20, 0.24), slot: 1)
        // Twin steel cable pulley wheels riding the haul rope
        b.addHorizontalWheel(center: SIMD3(-l * 0.22, carriageY + 0.28, 0), axisZ: 1.0, radius: 0.24, thickness: 0.14, slot: 1)
        b.addHorizontalWheel(center: SIMD3( l * 0.22, carriageY + 0.28, 0), axisZ: 1.0, radius: 0.24, thickness: 0.14, slot: 1)

        return try b.build(maxSlot: 3)
    }
}
