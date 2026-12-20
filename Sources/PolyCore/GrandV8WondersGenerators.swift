import Foundation
import simd

/// V8.0 Grand Milestone Monumental & Fantasy Generators (240 Native MCP Tools · 60 Built-In 3D Metal Shaders · 18 HDRI Domes!)
/// - `grandColosseumArena`: Multi-tier Roman Flavian Amphitheatre curved travertine colonnade with 3 stacked arched arcade stories, attic parapet, tiered seating & glowing arena braziers.
/// - `floatingCrystalCitadel`: Levitating fantasy sky-island crystal fortress perched atop a faceted floating crag with marble rotunda sanctuaries, soaring prismatic crystal spires & glowing energy halo rings.
/// - `floatingSkyIslandRock`: Standalone watertight faceted levitating rock island crowned with glowing crystal shards for `scene_create_floating_islands`.
public enum GrandV8WondersGenerators {

    private typealias Builder = ProceduralMeshBuilder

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
