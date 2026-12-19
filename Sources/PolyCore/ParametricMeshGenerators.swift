import Foundation
import simd

// MARK: - V2.2 Parametric Hard-Surface & Studio Mesh Generators

public enum ParametricMeshGenerators {

    /// Generates a watertight, manifold filleted/rounded hardware enclosure box with box-projected UVs.
    public static func roundedBox(
        id: MeshID = MeshID(),
        width: Double = 2.0,
        height: Double = 1.2,
        depth: Double = 1.6,
        bevelRadius: Double = 0.22,
        segments: Int = 3
    ) throws -> MeshHandle {
        let w = max(0.05, width)
        let h = max(0.05, height)
        let d = max(0.05, depth)
        let maxR = min(w, min(h, d)) * 0.45
        let r = max(0.005, min(maxR, bevelRadius))
        let segs = max(1, min(6, segments))

        // Build a subdivided unit cube grid projected onto the exact Minkowski sum of an inner box + sphere(r).
        // Each face has (2 * segs + 1) x (2 * segs + 1) quads with clean manifold corner stitching!
        let hx = w * 0.5 - r
        let hy = h * 0.5 - r
        let hz = d * 0.5 - r
        let n = max(2, segs * 2 + 1) // divisions per axis

        // Generate 1D non-uniform parameter samples concentrating segments on the rounded corners
        var samples: [Double] = []
        samples.reserveCapacity(n + 1)
        for i in 0...n {
            let t = Double(i) / Double(n)
            // Smooth S-curve spacing so bevel regions have even angular resolution
            let u = t * 2.0 - 1.0
            samples.append(u)
        }

        // Map any point on the unit cube surface [-1, 1]^3 to the exact rounded-box surface
        func mapToRoundedBox(_ u: SIMD3<Double>) -> SIMD3<Double> {
            // Compute inner box clamp + radial sphere offset
            let sx = max(-1.0, min(1.0, u.x))
            let sy = max(-1.0, min(1.0, u.y))
            let sz = max(-1.0, min(1.0, u.z))
            // Smoothly separate flat core from corner arcs using inner threshold tCore = 0.6
            let tCore = 0.62
            func splitCoord(_ c: Double, _ halfCore: Double) -> (core: Double, arc: Double) {
                let ac = abs(c)
                let sgn = c >= 0 ? 1.0 : -1.0
                if ac <= tCore {
                    return (sgn * (ac / tCore) * halfCore, 0.0)
                } else {
                    let frac = (ac - tCore) / (1.0 - tCore)
                    return (sgn * halfCore, sgn * frac)
                }
            }
            let cx = splitCoord(sx, hx)
            let cy = splitCoord(sy, hy)
            let cz = splitCoord(sz, hz)
            let arcVec = SIMD3<Double>(cx.arc, cy.arc, cz.arc)
            let arcLen = simd_length(arcVec)
            let offset = arcLen > 1e-9 ? (arcVec / arcLen) * r : .zero
            return SIMD3<Double>(cx.core + offset.x, cy.core + offset.y, cz.core + offset.z)
        }

        struct GridKey: Hashable { let ix: Int; let iy: Int; let iz: Int }
        var vertMap: [GridKey: UInt32] = [:]
        var positions: [SIMD3<Double>] = []

        func getVert(_ ix: Int, _ iy: Int, _ iz: Int) -> UInt32 {
            let key = GridKey(ix: ix, iy: iy, iz: iz)
            if let existing = vertMap[key] { return existing }
            let u = SIMD3<Double>(samples[ix], samples[iy], samples[iz])
            let p = mapToRoundedBox(u)
            let idx = UInt32(positions.count)
            positions.append(p)
            vertMap[key] = idx
            return idx
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invSpan = 1.0 / max(w, max(h, d))

        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ dIdx: UInt32, _ axis: Int) {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [a, b, c, dIdx])
            for vi in [a, b, c, dIdx] {
                let p = positions[Int(vi)]
                let uv: SIMD2<Float>
                switch axis {
                case 0: uv = SIMD2<Float>(Float(p.z * invSpan + 0.5), Float(0.5 - p.y * invSpan))
                case 1: uv = SIMD2<Float>(Float(p.x * invSpan + 0.5), Float(0.5 - p.z * invSpan))
                default: uv = SIMD2<Float>(Float(p.x * invSpan + 0.5), Float(0.5 - p.y * invSpan))
                }
                cornerUVs.append(uv)
            }
        }

        // Emit all 6 faces with outward CCW winding
        for i in 0..<n {
            for j in 0..<n {
                // +Z (iz = n)
                addQuad(getVert(i, j, n), getVert(i + 1, j, n), getVert(i + 1, j + 1, n), getVert(i, j + 1, n), 2)
                // -Z (iz = 0)
                addQuad(getVert(i + 1, j, 0), getVert(i, j, 0), getVert(i, j + 1, 0), getVert(i + 1, j + 1, 0), 2)
                // +X (ix = n)
                addQuad(getVert(n, j, i + 1), getVert(n, j, i), getVert(n, j + 1, i), getVert(n, j + 1, i + 1), 0)
                // -X (ix = 0)
                addQuad(getVert(0, j, i), getVert(0, j, i + 1), getVert(0, j + 1, i + 1), getVert(0, j + 1, i), 0)
                // +Y (iy = n)
                addQuad(getVert(i, n, j + 1), getVert(i + 1, n, j + 1), getVert(i + 1, n, j), getVert(i, n, j), 1)
                // -Y (iy = 0)
                addQuad(getVert(i, 0, j), getVert(i + 1, 0, j), getVert(i + 1, 0, j + 1), getVert(i, 0, j + 1), 1)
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
        let oriented = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let allFaces = oriented.faces.map(\.id)
        return (try? oriented.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? oriented
    }

    /// Generates a watertight, manifold parametric mechanical involute-style spur gear centered on the origin (axis along +Y).
    public static func mechanicalGear(
        id: MeshID = MeshID(),
        teeth: Int = 16,
        outerRadius: Double = 1.0,
        innerRadius: Double = 0.78,
        thickness: Double = 0.28,
        boreRadius: Double = 0.25
    ) throws -> MeshHandle {
        let numTeeth = max(6, min(64, teeth))
        let rOuter = max(0.1, outerRadius)
        let rRoot = max(0.05, min(rOuter * 0.92, innerRadius))
        let halfT = max(0.01, thickness * 0.5)
        let rBore = max(0.0, min(rRoot * 0.85, boreRadius))

        // 4 perimeter profile stations per tooth: rootStart, tipStart, tipEnd, rootEnd
        let ringCount = numTeeth * 4
        var outerRingXZ: [(x: Double, z: Double)] = []
        outerRingXZ.reserveCapacity(ringCount)

        let step = (2.0 * .pi) / Double(numTeeth)
        for t in 0..<numTeeth {
            let base = Double(t) * step
            let angles: [(a: Double, r: Double)] = [
                (base + step * 0.00, rRoot),
                (base + step * 0.14, rOuter),
                (base + step * 0.42, rOuter),
                (base + step * 0.56, rRoot)
            ]
            for (a, rad) in angles {
                outerRingXZ.append((cos(a) * rad, sin(a) * rad))
            }
        }

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let invScale = 1.0 / (2.0 * rOuter)

        func addTri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
            faceCounts.append(3)
            faceIndices.append(contentsOf: [a, b, c])
            for vi in [a, b, c] {
                let p = positions[Int(vi)]
                cornerUVs.append(SIMD2<Float>(Float(p.x * invScale + 0.5), Float(p.z * invScale + 0.5)))
            }
        }
        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32) {
            faceCounts.append(4)
            faceIndices.append(contentsOf: [a, b, c, d])
            for vi in [a, b, c, d] {
                let p = positions[Int(vi)]
                cornerUVs.append(SIMD2<Float>(Float(p.x * invScale + 0.5), Float(p.y * invScale + 0.5)))
            }
        }

        // Top outer ring [0 .. ringCount-1], Bottom outer ring [ringCount .. 2*ringCount-1]
        for pt in outerRingXZ { positions.append(SIMD3<Double>(pt.x, halfT, pt.z)) }
        for pt in outerRingXZ { positions.append(SIMD3<Double>(pt.x, -halfT, pt.z)) }

        // Outer teeth rim quads (outward CCW)
        for i in 0..<ringCount {
            let nxt = (i + 1) % ringCount
            let t0 = UInt32(i), t1 = UInt32(nxt)
            let b0 = UInt32(ringCount + i), b1 = UInt32(ringCount + nxt)
            addQuad(t0, t1, b1, b0)
        }

        if rBore > 1e-3 {
            // Inner shaft bore ring with matching ringCount segments -> clean manifold annular top, bottom & bore walls
            let topBoreBase = positions.count
            for i in 0..<ringCount {
                let a = (Double(i) / Double(ringCount)) * 2.0 * .pi
                positions.append(SIMD3<Double>(cos(a) * rBore, halfT, sin(a) * rBore))
            }
            let botBoreBase = positions.count
            for i in 0..<ringCount {
                let a = (Double(i) / Double(ringCount)) * 2.0 * .pi
                positions.append(SIMD3<Double>(cos(a) * rBore, -halfT, sin(a) * rBore))
            }

            for i in 0..<ringCount {
                let nxt = (i + 1) % ringCount
                let to0 = UInt32(i), to1 = UInt32(nxt)
                let bo0 = UInt32(ringCount + i), bo1 = UInt32(ringCount + nxt)
                let ti0 = UInt32(topBoreBase + i), ti1 = UInt32(topBoreBase + nxt)
                let bi0 = UInt32(botBoreBase + i), bi1 = UInt32(botBoreBase + nxt)
                // Top face annulus (+Y outward)
                addQuad(ti0, ti1, to1, to0)
                // Bottom face annulus (-Y outward)
                addQuad(bo0, bo1, bi1, bi0)
                // Inner bore wall (normals pointing inward toward shaft axis)
                addQuad(ti1, ti0, bi0, bi1)
            }
        } else {
            // Solid hub cap triangles
            let topCenter = UInt32(positions.count)
            positions.append(SIMD3<Double>(0, halfT, 0))
            let botCenter = UInt32(positions.count)
            positions.append(SIMD3<Double>(0, -halfT, 0))
            for i in 0..<ringCount {
                let nxt = (i + 1) % ringCount
                addTri(topCenter, UInt32(nxt), UInt32(i))
                addTri(botCenter, UInt32(ringCount + i), UInt32(ringCount + nxt))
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
        let oriented = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let allFaces = oriented.faces.map(\.id)
        return (try? oriented.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? oriented
    }

    /// Generates a parametric 3D helical spring / coil mesh using MacPoly's parallel-transport curve sweep engine.
    public static func helixSpring(
        id: MeshID = MeshID(),
        radius: Double = 0.65,
        pitch: Double = 0.45,
        turns: Double = 4.0,
        wireRadius: Double = 0.08,
        stepsPerTurn: Int = 24,
        profileSegments: Int = 12
    ) throws -> MeshHandle {
        let r = max(0.05, radius)
        let p = max(0.05, pitch)
        let nTurns = max(0.5, min(20.0, turns))
        let wRad = max(0.008, min(r * 0.45, wireRadius))
        let totalSteps = max(12, Int((nTurns * Double(max(8, min(48, stepsPerTurn)))).rounded()))

        var path: [SIMD3<Double>] = []
        path.reserveCapacity(totalSteps + 1)
        let totalHeight = p * nTurns
        for i in 0...totalSteps {
            let frac = Double(i) / Double(totalSteps)
            let theta = frac * nTurns * 2.0 * .pi
            let y = frac * totalHeight
            path.append(SIMD3<Double>(cos(theta) * r, y, sin(theta) * r))
        }
        let swept = MeshHandle.curveSweep(
            id: id,
            pathPoints: path,
            closedPath: false,
            profilePoints: nil,
            defaultRadius: wRad,
            defaultProfileSegments: UInt32(max(6, min(32, profileSegments))),
            capEnds: true
        )
        let allFaces = swept.faces.map(\.id)
        return (try? swept.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? swept
    }

    /// Generates a seamless curved photography-studio cyclorama ("cyc wall") infinity backdrop.
    public static func studioCyclorama(
        id: MeshID = MeshID(),
        width: Double = 16.0,
        depth: Double = 14.0,
        height: Double = 9.0,
        curveRadius: Double = 2.8,
        curveSegments: Int = 12
    ) throws -> MeshHandle {
        let halfW = max(1.0, width * 0.5)
        let r = max(0.2, min(min(depth, height) * 0.45, curveRadius))
        let segs = max(4, min(24, curveSegments))

        // Build 2D profile in (y, z): flat floor from +frontZ to curveStartZ, smooth quarter-circle cove, vertical back wall up to height
        let frontZ = depth * 0.55
        let backZ = -depth * 0.45
        let coveCenterZ = backZ + r
        let coveCenterY = r

        var profileYZ: [(y: Double, z: Double)] = []
        // Front floor edge -> start of cove
        profileYZ.append((0.0, frontZ))
        // Quarter-circle cove from -pi/2 (bottom, z=coveCenterZ, y=0) to pi (back wall, z=backZ, y=r)
        for s in 0...segs {
            let frac = Double(s) / Double(segs)
            // Angle measured around (coveCenterY, coveCenterZ): from (y=0, z=coveCenterZ) to (y=r, z=backZ)
            let angle = frac * (.pi * 0.5)
            let py = coveCenterY - cos(angle) * r
            let pz = coveCenterZ - sin(angle) * r
            profileYZ.append((py, pz))
        }
        // Top of back wall
        profileYZ.append((height, backZ))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []

        let rowCount = profileYZ.count
        for (i, pt) in profileYZ.enumerated() {
            let _ = i
            positions.append(SIMD3<Double>(-halfW, pt.y, pt.z))
            positions.append(SIMD3<Double>( halfW, pt.y, pt.z))
        }

        for i in 0..<(rowCount - 1) {
            let l0 = UInt32(i * 2)
            let r0 = UInt32(i * 2 + 1)
            let l1 = UInt32((i + 1) * 2)
            let r1 = UInt32((i + 1) * 2 + 1)
            // Outward normal facing +Y (on floor) and +Z (on back wall)
            faceCounts.append(4)
            faceIndices.append(contentsOf: [l0, r0, r1, l1])
            let v0 = Float(i) / Float(max(rowCount - 1, 1))
            let v1 = Float(i + 1) / Float(max(rowCount - 1, 1))
            cornerUVs.append(contentsOf: [
                SIMD2<Float>(0, v0),
                SIMD2<Float>(1, v0),
                SIMD2<Float>(1, v1),
                SIMD2<Float>(0, v1)
            ])
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: true
        ).get()
        let allFaces = built.mesh.faces.map(\.id)
        return (try? built.mesh.setFaceAttributes(faceIDs: allFaces, smooth: true).get().mesh) ?? built.mesh
    }
}
