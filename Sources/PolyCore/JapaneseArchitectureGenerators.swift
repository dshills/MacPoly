import Foundation
import simd
import PolyGeometry

// ============================================================================
// V4.0 Traditional East-Asian Architectural Generators
// Watertight, manifold, multi-slot parametric Japanese temple & shrine assets
// ============================================================================

public enum JapaneseArchitectureGenerators {

    /// Generates a watertight, manifold swept-eave curved Japanese Pagoda Roof resting on Y = 0.
    /// Features concave upward-curving eaves (`sori`), flared upturned corners, stepped ridge beam (`mune`),
    /// and sculpted decorative ridge end caps.
    public static func pagodaRoof(
        width: Double = 4.6,
        depth: Double = 4.6,
        height: Double = 1.45,
        eaveFlare: Double = 0.34,
        segments: Int = 12
    ) throws -> MeshHandle {
        let w = max(1.0, min(width, 24.0))
        let d = max(1.0, min(depth, 24.0))
        let h = max(0.35, min(height, 10.0))
        let flare = max(0.0, min(eaveFlare, 0.85))
        let n = max(4, min(segments, 24))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func appendBox(
            center: SIMD3<Double>,
            size: SIMD3<Double>,
            slot: UInt32,
            tiltZ: Double = 0.0
        ) {
            let hx = size.x * 0.5
            let hy = size.y * 0.5
            let hz = size.z * 0.5
            let cT = cos(tiltZ)
            let sT = sin(tiltZ)
            let localVerts: [SIMD3<Double>] = [
                SIMD3<Double>(-hx, -hy, -hz),
                SIMD3<Double>( hx, -hy, -hz),
                SIMD3<Double>( hx,  hy, -hz),
                SIMD3<Double>(-hx,  hy, -hz),
                SIMD3<Double>(-hx, -hy,  hz),
                SIMD3<Double>( hx, -hy,  hz),
                SIMD3<Double>( hx,  hy,  hz),
                SIMD3<Double>(-hx,  hy,  hz)
            ]
            let base = UInt32(positions.count)
            for lv in localVerts {
                let rx = lv.x * cT - lv.y * sT
                let ry = lv.x * sT + lv.y * cT
                positions.append(center + SIMD3<Double>(rx, ry, lv.z))
            }
            let quads: [[UInt32]] = [
                [base + 0, base + 3, base + 2, base + 1], // -Z
                [base + 4, base + 5, base + 6, base + 7], // +Z
                [base + 0, base + 1, base + 5, base + 4], // -Y
                [base + 3, base + 7, base + 6, base + 2], // +Y
                [base + 0, base + 4, base + 7, base + 3], // -X
                [base + 1, base + 2, base + 6, base + 5]  // +X
            ]
            let quadUVs: [SIMD2<Float>] = [
                SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)
            ]
            for q in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: quadUVs)
                faceSlots.append(slot)
            }
        }

        // 1. Swept concave curved hipped roof shell (watertight top surface + soffit underside + fascia rim)
        // Parametric grid (n+1) x (n+1) in u,v in [-1, 1]
        let gridCount = n + 1
        let thickness = max(0.08, h * 0.11)
        let ridgeHalfX = max(0.08, (w - d) * 0.25)

        func roofSurfaceY(u: Double, v: Double) -> Double {
            // Distance from central ridge (square pyramid when w == d, hipped ridge when w > d)
            let au = abs(u)
            let av = abs(v)
            let ridgeFracX = ridgeHalfX / (w * 0.5)
            let dx = max(0.0, (au - ridgeFracX) / max(0.05, 1.0 - ridgeFracX))
            let dist = max(dx, av) // 0 at ridge -> 1 at outer eave
            // Concave sag (sori): steeper near peak, flaring gently near eaves
            let slope = pow(max(0.0, 1.0 - dist), 1.68)
            // Classic upturned corner lift (strongest near |u|=1 AND |v|=1)
            let cornerPower = pow(au * av, 1.85)
            let cornerLift = flare * h * cornerPower * pow(dist, 1.2)
            return h * slope + cornerLift
        }

        func roofXY(u: Double, v: Double) -> (Double, Double) {
            // Subtle outward corner flare at the eaves
            let cornerFlare = 1.0 + 0.065 * flare * pow(abs(u * v), 2.0)
            return (u * (w * 0.5) * cornerFlare, v * (d * 0.5) * cornerFlare)
        }

        let topStart = UInt32(positions.count)
        for j in 0..<gridCount {
            let v = -1.0 + 2.0 * (Double(j) / Double(n))
            for i in 0..<gridCount {
                let u = -1.0 + 2.0 * (Double(i) / Double(n))
                let (x, z) = roofXY(u: u, v: v)
                let y = roofSurfaceY(u: u, v: v) + thickness
                positions.append(SIMD3<Double>(x, y, z))
            }
        }

        let botStart = UInt32(positions.count)
        for j in 0..<gridCount {
            let v = -1.0 + 2.0 * (Double(j) / Double(n))
            for i in 0..<gridCount {
                let u = -1.0 + 2.0 * (Double(i) / Double(n))
                let (x, z) = roofXY(u: u, v: v)
                let y = max(0.0, roofSurfaceY(u: u, v: v))
                positions.append(SIMD3<Double>(x, y, z))
            }
        }

        func topIdx(_ i: Int, _ j: Int) -> UInt32 { topStart + UInt32(j * gridCount + i) }
        func botIdx(_ i: Int, _ j: Int) -> UInt32 { botStart + UInt32(j * gridCount + i) }

        // Top tiled roof surface (slot 0) & underside wood soffit (slot 1)
        for j in 0..<n {
            let v0 = Float(j) / Float(n)
            let v1 = Float(j + 1) / Float(n)
            for i in 0..<n {
                let u0 = Float(i) / Float(n)
                let u1 = Float(i + 1) / Float(n)
                // Top surface (+Y outward: CCW looking from +Y is (i,j)->(i,j+1)->(i+1,j+1)->(i+1,j))
                faceCounts.append(4)
                faceIndices.append(contentsOf: [topIdx(i, j), topIdx(i, j + 1), topIdx(i + 1, j + 1), topIdx(i + 1, j)])
                cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u0, v1), SIMD2(u1, v1), SIMD2(u1, v0)])
                faceSlots.append(0)

                // Underside soffit (-Y outward: reversed winding)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [botIdx(i, j), botIdx(i + 1, j), botIdx(i + 1, j + 1), botIdx(i, j + 1)])
                cornerUVs.append(contentsOf: [SIMD2(u0, v0), SIMD2(u1, v0), SIMD2(u1, v1), SIMD2(u0, v1)])
                faceSlots.append(1)
            }
        }

        // Fascia perimeter stitching top & bottom edges into a 100% watertight shell (slot 0)
        // North edge (j = 0, -Z)
        for i in 0..<n {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [botIdx(i, 0), topIdx(i, 0), topIdx(i + 1, 0), botIdx(i + 1, 0)])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0)])
            faceSlots.append(0)
        }
        // South edge (j = n, +Z)
        for i in 0..<n {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [botIdx(i + 1, n), topIdx(i + 1, n), topIdx(i, n), botIdx(i, n)])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0)])
            faceSlots.append(0)
        }
        // West edge (i = 0, -X)
        for j in 0..<n {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [botIdx(0, j + 1), topIdx(0, j + 1), topIdx(0, j), botIdx(0, j)])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0)])
            faceSlots.append(0)
        }
        // East edge (i = n, +X)
        for j in 0..<n {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [botIdx(n, j), topIdx(n, j), topIdx(n, j + 1), botIdx(n, j + 1)])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(0, 1), SIMD2(1, 1), SIMD2(1, 0)])
            faceSlots.append(0)
        }

        // 2. Sculpted Ridge Beam (`mune`) & Ornate End Caps atop the roof crest (slot 0)
        let ridgeLen = max(w * 0.24, ridgeHalfX * 2.0 + 0.35)
        let ridgeY = h + thickness
        appendBox(
            center: SIMD3<Double>(0.0, ridgeY + h * 0.08, 0.0),
            size: SIMD3<Double>(ridgeLen, h * 0.16, max(0.16, d * 0.065)),
            slot: 0
        )
        // Decorative upturned ridge finials (`onigawara` / `shachihoko` crest blocks)
        let capSize = SIMD3<Double>(max(0.14, ridgeLen * 0.10), h * 0.28, max(0.20, d * 0.08))
        appendBox(center: SIMD3<Double>(-ridgeLen * 0.5, ridgeY + h * 0.14, 0.0), size: capSize, slot: 0, tiltZ: 0.18)
        appendBox(center: SIMD3<Double>( ridgeLen * 0.5, ridgeY + h * 0.14, 0.0), size: capSize, slot: 0, tiltZ: -0.18)

        let built = try MeshHandle.buildFromRaw(
            id: MeshID(),
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let faces = mesh.faces
        let slot1IDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? f.id : nil
        }
        if !slot1IDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh) ?? mesh
        }
        return mesh
    }

    /// Generates a watertight, manifold 2-slot Traditional Japanese Shinto Torii Gate resting on Y = 0.
    /// - Slot 0: Vermilion-lacquered pillars (`hashira`), curved lower lintel (`shimaki`), tie-beam (`nuki`), and wedges (`kusabi`).
    /// - Slot 1: Obsidian-lacquered curved top cap (`kasagi`), central shrine plaque (`gakuzuka`), and granite base pedestals (`nemaki`).
    public static func toriiGate(
        span: Double = 3.2,
        height: Double = 4.2,
        pillarRadius: Double = 0.18,
        segments: Int = 20
    ) throws -> MeshHandle {
        let sp = max(1.4, min(span, 14.0))
        let h = max(2.0, min(height, 16.0))
        let rP = max(0.08, min(pillarRadius, sp * 0.14))
        let segs = max(10, min(segments, 36))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSlots: [UInt32] = []

        func addCylinder(
            bottomCenter: SIMD3<Double>,
            topCenter: SIMD3<Double>,
            rBottom: Double,
            rTop: Double,
            slot: UInt32
        ) {
            let axis = topCenter - bottomCenter
            let len = simd_length(axis)
            guard len > 1e-5 else { return }
            let up = axis / len
            let ref = (abs(up.y) < 0.95) ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(0, 0, 1)
            let right = simd_normalize(simd_cross(up, ref))
            let fwd = simd_cross(right, up)

            let botCenterIdx = UInt32(positions.count); positions.append(bottomCenter)
            let topCenterIdx = UInt32(positions.count); positions.append(topCenter)
            let r0Start = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                let dir = right * cos(a) + fwd * sin(a)
                positions.append(bottomCenter + dir * rBottom)
            }
            let r1Start = UInt32(positions.count)
            for s in 0..<segs {
                let a = (Double(s) / Double(segs)) * 2.0 * .pi
                let dir = right * cos(a) + fwd * sin(a)
                positions.append(topCenter + dir * rTop)
            }

            for s in 0..<segs {
                let sn = (s + 1) % segs
                let u0 = Float(s) / Float(segs)
                let u1 = Float(s + 1) / Float(segs)
                // Side quad
                faceCounts.append(4)
                faceIndices.append(contentsOf: [r0Start + UInt32(s), r0Start + UInt32(sn), r1Start + UInt32(sn), r1Start + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                faceSlots.append(slot)
                // Bottom cap
                faceCounts.append(3)
                faceIndices.append(contentsOf: [botCenterIdx, r0Start + UInt32(sn), r0Start + UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u1, 0), SIMD2(u0, 0)])
                faceSlots.append(slot)
                // Top cap
                faceCounts.append(3)
                faceIndices.append(contentsOf: [topCenterIdx, r1Start + UInt32(s), r1Start + UInt32(sn)])
                cornerUVs.append(contentsOf: [SIMD2(0.5, 0.5), SIMD2(u0, 1), SIMD2(u1, 1)])
                faceSlots.append(slot)
            }
        }

        func addCurvedBeam(
            halfLength: Double,
            baseY: Double,
            heightY: Double,
            depthZ: Double,
            curveLift: Double,
            segmentsX: Int,
            slot: UInt32
        ) {
            let nx = max(4, segmentsX)
            let hz = depthZ * 0.5
            let ringStart = UInt32(positions.count)
            // Each cross-section ring has 4 vertices: 0=(-Z,bot), 1=(+Z,bot), 2=(+Z,top), 3=(-Z,top)
            for i in 0...nx {
                let t = -1.0 + 2.0 * (Double(i) / Double(nx))
                let x = t * halfLength
                let lift = curveLift * (t * t * t * t * 0.55 + t * t * 0.45)
                let y0 = baseY + lift
                let y1 = y0 + heightY
                // Slight outward taper at the upturned tips
                let tipFlare = 1.0 + 0.14 * (t * t)
                positions.append(SIMD3<Double>(x, y0, -hz))
                positions.append(SIMD3<Double>(x, y0,  hz))
                positions.append(SIMD3<Double>(x, y1,  hz * tipFlare))
                positions.append(SIMD3<Double>(x, y1, -hz * tipFlare))
            }
            for i in 0..<nx {
                let a = ringStart + UInt32(i * 4)
                let b = ringStart + UInt32((i + 1) * 4)
                let u0 = Float(i) / Float(nx)
                let u1 = Float(i + 1) / Float(nx)
                let sides: [(UInt32, UInt32, UInt32, UInt32)] = [
                    (a + 0, b + 0, b + 1, a + 1), // bottom
                    (a + 1, b + 1, b + 2, a + 2), // +Z
                    (a + 2, b + 2, b + 3, a + 3), // top
                    (a + 3, b + 3, b + 0, a + 0)  // -Z
                ]
                for s in sides {
                    faceCounts.append(4)
                    faceIndices.append(contentsOf: [s.0, s.1, s.2, s.3])
                    cornerUVs.append(contentsOf: [SIMD2(u0, 0), SIMD2(u1, 0), SIMD2(u1, 1), SIMD2(u0, 1)])
                    faceSlots.append(slot)
                }
            }
            // End caps (-X and +X)
            let first = ringStart
            let last = ringStart + UInt32(nx * 4)
            faceCounts.append(4)
            faceIndices.append(contentsOf: [first + 0, first + 1, first + 2, first + 3])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
            faceSlots.append(slot)

            faceCounts.append(4)
            faceIndices.append(contentsOf: [last + 0, last + 3, last + 2, last + 1])
            cornerUVs.append(contentsOf: [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)])
            faceSlots.append(slot)
        }

        let halfSpan = sp * 0.5
        let inwardTilt = min(0.14, sp * 0.032) // classic graceful inward lean (`korobi`)
        let basePedestalH = h * 0.14

        // 1. Granite base pedestals (`nemaki`) - slot 1
        addCylinder(
            bottomCenter: SIMD3<Double>(-halfSpan, 0.0, 0.0),
            topCenter: SIMD3<Double>(-halfSpan + inwardTilt * 0.14, basePedestalH, 0.0),
            rBottom: rP * 1.38,
            rTop: rP * 1.24,
            slot: 1
        )
        addCylinder(
            bottomCenter: SIMD3<Double>(halfSpan, 0.0, 0.0),
            topCenter: SIMD3<Double>(halfSpan - inwardTilt * 0.14, basePedestalH, 0.0),
            rBottom: rP * 1.38,
            rTop: rP * 1.24,
            slot: 1
        )

        // 2. Twin tapered vermilion pillars (`hashira`) - slot 0
        let pillarTopY = h * 0.90
        addCylinder(
            bottomCenter: SIMD3<Double>(-halfSpan + inwardTilt * 0.12, basePedestalH * 0.92, 0.0),
            topCenter: SIMD3<Double>(-halfSpan + inwardTilt, pillarTopY, 0.0),
            rBottom: rP * 1.04,
            rTop: rP * 0.88,
            slot: 0
        )
        addCylinder(
            bottomCenter: SIMD3<Double>(halfSpan - inwardTilt * 0.12, basePedestalH * 0.92, 0.0),
            topCenter: SIMD3<Double>(halfSpan - inwardTilt, pillarTopY, 0.0),
            rBottom: rP * 1.04,
            rTop: rP * 0.88,
            slot: 0
        )

        // 3. Secondary horizontal tie-beam (`nuki`) - slot 0
        let nukiY = h * 0.72
        let nukiH = rP * 1.15
        addCurvedBeam(
            halfLength: halfSpan * 1.26,
            baseY: nukiY,
            heightY: nukiH,
            depthZ: rP * 0.95,
            curveLift: 0.0,
            segmentsX: 6,
            slot: 0
        )

        // 4. Lower curved vermilion lintel (`shimaki`) - slot 0
        let shimakiY = pillarTopY - rP * 0.35
        let shimakiH = rP * 0.85
        let curveLift = h * 0.085
        addCurvedBeam(
            halfLength: halfSpan * 1.46,
            baseY: shimakiY,
            heightY: shimakiH,
            depthZ: rP * 1.75,
            curveLift: curveLift,
            segmentsX: 16,
            slot: 0
        )

        // 5. Upper black-lacquered overhanging lintel cap (`kasagi`) - slot 1
        addCurvedBeam(
            halfLength: halfSpan * 1.54,
            baseY: shimakiY + shimakiH * 0.92,
            heightY: rP * 0.95,
            depthZ: rP * 2.25,
            curveLift: curveLift * 1.12,
            segmentsX: 16,
            slot: 1
        )

        // 6. Central Shrine Name Plaque (`gakuzuka`) between `nuki` & `shimaki` - slot 1
        let plaqueH = max(0.15, shimakiY - (nukiY + nukiH) + 0.06)
        addCurvedBeam(
            halfLength: rP * 1.45,
            baseY: nukiY + nukiH - 0.03,
            heightY: plaqueH,
            depthZ: rP * 0.75,
            curveLift: 0.0,
            segmentsX: 2,
            slot: 1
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
        let faces = mesh.faces
        let slot1IDs = faces.enumerated().compactMap { idx, f in
            (idx < faceSlots.count && faceSlots[idx] == 1) ? f.id : nil
        }
        if !slot1IDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: slot1IDs, materialSlot: 1).get().mesh) ?? mesh
        }
        return mesh
    }
}
