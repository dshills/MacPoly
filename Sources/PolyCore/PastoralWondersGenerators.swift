import Foundation
import simd

/// V7.2 Pastoral Botanical & Classical Roman Engineering Generators
/// - `tulipFlowerBed`: Multi-row raised Dutch tulip garden bed with curved leaves, slender stems & cup-shaped tulip blooms.
/// - `romanAqueduct`: Monumental two-tier Pont-du-Gard Roman stone aqueduct with arched piers, cornice ledges & upper water channel.
public enum PastoralWondersGenerators {

    private struct Builder {
        var positions: [SIMD3<Double>] = []
        var faces: [[Int]] = []
        var faceSlots: [UInt32] = []

        mutating func addBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32) {
            let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
            let b = positions.count
            positions.append(contentsOf: [
                center + SIMD3(-hx, -hy, -hz), center + SIMD3( hx, -hy, -hz),
                center + SIMD3( hx,  hy, -hz), center + SIMD3(-hx,  hy, -hz),
                center + SIMD3(-hx, -hy,  hz), center + SIMD3( hx, -hy,  hz),
                center + SIMD3( hx,  hy,  hz), center + SIMD3(-hx,  hy,  hz)
            ])
            faces.append(contentsOf: [
                [b+4, b+5, b+6, b+7], [b+1, b+0, b+3, b+2],
                [b+5, b+1, b+2, b+6], [b+0, b+4, b+7, b+3],
                [b+7, b+6, b+2, b+3], [b+0, b+1, b+5, b+4]
            ])
            for _ in 0..<6 { faceSlots.append(slot) }
        }

        mutating func addFrustumY(centerBottom: SIMD3<Double>, rBottom: Double, rTop: Double, height: Double, sides: Int, slot: UInt32, capBottom: Bool = true, capTop: Bool = true) {
            let n = max(5, sides)
            let base = positions.count
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rBottom, 0, sin(a) * rBottom))
            }
            for i in 0..<n {
                let a = Double(i) / Double(n) * 2.0 * .pi
                positions.append(centerBottom + SIMD3(cos(a) * rTop, height, sin(a) * rTop))
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
                faceSlots.append(slot)
            }
            if capBottom && rBottom > 1e-4 {
                faces.append((0..<n).reversed().map { base + $0 })
                faceSlots.append(slot)
            }
            if capTop && rTop > 1e-4 {
                faces.append((0..<n).map { base + n + $0 })
                faceSlots.append(slot)
            }
        }

        mutating func addTube(from a: SIMD3<Double>, to b: SIMD3<Double>, rA: Double, rB: Double, sides: Int, slot: UInt32) {
            let dir = b - a
            let len = simd_length(dir)
            guard len > 1e-5 else { return }
            let axis = dir / len
            let upRef: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
            let u = simd_normalize(simd_cross(upRef, axis))
            let v = simd_cross(axis, u)
            let n = max(5, sides)
            let base = positions.count
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
            }
            for i in 0..<n {
                let ang = Double(i) / Double(n) * 2.0 * .pi
                positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
            }
            for i in 0..<n {
                let next = (i + 1) % n
                faces.append([base + i, base + next, base + n + next, base + n + i])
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
                    cornerUVs.append(SIMD2<Float>((ci == 1 || ci == 2) ? 1 : 0, (ci >= 2) ? 1 : 0))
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

    // MARK: - 1. Dutch Tulip Flower Bed (3 material slots: 0=rich soil/edging, 1=emerald stems/leaves, 2=tulip petals)

    public static func tulipFlowerBed(width: Double = 3.2, depth: Double = 1.6, rows: Int = 3) throws -> MeshHandle {
        let W = max(0.8, min(12.0, width))
        let D = max(0.6, min(8.0, depth))
        let nRows = max(2, min(6, rows))
        let nCols = max(3, min(12, Int(round(W / 0.42))))
        var b = Builder()

        // Raised loamy garden bed mound + timber/stone curb border (slot 0)
        b.addBox(center: SIMD3(0, 0.09, 0), size: SIMD3(W, 0.18, D), slot: 0)

        for r in 0..<nRows {
            let zFrac = (Double(r) + 0.5) / Double(nRows) - 0.5
            let zBase = zFrac * (D * 0.82)
            for c in 0..<nCols {
                let xFrac = (Double(c) + 0.5) / Double(nCols) - 0.5
                let seed = Double((r * 17 + c * 31) % 29) / 29.0
                let jitterX = (seed - 0.5) * 0.14
                let jitterZ = (Double((r * 23 + c * 13) % 19) / 19.0 - 0.5) * 0.12
                let x = xFrac * (W * 0.86) + jitterX
                let z = zBase + jitterZ
                let stemH = 0.44 + seed * 0.18
                let leanX = (seed - 0.5) * 0.06
                let leanZ = (Double((c * 7 + r * 5) % 11) / 11.0 - 0.5) * 0.06

                let rootPt = SIMD3<Double>(x, 0.16, z)
                let tipPt = SIMD3<Double>(x + leanX, 0.16 + stemH, z + leanZ)
                // Slender green stem (slot 1)
                b.addTube(from: rootPt, to: tipPt, rA: 0.018, rB: 0.014, sides: 5, slot: 1)

                // 2 arching lanceolate tulip leaves (slot 1)
                for leafSign in [-1.0, 1.0] {
                    let ang = seed * 6.283 + (leafSign > 0 ? 0.0 : .pi)
                    let leafTip = rootPt + SIMD3(cos(ang) * 0.14, stemH * 0.62, sin(ang) * 0.14)
                    b.addTube(from: rootPt + SIMD3(0, 0.02, 0), to: leafTip, rA: 0.032, rB: 0.008, sides: 5, slot: 1)
                }

                // Goblet cup-shaped tulip bloom (2 stacked frusta for organic tulip silhouette, slot 2)
                let cupR = 0.088 + seed * 0.022
                let cupH = 0.165 + seed * 0.03
                b.addFrustumY(centerBottom: tipPt - SIMD3(0, 0.02, 0), rBottom: cupR * 0.36, rTop: cupR, height: cupH * 0.52, sides: 7, slot: 2, capBottom: true, capTop: false)
                b.addFrustumY(centerBottom: tipPt + SIMD3(0, cupH * 0.50, 0), rBottom: cupR, rTop: cupR * 0.72, height: cupH * 0.48, sides: 7, slot: 2, capBottom: false, capTop: true)
            }
        }
        return try b.build()
    }

    // MARK: - 2. Roman Pont-du-Gard Aqueduct (3 material slots: 0=carved sandstone, 1=keystone/cornice, 2=flowing water)

    public static func romanAqueduct(length: Double = 16.0, height: Double = 6.2, arches: Int = 4) throws -> MeshHandle {
        let L = max(6.0, min(48.0, length))
        let H = max(3.0, min(18.0, height))
        let nArch = max(2, min(10, arches))
        let depth = H * 0.24
        var b = Builder()

        let lowerH = H * 0.54
        let upperH = H * 0.36
        let channelH = H * 0.10
        let bayW = L / Double(nArch)
        let pierW = bayW * 0.28

        // Lower Tier: Massive piers + semicircular masonry arches
        for i in 0...nArch {
            let x = -L * 0.5 + Double(i) * bayW
            // Pier footing & shaft (slot 0 + plinth cap slot 1)
            b.addBox(center: SIMD3(x, lowerH * 0.08, 0), size: SIMD3(pierW * 1.24, lowerH * 0.16, depth * 1.22), slot: 1)
            b.addBox(center: SIMD3(x, lowerH * 0.54, 0), size: SIMD3(pierW, lowerH * 0.88, depth), slot: 0)
            b.addBox(center: SIMD3(x, lowerH * 0.96, 0), size: SIMD3(pierW * 1.18, H * 0.025, depth * 1.15), slot: 1)
        }

        // Lower Arch Spandrels & Voussoirs
        let archR = (bayW - pierW) * 0.5
        let springY = lowerH - archR * 0.85
        let archSegs = 8
        for i in 0..<nArch {
            let cx = -L * 0.5 + (Double(i) + 0.5) * bayW
            for s in 0..<archSegs {
                let a0 = Double(s) / Double(archSegs) * .pi
                let a1 = Double(s + 1) / Double(archSegs) * .pi
                let aMid = (a0 + a1) * 0.5
                let vx = cx - cos(aMid) * (archR + pierW * 0.16)
                let vy = springY + sin(aMid) * (archR * 0.85)
                let segTop = lowerH
                let fillH = max(0.14, segTop - vy)
                let segW = (bayW - pierW) / Double(archSegs) * 1.12
                let isKeystone = (s == archSegs / 2 || s == archSegs / 2 - 1)
                b.addBox(center: SIMD3(vx, vy + fillH * 0.5, 0), size: SIMD3(segW, fillH, depth * (isKeystone ? 1.06 : 0.96)), slot: isKeystone ? 1 : 0)
            }
        }

        // Mid Cornice Walkway Ledge separating Lower & Upper Tiers (slot 1)
        b.addBox(center: SIMD3(0, lowerH + H * 0.02, 0), size: SIMD3(L + pierW * 1.3, H * 0.04, depth * 1.24), slot: 1)

        // Upper Tier: Double the arcade rhythm (2 * nArch slender Roman arches!)
        let upperBaseY = lowerH + H * 0.04
        let nUpper = nArch * 2
        let uBayW = L / Double(nUpper)
        let uPierW = uBayW * 0.28
        let uDepth = depth * 0.78
        for i in 0...nUpper {
            let x = -L * 0.5 + Double(i) * uBayW
            b.addBox(center: SIMD3(x, upperBaseY + upperH * 0.5, 0), size: SIMD3(uPierW, upperH, uDepth), slot: 0)
        }
        let uArchR = (uBayW - uPierW) * 0.5
        let uSpringY = upperBaseY + upperH - uArchR * 0.90
        for i in 0..<nUpper {
            let cx = -L * 0.5 + (Double(i) + 0.5) * uBayW
            for s in 0..<6 {
                let aMid = (Double(s) + 0.5) / 6.0 * .pi
                let vx = cx - cos(aMid) * (uArchR + uPierW * 0.14)
                let vy = uSpringY + sin(aMid) * (uArchR * 0.85)
                let fillH = max(0.10, (upperBaseY + upperH) - vy)
                b.addBox(center: SIMD3(vx, vy + fillH * 0.5, 0), size: SIMD3((uBayW - uPierW) / 6.0 * 1.15, fillH, uDepth * 0.96), slot: (s == 2 || s == 3) ? 1 : 0)
            }
        }

        // Top Specus Water Channel Parapets (slot 1) + Flowing Shimmering Water Ribbon (slot 2)
        let topY = upperBaseY + upperH
        b.addBox(center: SIMD3(0, topY + channelH * 0.25, 0), size: SIMD3(L + pierW * 1.2, channelH * 0.45, uDepth * 1.18), slot: 1)
        b.addBox(center: SIMD3(0, topY + channelH * 0.85,  uDepth * 0.42), size: SIMD3(L + pierW * 1.1, channelH * 0.85, uDepth * 0.18), slot: 0)
        b.addBox(center: SIMD3(0, topY + channelH * 0.85, -uDepth * 0.42), size: SIMD3(L + pierW * 1.1, channelH * 0.85, uDepth * 0.18), slot: 0)
        b.addBox(center: SIMD3(0, topY + channelH * 0.72, 0), size: SIMD3(L + pierW * 1.0, channelH * 0.28, uDepth * 0.64), slot: 2)

        return try b.build()
    }
}
