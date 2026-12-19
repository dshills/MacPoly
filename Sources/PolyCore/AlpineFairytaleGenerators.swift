import Foundation
import simd

/// V7.9 Bavarian Alpine Fairytale Architecture & Winter Conifer Generators
/// - `fairytaleCastleSpire`: Neuschwanstein-inspired romantic alpine palace with fortified limestone bastion, gabled Palas banquet wing, Romanesque glowing windows, soaring conical slate needle-spire watchtowers & gilded roof finials.
/// - `snowyPineTree`: Tiered Alpine conifer pine with tapered cedar trunk, scalloped downward-sweeping evergreen needle skirts & glistening snow-laden upper bough caps.
public enum AlpineFairytaleGenerators {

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

        mutating func addPrismGableRoof(center: SIMD3<Double>, width: Double, depth: Double, ridgeHeight: Double, slot: UInt32) {
            let hx = width * 0.5
            let hz = depth * 0.5
            let y0 = center.y
            let y1 = center.y + ridgeHeight
            let b = positions.count
            positions.append(contentsOf: [
                SIMD3(center.x - hx, y0, center.z - hz), // 0 back-left
                SIMD3(center.x + hx, y0, center.z - hz), // 1 back-right
                SIMD3(center.x + hx, y0, center.z + hz), // 2 front-right
                SIMD3(center.x - hx, y0, center.z + hz), // 3 front-left
                SIMD3(center.x - hx, y1, center.z),      // 4 left ridge
                SIMD3(center.x + hx, y1, center.z)       // 5 right ridge
            ])
            faces.append(contentsOf: [
                [b+3, b+2, b+5, b+4], // front slope
                [b+1, b+0, b+4, b+5], // back slope
                [b+0, b+3, b+4],      // left gable
                [b+2, b+1, b+5],      // right gable
                [b+0, b+1, b+2, b+3]  // bottom
            ])
            for _ in 0..<5 { faceSlots.append(slot) }
        }

        mutating func addCylinder(center: SIMD3<Double>, yBottom: Double, yTop: Double, rBottom: Double, rTop: Double, sides: Int, slot: UInt32, capTop: Bool = true, capBottom: Bool = true) {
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
            if capBottom && rBottom > 1e-4 {
                let cIdx = positions.count
                positions.append(SIMD3(center.x, yBottom, center.z))
                for i in 0..<n {
                    let next = (i + 1) % n
                    faces.append([cIdx, base + next, base + i])
                    faceSlots.append(slot)
                }
            }
            if capTop && rTop > 1e-4 {
                let cIdx = positions.count
                positions.append(SIMD3(center.x, yTop, center.z))
                for i in 0..<n {
                    let next = (i + 1) % n
                    faces.append([cIdx, base + n + i, base + n + next])
                    faceSlots.append(slot)
                }
            }
        }

        mutating func addConeSpire(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, sides: Int, slot: UInt32) {
            let n = max(8, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * radius, yBase, center.z + sin(ang) * radius))
            }
            let tip = positions.count
            positions.append(SIMD3(center.x, yBase + height, center.z))
            let botCenter = positions.count
            positions.append(SIMD3(center.x, yBase, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, tip])
                faceSlots.append(slot)
                faces.append([botCenter, base + next, base + i])
                faceSlots.append(slot)
            }
        }

        mutating func addScallopedSkirt(center: SIMD3<Double>, yTop: Double, yBottom: Double, rTop: Double, rBottomOuter: Double, rBottomInner: Double, lobes: Int, phaseOffset: Double, slot: UInt32) {
            let count = max(6, lobes) * 2
            let base = positions.count
            for i in 0..<count {
                let ang = Double(i) / Double(count) * 2.0 * .pi + phaseOffset
                positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
            }
            for i in 0..<count {
                let ang = Double(i) / Double(count) * 2.0 * .pi + phaseOffset
                let r = (i % 2 == 0) ? rBottomOuter : rBottomInner
                let droop = (i % 2 == 0) ? -0.06 : 0.04
                positions.append(SIMD3(center.x + cos(ang) * r, yBottom + droop, center.z + sin(ang) * r))
            }
            for i in 0..<count {
                let next = (i + 1) % count
                faces.append([base + i, base + next, base + count + next, base + count + i])
                faceSlots.append(slot)
            }
            let topCenter = positions.count
            positions.append(SIMD3(center.x, yTop, center.z))
            for i in 0..<count {
                let next = (i + 1) % count
                faces.append([topCenter, base + next, base + i])
                faceSlots.append(slot)
            }
            let botCenter = positions.count
            positions.append(SIMD3(center.x, yBottom + 0.08, center.z))
            for i in 0..<count {
                let next = (i + 1) % count
                faces.append([botCenter, base + count + i, base + count + next])
                faceSlots.append(slot)
            }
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

    /// Neuschwanstein-inspired Bavarian Alpine Fairytale Castle (material slots: 0=stone, 1=slateRoof, 2=gold, 3=windowGlow).
    public static func fairytaleCastleSpire(scale: Double = 1.0) throws -> MeshHandle {
        let s = max(0.35, min(scale, 4.0))
        var b = Builder()

        // 1. Stepped cliff-hugging stone bastion foundation & grand courtyard terrace
        b.addBox(center: SIMD3(0, 0.90 * s, 0), size: SIMD3(8.6 * s, 1.80 * s, 4.4 * s), slot: 0)
        b.addBox(center: SIMD3(0, 1.88 * s, 0), size: SIMD3(8.9 * s, 0.22 * s, 4.7 * s), slot: 0)
        // Buttresses along front foundation wall
        for x in stride(from: -3.6, through: 3.6, by: 1.8) {
            b.addBox(center: SIMD3(x * s, 0.95 * s, 2.28 * s), size: SIMD3(0.42 * s, 1.90 * s, 0.42 * s), slot: 0)
        }

        // 2. Main Royal Palas (Banquet Hall Wing)
        let palasW = 6.0 * s
        let palasD = 3.2 * s
        let palasBaseY = 1.95 * s
        let palasH = 4.0 * s
        b.addBox(center: SIMD3(-0.2 * s, palasBaseY + palasH * 0.5, 0), size: SIMD3(palasW, palasH, palasD), slot: 0)
        // Steep Bavarian slate gable roof + golden ridge cresting
        b.addPrismGableRoof(center: SIMD3(-0.2 * s, palasBaseY + palasH - 0.04 * s, 0), width: palasW + 0.55 * s, depth: palasD + 0.55 * s, ridgeHeight: 2.35 * s, slot: 1)
        b.addBox(center: SIMD3(-0.2 * s, palasBaseY + palasH + 2.34 * s, 0), size: SIMD3(palasW + 0.42 * s, 0.14 * s, 0.14 * s), slot: 2)
        // Gable end stone finials
        b.addCylinder(center: SIMD3((-0.2 - 3.0) * s, 0, 0), yBottom: palasBaseY + palasH + 2.30 * s, yTop: palasBaseY + palasH + 2.95 * s, rBottom: 0.08 * s, rTop: 0.02 * s, sides: 8, slot: 2)
        b.addCylinder(center: SIMD3((-0.2 + 3.0) * s, 0, 0), yBottom: palasBaseY + palasH + 2.30 * s, yTop: palasBaseY + palasH + 2.95 * s, rBottom: 0.08 * s, rTop: 0.02 * s, sides: 8, slot: 2)

        // Two rows of Romanesque glowing palace windows on front & back facades
        for row in 0..<2 {
            let wy = palasBaseY + (row == 0 ? 1.20 : 2.85) * s
            for col in -2...2 {
                let wx = (-0.2 + Double(col) * 1.05) * s
                b.addBox(center: SIMD3(wx, wy, palasD * 0.5 + 0.04 * s), size: SIMD3(0.46 * s, 0.92 * s, 0.09 * s), slot: 3)
                b.addBox(center: SIMD3(wx, wy, -palasD * 0.5 - 0.04 * s), size: SIMD3(0.46 * s, 0.92 * s, 0.09 * s), slot: 3)
                // Stone window lintel & sill
                b.addBox(center: SIMD3(wx, wy - 0.50 * s, palasD * 0.5 + 0.08 * s), size: SIMD3(0.58 * s, 0.10 * s, 0.16 * s), slot: 0)
            }
        }

        // Front royal loggia balcony with slender stone columns & dormers
        b.addBox(center: SIMD3(-0.2 * s, palasBaseY + 2.08 * s, palasD * 0.5 + 0.42 * s), size: SIMD3(2.8 * s, 0.18 * s, 0.85 * s), slot: 0)
        b.addBox(center: SIMD3(-0.2 * s, palasBaseY + 2.48 * s, palasD * 0.5 + 0.80 * s), size: SIMD3(2.8 * s, 0.65 * s, 0.12 * s), slot: 0)
        // Twin steep roof dormers on front slate slope
        for dx in [-1.55, 1.15] {
            let dcx = dx * s
            let dBaseY = palasBaseY + palasH + 0.25 * s
            b.addBox(center: SIMD3(dcx, dBaseY + 0.55 * s, palasD * 0.36), size: SIMD3(0.88 * s, 1.10 * s, 0.82 * s), slot: 0)
            b.addBox(center: SIMD3(dcx, dBaseY + 0.55 * s, palasD * 0.36 + 0.43 * s), size: SIMD3(0.42 * s, 0.62 * s, 0.08 * s), slot: 3)
            b.addConeSpire(center: SIMD3(dcx, 0, palasD * 0.36), yBase: dBaseY + 1.08 * s, height: 1.35 * s, radius: 0.64 * s, sides: 6, slot: 1)
            b.addCylinder(center: SIMD3(dcx, 0, palasD * 0.36), yBottom: dBaseY + 2.40 * s, yTop: dBaseY + 2.82 * s, rBottom: 0.04 * s, rTop: 0.01 * s, sides: 6, slot: 2)
        }

        // 3. Iconic Soaring Main Watchtower (Right) — cylindrical limestone shaft + lantern gallery + tall needle spire
        let t1c = SIMD3(3.15 * s, 0, 0.65 * s)
        b.addCylinder(center: t1c, yBottom: 0.0, yTop: 7.40 * s, rBottom: 1.12 * s, rTop: 1.00 * s, sides: 16, slot: 0)
        // Corbelled stone upper watch-gallery ring
        b.addCylinder(center: t1c, yBottom: 7.35 * s, yTop: 7.70 * s, rBottom: 1.00 * s, rTop: 1.24 * s, sides: 16, slot: 0)
        b.addCylinder(center: t1c, yBottom: 7.70 * s, yTop: 8.65 * s, rBottom: 1.22 * s, rTop: 1.22 * s, sides: 16, slot: 0)
        // Glowing belfry gallery lantern ring
        b.addCylinder(center: t1c, yBottom: 7.95 * s, yTop: 8.42 * s, rBottom: 1.25 * s, rTop: 1.25 * s, sides: 16, slot: 3, capTop: false, capBottom: false)
        // Steep cobalt-slate conical needle spire + gilded finial
        b.addConeSpire(center: t1c, yBase: 8.62 * s, height: 4.45 * s, radius: 1.36 * s, sides: 16, slot: 1)
        b.addCylinder(center: t1c, yBottom: 13.02 * s, yTop: 14.05 * s, rBottom: 0.06 * s, rTop: 0.015 * s, sides: 8, slot: 2)
        // Tower glowing spiral staircase windows
        for wy in [3.2, 4.9, 6.4] {
            b.addBox(center: SIMD3(t1c.x, wy * s, t1c.z + 1.02 * s), size: SIMD3(0.32 * s, 0.65 * s, 0.14 * s), slot: 3)
        }

        // 4. Secondary Left Flank Turret + Cantilevered Bartizan Tourelle
        let t2c = SIMD3(-3.35 * s, 0, 0.85 * s)
        b.addCylinder(center: t2c, yBottom: 0.0, yTop: 6.20 * s, rBottom: 0.96 * s, rTop: 0.88 * s, sides: 14, slot: 0)
        b.addCylinder(center: t2c, yBottom: 6.18 * s, yTop: 6.50 * s, rBottom: 0.88 * s, rTop: 1.08 * s, sides: 14, slot: 0)
        b.addCylinder(center: t2c, yBottom: 6.50 * s, yTop: 7.20 * s, rBottom: 1.06 * s, rTop: 1.06 * s, sides: 14, slot: 0)
        b.addCylinder(center: t2c, yBottom: 6.68 * s, yTop: 7.05 * s, rBottom: 1.09 * s, rTop: 1.09 * s, sides: 14, slot: 3, capTop: false, capBottom: false)
        b.addConeSpire(center: t2c, yBase: 7.18 * s, height: 3.35 * s, radius: 1.18 * s, sides: 14, slot: 1)
        b.addCylinder(center: t2c, yBottom: 10.48 * s, yTop: 11.25 * s, rBottom: 0.05 * s, rTop: 0.015 * s, sides: 8, slot: 2)
        b.addBox(center: SIMD3(t2c.x, 4.5 * s, t2c.z + 0.90 * s), size: SIMD3(0.30 * s, 0.62 * s, 0.14 * s), slot: 3)

        // 5. Rear Keep Spire (Adds rich romantic castle skyline depth!)
        let t3c = SIMD3(-1.85 * s, 0, -1.75 * s)
        b.addCylinder(center: t3c, yBottom: 1.80 * s, yTop: 8.10 * s, rBottom: 0.86 * s, rTop: 0.78 * s, sides: 12, slot: 0)
        b.addConeSpire(center: t3c, yBase: 8.08 * s, height: 3.60 * s, radius: 0.98 * s, sides: 12, slot: 1)
        b.addCylinder(center: t3c, yBottom: 11.65 * s, yTop: 12.40 * s, rBottom: 0.05 * s, rTop: 0.015 * s, sides: 8, slot: 2)

        // 6. Front Gatehouse Portal Arch & Glowing Entrance Lantern
        b.addBox(center: SIMD3(-0.2 * s, 1.05 * s, 2.30 * s), size: SIMD3(1.65 * s, 2.10 * s, 0.65 * s), slot: 0)
        b.addBox(center: SIMD3(-0.2 * s, 0.85 * s, 2.62 * s), size: SIMD3(0.92 * s, 1.48 * s, 0.10 * s), slot: 3)
        b.addPrismGableRoof(center: SIMD3(-0.2 * s, 2.08 * s, 2.30 * s), width: 1.85 * s, depth: 0.88 * s, ridgeHeight: 0.78 * s, slot: 1)

        return try b.build(maxSlot: 3)
    }

    /// Snow-Laden Alpine Conifer Pine Tree (material slots: 0=bark, 1=foliage, 2=snow).
    public static func snowyPineTree(height: Double = 5.5, tiers: Int = 6) throws -> MeshHandle {
        let h = max(1.8, min(height, 18.0))
        let tierCount = max(4, min(tiers, 8))
        var b = Builder()

        // Tapered cedar trunk
        b.addCylinder(
            center: SIMD3(0, 0, 0),
            yBottom: 0.0,
            yTop: h * 0.78,
            rBottom: h * 0.055,
            rTop: h * 0.014,
            sides: 10,
            slot: 0
        )

        let baseY = h * 0.14
        let topY = h
        let span = topY - baseY
        for ti in 0..<tierCount {
            let f0 = Double(ti) / Double(tierCount)
            let f1 = Double(ti + 1) / Double(tierCount)
            let yBot = baseY + f0 * span * 0.86
            let yTop = min(topY, baseY + (f1 + 0.14) * span * 0.88)
            let rBot = h * 0.30 * (1.0 - f0 * 0.72)
            let rTop = (ti == tierCount - 1) ? 0.015 : max(0.06, rBot * 0.24)
            let phase = Double(ti) * 0.58

            // Deep evergreen scalloped needle skirt (slot 1)
            b.addScallopedSkirt(
                center: SIMD3(0, 0, 0),
                yTop: yTop,
                yBottom: yBot,
                rTop: rTop,
                rBottomOuter: rBot,
                rBottomInner: rBot * 0.68,
                lobes: 7,
                phaseOffset: phase,
                slot: 1
            )

            // Crisp glistening snow-drift cap resting slightly above each bough skirt (slot 2)
            b.addScallopedSkirt(
                center: SIMD3(0, 0, 0),
                yTop: yTop + h * 0.022,
                yBottom: yBot + (yTop - yBot) * 0.24,
                rTop: max(0.012, rTop * 0.92),
                rBottomOuter: rBot * 0.90,
                rBottomInner: rBot * 0.62,
                lobes: 7,
                phaseOffset: phase,
                slot: 2
            )
        }

        return try b.build(maxSlot: 2)
    }
}
