import Foundation
import simd
import PolyGeometry

// ============================================================================
// V5.6 Golden-Age Aviation & Art-Nouveau Atelier Generators
// Watertight, manifold 1920s Aerobatic Biplane & Louis Comfort Tiffany Lamp
// ============================================================================

public enum GoldenAgeAtelierGenerators {

    /// Generates a watertight, manifold 3-slot 1920s Barnstormer / Aerobatic Biplane resting on wheels at Y = 0, facing +Z.
    /// - Slot 0: Sculpted tapered fuselage, upper & lower cambered wings, interplane & cabane struts, tail fin, stabilizer & landing gear legs.
    /// - Slot 1: Brushed-aluminum radial engine cowling, 7 radial engine cylinders, 2-blade propeller, spinner cone & rubber landing tires.
    /// - Slot 2: Wingtip navigation lights & glowing warm cockpit/nose beacon.
    public static func vintageBiplane(
        wingSpan: Double = 7.8,
        length: Double = 6.2
    ) throws -> MeshHandle {
        let span = max(2.5, min(wingSpan, 24.0))
        let L = max(2.0, min(length, 20.0))
        let wheelR = L * 0.068
        let fuseY = wheelR * 2.55
        let fuseR = L * 0.088

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, rotZ: Double = 0.0, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let base = UInt32(positions.count)
            let c = cos(rotZ), s = sin(rotZ)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            for p in pts {
                positions.append(center + SIMD3(p.x * c - p.y * s, p.x * s + p.y * c, p.z))
            }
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

        func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, scaleY: Double = 1.0) {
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
                positions.append(p0 + (right * cos(a) + fwd * sin(a) * scaleY) * r0)
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(p1 + (right * cos(a) + fwd * sin(a) * scaleY) * r1)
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

        // --- Slot 0: Sculpted Tapered Fuselage + Tail Empennage ---
        let zNose = L * 0.42
        let zTail = -L * 0.56
        let fuseStations: [(Double, Double)] = [
            (zNose - L * 0.10, fuseR * 1.02),
            (zNose - L * 0.24, fuseR * 1.06),
            (zNose - L * 0.45, fuseR * 0.94),
            (zNose - L * 0.72, fuseR * 0.62),
            (zTail,            fuseR * 0.24)
        ]
        for i in 0..<(fuseStations.count - 1) {
            appendCylinder(
                p0: SIMD3(0, fuseY, fuseStations[i].0),
                p1: SIMD3(0, fuseY, fuseStations[i+1].0),
                r0: fuseStations[i].1, r1: fuseStations[i+1].1, sides: 20, slot: 0
            )
        }
        // Pilot Cockpit Coaming & Windscreen Fairing + Glowing Instrument Dash (Slot 2)
        appendCylinder(p0: SIMD3(0, fuseY + fuseR * 0.88, -L * 0.06), p1: SIMD3(0, fuseY + fuseR * 1.15, -L * 0.14), r0: fuseR * 0.55, r1: fuseR * 0.28, sides: 14, slot: 0)
        appendBox(center: SIMD3(0, fuseY + fuseR * 0.85, L * 0.05), size: SIMD3(fuseR * 0.82, fuseR * 0.35, 0.05), slot: 2)

        // Vertical Tail Fin & Rudder + Horizontal Stabilizer
        let tailZ = zTail + L * 0.09
        appendBox(center: SIMD3(0, fuseY + fuseR * 1.15, tailZ), size: SIMD3(0.08, fuseR * 2.1, L * 0.18), slot: 0)
        appendBox(center: SIMD3(0, fuseY + fuseR * 0.12, tailZ), size: SIMD3(span * 0.34, 0.08, L * 0.16), slot: 0)
        // Rear tail skid touching ground cleanly
        appendCylinder(p0: SIMD3(0, fuseY - fuseR * 0.2, tailZ), p1: SIMD3(0, 0.04, tailZ - 0.15), r0: 0.032, r1: 0.025, sides: 8, slot: 1)

        // --- Twin Stacked Biplane Wings (Upper Parasol + Lower Mainplane) & Interplane Struts ---
        let wingChord = L * 0.21
        let wingThick = L * 0.028
        let lowerWingY = fuseY - fuseR * 0.42
        let upperWingY = fuseY + fuseR * 1.72
        let lowerWingZ = L * 0.10
        let upperWingZ = L * 0.16 // Classic slight forward stagger!

        // Lower & Upper cambered wings with rounded wingtips
        appendBox(center: SIMD3(0, lowerWingY, lowerWingZ), size: SIMD3(span * 0.90, wingThick, wingChord * 0.94), slot: 0)
        appendBox(center: SIMD3(0, upperWingY, upperWingZ), size: SIMD3(span, wingThick, wingChord), slot: 0)
        // Rounded wingtip caps & wingtip navigation beacons (Slot 2)
        for sx in [-1.0, 1.0] {
            appendCylinder(p0: SIMD3(sx * span * 0.50, upperWingY - wingThick * 0.45, upperWingZ), p1: SIMD3(sx * span * 0.50, upperWingY + wingThick * 0.45, upperWingZ), r0: wingChord * 0.48, r1: wingChord * 0.48, sides: 14, slot: 0)
            appendCylinder(p0: SIMD3(sx * span * 0.45, lowerWingY - wingThick * 0.45, lowerWingZ), p1: SIMD3(sx * span * 0.45, lowerWingY + wingThick * 0.45, lowerWingZ), r0: wingChord * 0.44, r1: wingChord * 0.44, sides: 14, slot: 0)
            // Glowing wingtip navigation light pod (Slot 2)
            appendCylinder(p0: SIMD3(sx * (span * 0.50 + wingChord * 0.44), upperWingY, upperWingZ + wingChord * 0.18), p1: SIMD3(sx * (span * 0.50 + wingChord * 0.52), upperWingY, upperWingZ + wingChord * 0.18), r0: 0.055, r1: 0.042, sides: 10, slot: 2)
        }
        // 4 Pairs of Interplane Struts + Center Cabane Struts
        for sx in [-1.0, 1.0] {
            for frac in [0.22, 0.40] {
                let x = sx * span * frac
                for dz in [-wingChord * 0.28, wingChord * 0.28] {
                    appendCylinder(
                        p0: SIMD3(x, lowerWingY, lowerWingZ + dz),
                        p1: SIMD3(x, upperWingY, upperWingZ + dz),
                        r0: 0.026, r1: 0.026, sides: 8, slot: 1
                    )
                }
            }
            // Center N-cabane struts from fuselage top to upper wing
            appendCylinder(p0: SIMD3(sx * fuseR * 0.55, fuseY + fuseR * 0.72, upperWingZ - wingChord * 0.25), p1: SIMD3(sx * fuseR * 0.75, upperWingY, upperWingZ - wingChord * 0.25), r0: 0.026, r1: 0.026, sides: 8, slot: 1)
            appendCylinder(p0: SIMD3(sx * fuseR * 0.55, fuseY + fuseR * 0.72, upperWingZ + wingChord * 0.25), p1: SIMD3(sx * fuseR * 0.75, upperWingY, upperWingZ + wingChord * 0.25), r0: 0.026, r1: 0.026, sides: 8, slot: 1)
        }

        // --- Slot 1: Brushed-Aluminum Radial Engine Cowling, 7 Cylinders, 2-Blade Propeller & Landing Gear ---
        appendCylinder(p0: SIMD3(0, fuseY, zNose - L * 0.10), p1: SIMD3(0, fuseY, zNose + L * 0.02), r0: fuseR * 1.04, r1: fuseR * 0.94, sides: 24, slot: 1)
        // 7 Star-arranged radial engine cylinders peeking around the engine cowling!
        for cIdx in 0..<7 {
            let ang = Double(cIdx) * (2.0 * .pi / 7.0)
            let pIn = SIMD3(cos(ang) * fuseR * 0.65, fuseY + sin(ang) * fuseR * 0.65, zNose - L * 0.03)
            let pOut = SIMD3(cos(ang) * fuseR * 1.12, fuseY + sin(ang) * fuseR * 1.12, zNose - L * 0.03)
            appendCylinder(p0: pIn, p1: pOut, r0: fuseR * 0.16, r1: fuseR * 0.14, sides: 10, slot: 1)
        }
        // Polished nose spinner cone & sculpted 2-blade aerobatic propeller
        let propZ = zNose + L * 0.055
        appendCylinder(p0: SIMD3(0, fuseY, zNose + L * 0.01), p1: SIMD3(0, fuseY, propZ + L * 0.06), r0: fuseR * 0.36, r1: 0.02, sides: 18, slot: 1)
        appendBox(center: SIMD3(0, fuseY, propZ), size: SIMD3(L * 0.34, fuseR * 0.28, 0.045), rotZ: 0.52, slot: 1)
        // Wing-mounted brass landing spotlight (Slot 2)
        appendCylinder(p0: SIMD3(-span * 0.14, lowerWingY - 0.06, lowerWingZ + wingChord * 0.45), p1: SIMD3(-span * 0.14, lowerWingY - 0.06, lowerWingZ + wingChord * 0.56), r0: 0.085, r1: 0.075, sides: 14, slot: 2)

        // Heavy Main Undercarriage V-Struts, Axle & 2 Wide Landing Tires resting strictly at Y = 0
        let gearX = span * 0.115
        let gearZ = L * 0.21
        appendCylinder(p0: SIMD3(-gearX - 0.12, wheelR, gearZ), p1: SIMD3(gearX + 0.12, wheelR, gearZ), r0: 0.038, r1: 0.038, sides: 10, slot: 1)
        for sx in [-1.0, 1.0] {
            let x = sx * gearX
            // V-struts up to fuselage lower longerons
            appendCylinder(p0: SIMD3(x, wheelR, gearZ), p1: SIMD3(sx * fuseR * 0.55, fuseY - fuseR * 0.60, gearZ + 0.35), r0: 0.034, r1: 0.034, sides: 8, slot: 0)
            appendCylinder(p0: SIMD3(x, wheelR, gearZ), p1: SIMD3(sx * fuseR * 0.55, fuseY - fuseR * 0.60, gearZ - 0.35), r0: 0.034, r1: 0.034, sides: 8, slot: 0)
            // Rubber tire wheel resting strictly on Y = 0
            appendCylinder(p0: SIMD3(x - 0.08, wheelR, gearZ), p1: SIMD3(x + 0.08, wheelR, gearZ), r0: wheelR, r1: wheelR, sides: 22, slot: 1)
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSmooth.count && faceSmooth[idx]) ? fid : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }

    /// Generates a watertight, manifold 3-slot Art-Nouveau Louis Comfort Tiffany Leaded Stained-Glass Table Lamp resting on Y = 0.
    /// - Slot 0: Cast antique bronze lily-pad pedestal base, fluted Art-Nouveau stem, top crown cap finial & twin pull chains.
    /// - Slot 1: Domed scalloped stained-glass shade engineered specifically for V5.2 `stainedGlass` + backlit SSS!
    /// - Slot 2: Warm glowing vintage Edison tungsten filament bulb tucked beneath the stained-glass shade.
    public static func tiffanyLamp(
        height: Double = 0.68,
        shadeRadius: Double = 0.26
    ) throws -> MeshHandle {
        let H = max(0.28, min(height, 4.0))
        let R = max(0.10, min(shadeRadius, 2.0))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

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

        // --- Slot 0: Cast Antique Bronze Lily-Pad Base, Fluted Art-Nouveau Stem & Crown Finial ---
        let baseR = R * 0.56
        let shadeBotY = H * 0.56
        let shadeTopY = H * 0.90
        // Stepped organic lily-pad base
        appendCylinder(p0: SIMD3(0, 0.0, 0), p1: SIMD3(0, H * 0.035, 0), r0: baseR, r1: baseR * 0.92, sides: 28, slot: 0)
        appendCylinder(p0: SIMD3(0, H * 0.035, 0), p1: SIMD3(0, H * 0.085, 0), r0: baseR * 0.92, r1: baseR * 0.52, sides: 28, slot: 0)
        appendCylinder(p0: SIMD3(0, H * 0.085, 0), p1: SIMD3(0, H * 0.14, 0), r0: baseR * 0.52, r1: baseR * 0.24, sides: 24, slot: 0)
        // Graceful Art-Nouveau baluster bronze stem
        appendCylinder(p0: SIMD3(0, H * 0.14, 0), p1: SIMD3(0, H * 0.44, 0), r0: baseR * 0.22, r1: baseR * 0.15, sides: 20, slot: 0)
        appendCylinder(p0: SIMD3(0, H * 0.44, 0), p1: SIMD3(0, H * 0.64, 0), r0: baseR * 0.18, r1: baseR * 0.14, sides: 20, slot: 0)
        // Top vented bronze crown cap & spear finial above dome
        appendCylinder(p0: SIMD3(0, shadeTopY - 0.01, 0), p1: SIMD3(0, shadeTopY + H * 0.045, 0), r0: R * 0.26, r1: R * 0.14, sides: 24, slot: 0)
        appendCylinder(p0: SIMD3(0, shadeTopY + H * 0.045, 0), p1: SIMD3(0, H, 0), r0: R * 0.07, r1: 0.005, sides: 14, slot: 0)
        // Twin dangling bronze pull chains hanging just below the shade skirt
        for sx in [-1.0, 1.0] {
            let cx = sx * R * 0.28
            appendCylinder(p0: SIMD3(cx, shadeBotY - H * 0.11, 0), p1: SIMD3(cx, shadeBotY + H * 0.04, 0), r0: R * 0.012, r1: R * 0.010, sides: 8, slot: 0)
            appendCylinder(p0: SIMD3(cx, shadeBotY - H * 0.14, 0), p1: SIMD3(cx, shadeBotY - H * 0.11, 0), r0: R * 0.032, r1: R * 0.014, sides: 10, slot: 0)
        }

        // --- Slot 2: Warm Glowing Edison Tungsten Bulb Cluster under the Shade ---
        appendCylinder(p0: SIMD3(0, shadeBotY + H * 0.03, 0), p1: SIMD3(0, shadeBotY + H * 0.13, 0), r0: R * 0.22, r1: R * 0.26, sides: 16, slot: 2)
        appendCylinder(p0: SIMD3(0, shadeBotY + H * 0.13, 0), p1: SIMD3(0, shadeBotY + H * 0.20, 0), r0: R * 0.26, r1: R * 0.12, sides: 16, slot: 2)

        // --- Slot 1: Thick Watertight Domed Scalloped Stained-Glass Shade ---
        let segs = 32
        let rings = 8
        let wallT = max(0.010, R * 0.045)
        var outerRings: [UInt32] = []
        var innerRings: [UInt32] = []
        for r in 0...rings {
            let t = Double(r) / Double(rings) // 0 = bottom scalloped rim, 1 = top crown collar
            let theta = t * (.pi * 0.46)
            let radOut = R * cos(theta)
            let yOut = shadeBotY + (shadeTopY - shadeBotY) * sin(theta)
            let radIn = max(0.02, radOut - wallT)
            let yIn = yOut - wallT * 0.35
            outerRings.append(UInt32(positions.count))
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                // Subtle Art-Nouveau scalloped rim wave at bottom ring
                let scallop = (r == 0) ? (sin(a * 16.0) * H * 0.012) : 0.0
                positions.append(SIMD3(cos(a) * radOut, yOut + scallop, sin(a) * radOut))
            }
            innerRings.append(UInt32(positions.count))
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                let scallop = (r == 0) ? (sin(a * 16.0) * H * 0.012) : 0.0
                positions.append(SIMD3(cos(a) * radIn, yIn + scallop, sin(a) * radIn))
            }
        }
        // Outer dome quads
        for r in 0..<rings {
            let o0 = outerRings[r], o1 = outerRings[r + 1]
            let i0 = innerRings[r], i1 = innerRings[r + 1]
            for s in 0..<segs {
                let sn = (s + 1) % segs
                faceCounts.append(4)
                faceIndices.append(contentsOf: [o0 + UInt32(s), o0 + UInt32(sn), o1 + UInt32(sn), o1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(1); faceSmooth.append(true)
                // Inner dome quads (reversed winding)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [i0 + UInt32(sn), i0 + UInt32(s), i1 + UInt32(s), i1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(1); faceSmooth.append(true)
            }
        }
        // Stitch bottom rim & top crown collar cleanly for watertight closed shell!
        let oBot = outerRings[0], iBot = innerRings[0]
        let oTop = outerRings[rings], iTop = innerRings[rings]
        for s in 0..<segs {
            let sn = (s + 1) % segs
            faceCounts.append(4)
            faceIndices.append(contentsOf: [oBot + UInt32(sn), oBot + UInt32(s), iBot + UInt32(s), iBot + UInt32(sn)])
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
            faceSlots.append(0); faceSmooth.append(false) // Bronze bottom rim beading
            faceCounts.append(4)
            faceIndices.append(contentsOf: [oTop + UInt32(s), oTop + UInt32(sn), iTop + UInt32(sn), iTop + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
            faceSlots.append(0); faceSmooth.append(false) // Top collar seal
        }

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faceIDs = mesh.faces.map(\.id)
        let smoothIDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSmooth.count && faceSmooth[idx]) ? fid : nil
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv: UInt32 in [1, 2] {
            let sIDs = faceIDs.enumerated().compactMap { idx, fid in
                (idx < faceSlots.count && faceSlots[idx] == sv) ? fid : nil
            }
            if !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }
}
