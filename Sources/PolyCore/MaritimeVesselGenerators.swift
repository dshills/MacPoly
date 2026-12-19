import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.6 Maritime & Nautical Procedural Generators
// Watertight, manifold Luxury Cruising/Racing Sailing Yacht & Timber Harbor Pier
// ============================================================================

public enum MaritimeVesselGenerators {

    /// Generates a watertight, manifold 3-slot Luxury Sailing Yacht resting cleanly on waterline Y = 0 (bow pointing +Z).
    /// - Slot 0: Sculpted hydrodynamic yacht hull, flared bow, reverse-sheer transom, cabin coachroof & teak deck coaming.
    /// - Slot 1: Tapered carbon-fiber mast, horizontal boom, bowsprit, standing shrouds & rudder/keel fin.
    /// - Slot 2: Billowing sculpted 3D Mainsail & Jib Headsail with windward aerodynamic camber (engineered for backlit SSS!).
    public static func sailingYacht(
        length: Double = 7.4,
        beam: Double = 2.05,
        mastHeight: Double = 8.2,
        segments: Int = 24
    ) throws -> MeshHandle {
        let L = max(2.5, min(length, 30.0))
        let B = max(0.8, min(beam, 9.0))
        let MH = max(2.5, min(mastHeight, 32.0))
        let hullH = B * 0.44
        let segs = max(12, min(segments, 40))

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
                let u0 = Float(s) / Float(sides)
                let u1 = Float(s + 1) / Float(sides)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                faceSlots.append(slot); faceSmooth.append(true)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u1, 0), SIMD2(u0, 0)])
                faceSlots.append(slot); faceSmooth.append(false)

                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u0, 1), SIMD2(u1, 1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32, smooth: Bool = false) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local { positions.append(center + p) }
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
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot); faceSmooth.append(smooth)
            }
        }

        /// Adds a thick watertight billowing 3D triangular sail with aerodynamic windward belly camber!
        func appendBillowingSail(
            tack: SIMD3<Double>,
            clew: SIMD3<Double>,
            head: SIMD3<Double>,
            camberX: Double,
            thickness: Double,
            gridN: Int,
            slot: UInt32
        ) {
            // Parameterize sail as (u, v) in [0, 1] x [0, 1] with v = 0 at foot (tack -> clew) and v = 1 pinched narrowly at head!
            let cols = max(4, gridN)
            let rows = max(6, gridN + 2)
            let halfT = max(0.008, thickness * 0.5)

            func samplePoint(u: Double, v: Double, sideSign: Double) -> SIMD3<Double> {
                // Pinch top row slightly to 0.04 width so head is clean watertight quad/cap (zero degenerate vertices!)
                let footPt = tack * (1.0 - u) + clew * u
                let headBlend = v * 0.96
                let basePt = footPt * (1.0 - headBlend) + head * headBlend
                // Aerodynamic windward belly camber peaking at u=0.45, v=0.42
                let belly = sin(u * .pi) * sin(v * .pi) * (1.0 - 0.30 * v)
                let cambered = basePt + SIMD3<Double>(camberX * belly, 0.0, 0.0)
                return cambered + SIMD3<Double>(sideSign * halfT, 0.0, 0.0)
            }

            let frontStart = UInt32(positions.count)
            for r in 0...rows {
                let v = Double(r) / Double(rows)
                for c in 0...cols {
                    let u = Double(c) / Double(cols)
                    positions.append(samplePoint(u: u, v: v, sideSign: 1.0))
                }
            }
            let backStart = UInt32(positions.count)
            for r in 0...rows {
                let v = Double(r) / Double(rows)
                for c in 0...cols {
                    let u = Double(c) / Double(cols)
                    positions.append(samplePoint(u: u, v: v, sideSign: -1.0))
                }
            }

            let stride = cols + 1
            func fIdx(_ r: Int, _ c: Int) -> UInt32 { frontStart + UInt32(r * stride + c) }
            func bIdx(_ r: Int, _ c: Int) -> UInt32 { backStart + UInt32(r * stride + c) }

            // Front (+X) and Back (-X) billowing surfaces
            for r in 0..<rows {
                let v0 = Float(r) / Float(rows), v1 = Float(r + 1) / Float(rows)
                for c in 0..<cols {
                    let u0 = Float(c) / Float(cols), u1 = Float(c + 1) / Float(cols)
                    // Front surface
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [fIdx(r, c), fIdx(r, c+1), fIdx(r+1, c+1), fIdx(r+1, c)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                    faceSlots.append(slot); faceSmooth.append(true)
                    // Back surface (reversed winding)
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [bIdx(r, c), bIdx(r+1, c), bIdx(r+1, c+1), bIdx(r, c+1)])
                    cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                    faceSlots.append(slot); faceSmooth.append(true)
                }
            }
            // Stitch all 4 perimeter edges watertight!
            let uvEdge: [SIMD2<Float>] = [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)]
            // Bottom edge (r = 0)
            for c in 0..<cols {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [bIdx(0, c), bIdx(0, c+1), fIdx(0, c+1), fIdx(0, c)])
                cornerUVs.append(contentsOf: uvEdge)
                faceSlots.append(slot); faceSmooth.append(false)
            }
            // Top edge (r = rows)
            for c in 0..<cols {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [fIdx(rows, c), fIdx(rows, c+1), bIdx(rows, c+1), bIdx(rows, c)])
                cornerUVs.append(contentsOf: uvEdge)
                faceSlots.append(slot); faceSmooth.append(false)
            }
            // Left luff edge (c = 0)
            for r in 0..<rows {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [fIdx(r, 0), fIdx(r+1, 0), bIdx(r+1, 0), bIdx(r, 0)])
                cornerUVs.append(contentsOf: uvEdge)
                faceSlots.append(slot); faceSmooth.append(false)
            }
            // Right leech edge (c = cols)
            for r in 0..<rows {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [bIdx(r, cols), bIdx(r+1, cols), fIdx(r+1, cols), fIdx(r, cols)])
                cornerUVs.append(contentsOf: uvEdge)
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Slot 0: Sculpted Hydrodynamic Sailing Yacht Hull lofted along Z (-L/2 stern -> +L/2 flared bow!)
        let zSlices = max(14, segs)
        let ringPts = 14 // closed hull cross-section: keel -> starboard chine -> starboard gunwale -> deck crown -> port gunwale -> port chine
        let sternCenter = UInt32(positions.count); positions.append(SIMD3(0.0, hullH * 0.45, -L * 0.50))
        let hullStart = UInt32(positions.count)

        for zi in 0..<zSlices {
            let t = Double(zi) / Double(zSlices - 1) // 0 = transom stern, 1 = bow tip
            let z = -L * 0.50 + t * L
            // Sleek yacht beam profile: wide aft-midship, tapering sharply to razor bow
            let beamScale: Double
            if t < 0.45 {
                beamScale = 0.68 + 0.32 * sin((t / 0.45) * .pi * 0.5)
            } else {
                let u = (t - 0.45) / 0.55
                beamScale = max(0.03, pow(max(0.0, 1.0 - u), 0.72))
            }
            let hw = B * 0.50 * beamScale
            // Classic yacht sheerline rises gracefully toward bow and gently at stern
            let sheerY = hullH * (0.86 + 0.30 * pow(t, 1.8) + 0.08 * pow(1.0 - t, 2.0))
            // Waterline rocker rises cleanly at stern and bow
            let keelY = -hullH * 0.38 * sin(t * .pi) + 0.04
            let deckCrownY = sheerY + hullH * 0.14 * beamScale

            // 14 cross-section points counter-clockwise looking from +Z
            let pts: [SIMD3<Double>] = [
                SIMD3( 0.0,        keelY,                               z),
                SIMD3( hw * 0.45,  keelY + (sheerY - keelY) * 0.18,     z),
                SIMD3( hw * 0.85,  keelY + (sheerY - keelY) * 0.45,     z),
                SIMD3( hw * 0.98,  keelY + (sheerY - keelY) * 0.74,     z),
                SIMD3( hw * 1.00,  sheerY,                              z),
                SIMD3( hw * 0.72,  sheerY + (deckCrownY - sheerY) * 0.55, z),
                SIMD3( hw * 0.32,  deckCrownY,                          z),
                SIMD3( 0.0,        deckCrownY + 0.02,                   z),
                SIMD3(-hw * 0.32,  deckCrownY,                          z),
                SIMD3(-hw * 0.72,  sheerY + (deckCrownY - sheerY) * 0.55, z),
                SIMD3(-hw * 1.00,  sheerY,                              z),
                SIMD3(-hw * 0.98,  keelY + (sheerY - keelY) * 0.74,     z),
                SIMD3(-hw * 0.85,  keelY + (sheerY - keelY) * 0.45,     z),
                SIMD3(-hw * 0.45,  keelY + (sheerY - keelY) * 0.18,     z)
            ]
            for p in pts { positions.append(p) }
        }
        let bowCenter = UInt32(positions.count); positions.append(SIMD3(0.0, hullH * 0.95, L * 0.51))

        // Stern transom cap
        for pi in 0..<ringPts {
            let pn = (pi + 1) % ringPts
            faceCounts.append(3)
            faceIndices.append(contentsOf: [sternCenter, hullStart + UInt32(pn), hullStart + UInt32(pi)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(1, 0), SIMD2(0, 0)])
            faceSlots.append(0); faceSmooth.append(false)
        }
        // Hull lofted quads
        for zi in 0..<(zSlices - 1) {
            let r0 = hullStart + UInt32(zi * ringPts)
            let r1 = hullStart + UInt32((zi + 1) * ringPts)
            let v0 = Float(zi) / Float(zSlices - 1), v1 = Float(zi + 1) / Float(zSlices - 1)
            for pi in 0..<ringPts {
                let pn = (pi + 1) % ringPts
                let u0 = Float(pi) / Float(ringPts), u1 = Float(pi + 1) / Float(ringPts)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0 + UInt32(pi), r0 + UInt32(pn), r1 + UInt32(pn), r1 + UInt32(pi)])
                cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                faceSlots.append(0); faceSmooth.append(true)
            }
        }
        // Bow cap
        let lastHull = hullStart + UInt32((zSlices - 1) * ringPts)
        for pi in 0..<ringPts {
            let pn = (pi + 1) % ringPts
            faceCounts.append(3)
            faceIndices.append(contentsOf: [bowCenter, lastHull + UInt32(pi), lastHull + UInt32(pn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(0, 1), SIMD2(1, 1)])
            faceSlots.append(0); faceSmooth.append(true)
        }

        // Sleek Cabin Coachroof Superstructure (Slot 0) & Helm Pedestal (Slot 1)
        let deckY = hullH * 1.02
        appendBox(center: SIMD3(0.0, deckY + hullH * 0.16, -L * 0.04), size: SIMD3(B * 0.54, hullH * 0.30, L * 0.36), slot: 0, smooth: false)
        appendCylinder(p0: SIMD3(0.0, deckY, -L * 0.34), p1: SIMD3(0.0, deckY + hullH * 0.52, -L * 0.34), r0: B * 0.055, r1: B * 0.045, sides: 10, slot: 1)

        // 2. Slot 1: Tapered Carbon-Fiber Mast, Spreaders, Boom, Bowsprit & Standing Rigging!
        let mastZ = L * 0.06
        let mastBaseY = deckY + hullH * 0.18
        let mastTopY = mastBaseY + MH
        let boomY = mastBaseY + MH * 0.12
        let boomEndZ = -L * 0.44
        let bowTip = SIMD3(0.0, hullH * 1.18, L * 0.54)

        // Main mast
        appendCylinder(p0: SIMD3(0.0, mastBaseY, mastZ), p1: SIMD3(0.0, mastTopY, mastZ - L * 0.02), r0: B * 0.042, r1: B * 0.020, sides: 14, slot: 1)
        // Horizontal Boom
        appendCylinder(p0: SIMD3(0.0, boomY, mastZ), p1: SIMD3(0.0, boomY + 0.08, boomEndZ), r0: B * 0.032, r1: B * 0.022, sides: 10, slot: 1)
        // Twin Mast Spreaders
        for spreadFrac in [0.44, 0.72] {
            let sy = mastBaseY + MH * spreadFrac
            let sw = B * (0.48 - 0.14 * spreadFrac)
            appendCylinder(p0: SIMD3(-sw, sy, mastZ), p1: SIMD3(sw, sy, mastZ), r0: B * 0.014, r1: B * 0.014, sides: 8, slot: 1)
        }
        // Forestay, Backstay & Port/Starboard Shrouds
        let mastHeadPt = SIMD3(0.0, mastTopY - 0.10, mastZ - L * 0.02)
        appendCylinder(p0: bowTip, p1: mastHeadPt, r0: B * 0.008, r1: B * 0.008, sides: 6, slot: 1)
        appendCylinder(p0: SIMD3(0.0, hullH * 0.96, -L * 0.48), p1: mastHeadPt, r0: B * 0.008, r1: B * 0.008, sides: 6, slot: 1)
        appendCylinder(p0: SIMD3(-B * 0.46, deckY, mastZ - 0.10), p1: mastHeadPt, r0: B * 0.007, r1: B * 0.007, sides: 6, slot: 1)
        appendCylinder(p0: SIMD3( B * 0.46, deckY, mastZ - 0.10), p1: mastHeadPt, r0: B * 0.007, r1: B * 0.007, sides: 6, slot: 1)

        // 3. Slot 2: Billowing Aerodynamic 3D Mainsail & Jib Headsail catching the sunset wind!
        // Mainsail (stretching cleanly from mast luff to boom clew & masthead!)
        appendBillowingSail(
            tack: SIMD3(0.0, boomY + 0.04, mastZ - 0.05),
            clew: SIMD3(B * 0.12, boomY + 0.10, boomEndZ + 0.08),
            head: SIMD3(0.0, mastTopY - 0.18, mastZ - 0.05),
            camberX: B * 0.36,
            thickness: 0.028,
            gridN: 10,
            slot: 2
        )
        // Jib / Genoa Headsail (stretching from bowsprit forestay back past mast shrouds!)
        appendBillowingSail(
            tack: SIMD3(0.0, hullH * 1.24, L * 0.50),
            clew: SIMD3(B * 0.24, boomY + 0.15, mastZ - L * 0.08),
            head: SIMD3(0.0, mastTopY - 0.45, mastZ + 0.04),
            camberX: B * 0.42,
            thickness: 0.024,
            gridN: 9,
            slot: 2
        )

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

    /// Generates a watertight, manifold 2-slot Timber Harbor Pier / Jetty resting on seabed Y = -height to deck top Y = deckHeight.
    /// - Slot 0: Planked weathered timber deck boards, longitudinal stringer beams & cylindrical pilings.
    /// - Slot 1: Heavy cast-iron mooring bollards & iron piling cap rings.
    public static func harborPier(
        length: Double = 8.0,
        width: Double = 2.6,
        deckHeight: Double = 0.72,
        pilings: Int = 5
    ) throws -> MeshHandle {
        let L = max(2.0, min(length, 30.0))
        let W = max(1.0, min(width, 10.0))
        let H = max(0.30, min(deckHeight, 4.0))
        let pPairs = max(2, min(pilings, 12))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []
        var faceSmooth: [Bool] = []

        func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for p in local { positions.append(center + p) }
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
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: uvs)
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        func appendCylinderY(cx: Double, cz: Double, y0: Double, y1: Double, r0: Double, r1: Double, sides: Int, slot: UInt32) {
            let c0 = UInt32(positions.count); positions.append(SIMD3(cx, y0, cz))
            let c1 = UInt32(positions.count); positions.append(SIMD3(cx, y1, cz))
            let ring0 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(SIMD3(cx + r0 * cos(a), y0, cz + r0 * sin(a)))
            }
            let ring1 = UInt32(positions.count)
            for s in 0..<sides {
                let a = (Double(s) / Double(sides)) * 2.0 * .pi
                positions.append(SIMD3(cx + r1 * cos(a), y1, cz + r1 * sin(a)))
            }
            for s in 0..<sides {
                let sn = (s + 1) % sides
                faceCounts.append(4)
                faceIndices.append(contentsOf: [ring0 + UInt32(s), ring1 + UInt32(s), ring1 + UInt32(sn), ring0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(0,1), SIMD2(1,1), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(true)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c0, ring0 + UInt32(s), ring0 + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,0), SIMD2(1,0)])
                faceSlots.append(slot); faceSmooth.append(false)
                faceCounts.append(3)
                faceIndices.append(contentsOf: [c1, ring1 + UInt32(sn), ring1 + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,1), SIMD2(0,1)])
                faceSlots.append(slot); faceSmooth.append(false)
            }
        }

        // 1. Longitudinal Support Stringer Beams (Slot 0)
        for sx in [-W * 0.38, 0.0, W * 0.38] {
            appendBox(center: SIMD3(sx, H - 0.14, 0.0), size: SIMD3(0.16, 0.18, L), slot: 0)
        }
        // 2. Individual Weathered Timber Deck Planks with Crisp Physical Gaps (Slot 0)
        let plankCount = max(10, Int((L / 0.28).rounded()))
        let plankPitch = L / Double(plankCount)
        let plankDepth = plankPitch * 0.88
        for i in 0..<plankCount {
            let pz = -L * 0.5 + (Double(i) + 0.5) * plankPitch
            appendBox(center: SIMD3(0.0, H - 0.03, pz), size: SIMD3(W, 0.06, plankDepth), slot: 0)
        }
        // Edge Curb Rails
        for sx in [-W * 0.46, W * 0.46] {
            appendBox(center: SIMD3(sx, H + 0.045, 0.0), size: SIMD3(0.12, 0.09, L), slot: 0)
        }
        // 3. Timber Pilings extending below waterline + Iron Bollard Caps (Slots 0 & 1)
        for i in 0..<pPairs {
            let t = Double(i) / Double(max(1, pPairs - 1))
            let pz = -L * 0.46 + t * (L * 0.92)
            for sx in [-W * 0.48, W * 0.48] {
                let topY = (i == 0 || i == pPairs - 1 || i % 2 == 0) ? (H + 0.48) : (H - 0.05)
                appendCylinderY(cx: sx, cz: pz, y0: -1.2, y1: topY, r0: 0.14, r1: 0.13, sides: 14, slot: 0)
                if topY > H {
                    // Cast-iron piling weather cap ring
                    appendCylinderY(cx: sx, cz: pz, y0: topY - 0.02, y1: topY + 0.04, r0: 0.145, r1: 0.12, sides: 14, slot: 1)
                }
            }
            // Heavy Cast-Iron Mooring Bollard on pier edge
            if i == pPairs - 1 || i == pPairs / 2 {
                let bx = W * 0.34
                appendBox(center: SIMD3(bx, H + 0.03, pz), size: SIMD3(0.28, 0.06, 0.28), slot: 1)
                appendCylinderY(cx: bx, cz: pz, y0: H + 0.05, y1: H + 0.28, r0: 0.085, r1: 0.075, sides: 14, slot: 1)
                appendCylinderY(cx: bx, cz: pz, y0: H + 0.27, y1: H + 0.33, r0: 0.115, r1: 0.10, sides: 14, slot: 1)
            }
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
        let slot1IDs = faceIDs.enumerated().compactMap { idx, fid in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? fid : nil
        }
        if !slot1IDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh
        }
        return mesh
    }
}
