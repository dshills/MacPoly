import Foundation
import simd
import PolyGeometry

// MARK: - Shared ProceduralMeshBuilder (Fast Flat-Buffer Multi-Slot Mesh Builder)

/// Shared high-performance flat-buffer procedural mesh builder used across PolyCore's procedural
/// architecture, landmark, vehicle, and botanical generators. Replaces 20+ duplicated private
/// `Builder` structs and eliminates intermediate `[[Int]]` heap allocations.
internal struct ProceduralMeshBuilder {
    var positions: [SIMD3<Double>] = []
    var faceCornerCounts: [UInt32] = []
    var faceVertexIndices: [UInt32] = []
    var faceSlots: [UInt32] = []

    init(vertexCapacity: Int = 256, faceCapacity: Int = 256) {
        positions.reserveCapacity(vertexCapacity)
        faceCornerCounts.reserveCapacity(faceCapacity)
        faceVertexIndices.reserveCapacity(faceCapacity * 4)
        faceSlots.reserveCapacity(faceCapacity)
    }

    @inline(__always)
    mutating func addTri(_ a: Int, _ b: Int, _ c: Int, slot: UInt32) {
        faceCornerCounts.append(3)
        faceVertexIndices.append(UInt32(a))
        faceVertexIndices.append(UInt32(b))
        faceVertexIndices.append(UInt32(c))
        faceSlots.append(slot)
    }

    @inline(__always)
    mutating func addQuad(_ a: Int, _ b: Int, _ c: Int, _ d: Int, slot: UInt32) {
        faceCornerCounts.append(4)
        faceVertexIndices.append(UInt32(a))
        faceVertexIndices.append(UInt32(b))
        faceVertexIndices.append(UInt32(c))
        faceVertexIndices.append(UInt32(d))
        faceSlots.append(slot)
    }

    @inline(__always)
    mutating func addPolygon(_ indices: [Int], slot: UInt32) {
        guard indices.count >= 3 else { return }
        faceCornerCounts.append(UInt32(indices.count))
        for idx in indices {
            faceVertexIndices.append(UInt32(idx))
        }
        faceSlots.append(slot)
    }

    /// Outward-wound axis-aligned or Euler-rotated box (roll -> pitch -> yaw).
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
        let b = positions.count
        if yaw == 0.0 && pitch == 0.0 && roll == 0.0 {
            positions.append(center + SIMD3(-hx, -hy, -hz))
            positions.append(center + SIMD3( hx, -hy, -hz))
            positions.append(center + SIMD3( hx,  hy, -hz))
            positions.append(center + SIMD3(-hx,  hy, -hz))
            positions.append(center + SIMD3(-hx, -hy,  hz))
            positions.append(center + SIMD3( hx, -hy,  hz))
            positions.append(center + SIMD3( hx,  hy,  hz))
            positions.append(center + SIMD3(-hx,  hy,  hz))
        } else {
            let cy = cos(yaw), sy = sin(yaw)
            let cp = cos(pitch), sp = sin(pitch)
            let cr = cos(roll), sr = sin(roll)
            let local: [SIMD3<Double>] = [
                SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
                SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
            ]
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
        }
        addQuad(b + 4, b + 5, b + 6, b + 7, slot: slot)
        addQuad(b + 1, b + 0, b + 3, b + 2, slot: slot)
        addQuad(b + 5, b + 1, b + 2, b + 6, slot: slot)
        addQuad(b + 0, b + 4, b + 7, b + 3, slot: slot)
        addQuad(b + 7, b + 6, b + 2, b + 3, slot: slot)
        addQuad(b + 0, b + 1, b + 5, b + 4, slot: slot)
    }

    /// Vertical Y-axis frustum with optional caps (`rBottom`/`rTop` naming).
    mutating func addFrustumY(
        centerBottom: SIMD3<Double>,
        rBottom: Double,
        rTop: Double,
        height: Double,
        sides: Int,
        slot: UInt32,
        capBottom: Bool = true,
        capTop: Bool = true
    ) {
        let n = max(3, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let a = Double(i) * invN
            positions.append(centerBottom + SIMD3(cos(a) * rBottom, 0, sin(a) * rBottom))
        }
        for i in 0..<n {
            let a = Double(i) * invN
            positions.append(centerBottom + SIMD3(cos(a) * rTop, height, sin(a) * rTop))
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + next, base + n + next, base + n + i, slot: slot)
        }
        if capBottom && rBottom > 1e-4 {
            addPolygon((0..<n).reversed().map { base + $0 }, slot: slot)
        }
        if capTop && rTop > 1e-4 {
            addPolygon((0..<n).map { base + n + $0 }, slot: slot)
        }
    }

    /// Vertical Y-axis frustum (`radiusBottom`/`radiusTop` naming with optional `phaseOffset`).
    mutating func addFrustumY(
        centerBottom: SIMD3<Double>,
        radiusBottom: Double,
        radiusTop: Double,
        height: Double,
        sides: Int = 14,
        phaseOffset: Double = 0.0,
        slot: UInt32
    ) {
        let n = max(3, sides)
        let rb = max(radiusBottom, 1e-4)
        let rt = max(radiusTop, 1e-4)
        let h = max(height, 1e-4)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let a = Double(i) * invN + phaseOffset
            positions.append(centerBottom + SIMD3(cos(a) * rb, 0.0, sin(a) * rb))
        }
        for i in 0..<n {
            let a = Double(i) * invN + phaseOffset
            positions.append(centerBottom + SIMD3(cos(a) * rt, h, sin(a) * rt))
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + n + i, base + n + next, base + next, slot: slot)
        }
        addPolygon((0..<n).map { base + $0 }, slot: slot)
        addPolygon((0..<n).reversed().map { base + n + $0 }, slot: slot)
    }

    /// Vertical Y-axis cylinder between `yBottom` and `yTop` with fan caps.
    mutating func addCylinder(
        center: SIMD3<Double>,
        yBottom: Double,
        yTop: Double,
        rBottom: Double,
        rTop: Double,
        sides: Int,
        slot: UInt32,
        capTop: Bool = true,
        capBottom: Bool = true
    ) {
        let n = max(6, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(SIMD3(center.x + cos(ang) * rBottom, yBottom, center.z + sin(ang) * rBottom))
        }
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + next, base + n + next, base + n + i, slot: slot)
        }
        if capBottom && rBottom > 1e-4 {
            let botC = positions.count
            positions.append(SIMD3(center.x, yBottom, center.z))
            for i in 0..<n {
                addTri(botC, base + ((i + 1) % n), base + i, slot: slot)
            }
        }
        if capTop && rTop > 1e-4 {
            let topC = positions.count
            positions.append(SIMD3(center.x, yTop, center.z))
            for i in 0..<n {
                addTri(topC, base + n + i, base + n + ((i + 1) % n), slot: slot)
            }
        }
    }

    /// Open tube segment from `a` to `b` (`rA`/`rB`).
    mutating func addTube(
        from a: SIMD3<Double>,
        to b: SIMD3<Double>,
        rA: Double,
        rB: Double,
        sides: Int,
        slot: UInt32
    ) {
        let dir = b - a
        let len = simd_length(dir)
        guard len > 1e-5 else { return }
        let axis = dir / len
        let upRef: SIMD3<Double> = abs(axis.y) < 0.9 ? SIMD3(0, 1, 0) : SIMD3(1, 0, 0)
        let u = simd_normalize(simd_cross(upRef, axis))
        let v = simd_cross(axis, u)
        let n = max(5, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
        }
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + next, base + n + next, base + n + i, slot: slot)
        }
    }

    /// Capped cylinder/frustum aligned along segment `a` -> `b` (`radiusA`/`radiusB`).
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
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(a + (u * cos(ang) + v * sin(ang)) * rA)
        }
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(b + (u * cos(ang) + v * sin(ang)) * rB)
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + next, base + n + next, base + n + i, slot: slot)
        }
        addPolygon((0..<n).reversed().map { base + $0 }, slot: slot)
        addPolygon((0..<n).map { base + n + $0 }, slot: slot)
    }

    /// Closed rotational profile from `(y, r)` rings with optional sinusoidal rib fluting.
    mutating func addRevolvedProfile(
        center: SIMD3<Double>,
        rings: [(y: Double, r: Double)],
        sides: Int,
        fluteCount: Int = 0,
        fluteAmp: Double = 0.0,
        slot: UInt32
    ) {
        guard rings.count >= 2 else { return }
        let n = max(8, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for ring in rings {
            for i in 0..<n {
                let ang = Double(i) * invN
                let rib = fluteCount > 0 ? (1.0 + fluteAmp * abs(cos(Double(fluteCount) * ang * 0.5))) : 1.0
                let rr = max(0.008, ring.r * rib)
                positions.append(SIMD3(center.x + cos(ang) * rr, center.y + ring.y, center.z + sin(ang) * rr))
            }
        }
        for r in 0..<(rings.count - 1) {
            let row0 = base + r * n
            let row1 = base + (r + 1) * n
            for i in 0..<n {
                let next = (i + 1) % n
                addQuad(row0 + i, row0 + next, row1 + next, row1 + i, slot: slot)
            }
        }
        let botC = positions.count
        positions.append(SIMD3(center.x, center.y + rings[0].y, center.z))
        for i in 0..<n {
            addTri(botC, base + ((i + 1) % n), base + i, slot: slot)
        }
        let topRow = base + (rings.count - 1) * n
        let topC = positions.count
        positions.append(SIMD3(center.x, center.y + rings[rings.count - 1].y, center.z))
        for i in 0..<n {
            addTri(topC, topRow + i, topRow + ((i + 1) % n), slot: slot)
        }
    }

    /// Ellipsoid / UV sphere primitive.
    mutating func addSphere(
        center: SIMD3<Double>,
        rx: Double,
        ry: Double,
        rz: Double,
        rings: Int = 6,
        sectors: Int = 10,
        slot: UInt32
    ) {
        let rxS = max(rx, 1e-4), ryS = max(ry, 1e-4), rzS = max(rz, 1e-4)
        let nR = max(4, rings)
        let nS = max(6, sectors)
        let base = positions.count
        let topIdx = base
        positions.append(center + SIMD3(0, ryS, 0))
        for ri in 1..<nR {
            let phi = (Double(ri) / Double(nR)) * .pi
            let sp = sin(phi), cp = cos(phi)
            for si in 0..<nS {
                let th = (Double(si) / Double(nS)) * 2.0 * .pi
                positions.append(center + SIMD3(cos(th) * sp * rxS, cp * ryS, sin(th) * sp * rzS))
            }
        }
        let botIdx = positions.count
        positions.append(center + SIMD3(0, -ryS, 0))
        for si in 0..<nS {
            addTri(topIdx, base + 1 + ((si + 1) % nS), base + 1 + si, slot: slot)
        }
        for ri in 0..<(nR - 2) {
            let row0 = base + 1 + ri * nS
            let row1 = row0 + nS
            for si in 0..<nS {
                let next = (si + 1) % nS
                addQuad(row0 + si, row0 + next, row1 + next, row1 + si, slot: slot)
            }
        }
        let lastRow = base + 1 + (nR - 2) * nS
        for si in 0..<nS {
            addTri(botIdx, lastRow + si, lastRow + ((si + 1) % nS), slot: slot)
        }
    }

    mutating func addSphere(center: SIMD3<Double>, radius: Double, rings: Int = 8, sectors: Int = 14, slot: UInt32) {
        addSphere(center: center, rx: radius, ry: radius, rz: radius, rings: rings, sectors: sectors, slot: slot)
    }

    mutating func addSphere(center: SIMD3<Double>, radius: Double, sides: Int = 10, rings: Int = 6, slot: UInt32) {
        addSphere(center: center, rx: radius, ry: radius, rz: radius, rings: rings, sectors: sides, slot: slot)
    }

    /// Closed cone / spire along +Y.
    mutating func addCone(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, sides: Int, slot: UInt32) {
        let n = max(5, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(SIMD3(center.x + cos(ang) * radius, yBase, center.z + sin(ang) * radius))
        }
        let apex = positions.count
        positions.append(SIMD3(center.x, yBase + height, center.z))
        let botC = positions.count
        positions.append(SIMD3(center.x, yBase, center.z))
        for i in 0..<n {
            let next = (i + 1) % n
            addTri(base + i, base + next, apex, slot: slot)
            addTri(botC, base + next, base + i, slot: slot)
        }
    }

    mutating func addConeSpire(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, sides: Int, slot: UInt32) {
        addCone(center: center, yBase: yBase, height: height, radius: radius, sides: sides, slot: slot)
    }

    /// Triangular prism roof extruded along Z.
    mutating func addGablePrismZ(
        centerX: Double,
        baseY: Double,
        halfWidth: Double,
        ridgeH: Double,
        z0: Double,
        z1: Double,
        slot: UInt32
    ) {
        let b = positions.count
        positions.append(SIMD3(centerX - halfWidth, baseY, z0))
        positions.append(SIMD3(centerX + halfWidth, baseY, z0))
        positions.append(SIMD3(centerX, baseY + ridgeH, z0))
        positions.append(SIMD3(centerX - halfWidth, baseY, z1))
        positions.append(SIMD3(centerX + halfWidth, baseY, z1))
        positions.append(SIMD3(centerX, baseY + ridgeH, z1))
        addTri(b + 0, b + 2, b + 1, slot: slot)
        addTri(b + 3, b + 4, b + 5, slot: slot)
        addQuad(b + 0, b + 1, b + 4, b + 3, slot: slot)
        addQuad(b + 1, b + 2, b + 5, b + 4, slot: slot)
        addQuad(b + 2, b + 0, b + 3, b + 5, slot: slot)
    }

    /// Vertical torus wheel in the XY plane (axis along Z).
    mutating func addTorusWheel(
        center: SIMD3<Double>,
        majorRadius: Double,
        minorRadius: Double,
        majorSegs: Int = 24,
        minorSegs: Int = 8,
        slot: UInt32
    ) {
        let nMaj = max(8, majorSegs)
        let nMin = max(5, minorSegs)
        let base = positions.count
        for i in 0..<nMaj {
            let th = (Double(i) / Double(nMaj)) * 2.0 * .pi
            let ct = cos(th), st = sin(th)
            for j in 0..<nMin {
                let ph = (Double(j) / Double(nMin)) * 2.0 * .pi
                let r = majorRadius + cos(ph) * minorRadius
                positions.append(center + SIMD3(ct * r, st * r, sin(ph) * minorRadius))
            }
        }
        for i in 0..<nMaj {
            let ni = (i + 1) % nMaj
            for j in 0..<nMin {
                let nj = (j + 1) % nMin
                addQuad(base + i * nMin + j, base + ni * nMin + j, base + ni * nMin + nj, base + i * nMin + nj, slot: slot)
            }
        }
    }

    /// Euler-oriented torus ring in XZ plane.
    mutating func addTorusRing(
        center: SIMD3<Double>,
        majorRadius: Double,
        minorRadius: Double,
        majorSegs: Int = 28,
        minorSegs: Int = 6,
        yaw: Double = 0.0,
        pitch: Double = 0.0,
        roll: Double = 0.0,
        slot: UInt32
    ) {
        let nMaj = max(8, majorSegs)
        let nMin = max(5, minorSegs)
        let cy = cos(yaw), sy = sin(yaw)
        let cp = cos(pitch), sp = sin(pitch)
        let cr = cos(roll), sr = sin(roll)
        let base = positions.count
        for i in 0..<nMaj {
            let th = (Double(i) / Double(nMaj)) * 2.0 * .pi
            let ct = cos(th), st = sin(th)
            for j in 0..<nMin {
                let ph = (Double(j) / Double(nMin)) * 2.0 * .pi
                let r = majorRadius + cos(ph) * minorRadius
                let p = SIMD3<Double>(ct * r, sin(ph) * minorRadius, st * r)
                let rx = p.x * cr - p.y * sr
                let ry = p.x * sr + p.y * cr
                let py = ry * cp - p.z * sp
                let pz = ry * sp + p.z * cp
                positions.append(center + SIMD3(rx * cy + pz * sy, py, -rx * sy + pz * cy))
            }
        }
        for i in 0..<nMaj {
            let ni = (i + 1) % nMaj
            for j in 0..<nMin {
                let nj = (j + 1) % nMin
                addQuad(base + i * nMin + j, base + ni * nMin + j, base + ni * nMin + nj, base + i * nMin + nj, slot: slot)
            }
        }
    }

    /// Closed curved vertical tube / stalk swept along `(center, radius)` horizontal XZ cross-sections.
    mutating func addCurvedTube(
        sections: [(center: SIMD3<Double>, radius: Double)],
        sides: Int,
        slot: UInt32
    ) {
        guard sections.count >= 2 else { return }
        let n = max(6, sides)
        let base = positions.count
        let invN = 2.0 * .pi / Double(n)
        for sec in sections {
            let r = max(0.006, sec.radius)
            for i in 0..<n {
                let ang = Double(i) * invN
                positions.append(SIMD3(sec.center.x + cos(ang) * r, sec.center.y, sec.center.z + sin(ang) * r))
            }
        }
        for s in 0..<(sections.count - 1) {
            let r0 = base + s * n
            let r1 = base + (s + 1) * n
            for i in 0..<n {
                let next = (i + 1) % n
                addQuad(r0 + i, r0 + next, r1 + next, r1 + i, slot: slot)
            }
        }
        let botC = positions.count
        positions.append(sections[0].center)
        for i in 0..<n { addTri(botC, base + ((i + 1) % n), base + i, slot: slot) }
        let topRow = base + (sections.count - 1) * n
        let topC = positions.count
        positions.append(sections[sections.count - 1].center)
        for i in 0..<n { addTri(topC, topRow + i, topRow + ((i + 1) % n), slot: slot) }
    }

    mutating func addCurvedStalk(sections: [(center: SIMD3<Double>, radius: Double)], sides: Int, slot: UInt32) {
        addCurvedTube(sections: sections, sides: sides, slot: slot)
    }

    // MARK: - Architectural & Fantasy Specialty Primitives

    mutating func addPrismGableRoof(center: SIMD3<Double>, width: Double, depth: Double, ridgeHeight: Double, slot: UInt32) {
        addHippedThatchRoof(center: center, width: width, depth: depth, ridgeLen: width, height: ridgeHeight, clampRidge: false, slot: slot)
    }

    mutating func addHippedThatchRoof(center: SIMD3<Double>, width: Double, depth: Double, ridgeLen: Double, height: Double, clampRidge: Bool = true, slot: UInt32) {
        let hx = width * 0.5, hz = depth * 0.5
        let hr = clampRidge ? min(hx * 0.72, ridgeLen * 0.5) : ridgeLen * 0.5
        let y0 = center.y, y1 = center.y + height
        let b = positions.count
        positions.append(SIMD3(center.x - hx, y0, center.z - hz))
        positions.append(SIMD3(center.x + hx, y0, center.z - hz))
        positions.append(SIMD3(center.x + hx, y0, center.z + hz))
        positions.append(SIMD3(center.x - hx, y0, center.z + hz))
        positions.append(SIMD3(center.x - hr, y1, center.z))
        positions.append(SIMD3(center.x + hr, y1, center.z))
        addQuad(b + 3, b + 2, b + 5, b + 4, slot: slot)
        addQuad(b + 1, b + 0, b + 4, b + 5, slot: slot)
        addTri(b + 0, b + 3, b + 4, slot: slot)
        addTri(b + 2, b + 1, b + 5, slot: slot)
        addQuad(b + 0, b + 1, b + 2, b + 3, slot: slot)
    }

    mutating func addScallopedSkirt(center: SIMD3<Double>, yTop: Double, yBottom: Double, rTop: Double, rBottomOuter: Double, rBottomInner: Double, lobes: Int, phaseOffset: Double, slot: UInt32) {
        let count = max(6, lobes) * 2
        let base = positions.count
        let invC = 2.0 * .pi / Double(count)
        for i in 0..<count {
            let ang = Double(i) * invC + phaseOffset
            positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
        }
        for i in 0..<count {
            let ang = Double(i) * invC + phaseOffset
            let r = (i % 2 == 0) ? rBottomOuter : rBottomInner
            let droop = (i % 2 == 0) ? -0.06 : 0.04
            positions.append(SIMD3(center.x + cos(ang) * r, yBottom + droop, center.z + sin(ang) * r))
        }
        for i in 0..<count {
            let next = (i + 1) % count
            addQuad(base + i, base + next, base + count + next, base + count + i, slot: slot)
        }
        let topC = positions.count; positions.append(SIMD3(center.x, yTop, center.z))
        for i in 0..<count { addTri(topC, base + ((i + 1) % count), base + i, slot: slot) }
        let botC = positions.count; positions.append(SIMD3(center.x, yBottom + 0.08, center.z))
        for i in 0..<count { addTri(botC, base + count + i, base + count + ((i + 1) % count), slot: slot) }
    }

    mutating func addOctaCrystal(center: SIMD3<Double>, radius: Double, halfHeight: Double, slot: UInt32) {
        let r = max(radius, 1e-4), hh = max(halfHeight, 1e-4)
        let base = positions.count
        positions.append(center + SIMD3(0, hh, 0))
        for i in 0..<6 {
            let a = (Double(i) / 6.0) * 2.0 * .pi
            positions.append(center + SIMD3(cos(a) * r, 0, sin(a) * r))
        }
        positions.append(center + SIMD3(0, -hh, 0))
        for i in 0..<6 {
            let ni = (i + 1) % 6
            addTri(base, base + 1 + ni, base + 1 + i, slot: slot)
            addTri(base + 7, base + 1 + i, base + 1 + ni, slot: slot)
        }
    }

    mutating func addInvertedCrag(center: SIMD3<Double>, yApex: Double, yTop: Double, radius: Double, sides: Int, seed: Int, slot: UInt32) {
        let n = max(6, sides)
        let apex = positions.count; positions.append(SIMD3(center.x, yApex, center.z))
        let rimBase = positions.count
        for i in 0..<n {
            let ang = Double(i) / Double(n) * 2.0 * .pi
            let jag = 0.80 + 0.34 * abs(sin(Double(i * 3 + seed) * 1.37))
            positions.append(SIMD3(center.x + cos(ang) * radius * jag, yTop, center.z + sin(ang) * radius * jag))
        }
        let topC = positions.count; positions.append(SIMD3(center.x, yTop + radius * 0.08, center.z))
        for i in 0..<n {
            let next = (i + 1) % n
            addTri(apex, rimBase + i, rimBase + next, slot: slot)
            addTri(topC, rimBase + next, rimBase + i, slot: slot)
        }
    }

    mutating func addCrystalSpire(center: SIMD3<Double>, yBase: Double, height: Double, radius: Double, slot: UInt32) {
        let shaftTop = yBase + height * 0.72
        addCylinder(center: center, yBottom: yBase, yTop: shaftTop, rBottom: radius, rTop: radius * 0.84, sides: 6, slot: slot)
        addCone(center: center, yBase: shaftTop, height: height * 0.28, radius: radius * 0.84, sides: 6, slot: slot)
    }

    mutating func addHorizontalRing(center: SIMD3<Double>, y: Double, majorR: Double, tubeR: Double, segments: Int, slot: UInt32) {
        addTorusRing(center: SIMD3(center.x, y, center.z), majorRadius: majorR, minorRadius: tubeR, majorSegs: max(12, segments), minorSegs: 6, slot: slot)
    }

    mutating func addOnionDome(centerBottom: SIMD3<Double>, baseRadius: Double, height: Double, sides: Int = 18, domeSlot: UInt32, finialSlot: UInt32) {
        let profile: [(t: Double, r: Double)] = [
            (0.00, 0.84), (0.16, 1.02), (0.36, 1.06), (0.56, 0.94),
            (0.74, 0.66), (0.88, 0.34), (1.00, 0.08)
        ]
        for i in 0..<(profile.count - 1) {
            let y0 = profile[i].t * height, y1 = profile[i + 1].t * height
            addFrustumY(centerBottom: centerBottom + SIMD3(0, y0, 0), radiusBottom: profile[i].r * baseRadius, radiusTop: profile[i + 1].r * baseRadius, height: max(y1 - y0, 0.03), sides: sides, slot: domeSlot)
        }
        let fBase = centerBottom + SIMD3(0, height - 0.02, 0)
        addCylinderAlong(from: fBase, to: fBase + SIMD3(0, height * 0.34, 0), radiusA: baseRadius * 0.07, radiusB: baseRadius * 0.014, sides: 8, slot: finialSlot)
        addSphere(center: fBase + SIMD3(0, height * 0.14, 0), radius: baseRadius * 0.10, rings: 5, sectors: 10, slot: finialSlot)
    }

    mutating func addHorizontalWheel(center: SIMD3<Double>, axisZ: Double, radius: Double, thickness: Double, sides: Int = 14, slot: UInt32) {
        let n = max(8, sides), base = positions.count, hz = thickness * 0.5
        let invN = 2.0 * .pi / Double(n)
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(SIMD3(center.x + cos(ang) * radius, center.y + sin(ang) * radius, center.z - hz))
        }
        for i in 0..<n {
            let ang = Double(i) * invN
            positions.append(SIMD3(center.x + cos(ang) * radius, center.y + sin(ang) * radius, center.z + hz))
        }
        for i in 0..<n {
            let next = (i + 1) % n
            addQuad(base + i, base + next, base + n + next, base + n + i, slot: slot)
        }
        let cBack = positions.count; positions.append(SIMD3(center.x, center.y, center.z - hz))
        for i in 0..<n { addTri(cBack, base + ((i + 1) % n), base + i, slot: slot) }
        let cFront = positions.count; positions.append(SIMD3(center.x, center.y, center.z + hz))
        for i in 0..<n { addTri(cFront, base + n + i, base + n + ((i + 1) % n), slot: slot) }
        _ = axisZ
    }

    /// Finalizes flat buffers into a watertight outward-wound `MeshHandle` with material slots assigned.
    func build(maxSlot: UInt32? = nil) throws -> MeshHandle {
        var cornerUVs: [SIMD2<Float>] = []
        cornerUVs.reserveCapacity(faceVertexIndices.count)
        for cnt in faceCornerCounts {
            let n = Int(cnt)
            for ci in 0..<n {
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
            let topSlot = maxSlot ?? (faceSlots.max() ?? 0)
            if topSlot > 0 {
                // Group face IDs by non-zero slot in one O(N) pass (slot 0 is default)
                var buckets: [UInt32: [UInt64]] = [:]
                for idx in 0..<faceIDs.count {
                    let s = faceSlots[idx]
                    if s > 0 && s <= topSlot {
                        buckets[s, default: []].append(faceIDs[idx])
                    }
                }
                for slotIdx in buckets.keys.sorted() {
                    if let ids = buckets[slotIdx], !ids.isEmpty {
                        mesh = try mesh.setFaceAttributes(faceIDs: ids, materialSlot: slotIdx).get().mesh
                    }
                }
            }
        }
        return mesh
    }
}

// MARK: - Shared SmoothMeshBuilder (Per-Face Smooth/Flat + Multi-Slot Builder)

/// Shared builder for procedural generators using `appendBox`, `appendCylinder`, `appendSphere`,
/// `appendRing`, and `appendPyramid` with per-face smooth/flat shading and multi-slot materials.
internal struct SmoothMeshBuilder {
    var positions: [SIMD3<Double>] = []
    var faceCounts: [UInt32] = []
    var faceIndices: [UInt32] = []
    var cornerUVs: [SIMD2<Float>] = []
    var faceSlots: [UInt32] = []
    var faceSmooth: [Bool] = []

    init(vertexCapacity: Int = 512, faceCapacity: Int = 512) {
        positions.reserveCapacity(vertexCapacity)
        faceCounts.reserveCapacity(faceCapacity)
        faceIndices.reserveCapacity(faceCapacity * 4)
        cornerUVs.reserveCapacity(faceCapacity * 4)
        faceSlots.reserveCapacity(faceCapacity)
        faceSmooth.reserveCapacity(faceCapacity)
    }

    mutating func appendBox(
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        rotZ: Double = 0.0,
        rotY: Double = 0.0,
        tiltX: Double = 0.0,
        pitchX: Double = 0.0,
        tiltZ: Double = 0.0,
        slot: UInt32,
        smooth: Bool = false
    ) {
        let hx = size.x * 0.5, hy = size.y * 0.5, hz = size.z * 0.5
        let base = UInt32(positions.count)
        let angleZ = rotZ + tiltZ
        let angleX = tiltX + pitchX
        let cz = cos(angleZ), sz = sin(angleZ)
        let cx = cos(angleX), sx = sin(angleX)
        let cy = cos(rotY), sy = sin(rotY)
        let pts: [SIMD3<Double>] = [
            SIMD3(-hx, -hy, -hz), SIMD3( hx, -hy, -hz), SIMD3( hx,  hy, -hz), SIMD3(-hx,  hy, -hz),
            SIMD3(-hx, -hy,  hz), SIMD3( hx, -hy,  hz), SIMD3( hx,  hy,  hz), SIMD3(-hx,  hy,  hz)
        ]
        for p in pts {
            // Z rotation
            let x1 = p.x * cz - p.y * sz
            let y1 = p.x * sz + p.y * cz
            let z1 = p.z
            // X tilt
            let y2 = y1 * cx - z1 * sx
            let z2 = y1 * sx + z1 * cx
            // Y rotation
            let x3 = x1 * cy + z2 * sy
            let z3 = -x1 * sy + z2 * cy
            positions.append(center + SIMD3(x3, y2, z3))
        }
        let uvs: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        let quads: [(UInt32, UInt32, UInt32, UInt32)] = [
            (base + 0, base + 3, base + 2, base + 1),
            (base + 4, base + 5, base + 6, base + 7),
            (base + 0, base + 1, base + 5, base + 4),
            (base + 3, base + 7, base + 6, base + 2),
            (base + 0, base + 4, base + 7, base + 3),
            (base + 1, base + 2, base + 6, base + 5)
        ]
        for (a, b, c, d) in quads {
            faceCounts.append(4)
            faceIndices.append(a); faceIndices.append(b); faceIndices.append(c); faceIndices.append(d)
            cornerUVs.append(contentsOf: uvs)
            faceSlots.append(slot)
            faceSmooth.append(smooth)
        }
    }

    mutating func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32, pitchX: Double) {
        appendBox(center: center, size: size, pitchX: pitchX, slot: slot)
    }

    mutating func appendCylinder(
        p0: SIMD3<Double>,
        p1: SIMD3<Double>,
        r0: Double,
        r1: Double,
        sides: Int,
        slot: UInt32,
        scaleX: Double = 1.0,
        scaleY: Double = 1.0,
        scaleZ: Double = 1.0,
        smooth: Bool = true
    ) {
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
        let invS = 2.0 * .pi / Double(sides)
        let fScale = scaleY * scaleZ
        for s in 0..<sides {
            let a = Double(s) * invS
            positions.append(p0 + (right * (cos(a) * scaleX) + fwd * (sin(a) * fScale)) * r0)
        }
        let ring1 = UInt32(positions.count)
        for s in 0..<sides {
            let a = Double(s) * invS
            positions.append(p1 + (right * (cos(a) * scaleX) + fwd * (sin(a) * fScale)) * r1)
        }
        for s in 0..<sides {
            let sn = (s + 1) % sides
            faceCounts.append(4)
            faceIndices.append(ring0 + UInt32(s)); faceIndices.append(ring0 + UInt32(sn))
            faceIndices.append(ring1 + UInt32(sn)); faceIndices.append(ring1 + UInt32(s))
            cornerUVs.append(SIMD2(0, 0)); cornerUVs.append(SIMD2(1, 0))
            cornerUVs.append(SIMD2(1, 1)); cornerUVs.append(SIMD2(0, 1))
            faceSlots.append(slot); faceSmooth.append(smooth)

            faceCounts.append(3)
            faceIndices.append(c0); faceIndices.append(ring0 + UInt32(sn)); faceIndices.append(ring0 + UInt32(s))
            cornerUVs.append(SIMD2(0.5, 0.5)); cornerUVs.append(SIMD2(1, 0)); cornerUVs.append(SIMD2(0, 0))
            faceSlots.append(slot); faceSmooth.append(false)

            faceCounts.append(3)
            faceIndices.append(c1); faceIndices.append(ring1 + UInt32(s)); faceIndices.append(ring1 + UInt32(sn))
            cornerUVs.append(SIMD2(0.5, 0.5)); cornerUVs.append(SIMD2(0, 1)); cornerUVs.append(SIMD2(1, 1))
            faceSlots.append(slot); faceSmooth.append(false)
        }
    }

    mutating func appendPyramid(baseCenter: SIMD3<Double>, baseW: Double, topW: Double, height h: Double, slot: UInt32) {
        let b0 = baseW * 0.5, t0 = topW * 0.5
        let base = UInt32(positions.count)
        positions.append(baseCenter + SIMD3(-b0, 0, -b0))
        positions.append(baseCenter + SIMD3( b0, 0, -b0))
        positions.append(baseCenter + SIMD3( b0, 0,  b0))
        positions.append(baseCenter + SIMD3(-b0, 0,  b0))
        positions.append(baseCenter + SIMD3(-t0, h, -t0))
        positions.append(baseCenter + SIMD3( t0, h, -t0))
        positions.append(baseCenter + SIMD3( t0, h,  t0))
        positions.append(baseCenter + SIMD3(-t0, h,  t0))
        let uvs: [SIMD2<Float>] = [SIMD2(0, 0), SIMD2(1, 0), SIMD2(1, 1), SIMD2(0, 1)]
        let quads: [(UInt32, UInt32, UInt32, UInt32)] = [
            (base + 0, base + 1, base + 2, base + 3),
            (base + 4, base + 7, base + 6, base + 5),
            (base + 0, base + 4, base + 5, base + 1),
            (base + 1, base + 5, base + 6, base + 2),
            (base + 2, base + 6, base + 7, base + 3),
            (base + 3, base + 7, base + 4, base + 0)
        ]
        for (a, b, c, d) in quads {
            faceCounts.append(4)
            faceIndices.append(a); faceIndices.append(b); faceIndices.append(c); faceIndices.append(d)
            cornerUVs.append(contentsOf: uvs)
            faceSlots.append(slot)
            faceSmooth.append(false)
        }
    }

    mutating func appendSphere(
        center: SIMD3<Double>,
        rx: Double,
        ry: Double,
        rz: Double,
        rings: Int,
        sectors: Int,
        slot: UInt32
    ) {
        let topIdx = UInt32(positions.count); positions.append(center + SIMD3(0, ry, 0))
        let botIdx = UInt32(positions.count); positions.append(center + SIMD3(0, -ry, 0))
        var ringStarts: [UInt32] = []
        ringStarts.reserveCapacity(max(0, rings - 1))
        for r in 1..<rings {
            let phi = (Double(r) / Double(rings)) * .pi
            let sp = sin(phi), cp = cos(phi)
            ringStarts.append(UInt32(positions.count))
            for s in 0..<sectors {
                let th = (Double(s) / Double(sectors)) * 2.0 * .pi
                positions.append(center + SIMD3(cos(th) * sp * rx, cp * ry, sin(th) * sp * rz))
            }
        }
        guard !ringStarts.isEmpty else { return }
        for s in 0..<sectors {
            let sn = (s + 1) % sectors
            faceCounts.append(3)
            faceIndices.append(topIdx); faceIndices.append(ringStarts[0] + UInt32(sn)); faceIndices.append(ringStarts[0] + UInt32(s))
            cornerUVs.append(SIMD2(0.5, 1)); cornerUVs.append(SIMD2(1, 0.8)); cornerUVs.append(SIMD2(0, 0.8))
            faceSlots.append(slot); faceSmooth.append(true)
        }
        for r in 0..<(ringStarts.count - 1) {
            let r0 = ringStarts[r], r1 = ringStarts[r + 1]
            for s in 0..<sectors {
                let sn = (s + 1) % sectors
                faceCounts.append(4)
                faceIndices.append(r0 + UInt32(s)); faceIndices.append(r0 + UInt32(sn))
                faceIndices.append(r1 + UInt32(sn)); faceIndices.append(r1 + UInt32(s))
                cornerUVs.append(SIMD2(0, 0)); cornerUVs.append(SIMD2(1, 0))
                cornerUVs.append(SIMD2(1, 1)); cornerUVs.append(SIMD2(0, 1))
                faceSlots.append(slot); faceSmooth.append(true)
            }
        }
        let lastR = ringStarts[ringStarts.count - 1]
        for s in 0..<sectors {
            let sn = (s + 1) % sectors
            faceCounts.append(3)
            faceIndices.append(botIdx); faceIndices.append(lastR + UInt32(s)); faceIndices.append(lastR + UInt32(sn))
            cornerUVs.append(SIMD2(0.5, 0)); cornerUVs.append(SIMD2(0, 0.2)); cornerUVs.append(SIMD2(1, 0.2))
            faceSlots.append(slot); faceSmooth.append(true)
        }
    }

    mutating func appendSphere(center: SIMD3<Double>, radius: Double, rings: Int = 12, sectors: Int = 18, slot: UInt32) {
        appendSphere(center: center, rx: radius, ry: radius, rz: radius, rings: rings, sectors: sectors, slot: slot)
    }

    /// Finalizes flat buffers into a watertight outward-wound `MeshHandle` with smooth flags & material slots.
    func build() throws -> MeshHandle {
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
        var smoothIDs: [UInt64] = []
        var slotBuckets: [UInt32: [UInt64]] = [:]
        for idx in 0..<faceIDs.count {
            let fid = faceIDs[idx]
            if idx < faceSmooth.count && faceSmooth[idx] {
                smoothIDs.append(fid)
            }
            if idx < faceSlots.count {
                let s = faceSlots[idx]
                if s > 0 {
                    slotBuckets[s, default: []].append(fid)
                }
            }
        }
        if !smoothIDs.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
        }
        for sv in slotBuckets.keys.sorted() {
            if let sIDs = slotBuckets[sv], !sIDs.isEmpty {
                mesh = try mesh.setFaceAttributes(faceIDs: sIDs, materialSlot: sv).get().mesh
            }
        }
        return mesh
    }
}
