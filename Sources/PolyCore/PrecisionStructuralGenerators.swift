import Foundation
import simd

// MARK: - V3.0 Precision Structural, Architectural & Gemstone Generators

public enum GemstoneCutStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case brilliant
    case emerald
}

public enum ArchwayStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case semicircular
    case gothic
}

public enum PrecisionStructuralGenerators {

    // MARK: - 1. Faceted Gemstone (Round Brilliant & Emerald Step Cut)

    /// Generates a watertight, flat-faceted gemstone mesh ready for dielectric Path Tracing (IOR 1.77–2.42).
    /// Rests with its culet/base near `Y = -pavilionDepth` (or shifted so bottom rests at `Y = 0` if `restOnY0` is true).
    public static func facetedGemstone(
        id: MeshID = MeshID(),
        cut: GemstoneCutStyle = .brilliant,
        radius: Double = 0.5,
        crownHeight: Double = 0.20,
        pavilionDepth: Double = 0.45,
        facets: Int = 16,
        restOnY0: Bool = false
    ) throws -> MeshHandle {
        switch cut {
        case .brilliant:
            return try buildRoundBrilliant(
                id: id,
                radius: radius,
                crownHeight: crownHeight,
                pavilionDepth: pavilionDepth,
                facets: facets,
                restOnY0: restOnY0
            )
        case .emerald:
            return try buildEmeraldCut(
                id: id,
                radius: radius,
                crownHeight: crownHeight,
                pavilionDepth: pavilionDepth,
                restOnY0: restOnY0
            )
        }
    }

    private static func buildRoundBrilliant(
        id: MeshID,
        radius: Double,
        crownHeight: Double,
        pavilionDepth: Double,
        facets: Int,
        restOnY0: Bool
    ) throws -> MeshHandle {
        let r = max(0.02, radius)
        let ch = max(0.01, crownHeight)
        let pd = max(0.02, pavilionDepth)
        let n = max(8, min(32, facets))
        let girdleHalf = max(0.004, r * 0.032)
        let yOffset = restOnY0 ? (pd + girdleHalf) : 0.0

        let rTable = r * 0.56
        let rCrownMid = r * 0.80
        let yTable = ch + girdleHalf + yOffset
        let yCrownMid = ch * 0.54 + girdleHalf + yOffset
        let yGirdleTop = girdleHalf + yOffset
        let yGirdleBot = -girdleHalf + yOffset
        let yCulet = -pd - girdleHalf + yOffset

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invSpan = 1.0 / (2.0 * r)

        // Using x = rad * cos(a), z = -rad * sin(a) so increasing i is strictly CCW viewed from +Y.
        func ringVertex(_ rad: Double, _ y: Double, _ angle: Double) -> UInt32 {
            let idx = UInt32(positions.count)
            positions.append(SIMD3<Double>(rad * cos(angle), y, -rad * sin(angle)))
            return idx
        }

        var tableRing: [UInt32] = []
        var crownMidRing: [UInt32] = []
        var girdleTopRing: [UInt32] = []
        var girdleBotRing: [UInt32] = []
        tableRing.reserveCapacity(n)
        crownMidRing.reserveCapacity(n)
        girdleTopRing.reserveCapacity(n)
        girdleBotRing.reserveCapacity(n)

        let step = (2.0 * .pi) / Double(n)
        for i in 0..<n {
            let a = Double(i) * step
            let aHalf = a + step * 0.5
            tableRing.append(ringVertex(rTable, yTable, a))
            crownMidRing.append(ringVertex(rCrownMid, yCrownMid, aHalf))
            girdleTopRing.append(ringVertex(r, yGirdleTop, a))
            girdleBotRing.append(ringVertex(r, yGirdleBot, a))
        }
        let tableCenter = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, yTable, 0))
        let culetIdx = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, yCulet, 0))

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.x * invSpan + 0.5), Float(p.z * invSpan + 0.5))
        }

        func addTri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
            faceCounts.append(3)
            faceIndices.append(contentsOf: [a, b, c])
            cornerUVs.append(contentsOf: [uvFor(a), uvFor(b), uvFor(c)])
        }

        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [a, b, c, d])
            cornerUVs.append(contentsOf: [uvFor(a), uvFor(b), uvFor(c), uvFor(d)])
        }

        for i in 0..<n {
            let next = (i + 1) % n
            let prev = (i + n - 1) % n

            // Top flat table fan (+Y outward)
            addTri(tableCenter, tableRing[i], tableRing[next])

            // Star facet (between table edge and crownMid vertex)
            addTri(tableRing[i], crownMidRing[i], tableRing[next])

            // Upper girdle facet (between girdleTop edge and crownMid vertex)
            addTri(girdleTopRing[i], girdleTopRing[next], crownMidRing[i])

            // Bezel kite facet split along radial ridge (table[i] -> girdleTop[i] flanked by crownMid[prev] and crownMid[i])
            addTri(tableRing[i], girdleTopRing[i], crownMidRing[i])
            addTri(tableRing[i], crownMidRing[prev], girdleTopRing[i])

            // Girdle rim quad (radially outward)
            addQuad(girdleBotRing[i], girdleBotRing[next], girdleTopRing[next], girdleTopRing[i])

            // Pavilion main facet converging to sharp culet
            addTri(culetIdx, girdleBotRing[next], girdleBotRing[i])
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }

    private static func buildEmeraldCut(
        id: MeshID,
        radius: Double,
        crownHeight: Double,
        pavilionDepth: Double,
        restOnY0: Bool
    ) throws -> MeshHandle {
        let rx = max(0.02, radius * 0.78)
        let rz = max(0.02, radius * 1.10)
        let ch = max(0.01, crownHeight)
        let pd = max(0.02, pavilionDepth)
        let girdleHalf = max(0.004, radius * 0.03)
        let yOffset = restOnY0 ? (pd + girdleHalf) : 0.0

        // 8-vertex chamfered rectangle in CCW order when viewed from +Y
        func chamferedRing(scaleX: Double, scaleZ: Double, chamfer: Double, y: Double) -> [SIMD3<Double>] {
            let hx = rx * scaleX
            let hz = rz * scaleZ
            let c = min(hx, hz) * chamfer
            return [
                SIMD3<Double>( hx - c, y,  hz),
                SIMD3<Double>( hx,     y,  hz - c),
                SIMD3<Double>( hx,     y, -hz + c),
                SIMD3<Double>( hx - c, y, -hz),
                SIMD3<Double>(-hx + c, y, -hz),
                SIMD3<Double>(-hx,     y, -hz + c),
                SIMD3<Double>(-hx,     y,  hz - c),
                SIMD3<Double>(-hx + c, y,  hz)
            ]
        }

        let tiers: [(sx: Double, sz: Double, c: Double, y: Double)] = [
            (0.62, 0.66, 0.24,  ch + girdleHalf + yOffset),          // 0: table
            (0.82, 0.84, 0.24,  ch * 0.52 + girdleHalf + yOffset),   // 1: crown step
            (1.00, 1.00, 0.24,  girdleHalf + yOffset),               // 2: girdle top
            (1.00, 1.00, 0.24, -girdleHalf + yOffset),               // 3: girdle bot
            (0.64, 0.68, 0.24, -pd * 0.55 - girdleHalf + yOffset),   // 4: pavilion step
            (0.18, 0.30, 0.22, -pd - girdleHalf + yOffset)           // 5: keel base
        ]

        var positions: [SIMD3<Double>] = []
        var rings: [[UInt32]] = []
        for t in tiers {
            let pts = chamferedRing(scaleX: t.sx, scaleZ: t.sz, chamfer: t.c, y: t.y)
            let base = UInt32(positions.count)
            positions.append(contentsOf: pts)
            rings.append((0..<8).map { base + UInt32($0) })
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invSpan = 1.0 / (2.0 * max(rx, rz))

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.x * invSpan + 0.5), Float(p.z * invSpan + 0.5))
        }

        // Top table octagon (+Y)
        faceCounts.append(8)
        faceIndices.append(contentsOf: rings[0])
        cornerUVs.append(contentsOf: rings[0].map(uvFor))

        // Stepped side quads connecting consecutive rings
        for rIdx in 0..<(rings.count - 1) {
            let top = rings[rIdx]
            let bot = rings[rIdx + 1]
            for i in 0..<8 {
                let next = (i + 1) % 8
                faceCounts.append(4)
                let q = [bot[i], bot[next], top[next], top[i]]
                faceIndices.append(contentsOf: q)
                cornerUVs.append(contentsOf: q.map(uvFor))
            }
        }

        // Bottom keel octagon (-Y, reversed winding)
        let keelRev = Array(rings.last!.reversed())
        faceCounts.append(8)
        faceIndices.append(contentsOf: keelRev)
        cornerUVs.append(contentsOf: keelRev.map(uvFor))

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }

    // MARK: - 2. Parametric Masonry / Gothic Archway

    /// Generates a watertight, manifold classical semicircular or pointed Gothic stone archway resting cleanly on `Y = 0`.
    public static func archway(
        id: MeshID = MeshID(),
        style: ArchwayStyle = .semicircular,
        span: Double = 2.4,
        height: Double = 3.2,
        depth: Double = 0.65,
        archThickness: Double = 0.42,
        segments: Int = 20
    ) throws -> MeshHandle {
        let innerSpan = max(0.3, span)
        let halfSpan = innerSpan * 0.5
        let thick = max(0.08, archThickness)
        let halfDepth = max(0.05, depth * 0.5)
        let segs = max(6, min(64, segments))

        let archRise: Double
        switch style {
        case .semicircular:
            archRise = halfSpan
        case .gothic:
            archRise = halfSpan * 1.45
        }
        let pierHeight = max(0.15, height - archRise - thick)

        // Build ordered profile stations from left base -> left springline -> arch curve -> right springline -> right base.
        // At every station k, inner[k] is the intrados and outer[k] is the extrados.
        var innerPts: [SIMD2<Double>] = []
        var outerPts: [SIMD2<Double>] = []

        // Base of left pier (Y = 0)
        innerPts.append(SIMD2<Double>(-halfSpan, 0.0))
        outerPts.append(SIMD2<Double>(-halfSpan - thick, 0.0))

        switch style {
        case .semicircular:
            for s in 0...segs {
                let t = Double(s) / Double(segs)
                let angle = Double.pi * (1.0 - t) // pi (left) -> 0 (right)
                let ca = cos(angle)
                let sa = sin(angle)
                let inP = SIMD2<Double>(ca * halfSpan, pierHeight + sa * halfSpan)
                let outP = SIMD2<Double>(ca * (halfSpan + thick), pierHeight + sa * (halfSpan + thick))
                innerPts.append(inP)
                outerPts.append(outP)
            }
        case .gothic:
            // Equilateral / lancet pointed arch: two circular arcs meeting at apex (0, pierHeight + archRise)
            let halfSegs = max(4, segs / 2)
            // Find circle center (cx, pierHeight) for left arc passing through (-halfSpan, pierHeight) and (0, pierHeight + archRise)
            // R_in = (halfSpan^2 + archRise^2) / (2 * halfSpan)
            let rIn = (halfSpan * halfSpan + archRise * archRise) / (2.0 * halfSpan)
            let cxLeft = rIn - halfSpan // > 0, center of left arc
            let maxTheta = atan2(archRise, cxLeft)

            // Left arc: theta from pi -> pi - maxTheta (sweeping up from (-halfSpan, pierHeight) to apex (0, pierHeight + archRise))
            for s in 0...halfSegs {
                let t = Double(s) / Double(halfSegs)
                let theta = Double.pi - t * maxTheta
                let dir = SIMD2<Double>(cos(theta), sin(theta))
                let inP = SIMD2<Double>(cxLeft + dir.x * rIn, pierHeight + dir.y * rIn)
                let outP: SIMD2<Double>
                if s == halfSegs {
                    // Clean mitered Gothic apex peak
                    let rOut = rIn + thick
                    let apexY = pierHeight + sqrt(max(1e-6, rOut * rOut - cxLeft * cxLeft))
                    outP = SIMD2<Double>(0.0, apexY)
                } else {
                    outP = SIMD2<Double>(cxLeft + dir.x * (rIn + thick), pierHeight + dir.y * (rIn + thick))
                }
                innerPts.append(inP)
                outerPts.append(outP)
            }
            // Right arc: theta from maxTheta -> 0 (sweeping down from apex to (+halfSpan, pierHeight))
            let cxRight = -cxLeft
            for s in 1...halfSegs {
                let t = Double(s) / Double(halfSegs)
                let theta = maxTheta * (1.0 - t)
                let dir = SIMD2<Double>(cos(theta), sin(theta))
                let inP = SIMD2<Double>(cxRight + dir.x * rIn, pierHeight + dir.y * rIn)
                let outP = SIMD2<Double>(cxRight + dir.x * (rIn + thick), pierHeight + dir.y * (rIn + thick))
                innerPts.append(inP)
                outerPts.append(outP)
            }
        }

        // Base of right pier (Y = 0)
        innerPts.append(SIMD2<Double>(halfSpan, 0.0))
        outerPts.append(SIMD2<Double>(halfSpan + thick, 0.0))

        let count = innerPts.count
        var positions: [SIMD3<Double>] = []
        positions.reserveCapacity(count * 4)

        var inF: [UInt32] = []
        var outF: [UInt32] = []
        var inB: [UInt32] = []
        var outB: [UInt32] = []

        for k in 0..<count {
            let pIn = innerPts[k]
            let pOut = outerPts[k]
            inF.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pIn.x, pIn.y, halfDepth))
            outF.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pOut.x, pOut.y, halfDepth))
            inB.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pIn.x, pIn.y, -halfDepth))
            outB.append(UInt32(positions.count)); positions.append(SIMD3<Double>(pOut.x, pOut.y, -halfDepth))
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invScale = 1.0 / max(innerSpan + 2.0 * thick, height)

        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, planarZ: Bool) {
            faceCounts.append(4)
            let q = [a, b, c, d]
            faceIndices.append(contentsOf: q)
            for idx in q {
                let p = positions[Int(idx)]
                if planarZ {
                    cornerUVs.append(SIMD2<Float>(Float(p.x * invScale + 0.5), Float(p.y * invScale)))
                } else {
                    cornerUVs.append(SIMD2<Float>(Float((p.x + p.y) * invScale), Float(p.z * invScale + 0.5)))
                }
            }
        }

        for k in 0..<(count - 1) {
            // Front face (+Z outward)
            addQuad(outF[k], inF[k], inF[k + 1], outF[k + 1], planarZ: true)
            // Back face (-Z outward)
            addQuad(outB[k], outB[k + 1], inB[k + 1], inB[k], planarZ: true)
            // Outer extrados wall
            addQuad(outF[k], outF[k + 1], outB[k + 1], outB[k], planarZ: false)
            // Inner intrados tunnel wall
            addQuad(inB[k], inB[k + 1], inF[k + 1], inF[k], planarZ: false)
        }

        // Left & right pier base caps (-Y outward, resting on Y = 0)
        addQuad(outF[0], outB[0], inB[0], inF[0], planarZ: false)
        let last = count - 1
        addQuad(inF[last], inB[last], outB[last], outF[last], planarZ: false)

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }

    // MARK: - 3. Parametric Geodesic Dome / Crystal Cloche

    /// Generates a watertight icosahedral Geodesic Sphere or thin-walled Crystal Geodesic Hemisphere Dome resting on `Y = 0`.
    public static func geodesicDome(
        id: MeshID = MeshID(),
        radius: Double = 1.2,
        subdivisions: Int = 2,
        hemisphere: Bool = true,
        wallThickness: Double = 0.035
    ) throws -> MeshHandle {
        let r = max(0.05, radius)
        let levels = max(0, min(3, subdivisions))

        // 1. Canonical unit icosahedron
        let phi = (1.0 + sqrt(5.0)) * 0.5
        let rawVerts: [SIMD3<Double>] = [
            SIMD3(-1,  phi, 0), SIMD3( 1,  phi, 0), SIMD3(-1, -phi, 0), SIMD3( 1, -phi, 0),
            SIMD3( 0, -1,  phi), SIMD3( 0,  1,  phi), SIMD3( 0, -1, -phi), SIMD3( 0,  1, -phi),
            SIMD3( phi, 0, -1), SIMD3( phi, 0,  1), SIMD3(-phi, 0, -1), SIMD3(-phi, 0,  1)
        ].map { simd_normalize($0) }

        var verts = rawVerts
        var tris: [(Int, Int, Int)] = [
            (0, 11, 5), (0, 5, 1), (0, 1, 7), (0, 7, 10), (0, 10, 11),
            (1, 5, 9), (5, 11, 4), (11, 10, 2), (10, 7, 6), (7, 1, 8),
            (3, 9, 4), (3, 4, 2), (3, 2, 6), (3, 6, 8), (3, 8, 9),
            (4, 9, 5), (2, 4, 11), (6, 2, 10), (8, 6, 7), (9, 8, 1)
        ]

        // 2. Geodesic frequency subdivision
        struct EdgeKey: Hashable { let a: Int; let b: Int }
        for _ in 0..<levels {
            var midCache: [EdgeKey: Int] = [:]
            func midpoint(_ i: Int, _ j: Int) -> Int {
                let key = EdgeKey(a: min(i, j), b: max(i, j))
                if let cached = midCache[key] { return cached }
                let m = simd_normalize((verts[i] + verts[j]) * 0.5)
                let idx = verts.count
                verts.append(m)
                midCache[key] = idx
                return idx
            }
            var nextTris: [(Int, Int, Int)] = []
            nextTris.reserveCapacity(tris.count * 4)
            for (a, b, c) in tris {
                let ab = midpoint(a, b)
                let bc = midpoint(b, c)
                let ca = midpoint(c, a)
                nextTris.append((a, ab, ca))
                nextTris.append((b, bc, ab))
                nextTris.append((c, ca, bc))
                nextTris.append((ab, bc, ca))
            }
            tris = nextTris
        }

        // Ensure outward winding on every triangle
        tris = tris.map { (a, b, c) in
            let n = simd_cross(verts[b] - verts[a], verts[c] - verts[a])
            let center = verts[a] + verts[b] + verts[c]
            return simd_dot(n, center) >= 0 ? (a, b, c) : (a, c, b)
        }

        if !hemisphere {
            let positions = verts.map { $0 * r }
            var faceCounts: [UInt32] = []
            var faceIndices: [UInt32] = []
            var cornerUVs: [SIMD2<Float>] = []
            for (a, b, c) in tris {
                faceCounts.append(3)
                faceIndices.append(contentsOf: [UInt32(a), UInt32(b), UInt32(c)])
                for idx in [a, b, c] {
                    let v = verts[idx]
                    let u = Float(atan2(v.z, v.x) / (2.0 * .pi) + 0.5)
                    let vv = Float(asin(max(-1.0, min(1.0, v.y))) / .pi + 0.5)
                    cornerUVs.append(SIMD2<Float>(u, vv))
                }
            }
            let built = try MeshHandle.buildFromRaw(
                id: id,
                positions: positions,
                faceCornerCounts: faceCounts,
                faceVertexIndices: faceIndices,
                cornerUVs: cornerUVs,
                allowReadOnlyFallback: false
            ).get()
            return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        }

        // 3. Hemisphere cloche dome: keep upper half triangles, flatten rim onto Y = 0, and solidify into a watertight thin shell!
        let hemiTris = tris.filter { (a, b, c) in
            (verts[a].y + verts[b].y + verts[c].y) / 3.0 >= -0.02
        }

        // Remap used vertices to compact outer shell indices
        var oldToNew: [Int: Int] = [:]
        var outerDirs: [SIMD3<Double>] = []
        var remappedTris: [(Int, Int, Int)] = []

        func mapVert(_ oldIdx: Int) -> Int {
            if let existing = oldToNew[oldIdx] { return existing }
            let newIdx = outerDirs.count
            oldToNew[oldIdx] = newIdx
            outerDirs.append(verts[oldIdx])
            return newIdx
        }
        for (a, b, c) in hemiTris {
            remappedTris.append((mapVert(a), mapVert(b), mapVert(c)))
        }

        // Find directed boundary edges (edges whose reverse is not present in remappedTris)
        struct DirEdge: Hashable { let from: Int; let to: Int }
        var edgeSet: Set<DirEdge> = []
        for (a, b, c) in remappedTris {
            edgeSet.insert(DirEdge(from: a, to: b))
            edgeSet.insert(DirEdge(from: b, to: c))
            edgeSet.insert(DirEdge(from: c, to: a))
        }
        var boundaryEdges: [DirEdge] = []
        var boundaryVerts: Set<Int> = []
        for e in edgeSet {
            if !edgeSet.contains(DirEdge(from: e.to, to: e.from)) {
                boundaryEdges.append(e)
                boundaryVerts.insert(e.from)
                boundaryVerts.insert(e.to)
            }
        }

        // Snap boundary rim vertices cleanly onto Y = 0 on circle of radius R
        var outerPositions: [SIMD3<Double>] = []
        outerPositions.reserveCapacity(outerDirs.count)
        for (idx, d) in outerDirs.enumerated() {
            if boundaryVerts.contains(idx) {
                let xz = SIMD2<Double>(d.x, d.z)
                let xzLen = max(1e-6, simd_length(xz))
                outerPositions.append(SIMD3<Double>(xz.x / xzLen * r, 0.0, xz.y / xzLen * r))
            } else {
                let yClamped = max(0.02 * r, d.y * r)
                let p = SIMD3<Double>(d.x * r, yClamped, d.z * r)
                outerPositions.append(simd_normalize(p) * r)
            }
        }

        let thick = max(0.004, min(r * 0.25, wallThickness))
        let rInner = max(0.01, r - thick)
        let nOuter = outerPositions.count

        var positions = outerPositions
        positions.reserveCapacity(nOuter * 2)
        for (idx, p) in outerPositions.enumerated() {
            if boundaryVerts.contains(idx) {
                let xz = SIMD2<Double>(p.x, p.z)
                let xzLen = max(1e-6, simd_length(xz))
                positions.append(SIMD3<Double>(xz.x / xzLen * rInner, 0.0, xz.y / xzLen * rInner))
            } else {
                positions.append(simd_normalize(p) * rInner)
            }
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []

        func uvForPos(_ p: SIMD3<Double>) -> SIMD2<Float> {
            let n = simd_length_squared(p) > 1e-12 ? simd_normalize(p) : SIMD3<Double>(0, 1, 0)
            return SIMD2<Float>(
                Float(atan2(n.z, n.x) / (2.0 * .pi) + 0.5),
                Float(asin(max(-1.0, min(1.0, n.y))) / .pi + 0.5)
            )
        }

        // Outer dome triangles
        for (a, b, c) in remappedTris {
            faceCounts.append(3)
            let tri = [UInt32(a), UInt32(b), UInt32(c)]
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: tri.map { uvForPos(positions[Int($0)]) })
        }

        // Inner dome triangles (reversed winding for inward cavity normal)
        for (a, b, c) in remappedTris {
            faceCounts.append(3)
            let tri = [UInt32(a + nOuter), UInt32(c + nOuter), UInt32(b + nOuter)]
            faceIndices.append(contentsOf: tri)
            cornerUVs.append(contentsOf: tri.map { uvForPos(positions[Int($0)]) })
        }

        // Set iteration varies between processes. Emit the rim in the order of its
        // first two face corners (to, from) so regenerated faces keep stable IDs.
        boundaryEdges.sort { ($0.to, $0.from) < ($1.to, $1.from) }
        for e in boundaryEdges {
            let oA = UInt32(e.from)
            let oB = UInt32(e.to)
            let iB = UInt32(e.to + nOuter)
            let iA = UInt32(e.from + nOuter)
            faceCounts.append(4)
            let q = [oB, oA, iA, iB]
            faceIndices.append(contentsOf: q)
            cornerUVs.append(contentsOf: q.map { uvForPos(positions[Int($0)]) })
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        return (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
    }
}
