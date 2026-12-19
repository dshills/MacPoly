import Foundation
import simd

/// V6.8 Mythic Atlantis & Sculpted Monumental Creature Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum AtlantisSanctuaryGenerators {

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

        mutating func addOctaCrystal(center: SIMD3<Double>, radius: Double, halfHeight: Double, slot: UInt32) {
            let r = max(radius, 1e-4)
            let hh = max(halfHeight, 1e-4)
            let base = positions.count
            positions.append(center + SIMD3(0, hh, 0))
            for i in 0..<6 {
                let a = (Double(i) / 6.0) * 2.0 * .pi
                positions.append(center + SIMD3(cos(a) * r, 0, sin(a) * r))
            }
            positions.append(center + SIMD3(0, -hh, 0))
            for i in 0..<6 {
                let ni = (i + 1) % 6
                faces.append([base, base + 1 + ni, base + 1 + i])
                faceSlots.append(slot)
                faces.append([base + 7, base + 1 + i, base + 1 + ni])
                faceSlots.append(slot)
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

    // MARK: - 1. Sunken Atlantean Classical Tholos Temple & Crystal Trident Altar

    /// Generates a monumental sunken Greco-Atlantean Circular Tholos Temple with glowing Crystal Trident Altar resting on Y = 0.
    /// Material slots:
    /// - Slot 0: Classical weathered marble / Venetian plaster stylobate, 10 columns & entablature dome
    /// - Slot 1: Gilded Atlantean bronze trident, capitals, dome ribs & frieze collar
    /// - Slot 2: Radiant glowing Atlantean energy crystal, altar power ring & luminous dome oculus
    public static func atlantisTridentTemple(
        radius: Double = 4.2,
        height: Double = 7.2
    ) throws -> MeshHandle {
        let R = max(2.0, min(radius, 12.0))
        let H = max(3.6, min(height, 18.0))
        var b = Builder()

        // 1. Three-Tier Circular Marble Stylobate Steps
        let stepH = H * 0.045
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), radiusBottom: R * 1.18, radiusTop: R * 1.16, height: stepH, sides: 20, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, stepH, 0), radiusBottom: R * 1.10, radiusTop: R * 1.08, height: stepH, sides: 20, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, stepH * 2.0, 0), radiusBottom: R * 1.02, radiusTop: R * 1.00, height: stepH, sides: 20, slot: 0)

        let floorY = stepH * 3.0
        let colH = H * 0.54
        let colRingR = R * 0.86

        // 2. Ten Classical Perimeter Columns with Gilded Bases & Doric Capitals (leaving wide front vista!)
        for i in 0..<10 {
            let a = (Double(i) + 0.5) / 10.0 * 2.0 * .pi
            let cx = cos(a) * colRingR
            let cz = sin(a) * colRingR
            // Base plinth + bronze collar
            b.addFrustumY(centerBottom: SIMD3(cx, floorY, cz), radiusBottom: R * 0.095, radiusTop: R * 0.080, height: H * 0.04, sides: 10, slot: 1)
            // Tapered shaft
            b.addFrustumY(centerBottom: SIMD3(cx, floorY + H * 0.04, cz), radiusBottom: R * 0.072, radiusTop: R * 0.060, height: colH - H * 0.08, sides: 12, slot: 0)
            // Gilded echinus capital + abacus
            b.addFrustumY(centerBottom: SIMD3(cx, floorY + colH - H * 0.04, cz), radiusBottom: R * 0.064, radiusTop: R * 0.096, height: H * 0.04, sides: 10, slot: 1)
        }

        // 3. Carved Circular Entablature Ring + Ribbed Open-Oculus Atlantean Dome Crown!
        let entY = floorY + colH
        let entH = H * 0.09
        // Build hollow circular architrave from 10 segmented ring beams connecting the 10 columns
        for i in 0..<10 {
            let a0 = (Double(i) + 0.5) / 10.0 * 2.0 * .pi
            let a1 = (Double(i + 1) + 0.5) / 10.0 * 2.0 * .pi
            let p0 = SIMD3(cos(a0) * colRingR, entY + entH * 0.5, sin(a0) * colRingR)
            let p1 = SIMD3(cos(a1) * colRingR, entY + entH * 0.5, sin(a1) * colRingR)
            let mid = (p0 + p1) * 0.5
            let segLen = simd_length(p1 - p0)
            let yaw = -atan2(p1.z - p0.z, p1.x - p0.x)
            b.addBox(center: mid, size: SIMD3(segLen * 1.08, entH, R * 0.16), yaw: yaw, slot: 0)
            // Gilded upper cornice molding band
            b.addBox(center: mid + SIMD3(0, entH * 0.54, 0), size: SIMD3(segLen * 1.12, entH * 0.24, R * 0.20), yaw: yaw, slot: 1)
        }
        // Soaring curved bronze dome ribs rising from the entablature to an illuminated central oculus crown ring!
        let domeBaseY = entY + entH
        let domeTopY = H * 0.96
        let oculusR = R * 0.26
        for i in 0..<10 {
            let a = (Double(i) + 0.5) / 10.0 * 2.0 * .pi
            let ca = cos(a), sa = sin(a)
            let p0 = SIMD3(ca * colRingR, domeBaseY, sa * colRingR)
            let pMid = SIMD3(ca * R * 0.64, domeBaseY + (domeTopY - domeBaseY) * 0.62, sa * R * 0.64)
            let pTop = SIMD3(ca * oculusR, domeTopY, sa * oculusR)
            b.addCylinderAlong(from: p0, to: pMid, radiusA: R * 0.042, radiusB: R * 0.034, sides: 8, slot: 1)
            b.addCylinderAlong(from: pMid, to: pTop, radiusA: R * 0.034, radiusB: R * 0.026, sides: 8, slot: 1)
        }
        // Glowing oculus crown ring at top of dome
        b.addFrustumY(centerBottom: SIMD3(0, domeTopY - 0.06, 0), radiusBottom: oculusR * 1.12, radiusTop: oculusR * 0.92, height: H * 0.045, sides: 14, slot: 2)

        // 4. Central Altar Pedestal, Glowing Abyssal Power Crystal & Towering Golden Atlantean Trident!
        let altarH = H * 0.14
        b.addFrustumY(centerBottom: SIMD3(0, floorY, 0), radiusBottom: R * 0.34, radiusTop: R * 0.26, height: altarH, sides: 8, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, floorY + altarH, 0), radiusBottom: R * 0.28, radiusTop: R * 0.24, height: H * 0.03, sides: 8, slot: 2)

        let triBaseY = floorY + altarH + H * 0.03
        let triCrossY = floorY + colH * 0.72
        let triTipY = floorY + colH * 1.02
        // Central gilded haft rising vertically from altar
        b.addCylinderAlong(from: SIMD3(0, triBaseY, 0), to: SIMD3(0, triCrossY, 0), radiusA: R * 0.040, radiusB: R * 0.032, sides: 10, slot: 1)
        // Curved bronze trident crossbar
        let prongSpan = R * 0.24
        b.addCylinderAlong(from: SIMD3(-prongSpan, triCrossY, 0), to: SIMD3(prongSpan, triCrossY, 0), radiusA: R * 0.030, radiusB: R * 0.030, sides: 8, slot: 1)
        // Center main spear tine + flanking barbed side tines
        b.addCylinderAlong(from: SIMD3(0, triCrossY, 0), to: SIMD3(0, triTipY, 0), radiusA: R * 0.032, radiusB: 0.012, sides: 8, slot: 1)
        for sx in [-1.0, 1.0] {
            b.addCylinderAlong(from: SIMD3(sx * prongSpan, triCrossY, 0), to: SIMD3(sx * prongSpan * 1.06, triTipY - H * 0.04, 0), radiusA: R * 0.026, radiusB: 0.010, sides: 8, slot: 1)
        }
        // Floating radiant hexagonal crystal relic orb hovering right at trident heart!
        b.addOctaCrystal(center: SIMD3(0, triCrossY + H * 0.06, 0), radius: R * 0.13, halfHeight: R * 0.20, slot: 2)

        return try b.build()
    }

    // MARK: - 2. Sculpted Winged Guardian Dragon Monument Statue

    /// Generates a majestic sculpted winged Guardian Dragon Monument perched on a stepped octagonal plinth (Y = 0, facing +Z).
    /// Material slots:
    /// - Slot 0: Precious black fire-opal / jade / bronze sculpted dragon torso, tail, head & outstretched wings
    /// - Slot 1: 24k gilded bronze dragon horns, dorsal crest spines, wing-arm spars & plinth trim
    /// - Slot 2: Luminous glowing dragon eyes & radiant heart-chest crystal
    public static func guardianDragonStatue(
        height: Double = 3.8,
        wingspan: Double = 4.6
    ) throws -> MeshHandle {
        let H = max(1.8, min(height, 12.0))
        let WS = max(2.0, min(wingspan, 14.0))
        var b = Builder()

        let plinthH = H * 0.14
        let baseR = H * 0.34

        // 1. Stepped Octagonal Monument Pedestal
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), radiusBottom: baseR * 1.12, radiusTop: baseR * 1.04, height: plinthH * 0.55, sides: 8, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, plinthH * 0.55, 0), radiusBottom: baseR * 0.96, radiusTop: baseR * 0.88, height: plinthH * 0.45, sides: 8, slot: 1)

        // 2. Muscular Seated Dragon Haunches, Ribbed Chest & Sweeping Serpentine Tail
        let bodyBaseY = plinthH
        let chestCenter = SIMD3(0, bodyBaseY + H * 0.34, H * 0.04)
        // Haunches & lower torso
        b.addCylinderAlong(from: SIMD3(0, bodyBaseY + H * 0.08, -H * 0.08), to: chestCenter, radiusA: H * 0.15, radiusB: H * 0.18, sides: 10, slot: 0)
        // Proud forelegs gripping the front rim of the plinth
        for sx in [-1.0, 1.0] {
            let shoulder = chestCenter + SIMD3(sx * H * 0.13, -H * 0.02, H * 0.06)
            let paw = SIMD3(sx * H * 0.16, bodyBaseY + H * 0.03, H * 0.22)
            b.addCylinderAlong(from: shoulder, to: paw, radiusA: H * 0.062, radiusB: H * 0.048, sides: 8, slot: 0)
            b.addBox(center: paw + SIMD3(0, 0, H * 0.05), size: SIMD3(H * 0.10, H * 0.05, H * 0.12), slot: 1)
        }
        // Glowing heart-chest crystal inlaid in dragon sternum!
        b.addOctaCrystal(center: chestCenter + SIMD3(0, 0.02, H * 0.18), radius: H * 0.055, halfHeight: H * 0.085, slot: 2)

        // Sweeping S-curved serpentine tail curling around the pedestal
        let tailPts: [SIMD3<Double>] = [
            SIMD3(0, bodyBaseY + H * 0.09, -H * 0.10),
            SIMD3(-H * 0.22, bodyBaseY + H * 0.07, -H * 0.26),
            SIMD3(-H * 0.36, bodyBaseY + H * 0.09, -H * 0.04),
            SIMD3(-H * 0.28, bodyBaseY + H * 0.14,  H * 0.22),
            SIMD3(-H * 0.42, bodyBaseY + H * 0.24,  H * 0.34)
        ]
        for k in 0..<(tailPts.count - 1) {
            let r0 = H * (0.10 - Double(k) * 0.020)
            let r1 = H * (0.08 - Double(k) * 0.018)
            b.addCylinderAlong(from: tailPts[k], to: tailPts[k + 1], radiusA: r0, radiusB: max(r1, 0.015), sides: 8, slot: k == tailPts.count - 2 ? 1 : 0)
        }

        // 3. Proud Arched S-Curve Neck, Sculpted Fierce Head, Swept Golden Horns & Glowing Eyes!
        let neckMid = chestCenter + SIMD3(0, H * 0.20, -H * 0.02)
        let headPt  = chestCenter + SIMD3(0, H * 0.38,  H * 0.10)
        b.addCylinderAlong(from: chestCenter + SIMD3(0, H * 0.06, 0), to: neckMid, radiusA: H * 0.12, radiusB: H * 0.095, sides: 9, slot: 0)
        b.addCylinderAlong(from: neckMid, to: headPt, radiusA: H * 0.092, radiusB: H * 0.080, sides: 9, slot: 0)
        // Armored dragon cranium & tapered jaw snout facing +Z
        b.addBox(center: headPt + SIMD3(0, H * 0.02, H * 0.09), size: SIMD3(H * 0.14, H * 0.11, H * 0.24), pitch: 0.12, slot: 0)
        b.addBox(center: headPt + SIMD3(0, -H * 0.04, H * 0.08), size: SIMD3(H * 0.11, H * 0.05, H * 0.20), pitch: -0.14, slot: 0)
        // Twin swept-back gilded dragon horns & blazing eyes
        for sx in [-1.0, 1.0] {
            b.addCylinderAlong(
                from: headPt + SIMD3(sx * H * 0.055, H * 0.06, -H * 0.01),
                to: headPt + SIMD3(sx * H * 0.14, H * 0.20, -H * 0.22),
                radiusA: H * 0.028, radiusB: H * 0.008, sides: 7, slot: 1
            )
            // Glowing fierce eye jewels
            b.addBox(center: headPt + SIMD3(sx * H * 0.068, H * 0.035, H * 0.10), size: SIMD3(H * 0.028, H * 0.024, H * 0.045), slot: 2)
        }
        // Gilded dorsal crest spines along neck
        for k in 0..<4 {
            let t = Double(k) / 3.0
            let spBase = neckMid * (1.0 - t) + headPt * t + SIMD3(0, 0, -H * 0.07)
            b.addCylinderAlong(from: spBase, to: spBase + SIMD3(0, H * 0.05, -H * 0.08), radiusA: H * 0.022, radiusB: 0.006, sides: 5, slot: 1)
        }

        // 4. Dramatic Outstretched Articulated Dragon Spread Wings (Left & Right!)
        let halfSpan = WS * 0.5
        for sx in [-1.0, 1.0] {
            let wShoulder = chestCenter + SIMD3(sx * H * 0.12, H * 0.08, -H * 0.06)
            let wElbow    = chestCenter + SIMD3(sx * halfSpan * 0.48, H * 0.38, -H * 0.18)
            let wTip      = chestCenter + SIMD3(sx * halfSpan * 1.00, H * 0.56, -H * 0.08)
            // Gilded main wing arm bone spars
            b.addCylinderAlong(from: wShoulder, to: wElbow, radiusA: H * 0.042, radiusB: H * 0.032, sides: 8, slot: 1)
            b.addCylinderAlong(from: wElbow, to: wTip, radiusA: H * 0.032, radiusB: H * 0.014, sides: 8, slot: 1)
            // 4 fanned wing finger ribs + sculpted wing sail membranes spanning down from elbow/tip!
            let fingers: [(SIMD3<Double>, SIMD3<Double>)] = [
                (wElbow, chestCenter + SIMD3(sx * halfSpan * 0.36, -H * 0.08, -H * 0.24)),
                (wElbow, chestCenter + SIMD3(sx * halfSpan * 0.64,  H * 0.02, -H * 0.22)),
                (wElbow, chestCenter + SIMD3(sx * halfSpan * 0.86,  H * 0.20, -H * 0.18)),
                (wTip,   chestCenter + SIMD3(sx * halfSpan * 0.94,  H * 0.34, -H * 0.14))
            ]
            for (fA, fB) in fingers {
                b.addCylinderAlong(from: fA, to: fB, radiusA: H * 0.018, radiusB: H * 0.008, sides: 6, slot: 1)
                let mid = (fA + fB) * 0.5
                let len = simd_length(fB - fA)
                b.addBox(
                    center: mid,
                    size: SIMD3(halfSpan * 0.26, len * 0.92, H * 0.022),
                    yaw: sx * 0.20,
                    roll: -sx * 0.42,
                    slot: 0
                )
            }
        }

        return try b.build()
    }
}
