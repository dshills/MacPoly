import Foundation
import simd

/// V6.4 Planetary Frontier & Sci-Fi Colony Parametric Generators.
/// All generated meshes are strictly watertight, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum MarsFrontierGenerators {

    // MARK: - Shared Watertight Geometry Builders

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(
            center: SIMD3<Double>,
            size: SIMD3<Double>,
            yaw: Double = 0.0,
            pitch: Double = 0.0,
            roll: Double = 0.0,
            slot: UInt32
        ) {
            let hx = max(size.x * 0.5, 1e-4)
            let hy = max(size.y * 0.5, 1e-4)
            let hz = max(size.z * 0.5, 1e-4)
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let cy = cos(yaw), sy = sin(yaw)
            let cp = cos(pitch), sp = sin(pitch)
            let cr = cos(roll), sr = sin(roll)
            let base = positions.count
            for p in local {
                // Roll (Z) -> Pitch (X) -> Yaw (Y)
                let rx = p.x * cr - p.y * sr
                let ry = p.x * sr + p.y * cr
                let rz = p.z
                let px = rx
                let py = ry * cp - rz * sp
                let pz = ry * sp + rz * cp
                let fx = px * cy + pz * sy
                let fy = py
                let fz = -px * sy + pz * cy
                positions.append(center + SIMD3(fx, fy, fz))
            }
            let quads = [
                [0, 3, 2, 1], // -Z
                [4, 5, 6, 7], // +Z
                [0, 1, 5, 4], // -Y
                [3, 7, 6, 2], // +Y
                [0, 4, 7, 3], // -X
                [1, 2, 6, 5]  // +X
            ]
            for q in quads {
                faces.append(q.map { base + $0 })
                faceSlots.append(slot)
            }
        }

        mutating func addFrustumY(
            centerBottom: SIMD3<Double>,
            radiusBottom: Double,
            radiusTop: Double,
            height: Double,
            sides: Int = 12,
            phaseOffset: Double = 0.0,
            slot: UInt32
        ) {
            let n = max(3, sides)
            let rb = max(radiusBottom, 1e-4)
            let rt = max(radiusTop, 1e-4)
            let h = max(height, 1e-4)
            let base = positions.count
            for i in 0..<n {
                let a = phaseOffset + (Double(i) / Double(n)) * 2.0 * .pi
                let ca = cos(a), sa = sin(a)
                positions.append(centerBottom + SIMD3(ca * rb, 0.0, sa * rb))
            }
            for i in 0..<n {
                let a = phaseOffset + (Double(i) / Double(n)) * 2.0 * .pi
                let ca = cos(a), sa = sin(a)
                positions.append(centerBottom + SIMD3(ca * rt, h, sa * rt))
            }
            // Side quads (outward CCW viewed from outside)
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + n + i, base + n + next, base + next])
                faceSlots.append(slot)
            }
            // Bottom cap (-Y)
            faces.append((0..<n).map { base + $0 })
            faceSlots.append(slot)
            // Top cap (+Y)
            faces.append((0..<n).reversed().map { base + n + $0 })
            faceSlots.append(slot)
        }

        mutating func addCylinderAlong(
            from a: SIMD3<Double>,
            to b: SIMD3<Double>,
            radiusA: Double,
            radiusB: Double,
            sides: Int = 10,
            slot: UInt32
        ) {
            let dir = b - a
            let len = simd_length(dir)
            guard len > 1e-5 else { return }
            let axis = dir / len
            let ref: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(ref, axis))
            let v = simd_normalize(simd_cross(axis, u))
            let n = max(3, sides)
            let rA = max(radiusA, 1e-4)
            let rB = max(radiusB, 1e-4)
            let base = positions.count
            for i in 0..<n {
                let ang = (Double(i) / Double(n)) * 2.0 * .pi
                let c = cos(ang), s = sin(ang)
                positions.append(a + (u * c + v * s) * rA)
            }
            for i in 0..<n {
                let ang = (Double(i) / Double(n)) * 2.0 * .pi
                let c = cos(ang), s = sin(ang)
                positions.append(b + (u * c + v * s) * rB)
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            faces.append((0..<n).reversed().map { base + $0 })
            faceSlots.append(slot)
            faces.append((0..<n).map { base + n + $0 })
            faceSlots.append(slot)
        }

        func build() throws -> MeshHandle {
            var faceCornerCounts: [UInt32] = []
            var faceVertexIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            faceCornerCounts.reserveCapacity(faces.count)
            for f in faces {
                faceCornerCounts.append(UInt32(f.count))
                for (ci, vi) in f.enumerated() {
                    faceVertexIndices.append(UInt32(vi))
                    let u: Float = (ci == 1 || ci == 2) ? 1.0 : 0.0
                    let v: Float = (ci >= 2) ? 1.0 : 0.0
                    cornerUVs.append(SIMD2<Float>(u, v))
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
                for slotIdx in UInt32(0)...UInt32(2) {
                    let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                    if !matching.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                    }
                }
            }
            return mesh
        }
    }

    // MARK: - 1. Pressurized Martian Colony Geodesic Habitat Dome

    /// Generates a pressurized Mars Colony Geodesic Habitat Base resting cleanly on Y = 0.
    /// Material slots:
    /// - Slot 0: Ceramic-white / thermal composite pressure hull
    /// - Slot 1: Brushed titanium structural ribs, airlock collar, landing legs & comms mast
    /// - Slot 2: Warm glowing panoramic observation viewport bays & navigation beacons
    public static func marsHabitatDome(
        radius: Double = 3.2,
        height: Double = 3.6
    ) throws -> MeshHandle {
        let R = max(1.2, min(radius, 12.0))
        let H = max(1.4, min(height, 12.0))
        let plinthH = H * 0.14
        let domeH = H * 0.72
        var b = Builder()

        // 1. Heavy 12-sided foundation plinth & ground anchor collar
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), radiusBottom: R * 1.12, radiusTop: R * 1.04, height: plinthH, sides: 12, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, plinthH, 0), radiusBottom: R * 1.03, radiusTop: R * 1.00, height: plinthH * 0.35, sides: 12, slot: 0)

        // 6 exterior anchor hydraulic buttress pads around perimeter
        for i in 0..<6 {
            let ang = (Double(i) / 6.0) * 2.0 * .pi + .pi / 6.0
            let ca = cos(ang), sa = sin(ang)
            b.addBox(
                center: SIMD3(ca * R * 1.08, plinthH * 0.65, sa * R * 1.08),
                size: SIMD3(R * 0.18, plinthH * 1.30, R * 0.28),
                yaw: -ang + .pi * 0.5,
                slot: 1
            )
        }

        // 2. Stepped Ribbed Hemispherical Pressure Dome (4 concentric faceted latitudinal bands)
        let domeBaseY = plinthH * 1.35
        let bandCount = 5
        for band in 0..<bandCount {
            let t0 = Double(band) / Double(bandCount)
            let t1 = Double(band + 1) / Double(bandCount)
            let a0 = t0 * (.pi * 0.47)
            let a1 = t1 * (.pi * 0.47)
            let r0 = R * 0.98 * cos(a0)
            let r1 = max(R * 0.18, R * 0.98 * cos(a1))
            let y0 = domeBaseY + domeH * sin(a0)
            let y1 = domeBaseY + domeH * sin(a1)
            b.addFrustumY(centerBottom: SIMD3(0, y0, 0), radiusBottom: r0, radiusTop: r1, height: max(y1 - y0, 0.05), sides: 12, slot: 0)
        }

        // 3. Structural Meridian Titanium Ribs + Equatorial Tension Ring
        for i in 0..<12 {
            let ang = (Double(i) / 12.0) * 2.0 * .pi
            let ca = cos(ang), sa = sin(ang)
            for seg in 0..<4 {
                let t0 = Double(seg) / 4.0 * (.pi * 0.46)
                let t1 = Double(seg + 1) / 4.0 * (.pi * 0.46)
                let p0 = SIMD3(ca * R * 1.01 * cos(t0), domeBaseY + domeH * sin(t0), sa * R * 1.01 * cos(t0))
                let p1 = SIMD3(ca * R * 1.01 * cos(t1), domeBaseY + domeH * sin(t1), sa * R * 1.01 * cos(t1))
                b.addCylinderAlong(from: p0, to: p1, radiusA: R * 0.028, radiusB: R * 0.024, sides: 6, slot: 1)
            }
        }
        // Apex cupola skylight ring & warm glowing dome oculus
        let apexY = domeBaseY + domeH * sin(.pi * 0.47)
        b.addFrustumY(centerBottom: SIMD3(0, apexY - 0.03, 0), radiusBottom: R * 0.30, radiusTop: R * 0.25, height: H * 0.08, sides: 12, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, apexY + H * 0.04, 0), radiusBottom: R * 0.22, radiusTop: R * 0.14, height: H * 0.05, sides: 12, slot: 2)

        // 4. Panoramic Glowing Observation Windows Wrapping the Lower & Mid Dome
        for i in 0..<12 {
            // Skip front airlock sector (i == 3 -> +Z)
            if i == 3 { continue }
            let ang = (Double(i) + 0.5) / 12.0 * 2.0 * .pi
            let ca = cos(ang), sa = sin(ang)
            let winR = R * 0.96
            let winY = domeBaseY + domeH * 0.24
            b.addBox(
                center: SIMD3(ca * winR, winY, sa * winR),
                size: SIMD3(R * 0.36, domeH * 0.22, R * 0.08),
                yaw: -ang + .pi * 0.5,
                pitch: -0.22,
                slot: 2
            )
            // Upper skylight window strips on alternating bays
            if i % 2 == 0 {
                let uR = R * 0.78
                let uY = domeBaseY + domeH * 0.58
                b.addBox(
                    center: SIMD3(ca * uR, uY, sa * uR),
                    size: SIMD3(R * 0.26, domeH * 0.13, R * 0.06),
                    yaw: -ang + .pi * 0.5,
                    pitch: -0.58,
                    slot: 2
                )
            }
        }

        // 5. Front Pressurized Docking Airlock Vestibule (+Z)
        let airlockLen = R * 0.62
        let airlockW = R * 0.54
        let airlockH = H * 0.44
        let airlockZ = R * 0.92 + airlockLen * 0.42
        b.addBox(center: SIMD3(0, airlockH * 0.5, airlockZ), size: SIMD3(airlockW, airlockH, airlockLen), slot: 0)
        // Reinforced structural frame ribs on airlock
        b.addBox(center: SIMD3(0, airlockH * 0.5, airlockZ + airlockLen * 0.48), size: SIMD3(airlockW * 1.08, airlockH * 1.06, R * 0.08), slot: 1)
        b.addBox(center: SIMD3(0, airlockH * 0.5, airlockZ), size: SIMD3(airlockW * 1.06, airlockH * 1.04, R * 0.06), slot: 1)
        // Circular recessed pressure hatch + glowing porthole window
        b.addCylinderAlong(
            from: SIMD3(0, airlockH * 0.50, airlockZ + airlockLen * 0.50),
            to: SIMD3(0, airlockH * 0.50, airlockZ + airlockLen * 0.55),
            radiusA: airlockW * 0.34,
            radiusB: airlockW * 0.30,
            sides: 12,
            slot: 1
        )
        b.addCylinderAlong(
            from: SIMD3(0, airlockH * 0.52, airlockZ + airlockLen * 0.54),
            to: SIMD3(0, airlockH * 0.52, airlockZ + airlockLen * 0.57),
            radiusA: airlockW * 0.16,
            radiusB: airlockW * 0.15,
            sides: 10,
            slot: 2
        )
        // Airlock entry ramp planted to Y = 0
        b.addBox(
            center: SIMD3(0, plinthH * 0.28, airlockZ + airlockLen * 0.68),
            size: SIMD3(airlockW * 0.85, plinthH * 0.56, R * 0.36),
            pitch: 0.24,
            slot: 1
        )
        // Airlock rooftop navigation beacon
        b.addFrustumY(centerBottom: SIMD3(0, airlockH + 0.02, airlockZ + airlockLen * 0.30), radiusBottom: R * 0.06, radiusTop: R * 0.04, height: H * 0.07, sides: 8, slot: 2)

        // 6. Roof Telemetry Communications Mast & Deep-Space Parabolic Dish
        let mastX = -R * 0.42
        let mastZ = -R * 0.36
        let mastBaseY = domeBaseY + domeH * 0.72
        let mastTopY = H * 1.24
        b.addCylinderAlong(from: SIMD3(mastX, mastBaseY, mastZ), to: SIMD3(mastX, mastTopY, mastZ), radiusA: R * 0.045, radiusB: R * 0.028, sides: 8, slot: 1)
        // Angled high-gain dish collar & dish
        let dishCenter = SIMD3(mastX + R * 0.16, mastTopY - H * 0.06, mastZ + R * 0.10)
        b.addCylinderAlong(
            from: dishCenter - SIMD3(0.14, 0.08, 0.10) * (R * 0.25),
            to: dishCenter + SIMD3(0.14, 0.08, 0.10) * (R * 0.25),
            radiusA: R * 0.06,
            radiusB: R * 0.32,
            sides: 12,
            slot: 0
        )
        // Feedhorn tip
        b.addCylinderAlong(
            from: dishCenter,
            to: dishCenter + SIMD3(0.32, 0.18, 0.22) * (R * 0.45),
            radiusA: R * 0.022,
            radiusB: R * 0.032,
            sides: 6,
            slot: 1
        )
        // Mast strobe tip
        b.addFrustumY(centerBottom: SIMD3(mastX, mastTopY, mastZ), radiusBottom: R * 0.035, radiusTop: R * 0.020, height: H * 0.05, sides: 8, slot: 2)

        return try b.build()
    }

    // MARK: - 2. Heavy Sci-Fi Bipedal Exo-Mech Walker

    /// Generates an articulated Heavy Sci-Fi Exo-Mech / Planetary Bipedal Walker planted cleanly on Y = 0.
    /// Material slots:
    /// - Slot 0: Industrial armored cockpit hull & limb plating
    /// - Slot 1: Dark gunmetal titanium hydraulics, actuators, knee drums & twin autocannon pods
    /// - Slot 2: Glowing panoramic optic cockpit visor & reactor vents
    public static func mechWalker(
        height: Double = 3.8,
        width: Double = 2.4
    ) throws -> MeshHandle {
        let H = max(1.6, min(height, 12.0))
        let W = max(1.0, min(width, 8.0))
        var b = Builder()

        // Vertical landmarks
        let footH = H * 0.065
        let ankleY = footH * 1.25
        let kneeY = H * 0.38
        let hipY = H * 0.56
        let torsoY = H * 0.76
        let hipX = W * 0.29

        // 1. Twin Reverse-Joint Digitigrade Heavy Hydraulic Legs (L & R)
        for sign in [-1.0, 1.0] {
            let lx = sign * hipX
            // Broad 3-toed planetary foot pad resting flat on Y = 0
            b.addBox(center: SIMD3(lx, footH * 0.5, 0.02 * H), size: SIMD3(W * 0.22, footH, H * 0.18), slot: 1)
            // Front twin splayed toes
            b.addBox(center: SIMD3(lx - sign * W * 0.055, footH * 0.42, H * 0.14), size: SIMD3(W * 0.085, footH * 0.84, H * 0.12), yaw: sign * 0.16, slot: 0)
            b.addBox(center: SIMD3(lx + sign * W * 0.055, footH * 0.42, H * 0.14), size: SIMD3(W * 0.085, footH * 0.84, H * 0.12), yaw: -sign * 0.16, slot: 0)
            // Rear heel stabilizer claw
            b.addBox(center: SIMD3(lx, footH * 0.42, -H * 0.11), size: SIMD3(W * 0.10, footH * 0.84, H * 0.12), slot: 0)
            // Ankle ball joint & armored cuff
            b.addCylinderAlong(
                from: SIMD3(lx - W * 0.09, ankleY, 0.0),
                to: SIMD3(lx + W * 0.09, ankleY, 0.0),
                radiusA: H * 0.042,
                radiusB: H * 0.042,
                sides: 10,
                slot: 1
            )
            // Lower shin hydraulic strut angling backward to reverse knee
            let anklePt = SIMD3(lx, ankleY, 0.0)
            let kneePt = SIMD3(lx, kneeY, -H * 0.11)
            let hipPt = SIMD3(lx, hipY, H * 0.02)
            b.addCylinderAlong(from: anklePt, to: kneePt, radiusA: H * 0.045, radiusB: H * 0.052, sides: 8, slot: 1)
            // Front armored shin greave plate
            let shinMid = (anklePt + kneePt) * 0.5 + SIMD3(0, 0, H * 0.045)
            b.addBox(center: shinMid, size: SIMD3(W * 0.14, H * 0.24, H * 0.075), pitch: 0.34, slot: 0)
            // Reverse knee joint drum
            b.addCylinderAlong(
                from: SIMD3(lx - W * 0.10, kneeY, -H * 0.11),
                to: SIMD3(lx + W * 0.10, kneeY, -H * 0.11),
                radiusA: H * 0.058,
                radiusB: H * 0.058,
                sides: 10,
                slot: 1
            )
            // Upper thigh strut & armored thigh fairing angling forward to hip
            b.addCylinderAlong(from: kneePt, to: hipPt, radiusA: H * 0.050, radiusB: H * 0.058, sides: 8, slot: 1)
            let thighMid = (kneePt + hipPt) * 0.5 + SIMD3(0, 0, H * 0.02)
            b.addBox(center: thighMid, size: SIMD3(W * 0.17, H * 0.21, H * 0.12), pitch: -0.52, slot: 0)
            // Secondary exposed rear hydraulic piston
            b.addCylinderAlong(
                from: anklePt + SIMD3(0, H * 0.03, -H * 0.05),
                to: kneePt + SIMD3(0, -H * 0.02, -H * 0.06),
                radiusA: H * 0.018,
                radiusB: H * 0.018,
                sides: 8,
                slot: 1
            )
            // Hip axle connecting leg to pelvis
            b.addCylinderAlong(
                from: SIMD3(0, hipY, H * 0.02),
                to: SIMD3(lx, hipY, H * 0.02),
                radiusA: H * 0.050,
                radiusB: H * 0.056,
                sides: 10,
                slot: 1
            )
        }

        // 2. Armored Pelvis Block & Rotating Waist Turret Ring
        b.addBox(center: SIMD3(0, hipY, H * 0.02), size: SIMD3(W * 0.42, H * 0.11, H * 0.22), slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, hipY + H * 0.05, H * 0.02), radiusBottom: W * 0.20, radiusTop: W * 0.18, height: H * 0.075, sides: 12, slot: 1)

        // 3. Heavy Sloped Armored Command Torso Cockpit
        b.addBox(center: SIMD3(0, torsoY, H * 0.04), size: SIMD3(W * 0.54, H * 0.26, H * 0.36), pitch: 0.10, slot: 0)
        // Forward sloped armored nose glacis
        b.addBox(center: SIMD3(0, torsoY - H * 0.02, H * 0.22), size: SIMD3(W * 0.44, H * 0.18, H * 0.18), pitch: 0.28, slot: 0)
        // Upper roof armor cap & sensor turret dome
        b.addBox(center: SIMD3(0, torsoY + H * 0.15, H * 0.02), size: SIMD3(W * 0.40, H * 0.06, H * 0.26), slot: 0)
        b.addFrustumY(centerBottom: SIMD3(-W * 0.10, torsoY + H * 0.18, -H * 0.02), radiusBottom: W * 0.08, radiusTop: W * 0.06, height: H * 0.07, sides: 10, slot: 1)
        // Antenna whip
        b.addCylinderAlong(
            from: SIMD3(-W * 0.12, torsoY + H * 0.24, -H * 0.04),
            to: SIMD3(-W * 0.14, H * 1.06, -H * 0.08),
            radiusA: H * 0.008,
            radiusB: H * 0.004,
            sides: 6,
            slot: 1
        )
        // Glowing Panoramic Cockpit Optic Visor Slit (front + angled side cheeks)
        b.addBox(center: SIMD3(0, torsoY + H * 0.03, H * 0.28), size: SIMD3(W * 0.34, H * 0.065, H * 0.07), pitch: 0.18, slot: 2)
        // Rear fusion reactor backpack & glowing thruster exhaust vents
        b.addBox(center: SIMD3(0, torsoY + H * 0.02, -H * 0.18), size: SIMD3(W * 0.40, H * 0.22, H * 0.14), slot: 1)
        for sx in [-1.0, 1.0] {
            b.addFrustumY(centerBottom: SIMD3(sx * W * 0.11, torsoY - H * 0.08, -H * 0.21), radiusBottom: W * 0.06, radiusTop: W * 0.045, height: H * 0.06, sides: 8, slot: 2)
        }

        // 4. Dual Shoulder-Mounted Armored Pods & Twin Autocannon / Sensor Barrels
        for sign in [-1.0, 1.0] {
            let sx = sign * W * 0.42
            // Shoulder mounting pylon
            b.addBox(center: SIMD3(sign * W * 0.31, torsoY + H * 0.04, H * 0.02), size: SIMD3(W * 0.16, H * 0.08, H * 0.12), slot: 1)
            // Armored shoulder pod housing
            b.addBox(center: SIMD3(sx, torsoY + H * 0.03, H * 0.05), size: SIMD3(W * 0.20, H * 0.19, H * 0.28), slot: 0)
            // Shoulder pod accent emitter strip
            b.addBox(center: SIMD3(sx + sign * W * 0.095, torsoY + H * 0.05, H * 0.05), size: SIMD3(W * 0.03, H * 0.035, H * 0.18), slot: 2)
            // Twin parallel forward barrels / sensor probes
            for dy in [-H * 0.038, H * 0.038] {
                b.addCylinderAlong(
                    from: SIMD3(sx, torsoY + H * 0.02 + dy, H * 0.18),
                    to: SIMD3(sx, torsoY + H * 0.02 + dy, H * 0.44),
                    radiusA: H * 0.024,
                    radiusB: H * 0.020,
                    sides: 8,
                    slot: 1
                )
                // Muzzle brake collar
                b.addCylinderAlong(
                    from: SIMD3(sx, torsoY + H * 0.02 + dy, H * 0.41),
                    to: SIMD3(sx, torsoY + H * 0.02 + dy, H * 0.46),
                    radiusA: H * 0.028,
                    radiusB: H * 0.026,
                    sides: 8,
                    slot: 1
                )
            }
        }

        return try b.build()
    }
}
