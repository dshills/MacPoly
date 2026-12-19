import Foundation
import simd

/// V8.3 Silk Road Monumental Architecture & Enchanted Bioluminescent Flora Generators
/// - `orientalPalace`: Grand Samarkand / Isfahan Registan-style Timurid Iwan Palace Pavilion with monumental pishtaq arch, ribbed turquoise melon dome, twin tiled minarets & glowing warm sanctuary alcoves.
/// - `fantasyMushroomTree`: Sculpted giant bioluminescent canopy mushroom tree with flared roots, organic S-curved stalk, domed umbrella cap, luminous gills, glowing spore studs & satellite baby mushrooms.
public enum SilkRoadFantasyGenerators {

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

        /// Closed outward-wound rotational profile (rings of `(y, r)` with optional sinusoidal rib fluting).
        mutating func addRevolvedProfile(
            center: SIMD3<Double>,
            rings: [(y: Double, r: Double)],
            sides: Int,
            fluteCount: Int = 0,
            fluteAmp: Double = 0.0,
            slot: UInt32
        ) {
            guard rings.count >= 2 else { return }
            let n = max(8, sides)
            let base = positions.count
            for ring in rings {
                for i in 0..<n {
                    let ang = Double(i) / Double(n) * 2.0 * .pi
                    let rib = fluteCount > 0 ? (1.0 + fluteAmp * abs(cos(Double(fluteCount) * ang * 0.5))) : 1.0
                    let rr = max(0.008, ring.r * rib)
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
            // Bottom cap (outward normal -Y)
            let botC = positions.count
            positions.append(SIMD3(center.x, center.y + rings[0].y, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
            // Top cap (outward normal +Y)
            let topRow = base + (rings.count - 1) * n
            let topC = positions.count
            positions.append(SIMD3(center.x, center.y + rings[rings.count - 1].y, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([topC, topRow + i, topRow + next])
                faceSlots.append(slot)
            }
        }

        /// Closed outward-wound curved tube along `(center, radius)` cross-sections.
        mutating func addCurvedStalk(
            sections: [(center: SIMD3<Double>, radius: Double)],
            sides: Int,
            slot: UInt32
        ) {
            guard sections.count >= 2 else { return }
            let n = max(8, sides)
            let base = positions.count
            for s in sections {
                for i in 0..<n {
                    let ang = Double(i) / Double(n) * 2.0 * .pi
                    positions.append(SIMD3(
                        s.center.x + cos(ang) * s.radius,
                        s.center.y,
                        s.center.z + sin(ang) * s.radius
                    ))
                }
            }
            for k in 0..<(sections.count - 1) {
                let row0 = base + k * n
                let row1 = base + (k + 1) * n
                for i in 0..<n {
                    let next = (i + 1) % n
                    faces.append([row0 + i, row0 + next, row1 + next, row1 + i])
                    faceSlots.append(slot)
                }
            }
            let botC = positions.count
            positions.append(sections[0].center)
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
            let topRow = base + (sections.count - 1) * n
            let topC = positions.count
            positions.append(sections[sections.count - 1].center)
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([topC, topRow + i, topRow + next])
                faceSlots.append(slot)
            }
        }

        mutating func addSphere(center: SIMD3<Double>, radius: Double, sides: Int = 10, rings: Int = 6, slot: UInt32) {
            var prof: [(y: Double, r: Double)] = []
            for k in 1..<rings {
                let phi = -0.5 * .pi + Double(k) / Double(rings) * .pi
                prof.append((y: sin(phi) * radius, r: max(0.01, cos(phi) * radius)))
            }
            addRevolvedProfile(center: center, rings: prof, sides: sides, slot: slot)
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

    // MARK: - 1. Grand Samarkand / Isfahan Timurid Oriental Iwan Palace

    /// Generates a monumental Samarkand Registan-style Oriental Palace Pavilion with:
    /// - Slot 0: Carved limestone & mosaic masonry walls, piers, plinth & minarets
    /// - Slot 1: Ribbed turquoise Timurid melon dome & arched tile spandrels
    /// - Slot 2: 24k gilded bronze finials, balcony railings & portal trim
    /// - Slot 3: Warm glowing lantern sanctuary arches & upper clerestory windows
    public static func orientalPalace(
        width: Double = 14.0,
        depth: Double = 9.5,
        height: Double = 12.5
    ) throws -> MeshHandle {
        let w = max(8.0, min(28.0, width))
        let d = max(5.5, min(20.0, depth))
        let h = max(7.5, min(24.0, height))
        var b = Builder()

        // 1. Two-tier stepped palace plinth resting on Y = 0
        let plinthH = 0.65
        b.addBox(center: SIMD3(0, 0.16, 0), size: SIMD3(w + 1.4, 0.32, d + 1.4), slot: 0)
        b.addBox(center: SIMD3(0, 0.485, 0), size: SIMD3(w + 0.6, 0.33, d + 0.6), slot: 0)
        // Front grand entrance steps
        b.addBox(center: SIMD3(0, 0.14, d * 0.5 + 0.95), size: SIMD3(w * 0.36, 0.28, 0.85), slot: 0)
        b.addBox(center: SIMD3(0, 0.42, d * 0.5 + 0.58), size: SIMD3(w * 0.32, 0.28, 0.55), slot: 0)

        // 2. Main sanctuary wings (left & right two-story arcaded galleries)
        let wingH = h * 0.48
        let mainWallZ = d * 0.68
        b.addBox(center: SIMD3(0, plinthH + wingH * 0.5, -d * 0.08), size: SIMD3(w * 0.86, wingH, mainWallZ), slot: 0)
        // Turquoise glazed tile parapet frieze crowning both wings
        b.addBox(center: SIMD3(0, plinthH + wingH + 0.24, -d * 0.08), size: SIMD3(w * 0.89, 0.48, mainWallZ + 0.28), slot: 1)
        b.addBox(center: SIMD3(0, plinthH + wingH + 0.54, -d * 0.08), size: SIMD3(w * 0.90, 0.14, mainWallZ + 0.34), slot: 2)

        // 3. Monumental central Pishtaq Iwan facade (soaring rectangular ceremonial portal)
        let iwanW = w * 0.40
        let iwanH = h * 0.66
        let iwanZ = d * 0.30
        let pierW = iwanW * 0.24
        // Left & right massive pishtaq piers
        b.addBox(center: SIMD3(-iwanW * 0.5 + pierW * 0.5, plinthH + iwanH * 0.5, iwanZ), size: SIMD3(pierW, iwanH, d * 0.26), slot: 0)
        b.addBox(center: SIMD3( iwanW * 0.5 - pierW * 0.5, plinthH + iwanH * 0.5, iwanZ), size: SIMD3(pierW, iwanH, d * 0.26), slot: 0)
        // Pishtaq spandrel arch lintel & gilded calligraphic crest
        let archH = iwanH * 0.66
        let lintelH = iwanH - archH
        b.addBox(center: SIMD3(0, plinthH + archH + lintelH * 0.5, iwanZ), size: SIMD3(iwanW, lintelH, d * 0.26), slot: 1)
        b.addBox(center: SIMD3(0, plinthH + iwanH + 0.16, iwanZ), size: SIMD3(iwanW + 0.42, 0.32, d * 0.30), slot: 2)
        // Stepped pointed Persian arch corbels inside the iwan
        let clearW = iwanW - 2.0 * pierW
        b.addBox(center: SIMD3(-clearW * 0.34, plinthH + archH - 0.35, iwanZ), size: SIMD3(clearW * 0.32, 0.70, d * 0.22), slot: 1)
        b.addBox(center: SIMD3( clearW * 0.34, plinthH + archH - 0.35, iwanZ), size: SIMD3(clearW * 0.32, 0.70, d * 0.22), slot: 1)
        // Warm glowing sanctuary interior portal glow recessed inside the iwan
        b.addBox(center: SIMD3(0, plinthH + archH * 0.46, iwanZ - d * 0.08), size: SIMD3(clearW * 0.86, archH * 0.88, 0.22), slot: 3)

        // Flanking glowing arched alcove windows on left & right wings (2 floors × 2 bays each side)
        for side in [-1.0, 1.0] {
            for bay in 0..<2 {
                let bx = side * (iwanW * 0.5 + 0.75 + Double(bay) * ((w * 0.43 - iwanW * 0.5 - 0.5) * 0.56))
                let frontFaceZ = -d * 0.08 + mainWallZ * 0.5
                // Ground floor arched bay
                b.addBox(center: SIMD3(bx, plinthH + wingH * 0.24, frontFaceZ + 0.05), size: SIMD3(1.15, wingH * 0.38, 0.16), slot: 3)
                b.addBox(center: SIMD3(bx, plinthH + wingH * 0.45, frontFaceZ + 0.09), size: SIMD3(1.30, 0.22, 0.20), slot: 1)
                // Upper floor gallery bay
                b.addBox(center: SIMD3(bx, plinthH + wingH * 0.72, frontFaceZ + 0.05), size: SIMD3(1.05, wingH * 0.30, 0.16), slot: 3)
                b.addBox(center: SIMD3(bx, plinthH + wingH * 0.89, frontFaceZ + 0.09), size: SIMD3(1.22, 0.20, 0.20), slot: 2)
            }
        }

        // 4. Grand Ribbed Turquoise Timurid Melon Dome atop an octagonal/cylindrical drum
        let drumBaseY = plinthH + wingH + 0.58
        let drumH = h * 0.17
        let domeR = min(w * 0.23, d * 0.36)
        b.addCylinder(center: SIMD3(0, 0, -d * 0.06), yBottom: drumBaseY, yTop: drumBaseY + drumH, rBottom: domeR * 0.88, rTop: domeR * 0.86, sides: 20, slot: 0)
        // Gilded calligraphic collar around dome drum
        b.addCylinder(center: SIMD3(0, 0, -d * 0.06), yBottom: drumBaseY + drumH * 0.76, yTop: drumBaseY + drumH * 0.96, rBottom: domeR * 0.91, rTop: domeR * 0.91, sides: 20, slot: 2)

        let domeBaseY = drumBaseY + drumH * 0.92
        let domeH = h * 0.34
        let domeRings: [(y: Double, r: Double)] = [
            (0.00 * domeH, domeR * 0.84),
            (0.14 * domeH, domeR * 1.02),
            (0.30 * domeH, domeR * 1.07),
            (0.48 * domeH, domeR * 0.98),
            (0.66 * domeH, domeR * 0.78),
            (0.82 * domeH, domeR * 0.48),
            (0.94 * domeH, domeR * 0.19),
            (1.00 * domeH, domeR * 0.05)
        ]
        b.addRevolvedProfile(
            center: SIMD3(0, domeBaseY, -d * 0.06),
            rings: domeRings,
            sides: 28,
            fluteCount: 14,
            fluteAmp: 0.055,
            slot: 1
        )
        // Gilded spire finial with triple golden orbs
        let spireY = domeBaseY + domeH
        b.addCylinder(center: SIMD3(0, 0, -d * 0.06), yBottom: spireY - 0.05, yTop: spireY + 1.45, rBottom: 0.09, rTop: 0.025, sides: 10, slot: 2)
        b.addSphere(center: SIMD3(0, spireY + 0.35, -d * 0.06), radius: 0.24, sides: 12, rings: 6, slot: 2)
        b.addSphere(center: SIMD3(0, spireY + 0.78, -d * 0.06), radius: 0.16, sides: 10, rings: 6, slot: 2)
        b.addSphere(center: SIMD3(0, spireY + 1.15, -d * 0.06), radius: 0.10, sides: 10, rings: 5, slot: 2)

        // 5. Twin Corner Tiled Minarets flanking the palace facade
        let minH = h * 0.90
        let minR = max(0.55, w * 0.048)
        for side in [-1.0, 1.0] {
            let mx = side * (w * 0.47)
            let mz = d * 0.28
            // Octagonal stone base
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: plinthH, yTop: plinthH + 1.8, rBottom: minR * 1.32, rTop: minR * 1.16, sides: 8, slot: 0)
            // Tapered tiled cylindrical shaft
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: plinthH + 1.75, yTop: plinthH + minH * 0.76, rBottom: minR * 1.05, rTop: minR * 0.80, sides: 16, slot: 0)
            // Turquoise glaze band rings
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: plinthH + minH * 0.38, yTop: plinthH + minH * 0.44, rBottom: minR * 1.01, rTop: minR * 0.99, sides: 16, slot: 1)
            // Corbelled muezzin balcony + golden railing
            let balY = plinthH + minH * 0.76
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: balY - 0.35, yTop: balY + 0.12, rBottom: minR * 0.82, rTop: minR * 1.38, sides: 16, slot: 1)
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: balY + 0.12, yTop: balY + 0.56, rBottom: minR * 1.38, rTop: minR * 1.38, sides: 16, slot: 2)
            // Glowing lantern pavilion at minaret crown
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: balY + 0.45, yTop: balY + 1.45, rBottom: minR * 0.66, rTop: minR * 0.66, sides: 12, slot: 3)
            // Mini turquoise onion cupola + golden finial
            let cupRings: [(y: Double, r: Double)] = [
                (0.0, minR * 0.78),
                (0.45, minR * 0.92),
                (0.95, minR * 0.62),
                (1.45, minR * 0.14)
            ]
            b.addRevolvedProfile(center: SIMD3(mx, balY + 1.42, mz), rings: cupRings, sides: 14, fluteCount: 8, fluteAmp: 0.04, slot: 1)
            b.addCylinder(center: SIMD3(mx, 0, mz), yBottom: balY + 2.82, yTop: balY + 3.55, rBottom: 0.055, rTop: 0.015, sides: 8, slot: 2)
        }

        return try b.build(maxSlot: 3)
    }

    // MARK: - 2. Sculpted Giant Bioluminescent Canopy Mushroom Tree

    /// Generates an organic sculpted giant glowing mushroom tree with:
    /// - Slot 0: Flared organic roots & gracefully S-curved fibrous stalk
    /// - Slot 1: Domed bioluminescent umbrella canopy cap
    /// - Slot 2: Luminous radial underside gill ring & glowing spore beads across the cap
    public static func fantasyMushroomTree(
        height: Double = 5.4,
        capRadius: Double = 2.4
    ) throws -> MeshHandle {
        let h = max(1.6, min(16.0, height))
        let rCap = max(0.8, min(7.5, capRadius))
        var b = Builder()

        // 1. Flared organic root buttress + S-curved tapered stalk resting cleanly on Y = 0
        let stalkR = max(0.18, rCap * 0.21)
        let stalkSections: [(center: SIMD3<Double>, radius: Double)] = [
            (SIMD3(0.00, 0.00 * h, 0.00), stalkR * 1.95),
            (SIMD3(0.06, 0.12 * h, 0.02), stalkR * 1.32),
            (SIMD3(0.16, 0.30 * h, 0.06), stalkR * 0.98),
            (SIMD3(0.22, 0.50 * h, 0.08), stalkR * 0.84),
            (SIMD3(0.14, 0.70 * h, 0.04), stalkR * 0.78),
            (SIMD3(0.04, 0.84 * h, 0.00), stalkR * 0.92),
            (SIMD3(0.00, 0.92 * h, 0.00), stalkR * 1.18)
        ]
        b.addCurvedStalk(sections: stalkSections, sides: 16, slot: 0)

        // Four organic buttress roots gripping the ground
        for k in 0..<4 {
            let ang = Double(k) * (.pi * 0.5) + 0.35
            let rootMid = SIMD3(cos(ang) * stalkR * 1.9, h * 0.07, sin(ang) * stalkR * 1.9)
            let rootEnd = SIMD3(cos(ang) * stalkR * 2.8, 0.04, sin(ang) * stalkR * 2.8)
            b.addCurvedStalk(
                sections: [
                    (SIMD3(cos(ang) * stalkR * 0.9, h * 0.14, sin(ang) * stalkR * 0.9), stalkR * 0.42),
                    (rootMid, stalkR * 0.28),
                    (rootEnd, stalkR * 0.12)
                ],
                sides: 8,
                slot: 0
            )
        }

        // 2. Luminous scalloped underside gill disk
        let capBaseY = h * 0.84
        let capH = h * 0.34
        b.addRevolvedProfile(
            center: SIMD3(0, capBaseY, 0),
            rings: [
                (0.00 * capH, stalkR * 1.15),
                (0.08 * capH, rCap * 0.94),
                (0.16 * capH, rCap * 0.96),
                (0.22 * capH, stalkR * 1.10)
            ],
            sides: 24,
            fluteCount: 24,
            fluteAmp: 0.035,
            slot: 2
        )

        // 3. Sculpted umbrella canopy dome cap (smooth 36-segment organic profile)
        b.addRevolvedProfile(
            center: SIMD3(0, capBaseY + capH * 0.12, 0),
            rings: [
                (0.00 * capH, rCap * 0.96),
                (0.10 * capH, rCap * 1.05),
                (0.24 * capH, rCap * 1.02),
                (0.40 * capH, rCap * 0.92),
                (0.56 * capH, rCap * 0.78),
                (0.72 * capH, rCap * 0.58),
                (0.86 * capH, rCap * 0.34),
                (0.95 * capH, rCap * 0.16),
                (1.00 * capH, rCap * 0.04)
            ],
            sides: 36,
            fluteCount: 12,
            fluteAmp: 0.025,
            slot: 1
        )

        // 4. Glowing bioluminescent spore nodules across the upper dome
        let sporeRings: [(elev: Double, rFrac: Double, count: Int, size: Double)] = [
            (0.40, 0.92, 9, rCap * 0.075),
            (0.68, 0.64, 6, rCap * 0.068),
            (0.90, 0.28, 3, rCap * 0.058)
        ]
        for (ringIdx, sr) in sporeRings.enumerated() {
            for i in 0..<sr.count {
                let ang = (Double(i) + Double(ringIdx) * 0.5) / Double(sr.count) * 2.0 * .pi
                let px = cos(ang) * rCap * sr.rFrac
                let pz = sin(ang) * rCap * sr.rFrac
                let py = capBaseY + capH * (0.12 + sr.elev)
                b.addSphere(center: SIMD3(px, py, pz), radius: sr.size, sides: 8, rings: 5, slot: 2)
            }
        }

        // 5. Two companion baby mushrooms sprouting from the mossy root base
        for (ang, dist, bh, br) in [
            (0.95, stalkR * 2.5, h * 0.24, rCap * 0.26),
            (-1.85, stalkR * 2.2, h * 0.18, rCap * 0.20)
        ] {
            let bx = cos(ang) * dist
            let bz = sin(ang) * dist
            b.addCurvedStalk(
                sections: [
                    (SIMD3(bx, 0.0, bz), br * 0.30),
                    (SIMD3(bx + cos(ang) * 0.08, bh * 0.55, bz + sin(ang) * 0.08), br * 0.20),
                    (SIMD3(bx + cos(ang) * 0.12, bh * 0.92, bz + sin(ang) * 0.12), br * 0.26)
                ],
                sides: 10,
                slot: 0
            )
            let cx = bx + cos(ang) * 0.12
            let cz = bz + sin(ang) * 0.12
            b.addRevolvedProfile(
                center: SIMD3(cx, bh * 0.86, cz),
                rings: [
                    (0.00, br * 0.92),
                    (bh * 0.12, br * 1.04),
                    (bh * 0.28, br * 0.72),
                    (bh * 0.40, br * 0.16)
                ],
                sides: 14,
                slot: 1
            )
            b.addCylinder(center: SIMD3(cx, 0, cz), yBottom: bh * 0.83, yTop: bh * 0.89, rBottom: br * 0.82, rTop: br * 0.88, sides: 12, slot: 2)
        }

        return try b.build(maxSlot: 2)
    }
}
