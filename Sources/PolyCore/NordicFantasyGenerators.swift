import Foundation
import simd

/// V6.5 Nordic Maritime & Forest Fantasy Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum NordicFantasyGenerators {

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
                [0, 3, 2, 1],
                [4, 5, 6, 7],
                [0, 1, 5, 4],
                [3, 7, 6, 2],
                [0, 4, 7, 3],
                [1, 2, 6, 5]
            ]
            for q in quads {
                faces.append(q.map { base + $0 })
                faceSlots.append(slot)
            }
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

        /// Watertight triangular roof gable prism along Z from z0 to z1 with ridge height `ridgeH` above `baseY`.
        mutating func addGablePrismZ(
            centerX: Double,
            baseY: Double,
            halfWidth: Double,
            ridgeH: Double,
            z0: Double,
            z1: Double,
            slot: UInt32
        ) {
            let base = positions.count
            let pts: [SIMD3<Double>] = [
                SIMD3(centerX - halfWidth, baseY, z0),
                SIMD3(centerX + halfWidth, baseY, z0),
                SIMD3(centerX, baseY + ridgeH, z0),
                SIMD3(centerX - halfWidth, baseY, z1),
                SIMD3(centerX + halfWidth, baseY, z1),
                SIMD3(centerX, baseY + ridgeH, z1)
            ]
            positions.append(contentsOf: pts)
            let polyFaces: [[Int]] = [
                [0, 2, 1],          // -Z gable triangle
                [3, 4, 5],          // +Z gable triangle
                [0, 1, 4, 3],       // bottom soffit
                [1, 2, 5, 4],       // +X slope
                [2, 0, 3, 5]        // -X slope
            ]
            for f in polyFaces {
                faces.append(f.map { base + $0 })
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

    // MARK: - 1. Norse Dragon-Prow Viking Longship (Drakkar)

    /// Generates an iconic clinker-built Norse Dragon-Prow Viking Longship resting at waterline Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Dark tarred oak clinker hull, deck planks, rowing oars & mast
    /// - Slot 1: Burnished bronze/gold dragon figurehead crest, shield bosses & mast rings
    /// - Slot 2: Billowing striped square Viking sail & painted round shield faces
    public static func vikingLongship(
        length: Double = 7.8,
        beam: Double = 1.85
    ) throws -> MeshHandle {
        let L = max(3.5, min(length, 20.0))
        let B = max(0.9, min(beam, 6.0))
        let halfL = L * 0.5
        let halfB = B * 0.5
        var b = Builder()

        // 1. Sweeping Double-Ended Clinker Hull Sections (11 hull ribs rising smoothly toward bow & stern)
        let segs = 11
        let dz = (L * 0.82) / Double(segs)
        for i in 0..<segs {
            let t = (Double(i) + 0.5) / Double(segs) * 2.0 - 1.0 // -1..+1
            let z = t * halfL * 0.82
            let widthFactor = max(0.14, cos(t * .pi * 0.47))
            let sheerY = 0.08 + 0.36 * pow(abs(t), 2.2)
            let localW = B * widthFactor
            let hullH = 0.52 + 0.24 * pow(abs(t), 1.8)
            // Keel + bottom floor strake
            b.addBox(center: SIMD3(0, sheerY + hullH * 0.18, z), size: SIMD3(localW * 0.68, hullH * 0.36, dz * 1.06), slot: 0)
            // Port & Starboard flared clinker strake walls
            let wallH = hullH * 0.72
            let wallY = sheerY + hullH * 0.54
            for sign in [-1.0, 1.0] {
                b.addBox(
                    center: SIMD3(sign * localW * 0.44, wallY, z),
                    size: SIMD3(0.08, wallH, dz * 1.08),
                    roll: sign * 0.24,
                    slot: 0
                )
                // Carved gilded gunwale rail trim
                b.addBox(
                    center: SIMD3(sign * localW * 0.49, wallY + wallH * 0.48, z),
                    size: SIMD3(0.06, 0.07, dz * 1.08),
                    slot: 1
                )
            }
            // Interior rowing thwart bench every other section
            if i >= 2 && i <= segs - 3 && i % 2 == 0 {
                b.addBox(center: SIMD3(0, sheerY + hullH * 0.52, z), size: SIMD3(localW * 0.82, 0.055, 0.22), slot: 0)
            }
        }
        // Central heavy keel timber running full waterline length
        b.addBox(center: SIMD3(0, 0.06, 0.0), size: SIMD3(0.14, 0.12, L * 0.84), slot: 0)

        // 2. Dramatic Upturned Sculpted Dragon Prow (+Z) & Curled Dragon Tail Stern (-Z)
        let prowPts: [SIMD3<Double>] = [
            SIMD3(0, 0.36, halfL * 0.72),
            SIMD3(0, 0.88, halfL * 0.89),
            SIMD3(0, 1.52, halfL * 0.96),
            SIMD3(0, 2.02, halfL * 0.90),
            SIMD3(0, 2.22, halfL * 0.98)
        ]
        for k in 0..<(prowPts.count - 1) {
            let r0 = 0.13 - Double(k) * 0.014
            let r1 = 0.116 - Double(k) * 0.014
            b.addCylinderAlong(from: prowPts[k], to: prowPts[k + 1], radiusA: r0, radiusB: r1, sides: 8, slot: 0)
        }
        // Sculpted Dragon Head Snout, Open Jaw & Gilded Dorsal Mane Spikes (tightly joined to neck tip)
        let headBase = prowPts[prowPts.count - 1]
        b.addBox(center: headBase + SIMD3(0, 0.04, 0.14), size: SIMD3(0.20, 0.18, 0.36), pitch: 0.12, slot: 1)
        b.addBox(center: headBase + SIMD3(0, -0.07, 0.11), size: SIMD3(0.15, 0.09, 0.26), pitch: -0.22, slot: 1)
        // Curved dragon horns & gilded dorsal fin crest
        for sx in [-1.0, 1.0] {
            b.addCylinderAlong(
                from: headBase + SIMD3(sx * 0.07, 0.10, -0.02),
                to: headBase + SIMD3(sx * 0.16, 0.30, -0.20),
                radiusA: 0.032, radiusB: 0.012, sides: 6, slot: 1
            )
        }
        // Stern curled dragon tail spire (-Z)
        let sternPts: [SIMD3<Double>] = [
            SIMD3(0, 0.40, -halfL * 0.76),
            SIMD3(0, 0.92, -halfL * 0.92),
            SIMD3(0, 1.52, -halfL * 0.98),
            SIMD3(0, 1.88, -halfL * 0.88),
            SIMD3(0, 1.78, -halfL * 0.78)
        ]
        for k in 0..<(sternPts.count - 1) {
            b.addCylinderAlong(from: sternPts[k], to: sternPts[k + 1], radiusA: 0.11 - Double(k) * 0.016, radiusB: 0.095 - Double(k) * 0.016, sides: 8, slot: k == 3 ? 1 : 0)
        }

        // 3. Twelve Overlapping Painted Viking Round Shields + Ten Extended Oars Along Both Gunwales
        for side in [-1.0, 1.0] {
            for s in 0..<6 {
                let frac = (Double(s) - 2.5) / 2.5 // -1..+1
                let sz = frac * halfL * 0.56
                let wF = max(0.32, cos(frac * 0.56 * .pi * 0.47))
                let sx = side * (halfB * wF + 0.06)
                let sy = 0.68 + 0.14 * pow(abs(frac), 2.0)
                // Round shield disc (slot 2) + central bronze shield boss (slot 1)
                b.addCylinderAlong(
                    from: SIMD3(sx - side * 0.025, sy, sz),
                    to: SIMD3(sx + side * 0.025, sy, sz),
                    radiusA: 0.34, radiusB: 0.34, sides: 12, slot: 2
                )
                b.addCylinderAlong(
                    from: SIMD3(sx + side * 0.02, sy, sz),
                    to: SIMD3(sx + side * 0.08, sy, sz),
                    radiusA: 0.10, radiusB: 0.04, sides: 10, slot: 1
                )
                // Extended wooden rowing oar dipping cleanly toward waterline
                if s < 5 {
                    let oz = sz + 0.22
                    b.addCylinderAlong(
                        from: SIMD3(sx - side * 0.18, sy - 0.10, oz),
                        to: SIMD3(sx + side * 1.45, 0.04, oz - 0.32),
                        radiusA: 0.026, radiusB: 0.020, sides: 6, slot: 0
                    )
                    // Flat oar blade tip
                    b.addBox(
                        center: SIMD3(sx + side * 1.56, 0.04, oz - 0.35),
                        size: SIMD3(0.38, 0.024, 0.11),
                        yaw: side * 0.22,
                        slot: 0
                    )
                }
            }
        }

        // 4. Towering Pine Mast, Yardarm & Billowing Curved Square Viking Sail!
        let mastH = L * 0.56
        let yardY = mastH * 0.80
        let yardHalfW = B * 1.15
        b.addCylinderAlong(from: SIMD3(0, 0.28, 0.05), to: SIMD3(0, mastH, 0.05), radiusA: 0.095, radiusB: 0.058, sides: 10, slot: 0)
        // Gilded masthead pennant finial
        b.addCylinderAlong(from: SIMD3(0, mastH, 0.05), to: SIMD3(0, mastH + 0.34, 0.05), radiusA: 0.055, radiusB: 0.015, sides: 8, slot: 1)
        // Horizontal yardarm spar
        b.addCylinderAlong(from: SIMD3(-yardHalfW, yardY, 0.16), to: SIMD3(yardHalfW, yardY, 0.16), radiusA: 0.048, radiusB: 0.048, sides: 8, slot: 0)
        // Lower boom/tack spar
        let sailBotY = mastH * 0.30
        b.addCylinderAlong(from: SIMD3(-yardHalfW * 0.92, sailBotY, 0.18), to: SIMD3(yardHalfW * 0.92, sailBotY, 0.18), radiusA: 0.032, radiusB: 0.032, sides: 8, slot: 0)

        // Billowing curved square sail composed of 9 overlapping vertical wind-filled strips with zero gaps!
        let sailStrips = 9
        let sailSpanH = yardY - sailBotY
        let stripH = sailSpanH / Double(sailStrips)
        let billowAmp = B * 0.34
        for row in 0..<sailStrips {
            let v = (Double(row) + 0.5) / Double(sailStrips) // 0=bottom, 1=top
            let billowZ = 0.18 + sin(v * .pi) * billowAmp
            let yPos = sailBotY + v * sailSpanH
            let rowW = yardHalfW * 2.0 * (0.94 + 0.06 * sin(v * .pi))
            let tiltPitch = -atan2(cos(v * .pi) * .pi * billowAmp, sailSpanH)
            // Split horizontally into 5 tightly overlapping vertical striped panels (zero gaps!)
            let cols = 5
            let colW = rowW / Double(cols)
            for col in 0..<cols {
                let u = (Double(col) + 0.5) / Double(cols) - 0.5
                let cx = u * rowW
                let panelSlot: UInt32 = (col % 2 == 0) ? 2 : 1
                b.addBox(
                    center: SIMD3(cx, yPos, billowZ),
                    size: SIMD3(colW * 1.04, stripH * 1.18, 0.06),
                    pitch: tiltPitch,
                    slot: panelSlot
                )
            }
        }

        // Standing forestay & backstay rigging cables
        b.addCylinderAlong(from: SIMD3(0, mastH * 0.92, 0.05), to: SIMD3(0, 1.56, halfL * 0.98), radiusA: 0.016, radiusB: 0.016, sides: 6, slot: 0)
        b.addCylinderAlong(from: SIMD3(0, mastH * 0.92, 0.05), to: SIMD3(0, 1.50, -halfL * 0.95), radiusA: 0.016, radiusB: 0.016, sides: 6, slot: 0)

        return try b.build()
    }

    // MARK: - 2. Norse Stave-Church / Viking Great Mead Hall

    /// Generates an authentic multi-tiered Norse Stave-Church / Viking Mead Hall resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Carved Norse timber walls, corner stave columns, arched portal & dragon gable finials
    /// - Slot 1: Steep scalloped dark slate / shingled multi-tier roofs & foundation plinth
    /// - Slot 2: Warm blazing hearth firelight leaded windows & glowing portal arch
    public static func nordicMeadHall(
        width: Double = 6.2,
        depth: Double = 9.2,
        height: Double = 7.4
    ) throws -> MeshHandle {
        let W = max(3.2, min(width, 16.0))
        let D = max(4.5, min(depth, 24.0))
        let H = max(4.0, min(height, 18.0))
        var b = Builder()

        let plinthH = H * 0.08
        let lowerWallH = H * 0.30
        let lowerRoofBaseY = plinthH + lowerWallH
        let lowerRoofRidgeH = H * 0.28

        // 1. Heavy Ashlar Stone Foundation Plinth & Front Entry Steps
        b.addBox(center: SIMD3(0, plinthH * 0.5, 0), size: SIMD3(W * 1.08, plinthH, D * 1.06), slot: 1)
        b.addBox(center: SIMD3(0, plinthH * 0.35, D * 0.56), size: SIMD3(W * 0.44, plinthH * 0.70, D * 0.14), slot: 1)

        // 2. Lower Carved Timber Great Hall Core + Perimeter Stave Columns
        b.addBox(center: SIMD3(0, plinthH + lowerWallH * 0.5, 0), size: SIMD3(W * 0.92, lowerWallH, D * 0.92), slot: 0)
        for sx in [-1.0, 1.0] {
            for i in 0..<5 {
                let fz = (Double(i) / 4.0 - 0.5) * D * 0.92
                b.addCylinderAlong(
                    from: SIMD3(sx * W * 0.48, plinthH, fz),
                    to: SIMD3(sx * W * 0.48, lowerRoofBaseY + 0.12, fz),
                    radiusA: W * 0.036, radiusB: W * 0.032, sides: 8, slot: 0
                )
            }
            // Side glowing hearth leaded windows along both flanks
            for wi in 0..<3 {
                let wz = (Double(wi) - 1.0) * D * 0.26
                b.addBox(center: SIMD3(sx * W * 0.47, plinthH + lowerWallH * 0.56, wz), size: SIMD3(0.10, lowerWallH * 0.42, D * 0.11), slot: 2)
                b.addBox(center: SIMD3(sx * W * 0.48, plinthH + lowerWallH * 0.32, wz), size: SIMD3(0.14, 0.08, D * 0.14), slot: 0)
            }
        }

        // 3. Lower Sweeping Steep A-Frame Shingled Roof
        b.addGablePrismZ(
            centerX: 0.0,
            baseY: lowerRoofBaseY - 0.10,
            halfWidth: W * 0.62,
            ridgeH: lowerRoofRidgeH,
            z0: -D * 0.54,
            z1: D * 0.54,
            slot: 1
        )
        // Carved timber bargeboards framing front & rear main gables
        let lowerPeakY = lowerRoofBaseY - 0.10 + lowerRoofRidgeH
        for sz in [-1.0, 1.0] {
            let gz = sz * D * 0.545
            // Crossed Norse Dragon-Head Ridge Finials projecting proudly from front & back peaks!
            for sx in [-1.0, 1.0] {
                b.addCylinderAlong(
                    from: SIMD3(sx * W * 0.18, lowerPeakY - 0.42, gz),
                    to: SIMD3(-sx * W * 0.16, lowerPeakY + 0.72, gz + sz * 0.35),
                    radiusA: 0.075, radiusB: 0.045, sides: 6, slot: 0
                )
            }
        }

        // 4. Upper Raised Stave-Church Nave Tier + Steep Upper Shingled Roof
        let upperW = W * 0.52
        let upperD = D * 0.60
        let upperBaseY = lowerRoofBaseY + lowerRoofRidgeH * 0.46
        let upperWallH = H * 0.22
        b.addBox(center: SIMD3(0, upperBaseY + upperWallH * 0.5, 0), size: SIMD3(upperW, upperWallH, upperD), slot: 0)
        // Upper clerestory glowing windows
        for sx in [-1.0, 1.0] {
            for wi in [-1.0, 1.0] {
                b.addBox(center: SIMD3(sx * (upperW * 0.51), upperBaseY + upperWallH * 0.55, wi * upperD * 0.24), size: SIMD3(0.08, upperWallH * 0.42, upperD * 0.16), slot: 2)
            }
        }
        let upperRoofBaseY = upperBaseY + upperWallH - 0.08
        let upperRoofRidgeH = H * 0.24
        b.addGablePrismZ(
            centerX: 0.0,
            baseY: upperRoofBaseY,
            halfWidth: upperW * 0.68,
            ridgeH: upperRoofRidgeH,
            z0: -upperD * 0.58,
            z1: upperD * 0.58,
            slot: 1
        )
        let upperPeakY = upperRoofBaseY + upperRoofRidgeH
        // Upper ridge dragon finials
        for sz in [-1.0, 1.0] {
            let gz = sz * upperD * 0.585
            for sx in [-1.0, 1.0] {
                b.addCylinderAlong(
                    from: SIMD3(sx * upperW * 0.18, upperPeakY - 0.28, gz),
                    to: SIMD3(-sx * upperW * 0.14, upperPeakY + 0.56, gz + sz * 0.26),
                    radiusA: 0.06, radiusB: 0.032, sides: 6, slot: 0
                )
            }
        }

        // 5. Central Stave Belfry Spire Tower Crowning the Ridge
        let spireW = W * 0.22
        let spireBaseY = upperPeakY - 0.24
        let spireBodyH = H * 0.14
        b.addBox(center: SIMD3(0, spireBaseY + spireBodyH * 0.5, 0), size: SIMD3(spireW, spireBodyH, spireW), slot: 0)
        b.addBox(center: SIMD3(0, spireBaseY + spireBodyH * 0.55, spireW * 0.51), size: SIMD3(spireW * 0.44, spireBodyH * 0.48, 0.06), slot: 2)
        b.addCylinderAlong(
            from: SIMD3(0, spireBaseY + spireBodyH, 0),
            to: SIMD3(0, spireBaseY + spireBodyH + H * 0.20, 0),
            radiusA: spireW * 0.72, radiusB: 0.025, sides: 4, slot: 1
        )

        // 6. Recessed Carved Front Portal Porch & Warm Glowing Entryway (+Z)
        let porchW = W * 0.36
        let porchH = lowerWallH * 0.86
        let porchD = D * 0.18
        let porchZ = D * 0.46 + porchD * 0.35
        b.addBox(center: SIMD3(0, plinthH + porchH * 0.5, porchZ), size: SIMD3(porchW, porchH, porchD), slot: 0)
        // Warm glowing double portal doorway
        b.addBox(center: SIMD3(0, plinthH + porchH * 0.45, porchZ + porchD * 0.50), size: SIMD3(porchW * 0.52, porchH * 0.74, 0.09), slot: 2)
        // Portal gable hood roof
        b.addGablePrismZ(
            centerX: 0.0,
            baseY: plinthH + porchH - 0.06,
            halfWidth: porchW * 0.68,
            ridgeH: H * 0.15,
            z0: D * 0.44,
            z1: porchZ + porchD * 0.64,
            slot: 1
        )

        return try b.build()
    }
}
