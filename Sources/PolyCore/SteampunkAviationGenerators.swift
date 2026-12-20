import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.0 Grand Aviation & Palace Atelier Generators
// Watertight, manifold Montgolfier Hot-Air Balloon & Versailles Crystal Chandelier
// ============================================================================

public enum SteampunkAviationGenerators {

    /// Generates a watertight, manifold 3-slot Montgolfier / Cappadocia Grand Hot-Air Balloon resting on gondola base Y = 0.
    /// - Slot 0: Sculpted 16-gore scalloped silk balloon envelope with authentic inflated vertical lobe ribs (engineered for backlit SSS!).
    /// - Slot 1: Woven wicker passenger basket, suspension cables, brass burner ring & decorative equatorial trim band.
    /// - Slot 2: Blazing propane burner flame jet illuminating the balloon throat from below!
    public static func hotAirBalloon(
        envelopeRadius: Double = 2.4,
        height: Double = 7.4,
        segments: Int = 48
    ) throws -> MeshHandle {
        let R = max(0.8, min(envelopeRadius, 12.0))
        let H = max(2.6, min(height, 36.0))
        let segs = max(24, min(segments, 64))
        let goreCount = 16

        var mb = SmoothMeshBuilder()

        // 1. Slot 1: Woven Wicker Gondola Basket resting on Y = 0 + Leather Rim Cushion + 4 Suspension Cables!
        let basketH = H * 0.14
        let basketW = R * 0.44
        let throatY = H * 0.255
        let throatR = R * 0.28
        mb.appendBox(center: SIMD3(0.0, basketH * 0.5, 0.0), size: SIMD3(basketW, basketH, basketW), slot: 1)
        mb.appendBox(center: SIMD3(0.0, basketH + 0.03, 0.0), size: SIMD3(basketW * 1.08, 0.07, basketW * 1.08), slot: 1)

        // 4 Suspension Cables connecting basket corners to balloon throat collar!
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let pBot = SIMD3(sx * basketW * 0.44, basketH, sz * basketW * 0.44)
                let pTop = SIMD3(sx * throatR * 0.72, throatY + 0.06, sz * throatR * 0.72)
                mb.appendCylinder(p0: pBot, p1: pTop, r0: R * 0.014, r1: R * 0.014, sides: 8, slot: 1)
            }
        }
        // Brass Burner Ring & Blazing Propane Flame Jet (Slots 1 & 2)
        let burnerY = basketH + (throatY - basketH) * 0.52
        mb.appendCylinder(p0: SIMD3(0.0, burnerY - 0.04, 0.0), p1: SIMD3(0.0, burnerY + 0.04, 0.0), r0: basketW * 0.34, r1: basketW * 0.34, sides: 16, slot: 1)
        mb.appendCylinder(p0: SIMD3(0.0, burnerY + 0.03, 0.0), p1: SIMD3(0.0, throatY + H * 0.08, 0.0), r0: throatR * 0.52, r1: throatR * 0.22, sides: 16, slot: 2)

        // 2. Slot 0 & Slot 1: Sculpted 16-Gore Scalloped Teardrop Silk Envelope (Y = throatY .. H)!
        let envH = H - throatY
        let ySteps = 22
        let botPole = UInt32(mb.positions.count); mb.positions.append(SIMD3(0.0, throatY, 0.0))
        let envStart = UInt32(mb.positions.count)
        for yi in 0..<ySteps {
            let t = Double(yi) / Double(ySteps - 1) // 0 = throat, 1 = crown
            let y = throatY + t * envH
            // Classic hot-air balloon teardrop curve: narrow throat (0.28R) -> conical lower skirt -> round spherical crown (R at t=0.62) -> dome top!
            let baseR: Double
            if t < 0.60 {
                let u = t / 0.60
                baseR = R * (0.28 + 0.72 * pow(sin(u * .pi * 0.5), 0.78))
            } else {
                let u = (t - 0.60) / 0.40
                baseR = max(R * 0.04, R * cos(u * .pi * 0.49))
            }
            // Authentic inflated scalloped gore puffs around azimuth!
            let goreAmp = 0.052 * sin(t * .pi)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                let lobe = abs(sin(a * Double(goreCount) * 0.5))
                let rFinal = baseR * (1.0 + goreAmp * lobe)
                mb.positions.append(SIMD3(rFinal * cos(a), y, rFinal * sin(a)))
            }
        }
        let topPole = UInt32(mb.positions.count); mb.positions.append(SIMD3(0.0, H, 0.0))

        // Throat cap
        for s in 0..<segs {
            let sn = (s + 1) % segs
            mb.faceCounts.append(3)
            mb.faceIndices.append(contentsOf: [botPole, envStart + UInt32(s), envStart + UInt32(sn)])
            mb.cornerUVs.append(contentsOf: [SIMD2(0.5, 0), SIMD2(0, 0), SIMD2(1, 0)])
            mb.faceSlots.append(1); mb.faceSmooth.append(false)
        }
        // Envelope lofted quads (with decorative Slot 1 equatorial silk/gold accent band around mid-belly!)
        for yi in 0..<(ySteps - 1) {
            let r0 = envStart + UInt32(yi * segs)
            let r1 = envStart + UInt32((yi + 1) * segs)
            let v0 = Float(yi) / Float(ySteps - 1), v1 = Float(yi + 1) / Float(ySteps - 1)
            let bandSlot: UInt32 = (yi == 0 || yi == 10 || yi == 11) ? 1 : 0
            for s in 0..<segs {
                let sn = (s + 1) % segs
                let u0 = Float(s) / Float(segs), u1 = Float(s + 1) / Float(segs)
                mb.faceCounts.append(4)
                mb.faceIndices.append(contentsOf: [r0 + UInt32(s), r1 + UInt32(s), r1 + UInt32(sn), r0 + UInt32(sn)])
                mb.cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                mb.faceSlots.append(bandSlot); mb.faceSmooth.append(true)
            }
        }
        // Crown cap
        let lastEnv = envStart + UInt32((ySteps - 1) * segs)
        for s in 0..<segs {
            let sn = (s + 1) % segs
            mb.faceCounts.append(3)
            mb.faceIndices.append(contentsOf: [topPole, lastEnv + UInt32(sn), lastEnv + UInt32(s)])
            mb.cornerUVs.append(contentsOf: [SIMD2(0.5, 1), SIMD2(1, 1), SIMD2(0, 1)])
            mb.faceSlots.append(0); mb.faceSmooth.append(true)
        }

        return try mb.build()
    }

    /// Generates a watertight, manifold 3-slot Versailles Grand Ballroom Crystal & Brass Chandelier (bottom finial at Y = 0, ceiling canopy at Y = height).
    /// - Slot 0: Turned gilt-brass central column, curved candle arms, bobeches & suspension stem.
    /// - Slot 1: Faceted spectral-dispersion lead crystal prism drops & bottom teardrop finial.
    /// - Slot 2: Warm glowing taper candle flames!
    public static func ornateChandelier(
        radius: Double = 1.15,
        height: Double = 1.65,
        arms: Int = 8,
        segments: Int = 20
    ) throws -> MeshHandle {
        let R = max(0.35, min(radius, 4.0))
        let H = max(0.55, min(height, 6.0))
        let nArms = max(4, min(arms, 16))
        let segs = max(12, min(segments, 32))

        var mb = SmoothMeshBuilder()

        // 1. Slot 1: Faceted Crystal Finial Orb at bottom (Y = 0 .. H*0.14)
        mb.appendCylinder(p0: SIMD3(0, 0.0, 0), p1: SIMD3(0, H * 0.08, 0), r0: 0.01, r1: R * 0.11, sides: 10, slot: 1)
        mb.appendCylinder(p0: SIMD3(0, H * 0.08, 0), p1: SIMD3(0, H * 0.16, 0), r0: R * 0.11, r1: R * 0.04, sides: 10, slot: 1)

        // 2. Slot 0: Turned Gilt-Brass Central Hub, Baluster Column, Suspension Rod & Ceiling Canopy (Y = H*0.15 .. H)
        mb.appendCylinder(p0: SIMD3(0, H * 0.15, 0), p1: SIMD3(0, H * 0.28, 0), r0: R * 0.12, r1: R * 0.19, sides: segs, slot: 0)
        mb.appendCylinder(p0: SIMD3(0, H * 0.28, 0), p1: SIMD3(0, H * 0.48, 0), r0: R * 0.19, r1: R * 0.09, sides: segs, slot: 0)
        mb.appendCylinder(p0: SIMD3(0, H * 0.48, 0), p1: SIMD3(0, H * 0.62, 0), r0: R * 0.14, r1: R * 0.07, sides: segs, slot: 0)
        mb.appendCylinder(p0: SIMD3(0, H * 0.60, 0), p1: SIMD3(0, H * 0.94, 0), r0: R * 0.032, r1: R * 0.032, sides: 12, slot: 0)
        mb.appendCylinder(p0: SIMD3(0, H * 0.93, 0), p1: SIMD3(0, H, 0), r0: R * 0.08, r1: R * 0.22, sides: segs, slot: 0)

        // 3. Swept Brass Candle Arms, Crystal Prism Drops & Glowing Taper Flames!
        let armHubY = H * 0.28
        let cupY = H * 0.44
        for ai in 0..<nArms {
            let ang = (Double(ai) / Double(nArms)) * 2.0 * .pi
            let dir = SIMD3<Double>(cos(ang), 0.0, sin(ang))
            // Curved 3-segment swept brass arm
            let p0 = dir * (R * 0.16) + SIMD3(0, armHubY, 0)
            let p1 = dir * (R * 0.56) + SIMD3(0, armHubY - H * 0.06, 0)
            let p2 = dir * (R * 0.92) + SIMD3(0, cupY - H * 0.05, 0)
            let p3 = dir * (R * 0.94) + SIMD3(0, cupY, 0)
            mb.appendCylinder(p0: p0, p1: p1, r0: R * 0.028, r1: R * 0.024, sides: 10, slot: 0)
            mb.appendCylinder(p0: p1, p1: p2, r0: R * 0.024, r1: R * 0.022, sides: 10, slot: 0)
            mb.appendCylinder(p0: p2, p1: p3, r0: R * 0.022, r1: R * 0.026, sides: 10, slot: 0)
            // Brass bobeche saucer + candle sleeve
            mb.appendCylinder(p0: p3 - SIMD3(0, 0.02, 0), p1: p3 + SIMD3(0, 0.02, 0), r0: R * 0.075, r1: R * 0.105, sides: 14, slot: 0)
            mb.appendCylinder(p0: p3 + SIMD3(0, 0.02, 0), p1: p3 + SIMD3(0, H * 0.14, 0), r0: R * 0.032, r1: R * 0.028, sides: 12, slot: 0)
            // Glowing Candle Flame (Slot 2)
            mb.appendCylinder(p0: p3 + SIMD3(0, H * 0.14, 0), p1: p3 + SIMD3(0, H * 0.21, 0), r0: R * 0.024, r1: 0.004, sides: 10, slot: 2)
            // Faceted Crystal Prism Drop hanging below every bobeche (Slot 1)
            mb.appendCylinder(p0: p3 - SIMD3(0, H * 0.14, 0), p1: p3 - SIMD3(0, H * 0.07, 0), r0: 0.006, r1: R * 0.042, sides: 8, slot: 1)
            mb.appendCylinder(p0: p3 - SIMD3(0, H * 0.07, 0), p1: p3 - SIMD3(0, 0.02, 0), r0: R * 0.042, r1: 0.008, sides: 8, slot: 1)
        }

        return try mb.build()
    }
}
