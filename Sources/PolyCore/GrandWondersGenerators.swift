import Foundation
import simd

/// V7.0 Grand Architectural Wonders & Imperial Regalia Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum GrandWondersGenerators {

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
            for q in [[0,3,2,1],[4,5,6,7],[0,1,5,4],[3,7,6,2],[0,4,7,3],[1,2,6,5]] {
                faces.append(q.map { base + $0 })
                faceSlots.append(slot)
            }
        }

        mutating func addFrustumY(
            centerBottom: SIMD3<Double>,
            radiusBottom: Double,
            radiusTop: Double,
            height: Double,
            sides: Int = 16,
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

        mutating func addSphere(center: SIMD3<Double>, radius: Double, rings: Int = 7, sectors: Int = 12, slot: UInt32) {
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
            for si in 0..<nS {
                let next = (si + 1) % nS
                faces.append([topIdx, base + 1 + next, base + 1 + si])
                faceSlots.append(slot)
            }
            for ri in 0..<(nR - 2) {
                let row0 = base + 1 + ri * nS
                let row1 = row0 + nS
                for si in 0..<nS {
                    let next = (si + 1) % nS
                    faces.append([row0 + si, row0 + next, row1 + next, row1 + si])
                    faceSlots.append(slot)
                }
            }
            let lastRow = base + 1 + (nR - 2) * nS
            for si in 0..<nS {
                let next = (si + 1) % nS
                faces.append([botIdx, lastRow + si, lastRow + next])
                faceSlots.append(slot)
            }
        }

        /// Bulbous Mughal Onion Dome stacked smoothly from 7 concentric frusta + gilded lotus finial!
        mutating func addOnionDome(centerBottom: SIMD3<Double>, baseRadius: Double, height: Double, sides: Int = 18, domeSlot: UInt32, finialSlot: UInt32) {
            let profile: [(t: Double, r: Double)] = [
                (0.00, 0.84),
                (0.16, 1.02),
                (0.36, 1.06),
                (0.56, 0.94),
                (0.74, 0.66),
                (0.88, 0.34),
                (1.00, 0.08)
            ]
            for i in 0..<(profile.count - 1) {
                let y0 = profile[i].t * height
                let y1 = profile[i + 1].t * height
                let r0 = profile[i].r * baseRadius
                let r1 = profile[i + 1].r * baseRadius
                addFrustumY(centerBottom: centerBottom + SIMD3(0, y0, 0), radiusBottom: r0, radiusTop: r1, height: max(y1 - y0, 0.03), sides: sides, slot: domeSlot)
            }
            // Gilded lotus kalasha spire finial!
            let fBase = centerBottom + SIMD3(0, height - 0.02, 0)
            addCylinderAlong(from: fBase, to: fBase + SIMD3(0, height * 0.34, 0), radiusA: baseRadius * 0.07, radiusB: baseRadius * 0.014, sides: 8, slot: finialSlot)
            addSphere(center: fBase + SIMD3(0, height * 0.14, 0), radius: baseRadius * 0.10, rings: 5, sectors: 10, slot: finialSlot)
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

    // MARK: - 1. Monumental Mughal White-Marble Taj Mahal Onion-Dome Mausoleum

    /// Generates a monumental Mughal White-Marble Taj Mahal Pavilion with 4 flanking minarets, 4 corner chhatri cupolas & central bulbous onion dome (Y = 0).
    /// Material slots:
    /// - Slot 0: Ivory Carrara marble plinth, mausoleum body, bulbous onion dome & minarets
    /// - Slot 1: 24k gilded lotus finials, inlaid Mughal frieze bands & cloisonné arch accents
    /// - Slot 2: Warm glowing recessed iwan archways & illuminated sanctuary windows
    public static func tajMahalPavilion(
        width: Double = 14.0,
        height: Double = 11.5
    ) throws -> MeshHandle {
        let W = max(6.0, min(width, 32.0))
        let H = max(5.5, min(height, 26.0))
        var b = Builder()

        let plinthH = H * 0.11
        let bodyW = W * 0.56
        let bodyH = H * 0.36
        let roofY = plinthH + bodyH

        // 1. Broad Elevated Marble Plinth Terrace & Grand Front Entry Stairs
        b.addBox(center: SIMD3(0, plinthH * 0.5, 0), size: SIMD3(W, plinthH, W * 0.86), slot: 0)
        b.addBox(center: SIMD3(0, plinthH * 0.96, 0), size: SIMD3(W * 1.01, plinthH * 0.12, W * 0.87), slot: 1)
        b.addBox(center: SIMD3(0, plinthH * 0.35, W * 0.48), size: SIMD3(W * 0.24, plinthH * 0.70, W * 0.12), slot: 0)

        // 2. Main Symmetrical Marble Mausoleum Chamber + Tall Front & Side Pishtaq Iwan Portals!
        b.addBox(center: SIMD3(0, plinthH + bodyH * 0.5, 0), size: SIMD3(bodyW, bodyH, bodyW * 0.92), slot: 0)
        // Raised central front pishtaq arch frame
        let pishtaqW = bodyW * 0.42
        let pishtaqH = bodyH * 1.18
        b.addBox(center: SIMD3(0, plinthH + pishtaqH * 0.5, bodyW * 0.46), size: SIMD3(pishtaqW, pishtaqH, 0.42), slot: 0)
        // Glowing central iwan sanctuary portal + flanking 2-tier arched niches!
        b.addBox(center: SIMD3(0, plinthH + bodyH * 0.46, bodyW * 0.485), size: SIMD3(pishtaqW * 0.54, bodyH * 0.82, 0.12), slot: 2)
        b.addBox(center: SIMD3(0, plinthH + pishtaqH * 0.96, bodyW * 0.485), size: SIMD3(pishtaqW * 1.02, 0.16, 0.14), slot: 1)
        for sx in [-1.0, 1.0] {
            let nx = sx * bodyW * 0.35
            b.addBox(center: SIMD3(nx, plinthH + bodyH * 0.26, bodyW * 0.465), size: SIMD3(bodyW * 0.14, bodyH * 0.36, 0.10), slot: 2)
            b.addBox(center: SIMD3(nx, plinthH + bodyH * 0.70, bodyW * 0.465), size: SIMD3(bodyW * 0.14, bodyH * 0.32, 0.10), slot: 2)
        }

        // 3. Tall Cylindrical Marble Drum + Soaring Central Bulbous Mughal Onion Dome + 4 Corner Chhatri Cupolas!
        let drumH = H * 0.12
        let domeR = bodyW * 0.27
        b.addFrustumY(centerBottom: SIMD3(0, roofY, 0), radiusBottom: domeR * 0.92, radiusTop: domeR * 0.90, height: drumH, sides: 18, slot: 0)
        b.addFrustumY(centerBottom: SIMD3(0, roofY + drumH * 0.82, 0), radiusBottom: domeR * 0.94, radiusTop: domeR * 0.94, height: drumH * 0.18, sides: 18, slot: 1)
        b.addOnionDome(centerBottom: SIMD3(0, roofY + drumH, 0), baseRadius: domeR, height: H * 0.32, sides: 20, domeSlot: 0, finialSlot: 1)

        // 4 Corner Chhatri Cupolas atop the mausoleum roof corners
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let cx = sx * bodyW * 0.36
                let cz = sz * bodyW * 0.33
                let cR = domeR * 0.34
                for p in 0..<4 {
                    let a = (Double(p) / 4.0) * 2.0 * .pi + .pi * 0.25
                    b.addCylinderAlong(from: SIMD3(cx + cos(a) * cR * 0.75, roofY, cz + sin(a) * cR * 0.75), to: SIMD3(cx + cos(a) * cR * 0.75, roofY + H * 0.08, cz + sin(a) * cR * 0.75), radiusA: 0.07, radiusB: 0.06, sides: 6, slot: 0)
                }
                b.addOnionDome(centerBottom: SIMD3(cx, roofY + H * 0.08, cz), baseRadius: cR, height: H * 0.11, sides: 12, domeSlot: 0, finialSlot: 1)
            }
        }

        // 4. Four Towering Corner Minarets Flanking the Elevated Marble Terrace!
        let minH = H * 0.64
        let minR = W * 0.036
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                let mx = sx * W * 0.44
                let mz = sz * W * 0.37
                // Octagonal base + tapered cylindrical minaret shaft
                b.addFrustumY(centerBottom: SIMD3(mx, plinthH, mz), radiusBottom: minR * 1.45, radiusTop: minR * 1.25, height: minH * 0.12, sides: 8, slot: 0)
                b.addFrustumY(centerBottom: SIMD3(mx, plinthH + minH * 0.12, mz), radiusBottom: minR * 1.15, radiusTop: minR * 0.74, height: minH * 0.78, sides: 14, slot: 0)
                // Two cantilevered balcony rings along minaret shaft
                for bf in [0.38, 0.66, 0.90] {
                    b.addFrustumY(centerBottom: SIMD3(mx, plinthH + minH * bf, mz), radiusBottom: minR * 1.35, radiusTop: minR * 1.42, height: minH * 0.035, sides: 14, slot: 1)
                }
                // Crowning minaret lantern cupola & gilded spire
                b.addOnionDome(centerBottom: SIMD3(mx, plinthH + minH * 0.93, mz), baseRadius: minR * 1.05, height: minH * 0.14, sides: 12, domeSlot: 0, finialSlot: 1)
            }
        }

        return try b.build()
    }

    // MARK: - 2. Iconic Art-Deco Twin-Tower Suspension Bridge

    /// Generates an iconic Art-Deco Twin-Tower Suspension Bridge span (Golden Gate style) along X, resting on Y = 0.
    /// Material slots:
    /// - Slot 0: International-orange / steel Art-Deco stepped portal towers & truss deck girders
    /// - Slot 1: Sweeping steel main suspension cables, vertical suspender rods & roadway asphalt
    /// - Slot 2: Warm glowing bridge-deck roadway beacons & aviation tower obstruction strobes
    public static func suspensionBridge(
        span: Double = 24.0,
        towerHeight: Double = 9.5
    ) throws -> MeshHandle {
        let S = max(10.0, min(span, 60.0))
        let H = max(4.5, min(towerHeight, 24.0))
        let deckY = H * 0.32
        let deckW = S * 0.11
        let towerX = S * 0.27
        var b = Builder()

        // 1. Concrete Foundation Piers & Twin Stepped Art-Deco Portal Towers
        for sx in [-1.0, 1.0] {
            let tx = sx * towerX
            b.addBox(center: SIMD3(tx, deckY * 0.18, 0), size: SIMD3(deckW * 0.65, deckY * 0.36, deckW * 1.55), slot: 1)
            for sz in [-1.0, 1.0] {
                let tz = sz * deckW * 0.54
                // Lower wide tower leg + middle stepped leg + upper Art-Deco crown pillar
                b.addBox(center: SIMD3(tx, H * 0.25, tz), size: SIMD3(deckW * 0.32, H * 0.50, deckW * 0.28), slot: 0)
                b.addBox(center: SIMD3(tx, H * 0.62, tz), size: SIMD3(deckW * 0.25, H * 0.36, deckW * 0.22), slot: 0)
                b.addBox(center: SIMD3(tx, H * 0.89, tz), size: SIMD3(deckW * 0.19, H * 0.22, deckW * 0.18), slot: 0)
                // Top aviation beacon
                b.addSphere(center: SIMD3(tx, H * 1.02, tz), radius: deckW * 0.08, rings: 5, sectors: 8, slot: 2)
            }
            // Four Art-Deco horizontal portal cross-braces spanning between tower legs
            for yf in [0.18, 0.50, 0.72, 0.94] {
                b.addBox(center: SIMD3(tx, H * yf, 0), size: SIMD3(deckW * 0.20, H * 0.055, deckW * 1.06), slot: 0)
            }
        }

        // 2. Truss Roadway Deck Spanning Full Bridge Length + Glowing Roadway Lamps
        b.addBox(center: SIMD3(0, deckY, 0), size: SIMD3(S, H * 0.055, deckW), slot: 1)
        for sz in [-1.0, 1.0] {
            b.addBox(center: SIMD3(0, deckY + H * 0.035, sz * deckW * 0.48), size: SIMD3(S, H * 0.045, 0.12), slot: 0)
        }
        for i in 0..<9 {
            let lx = (Double(i) / 8.0 - 0.5) * S * 0.88
            for sz in [-1.0, 1.0] {
                b.addCylinderAlong(from: SIMD3(lx, deckY + 0.1, sz * deckW * 0.46), to: SIMD3(lx, deckY + H * 0.11, sz * deckW * 0.46), radiusA: 0.035, radiusB: 0.025, sides: 6, slot: 0)
                b.addSphere(center: SIMD3(lx, deckY + H * 0.12, sz * deckW * 0.46), radius: 0.085, rings: 5, sectors: 8, slot: 2)
            }
        }

        // 3. Sweeping Parabolic Catenary Main Suspension Cables & Vertical Suspender Rods!
        func cableY(atX x: Double) -> Double {
            if abs(x) <= towerX {
                let u = x / towerX // -1..+1
                return deckY + H * 0.08 + (H * 0.90 - (deckY + H * 0.08)) * (u * u)
            } else {
                let u = min(1.0, (abs(x) - towerX) / (S * 0.5 - towerX))
                return H * 0.98 * (1.0 - u) + (deckY + H * 0.04) * u
            }
        }
        let segs = 24
        for sz in [-1.0, 1.0] {
            let cz = sz * deckW * 0.54
            for i in 0..<segs {
                let x0 = (Double(i) / Double(segs) - 0.5) * S
                let x1 = (Double(i + 1) / Double(segs) - 0.5) * S
                b.addCylinderAlong(
                    from: SIMD3(x0, cableY(atX: x0), cz),
                    to: SIMD3(x1, cableY(atX: x1), cz),
                    radiusA: deckW * 0.042, radiusB: deckW * 0.042, sides: 8, slot: 0
                )
                if i > 0 && i < segs && i % 2 == 0 {
                    let cy = cableY(atX: x0)
                    if cy > deckY + 0.25 {
                        b.addCylinderAlong(from: SIMD3(x0, deckY + 0.05, cz), to: SIMD3(x0, cy, cz), radiusA: 0.022, radiusB: 0.022, sides: 6, slot: 1)
                    }
                }
            }
        }

        return try b.build()
    }

    // MARK: - 3. Imperial Forbidden-City Ceremonial Archway Gate (Paifang)

    /// Generates an ornate Imperial Ceremonial Archway Gate (`Paifang`) resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Imperial vermilion lacquered pillars, carved marble plinths & lintel beams
    /// - Slot 1: Glazed imperial gold/jade upturned roof tiers & gilded bracket capitals
    /// - Slot 2: Warm glowing suspended silk palace lanterns
    public static func imperialLanternGate(
        width: Double = 7.4,
        height: Double = 5.6
    ) throws -> MeshHandle {
        let W = max(3.6, min(width, 16.0))
        let H = max(2.8, min(height, 12.0))
        var b = Builder()

        let pillarXs: [Double] = [-W * 0.44, -W * 0.18, W * 0.18, W * 0.44]
        let innerH = H * 0.72
        let outerH = H * 0.56

        // 1. Four Vermilion Columns with Carved Marble Drum Plinths
        for (idx, px) in pillarXs.enumerated() {
            let ph = (idx == 1 || idx == 2) ? innerH : outerH
            b.addBox(center: SIMD3(px, H * 0.06, 0), size: SIMD3(0.56, H * 0.12, 0.78), slot: 0)
            b.addCylinderAlong(from: SIMD3(px, H * 0.12, 0), to: SIMD3(px, ph, 0), radiusA: 0.18, radiusB: 0.16, sides: 12, slot: 0)
            // Gilded bracket collar
            b.addBox(center: SIMD3(px, ph - 0.12, 0), size: SIMD3(0.46, 0.22, 0.54), slot: 1)
        }

        // 2. Ornamental Crossbeams & Imperial Inscribed Tablet Plaque
        b.addBox(center: SIMD3(0, innerH - 0.34, 0), size: SIMD3(W * 0.38, 0.42, 0.34), slot: 0)
        b.addBox(center: SIMD3(0, innerH - 0.34, 0.18), size: SIMD3(W * 0.24, 0.28, 0.08), slot: 1)
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * W * 0.31, outerH - 0.26, 0), size: SIMD3(W * 0.28, 0.30, 0.28), slot: 0)
        }

        // 3. Three Upturned Curved Imperial Glazed-Tile Roofs (Tall Center + Lower Flanking Bays!)
        func addCurvedRoof(cx: Double, baseY: Double, spanW: Double, depth: Double, roofH: Double) {
            b.addBox(center: SIMD3(cx, baseY + roofH * 0.28, 0), size: SIMD3(spanW, roofH * 0.46, depth), slot: 1)
            b.addBox(center: SIMD3(cx, baseY + roofH * 0.68, 0), size: SIMD3(spanW * 0.72, roofH * 0.42, depth * 0.62), slot: 1)
            b.addBox(center: SIMD3(cx, baseY + roofH * 0.95, 0), size: SIMD3(spanW * 0.78, roofH * 0.18, 0.22), slot: 1)
            // Sweeping upturned wing eaves on left & right ends
            for s in [-1.0, 1.0] {
                b.addBox(
                    center: SIMD3(cx + s * spanW * 0.54, baseY + roofH * 0.38, 0),
                    size: SIMD3(spanW * 0.20, roofH * 0.24, depth * 1.04),
                    roll: s * 0.38,
                    slot: 1
                )
            }
        }
        addCurvedRoof(cx: 0, baseY: innerH, spanW: W * 0.48, depth: 1.55, roofH: H * 0.24)
        addCurvedRoof(cx: -W * 0.33, baseY: outerH, spanW: W * 0.34, depth: 1.25, roofH: H * 0.18)
        addCurvedRoof(cx:  W * 0.33, baseY: outerH, spanW: W * 0.34, depth: 1.25, roofH: H * 0.18)

        // 4. Three Suspended Glowing Silk Palace Lanterns Hanging Inside the Arch Bays!
        let lanterns: [(Double, Double)] = [(0.0, innerH - 0.92), (-W * 0.31, outerH - 0.78), (W * 0.31, outerH - 0.78)]
        for (lx, ly) in lanterns {
            b.addCylinderAlong(from: SIMD3(lx, ly + 0.20, 0), to: SIMD3(lx, ly + 0.52, 0), radiusA: 0.02, radiusB: 0.02, sides: 6, slot: 1)
            b.addSphere(center: SIMD3(lx, ly, 0), radius: 0.26, rings: 7, sectors: 12, slot: 2)
            b.addFrustumY(centerBottom: SIMD3(lx, ly + 0.22, 0), radiusBottom: 0.14, radiusTop: 0.10, height: 0.07, sides: 8, slot: 1)
            b.addFrustumY(centerBottom: SIMD3(lx, ly - 0.28, 0), radiusBottom: 0.08, radiusTop: 0.14, height: 0.07, sides: 8, slot: 1)
        }

        return try b.build()
    }

    // MARK: - 4. Museum-Grade Imperial Coronation Crown on Velvet Cushion

    /// Generates an ornate Imperial Coronation Crown resting on a tufted velvet display cushion (`Y = 0`).
    /// Material slots:
    /// - Slot 0: Deep royal velvet display cushion & inner imperial velvet cap
    /// - Slot 1: Mirror-polished 24k sovereign gold circlet, fleur-de-lis spires, overarching arches & orb-cross
    /// - Slot 2: Radiant ruby/diamond/sapphire crown jewels & crowning starburst gem
    public static func royalCrownJewel(
        radius: Double = 0.55,
        height: Double = 0.78
    ) throws -> MeshHandle {
        let R = max(0.20, min(radius, 3.0))
        let H = max(0.28, min(height, 4.0))
        var b = Builder()

        let cushH = H * 0.26
        // 1. Tufted Royal Velvet Cushion Base with Gilded Corner Tassels
        b.addBox(center: SIMD3(0, cushH * 0.5, 0), size: SIMD3(R * 2.35, cushH, R * 2.35), slot: 0)
        for sx in [-1.0, 1.0] {
            for sz in [-1.0, 1.0] {
                b.addSphere(center: SIMD3(sx * R * 1.18, cushH * 0.38, sz * R * 1.18), radius: R * 0.14, rings: 5, sectors: 8, slot: 1)
            }
        }

        let crownY = cushH
        let bandH = H * 0.20
        // 2. Sculpted 24k Gold Circlet Ring (16-segment faceted band) + Inner Velvet Sovereign Cap!
        b.addFrustumY(centerBottom: SIMD3(0, crownY, 0), radiusBottom: R * 0.96, radiusTop: R * 1.02, height: bandH, sides: 16, slot: 1)
        b.addSphere(center: SIMD3(0, crownY + bandH * 0.95, 0), radius: R * 0.84, rings: 8, sectors: 14, slot: 0)

        // 8 Alternating Fleur-de-Lis Gold Crest Spires & 8 Mounted Precious Jewel Cabochons Around Circlet!
        for i in 0..<8 {
            let a = (Double(i) / 8.0) * 2.0 * .pi
            let ca = cos(a), sa = sin(a)
            // Mounted jewel cabochon on circlet front
            b.addSphere(center: SIMD3(ca * R * 1.02, crownY + bandH * 0.50, sa * R * 1.02), radius: R * 0.11, rings: 6, sectors: 10, slot: 2)
            // Upright fleur-de-lis gold crest spire
            b.addFrustumY(centerBottom: SIMD3(ca * R * 0.96, crownY + bandH, sa * R * 0.96), radiusBottom: R * 0.12, radiusTop: R * 0.03, height: H * 0.18, sides: 6, slot: 1)
            b.addSphere(center: SIMD3(ca * R * 0.96, crownY + bandH + H * 0.19, sa * R * 0.96), radius: R * 0.06, rings: 5, sectors: 8, slot: 2)
        }

        // 3. Four Overarching Sovereign Gold Arches Meeting at the Crowning Monde Orb & Cross!
        let apexY = crownY + H * 0.62
        for i in 0..<4 {
            let a = (Double(i) / 4.0) * 2.0 * .pi
            let ca = cos(a), sa = sin(a)
            let p0 = SIMD3(ca * R * 0.94, crownY + bandH, sa * R * 0.94)
            let p1 = SIMD3(ca * R * 0.68, crownY + bandH + H * 0.34, sa * R * 0.68)
            let p2 = SIMD3(0, apexY, 0)
            b.addCylinderAlong(from: p0, to: p1, radiusA: R * 0.065, radiusB: R * 0.055, sides: 8, slot: 1)
            b.addCylinderAlong(from: p1, to: p2, radiusA: R * 0.055, radiusB: R * 0.048, sides: 8, slot: 1)
        }
        // Crowning Monde Sovereign Orb & Imperial Cross Finial!
        b.addSphere(center: SIMD3(0, apexY + R * 0.12, 0), radius: R * 0.18, rings: 7, sectors: 12, slot: 2)
        b.addBox(center: SIMD3(0, apexY + R * 0.42, 0), size: SIMD3(R * 0.08, R * 0.34, R * 0.08), slot: 1)
        b.addBox(center: SIMD3(0, apexY + R * 0.45, 0), size: SIMD3(R * 0.26, R * 0.08, R * 0.08), slot: 1)

        return try b.build()
    }
}
