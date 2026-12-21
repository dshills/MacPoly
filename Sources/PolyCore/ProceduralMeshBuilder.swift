import Foundation
import simd
import PolyGeometry

// MARK: - Shared procedural face-list mesh builders
//
// Every helper below is a verbatim copy of the V9.5 implementation that was duplicated across
// generator files. Generators opt in per helper via marker protocols, so files with their own
// variant keep it locally. `GeneratorGoldenTests` locks all output to the V9.5 meshes.

/// Storage plus finalization shared by generator-private `Builder` structs.
protocol FaceListMeshBuilder {
    var positions: [SIMD3<Double>] { get set }
    var faces: [[Int]] { get set }
    var faceSlots: [UInt32] { get set }
}

extension FaceListMeshBuilder {
    /// Assigns material slots 0...2 (faces tagged with higher slots stay on slot 0, as in V9.5).
    func build() throws -> MeshHandle {
        try build(maxSlot: 2)
    }

    func build(maxSlot: UInt32) throws -> MeshHandle {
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
            for slotIdx in UInt32(0)...maxSlot {
                let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
                if !matching.isEmpty {
                    mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
                }
            }
        }
        return mesh
    }
}

protocol AxisBoxBuilding: FaceListMeshBuilder {}

extension AxisBoxBuilding {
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
}

protocol EulerBoxBuilding: FaceListMeshBuilder {}

extension EulerBoxBuilding {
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
        let quads = [
            [0, 3, 2, 1], [4, 5, 6, 7],
            [0, 1, 5, 4], [3, 7, 6, 2],
            [0, 4, 7, 3], [1, 2, 6, 5]
        ]
        for q in quads {
            faces.append(q.map { base + $0 })
            faceSlots.append(slot)
        }
    }
}

protocol VerticalCylinderBuilding: FaceListMeshBuilder {}

extension VerticalCylinderBuilding {
    mutating func addCylinder(center: SIMD3<Double>, yBottom: Double, yTop: Double, rBottom: Double, rTop: Double, sides: Int, slot: UInt32) {
        let n = max(6, sides)
        let base = positions.count
        for i in 0..<n {
            let ang = Double(i) / Double(n) * 2.0 * .pi
            positions.append(SIMD3(center.x + cos(ang) * rBottom, yBottom, center.z + sin(ang) * rBottom))
        }
        for i in 0..<n {
            let ang = Double(i) / Double(n) * 2.0 * .pi
            positions.append(SIMD3(center.x + cos(ang) * rTop, yTop, center.z + sin(ang) * rTop))
        }
        for i in 0..<n {
            let next = (i + 1) % n
            faces.append([base + i, base + next, base + n + next, base + n + i])
            faceSlots.append(slot)
        }
        let botC = positions.count
        positions.append(SIMD3(center.x, yBottom, center.z))
        for i in 0..<n {
            let next = (i + 1) % n
            faces.append([botC, base + next, base + i])
            faceSlots.append(slot)
        }
        let topC = positions.count
        positions.append(SIMD3(center.x, yTop, center.z))
        for i in 0..<n {
            let next = (i + 1) % n
            faces.append([topC, base + n + i, base + n + next])
            faceSlots.append(slot)
        }
    }
}

protocol CylinderAlongBuilding: FaceListMeshBuilder {}

extension CylinderAlongBuilding {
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
}

protocol FrustumYBuilding: FaceListMeshBuilder {}

extension FrustumYBuilding {
    mutating func addFrustumY(centerBottom: SIMD3<Double>, rBottom: Double, rTop: Double, height: Double, sides: Int, slot: UInt32) {
        let n = max(6, sides)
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
        if rBottom > 1e-4 {
            faces.append((0..<n).reversed().map { base + $0 })
            faceSlots.append(slot)
        }
        if rTop > 1e-4 {
            faces.append((0..<n).map { base + n + $0 })
            faceSlots.append(slot)
        }
    }
}

protocol RadialFrustumYBuilding: FaceListMeshBuilder {}

extension RadialFrustumYBuilding {
    mutating func addFrustumY(
        centerBottom: SIMD3<Double>,
        radiusBottom: Double,
        radiusTop: Double,
        height: Double,
        sides: Int = 14,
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
}

protocol TubeBuilding: FaceListMeshBuilder {}

extension TubeBuilding {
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
}

// MARK: - Shared smooth-shaded multi-slot builder

/// Storage and the most common V9.5 helpers/finalizers for generators that track per-face smoothing.
struct SmoothMeshBuilder {
    var positions: [SIMD3<Double>] = []
    var faceCounts: [UInt32] = []
    var faceIndices: [UInt32] = []
    var cornerUVs: [SIMD2<Float>] = []
    var faceSlots: [UInt32] = []
    var faceSmooth: [Bool] = []

    mutating func appendBox(center: SIMD3<Double>, size: SIMD3<Double>, slot: UInt32, smooth: Bool = false) {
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

    mutating func appendCylinder(p0: SIMD3<Double>, p1: SIMD3<Double>, r0: Double, r1: Double, sides: Int, slot: UInt32, smooth: Bool = true) {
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
            faceCounts.append(4)
            faceIndices.append(contentsOf: [ring0 + UInt32(s), ring0 + UInt32(sn), ring1 + UInt32(sn), ring1 + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0,0), SIMD2(1,0), SIMD2(1,1), SIMD2(0,1)])
            faceSlots.append(slot); faceSmooth.append(smooth)
            faceCounts.append(3)
            faceIndices.append(contentsOf: [c0, ring0 + UInt32(sn), ring0 + UInt32(s)])
            cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(1,0), SIMD2(0,0)])
            faceSlots.append(slot); faceSmooth.append(false)
            faceCounts.append(3)
            faceIndices.append(contentsOf: [c1, ring1 + UInt32(s), ring1 + UInt32(sn)])
            cornerUVs.append(contentsOf: [SIMD2(0.5,0.5), SIMD2(0,1), SIMD2(1,1)])
            faceSlots.append(slot); faceSmooth.append(false)
        }
    }

    /// Tolerant normal recalculation, then smooth flags, then material slots 1 and 2.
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

    /// Strict normal recalculation, then material slots 0...2, then smooth flags.
    func buildRequiringNormals() throws -> MeshHandle {
    var mesh = try MeshHandle.buildFromRaw(
        id: MeshID(),
        positions: positions,
        faceCornerCounts: faceCounts,
        faceVertexIndices: faceIndices,
        cornerUVs: cornerUVs,
        allowReadOnlyFallback: false
    ).get().mesh
    mesh = try mesh.recalculateNormals(outward: true).get().mesh
    let faceIDs = mesh.faces.map(\.id)
    for slotIdx in UInt32(0)...UInt32(2) {
        let matching = zip(faceIDs, faceSlots).compactMap { $0.1 == slotIdx ? $0.0 : nil }
        if !matching.isEmpty {
            mesh = try mesh.setFaceAttributes(faceIDs: matching, materialSlot: slotIdx).get().mesh
        }
    }
    let smoothIDs = zip(faceIDs, faceSmooth).compactMap { $0.1 ? $0.0 : nil }
    if !smoothIDs.isEmpty {
        mesh = try mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh
    }
    return mesh
    }
}
