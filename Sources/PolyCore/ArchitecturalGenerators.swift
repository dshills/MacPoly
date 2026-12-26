import Foundation
import simd

// MARK: - V2.5 Parametric Architectural & Organic 3D Generators

public enum ArchitecturalGenerators {

    /// Generates a classical fluted architectural column (square plinth + molded base + fluted shaft + capital) resting on Y = 0.
    public static func flutedColumn(
        id: MeshID = MeshID(),
        height: Double = 3.2,
        radius: Double = 0.28,
        fluteCount: Int = 20,
        fluteDepth: Double = 0.022
    ) throws -> MeshHandle {
        let h = max(0.5, height)
        let r = max(0.06, radius)
        let flutes = max(8, min(36, fluteCount))
        let fDepth = max(0.0, min(r * 0.22, fluteDepth))
        let radialSegs = flutes * 3

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var smoothFaceIndices: [Int] = []

        func appendBox(cx: Double, cy: Double, cz: Double, sx: Double, sy: Double, sz: Double) {
            let hx = sx * 0.5, hy = sy * 0.5, hz = sz * 0.5
            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3<Double>(cx - hx, cy - hy, cz - hz),
                SIMD3<Double>(cx + hx, cy - hy, cz - hz),
                SIMD3<Double>(cx + hx, cy + hy, cz - hz),
                SIMD3<Double>(cx - hx, cy + hy, cz - hz),
                SIMD3<Double>(cx - hx, cy - hy, cz + hz),
                SIMD3<Double>(cx + hx, cy - hy, cz + hz),
                SIMD3<Double>(cx + hx, cy + hy, cz + hz),
                SIMD3<Double>(cx - hx, cy + hy, cz + hz)
            ]
            positions.append(contentsOf: pts)
            let quads: [(UInt32, UInt32, UInt32, UInt32)] = [
                (4, 5, 6, 7), // +Z
                (1, 0, 3, 2), // -Z
                (5, 1, 2, 6), // +X
                (0, 4, 7, 3), // -X
                (7, 6, 2, 3), // +Y
                (0, 1, 5, 4)  // -Y
            ]
            for (a, b, c, d) in quads {
                faceCounts.append(4)
                faceIndices.append(contentsOf: [base + a, base + b, base + c, base + d])
                cornerUVs.append(contentsOf: [
                    SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)
                ])
            }
        }

        let plinthH = h * 0.075
        let capH = h * 0.085
        let plinthW = r * 2.75
        let capW = r * 2.85

        // 1. Square base plinth resting on Y = 0
        appendBox(cx: 0, cy: plinthH * 0.5, cz: 0, sx: plinthW, sy: plinthH, sz: plinthW)

        // 2. Fluted & molded column shaft (continuous revolved stations with entasis taper & sinusoidal flutes)
        let shaftBottom = plinthH * 0.96
        let shaftTop = h - capH * 0.96
        let shaftSpan = shaftTop - shaftBottom
        struct Station { let y: Double; let rad: Double; let fluteAmp: Double }
        let stations: [Station] = [
            Station(y: shaftBottom, rad: r * 1.24, fluteAmp: 0.0),
            Station(y: shaftBottom + shaftSpan * 0.035, rad: r * 1.28, fluteAmp: 0.0),
            Station(y: shaftBottom + shaftSpan * 0.07, rad: r * 1.06, fluteAmp: 0.0),
            Station(y: shaftBottom + shaftSpan * 0.10, rad: r * 1.01, fluteAmp: 1.0),
            Station(y: shaftBottom + shaftSpan * 0.35, rad: r * 0.99, fluteAmp: 1.0),
            Station(y: shaftBottom + shaftSpan * 0.65, rad: r * 0.94, fluteAmp: 1.0),
            Station(y: shaftBottom + shaftSpan * 0.88, rad: r * 0.89, fluteAmp: 1.0),
            Station(y: shaftBottom + shaftSpan * 0.92, rad: r * 0.92, fluteAmp: 0.0),
            Station(y: shaftBottom + shaftSpan * 0.96, rad: r * 1.15, fluteAmp: 0.0),
            Station(y: shaftTop, rad: r * 1.26, fluteAmp: 0.0)
        ]

        let ringBase = positions.count
        for st in stations {
            for s in 0..<radialSegs {
                let frac = Double(s) / Double(radialSegs)
                let angle = frac * 2.0 * .pi
                let fluteWave = max(0.0, cos(Double(flutes) * angle))
                let localR = st.rad - st.fluteAmp * fDepth * fluteWave
                positions.append(SIMD3<Double>(cos(angle) * localR, st.y, sin(angle) * localR))
            }
        }

        for rIdx in 0..<(stations.count - 1) {
            let v0 = Float(rIdx) / Float(stations.count - 1)
            let v1 = Float(rIdx + 1) / Float(stations.count - 1)
            for s in 0..<radialSegs {
                let nxt = (s + 1) % radialSegs
                let a = UInt32(ringBase + rIdx * radialSegs + s)
                let b = UInt32(ringBase + rIdx * radialSegs + nxt)
                let c = UInt32(ringBase + (rIdx + 1) * radialSegs + nxt)
                let d = UInt32(ringBase + (rIdx + 1) * radialSegs + s)
                // Outward CCW around +Y (since angle goes +X -> +Z, d->c->b->a points outward)
                smoothFaceIndices.append(faceCounts.count)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [a, d, c, b])
                let u0 = Float(s) / Float(radialSegs)
                let u1 = Float(s + 1) / Float(radialSegs)
                cornerUVs.append(contentsOf: [
                    SIMD2<Float>(u0, v0), SIMD2<Float>(u0, v1), SIMD2<Float>(u1, v1), SIMD2<Float>(u1, v0)
                ])
            }
        }
        // Cap bottom & top of shaft so shaft shell is watertight
        let botCenter = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, stations.first!.y, 0))
        let topCenter = UInt32(positions.count)
        positions.append(SIMD3<Double>(0, stations.last!.y, 0))
        let lastRingStart = ringBase + (stations.count - 1) * radialSegs
        for s in 0..<radialSegs {
            let nxt = (s + 1) % radialSegs
            faceCounts.append(3)
            faceIndices.append(contentsOf: [botCenter, UInt32(ringBase + s), UInt32(ringBase + nxt)])
            cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1, 0.5), SIMD2<Float>(0.5, 1)])
            faceCounts.append(3)
            faceIndices.append(contentsOf: [topCenter, UInt32(lastRingStart + nxt), UInt32(lastRingStart + s)])
            cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1, 0.5), SIMD2<Float>(0.5, 1)])
        }

        // 3. Square abacus capital at top
        appendBox(cx: 0, cy: h - capH * 0.5, cz: 0, sx: capW, sy: capH, sz: capW)

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: true
        ).get()
        if !smoothFaceIndices.isEmpty, !built.mesh.isReadOnlyPreview {
            let fArr = built.mesh.faces
            let sIDs = smoothFaceIndices.compactMap { $0 < fArr.count ? fArr[$0].id : nil }
            if !sIDs.isEmpty, case .success(let sm) = built.mesh.setFaceAttributes(faceIDs: sIDs, smooth: true) {
                return sm.mesh
            }
        }
        return built.mesh
    }

    /// Generates an architectural helical spiral staircase (central column + radial treads + swept outer handrail) resting on Y = 0.
    public static func spiralStaircase(
        id: MeshID = MeshID(),
        stepCount: Int = 16,
        totalHeight: Double = 3.2,
        outerRadius: Double = 1.35,
        innerRadius: Double = 0.24,
        totalTurns: Double = 1.0,
        includeHandrail: Bool = true
    ) throws -> MeshHandle {
        let steps = max(4, min(64, stepCount))
        let h = max(0.6, totalHeight)
        let rOut = max(0.45, outerRadius)
        let rIn = max(0.08, min(rOut * 0.45, innerRadius))
        let turns = max(0.25, min(4.0, totalTurns))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var smoothFaceIndices: [Int] = []

        func addQuad(_ a: UInt32, _ b: UInt32, _ c: UInt32, _ d: UInt32, smooth: Bool = false) {
            if smooth { smoothFaceIndices.append(faceCounts.count) }
            faceCounts.append(4)
            faceIndices.append(contentsOf: [a, b, c, d])
            cornerUVs.append(contentsOf: [
                SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)
            ])
        }
        func addTri(_ a: UInt32, _ b: UInt32, _ c: UInt32) {
            faceCounts.append(3)
            faceIndices.append(contentsOf: [a, b, c])
            cornerUVs.append(contentsOf: [SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(0.5, 1)])
        }

        // 1. Central structural column cylinder (height = h + 0.95m handrail post)
        let colSegs = 20
        let colH = includeHandrail ? (h + 0.95) : h
        let colBase = positions.count
        for i in 0..<colSegs {
            let a = (Double(i) / Double(colSegs)) * 2.0 * .pi
            positions.append(SIMD3<Double>(cos(a) * rIn, 0.0, sin(a) * rIn))
        }
        for i in 0..<colSegs {
            let a = (Double(i) / Double(colSegs)) * 2.0 * .pi
            positions.append(SIMD3<Double>(cos(a) * rIn, colH, sin(a) * rIn))
        }
        let colBotC = UInt32(positions.count); positions.append(SIMD3<Double>(0, 0, 0))
        let colTopC = UInt32(positions.count); positions.append(SIMD3<Double>(0, colH, 0))
        for i in 0..<colSegs {
            let nxt = (i + 1) % colSegs
            let b0 = UInt32(colBase + i), b1 = UInt32(colBase + nxt)
            let t0 = UInt32(colBase + colSegs + i), t1 = UInt32(colBase + colSegs + nxt)
            addQuad(b0, t0, t1, b1, smooth: true)
            addTri(colBotC, b0, b1)
            addTri(colTopC, t1, t0)
        }

        // 2. Wedge-shaped architectural treads spiraling around +Y
        let stepH = h / Double(steps)
        let treadThick = min(stepH * 0.42, 0.085)
        let angleStep = (turns * 2.0 * .pi) / Double(steps)
        let treadSweep = angleStep * 1.12 // slight overlap for clean shadow & visual continuity

        for s in 0..<steps {
            let a0 = Double(s) * angleStep
            let a1 = a0 + treadSweep
            let yTop = Double(s + 1) * stepH
            let yBot = max(0.0, yTop - treadThick)
            let rStart = rIn * 0.88

            let base = UInt32(positions.count)
            let pts: [SIMD3<Double>] = [
                SIMD3<Double>(cos(a0) * rStart, yBot, sin(a0) * rStart), // 0
                SIMD3<Double>(cos(a0) * rOut,   yBot, sin(a0) * rOut),   // 1
                SIMD3<Double>(cos(a1) * rOut,   yBot, sin(a1) * rOut),   // 2
                SIMD3<Double>(cos(a1) * rStart, yBot, sin(a1) * rStart), // 3
                SIMD3<Double>(cos(a0) * rStart, yTop, sin(a0) * rStart), // 4
                SIMD3<Double>(cos(a0) * rOut,   yTop, sin(a0) * rOut),   // 5
                SIMD3<Double>(cos(a1) * rOut,   yTop, sin(a1) * rOut),   // 6
                SIMD3<Double>(cos(a1) * rStart, yTop, sin(a1) * rStart)  // 7
            ]
            positions.append(contentsOf: pts)
            // Outward CCW faces
            addQuad(base + 4, base + 7, base + 6, base + 5) // Top (+Y)
            addQuad(base + 0, base + 1, base + 2, base + 3) // Bottom (-Y)
            addQuad(base + 1, base + 5, base + 6, base + 2) // Outer rim
            addQuad(base + 3, base + 7, base + 4, base + 0) // Inner rim
            addQuad(base + 0, base + 4, base + 5, base + 1) // Leading riser face
            addQuad(base + 2, base + 6, base + 7, base + 3) // Trailing riser face

            // Baluster post at outer edge of each step
            if includeHandrail {
                let am = (a0 + a1) * 0.5
                let rPost = rOut * 0.94
                let px = cos(am) * rPost, pz = sin(am) * rPost
                let pRad = 0.022
                let pTop = yTop + 0.92
                let pb = UInt32(positions.count)
                let pSegs = 6
                for k in 0..<pSegs {
                    let pa = (Double(k) / Double(pSegs)) * 2.0 * .pi
                    positions.append(SIMD3<Double>(px + cos(pa) * pRad, yTop, pz + sin(pa) * pRad))
                }
                for k in 0..<pSegs {
                    let pa = (Double(k) / Double(pSegs)) * 2.0 * .pi
                    positions.append(SIMD3<Double>(px + cos(pa) * pRad, pTop, pz + sin(pa) * pRad))
                }
                for k in 0..<pSegs {
                    let kn = (k + 1) % pSegs
                    addQuad(pb + UInt32(k), pb + UInt32(pSegs + k), pb + UInt32(pSegs + kn), pb + UInt32(kn), smooth: true)
                }
            }
        }

        // 3. Swept spiral handrail tube along outer perimeter
        if includeHandrail {
            let railSteps = max(24, steps * 3)
            let railSegs = 8
            let railRad = 0.036
            let rRail = rOut * 0.94
            let railBase = positions.count

            var centers: [SIMD3<Double>] = []
            centers.reserveCapacity(railSteps + 1)
            for i in 0...railSteps {
                let frac = Double(i) / Double(railSteps)
                let ang = frac * turns * 2.0 * .pi + treadSweep * 0.5
                let y = stepH + frac * (h - stepH) + 0.92
                centers.append(SIMD3<Double>(cos(ang) * rRail, y, sin(ang) * rRail))
            }

            for i in 0...railSteps {
                let prev = centers[max(0, i - 1)]
                let next = centers[min(railSteps, i + 1)]
                let tang = simd_normalize(next - prev)
                let upRef = SIMD3<Double>(0, 1, 0)
                let side = simd_normalize(simd_cross(tang, upRef))
                let binorm = simd_normalize(simd_cross(side, tang))
                for k in 0..<railSegs {
                    let ka = (Double(k) / Double(railSegs)) * 2.0 * .pi
                    let off = (side * cos(ka) + binorm * sin(ka)) * railRad
                    positions.append(centers[i] + off)
                }
            }
            for i in 0..<railSteps {
                for k in 0..<railSegs {
                    let kn = (k + 1) % railSegs
                    let a = UInt32(railBase + i * railSegs + k)
                    let b = UInt32(railBase + i * railSegs + kn)
                    let c = UInt32(railBase + (i + 1) * railSegs + kn)
                    let d = UInt32(railBase + (i + 1) * railSegs + k)
                    addQuad(a, b, c, d, smooth: true)
                }
            }
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: true
        ).get()
        if !smoothFaceIndices.isEmpty, !built.mesh.isReadOnlyPreview {
            let fArr = built.mesh.faces
            let sIDs = smoothFaceIndices.compactMap { $0 < fArr.count ? fArr[$0].id : nil }
            if !sIDs.isEmpty, case .success(let sm) = built.mesh.setFaceAttributes(faceIDs: sIDs, smooth: true) {
                return try sm.mesh.withPartsRightSideOut()
            }
        }
        return try built.mesh.withPartsRightSideOut()
    }

    /// Generates a deterministic branching 3D courtyard tree (tapered trunk + primary/secondary limbs + sculpted canopy clusters) resting on Y = 0.
    public static func proceduralTree(
        id: MeshID = MeshID(),
        height: Double = 3.6,
        trunkRadius: Double = 0.16,
        branchDepth: Int = 2,
        seed: UInt32 = 421
    ) throws -> MeshHandle {
        let h = max(1.0, height)
        let baseR = max(0.04, trunkRadius)
        let depth = max(1, min(3, branchDepth))

        var rngState: UInt64 = UInt64(seed) &* 6364136223846793005 &+ 1442695040888963407
        func nextUnit() -> Double {
            rngState = rngState &* 6364136223846793005 &+ 1442695040888963407
            return Double((rngState >> 33) & 0x7FFFFFFF) / Double(0x7FFFFFFF)
        }

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceMaterialSlots: [UInt32] = [] // slot 0 = bark, slot 1 = foliage

        func appendTaperedLimb(start: SIMD3<Double>, end: SIMD3<Double>, r0: Double, r1: Double, segs: Int) {
            let axis = end - start
            let len = simd_length(axis)
            guard len > 1e-4 else { return }
            let dir = axis / len
            let ref = abs(dir.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
            let u = simd_normalize(simd_cross(dir, ref))
            let v = simd_normalize(simd_cross(dir, u))

            let base = positions.count
            for i in 0..<segs {
                let a = (Double(i) / Double(segs)) * 2.0 * .pi
                let off = u * cos(a) + v * sin(a)
                positions.append(start + off * r0)
            }
            for i in 0..<segs {
                let a = (Double(i) / Double(segs)) * 2.0 * .pi
                let off = u * cos(a) + v * sin(a)
                positions.append(end + off * r1)
            }
            for i in 0..<segs {
                let nxt = (i + 1) % segs
                let a = UInt32(base + i), b = UInt32(base + nxt)
                let c = UInt32(base + segs + nxt), d = UInt32(base + segs + i)
                faceCounts.append(4)
                faceMaterialSlots.append(0)
                faceIndices.append(contentsOf: [a, d, c, b])
                cornerUVs.append(contentsOf: [
                    SIMD2<Float>(Float(i) / Float(segs), 0),
                    SIMD2<Float>(Float(i) / Float(segs), 1),
                    SIMD2<Float>(Float(i + 1) / Float(segs), 1),
                    SIMD2<Float>(Float(i + 1) / Float(segs), 0)
                ])
            }
        }

        func appendCanopyCluster(center: SIMD3<Double>, rad: Double) {
            // Sculpted organic icosahedron-subdivided UV sphere with deterministic organic bumpiness
            let segs = 10, rings = 6
            let base = positions.count
            for rIdx in 0...rings {
                let phi = (Double(rIdx) / Double(rings)) * .pi
                let y = cos(phi)
                let ringR = sin(phi)
                for s in 0..<segs {
                    let theta = (Double(s) / Double(segs)) * 2.0 * .pi
                    let dir = SIMD3<Double>(cos(theta) * ringR, y * 0.78, sin(theta) * ringR)
                    let jitter = 0.86 + 0.28 * nextUnit()
                    positions.append(center + dir * (rad * jitter))
                }
            }
            for rIdx in 0..<rings {
                for s in 0..<segs {
                    let nxt = (s + 1) % segs
                    let i0 = UInt32(base + rIdx * segs + s)
                    let i1 = UInt32(base + rIdx * segs + nxt)
                    let i2 = UInt32(base + (rIdx + 1) * segs + nxt)
                    let i3 = UInt32(base + (rIdx + 1) * segs + s)
                    if rIdx == 0 {
                        faceCounts.append(3)
                        faceMaterialSlots.append(1)
                        faceIndices.append(contentsOf: [i0, i2, i3])
                        cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0), SIMD2<Float>(1, 0.2), SIMD2<Float>(0, 0.2)])
                    } else if rIdx == rings - 1 {
                        faceCounts.append(3)
                        faceMaterialSlots.append(1)
                        faceIndices.append(contentsOf: [i0, i1, i3])
                        cornerUVs.append(contentsOf: [SIMD2<Float>(0, 0.8), SIMD2<Float>(1, 0.8), SIMD2<Float>(0.5, 1)])
                    } else {
                        faceCounts.append(4)
                        faceMaterialSlots.append(1)
                        faceIndices.append(contentsOf: [i0, i1, i2, i3])
                        cornerUVs.append(contentsOf: [
                            SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)
                        ])
                    }
                }
            }
        }

        func growBranch(origin: SIMD3<Double>, dir: SIMD3<Double>, length: Double, rStart: Double, level: Int) {
            let mid = origin + dir * (length * 0.5)
            let bend = SIMD3<Double>((nextUnit() - 0.5) * 0.14, 0.04, (nextUnit() - 0.5) * 0.14) * length
            let end = origin + dir * length + bend
            let rMid = rStart * 0.78
            let rEnd = rStart * 0.58
            let segs = level == 0 ? 10 : 7
            appendTaperedLimb(start: origin, end: mid + bend * 0.35, r0: rStart, r1: rMid, segs: segs)
            appendTaperedLimb(start: mid + bend * 0.35, end: end, r0: rMid, r1: rEnd, segs: segs)

            if level >= depth {
                appendCanopyCluster(center: end, rad: h * (0.16 + 0.08 * nextUnit()))
                return
            }

            let childCount = (level == 0) ? 4 : 3
            let baseAzimuth = nextUnit() * 2.0 * .pi
            for c in 0..<childCount {
                let az = baseAzimuth + (Double(c) / Double(childCount)) * 2.0 * .pi + (nextUnit() - 0.5) * 0.45
                let spread = (level == 0) ? (0.48 + 0.22 * nextUnit()) : (0.55 + 0.25 * nextUnit())
                let childDir = simd_normalize(SIMD3<Double>(
                    cos(az) * sin(spread),
                    cos(spread),
                    sin(az) * sin(spread)
                ) + dir * 0.35)
                let startPt = (level == 0 && c == 0) ? end : (mid + (end - mid) * (0.5 + 0.45 * nextUnit()))
                growBranch(
                    origin: startPt,
                    dir: childDir,
                    length: length * (0.64 + 0.12 * nextUnit()),
                    rStart: rEnd * 0.92,
                    level: level + 1
                )
            }
            // Central leader foliage puff at top of trunk
            if level == 0 {
                appendCanopyCluster(center: end + SIMD3<Double>(0, h * 0.22, 0), rad: h * 0.22)
            }
        }

        growBranch(
            origin: .zero,
            dir: SIMD3<Double>(0, 1, 0),
            length: h * 0.46,
            rStart: baseR,
            level: 0
        )

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            faceMaterialSlots: faceMaterialSlots,
            allowReadOnlyFallback: true
        ).get()
        if !built.mesh.isReadOnlyPreview {
            let allIDs = built.mesh.faces.map(\.id)
            return try ((try? built.mesh.setFaceAttributes(faceIDs: allIDs, smooth: true).get().mesh) ?? built.mesh).withPartsRightSideOut()
        }
        return built.mesh
    }
}
