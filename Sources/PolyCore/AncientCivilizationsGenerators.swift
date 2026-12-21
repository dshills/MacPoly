import Foundation
import simd
import PolyGeometry

// ============================================================================
// V6.1 Ancient Civilizations & Golden-Age Acoustic Generators
// Watertight, manifold Chichen Itza Mayan Temple Pyramid & Brass-Horn Gramophone
// ============================================================================

public enum AncientCivilizationsGenerators {

    /// Generates a watertight, manifold 3-slot Chichen Itza El Castillo Mayan Stepped Temple Pyramid resting on Y = 0.
    /// - Slot 0: Tapered stepped limestone pyramid tiers, 4 cardinal monumental staircases & upper sanctuary temple walls.
    /// - Slot 1: Carved balustrade ramp parapets, 8 feathered-serpent head base pedestals & ornate stepped temple roof comb.
    /// - Slot 2: Blazing sacred ceremonial fire inside the upper temple doorway & 4 corner altar braziers.
    public static func mayanTemplePyramid(
        baseWidth: Double = 11.0,
        height: Double = 7.4,
        tiers: Int = 7
    ) throws -> MeshHandle {
        let W = max(4.0, min(baseWidth, 40.0))
        let H = max(2.8, min(height, 28.0))
        let tierCount = max(4, min(tiers, 10))
        let pyrH = H * 0.74
        let topW = W * 0.34

        var mb = SmoothMeshBuilder()

        func appendFrustum(y0: Double, y1: Double, hw0: Double, hw1: Double, slot: UInt32) {
            let base = UInt32(mb.positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3(-hw0, y0, -hw0), SIMD3( hw0, y0, -hw0), SIMD3( hw0, y0,  hw0), SIMD3(-hw0, y0,  hw0),
                SIMD3(-hw1, y1, -hw1), SIMD3( hw1, y1, -hw1), SIMD3( hw1, y1,  hw1), SIMD3(-hw1, y1,  hw1)
            ]
            for p in pts { mb.positions.append(p) }
            let quads: [[UInt32]] = [
                [base+0, base+1, base+2, base+3], // bottom
                [base+4, base+7, base+6, base+5], // top
                [base+0, base+4, base+5, base+1], // -Z
                [base+1, base+5, base+6, base+2], // +X
                [base+2, base+6, base+7, base+3], // +Z
                [base+3, base+7, base+4, base+0]  // -X
            ]
            let uvs: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            for q in quads {
                mb.faceCounts.append(4); mb.faceIndices.append(contentsOf: q)
                mb.cornerUVs.append(contentsOf: uvs); mb.faceSlots.append(slot); mb.faceSmooth.append(false)
            }
        }

        // 1. Tapered Stepped Limestone Pyramid Terraces (Slots 0 & 1 frieze band)
        let tierH = pyrH / Double(tierCount)
        for i in 0..<tierCount {
            let t0 = Double(i) / Double(tierCount)
            let hwBot = (W * 0.5) * (1.0 - t0 * (1.0 - topW / W))
            let hwTop = hwBot * 0.945
            let y0 = Double(i) * tierH
            let y1 = y0 + tierH
            appendFrustum(y0: y0, y1: y1, hw0: hwBot, hw1: hwTop, slot: 0)
            // Carved Mesoamerican cornice molding collar near top of each terrace (Slot 1)
            appendFrustum(y0: y1 - tierH * 0.16, y1: y1, hw0: hwTop * 1.018, hw1: hwTop * 1.018, slot: 1)
        }

        // 2. Four Cardinal Monumental Staircases + Carved Balustrade Ramps + Serpent Base Pedestals
        let stairSteps = 18
        let stairW = W * 0.18
        let rStart = W * 0.53
        let rEnd = topW * 0.48
        for dirIdx in 0..<4 {
            let angle = Double(dirIdx) * .pi * 0.5
            let ca = cos(angle), sa = sin(angle)
            func rotXZ(_ x: Double, _ y: Double, _ z: Double) -> SIMD3<Double> {
                SIMD3(x * ca + z * sa, y, -x * sa + z * ca)
            }
            for s in 0..<stairSteps {
                let u0 = Double(s) / Double(stairSteps)
                let u1 = Double(s + 1) / Double(stairSteps)
                let stepY = (u0 + u1) * 0.5 * pyrH
                let stepH = pyrH / Double(stairSteps) * 1.15
                let zPos = rStart + (rEnd - rStart) * ((u0 + u1) * 0.5)
                let stepD = abs(rStart - rEnd) / Double(stairSteps) * 1.65
                let c = rotXZ(0.0, stepY, zPos)
                let sz = (dirIdx % 2 == 0) ? SIMD3(stairW, stepH, stepD) : SIMD3(stepD, stepH, stairW)
                mb.appendBox(center: c, size: sz, slot: 0)
                // Twin flanking carved balustrade ramp blocks (Slot 1)
                for side in [-1.0, 1.0] {
                    let bc = rotXZ(side * (stairW * 0.5 + W * 0.028), stepY + stepH * 0.45, zPos + stepD * 0.12)
                    let bsz = (dirIdx % 2 == 0) ? SIMD3(W * 0.056, stepH * 1.45, stepD * 1.2) : SIMD3(stepD * 1.2, stepH * 1.45, W * 0.056)
                    mb.appendBox(center: bc, size: bsz, slot: 1)
                }
            }
            // Twin Carved Feathered-Serpent Kukulkan Base Pedestal Heads flanking the foot of each staircase (Slot 1)
            for side in [-1.0, 1.0] {
                let hc = rotXZ(side * (stairW * 0.5 + W * 0.036), W * 0.045, rStart + W * 0.045)
                mb.appendBox(center: hc, size: SIMD3(W * 0.085, W * 0.09, W * 0.085), slot: 1)
                let snout = rotXZ(side * (stairW * 0.5 + W * 0.036), W * 0.036, rStart + W * 0.095)
                mb.appendBox(center: snout, size: SIMD3(W * 0.068, W * 0.055, W * 0.055), slot: 1)
            }
        }

        // 3. Upper Sanctuary Temple House, Carved Roof Comb & Sacred Fire Braziers (Slots 0, 1, 2)
        let templeW = topW * 0.68
        let templeH = H - pyrH
        let templeBaseY = pyrH
        // 4 massive corner temple walls framing open cardinal sanctuary doorways!
        let wallThick = templeW * 0.24
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                mb.appendBox(
                    center: SIMD3(sx * (templeW * 0.5 - wallThick * 0.5), templeBaseY + templeH * 0.36, sz * (templeW * 0.5 - wallThick * 0.5)),
                    size: SIMD3(wallThick, templeH * 0.72, wallThick),
                    slot: 0
                )
            }
        }
        // Carved frieze entablature & overhanging temple roof (Slot 1)
        mb.appendBox(center: SIMD3(0, templeBaseY + templeH * 0.76, 0), size: SIMD3(templeW * 1.08, templeH * 0.16, templeW * 1.08), slot: 1)
        mb.appendBox(center: SIMD3(0, templeBaseY + templeH * 0.88, 0), size: SIMD3(templeW * 0.88, templeH * 0.10, templeW * 0.88), slot: 0)
        // Stepped Mayan crest roof comb crowning the temple (Slot 1)
        mb.appendBox(center: SIMD3(0, templeBaseY + templeH * 0.96, 0), size: SIMD3(templeW * 0.58, templeH * 0.09, templeW * 0.18), slot: 1)
        mb.appendBox(center: SIMD3(0, templeBaseY + templeH * 1.02, 0), size: SIMD3(templeW * 0.34, templeH * 0.07, templeW * 0.14), slot: 1)

        // Blazing Sacred Temple Fire Altar inside the sanctuary + 4 Corner Terrace Braziers (Slot 2)
        mb.appendCylinder(p0: SIMD3(0, templeBaseY, 0), p1: SIMD3(0, templeBaseY + templeH * 0.24, 0), r0: templeW * 0.16, r1: templeW * 0.20, sides: 10, slot: 1)
        mb.appendCylinder(p0: SIMD3(0, templeBaseY + templeH * 0.22, 0), p1: SIMD3(0, templeBaseY + templeH * 0.52, 0), r0: templeW * 0.15, r1: templeW * 0.03, sides: 10, slot: 2)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let bx = sx * (topW * 0.43)
                let bz = sz * (topW * 0.43)
                mb.appendCylinder(p0: SIMD3(bx, templeBaseY, bz), p1: SIMD3(bx, templeBaseY + 0.34, bz), r0: 0.14, r1: 0.20, sides: 10, slot: 1)
                mb.appendCylinder(p0: SIMD3(bx, templeBaseY + 0.32, bz), p1: SIMD3(bx, templeBaseY + 0.68, bz), r0: 0.14, r1: 0.025, sides: 10, slot: 2)
            }
        }

        return try mb.buildRequiringNormals()
    }

    /// Generates a watertight, manifold 3-slot 1910s Victor Brass-Horn Phonograph / Gramophone resting on Y = 0, horn facing +Z.
    /// - Slot 0: Molded stepped mahogany base cabinet with carved corner pilasters & plinth feet.
    /// - Slot 1: Sweeping 12-petal fluted morning-glory curved brass horn, goose-neck tone arm, soundbox, turntable bezel & winding crank.
    /// - Slot 2: Grooved 78-RPM dark shellac vinyl record platter & center spindle.
    public static func vintageGramophone(
        scale: Double = 1.0
    ) throws -> MeshHandle {
        let S = max(0.3, min(scale, 8.0))
        let boxW = 0.42 * S
        let boxH = 0.20 * S

        var mb = SmoothMeshBuilder()

        // 1. Stepped Molded Mahogany Plinth Cabinet (Slot 0) resting cleanly on Y = 0
        mb.appendBox(center: SIMD3(0, 0.02 * S, 0), size: SIMD3(boxW * 1.12, 0.04 * S, boxW * 1.12), slot: 0)
        mb.appendBox(center: SIMD3(0, 0.04 * S + boxH * 0.5, 0), size: SIMD3(boxW, boxH, boxW), slot: 0)
        mb.appendBox(center: SIMD3(0, 0.04 * S + boxH + 0.015 * S, 0), size: SIMD3(boxW * 1.08, 0.03 * S, boxW * 1.08), slot: 0)
        let topY = 0.07 * S + boxH
        // Corner decorative wood pilasters
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                mb.appendCylinder(
                    p0: SIMD3(sx * boxW * 0.48, 0.04 * S, sz * boxW * 0.48),
                    p1: SIMD3(sx * boxW * 0.48, topY - 0.02 * S, sz * boxW * 0.48),
                    r0: 0.024 * S, r1: 0.024 * S, sides: 10, slot: 0
                )
            }
        }

        // 2. Brass Turntable Rim, 78-RPM Shellac Vinyl Platter & Winding Crank (Slots 1 & 2)
        mb.appendCylinder(p0: SIMD3(0, topY, 0.02 * S), p1: SIMD3(0, topY + 0.022 * S, 0.02 * S), r0: 0.165 * S, r1: 0.165 * S, sides: 32, slot: 1)
        mb.appendCylinder(p0: SIMD3(0, topY + 0.022 * S, 0.02 * S), p1: SIMD3(0, topY + 0.030 * S, 0.02 * S), r0: 0.155 * S, r1: 0.155 * S, sides: 32, slot: 2)
        mb.appendCylinder(p0: SIMD3(0, topY + 0.030 * S, 0.02 * S), p1: SIMD3(0, topY + 0.055 * S, 0.02 * S), r0: 0.008 * S, r1: 0.005 * S, sides: 10, slot: 1)
        // Side Brass Winding Crank on +X face
        let crankY = 0.04 * S + boxH * 0.52
        mb.appendCylinder(p0: SIMD3(boxW * 0.5, crankY, 0), p1: SIMD3(boxW * 0.5 + 0.09 * S, crankY, 0), r0: 0.010 * S, r1: 0.009 * S, sides: 10, slot: 1)
        mb.appendCylinder(p0: SIMD3(boxW * 0.5 + 0.085 * S, crankY, 0), p1: SIMD3(boxW * 0.5 + 0.085 * S, crankY - 0.075 * S, 0), r0: 0.009 * S, r1: 0.009 * S, sides: 10, slot: 1)
        mb.appendCylinder(p0: SIMD3(boxW * 0.5 + 0.085 * S, crankY - 0.075 * S, 0), p1: SIMD3(boxW * 0.5 + 0.145 * S, crankY - 0.075 * S, 0), r0: 0.014 * S, r1: 0.012 * S, sides: 10, slot: 0)

        // 3. Support Bracket, Goose-Neck Tone Arm & Soundbox Reproducer (Slot 1)
        let mountZ = -boxW * 0.36
        mb.appendCylinder(p0: SIMD3(0, topY, mountZ), p1: SIMD3(0, topY + 0.24 * S, mountZ), r0: 0.026 * S, r1: 0.018 * S, sides: 12, slot: 1)
        // Tone arm curving from rear bracket down onto right edge of record
        mb.appendCylinder(p0: SIMD3(0, topY + 0.13 * S, mountZ), p1: SIMD3(0.11 * S, topY + 0.06 * S, 0.02 * S), r0: 0.012 * S, r1: 0.010 * S, sides: 10, slot: 1)
        // Circular brass soundbox reproducer sitting over the record grooves
        mb.appendCylinder(p0: SIMD3(0.09 * S, topY + 0.055 * S, 0.04 * S), p1: SIMD3(0.13 * S, topY + 0.055 * S, 0.04 * S), r0: 0.034 * S, r1: 0.034 * S, sides: 16, slot: 1)

        // 4. Sweeping 12-Petal Fluted Morning-Glory Brass Acoustic Horn (Slot 1) — closed watertight double-walled curved flare!
        let hornSegs = 14
        let hornSides = 24
        let wallT = 0.009 * S
        var outerRings: [UInt32] = []
        var innerRings: [UInt32] = []
        for i in 0...hornSegs {
            let t = Double(i) / Double(hornSegs) // 0 = throat at rear bracket, 1 = wide flared morning-glory bell facing +Z
            let centerY = topY + 0.23 * S + 0.36 * S * pow(t, 0.72)
            let centerZ = mountZ + 0.44 * S * pow(t, 1.05)
            // Tangent axis along the sweeping horn curve
            let dy = 0.36 * 0.72 * pow(max(t, 0.04), -0.28)
            let dz = 0.44 * 1.05 * pow(max(t, 0.04), 0.05)
            let tang = simd_normalize(SIMD3<Double>(0.0, dy, dz))
            let right = SIMD3<Double>(1.0, 0.0, 0.0)
            let up = simd_normalize(simd_cross(tang, right))
            let baseR = (0.020 + 0.255 * pow(t, 2.35)) * S
            let petalAmp = 0.065 * pow(t, 1.6)
            let oStart = UInt32(mb.positions.count)
            outerRings.append(oStart)
            for s in 0..<hornSides {
                let a = (Double(s) / Double(hornSides)) * 2.0 * .pi
                let petal = 1.0 + petalAmp * cos(a * 12.0)
                let rad = baseR * petal
                mb.positions.append(SIMD3(0, centerY, centerZ) + (right * cos(a) + up * sin(a)) * rad)
            }
            let iStart = UInt32(mb.positions.count)
            innerRings.append(iStart)
            for s in 0..<hornSides {
                let a = (Double(s) / Double(hornSides)) * 2.0 * .pi
                let petal = 1.0 + petalAmp * cos(a * 12.0)
                let rad = max(0.008 * S, baseR * petal - wallT)
                mb.positions.append(SIMD3(0, centerY, centerZ) + (right * cos(a) + up * sin(a)) * rad)
            }
        }
        // Outer & Inner surfaces of the double-walled acoustic horn
        for i in 0..<hornSegs {
            let o0 = outerRings[i], o1 = outerRings[i + 1]
            let in0 = innerRings[i], in1 = innerRings[i + 1]
            let v0 = Float(i) / Float(hornSegs), v1 = Float(i + 1) / Float(hornSegs)
            for s in 0..<hornSides {
                let sn = (s + 1) % hornSides
                let u0 = Float(s) / Float(hornSides), u1 = Float(s + 1) / Float(hornSides)
                mb.faceCounts.append(4)
                mb.faceIndices.append(contentsOf: [o0 + UInt32(s), o0 + UInt32(sn), o1 + UInt32(sn), o1 + UInt32(s)])
                mb.cornerUVs.append(contentsOf: [SIMD2(u0,v0), SIMD2(u1,v0), SIMD2(u1,v1), SIMD2(u0,v1)])
                mb.faceSlots.append(1); mb.faceSmooth.append(true)

                mb.faceCounts.append(4)
                mb.faceIndices.append(contentsOf: [in0 + UInt32(s), in1 + UInt32(s), in1 + UInt32(sn), in0 + UInt32(sn)])
                mb.cornerUVs.append(contentsOf: [SIMD2(u0,v0), SIMD2(u0,v1), SIMD2(u1,v1), SIMD2(u1,v0)])
                mb.faceSlots.append(1); mb.faceSmooth.append(true)
            }
        }
        // Watertight rolled rim connecting outer & inner rings at throat (0) and flared bell (hornSegs)
        let oFirst = outerRings[0], inFirst = innerRings[0]
        let oLast = outerRings[hornSegs], inLast = innerRings[hornSegs]
        for s in 0..<hornSides {
            let sn = (s + 1) % hornSides
            mb.faceCounts.append(4)
            mb.faceIndices.append(contentsOf: [oFirst + UInt32(s), inFirst + UInt32(s), inFirst + UInt32(sn), oFirst + UInt32(sn)])
            mb.cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
            mb.faceSlots.append(1); mb.faceSmooth.append(false)

            mb.faceCounts.append(4)
            mb.faceIndices.append(contentsOf: [oLast + UInt32(s), oLast + UInt32(sn), inLast + UInt32(sn), inLast + UInt32(s)])
            mb.cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
            mb.faceSlots.append(1); mb.faceSmooth.append(false)
        }

        return try mb.buildRequiringNormals()
    }
}
