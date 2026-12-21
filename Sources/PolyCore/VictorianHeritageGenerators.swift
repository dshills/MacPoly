import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.5 Victorian Heritage & Grand Transit Generators
// Watertight, manifold Gothic Grand Clock Tower & 1920s Heritage Streetcar
// ============================================================================

public enum VictorianHeritageGenerators {

    /// Generates a watertight, manifold 3-slot Big Ben / Elizabethan Gothic Grand Clock Tower resting on Y = 0.
    /// - Slot 0: Stepped stone plinth, buttressed masonry shaft, overhanging clock gallery, belfry & soaring pyramidal spire with 4 corner pinnacles.
    /// - Slot 1: 4 gilded-bronze circular clock bezels, 12 raised radial hour markers, sculpted 10:10 clock hands on all 4 faces & golden spire finial.
    /// - Slot 2: 4 luminous backlit frosted-opal clock dials glowing behind the bronze hands.
    public static func clockTower(
        width: Double = 4.2,
        height: Double = 22.0
    ) throws -> MeshHandle {
        let W = max(1.6, min(width, 16.0))
        let H = max(6.0, min(height, 60.0))

        var mb = SmoothMeshBuilder()

        func appendPyramid(baseCenter: SIMD3<Double>, baseW: Double, topW: Double, height h: Double, slot: UInt32) {
            let hb = baseW * 0.5, ht = max(0.015, topW * 0.5)
            let b = UInt32(mb.positions.count)
            let pts: [SIMD3<Double>] = [
                baseCenter + SIMD3(-hb, 0, -hb), baseCenter + SIMD3( hb, 0, -hb),
                baseCenter + SIMD3( hb, 0,  hb), baseCenter + SIMD3(-hb, 0,  hb),
                baseCenter + SIMD3(-ht, h, -ht), baseCenter + SIMD3( ht, h, -ht),
                baseCenter + SIMD3( ht, h,  ht), baseCenter + SIMD3(-ht, h,  ht)
            ]
            mb.positions.append(contentsOf: pts)
            let quads: [[UInt32]] = [
                [b+0, b+1, b+2, b+3], // bottom
                [b+4, b+7, b+6, b+5], // top
                [b+0, b+4, b+5, b+1],
                [b+1, b+5, b+6, b+2],
                [b+2, b+6, b+7, b+3],
                [b+3, b+7, b+4, b+0]
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                mb.faceCounts.append(4); mb.faceIndices.append(contentsOf: q)
                mb.cornerUVs.append(contentsOf: uvs); mb.faceSlots.append(slot); mb.faceSmooth.append(false)
            }
        }

        // Proportions
        let plinthH = H * 0.08
        let shaftTopY = H * 0.56
        let clockH = H * 0.18
        let clockTopY = shaftTopY + clockH
        let belfryH = H * 0.09
        let belfryTopY = clockTopY + belfryH
        let spireH = H * 0.145

        // --- Slot 0: Stepped Plinth, Buttressed Masonry Shaft, Clock Stage, Belfry & Gothic Spire ---
        mb.appendBox(center: SIMD3(0, plinthH * 0.5, 0), size: SIMD3(W * 1.14, plinthH, W * 1.14), slot: 0)
        // Main square tower shaft
        let shaftH = shaftTopY - plinthH
        mb.appendBox(center: SIMD3(0, plinthH + shaftH * 0.5, 0), size: SIMD3(W, shaftH, W), slot: 0)
        // 4 Corner Gothic buttress piers & vertical recessed panel ribs
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                mb.appendBox(center: SIMD3(sx * W * 0.48, plinthH + shaftH * 0.5, sz * W * 0.48), size: SIMD3(W * 0.18, shaftH + 0.06, W * 0.18), slot: 0)
            }
        }
        // Horizontal stone stringcourses dividing the shaft
        for frac in [0.22, 0.40, 0.55] {
            mb.appendBox(center: SIMD3(0, H * frac, 0), size: SIMD3(W * 1.08, H * 0.016, W * 1.08), slot: 0)
        }
        // Overhanging Clock Chamber Stage
        let clockW = W * 1.10
        mb.appendBox(center: SIMD3(0, shaftTopY + clockH * 0.5, 0), size: SIMD3(clockW, clockH, clockW), slot: 0)
        // Gilded cornice band above & below clock chamber (Slot 1)
        mb.appendBox(center: SIMD3(0, shaftTopY + 0.04, 0), size: SIMD3(clockW * 1.07, H * 0.015, clockW * 1.07), slot: 1)
        mb.appendBox(center: SIMD3(0, clockTopY, 0), size: SIMD3(clockW * 1.09, H * 0.018, clockW * 1.09), slot: 1)

        // Belfry Lantern Stage with 4 corner pinnacles
        let belfryW = W * 0.84
        mb.appendBox(center: SIMD3(0, clockTopY + belfryH * 0.5, 0), size: SIMD3(belfryW, belfryH, belfryW), slot: 0)
        // 4 Gothic corner pinnacle turrets rising around the belfry
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let px = sx * clockW * 0.48
                let pz = sz * clockW * 0.48
                mb.appendBox(center: SIMD3(px, clockTopY + belfryH * 0.42, pz), size: SIMD3(W * 0.16, belfryH * 0.84, W * 0.16), slot: 0)
                appendPyramid(baseCenter: SIMD3(px, clockTopY + belfryH * 0.84, pz), baseW: W * 0.18, topW: 0.02, height: belfryH * 0.95, slot: 1)
            }
        }
        // Soaring 2-Tier Stepped Gothic Pyramidal Roof Spire (Slot 0)
        appendPyramid(baseCenter: SIMD3(0, belfryTopY, 0), baseW: belfryW * 1.08, topW: belfryW * 0.42, height: spireH * 0.48, slot: 0)
        appendPyramid(baseCenter: SIMD3(0, belfryTopY + spireH * 0.48, 0), baseW: belfryW * 0.46, topW: 0.04, height: spireH * 0.52, slot: 0)
        // Golden Spire Finial Pole & Orb (Slot 1)
        let spireTipY = belfryTopY + spireH
        mb.appendCylinder(p0: SIMD3(0, spireTipY - 0.1, 0), p1: SIMD3(0, H, 0), r0: W * 0.028, r1: W * 0.008, sides: 10, slot: 1)
        mb.appendCylinder(p0: SIMD3(0, spireTipY + (H - spireTipY) * 0.35, 0), p1: SIMD3(0, spireTipY + (H - spireTipY) * 0.52, 0), r0: W * 0.065, r1: W * 0.065, sides: 12, slot: 1)

        // --- Slot 1 & 2: 4 Cardinal Illuminated Clock Faces, Bronze Bezels, Hour Markers & 10:10 Hands ---
        let dialY = shaftTopY + clockH * 0.50
        let dialR = min(clockW * 0.36, clockH * 0.40)
        let faceDist = clockW * 0.50

        let cardinals: [(SIMD3<Double>, SIMD3<Double>)] = [
            (SIMD3(0, 0,  1), SIMD3( 1, 0, 0)), // +Z front
            (SIMD3(0, 0, -1), SIMD3(-1, 0, 0)), // -Z back
            (SIMD3( 1, 0, 0), SIMD3(0, 0, -1)), // +X right
            (SIMD3(-1, 0, 0), SIMD3(0, 0,  1))  // -X left
        ]
        for (nrm, rightAxis) in cardinals {
            let cCenter = SIMD3(0, dialY, 0) + nrm * faceDist
            // Outer Gilded Bronze Bezel Ring (Slot 1)
            mb.appendCylinder(p0: cCenter - nrm * 0.02, p1: cCenter + nrm * 0.07, r0: dialR * 1.12, r1: dialR * 1.09, sides: 28, slot: 1)
            // Luminous Backlit Frosted-Opal Clock Dial (Slot 2)
            mb.appendCylinder(p0: cCenter + nrm * 0.03, p1: cCenter + nrm * 0.09, r0: dialR * 0.96, r1: dialR * 0.96, sides: 28, slot: 2)
            // 12 Raised Radial Bronze Hour Markers (Slot 1)
            for hr in 0..<12 {
                let ang = Double(hr) * (2.0 * .pi / 12.0)
                let dir = rightAxis * sin(ang) + SIMD3(0, cos(ang), 0)
                let pIn = cCenter + nrm * 0.11 + dir * (dialR * 0.72)
                let pOut = cCenter + nrm * 0.11 + dir * (dialR * 0.90)
                let rad = (hr % 3 == 0) ? (dialR * 0.042) : (dialR * 0.026)
                mb.appendCylinder(p0: pIn, p1: pOut, r0: rad, r1: rad, sides: 8, slot: 1)
            }
            // Iconic 10:10 Sculpted Bronze Clock Hands & Center Boss (Slot 1)
            let handBase = cCenter + nrm * 0.135
            mb.appendCylinder(p0: cCenter + nrm * 0.08, p1: handBase + nrm * 0.04, r0: dialR * 0.09, r1: dialR * 0.06, sides: 12, slot: 1)
            // Hour hand (~10 o'clock = -60°)
            let hrAng = -60.0 * (.pi / 180.0)
            let hrDir = rightAxis * sin(hrAng) + SIMD3(0, cos(hrAng), 0)
            mb.appendCylinder(p0: handBase, p1: handBase + hrDir * (dialR * 0.56), r0: dialR * 0.045, r1: dialR * 0.015, sides: 8, slot: 1)
            // Minute hand (~2 o'clock = +60°)
            let minAng = 60.0 * (.pi / 180.0)
            let minDir = rightAxis * sin(minAng) + SIMD3(0, cos(minAng), 0)
            mb.appendCylinder(p0: handBase + nrm * 0.018, p1: handBase + nrm * 0.018 + minDir * (dialR * 0.80), r0: dialR * 0.032, r1: dialR * 0.010, sides: 8, slot: 1)
        }

        return try mb.build()
    }

    /// Generates a watertight, manifold 3-slot 1920s Heritage Electric Streetcar / Tram resting on rail wheels at Y = 0, facing +Z.
    /// - Slot 0: Painted lower body apron, rounded end vestibules, clerestory roof, trolley pantograph pole, cowcatcher & steel bogie wheels.
    /// - Slot 1: Teak window mullions, corner stanchions & polished brass handrails.
    /// - Slot 2: Warm glowing vintage Edison cabin windows & blazing bow/stern cyclops headlamps.
    public static func vintageStreetcar(
        length: Double = 7.6,
        width: Double = 2.25,
        height: Double = 3.25
    ) throws -> MeshHandle {
        let L = max(3.5, min(length, 18.0))
        let W = max(1.4, min(width, 4.5))
        let H = max(2.2, min(height, 6.0))

        var mb = SmoothMeshBuilder()

        let wheelR = 0.34
        let floorY = wheelR * 2.05
        let beltY = floorY + H * 0.28
        let eaveY = floorY + H * 0.62
        let roofTopY = floorY + H * 0.72
        let clereTopY = H

        // --- Slot 0: Steel Bogie Undercarriage, 4 Flanged Rail Wheels, Painted Apron & Clerestory Roof ---
        // Chassis underframe
        mb.appendBox(center: SIMD3(0, floorY - 0.14, 0), size: SIMD3(W * 0.86, 0.28, L * 0.90), slot: 0)
        // Twin bogie side frames & 4 steel axles/wheels resting cleanly at Y = 0
        let bogieZs = [-L * 0.28, -L * 0.16, L * 0.16, L * 0.28]
        for wz in bogieZs {
            mb.appendCylinder(p0: SIMD3(-W * 0.44, wheelR, wz), p1: SIMD3(W * 0.44, wheelR, wz), r0: 0.05, r1: 0.05, sides: 10, slot: 0)
            for sx in [-1.0, 1.0] {
                mb.appendCylinder(p0: SIMD3(sx * W * 0.38 - 0.05, wheelR, wz), p1: SIMD3(sx * W * 0.38 + 0.05, wheelR, wz), r0: wheelR, r1: wheelR, sides: 20, slot: 0)
            }
        }
        // Heavy curved front & rear bumper fenders + iron cowcatcher grilles
        for sz in [-1.0, 1.0] {
            mb.appendBox(center: SIMD3(0, floorY - 0.10, sz * (L * 0.49)), size: SIMD3(W * 0.96, 0.16, 0.22), slot: 0)
            mb.appendBox(center: SIMD3(0, wheelR * 0.55, sz * (L * 0.46)), size: SIMD3(W * 0.82, 0.10, 0.42), slot: 0)
        }
        // Painted lower body skirt apron (between floor and window beltline)
        let apronH = beltY - floorY
        mb.appendBox(center: SIMD3(0, floorY + apronH * 0.5, 0), size: SIMD3(W, apronH, L * 0.94), slot: 0)
        // Gold/Brass beltline trim rail (Slot 1)
        mb.appendBox(center: SIMD3(0, beltY + 0.03, 0), size: SIMD3(W * 1.03, 0.06, L * 0.96), slot: 1)

        // Glowing Vintage Edison Interior Saloon Window Box (Slot 2) recessed slightly inside mullions!
        let winH = eaveY - beltY
        mb.appendBox(center: SIMD3(0, beltY + winH * 0.5, 0), size: SIMD3(W * 0.92, winH, L * 0.88), slot: 2)

        // Teak/Brass Window Mullions, Corner Pillars & Upper Transom Fascia (Slot 1)
        let winBays = 6
        for i in 0...winBays {
            let wz = -L * 0.44 + (Double(i) / Double(winBays)) * (L * 0.88)
            for sx in [-1.0, 1.0] {
                mb.appendBox(center: SIMD3(sx * W * 0.485, beltY + winH * 0.5, wz), size: SIMD3(0.08, winH + 0.04, 0.11), slot: 1)
            }
        }
        // Front & rear motorman windshield mullions
        for sz in [-1.0, 1.0] {
            for sx in [-0.34, 0.0, 0.34] {
                mb.appendBox(center: SIMD3(sx * W, beltY + winH * 0.5, sz * L * 0.455), size: SIMD3(0.09, winH + 0.04, 0.08), slot: 1)
            }
            // Brass entry grab rails
            for sx in [-1.0, 1.0] {
                mb.appendCylinder(p0: SIMD3(sx * W * 0.52, floorY, sz * L * 0.42), p1: SIMD3(sx * W * 0.52, beltY + winH * 0.45, sz * L * 0.42), r0: 0.018, r1: 0.018, sides: 8, slot: 1)
            }
        }
        // Upper window header fascia
        mb.appendBox(center: SIMD3(0, eaveY + 0.05, 0), size: SIMD3(W * 1.03, 0.12, L * 0.96), slot: 1)

        // Arched Main Overhanging Roof + Raised Clerestory Monitor Roof (Slot 0)
        mb.appendBox(center: SIMD3(0, (eaveY + roofTopY) * 0.5, 0), size: SIMD3(W * 1.08, roofTopY - eaveY, L * 1.02), slot: 0)
        // Raised clerestory monitor with glowing clerestory transom strip (Slot 2) + cap roof (Slot 0)
        let clereH = clereTopY - roofTopY
        mb.appendBox(center: SIMD3(0, roofTopY + clereH * 0.35, 0), size: SIMD3(W * 0.64, clereH * 0.55, L * 0.78), slot: 2)
        mb.appendBox(center: SIMD3(0, clereTopY - clereH * 0.18, 0), size: SIMD3(W * 0.74, clereH * 0.36, L * 0.84), slot: 0)

        // Overhead Brass Trolley Pole Pantograph reaching diagonally skyward!
        mb.appendBox(center: SIMD3(0, clereTopY + 0.06, -L * 0.06), size: SIMD3(0.32, 0.12, 0.44), slot: 1)
        let poleStart = SIMD3(0, clereTopY + 0.12, -L * 0.06)
        let poleTip = SIMD3(0, clereTopY + 1.65, -L * 0.48)
        mb.appendCylinder(p0: poleStart, p1: poleTip, r0: 0.028, r1: 0.018, sides: 10, slot: 1)
        // Brass trolley contact wheel at pole tip
        mb.appendCylinder(p0: poleTip + SIMD3(-0.08, 0, 0), p1: poleTip + SIMD3(0.08, 0, 0), r0: 0.07, r1: 0.07, sides: 12, slot: 1)

        // Blazing Bow & Stern Cyclops Brass Headlamps (Slot 1 housing + Slot 2 glowing lens)
        for sz in [-1.0, 1.0] {
            let hz = sz * (L * 0.48)
            let hy = floorY + apronH * 0.58
            mb.appendCylinder(p0: SIMD3(0, hy, hz - sz * 0.04), p1: SIMD3(0, hy, hz + sz * 0.10), r0: 0.17, r1: 0.21, sides: 18, slot: 1)
            mb.appendCylinder(p0: SIMD3(0, hy, hz + sz * 0.10), p1: SIMD3(0, hy, hz + sz * 0.14), r0: 0.18, r1: 0.17, sides: 18, slot: 2)
        }

        return try mb.build()
    }
}
