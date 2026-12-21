import Foundation
import simd

// MARK: - V9.3 Blender Parity: 3D Spline Curves, Groomed Hair/Fur/Grass & Deterministic Particle Emitters

public enum ParticlePresetKind: String, CaseIterable, Codable, Sendable, Hashable {
    case fountain
    case sparks
    case snow
    case embers
    case fireflies

    public var displayName: String {
        switch self {
        case .fountain: return "Water Fountain"
        case .sparks: return "Welding Sparks"
        case .snow: return "Gentle Snowfall"
        case .embers: return "Rising Embers"
        case .fireflies: return "Floating Fireflies"
        }
    }
}

/// Deterministic XorShift64* generator for reproducible hair grooming & particle physics.
private struct DeterministicRNG {
    private var state: UInt64

    init(seed: UInt64) {
        self.state = seed == 0 ? 0x9E3779B97F4A7C15 : seed
    }

    mutating func nextUInt64() -> UInt64 {
        state ^= state >> 12
        state ^= state << 25
        state ^= state >> 27
        return state &* 2685821657736338717
    }

    mutating func nextUnitDouble() -> Double {
        Double(nextUInt64() >> 11) / Double(1 << 53)
    }

    mutating func nextSigned() -> Double {
        nextUnitDouble() * 2.0 - 1.0
    }

    /// Draws the exact serial V9.5 random stream up front so per-element geometry can run in parallel
    /// while staying bit-identical to the original single-threaded generator.
    static func predraw(seed: UInt64, count: Int, pattern: (Int) -> [Bool]) -> (draws: [Double], offsets: [Int]) {
        var rng = DeterministicRNG(seed: seed)
        var draws: [Double] = []
        var offsets: [Int] = []
        offsets.reserveCapacity(count)
        for i in 0..<count {
            offsets.append(draws.count)
            for signed in pattern(i) {
                draws.append(signed ? rng.nextSigned() : rng.nextUnitDouble())
            }
        }
        return (draws, offsets)
    }
}

/// Replays pre-drawn values in the order the generator originally consumed them.
private struct DrawCursor {
    let draws: [Double]
    var index: Int

    mutating func nextUnitDouble() -> Double {
        defer { index += 1 }
        return draws[index]
    }

    mutating func nextSigned() -> Double {
        defer { index += 1 }
        return draws[index]
    }
}

// MARK: - 1. First-Class 3D Catmull-Rom / Bezier Spline Curves

public enum SplineCurveBuilder {
    /// Evaluates a smooth 3D Catmull-Rom spline point & unit tangent at normalized `t` in `[0, 1]`.
    public static func samplePointAndTangent(
        controlPoints: [SIMD3<Double>],
        cyclic: Bool,
        t rawT: Double
    ) -> (point: SIMD3<Double>, tangent: SIMD3<Double>) {
        guard controlPoints.count >= 2 else {
            return (controlPoints.first ?? .zero, SIMD3<Double>(0, 0, 1))
        }
        let n = controlPoints.count
        let segCount = cyclic ? n : (n - 1)
        let tClamped: Double
        if cyclic {
            var m = rawT.truncatingRemainder(dividingBy: 1.0)
            if m < 0 { m += 1.0 }
            tClamped = m
        } else {
            tClamped = max(0.0, min(1.0, rawT))
        }

        let scaled = tClamped * Double(segCount)
        let segIdx = min(segCount - 1, max(0, Int(floor(scaled))))
        let u = scaled - Double(segIdx)

        func pt(_ i: Int) -> SIMD3<Double> {
            if cyclic {
                let idx = ((i % n) + n) % n
                return controlPoints[idx]
            } else {
                return controlPoints[max(0, min(n - 1, i))]
            }
        }

        let p0 = pt(segIdx - 1)
        let p1 = pt(segIdx)
        let p2 = pt(segIdx + 1)
        let p3 = pt(segIdx + 2)

        let u2 = u * u
        let u3 = u2 * u
        let pos = 0.5 * (
            (2.0 * p1) +
            (-p0 + p2) * u +
            (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u2 +
            (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u3
        )
        let dPos = 0.5 * (
            (-p0 + p2) +
            2.0 * (2.0 * p0 - 5.0 * p1 + 4.0 * p2 - p3) * u +
            3.0 * (-p0 + 3.0 * p1 - 3.0 * p2 + p3) * u2
        )
        let len = simd_length(dPos)
        let tan = len > 1e-9 ? (dPos / len) : SIMD3<Double>(0, 0, 1)
        return (pos, tan)
    }

    /// Generates a watertight beveled 3D tubular mesh along a Catmull-Rom spline using rotation-minimizing Bishop frames.
    public static func buildBeveledSpline(
        controlPoints: [SIMD3<Double>],
        bevelRadius: Double = 0.08,
        profileSides: Int = 12,
        subdivisionsPerSegment: Int = 8,
        cyclic: Bool = false,
        taperStart: Double = 1.0,
        taperEnd: Double = 1.0,
        meshID: MeshID = MeshID()
    ) -> Result<MeshHandle, PolyCoreError> {
        guard controlPoints.count >= 2 else {
            return .failure(.invalidOperation("Spline curve requires at least 2 control points."))
        }
        let rBase = max(0.002, bevelRadius)
        let sides = max(3, min(32, profileSides))
        let subs = max(2, min(32, subdivisionsPerSegment))
        let segCount = cyclic ? controlPoints.count : (controlPoints.count - 1)
        let ringCount = segCount * subs + (cyclic ? 0 : 1)

        var centers: [SIMD3<Double>] = []
        var tangents: [SIMD3<Double>] = []
        var radii: [Double] = []
        centers.reserveCapacity(ringCount)
        tangents.reserveCapacity(ringCount)
        radii.reserveCapacity(ringCount)

        for i in 0..<ringCount {
            let t = cyclic ? (Double(i) / Double(ringCount)) : (Double(i) / Double(max(1, ringCount - 1)))
            let (pt, tan) = samplePointAndTangent(controlPoints: controlPoints, cyclic: cyclic, t: t)
            centers.append(pt)
            tangents.append(tan)
            let taper = taperStart * (1.0 - t) + taperEnd * t
            radii.append(max(0.001, rBase * taper))
        }

        // Rotation-minimizing Bishop frame transport so tubes never pinch on vertical loops!
        var normals: [SIMD3<Double>] = []
        normals.reserveCapacity(ringCount)
        let t0 = tangents[0]
        let ref = abs(t0.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
        var curN = simd_normalize(simd_cross(t0, ref))
        normals.append(curN)
        for i in 1..<ringCount {
            let prevT = tangents[i - 1]
            let nextT = tangents[i]
            let axis = simd_cross(prevT, nextT)
            let axisLen = simd_length(axis)
            if axisLen > 1e-7 {
                let cosA = max(-1.0, min(1.0, simd_dot(prevT, nextT)))
                let angleDeg = acos(cosA) * 180.0 / .pi
                let q = Quatd(axis: axis / axisLen, angleDegrees: angleDeg)
                curN = q.rotate(curN)
            }
            curN = curN - nextT * simd_dot(curN, nextT)
            let nLen = simd_length(curN)
            curN = nLen > 1e-8 ? (curN / nLen) : simd_normalize(simd_cross(nextT, ref))
            normals.append(curN)
        }

        var positions: [SIMD3<Double>] = []
        positions.reserveCapacity(ringCount * sides + 2)
        for i in 0..<ringCount {
            let c = centers[i]
            let t = tangents[i]
            let n = normals[i]
            let b = simd_normalize(simd_cross(t, n))
            let r = radii[i]
            for s in 0..<sides {
                let ang = 2.0 * .pi * Double(s) / Double(sides)
                let offset = (n * cos(ang) + b * sin(ang)) * r
                positions.append(c + offset)
            }
        }

        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        let quadRings = cyclic ? ringCount : (ringCount - 1)

        for i in 0..<quadRings {
            let nextI = (i + 1) % ringCount
            let v0 = Float(i) / Float(max(1, quadRings))
            let v1 = Float(i + 1) / Float(max(1, quadRings))
            for s in 0..<sides {
                let nextS = (s + 1) % sides
                let u0 = Float(s) / Float(sides)
                let u1 = Float(s + 1) / Float(sides)
                let a = UInt32(i * sides + s)
                let b = UInt32(i * sides + nextS)
                let c = UInt32(nextI * sides + nextS)
                let d = UInt32(nextI * sides + s)
                faceCounts.append(4)
                faceIndices.append(contentsOf: [a, b, c, d])
                cornerUVs.append(contentsOf: [
                    SIMD2<Float>(u0, v0), SIMD2<Float>(u1, v0),
                    SIMD2<Float>(u1, v1), SIMD2<Float>(u0, v1)
                ])
            }
        }

        // End caps for open curves so the tube is watertight!
        if !cyclic {
            let startCenterIdx = UInt32(positions.count)
            positions.append(centers[0])
            for s in 0..<sides {
                let nextS = (s + 1) % sides
                faceCounts.append(3)
                faceIndices.append(contentsOf: [startCenterIdx, UInt32(nextS), UInt32(s)])
                cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0.5), SIMD2<Float>(1, 0), SIMD2<Float>(0, 0)])
            }
            let endCenterIdx = UInt32(positions.count)
            positions.append(centers[ringCount - 1])
            let base = (ringCount - 1) * sides
            for s in 0..<sides {
                let nextS = (s + 1) % sides
                faceCounts.append(3)
                faceIndices.append(contentsOf: [endCenterIdx, UInt32(base + s), UInt32(base + nextS)])
                cornerUVs.append(contentsOf: [SIMD2<Float>(0.5, 0.5), SIMD2<Float>(0, 1), SIMD2<Float>(1, 1)])
            }
        }

        return MeshHandle.buildFromRaw(
            id: meshID,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs
        ).map(\.mesh)
    }
}

// MARK: - 2. Procedural Groomed Hair / Fur / Grass Strand System

public enum HairStrandBuilder {
    /// Generates tapered, gravity-draped, optionally curled 3D hair/fur/grass strands distributed across `emitterMesh`'s surface area.
    public static func generateStrands(
        on emitterMesh: MeshHandle,
        count: Int = 240,
        length: Double = 0.45,
        rootRadius: Double = 0.025,
        segments: Int = 4,
        gravity: Double = 0.28,
        curl: Double = 0.12,
        seed: UInt64 = 42,
        keepBaseMesh: Bool = true
    ) -> Result<MeshHandle, PolyCoreError> {
        let safeCount = max(4, min(2500, count))
        let safeLen = max(0.02, min(10.0, length))
        let safeRad = max(0.002, min(0.5, rootRadius))
        let safeSegs = max(2, min(8, segments))

        let verts = emitterMesh.vertices
        let faces = emitterMesh.faces
        let corners = emitterMesh.corners
        guard !faces.isEmpty, !verts.isEmpty else {
            return .failure(.invalidOperation("Hair emitter mesh has no faces."))
        }

        // Fast dense-ID path skips Dictionary hashing completely for canonical 1...N vertex meshes!
        let nVerts = verts.count
        var isDense = true
        for i in 0..<nVerts {
            if verts[i].id != UInt64(i + 1) { isDense = false; break }
        }
        var vPosByID: [UInt64: SIMD3<Double>] = [:]
        if !isDense {
            vPosByID.reserveCapacity(nVerts)
            for v in verts {
                vPosByID[v.id] = SIMD3<Double>(v.position.x, v.position.y, v.position.z)
            }
        }
        @inline(__always) func lookupPos(_ vid: UInt64) -> SIMD3<Double>? {
            if isDense {
                let idx = Int(vid) - 1
                guard idx >= 0 && idx < nVerts else { return nil }
                let p = verts[idx].position
                return SIMD3<Double>(p.x, p.y, p.z)
            }
            return vPosByID[vid]
        }

        // Build triangulated surface CDF for exact area-weighted uniform sampling
        struct SurfaceTri: Sendable {
            let a: SIMD3<Double>
            let b: SIMD3<Double>
            let c: SIMD3<Double>
            let normal: SIMD3<Double>
            let cumulativeArea: Double
        }
        var tris: [SurfaceTri] = []
        tris.reserveCapacity(faces.count * 2)
        var totalArea = 0.0
        for f in faces {
            let start = Int(f.cornerStart), cnt = Int(f.cornerCount)
            guard cnt >= 3, start + cnt <= corners.count,
                  let p0 = lookupPos(corners[start].vertexID) else { continue }
            for k in 1..<(cnt - 1) {
                guard let p1 = lookupPos(corners[start + k].vertexID),
                      let p2 = lookupPos(corners[start + k + 1].vertexID) else { continue }
                let cr = simd_cross(p1 - p0, p2 - p0)
                let area = 0.5 * simd_length(cr)
                guard area > 1e-10 else { continue }
                let n = cr / (2.0 * area)
                totalArea += area
                tris.append(SurfaceTri(a: p0, b: p1, c: p2, normal: n, cumulativeArea: totalArea))
            }
        }
        guard !tris.isEmpty, totalArea > 1e-10 else {
            return .failure(.invalidOperation("Hair emitter has zero surface area."))
        }

        // V9.6 Optimization: Pre-allocate exact flat output arrays and generate strands in parallel across all CPU cores!
        let sides = 3 // Triangular prism cross-section: crisp, watertight at tips!
        let vertsPerStrand = safeSegs * sides + 1
        let facesPerStrand = 1 + (safeSegs - 1) * sides + sides
        let cornersPerStrand = 3 + (safeSegs - 1) * sides * 4 + sides * 3
        let safeGrav = max(-0.65, min(0.65, gravity))

        var positions = [SIMD3<Double>](repeating: .zero, count: safeCount * vertsPerStrand)
        var faceCounts = [UInt32](repeating: 0, count: safeCount * facesPerStrand)
        var faceIndices = [UInt32](repeating: 0, count: safeCount * cornersPerStrand)
        var cornerUVs = [SIMD2<Float>](repeating: .zero, count: safeCount * cornersPerStrand)

        let cosRing: [Double] = (0..<sides).map { cos(2.0 * .pi * Double($0) / Double(sides)) }
        let sinRing: [Double] = (0..<sides).map { sin(2.0 * .pi * Double($0) / Double(sides)) }
        let trisRO = tris
        let totalAreaRO = totalArea
        // Per strand (V9.5 order): targetA, r1, r2, length, bend tA, bend tB, phase, curl frequency.
        let strandPattern = [false, false, false, false, true, true, false, false]
        let (strandDraws, _) = DeterministicRNG.predraw(seed: seed, count: safeCount) { _ in strandPattern }

        struct StrandWriteHandles: @unchecked Sendable {
            let pos: UnsafeMutablePointer<SIMD3<Double>>
            let fCnt: UnsafeMutablePointer<UInt32>
            let fIdx: UnsafeMutablePointer<UInt32>
            let uvs: UnsafeMutablePointer<SIMD2<Float>>
        }

        positions.withUnsafeMutableBufferPointer { posBuf in
            faceCounts.withUnsafeMutableBufferPointer { fcBuf in
                faceIndices.withUnsafeMutableBufferPointer { fiBuf in
                    cornerUVs.withUnsafeMutableBufferPointer { uvBuf in
                        let h = StrandWriteHandles(
                            pos: posBuf.baseAddress!,
                            fCnt: fcBuf.baseAddress!,
                            fIdx: fiBuf.baseAddress!,
                            uvs: uvBuf.baseAddress!
                        )
                        let buildStrand: @Sendable (Int) -> Void = { strandIdx in
                            var rng = DrawCursor(draws: strandDraws, index: strandIdx * strandPattern.count)
                            let targetA = rng.nextUnitDouble() * totalAreaRO
                            var lo = 0, hi = trisRO.count - 1
                            while lo < hi {
                                let mid = (lo + hi) >> 1
                                if trisRO[mid].cumulativeArea < targetA { lo = mid + 1 } else { hi = mid }
                            }
                            let tri = trisRO[lo]
                            let r1 = sqrt(rng.nextUnitDouble())
                            let r2 = rng.nextUnitDouble()
                            let rootPos = tri.a * (1.0 - r1) + tri.b * (r1 * (1.0 - r2)) + tri.c * (r1 * r2)
                            let n = tri.normal

                            let ref = abs(n.y) < 0.9 ? SIMD3<Double>(0, 1, 0) : SIMD3<Double>(1, 0, 0)
                            let tA = simd_normalize(simd_cross(n, ref))
                            let tB = simd_normalize(simd_cross(n, tA))

                            let strandLen = safeLen * (0.72 + 0.56 * rng.nextUnitDouble())
                            let bendDir = simd_normalize(tA * rng.nextSigned() + tB * rng.nextSigned() + SIMD3<Double>(0.001, 0, 0))
                            let phase = rng.nextUnitDouble() * 2.0 * .pi
                            let curlFreq = 4.5 + rng.nextUnitDouble() * 3.0

                            let vBase = strandIdx * vertsPerStrand
                            for s in 0..<safeSegs {
                                let f = Double(s) / Double(safeSegs)
                                let droop = SIMD3<Double>(0, -safeGrav * strandLen * f * f, 0)
                                let wave = (tA * cos(f * curlFreq + phase) + tB * sin(f * curlFreq + phase)) * (curl * strandLen * f)
                                let lean = bendDir * (0.14 * strandLen * f * f)
                                let p = rootPos + n * (strandLen * f) + droop + wave + lean
                                let rad = max(0.001, safeRad * (1.0 - f * 0.82))
                                let rOff = vBase + s * sides
                                for k in 0..<sides {
                                    h.pos[rOff + k] = p + (tA * cosRing[k] + tB * sinRing[k]) * rad
                                }
                            }
                            // Tip vertex
                            let droopTip = SIMD3<Double>(0, -safeGrav * strandLen, 0)
                            let waveTip = (tA * cos(curlFreq + phase) + tB * sin(curlFreq + phase)) * (curl * strandLen)
                            let leanTip = bendDir * (0.14 * strandLen)
                            let tipIdx = UInt32(vBase + safeSegs * sides)
                            h.pos[vBase + safeSegs * sides] = rootPos + n * strandLen + droopTip + waveTip + leanTip

                            var fOut = strandIdx * facesPerStrand
                            var cOut = strandIdx * cornersPerStrand

                            // Bottom cap
                            h.fCnt[fOut] = 3; fOut += 1
                            h.fIdx[cOut] = UInt32(vBase); h.fIdx[cOut + 1] = UInt32(vBase + 2); h.fIdx[cOut + 2] = UInt32(vBase + 1)
                            h.uvs[cOut] = SIMD2<Float>(0, 0); h.uvs[cOut + 1] = SIMD2<Float>(1, 0); h.uvs[cOut + 2] = SIMD2<Float>(0.5, 0.2)
                            cOut += 3

                            // Side quads
                            for s in 0..<(safeSegs - 1) {
                                let r0 = vBase + s * sides
                                let r1 = vBase + (s + 1) * sides
                                let vf0 = Float(s) / Float(safeSegs)
                                let vf1 = Float(s + 1) / Float(safeSegs)
                                for k in 0..<sides {
                                    let nk = (k + 1) % sides
                                    h.fCnt[fOut] = 4; fOut += 1
                                    h.fIdx[cOut] = UInt32(r0 + k); h.fIdx[cOut + 1] = UInt32(r0 + nk)
                                    h.fIdx[cOut + 2] = UInt32(r1 + nk); h.fIdx[cOut + 3] = UInt32(r1 + k)
                                    h.uvs[cOut] = SIMD2<Float>(Float(k) / 3.0, vf0); h.uvs[cOut + 1] = SIMD2<Float>(Float(k + 1) / 3.0, vf0)
                                    h.uvs[cOut + 2] = SIMD2<Float>(Float(k + 1) / 3.0, vf1); h.uvs[cOut + 3] = SIMD2<Float>(Float(k) / 3.0, vf1)
                                    cOut += 4
                                }
                            }
                            // Tip triangles
                            let topRing = vBase + (safeSegs - 1) * sides
                            for k in 0..<sides {
                                let nk = (k + 1) % sides
                                h.fCnt[fOut] = 3; fOut += 1
                                h.fIdx[cOut] = UInt32(topRing + k); h.fIdx[cOut + 1] = UInt32(topRing + nk); h.fIdx[cOut + 2] = tipIdx
                                h.uvs[cOut] = SIMD2<Float>(0, 0.9); h.uvs[cOut + 1] = SIMD2<Float>(1, 0.9); h.uvs[cOut + 2] = SIMD2<Float>(0.5, 1.0)
                                cOut += 3
                            }
                        }
                        if safeCount >= 128 {
                            DispatchQueue.concurrentPerform(iterations: safeCount, execute: buildStrand)
                        } else {
                            for i in 0..<safeCount { buildStrand(i) }
                        }
                    }
                }
            }
        }

        let strandMeshRes = MeshHandle.buildFromRaw(
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs
        ).map(\.mesh)

        guard case .success(let strandMesh) = strandMeshRes else { return strandMeshRes }
        if keepBaseMesh {
            return emitterMesh.join(secondary: strandMesh, secondaryToPrimary: matrix_identity_double4x4).map(\.mesh)
        }
        return .success(strandMesh)
    }
}

// MARK: - 3. Physics-Driven Deterministic Particle Emitter

public enum ParticleEmitterBuilder {
    /// Generates a deterministic animated particle cloud mesh at `timeSeconds` from `emitterMesh`'s bounds/center.
    public static func generateParticles(
        from emitterMesh: MeshHandle,
        preset: ParticlePresetKind = .fountain,
        count: Int = 160,
        speed: Double = 3.2,
        spreadDegrees: Double = 28.0,
        gravity: Double = -9.8,
        particleSize: Double = 0.09,
        lifetime: Double = 2.4,
        timeSeconds: Double = 0.8,
        seed: UInt64 = 101,
        keepBaseMesh: Bool = false
    ) -> Result<MeshHandle, PolyCoreError> {
        let safeCount = max(4, min(1200, count))
        let safeLife = max(0.2, min(30.0, lifetime))
        let safeSize = max(0.008, min(1.5, particleSize))
        let spreadRad = max(0.0, min(180.0, spreadDegrees)) * .pi / 180.0
        let bounds = emitterMesh.bounds
        let emitterCenter = (bounds.min + bounds.max) * 0.5
        let emitterHalf = max(SIMD3<Double>(0.05, 0.05, 0.05), (bounds.max - bounds.min) * 0.5)

        // Octahedron particle glyph (6 verts, 8 crisp watertight faces — fast & sparkling under path tracing!)
        let octVerts: [SIMD3<Double>] = [
            SIMD3(0, 1, 0), SIMD3(1, 0, 0), SIMD3(0, 0, 1),
            SIMD3(-1, 0, 0), SIMD3(0, 0, -1), SIMD3(0, -1, 0)
        ]
        let octFaces: [(UInt32, UInt32, UInt32)] = [
            (0, 2, 1), (0, 3, 2), (0, 4, 3), (0, 1, 4),
            (5, 1, 2), (5, 2, 3), (5, 3, 4), (5, 4, 1)
        ]

        var positions = [SIMD3<Double>](repeating: .zero, count: safeCount * 6)
        let faceCounts = [UInt32](repeating: 3, count: safeCount * 8)
        var faceIndices = [UInt32](repeating: 0, count: safeCount * 24)
        var cornerUVs = [SIMD2<Float>](repeating: .zero, count: safeCount * 24)

        // Per particle (V9.5 order): phase, azimuth, cone, speed, 3 signed spawn offsets, then preset extras.
        let presetExtras: [Bool]
        switch preset {
        case .snow: presetExtras = [false]
        case .fireflies: presetExtras = [false, false]
        case .fountain, .sparks, .embers: presetExtras = []
        }
        let particlePattern = [false, false, false, false, true, true, true] + presetExtras
        let (particleDraws, particleOffsets) = DeterministicRNG.predraw(seed: seed, count: safeCount) { _ in particlePattern }

        struct ParticleWriteHandles: @unchecked Sendable {
            let pos: UnsafeMutablePointer<SIMD3<Double>>
            let fIdx: UnsafeMutablePointer<UInt32>
            let uvs: UnsafeMutablePointer<SIMD2<Float>>
        }

        positions.withUnsafeMutableBufferPointer { posBuf in
            faceIndices.withUnsafeMutableBufferPointer { fiBuf in
                cornerUVs.withUnsafeMutableBufferPointer { uvBuf in
                    let h = ParticleWriteHandles(pos: posBuf.baseAddress!, fIdx: fiBuf.baseAddress!, uvs: uvBuf.baseAddress!)
                    let buildParticle: @Sendable (Int) -> Void = { i in
                        var rng = DrawCursor(draws: particleDraws, index: particleOffsets[i])
                        let phaseOffset = (Double(i) / Double(safeCount) + rng.nextUnitDouble() * 0.08) * safeLife
                        var age = (timeSeconds + phaseOffset).truncatingRemainder(dividingBy: safeLife)
                        if age < 0 { age += safeLife }
                        let normAge = age / safeLife

                        let az = rng.nextUnitDouble() * 2.0 * .pi
                        let cone = rng.nextUnitDouble() * spreadRad
                        let spd = speed * (0.72 + 0.56 * rng.nextUnitDouble())
                        let spawnOffset = SIMD3<Double>(
                            rng.nextSigned() * emitterHalf.x,
                            rng.nextSigned() * emitterHalf.y,
                            rng.nextSigned() * emitterHalf.z
                        )
                        let pos: SIMD3<Double>
                        let sizeMult: Double
                        switch preset {
                        case .fountain:
                            let vel = SIMD3<Double>(sin(cone) * cos(az) * spd, cos(cone) * spd, sin(cone) * sin(az) * spd)
                            pos = emitterCenter + SIMD3<Double>(spawnOffset.x * 0.25, emitterHalf.y, spawnOffset.z * 0.25)
                                + vel * age + SIMD3<Double>(0, 0.5 * gravity * age * age, 0)
                            sizeMult = sin(normAge * .pi) * 0.8 + 0.35
                        case .sparks:
                            let vel = SIMD3<Double>(sin(cone * 1.4) * cos(az) * spd * 1.3, cos(cone) * spd * 0.9, sin(cone * 1.4) * sin(az) * spd * 1.3)
                            pos = emitterCenter + spawnOffset * 0.2 + vel * age + SIMD3<Double>(0, 0.5 * gravity * age * age, 0)
                            sizeMult = max(0.15, 1.0 - normAge)
                        case .snow:
                            let driftX = sin(age * 1.8 + az) * 0.45
                            let driftZ = cos(age * 1.5 + az * 1.3) * 0.45
                            let fallY = -abs(speed) * 0.45 * age
                            pos = emitterCenter + SIMD3<Double>(spawnOffset.x * 2.2 + driftX, emitterHalf.y + fallY, spawnOffset.z * 2.2 + driftZ)
                            sizeMult = 0.65 + 0.5 * rng.nextUnitDouble()
                        case .embers:
                            let swirlR = 0.35 * normAge + 0.15
                            let riseY = abs(speed) * 0.65 * age
                            pos = emitterCenter + SIMD3<Double>(
                                spawnOffset.x * 0.8 + cos(age * 2.4 + az) * swirlR,
                                riseY,
                                spawnOffset.z * 0.8 + sin(age * 2.4 + az) * swirlR
                            )
                            sizeMult = sin(normAge * .pi) * 0.9 + 0.2
                        case .fireflies:
                            let orbitR = max(0.8, simd_length(emitterHalf) * 1.5) * (0.4 + 0.8 * rng.nextUnitDouble())
                            let ang = az + age * (0.7 + 0.5 * rng.nextUnitDouble())
                            let bob = sin(age * 2.2 + az * 2.0) * 0.65
                            pos = emitterCenter + SIMD3<Double>(cos(ang) * orbitR, bob + spawnOffset.y, sin(ang) * orbitR)
                            sizeMult = 0.55 + 0.55 * abs(sin(age * 3.0 + az))
                        }

                        let r = safeSize * sizeMult
                        let vBase = i * 6
                        let baseIdx = UInt32(vBase)
                        for k in 0..<6 {
                            h.pos[vBase + k] = pos + octVerts[k] * r
                        }
                        var cOut = i * 24
                        for (a, b, c) in octFaces {
                            h.fIdx[cOut] = baseIdx + a; h.fIdx[cOut + 1] = baseIdx + b; h.fIdx[cOut + 2] = baseIdx + c
                            h.uvs[cOut] = SIMD2<Float>(0.5, 1); h.uvs[cOut + 1] = SIMD2<Float>(0, 0); h.uvs[cOut + 2] = SIMD2<Float>(1, 0)
                            cOut += 3
                        }
                    }
                    if safeCount >= 128 {
                        DispatchQueue.concurrentPerform(iterations: safeCount, execute: buildParticle)
                    } else {
                        for i in 0..<safeCount { buildParticle(i) }
                    }
                }
            }
        }

        let particleMeshRes = MeshHandle.buildFromRaw(
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs
        ).map(\.mesh)

        guard case .success(let pMesh) = particleMeshRes else { return particleMeshRes }
        if keepBaseMesh {
            return emitterMesh.join(secondary: pMesh, secondaryToPrimary: matrix_identity_double4x4).map(\.mesh)
        }
        return .success(pMesh)
    }
}
