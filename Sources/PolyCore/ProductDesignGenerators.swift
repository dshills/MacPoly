import Foundation
import simd

// MARK: - V3.3 Product & Interior Design Parametric Generators

public enum ProductDesignGenerators {

    /// Internal helper: appends a closed revolved solid around the Y axis from an ordered (r, y) outer-to-inner contour.
    /// `profileRY` must start at the bottom center/rim and end at the top center/rim; open endpoints with r > 1e-5 are capped cleanly.
    private static func appendRevolvedProfile(
        center: SIMD3<Double>,
        profileRY: [(r: Double, y: Double)],
        sides: Int,
        slot: UInt32,
        smooth: Bool,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        guard profileRY.count >= 2 else { return }
        let n = max(8, sides)
        let step = (2.0 * .pi) / Double(n)

        var rings: [[UInt32]] = []
        var isPole: [Bool] = []
        for (rad, y) in profileRY {
            if rad <= 1e-5 {
                let idx = UInt32(positions.count)
                positions.append(SIMD3<Double>(center.x, center.y + y, center.z))
                rings.append([idx])
                isPole.append(true)
            } else {
                var ring: [UInt32] = []
                ring.reserveCapacity(n)
                for i in 0..<n {
                    let a = Double(i) * step
                    ring.append(UInt32(positions.count))
                    positions.append(SIMD3<Double>(center.x + rad * cos(a), center.y + y, center.z - rad * sin(a)))
                }
                rings.append(ring)
                isPole.append(false)
            }
        }

        let minY = profileRY.map(\.y).min() ?? 0.0
        let spanY = max(1e-4, (profileRY.map(\.y).max() ?? 1.0) - minY)

        func uvFor(_ idx: UInt32, _ ringPos: Double) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(ringPos), Float((p.y - center.y - minY) / spanY))
        }

        // If first profile point is not a pole, cap bottom (-Y)
        if !isPole[0] {
            let rev = Array(rings[0].reversed())
            faceCounts.append(UInt32(n))
            faceSlots.append(slot)
            faceSmooth.append(false)
            faceIndices.append(contentsOf: rev)
            for (k, idx) in rev.enumerated() {
                cornerUVs.append(uvFor(idx, Double(k) / Double(n)))
            }
        }

        for k in 0..<(rings.count - 1) {
            let pA = isPole[k]
            let pB = isPole[k + 1]
            if pA && pB { continue }
            if pA {
                // Bottom pole -> ring
                let pole = rings[k][0]
                let hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3)
                    faceSlots.append(slot)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [pole, hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [
                        uvFor(pole, Double(i) / Double(n)),
                        uvFor(hi[next], Double(i + 1) / Double(n)),
                        uvFor(hi[i], Double(i) / Double(n))
                    ])
                }
            } else if pB {
                // Ring -> top pole
                let lo = rings[k]
                let pole = rings[k + 1][0]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3)
                    faceSlots.append(slot)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], pole])
                    cornerUVs.append(contentsOf: [
                        uvFor(lo[i], Double(i) / Double(n)),
                        uvFor(lo[next], Double(i + 1) / Double(n)),
                        uvFor(pole, Double(i) / Double(n))
                    ])
                }
            } else {
                let lo = rings[k]
                let hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(4)
                    faceSlots.append(slot)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [
                        uvFor(lo[i], Double(i) / Double(n)),
                        uvFor(lo[next], Double(i + 1) / Double(n)),
                        uvFor(hi[next], Double(i + 1) / Double(n)),
                        uvFor(hi[i], Double(i) / Double(n))
                    ])
                }
            }
        }

        // If last profile point is not a pole, cap top (+Y)
        if !isPole[rings.count - 1] {
            let top = rings[rings.count - 1]
            faceCounts.append(UInt32(n))
            faceSlots.append(slot)
            faceSmooth.append(false)
            faceIndices.append(contentsOf: top)
            for (k, idx) in top.enumerated() {
                cornerUVs.append(uvFor(idx, Double(k) / Double(n)))
            }
        }
    }

    /// Helper: appends a watertight oriented tapered cylinder/strut from `p0` to `p1`.
    private static func appendOrientedCylinder(
        from p0: SIMD3<Double>,
        to p1: SIMD3<Double>,
        r0: Double,
        r1: Double,
        sides: Int,
        slot: UInt32,
        smooth: Bool,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) {
        let axis = p1 - p0
        let len = simd_length(axis)
        guard len > 1e-6 else { return }
        let up = axis / len
        let ref = abs(up.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        let right = simd_normalize(simd_cross(up, ref))
        let fwd = simd_normalize(simd_cross(right, up))

        let n = max(6, sides)
        let step = (2.0 * .pi) / Double(n)
        var ring0: [UInt32] = []
        var ring1: [UInt32] = []
        for i in 0..<n {
            let a = Double(i) * step
            let dir = right * cos(a) + fwd * sin(a)
            ring0.append(UInt32(positions.count)); positions.append(p0 + dir * r0)
            ring1.append(UInt32(positions.count)); positions.append(p1 + dir * r1)
        }
        // Bottom cap (-up)
        faceCounts.append(UInt32(n)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: ring0)
        for i in 0..<n { cornerUVs.append(SIMD2<Float>(Float(i) / Float(n), 0)) }
        // Side quads (note right x fwd = -up? Let's verify: right = up x ref, fwd = right x up -> right x fwd = right x (right x up) = -up; so (r0[i], r1[i], r1[next], r0[next]) is outward!)
        for i in 0..<n {
            let next = (i + 1) % n
            faceCounts.append(4); faceSlots.append(slot); faceSmooth.append(smooth)
            faceIndices.append(contentsOf: [ring0[i], ring1[i], ring1[next], ring0[next]])
            cornerUVs.append(contentsOf: [
                SIMD2<Float>(Float(i) / Float(n), 0),
                SIMD2<Float>(Float(i) / Float(n), 1),
                SIMD2<Float>(Float(i + 1) / Float(n), 1),
                SIMD2<Float>(Float(i + 1) / Float(n), 0)
            ])
        }
        // Top cap (+up)
        let topRev = Array(ring1.reversed())
        faceCounts.append(UInt32(n)); faceSlots.append(slot); faceSmooth.append(false)
        faceIndices.append(contentsOf: topRev)
        for i in 0..<n { cornerUVs.append(SIMD2<Float>(Float(i) / Float(n), 1)) }
    }

    /// Helper: appends a watertight smooth rounded pillow/cushion box centered at `center` with optional Euler rotation.
    private static func appendRoundedCushion(
        center: SIMD3<Double>,
        width: Double,
        height: Double,
        depth: Double,
        bevel: Double,
        pitchRadians: Double = 0.0,
        slot: UInt32,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSlots: inout [UInt32],
        faceSmooth: inout [Bool]
    ) throws {
        let box = try ParametricMeshGenerators.roundedBox(
            width: width,
            height: height,
            depth: depth,
            bevelRadius: bevel,
            segments: 2
        )
        let cp = cos(pitchRadians)
        let sp = sin(pitchRadians)
        let baseIdx = UInt32(positions.count)
        let verts = box.vertices
        let corners = box.corners
        var idToIdx: [UInt64: UInt32] = [:]
        idToIdx.reserveCapacity(verts.count)
        for (i, v) in verts.enumerated() {
            let p = SIMD3<Double>(v.position.x, v.position.y, v.position.z)
            let rotP = SIMD3<Double>(p.x, p.y * cp - p.z * sp, p.y * sp + p.z * cp) + center
            positions.append(rotP)
            idToIdx[v.id] = baseIdx + UInt32(i)
        }
        for f in box.faces {
            guard f.cornerCount >= 3 else { continue }
            faceCounts.append(f.cornerCount)
            faceSlots.append(slot)
            faceSmooth.append(true)
            let start = Int(f.cornerStart)
            let end = start + Int(f.cornerCount)
            for ci in start..<end {
                let c = corners[ci]
                let vIdx = idToIdx[c.vertexID] ?? baseIdx
                faceIndices.append(vIdx)
                cornerUVs.append(SIMD2<Float>(c.uv.x, c.uv.y))
            }
        }
    }

    private static func finalizeMesh(
        id: MeshID,
        positions: [SIMD3<Double>],
        faceCounts: [UInt32],
        faceIndices: [UInt32],
        cornerUVs: [SIMD2<Float>],
        faceSlots: [UInt32],
        faceSmooth: [Bool]
    ) throws -> MeshHandle {
        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let smoothIDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSmooth.count && faceSmooth[idx]) ? f.id : nil
        }
        if !smoothIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh) ?? mesh
        }
        let slot1IDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? f.id : nil
        }
        if !slot1IDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh) ?? mesh
        }
        return mesh
    }

    // MARK: - 1. Thin-Walled Crystal Wine Glass (Watertight Hollow Goblet)

    /// Generates a watertight, thin-walled crystal wine goblet resting cleanly on `Y = 0` with hollow interior bowl for true dielectric refraction.
    public static func wineGlass(
        id: MeshID = MeshID(),
        height: Double = 0.24,
        bowlRadius: Double = 0.048,
        stemHeight: Double = 0.105,
        footRadius: Double = 0.042,
        wallThickness: Double = 0.0028,
        segments: Int = 32
    ) throws -> MeshHandle {
        let h = max(0.08, height)
        let rBowl = max(0.02, bowlRadius)
        let yStemTop = max(0.03, min(h * 0.62, stemHeight))
        let rFoot = max(0.015, footRadius)
        let rStem = max(0.003, min(rFoot * 0.22, rBowl * 0.14))
        let wall = max(0.0012, min(rBowl * 0.18, wallThickness))
        let bowlH = max(0.03, h - yStemTop)

        // Single continuous closed outer-to-inner revolution contour from bottom center pole (0, 0) up outer wall,
        // over the rounded rim lip, and down inside the hollow bowl cavity back to the inner bowl floor pole (0, yBowlFloor)!
        let profile: [(r: Double, y: Double)] = [
            (0.0,               0.0),
            (rFoot,             0.0),
            (rFoot,             h * 0.018),
            (rFoot * 0.55,      h * 0.032),
            (rStem * 1.45,      h * 0.055),
            (rStem,             yStemTop * 0.45),
            (rStem * 1.10,      yStemTop * 0.92),
            (rBowl * 0.48,      yStemTop + bowlH * 0.08),
            (rBowl * 0.88,      yStemTop + bowlH * 0.26),
            (rBowl * 1.00,      yStemTop + bowlH * 0.48),
            (rBowl * 0.96,      yStemTop + bowlH * 0.72),
            (rBowl * 0.84,      h - wall * 0.5),
            (rBowl * 0.84 - wall * 0.5, h),
            (rBowl * 0.84 - wall,       h - wall * 0.5),
            (rBowl * 0.96 - wall,       yStemTop + bowlH * 0.72),
            (rBowl * 1.00 - wall,       yStemTop + bowlH * 0.48),
            (rBowl * 0.88 - wall,       yStemTop + bowlH * 0.26),
            (rBowl * 0.42 - wall * 0.6, yStemTop + bowlH * 0.11),
            (0.0,                       yStemTop + bowlH * 0.07)
        ]

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        appendRevolvedProfile(
            center: .zero,
            profileRY: profile,
            sides: max(16, min(64, segments)),
            slot: 0,
            smooth: true,
            positions: &positions,
            faceCounts: &faceCounts,
            faceIndices: &faceIndices,
            cornerUVs: &cornerUVs,
            faceSlots: &faceSlots,
            faceSmooth: &faceSmooth
        )

        return try finalizeMesh(
            id: id,
            positions: positions,
            faceCounts: faceCounts,
            faceIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceSlots: faceSlots,
            faceSmooth: faceSmooth
        )
    }

    // MARK: - 2. Mid-Century Modern Lounge Chair (2 Slots: 0=WoodFrame, 1=Upholstery)

    /// Generates a watertight Mid-Century Modern lounge chair resting on `Y = 0` with splayed tapered wood legs, sculpted armrests, and tufted upholstery cushions.
    public static func midCenturyChair(
        id: MeshID = MeshID(),
        seatWidth: Double = 0.72,
        seatDepth: Double = 0.68,
        seatHeight: Double = 0.42,
        backHeight: Double = 0.84
    ) throws -> MeshHandle {
        let w = max(0.45, seatWidth)
        let d = max(0.45, seatDepth)
        let sh = max(0.30, seatHeight)
        let bh = max(sh + 0.25, backHeight)
        let halfW = w * 0.5
        let halfD = d * 0.5

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        // 1. Four splayed tapered walnut legs descending cleanly to Y = 0 (Slot 0)
        let legSpreadX = halfW * 0.88
        let legSpreadZ = halfD * 0.86
        let legTopX = halfW * 0.74
        let legTopZ = halfD * 0.72
        let legPairs: [(SIMD3<Double>, SIMD3<Double>)] = [
            (SIMD3(-legSpreadX, 0.0,  legSpreadZ), SIMD3(-legTopX, sh - 0.03,  legTopZ)),
            (SIMD3( legSpreadX, 0.0,  legSpreadZ), SIMD3( legTopX, sh - 0.03,  legTopZ)),
            (SIMD3(-legSpreadX, 0.0, -legSpreadZ), SIMD3(-legTopX, sh - 0.05, -legTopZ)),
            (SIMD3( legSpreadX, 0.0, -legSpreadZ), SIMD3( legTopX, sh - 0.05, -legTopZ))
        ]
        for (bot, top) in legPairs {
            appendOrientedCylinder(
                from: bot, to: top, r0: 0.017, r1: 0.027, sides: 14, slot: 0, smooth: true,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }

        // Cross stretchers & sculpted mid-century armrests (Slot 0)
        appendOrientedCylinder(
            from: SIMD3(-legTopX, sh - 0.04, legTopZ), to: SIMD3(legTopX, sh - 0.04, legTopZ),
            r0: 0.022, r1: 0.022, sides: 12, slot: 0, smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        appendOrientedCylinder(
            from: SIMD3(-legTopX, sh - 0.05, -legTopZ), to: SIMD3(legTopX, sh - 0.05, -legTopZ),
            r0: 0.022, r1: 0.022, sides: 12, slot: 0, smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        let armY = sh + 0.19
        for sx in [-1.0, 1.0] {
            let ax = sx * (halfW * 0.90)
            // Front armrest post
            appendOrientedCylinder(
                from: SIMD3(sx * legTopX, sh - 0.02, legTopZ * 0.85), to: SIMD3(ax, armY, legTopZ * 0.88),
                r0: 0.020, r1: 0.018, sides: 12, slot: 0, smooth: true,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
            // Rear armrest post
            appendOrientedCylinder(
                from: SIMD3(sx * legTopX, sh - 0.04, -legTopZ * 0.85), to: SIMD3(ax, armY - 0.02, -legTopZ * 0.82),
                r0: 0.020, r1: 0.018, sides: 12, slot: 0, smooth: true,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
            // Sculpted horizontal wooden armrest rail
            appendOrientedCylinder(
                from: SIMD3(ax, armY - 0.02, -legTopZ * 0.90), to: SIMD3(ax, armY, legTopZ * 0.96),
                r0: 0.024, r1: 0.022, sides: 14, slot: 0, smooth: true,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
            )
        }

        // 2. Plush Contoured Seat Cushion & Angled Backrest Cushion (Slot 1: Upholstery)
        try appendRoundedCushion(
            center: SIMD3<Double>(0.0, sh + 0.045, 0.02),
            width: w * 0.86,
            height: 0.14,
            depth: d * 0.88,
            bevel: 0.055,
            pitchRadians: -0.06,
            slot: 1,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        let backSpan = bh - sh
        try appendRoundedCushion(
            center: SIMD3<Double>(0.0, sh + backSpan * 0.54, -halfD * 0.68),
            width: w * 0.84,
            height: backSpan * 0.92,
            depth: 0.13,
            bevel: 0.055,
            pitchRadians: -0.24,
            slot: 1,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        return try finalizeMesh(
            id: id,
            positions: positions,
            faceCounts: faceCounts,
            faceIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceSlots: faceSlots,
            faceSmooth: faceSmooth
        )
    }

    // MARK: - 3. Spun-Brass Dome Pendant Lamp (2 Slots: 0=SpunMetal, 1=WarmEdisonBulb)

    /// Generates a watertight designer pendant lamp fixture with ceiling canopy, suspension rod, thin-walled spun-metal dome shade, and glowing Edison bulb core.
    public static func pendantLamp(
        id: MeshID = MeshID(),
        shadeRadius: Double = 0.28,
        shadeHeight: Double = 0.22,
        cordLength: Double = 0.95,
        segments: Int = 32
    ) throws -> MeshHandle {
        let r = max(0.08, shadeRadius)
        let sh = max(0.08, shadeHeight)
        let cord = max(0.15, cordLength)
        let wall = max(0.006, r * 0.032)

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        // 1. Thin-walled spun-metal dome shade (Slot 0), origin at bottom rim of shade (Y = 0), extending up to Y = sh + cord
        var shadeProfile: [(r: Double, y: Double)] = []
        let domeSteps = 8
        // Inner ceiling of dome -> down inner curve -> over rim lip -> up outer curve -> top collar
        shadeProfile.append((0.0, sh - wall))
        for i in 1...domeSteps {
            let t = Double(i) / Double(domeSteps) // 0 (apex) -> 1 (rim)
            let theta = t * (.pi * 0.5)
            shadeProfile.append(((r - wall) * sin(theta), (sh - wall) * cos(theta)))
        }
        shadeProfile.append((r, 0.0))
        for i in stride(from: domeSteps - 1, through: 1, by: -1) {
            let t = Double(i) / Double(domeSteps)
            let theta = t * (.pi * 0.5)
            shadeProfile.append((r * sin(theta), sh * cos(theta)))
        }
        shadeProfile.append((r * 0.16, sh + 0.05))
        shadeProfile.append((0.0, sh + 0.05))

        appendRevolvedProfile(
            center: .zero,
            profileRY: shadeProfile,
            sides: max(16, min(64, segments)),
            slot: 0,
            smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // 2. Suspension stem rod + ceiling canopy (Slot 0)
        appendOrientedCylinder(
            from: SIMD3(0, sh + 0.04, 0), to: SIMD3(0, sh + cord, 0),
            r0: 0.009, r1: 0.009, sides: 12, slot: 0, smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )
        appendRevolvedProfile(
            center: SIMD3(0, sh + cord - 0.04, 0),
            profileRY: [(0.0, 0.0), (0.065, 0.0), (0.085, 0.04), (0.0, 0.04)],
            sides: 20,
            slot: 0,
            smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        // 3. Glowing Warm Edison Bulb nestled cleanly inside the dome shade (Slot 1)
        let bulbR = min(r * 0.28, sh * 0.34)
        let bulbCenterY = sh * 0.36
        var bulbProfile: [(r: Double, y: Double)] = []
        let bSteps = 10
        for i in 0...bSteps {
            let t = Double(i) / Double(bSteps)
            let a = -.pi * 0.5 + t * .pi
            bulbProfile.append((max(0.0, bulbR * cos(a)), bulbCenterY + bulbR * 1.15 * sin(a)))
        }
        appendRevolvedProfile(
            center: .zero,
            profileRY: bulbProfile,
            sides: 20,
            slot: 1,
            smooth: true,
            positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
            cornerUVs: &cornerUVs, faceSlots: &faceSlots, faceSmooth: &faceSmooth
        )

        return try finalizeMesh(
            id: id,
            positions: positions,
            faceCounts: faceCounts,
            faceIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceSlots: faceSlots,
            faceSmooth: faceSmooth
        )
    }
}
