import Foundation
import simd

/// V8.0 Grand Milestone Monumental & Fantasy Generators (240 Native MCP Tools · 60 Built-In 3D Metal Shaders · 18 HDRI Domes!)
/// - `grandColosseumArena`: Multi-tier Roman Flavian Amphitheatre curved travertine colonnade with 3 stacked arched arcade stories, attic parapet, tiered seating & glowing arena braziers.
/// - `floatingCrystalCitadel`: Levitating fantasy sky-island crystal fortress perched atop a faceted floating crag with marble rotunda sanctuaries, soaring prismatic crystal spires & glowing energy halo rings.
/// - `floatingSkyIslandRock`: Standalone watertight faceted levitating rock island crowned with glowing crystal shards for `scene_create_floating_islands`.
public enum GrandV8WondersGenerators {

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(center: SIMD3<Double>, size: SIMD3<Double>, yaw: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let c = cos(yaw), s = sin(yaw)
            func rot(_ p: SIMD3<Double>) -> SIMD3<Double> {
                SIMD3(center.x + p.x * c - p.z * s, center.y + p.y, center.z + p.x * s + p.z * c)
            }
            let b = positions.count
            positions.append(contentsOf: [
                rot(SIMD3(-hx, -hy, -hz)), rot(SIMD3( hx, -hy, -hz)),
                rot(SIMD3( hx,  hy, -hz)), rot(SIMD3(-hx,  hy, -hz)),
                rot(SIMD3(-hx, -hy,  hz)), rot(SIMD3( hx, -hy,  hz)),
                rot(SIMD3( hx,  hy,  hz)), rot(SIMD3(-hx,  hy,  hz))
            ])
            faces.append(contentsOf: [
                [b+4, b+5, b+6, b+7], [b+1, b+0, b+3, b+2],
                [b+5, b+1, b+2, b+6], [b+0, b+4, b+7, b+3],
                [b+7, b+6, b+2, b+3], [b+0, b+1, b+5, b+4]
            ])
            for _ in 0..<6 { faceSlots.append(slot) }
        }

        mutating func addCylinder(center: SIMD3<Double>, yBottom: Double, yTop: Double, rBottom: Double, rTop: Double, sides: Int, slot: UInt32) {
            let n = max(5, sides)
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

        mutating func addCone(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, sides: Int, slot: UInt32) {
            let n = max(5, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(SIMD3(center.x + cos(ang) * radius, yBase, center.z + sin(ang) * radius))
            }
            let tip = positions.count
            positions.append(SIMD3(center.x, yBase + height, center.z))
            let botC = positions.count
            positions.append(SIMD3(center.x, yBase, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, tip])
                faceSlots.append(slot)
                faces.append([botC, base + next, base + i])
                faceSlots.append(slot)
            }
        }

        mutating func addInvertedCrag(center: SIMD3<Double>, yApex: Double, yTop: Double, radius: Double, sides: Int, seed: Int, slot: UInt32) {
            let n = max(6, sides)
            let apex = positions.count
            positions.append(SIMD3(center.x, yApex, center.z))
            let rimBase = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                let jag = 0.80 + 0.34 * abs(sin(Double(i * 3 + seed) * 1.37))
                positions.append(SIMD3(center.x + cos(ang) * radius * jag, yTop, center.z + sin(ang) * radius * jag))
            }
            let topC = positions.count
            positions.append(SIMD3(center.x, yTop + radius * 0.08, center.z))
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([apex, rimBase + i, rimBase + next])
                faceSlots.append(slot)
                faces.append([topC, rimBase + next, rimBase + i])
                faceSlots.append(slot)
            }
        }

        mutating func addCrystalSpire(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, slot: UInt32) {
            let shaftTop = yBase + height * 0.72
            addCylinder(center: center, yBottom: yBase, yTop: shaftTop, rBottom: radius, rTop: radius * 0.84, sides: 6, slot: slot)
            addCone(center: center, yBase: shaftTop, height: height * 0.28, radius: radius * 0.84, sides: 6, slot: slot)
        }

        mutating func addHorizontalRing(center: SIMD3<Double>, y: Double, majorR: Double, tubeR: Double, segments: Int, slot: UInt32) {
            let segs = max(12, segments)
            let sides = 6
            let base = positions.count
            for i in 0..<segs {
                let theta = Double(i) / Double(segs) * 2.0 * .pi
                let cT = cos(theta), sT = sin(theta)
                for j in 0..<sides {
                    let phi = Double(j) / Double(sides) * 2.0 * .pi
                    let r = majorR + cos(phi) * tubeR
                    let py = y + sin(phi) * tubeR
                    positions.append(SIMD3(center.x + cT * r, py, center.z + sT * r))
                }
            }
            for i in 0..<segs {
                let nextI = (i + 1) % segs
                for j in 0..<sides {
                    let nextJ = (j + 1) % sides
                    let v0 = base + i * sides + j
                    let v1 = base + nextI * sides + j
                    let v2 = base + nextI * sides + nextJ
                    let v3 = base + i * sides + nextJ
                    faces.append([v0, v1, v2, v3])
                    faceSlots.append(slot)
                }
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

    /// Roman Flavian Colosseum Amphitheatre Arena (material slots: 0=travertine, 1=bronzeAccent, 2=brazierGlow).
    public static func grandColosseumArena(radius: Double = 8.5, tiers: Int = 3) throws -> MeshHandle {
        let r = max(4.0, min(radius, 24.0))
        let storyCount = max(2, min(tiers, 4))
        var b = Builder()

        // Arena podium floor & stepped cavea seating ring
        b.addCylinder(center: .zero, yBottom: 0.0, yTop: 0.45, rBottom: r * 1.06, rTop: r * 1.05, sides: 24, slot: 0)
        b.addHorizontalRing(center: .zero, y: 0.85, majorR: r * 0.72, tubeR: 0.35, segments: 24, slot: 0)

        let bayCount = 18
        let storyH = 2.05
        for story in 0..<storyCount {
            let y0 = 0.45 + Double(story) * storyH
            let y1 = y0 + storyH
            // Dramatic romantic Colosseum silhouette: upper stories span back & side arc leaving front vista open!
            let startBay = (story == storyCount - 1) ? 2 : 0
            let endBay = (story == storyCount - 1) ? (bayCount - 3) : bayCount

            for bay in startBay..<endBay {
                let ang = -Double.pi * 0.92 + (Double(bay) / Double(bayCount)) * (Double.pi * 1.84)
                let cx = cos(ang) * r
                let cz = sin(ang) * r
                // Engaged Roman travertine pier
                b.addBox(
                    center: SIMD3(cx, y0 + storyH * 0.5, cz),
                    size: SIMD3(0.68, storyH, 0.92),
                    yaw: -ang,
                    slot: 0
                )
                // Horizontal entablature lintel & cornice bridging to next pier
                let nextAng = -Double.pi * 0.92 + (Double(bay + 1) / Double(bayCount)) * (Double.pi * 1.84)
                let midAng = (ang + nextAng) * 0.5
                let bayChord = 2.0 * r * sin((nextAng - ang) * 0.5)
                b.addBox(
                    center: SIMD3(cos(midAng) * r, y1 - 0.22, sin(midAng) * r),
                    size: SIMD3(0.95, 0.44, bayChord + 0.45),
                    yaw: -midAng,
                    slot: 0
                )
                // Bronze imperial banner medallion on middle story piers
                if story == 1 && bay % 2 == 0 {
                    b.addBox(
                        center: SIMD3(cos(ang) * (r + 0.46), y0 + storyH * 0.5, sin(ang) * (r + 0.46)),
                        size: SIMD3(0.14, 0.62, 0.44),
                        yaw: -ang,
                        slot: 1
                    )
                }
            }
        }

        // Four glowing bronze victory braziers flanking the arena floor
        for bi in 0..<4 {
            let ang = Double(bi) * (.pi * 0.5) + .pi * 0.25
            let bx = cos(ang) * (r * 0.48)
            let bz = sin(ang) * (r * 0.48)
            b.addCylinder(center: SIMD3(bx, 0, bz), yBottom: 0.45, yTop: 1.55, rBottom: 0.34, rTop: 0.22, sides: 8, slot: 1)
            b.addCylinder(center: SIMD3(bx, 0, bz), yBottom: 1.55, yTop: 1.82, rBottom: 0.24, rTop: 0.46, sides: 8, slot: 1)
            b.addCone(center: SIMD3(bx, 0, bz), yBase: 1.82, height: 0.55, radius: 0.32, sides: 8, slot: 2)
        }

        return try b.build(maxSlot: 2)
    }

    /// Levitating Fantasy Crystal Spire Citadel (material slots: 0=floatingRock, 1=citadelMarble, 2=crystalCore, 3=goldSpire).
    public static func floatingCrystalCitadel(scale: Double = 1.0) throws -> MeshHandle {
        let s = max(0.35, min(scale, 4.0))
        var b = Builder()

        // 1. Faceted inverted-pyramid levitating sky-island rock foundation (slot 0)
        b.addInvertedCrag(center: .zero, yApex: -4.8 * s, yTop: 0.0, radius: 5.4 * s, sides: 10, seed: 7, slot: 0)
        // Secondary satellite rock spurs hanging beneath the island
        b.addInvertedCrag(center: SIMD3(-2.6 * s, 0, 1.4 * s), yApex: -3.2 * s, yTop: -0.35 * s, radius: 2.0 * s, sides: 7, seed: 13, slot: 0)
        b.addInvertedCrag(center: SIMD3(2.8 * s, 0, -1.2 * s), yApex: -3.5 * s, yTop: -0.40 * s, radius: 2.2 * s, sides: 7, seed: 29, slot: 0)

        // 2. Stepped Carrara/Pearl Marble Sanctuary Plinth & Circular Rotunda Colonnade (slot 1)
        b.addCylinder(center: .zero, yBottom: 0.0, yTop: 0.65 * s, rBottom: 4.5 * s, rTop: 4.2 * s, sides: 12, slot: 1)
        b.addCylinder(center: .zero, yBottom: 0.65 * s, yTop: 1.35 * s, rBottom: 3.4 * s, rTop: 3.2 * s, sides: 12, slot: 1)

        // 8 Perimeter fluted marble citadel pillars + gilded upper cornice ring
        for i in 0..<8 {
            let ang = Double(i) / 8.0 * 2.0 * .pi
            let px = cos(ang) * 2.85 * s
            let pz = sin(ang) * 2.85 * s
            b.addCylinder(center: SIMD3(px, 0, pz), yBottom: 1.35 * s, yTop: 4.35 * s, rBottom: 0.24 * s, rTop: 0.20 * s, sides: 8, slot: 1)
            // Crown each pillar with a slender floating crystal shard
            b.addCrystalSpire(center: SIMD3(px, 0, pz), yBase: 4.55 * s, height: 1.85 * s, radius: 0.24 * s, slot: 2)
        }
        b.addHorizontalRing(center: .zero, y: 4.35 * s, majorR: 2.85 * s, tubeR: 0.22 * s, segments: 24, slot: 1)
        b.addHorizontalRing(center: .zero, y: 4.62 * s, majorR: 2.85 * s, tubeR: 0.09 * s, segments: 24, slot: 3)

        // 3. Central Soaring Cosmic Crystal Spire Core (slot 2) + Gilded Spire Finials (slot 3)
        b.addCrystalSpire(center: .zero, yBase: 1.35 * s, height: 8.4 * s, radius: 1.15 * s, slot: 2)
        // Four clustered flanking crystal obelisks around the core
        for i in 0..<4 {
            let ang = Double(i) * (.pi * 0.5) + .pi * 0.25
            let cx = cos(ang) * 1.48 * s
            let cz = sin(ang) * 1.48 * s
            b.addCrystalSpire(center: SIMD3(cx, 0, cz), yBase: 1.35 * s, height: 5.2 * s, radius: 0.56 * s, slot: 2)
        }

        // 4. Levitating Gilded Astral Halo Rings orbiting the central spire!
        b.addHorizontalRing(center: .zero, y: 6.4 * s, majorR: 2.4 * s, tubeR: 0.11 * s, segments: 28, slot: 3)
        b.addHorizontalRing(center: .zero, y: 8.1 * s, majorR: 1.55 * s, tubeR: 0.08 * s, segments: 24, slot: 3)
        // Glowing crystal power core hanging directly beneath the inverted crag apex
        b.addCrystalSpire(center: .zero, yBase: -6.4 * s, height: 2.0 * s, radius: 0.45 * s, slot: 2)

        return try b.build(maxSlot: 3)
    }

    /// Standalone levitating sky-island rock crowned with twin crystal shards (material slots: 0=rock, 1=crystal).
    public static func floatingSkyIslandRock(radius: Double = 2.4, depth: Double = 3.2) throws -> MeshHandle {
        let r = max(0.8, min(radius, 8.0))
        let d = max(1.0, min(depth, 10.0))
        var b = Builder()
        b.addInvertedCrag(center: .zero, yApex: -d, yTop: 0.0, radius: r, sides: 8, seed: 41, slot: 0)
        b.addCrystalSpire(center: SIMD3(0.0, 0.0, 0.0), yBase: -0.05, height: r * 1.35, radius: r * 0.28, slot: 1)
        b.addCrystalSpire(center: SIMD3(r * 0.42, 0.0, -r * 0.24), yBase: -0.05, height: r * 0.88, radius: r * 0.18, slot: 1)
        return try b.build(maxSlot: 1)
    }
}
