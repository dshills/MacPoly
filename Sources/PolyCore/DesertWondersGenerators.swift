import Foundation
import simd

/// V7.7 Nabataean Rock-Cut Architecture & Silk-Road Desert Generators
/// - `petraTreasuryFacade`: Iconic Al-Khazneh Petra rose-red rock-cut Treasury with lower 6-column portico, triangular pediment, broken upper pediment & central circular tholos urn.
/// - `desertCaravanTent`: Royal Bedouin / Silk-Road oasis pavilion tent with scalloped tapestry canopy, timber poles, brass finials & glowing hanging lantern.
public enum DesertWondersGenerators {

    private struct Builder: FaceListMeshBuilder, AxisBoxBuilding, FrustumYBuilding, TubeBuilding {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []
    }

    // MARK: - 1. Petra Al-Khazneh Treasury Facade (3 material slots: 0=rose Petra sandstone, 1=carved frieze/capitals, 2=glowing sanctuary portal)

    public static func petraTreasuryFacade(width: Double = 11.4, height: Double = 11.8) throws -> MeshHandle {
        let W = max(6.0, min(26.0, width))
        let H = max(6.0, min(26.0, height))
        let cliffD = W * 0.36
        var b = Builder()

        // Towering cliff backdrop rock face into which the Treasury is carved (slot 0)
        b.addBox(center: SIMD3(0, H * 0.56, -cliffD * 0.65), size: SIMD3(W * 1.48, H * 1.12, cliffD), slot: 0)
        // Stepped Nabataean entrance podium & grand central stairway (slot 0 + slot 1)
        let podH = H * 0.08
        b.addBox(center: SIMD3(0, podH * 0.5, cliffD * 0.08), size: SIMD3(W * 1.04, podH, cliffD * 0.72), slot: 0)
        for s in 0..<4 {
            let sh = podH * (Double(s + 1) / 4.0)
            b.addBox(center: SIMD3(0, sh * 0.5, cliffD * (0.56 - Double(s) * 0.06)), size: SIMD3(W * 0.34, sh, cliffD * 0.08), slot: 1)
        }

        // Lower Order: 6 Towering Corinthian Columns supporting Entablature & Central Triangular Pediment!
        let lowerH = H * 0.42
        let entabY = podH + lowerH
        let colXs: [Double] = [-0.44, -0.26, -0.13, 0.13, 0.26, 0.44].map { $0 * W }
        let colZ = cliffD * 0.22
        for cx in colXs {
            b.addBox(center: SIMD3(cx, podH + H * 0.018, colZ), size: SIMD3(W * 0.075, H * 0.036, W * 0.075), slot: 1)
            b.addFrustumY(centerBottom: SIMD3(cx, podH + H * 0.036, colZ), rBottom: W * 0.032, rTop: W * 0.026, height: lowerH - H * 0.072, sides: 12, slot: 0)
            // Carved Corinthian capital (slot 1)
            b.addFrustumY(centerBottom: SIMD3(cx, entabY - H * 0.036, colZ), rBottom: W * 0.026, rTop: W * 0.044, height: H * 0.036, sides: 10, slot: 1)
        }

        // Shadowy Carved Sanctuary Chamber Portal glowing softly from inside (slot 2) + carved door frame (slot 1)
        b.addBox(center: SIMD3(0, podH + lowerH * 0.38, -cliffD * 0.08), size: SIMD3(W * 0.16, lowerH * 0.72, 0.26), slot: 2)
        b.addBox(center: SIMD3(0, podH + lowerH * 0.78, -cliffD * 0.04), size: SIMD3(W * 0.22, H * 0.035, 0.34), slot: 1)

        // Lower Horizontal Frieze Entablature & Cornice (slot 1 + slot 0)
        b.addBox(center: SIMD3(0, entabY + H * 0.028, colZ * 0.5), size: SIMD3(W * 1.04, H * 0.056, cliffD * 0.56), slot: 1)

        // Iconic Central Triangular Pediment over the inner 4 columns (stepped raking cornice, slot 1)
        let pedBaseY = entabY + H * 0.056
        let pedH = H * 0.095
        for step in 0..<5 {
            let f = Double(step) / 5.0
            let wStep = W * 0.60 * (1.0 - f * 0.86)
            b.addBox(center: SIMD3(0, pedBaseY + (Double(step) + 0.5) / 5.0 * pedH, colZ * 0.65), size: SIMD3(wStep, pedH / 5.0 * 1.05, cliffD * 0.44), slot: step == 4 ? 1 : 0)
        }

        // Upper Order: Iconic Broken Pediment Wings flanking the Circular Central Tholos Rotunda & Conical Urn Finial!
        let upperBaseY = pedBaseY + pedH * 0.35
        let upperH = H * 0.30
        let tholosTopY = upperBaseY + upperH

        // Left & Right Broken Pediment Pavilions (each with 2 columns + angled raking wing roof!)
        for sx in [-1.0, 1.0] {
            for ox in [0.28, 0.43] {
                let ux = sx * ox * W
                b.addFrustumY(centerBottom: SIMD3(ux, upperBaseY, colZ * 0.92), rBottom: W * 0.025, rTop: W * 0.021, height: upperH * 0.84, sides: 10, slot: 0)
                b.addFrustumY(centerBottom: SIMD3(ux, upperBaseY + upperH * 0.84, colZ * 0.92), rBottom: W * 0.021, rTop: W * 0.034, height: upperH * 0.14, sides: 8, slot: 1)
            }
            // Broken pediment cornice block & angled pinnacle wing
            b.addBox(center: SIMD3(sx * W * 0.36, tholosTopY + H * 0.015, colZ * 0.65), size: SIMD3(W * 0.24, H * 0.042, cliffD * 0.46), slot: 1)
            b.addBox(center: SIMD3(sx * W * 0.42, tholosTopY + H * 0.055, colZ * 0.65), size: SIMD3(W * 0.12, H * 0.045, cliffD * 0.38), slot: 0)
        }

        // Central Circular Tholos Pavilion Rotunda (drum + 6 engaged columns + conical roof + famed Petra Treasury Urn!)
        let tholosR = W * 0.145
        b.addFrustumY(centerBottom: SIMD3(0, upperBaseY, colZ * 0.55), rBottom: tholosR, rTop: tholosR, height: upperH, sides: 16, slot: 0)
        for k in 0..<6 {
            let a = (Double(k) / 5.0 - 0.5) * .pi * 0.95
            let cx = sin(a) * (tholosR * 1.08)
            let cz = colZ * 0.55 + cos(a) * (tholosR * 1.08)
            b.addFrustumY(centerBottom: SIMD3(cx, upperBaseY, cz), rBottom: W * 0.020, rTop: W * 0.017, height: upperH * 0.92, sides: 8, slot: 1)
        }
        // Conical Tholos Roof + Carved Stone Treasury Urn Finial!
        b.addFrustumY(centerBottom: SIMD3(0, tholosTopY, colZ * 0.55), rBottom: tholosR * 1.24, rTop: tholosR * 0.16, height: H * 0.11, sides: 16, slot: 1)
        let urnBaseY = tholosTopY + H * 0.11
        b.addFrustumY(centerBottom: SIMD3(0, urnBaseY, colZ * 0.55), rBottom: tholosR * 0.14, rTop: tholosR * 0.32, height: H * 0.036, sides: 12, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, urnBaseY + H * 0.036, colZ * 0.55), rBottom: tholosR * 0.32, rTop: tholosR * 0.10, height: H * 0.040, sides: 12, slot: 1)

        return try b.build()
    }

    // MARK: - 2. Silk-Road Oasis Caravan Pavilion Tent (3 material slots: 0=woven tapestry canopy, 1=cedar poles & brass finials, 2=glowing oasis lantern)

    public static func desertCaravanTent(width: Double = 4.6, height: Double = 3.2) throws -> MeshHandle {
        let W = max(2.2, min(10.0, width))
        let H = max(1.8, min(6.5, height))
        let D = W * 0.78
        let eaveY = H * 0.62
        var b = Builder()

        // Plush woven desert carpet floor mat (slot 0)
        b.addBox(center: SIMD3(0, 0.04, 0), size: SIMD3(W * 0.96, 0.08, D * 0.94), slot: 0)

        // 4 Corner Cedar Pavilion Poles + Central Tall Ridge Mast with Brass Finial Orbs (slot 1)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let px = sx * W * 0.46
                let pz = sz * D * 0.46
                b.addFrustumY(centerBottom: SIMD3(px, 0, pz), rBottom: 0.055, rTop: 0.045, height: eaveY + 0.22, sides: 8, slot: 1)
                b.addFrustumY(centerBottom: SIMD3(px, eaveY + 0.22, pz), rBottom: 0.075, rTop: 0.015, height: 0.18, sides: 8, slot: 1)
            }
        }
        // Central mast & summit brass crescent/finial
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), rBottom: 0.07, rTop: 0.05, height: H + 0.26, sides: 10, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, H + 0.26, 0), rBottom: 0.10, rTop: 0.018, height: 0.24, sides: 10, slot: 1)

        // Sweeping Pagoda-Curved Scalloped Canopy Roof built in 4 graceful stepped tiers (slot 0)
        for t in 0..<4 {
            let f0 = Double(t) / 4.0
            let f1 = Double(t + 1) / 4.0
            let r0 = W * 0.74 * (1.0 - 0.88 * pow(f0, 0.82))
            let r1 = max(0.06, W * 0.74 * (1.0 - 0.88 * pow(f1, 0.82)))
            let y0 = eaveY + (H - eaveY) * f0
            let y1 = eaveY + (H - eaveY) * f1
            b.addFrustumY(centerBottom: SIMD3(0, y0, 0), rBottom: r0, rTop: r1, height: y1 - y0, sides: 8, slot: 0)
        }

        // Back & Side Draped Curtain Panels leaving front (+Z) open for glowing interior lantern (slot 0)
        b.addBox(center: SIMD3(0, eaveY * 0.5, -D * 0.45), size: SIMD3(W * 0.90, eaveY, 0.06), slot: 0)
        b.addBox(center: SIMD3(-W * 0.45, eaveY * 0.5, -D * 0.10), size: SIMD3(0.06, eaveY, D * 0.68), slot: 0)
        b.addBox(center: SIMD3( W * 0.45, eaveY * 0.5, -D * 0.10), size: SIMD3(0.06, eaveY, D * 0.68), slot: 0)

        // Glowing Suspended Oasis Brass Lantern hanging inside the front archway! (slot 1 + slot 2)
        b.addTube(from: SIMD3(0, eaveY + 0.25, D * 0.18), to: SIMD3(0, eaveY - 0.28, D * 0.18), rA: 0.015, rB: 0.015, sides: 5, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, eaveY - 0.54, D * 0.18), rBottom: 0.16, rTop: 0.18, height: 0.28, sides: 8, slot: 2)
        b.addFrustumY(centerBottom: SIMD3(0, eaveY - 0.26, D * 0.18), rBottom: 0.20, rTop: 0.04, height: 0.12, sides: 8, slot: 1)

        return try b.build()
    }
}
