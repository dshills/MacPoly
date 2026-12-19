import Foundation
import simd

/// V6.7 Mediterranean Architecture & Baroque Coachwork Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum MediterraneanHeritageGenerators {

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
                let rx = p.x * cr - p.y * sr
                let ry = p.x * sr + p.y * cr
                let rz = p.z
                let px = rx
                let py = ry * cp - rz * sp
                let pz = ry * sp + rz * cp
                positions.append(center + SIMD3(px * cy + pz * sy, py, -px * sy + pz * cy))
            }
            let quads = [
                [0, 3, 2, 1], [4, 5, 6, 7],
                [0, 1, 5, 4], [3, 7, 6, 2],
                [0, 4, 7, 3], [1, 2, 6, 5]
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
            sides: Int = 14,
            slot: UInt32
        ) {
            let n = max(3, sides)
            let rb = max(radiusBottom, 1e-4)
            let rt = max(radiusTop, 1e-4)
            let h = max(height, 1e-4)
            let base = positions.count
            for i in 0..<n {
                let a = (Double(i) / Double(n)) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rb, 0.0, sin(a) * rb))
            }
            for i in 0..<n {
                let a = (Double(i) / Double(n)) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rt, h, sin(a) * rt))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + n + i, base + n + next, base + next])
                faceSlots.append(slot)
            }
            faces.append((0..<n).map { base + $0 })
            faceSlots.append(slot)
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
                positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
            }
            for i in 0..<n {
                let ang = (Double(i) / Double(n)) * 2.0 * .pi
                positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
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

        mutating func addTorusWheel(
            center: SIMD3<Double>,
            majorRadius: Double,
            minorRadius: Double,
            majorSegs: Int = 24,
            minorSegs: Int = 6,
            slot: UInt32
        ) {
            // Wheel plane in YZ, axle along X
            let nM = max(10, majorSegs)
            let nm = max(4, minorSegs)
            let base = positions.count
            for i in 0..<nM {
                let u = (Double(i) / Double(nM)) * 2.0 * .pi
                let cu = cos(u), su = sin(u)
                for j in 0..<nm {
                    let v = (Double(j) / Double(nm)) * 2.0 * .pi
                    let cv = cos(v), sv = sin(v)
                    let rad = majorRadius + minorRadius * cv
                    positions.append(center + SIMD3(minorRadius * sv, rad * su, rad * cu))
                }
            }
            for i in 0..<nM {
                let ni = (i + 1) % nM
                for j in 0..<nm {
                    let nj = (j + 1) % nm
                    let a = base + i * nm + j
                    let b = base + ni * nm + j
                    let c = base + ni * nm + nj
                    let d = base + i * nm + nj
                    faces.append([a, b, c, d])
                    faceSlots.append(slot)
                }
            }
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

    // MARK: - 1. Sun-Drenched Santorini / Amalfi Mediterranean Domed Villa

    /// Generates a sun-drenched Cycladic / Mediterranean Cliffside Domed Villa resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Whitewashed Cycladic stucco walls, arches, steps & terrace parapet
    /// - Slot 1: Aegean cobalt hemispherical dome, sloped terracotta barrel-tile wing roof & shutters
    /// - Slot 2: Warm glowing evening interior windows & courtyard doorway lantern
    public static func mediterraneanVilla(
        width: Double = 8.4,
        depth: Double = 6.2,
        height: Double = 6.8
    ) throws -> MeshHandle {
        let W = max(4.0, min(width, 20.0))
        let D = max(3.5, min(depth, 16.0))
        let H = max(3.6, min(height, 16.0))
        var b = Builder()

        let baseH = H * 0.08
        let mainH = H * 0.44
        let upperH = H * 0.24

        // 1. Wide Whitewashed Terrace Plinth & Entry Steps
        b.addBox(center: SIMD3(0, baseH * 0.5, 0), size: SIMD3(W * 1.08, baseH, D * 1.12), slot: 0)
        b.addBox(center: SIMD3(0, baseH * 0.30, D * 0.62), size: SIMD3(W * 0.36, baseH * 0.60, D * 0.16), slot: 0)

        // 2. Main Ground-Floor Whitewashed Cubic Volume + Recessed Front Veranda Colonnade
        b.addBox(center: SIMD3(-W * 0.08, baseH + mainH * 0.5, -D * 0.06), size: SIMD3(W * 0.80, mainH, D * 0.80), slot: 0)
        // Veranda roof balcony beam + 4 classical columns across front porch
        let porchZ = D * 0.46
        b.addBox(center: SIMD3(-W * 0.08, baseH + mainH - 0.18, porchZ), size: SIMD3(W * 0.80, 0.36, D * 0.28), slot: 0)
        b.addBox(center: SIMD3(-W * 0.08, baseH + mainH + 0.36, porchZ + D * 0.11), size: SIMD3(W * 0.80, 0.72, 0.14), slot: 0)
        for i in 0..<4 {
            let cx = -W * 0.08 + (Double(i) / 3.0 - 0.5) * W * 0.70
            b.addCylinderAlong(
                from: SIMD3(cx, baseH, porchZ + D * 0.06),
                to: SIMD3(cx, baseH + mainH - 0.32, porchZ + D * 0.06),
                radiusA: 0.16, radiusB: 0.14, sides: 10, slot: 0
            )
        }
        // Warm glowing front arched doorway & flanking shuttered windows
        b.addBox(center: SIMD3(-W * 0.08, baseH + mainH * 0.40, D * 0.35), size: SIMD3(W * 0.15, mainH * 0.72, 0.08), slot: 2)
        for sx in [-1.0, 1.0] {
            let wx = -W * 0.08 + sx * W * 0.25
            b.addBox(center: SIMD3(wx, baseH + mainH * 0.54, D * 0.35), size: SIMD3(W * 0.11, mainH * 0.38, 0.08), slot: 2)
            // Mediterranean painted timber shutters flanking window
            b.addBox(center: SIMD3(wx - W * 0.075, baseH + mainH * 0.54, D * 0.36), size: SIMD3(W * 0.04, mainH * 0.40, 0.06), slot: 1)
            b.addBox(center: SIMD3(wx + W * 0.075, baseH + mainH * 0.54, D * 0.36), size: SIMD3(W * 0.04, mainH * 0.40, 0.06), slot: 1)
        }

        // 3. Upper Cycladic Rotunda Drum & Iconic Hemispherical Aegean Dome (Left-Center Hero!)
        let domeX = -W * 0.14
        let domeZ = -D * 0.08
        let domeR = min(W, D) * 0.34
        let drumBaseY = baseH + mainH
        b.addFrustumY(centerBottom: SIMD3(domeX, drumBaseY, domeZ), radiusBottom: domeR * 1.05, radiusTop: domeR * 1.02, height: upperH, sides: 16, slot: 0)
        // Small arched clerestory windows around drum
        for i in 0..<8 {
            let a = (Double(i) / 8.0) * 2.0 * .pi
            b.addBox(
                center: SIMD3(domeX + cos(a) * domeR * 1.03, drumBaseY + upperH * 0.50, domeZ + sin(a) * domeR * 1.03),
                size: SIMD3(domeR * 0.22, upperH * 0.44, 0.08),
                yaw: -a + .pi * 0.5,
                slot: 2
            )
        }
        // Smooth 6-band Hemispherical Dome (Slot 1 — Aegean cobalt blue or terracotta!)
        let domeBaseY = drumBaseY + upperH
        let domeH = domeR * 0.92
        for band in 0..<6 {
            let a0 = (Double(band) / 6.0) * (.pi * 0.49)
            let a1 = (Double(band + 1) / 6.0) * (.pi * 0.49)
            let r0 = domeR * 1.04 * cos(a0)
            let r1 = max(domeR * 0.08, domeR * 1.04 * cos(a1))
            let y0 = domeBaseY + domeH * sin(a0)
            let y1 = domeBaseY + domeH * sin(a1)
            b.addFrustumY(centerBottom: SIMD3(domeX, y0, domeZ), radiusBottom: r0, radiusTop: r1, height: max(y1 - y0, 0.04), sides: 16, slot: 1)
        }
        // Dome lantern finial spire
        b.addCylinderAlong(from: SIMD3(domeX, domeBaseY + domeH - 0.04, domeZ), to: SIMD3(domeX, domeBaseY + domeH + 0.56, domeZ), radiusA: 0.07, radiusB: 0.025, sides: 8, slot: 0)

        // 4. Right Mediterranean Wing with Sloped Terracotta Barrel-Tile Roof (`slot 1`) & Iconic Bell-Gable!
        let wingX = W * 0.34
        let wingW = W * 0.34
        let wingD = D * 0.72
        let wingH = mainH * 0.88
        b.addBox(center: SIMD3(wingX, baseH + wingH * 0.5, -D * 0.04), size: SIMD3(wingW, wingH, wingD), slot: 0)
        // Glowing wing window
        b.addBox(center: SIMD3(wingX, baseH + wingH * 0.54, wingD * 0.50 - D * 0.04), size: SIMD3(wingW * 0.34, wingH * 0.38, 0.08), slot: 2)
        // Sloped Mediterranean pitched terracotta roof slab overhanging right wing
        b.addBox(
            center: SIMD3(wingX + 0.08, baseH + wingH + 0.36, -D * 0.04),
            size: SIMD3(wingW * 1.18, 0.24, wingD * 1.16),
            roll: -0.26,
            slot: 1
        )
        // Iconic Santorini Open Bell-Gable Wall atop the right-front corner!
        let bellX = wingX + wingW * 0.12
        let bellZ = D * 0.24
        let bellY = baseH + mainH
        b.addBox(center: SIMD3(bellX - 0.44, bellY + 0.68, bellZ), size: SIMD3(0.24, 1.36, 0.26), slot: 0)
        b.addBox(center: SIMD3(bellX + 0.44, bellY + 0.68, bellZ), size: SIMD3(0.24, 1.36, 0.26), slot: 0)
        b.addBox(center: SIMD3(bellX, bellY + 1.44, bellZ), size: SIMD3(1.18, 0.30, 0.30), slot: 0)
        // Hanging bronze bell inside arch
        b.addFrustumY(centerBottom: SIMD3(bellX, bellY + 0.78, bellZ), radiusBottom: 0.22, radiusTop: 0.11, height: 0.36, sides: 10, slot: 1)

        return try b.build()
    }

    // MARK: - 2. Royal Gilded Baroque State Carriage / Coach

    /// Generates an ornate Royal Baroque Horse-Drawn State Coach resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Royal crimson/navy lacquered coach cabin & curved dome roof
    /// - Slot 1: 24k gilded Baroque spoked wheels, C-springs, axles, roof crown & trim
    /// - Slot 2: Warm glowing arched cabin windows & twin brass carriage side-lanterns
    public static func baroqueCarriage(
        length: Double = 4.4,
        height: Double = 2.65
    ) throws -> MeshHandle {
        let L = max(2.4, min(length, 10.0))
        let H = max(1.6, min(height, 6.0))
        let halfW = L * 0.20
        var b = Builder()

        let frontWheelR = H * 0.20
        let rearWheelR  = H * 0.28
        let frontZ = L * 0.34
        let rearZ  = -L * 0.34

        // 1. Four Spoked Gilded Wooden Wheels (Small Front Steering, Tall Majestic Rear!) resting cleanly on Y = 0
        for (zPos, wR) in [(frontZ, frontWheelR), (rearZ, rearWheelR)] {
            // Horizontal axle connecting port & starboard wheel hubs
            b.addCylinderAlong(from: SIMD3(-halfW * 1.15, wR, zPos), to: SIMD3(halfW * 1.15, wR, zPos), radiusA: 0.055, radiusB: 0.055, sides: 8, slot: 1)
            for side in [-1.0, 1.0] {
                let wx = side * halfW * 1.12
                let wCenter = SIMD3(wx, wR, zPos)
                b.addTorusWheel(center: wCenter, majorRadius: wR - 0.045, minorRadius: 0.045, majorSegs: 22, minorSegs: 6, slot: 1)
                // Central hub boss
                b.addCylinderAlong(from: wCenter - SIMD3(0.08, 0, 0), to: wCenter + SIMD3(0.08, 0, 0), radiusA: wR * 0.18, radiusB: wR * 0.16, sides: 10, slot: 1)
                // 10 radial gilded spokes
                for sp in 0..<10 {
                    let a = (Double(sp) / 10.0) * 2.0 * .pi
                    let rimPt = wCenter + SIMD3(0, sin(a) * (wR - 0.06), cos(a) * (wR - 0.06))
                    b.addCylinderAlong(from: wCenter, to: rimPt, radiusA: 0.022, radiusB: 0.018, sides: 6, slot: 1)
                }
            }
        }

        // 2. Curved Undercarriage Perch Beam, Front Hitch Shafts & Ornate Baroque C-Springs!
        let chassisY = (frontWheelR + rearWheelR) * 0.56
        b.addBox(center: SIMD3(0, chassisY, 0), size: SIMD3(halfW * 0.42, 0.10, L * 0.74), slot: 1)
        // Twin front horse-hitch shafts extending ahead of front axle
        for sx in [-1.0, 1.0] {
            b.addCylinderAlong(
                from: SIMD3(sx * halfW * 0.52, frontWheelR + 0.16, frontZ),
                to: SIMD3(sx * halfW * 0.44, frontWheelR + 0.28, frontZ + L * 0.34),
                radiusA: 0.036, radiusB: 0.026, sides: 8, slot: 1
            )
            // Dramatic Baroque C-Springs suspending the cabin fore & aft
            for sz in [-1.0, 1.0] {
                let szBase = sz * L * 0.30
                b.addCylinderAlong(from: SIMD3(sx * halfW * 0.82, chassisY, szBase), to: SIMD3(sx * halfW * 0.82, chassisY + H * 0.24, szBase + sz * 0.18), radiusA: 0.042, radiusB: 0.036, sides: 8, slot: 1)
                b.addCylinderAlong(from: SIMD3(sx * halfW * 0.82, chassisY + H * 0.24, szBase + sz * 0.18), to: SIMD3(sx * halfW * 0.76, chassisY + H * 0.30, szBase - sz * 0.08), radiusA: 0.036, radiusB: 0.030, sides: 8, slot: 1)
            }
        }

        // 3. Sculpted Royal Baroque Cabin Suspended Between the C-Springs!
        let cabBaseY = chassisY + H * 0.08
        let cabH = H * 0.48
        let cabW = halfW * 1.72
        let cabL = L * 0.46
        // Lower tapered gilded boat-hull body
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.24, 0), size: SIMD3(cabW * 0.90, cabH * 0.48, cabL * 0.86), slot: 0)
        // Upper wider royal cabin salon
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.68, 0), size: SIMD3(cabW, cabH * 0.52, cabL), slot: 0)
        // Gilded waist belt molding & roof cornice trim
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.44, 0), size: SIMD3(cabW * 1.04, 0.075, cabL * 1.03), slot: 1)
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.96, 0), size: SIMD3(cabW * 1.08, 0.09, cabL * 1.08), slot: 1)
        // Domed royal coach roof + gilded central Imperial Crown Finial!
        let roofY = cabBaseY + cabH
        b.addFrustumY(centerBottom: SIMD3(0, roofY, 0), radiusBottom: min(cabW, cabL) * 0.64, radiusTop: min(cabW, cabL) * 0.38, height: H * 0.11, sides: 8, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, roofY + H * 0.10, 0), radiusBottom: cabW * 0.16, radiusTop: cabW * 0.22, height: H * 0.09, sides: 8, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, roofY + H * 0.19, 0), radiusBottom: cabW * 0.14, radiusTop: 0.02, height: H * 0.08, sides: 8, slot: 1)

        // Glowing arched side & front cabin windows + twin brass side coach lanterns!
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * (cabW * 0.505), cabBaseY + cabH * 0.70, 0), size: SIMD3(0.06, cabH * 0.36, cabL * 0.46), slot: 2)
            // Ornate gilded side coach lantern on forward cabin post
            let lanPos = SIMD3(sx * (cabW * 0.56), cabBaseY + cabH * 0.78, cabL * 0.48)
            b.addFrustumY(centerBottom: lanPos - SIMD3(0, 0.10, 0), radiusBottom: 0.065, radiusTop: 0.085, height: 0.18, sides: 6, slot: 2)
            b.addFrustumY(centerBottom: lanPos + SIMD3(0, 0.08, 0), radiusBottom: 0.10, radiusTop: 0.02, height: 0.09, sides: 6, slot: 1)
        }
        // Front & rear cabin windows
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.70, cabL * 0.505), size: SIMD3(cabW * 0.54, cabH * 0.32, 0.06), slot: 2)
        b.addBox(center: SIMD3(0, cabBaseY + cabH * 0.70, -cabL * 0.505), size: SIMD3(cabW * 0.54, cabH * 0.32, 0.06), slot: 2)

        // 4. Elevated Coachman's Front Box Seat & Rear Footman Platform
        b.addBox(center: SIMD3(0, chassisY + H * 0.32, frontZ * 0.88), size: SIMD3(cabW * 0.72, H * 0.18, L * 0.15), slot: 0)
        b.addBox(center: SIMD3(0, chassisY + H * 0.42, frontZ * 0.82), size: SIMD3(cabW * 0.76, 0.06, L * 0.08), slot: 1)
        b.addBox(center: SIMD3(0, chassisY + H * 0.12, rearZ * 0.96), size: SIMD3(cabW * 0.72, 0.08, L * 0.14), slot: 1)

        return try b.build()
    }
}
