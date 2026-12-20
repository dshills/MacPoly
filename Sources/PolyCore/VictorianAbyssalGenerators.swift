import Foundation
import simd

/// V8.5 Victorian Iron-and-Glass Botanical Architecture & Abyssal Bioluminescent Marine Flora/Fauna Generators
/// - `victorianConservatory`: Grand Kew Gardens / Crystal Palace Iron-and-Glass Botanical Conservatory Pavilion with carved stone dwarf walls, curved wrought-iron barrel-vault wings, central ribbed glass lantern cupola, arched portico & glowing warm interior.
/// - `deepSeaJellyfish`: Sculpted Bioluminescent Abyssal Moon-Jellyfish with smooth scalloped translucent umbrella bell, luminous radial margin ring, 4 billowing oral arms & 8 waving S-curved trailing tentacles.
public enum VictorianAbyssalGenerators {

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
                    let rib = fluteCount > 0 ? (1.0 + fluteAmp * cos(Double(fluteCount) * ang)) : 1.0
                    let rr = max(0.006, ring.r * rib)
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

        mutating func addCurvedTube(sections: [(center: SIMD3<Double>, radius: Double)], sides: Int, slot: UInt32) {
            guard sections.count >= 2 else { return }
            let n = max(6, sides)
            let base = positions.count
            for s in sections {
                for i in 0..<n {
                    let ang = Double(i) / Double(n) * 2.0 * .pi
                    positions.append(SIMD3(s.center.x + cos(ang) * s.radius, s.center.y, s.center.z + sin(ang) * s.radius))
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

    // MARK: - 1. Kew Gardens / Crystal Palace Victorian Botanical Conservatory

    /// Generates a monumental Victorian Iron-and-Glass Botanical Conservatory Pavilion:
    /// - Slot 0: Carved limestone plinth, dwarf masonry walls & entrance steps
    /// - Slot 1: Blackened Victorian wrought-iron arched rib trusses, columns & cresting
    /// - Slot 2: Crystal-clear arched conservatory skylight glazing
    /// - Slot 3: Warm glowing Victorian botanical interior core & clerestory lanterns
    public static func victorianConservatory(
        width: Double = 18.0,
        depth: Double = 9.0,
        height: Double = 11.5
    ) throws -> MeshHandle {
        let w = max(10.0, min(32.0, width))
        let d = max(6.0, min(18.0, depth))
        let h = max(7.0, min(20.0, height))
        var b = Builder()

        // 1. Limestone plinth & dwarf base masonry wall (resting cleanly on Y = 0)
        let plinthH = 0.55
        let dwarfH = 1.25
        b.addBox(center: SIMD3(0, plinthH * 0.5, 0), size: SIMD3(w + 1.0, plinthH, d + 1.0), slot: 0)
        b.addBox(center: SIMD3(0, plinthH + dwarfH * 0.5, 0), size: SIMD3(w, dwarfH, d), slot: 0)
        // Grand front portico steps
        b.addBox(center: SIMD3(0, 0.22, d * 0.5 + 0.85), size: SIMD3(w * 0.28, 0.44, 0.95), slot: 0)

        // 2. Glazed side conservatory wings (left & right barrel-vault halls)
        let wallBaseY = plinthH + dwarfH
        let wingWallH = h * 0.34
        let vaultH = h * 0.20
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH * 0.5, 0), size: SIMD3(w * 0.96, wingWallH, d * 0.94), slot: 2)
        // Warm glowing botanical lantern core nestled inside the glazed hall
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH * 0.46, 0), size: SIMD3(w * 0.84, wingWallH * 0.82, d * 0.72), slot: 3)

        // Stepped glazed barrel-vault roof tiers along the horizontal wings
        for tier in 0..<4 {
            let t0 = Double(tier) / 4.0
            let t1 = Double(tier + 1) / 4.0
            let ang = (t0 + t1) * 0.5 * (.pi * 0.5)
            let tierD = d * 0.94 * cos(ang * 0.92)
            let tierY = wallBaseY + wingWallH + (t0 + t1) * 0.5 * vaultH
            b.addBox(center: SIMD3(0, tierY, 0), size: SIMD3(w * 0.94, vaultH * 0.26, max(0.8, tierD)), slot: 2)
        }
        // Wrought-iron ridge cresting bar along the entire wing roofline
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH + vaultH + 0.14, 0), size: SIMD3(w * 0.96, 0.28, 0.22), slot: 1)

        // 3. Repeating wrought-iron structural pilasters & arched rib frames across the facade
        let ribCount = 9
        for i in 0..<ribCount {
            let frac = Double(i) / Double(ribCount - 1) - 0.5
            let rx = frac * (w * 0.94)
            // Front & back vertical wrought-iron columns
            b.addBox(center: SIMD3(rx, wallBaseY + wingWallH * 0.5,  d * 0.48), size: SIMD3(0.20, wingWallH + 0.1, 0.22), slot: 1)
            b.addBox(center: SIMD3(rx, wallBaseY + wingWallH * 0.5, -d * 0.48), size: SIMD3(0.20, wingWallH + 0.1, 0.22), slot: 1)
            // Curved roof rib truss arch over wing
            b.addBox(center: SIMD3(rx, wallBaseY + wingWallH + vaultH * 0.55, 0), size: SIMD3(0.18, vaultH * 0.92, d * 0.84), slot: 1)
        }
        // Horizontal wrought-iron eaves cornice framing front & back
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH + 0.08,  d * 0.49), size: SIMD3(w + 0.16, 0.24, 0.26), slot: 1)
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH + 0.08, -d * 0.49), size: SIMD3(w + 0.16, 0.24, 0.26), slot: 1)

        // 4. Towering Central Octagonal Glazed Rotunda & Wrought-Iron Ribbed Cupola Dome
        let domeR = min(w * 0.25, d * 0.58)
        let rotundaBaseY = wallBaseY + wingWallH * 0.85
        let drumH = h * 0.20
        // Glazed octagonal clerestory drum
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: rotundaBaseY, yTop: rotundaBaseY + drumH, rBottom: domeR, rTop: domeR * 0.98, sides: 16, slot: 2)
        // Warm glowing interior rotunda lantern
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: rotundaBaseY + 0.1, yTop: rotundaBaseY + drumH - 0.1, rBottom: domeR * 0.82, rTop: domeR * 0.82, sides: 16, slot: 3)
        // Wrought-iron drum cornice ring & 8 structural ribs
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: rotundaBaseY + drumH - 0.14, yTop: rotundaBaseY + drumH + 0.14, rBottom: domeR * 1.05, rTop: domeR * 1.05, sides: 16, slot: 1)
        for k in 0..<8 {
            let ang = Double(k) / 8.0 * 2.0 * .pi
            b.addBox(center: SIMD3(cos(ang) * domeR, rotundaBaseY + drumH * 0.5, sin(ang) * domeR), size: SIMD3(0.22, drumH + 0.15, 0.22), slot: 1)
        }

        // Soaring ribbed crystal-glass Victorian cupola dome
        let cupolaBaseY = rotundaBaseY + drumH
        let cupolaH = h * 0.30
        let domeRings: [(y: Double, r: Double)] = [
            (0.00 * cupolaH, domeR * 0.98),
            (0.20 * cupolaH, domeR * 0.95),
            (0.42 * cupolaH, domeR * 0.85),
            (0.64 * cupolaH, domeR * 0.67),
            (0.82 * cupolaH, domeR * 0.42),
            (0.95 * cupolaH, domeR * 0.18),
            (1.00 * cupolaH, domeR * 0.12)
        ]
        b.addRevolvedProfile(center: SIMD3(0, cupolaBaseY, 0), rings: domeRings, sides: 24, fluteCount: 12, fluteAmp: 0.035, slot: 2)
        // Wrought-iron cupola lantern crown & finial spire
        let spireBaseY = cupolaBaseY + cupolaH
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: spireBaseY - 0.05, yTop: spireBaseY + 0.85, rBottom: domeR * 0.22, rTop: domeR * 0.18, sides: 12, slot: 3)
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: spireBaseY + 0.80, yTop: spireBaseY + 1.95, rBottom: domeR * 0.24, rTop: 0.025, sides: 12, slot: 1)

        // 5. Projecting Front Glazed Entrance Portico
        let portW = w * 0.24
        let portD = d * 0.26
        let portZ = d * 0.5 + portD * 0.45
        b.addBox(center: SIMD3(-portW * 0.46, wallBaseY + wingWallH * 0.5, portZ), size: SIMD3(0.28, wingWallH + 0.4, 0.28), slot: 1)
        b.addBox(center: SIMD3( portW * 0.46, wallBaseY + wingWallH * 0.5, portZ), size: SIMD3(0.28, wingWallH + 0.4, 0.28), slot: 1)
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH + 0.15, portZ), size: SIMD3(portW + 0.35, 0.32, portD), slot: 1)
        b.addBox(center: SIMD3(0, wallBaseY + wingWallH * 0.48, portZ - portD * 0.12), size: SIMD3(portW * 0.80, wingWallH * 0.86, 0.18), slot: 3)

        return try b.build(maxSlot: 3)
    }

    // MARK: - 2. Sculpted Bioluminescent Abyssal Moon-Jellyfish

    /// Generates an organic sculpted bioluminescent deep-sea jellyfish:
    /// - Slot 0: Translucent scalloped umbrella bell dome
    /// - Slot 1: Luminous radial bell margin ring & central oral hood
    /// - Slot 2: 8 gracefully waving S-curved trailing tentacles & 4 oral arms
    public static func deepSeaJellyfish(
        bellRadius: Double = 1.15,
        tentacleLength: Double = 3.2
    ) throws -> MeshHandle {
        let r = max(0.35, min(4.0, bellRadius))
        let tLen = max(0.8, min(9.0, tentacleLength))
        var b = Builder()

        // Bell floats cleanly above the trailing tentacles (bottom of tentacles near Y = 0)
        let bellBaseY = tLen
        let bellH = r * 0.92

        // 1. Sculpted scalloped translucent bell dome (32 radial segments)
        let bellRings: [(y: Double, r: Double)] = [
            (0.00 * bellH, r * 0.94),
            (0.14 * bellH, r * 1.04),
            (0.34 * bellH, r * 0.98),
            (0.56 * bellH, r * 0.84),
            (0.76 * bellH, r * 0.62),
            (0.91 * bellH, r * 0.34),
            (1.00 * bellH, r * 0.06)
        ]
        b.addRevolvedProfile(center: SIMD3(0, bellBaseY, 0), rings: bellRings, sides: 32, fluteCount: 16, fluteAmp: 0.045, slot: 0)

        // 2. Luminous ruffled bell margin ring & central glowing gonad hood
        b.addRevolvedProfile(
            center: SIMD3(0, bellBaseY - r * 0.06, 0),
            rings: [
                (0.00, r * 0.86),
                (r * 0.07, r * 1.05),
                (r * 0.14, r * 0.92)
            ],
            sides: 32,
            fluteCount: 16,
            fluteAmp: 0.055,
            slot: 1
        )
        b.addCylinder(center: SIMD3(0, 0, 0), yBottom: bellBaseY - r * 0.24, yTop: bellBaseY + r * 0.12, rBottom: r * 0.34, rTop: r * 0.44, sides: 16, slot: 1)

        // 3. Four thick billowing central oral arms
        for k in 0..<4 {
            let ang = Double(k) * (.pi * 0.5) + 0.35
            var secs: [(center: SIMD3<Double>, radius: Double)] = []
            let steps = 8
            for s in 0...steps {
                let f = Double(s) / Double(steps) // 0 at bottom tip, 1 at bell
                let y = bellBaseY - (1.0 - f) * (tLen * 0.82)
                let waveX = cos(ang) * (r * 0.22 + sin(f * 5.2 + Double(k)) * r * 0.18)
                let waveZ = sin(ang) * (r * 0.22 + cos(f * 4.8 + Double(k)) * r * 0.18)
                let rad = max(0.018, r * (0.04 + 0.11 * f))
                secs.append((SIMD3(waveX, y, waveZ), rad))
            }
            b.addCurvedTube(sections: secs, sides: 8, slot: 1)
        }

        // 4. Eight slender gracefully undulating marginal tentacles
        for k in 0..<8 {
            let ang = Double(k) / 8.0 * 2.0 * .pi
            let lenScale = 0.78 + 0.22 * sin(Double(k) * 1.7 + 0.5)
            var secs: [(center: SIMD3<Double>, radius: Double)] = []
            let steps = 9
            for s in 0...steps {
                let f = Double(s) / Double(steps) // 0 at bottom, 1 at bell rim
                let y = bellBaseY - (1.0 - f) * (tLen * lenScale)
                let radialOut = r * (0.68 + 0.22 * f)
                let sway = (1.0 - f) * r * 0.28
                let px = cos(ang) * radialOut + sin(f * 6.0 + Double(k) * 0.9) * sway
                let pz = sin(ang) * radialOut + cos(f * 5.4 + Double(k) * 1.1) * sway
                let rad = max(0.012, r * (0.018 + 0.032 * f))
                secs.append((SIMD3(px, y, pz), rad))
            }
            b.addCurvedTube(sections: secs, sides: 6, slot: 2)
        }

        return try b.build(maxSlot: 2)
    }
}
