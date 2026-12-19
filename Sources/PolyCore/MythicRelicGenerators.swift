import Foundation
import simd

/// V6.6 Mythic Relics & Belle-Époque Pavilion Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum MythicRelicGenerators {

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
                let fx = px * cy + pz * sy
                let fy = py
                let fz = -px * sy + pz * cy
                positions.append(center + SIMD3(fx, fy, fz))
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
            sides: Int = 12,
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

        mutating func addSphere(
            center: SIMD3<Double>,
            radius: Double,
            rings: Int = 8,
            sectors: Int = 14,
            slot: UInt32
        ) {
            let r = max(radius, 1e-4)
            let nR = max(4, rings)
            let nS = max(6, sectors)
            let base = positions.count
            let topIdx = base
            positions.append(center + SIMD3(0, r, 0))
            for ri in 1..<nR {
                let phi = (Double(ri) / Double(nR)) * .pi
                let sp = sin(phi), cp = cos(phi)
                for si in 0..<nS {
                    let th = (Double(si) / Double(nS)) * 2.0 * .pi
                    positions.append(center + SIMD3(cos(th) * sp * r, cp * r, sin(th) * sp * r))
                }
            }
            let botIdx = positions.count
            positions.append(center + SIMD3(0, -r, 0))

            // Top cap triangles
            for si in 0..<nS {
                let next = (si + 1) % nS
                faces.append([topIdx, base + 1 + next, base + 1 + si])
                faceSlots.append(slot)
            }
            // Mid quads
            for ri in 0..<(nR - 2) {
                let row0 = base + 1 + ri * nS
                let row1 = row0 + nS
                for si in 0..<nS {
                    let next = (si + 1) % nS
                    faces.append([row0 + si, row0 + next, row1 + next, row1 + si])
                    faceSlots.append(slot)
                }
            }
            // Bottom cap triangles
            let lastRow = base + 1 + (nR - 2) * nS
            for si in 0..<nS {
                let next = (si + 1) % nS
                faces.append([botIdx, lastRow + si, lastRow + next])
                faceSlots.append(slot)
            }
        }

        /// Closed watertight torus band (rectangular or circular cross-section) oriented by Euler angles.
        mutating func addTorusRing(
            center: SIMD3<Double>,
            majorRadius: Double,
            minorRadius: Double,
            majorSegs: Int = 28,
            minorSegs: Int = 6,
            yaw: Double = 0.0,
            pitch: Double = 0.0,
            roll: Double = 0.0,
            slot: UInt32
        ) {
            let nM = max(8, majorSegs)
            let nm = max(4, minorSegs)
            let cy = cos(yaw), sy = sin(yaw)
            let cp = cos(pitch), sp = sin(pitch)
            let cr = cos(roll), sr = sin(roll)
            func xform(_ p: SIMD3<Double>) -> SIMD3<Double> {
                let rx = p.x * cr - p.y * sr
                let ry = p.x * sr + p.y * cr
                let rz = p.z
                let px = rx
                let py = ry * cp - rz * sp
                let pz = ry * sp + rz * cp
                return center + SIMD3(px * cy + pz * sy, py, -px * sy + pz * cy)
            }
            let base = positions.count
            for i in 0..<nM {
                let u = (Double(i) / Double(nM)) * 2.0 * .pi
                let cu = cos(u), su = sin(u)
                for j in 0..<nm {
                    let v = (Double(j) / Double(nm)) * 2.0 * .pi
                    let cv = cos(v), sv = sin(v)
                    let rad = majorRadius + minorRadius * cv
                    positions.append(xform(SIMD3(rad * cu, minorRadius * sv, rad * su)))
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

    // MARK: - 1. Monumental Renaissance Brass Celestial Astrolabe & Planetary Orrery

    /// Generates a monumental Celestial Brass Astrolabe & Planetary Orrery resting cleanly on Y = 0.
    /// Material slots:
    /// - Slot 0: Sculpted marble / Kintsugi ceramic / obsidian stepped pedestal plinth
    /// - Slot 1: Mirror-polished 24k brass meridian cradle, graduated ecliptic rings, orbital arms & finial
    /// - Slot 2: Radiant glowing solar core & luminous planetary jewel orbs
    public static func celestialAstrolabe(
        radius: Double = 1.35,
        height: Double = 3.4
    ) throws -> MeshHandle {
        let R = max(0.5, min(radius, 5.0))
        let H = max(1.4, min(height, 10.0))
        var b = Builder()

        let baseH = H * 0.24
        let orbCenter = SIMD3(0.0, baseH + R * 1.18, 0.0)

        // 1. Stepped Octagonal Museum Pedestal Base & Turned Brass Column
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), radiusBottom: R * 0.92, radiusTop: R * 0.84, height: baseH * 0.42, sides: 8, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, baseH * 0.42, 0), radiusBottom: R * 0.78, radiusTop: R * 0.66, height: baseH * 0.26, sides: 8, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, baseH * 0.68, 0), radiusBottom: R * 0.56, radiusTop: R * 0.36, height: baseH * 0.32, sides: 12, slot: 0)
        // Central vertical support spindle rising into lower meridian socket
        b.addCylinderAlong(from: SIMD3(0, baseH, 0), to: SIMD3(0, orbCenter.y - R * 0.96, 0), radiusA: R * 0.14, radiusB: R * 0.09, sides: 12, slot: 1)

        // 2. Three Nested Graduated Brass Ecliptic, Meridian & Zodiac Armillary Rings!
        // Outer vertical meridian ring
        b.addTorusRing(center: orbCenter, majorRadius: R * 1.00, minorRadius: R * 0.055, majorSegs: 32, minorSegs: 6, pitch: .pi * 0.5, slot: 1)
        // Tilted ecliptic zodiac band (23.5° axial tilt)
        b.addTorusRing(center: orbCenter, majorRadius: R * 0.88, minorRadius: R * 0.048, majorSegs: 28, minorSegs: 6, yaw: 0.45, pitch: 0.42, slot: 1)
        // Inner counter-tilted colure ring
        b.addTorusRing(center: orbCenter, majorRadius: R * 0.72, minorRadius: R * 0.038, majorSegs: 26, minorSegs: 6, yaw: -0.78, pitch: 1.18, roll: 0.35, slot: 1)
        // Equatorial compass horizon ring
        b.addTorusRing(center: orbCenter, majorRadius: R * 1.04, minorRadius: R * 0.042, majorSegs: 32, minorSegs: 6, slot: 1)

        // 4 cardinal brass support struts tying horizon ring to pedestal collar
        for i in 0..<4 {
            let a = Double(i) * .pi * 0.5 + .pi * 0.25
            let pBot = SIMD3(cos(a) * R * 0.50, baseH * 0.96, sin(a) * R * 0.50)
            let pTop = orbCenter + SIMD3(cos(a) * R * 1.02, 0.0, sin(a) * R * 1.02)
            b.addCylinderAlong(from: pBot, to: pTop, radiusA: R * 0.042, radiusB: R * 0.032, sides: 8, slot: 1)
        }

        // Diagonal polar axis needle + apex celestial finial spire
        let axisDir = simd_normalize(SIMD3<Double>(0.24, 0.92, 0.28))
        b.addCylinderAlong(from: orbCenter - axisDir * (R * 1.08), to: orbCenter + axisDir * (R * 1.24), radiusA: R * 0.022, radiusB: R * 0.016, sides: 8, slot: 1)
        b.addFrustumY(centerBottom: orbCenter + SIMD3(0, R * 1.02, 0), radiusBottom: R * 0.09, radiusTop: R * 0.012, height: R * 0.38, sides: 8, slot: 1)

        // 3. Radiant Solar Core Sphere + Four Orbiting Planetary Spheres (including Ringed Saturn!)
        b.addSphere(center: orbCenter, radius: R * 0.24, rings: 10, sectors: 16, slot: 2)
        let planets: [(angle: Double, dist: Double, yOff: Double, pRad: Double, hasRing: Bool)] = [
            (0.6,  R * 0.44,  R * 0.14, R * 0.085, false),
            (2.2,  R * 0.58, -R * 0.12, R * 0.115, true),
            (3.9,  R * 0.52,  R * 0.20, R * 0.095, false),
            (5.3,  R * 0.64, -R * 0.18, R * 0.080, false)
        ]
        for pl in planets {
            let pPos = orbCenter + SIMD3(cos(pl.angle) * pl.dist, pl.yOff, sin(pl.angle) * pl.dist)
            b.addCylinderAlong(from: orbCenter, to: pPos, radiusA: R * 0.016, radiusB: R * 0.012, sides: 6, slot: 1)
            b.addSphere(center: pPos, radius: pl.pRad, rings: 7, sectors: 12, slot: pl.hasRing ? 0 : 2)
            if pl.hasRing {
                b.addTorusRing(center: pPos, majorRadius: pl.pRad * 1.75, minorRadius: pl.pRad * 0.16, majorSegs: 18, minorSegs: 5, pitch: 0.38, roll: 0.22, slot: 1)
            }
        }

        return try b.build()
    }

    // MARK: - 2. Ornate Belle-Époque / Parisian Grand Carousel Pavilion

    /// Generates an ornate Victorian / Parisian Grand Carousel Pavilion resting solidly on Y = 0.
    /// Material slots:
    /// - Slot 0: Crimson-and-ivory scalloped tent canopy, turntable deck & stylized carousel steeds
    /// - Slot 1: Gilded brass twisted poles, cornice crown, central organ trim & rooftop finial spire
    /// - Slot 2: Warm incandescent carnival Edison marquee bulbs & illuminated organ mirrors
    public static func victorianCarousel(
        radius: Double = 3.2,
        height: Double = 4.8
    ) throws -> MeshHandle {
        let R = max(1.5, min(radius, 9.0))
        let H = max(2.4, min(height, 12.0))
        var b = Builder()

        let deckH = H * 0.10
        let poleBotY = deckH
        let corniceY = H * 0.62
        let roofH = H * 0.32

        // 1. Raised 12-Sided Carousel Platform Deck & Perimeter Step Rim
        b.addFrustumY(centerBottom: SIMD3(0, 0, 0), radiusBottom: R * 1.05, radiusTop: R * 1.02, height: deckH * 0.55, sides: 12, slot: 1)
        b.addFrustumY(centerBottom: SIMD3(0, deckH * 0.55, 0), radiusBottom: R * 0.99, radiusTop: R * 0.99, height: deckH * 0.45, sides: 12, slot: 0)

        // 2. Central Octagonal Gilded Band-Organ Column with Warm Glowing Mirror Panels
        let colR = R * 0.28
        b.addFrustumY(centerBottom: SIMD3(0, deckH, 0), radiusBottom: colR * 1.08, radiusTop: colR, height: corniceY - deckH, sides: 8, slot: 1)
        for i in 0..<8 {
            let a = (Double(i) + 0.5) / 8.0 * 2.0 * .pi
            b.addBox(
                center: SIMD3(cos(a) * colR * 1.03, (deckH + corniceY) * 0.50, sin(a) * colR * 1.03),
                size: SIMD3(colR * 0.54, (corniceY - deckH) * 0.62, 0.05),
                yaw: -a + .pi * 0.5,
                slot: 2
            )
        }

        // 3. Eight Gleaming Brass Poles & Eight Prancing Stylized Carousel Steeds (Alternating High/Low!)
        let ringR = R * 0.68
        for i in 0..<8 {
            let a = (Double(i) / 8.0) * 2.0 * .pi
            let px = cos(a) * ringR
            let pz = sin(a) * ringR
            b.addCylinderAlong(from: SIMD3(px, poleBotY, pz), to: SIMD3(px, corniceY, pz), radiusA: R * 0.022, radiusB: R * 0.022, sides: 8, slot: 1)

            // Stylized Prancing Carousel Horse facing tangentially forward around carousel
            let horseY = deckH + (corniceY - deckH) * ((i % 2 == 0) ? 0.44 : 0.30)
            let tangentYaw = -a // tangential forward direction
            let horseCenter = SIMD3(px, horseY, pz)
            let tangentDir = SIMD3(-sin(a), 0.0, cos(a))
            // Sculpted barrel torso + gilded saddle blanket
            b.addBox(center: horseCenter, size: SIMD3(R * 0.12, R * 0.14, R * 0.34), yaw: tangentYaw, slot: 0)
            b.addBox(center: horseCenter + SIMD3(0, R * 0.06, 0), size: SIMD3(R * 0.135, R * 0.05, R * 0.16), yaw: tangentYaw, slot: 1)
            // Arched neck & proud head
            let neckBase = horseCenter + tangentDir * (R * 0.14) + SIMD3(0, R * 0.06, 0)
            let headPt = neckBase + tangentDir * (R * 0.10) + SIMD3(0, R * 0.17, 0)
            b.addCylinderAlong(from: neckBase, to: headPt, radiusA: R * 0.055, radiusB: R * 0.042, sides: 8, slot: 0)
            b.addBox(center: headPt + tangentDir * (R * 0.06), size: SIMD3(R * 0.075, R * 0.075, R * 0.15), yaw: tangentYaw, pitch: 0.32, slot: 0)
            // Prancing front & rear legs + sweeping tail
            b.addCylinderAlong(from: horseCenter + tangentDir * (R * 0.12), to: horseCenter + tangentDir * (R * 0.24) + SIMD3(0, -R * 0.16, 0), radiusA: R * 0.024, radiusB: R * 0.018, sides: 6, slot: 0)
            b.addCylinderAlong(from: horseCenter - tangentDir * (R * 0.13), to: horseCenter - tangentDir * (R * 0.22) + SIMD3(0, -R * 0.19, 0), radiusA: R * 0.026, radiusB: R * 0.018, sides: 6, slot: 0)
            b.addCylinderAlong(from: horseCenter - tangentDir * (R * 0.16), to: horseCenter - tangentDir * (R * 0.28) + SIMD3(0, -R * 0.08, 0), radiusA: R * 0.028, radiusB: R * 0.014, sides: 6, slot: 1)
        }

        // 4. Ornate Scalloped Cornice Drum, 24 Warm Incandescent Marquee Bulbs & Conical Striped Tent Canopy!
        let corniceH = H * 0.10
        b.addFrustumY(centerBottom: SIMD3(0, corniceY, 0), radiusBottom: R * 1.06, radiusTop: R * 1.08, height: corniceH, sides: 12, slot: 1)
        // 24 glowing carnival marquee bulbs around cornice rim
        for i in 0..<24 {
            let a = (Double(i) / 24.0) * 2.0 * .pi
            let bx = cos(a) * R * 1.08
            let bz = sin(a) * R * 1.08
            b.addSphere(center: SIMD3(bx, corniceY + corniceH * 0.50, bz), radius: R * 0.045, rings: 5, sectors: 8, slot: 2)
        }
        // Conical Pavilion Tent Canopy Roof + Gilded Meridian Roof Ribs + Crown Finial Spire
        let roofBaseY = corniceY + corniceH
        b.addFrustumY(centerBottom: SIMD3(0, roofBaseY, 0), radiusBottom: R * 1.08, radiusTop: R * 0.12, height: roofH, sides: 12, slot: 0)
        for i in 0..<12 {
            let a = (Double(i) / 12.0) * 2.0 * .pi
            b.addCylinderAlong(
                from: SIMD3(cos(a) * R * 1.08, roofBaseY, sin(a) * R * 1.08),
                to: SIMD3(cos(a) * R * 0.12, roofBaseY + roofH, sin(a) * R * 0.12),
                radiusA: R * 0.024, radiusB: R * 0.018, sides: 6, slot: 1
            )
        }
        // Apex gilded crown cupola + pennant finial spire + top glow orb
        b.addFrustumY(centerBottom: SIMD3(0, roofBaseY + roofH - 0.04, 0), radiusBottom: R * 0.18, radiusTop: R * 0.03, height: H * 0.14, sides: 10, slot: 1)
        b.addSphere(center: SIMD3(0, roofBaseY + roofH + H * 0.14, 0), radius: R * 0.075, rings: 6, sectors: 10, slot: 2)

        return try b.build()
    }
}
