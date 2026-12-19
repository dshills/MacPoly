import Foundation
import simd

/// V6.9 Golden Age Transport & Alpine Heritage Parametric Generators.
/// Strictly watertight, manifold, outward-wound half-edge meshes resting cleanly on Y = 0.
public enum GoldenAgeTransportGenerators {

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

        mutating func addTorusWheel(
            center: SIMD3<Double>,
            majorRadius: Double,
            minorRadius: Double,
            majorSegs: Int = 24,
            minorSegs: Int = 8,
            slot: UInt32
        ) {
            let nM = max(10, majorSegs)
            let nm = max(5, minorSegs)
            let base = positions.count
            for i in 0..<nM {
                let u = (Double(i) / Double(nM)) * 2.0 * .pi
                let cu = cos(u), su = sin(u)
                for j in 0..<nm {
                    let v = (Double(j) / Double(nm)) * 2.0 * .pi
                    let cv = cos(v), sv = sin(v)
                    let rad = majorRadius + minorRadius * cv
                    positions.append(center + SIMD3(minorRadius * sv, rad * su, rad * cu))
                }
            }
            for i in 0..<nM {
                let ni = (i + 1) % nM
                for j in 0..<nm {
                    let nj = (j + 1) % nm
                    faces.append([base + i * nm + j, base + ni * nm + j, base + ni * nm + nj, base + i * nm + nj])
                    faceSlots.append(slot)
                }
            }
        }

        mutating func addGablePrismZ(
            centerX: Double,
            baseY: Double,
            halfWidth: Double,
            ridgeH: Double,
            z0: Double,
            z1: Double,
            slot: UInt32
        ) {
            let base = positions.count
            positions.append(contentsOf: [
                SIMD3(centerX - halfWidth, baseY, z0),
                SIMD3(centerX + halfWidth, baseY, z0),
                SIMD3(centerX, baseY + ridgeH, z0),
                SIMD3(centerX - halfWidth, baseY, z1),
                SIMD3(centerX + halfWidth, baseY, z1),
                SIMD3(centerX, baseY + ridgeH, z1)
            ])
            for f in [[0, 2, 1], [3, 4, 5], [0, 1, 4, 3], [1, 2, 5, 4], [2, 0, 3, 5]] {
                faces.append(f.map { base + $0 })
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

    // MARK: - 1. 1950s Classic Café Racer Chrome Motorcycle

    /// Generates a watertight 1950s Café Racer Classic Chrome Motorcycle resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Sculpted teardrop fuel tank, café racer quilted saddle & curved mudguards
    /// - Slot 1: Mirror-chrome telescopic forks, finned twin engine, megaphone exhausts, handlebars & spoked wheels
    /// - Slot 2: Blazing warm vintage round headlamp lens & tail brake lamp
    public static func vintageMotorcycle(
        length: Double = 2.25,
        height: Double = 1.15
    ) throws -> MeshHandle {
        let L = max(1.4, min(length, 5.0))
        let H = max(0.75, min(height, 3.0))
        var b = Builder()

        let wheelR = H * 0.30
        let tireMinor = wheelR * 0.24
        let frontZ = L * 0.34
        let rearZ  = -L * 0.33

        // 1. Front & Rear Spoked Wheels + Thick Classic Tires Resting Cleanly on Y = 0
        for wz in [frontZ, rearZ] {
            let center = SIMD3(0, wheelR, wz)
            b.addTorusWheel(center: center, majorRadius: wheelR - tireMinor, minorRadius: tireMinor, majorSegs: 24, minorSegs: 8, slot: 1)
            // Chrome hub drum
            b.addCylinderAlong(from: center - SIMD3(0.09, 0, 0), to: center + SIMD3(0.09, 0, 0), radiusA: wheelR * 0.24, radiusB: wheelR * 0.24, sides: 12, slot: 1)
            // 10 radial spokes
            for sp in 0..<10 {
                let a = (Double(sp) / 10.0) * 2.0 * .pi
                let rimPt = center + SIMD3(0, sin(a) * (wheelR - tireMinor * 1.1), cos(a) * (wheelR - tireMinor * 1.1))
                b.addCylinderAlong(from: center, to: rimPt, radiusA: 0.010, radiusB: 0.008, sides: 5, slot: 1)
            }
        }

        // 2. Raked Telescopic Chrome Front Forks, Triple Clamp & Swept Clubman Handlebars
        let stemTop = SIMD3(0, H * 0.80, frontZ - L * 0.14)
        for sx in [-1.0, 1.0] {
            let fx = sx * 0.105
            b.addCylinderAlong(from: SIMD3(fx, wheelR, frontZ), to: SIMD3(fx, stemTop.y, stemTop.z), radiusA: 0.024, radiusB: 0.026, sides: 8, slot: 1)
            // Swept-back clubman handlebars & bar-end mirrors
            b.addCylinderAlong(from: SIMD3(fx, stemTop.y - 0.02, stemTop.z), to: SIMD3(sx * 0.36, stemTop.y - 0.05, stemTop.z - 0.10), radiusA: 0.018, radiusB: 0.016, sides: 8, slot: 1)
            b.addCylinderAlong(from: SIMD3(sx * 0.34, stemTop.y - 0.04, stemTop.z - 0.10), to: SIMD3(sx * 0.38, stemTop.y + 0.08, stemTop.z - 0.08), radiusA: 0.008, radiusB: 0.008, sides: 6, slot: 1)
        }
        // Round Vintage Chrome Headlamp Shell + Glowing Warm Glass Lens!
        let lampPos = SIMD3(0, H * 0.72, frontZ - L * 0.07)
        b.addCylinderAlong(from: lampPos - SIMD3(0, 0, 0.12), to: lampPos + SIMD3(0, 0, 0.06), radiusA: 0.085, radiusB: 0.105, sides: 14, slot: 1)
        b.addCylinderAlong(from: lampPos + SIMD3(0, 0, 0.055), to: lampPos + SIMD3(0, 0, 0.085), radiusA: 0.095, radiusB: 0.088, sides: 14, slot: 2)
        // Curved front mudguard arc
        b.addBox(center: SIMD3(0, wheelR * 2.02, frontZ - 0.02), size: SIMD3(0.14, 0.035, wheelR * 1.15), pitch: 0.14, slot: 0)

        // 3. Tubular Frame Spine, Finned V-Twin Air-Cooled Engine & Twin Chrome Megaphone Exhausts!
        b.addCylinderAlong(from: stemTop - SIMD3(0, 0.08, 0), to: SIMD3(0, H * 0.62, rearZ * 0.55), radiusA: 0.028, radiusB: 0.026, sides: 8, slot: 1)
        b.addCylinderAlong(from: stemTop - SIMD3(0, 0.10, 0), to: SIMD3(0, wheelR * 0.78, 0.06), radiusA: 0.024, radiusB: 0.024, sides: 8, slot: 1)
        // Crankcase & twin angled finned cylinders
        b.addBox(center: SIMD3(0, wheelR * 0.96, 0.02), size: SIMD3(0.28, 0.24, 0.34), slot: 1)
        b.addCylinderAlong(from: SIMD3(0, wheelR * 1.08, 0.02), to: SIMD3(0, H * 0.58, 0.14), radiusA: 0.10, radiusB: 0.11, sides: 10, slot: 1)
        b.addCylinderAlong(from: SIMD3(0, wheelR * 1.08, 0.00), to: SIMD3(0, H * 0.58, -0.10), radiusA: 0.10, radiusB: 0.11, sides: 10, slot: 1)
        // Twin swept chrome exhaust pipes & megaphone mufflers + rear swingarm + twin shock absorbers!
        for sx in [-1.0, 1.0] {
            let ex = sx * 0.19
            b.addCylinderAlong(from: SIMD3(sx * 0.10, wheelR * 1.12, 0.12), to: SIMD3(ex, wheelR * 0.72, -0.02), radiusA: 0.026, radiusB: 0.028, sides: 8, slot: 1)
            b.addCylinderAlong(from: SIMD3(ex, wheelR * 0.72, -0.02), to: SIMD3(ex, wheelR * 0.86, rearZ - 0.18), radiusA: 0.032, radiusB: 0.056, sides: 10, slot: 1)
            // Rear swingarm & angled coil-over chrome shock
            b.addCylinderAlong(from: SIMD3(sx * 0.11, wheelR * 0.92, -0.12), to: SIMD3(sx * 0.12, wheelR, rearZ), radiusA: 0.022, radiusB: 0.020, sides: 6, slot: 1)
            b.addCylinderAlong(from: SIMD3(sx * 0.12, wheelR + 0.04, rearZ), to: SIMD3(sx * 0.10, H * 0.62, rearZ * 0.55), radiusA: 0.026, radiusB: 0.026, sides: 8, slot: 1)
        }

        // 4. Sculpted Teardrop Fuel Tank + Quilted Café Racer Saddle & Tail Cowl (`slot 0`)!
        b.addBox(center: SIMD3(0, H * 0.73, 0.14), size: SIMD3(0.32, 0.22, 0.54), pitch: -0.08, slot: 0)
        // Chrome Monza flip-up fuel cap
        b.addCylinderAlong(from: SIMD3(0, H * 0.83, 0.18), to: SIMD3(0, H * 0.86, 0.18), radiusA: 0.038, radiusB: 0.036, sides: 10, slot: 1)
        // Low horizontal Café Racer tufted saddle + sculpted tail cowl hump + glowing tail lamp!
        b.addBox(center: SIMD3(0, H * 0.66, -0.32), size: SIMD3(0.26, 0.12, 0.48), slot: 0)
        b.addBox(center: SIMD3(0, H * 0.71, -0.62), size: SIMD3(0.25, 0.16, 0.28), pitch: 0.18, slot: 0)
        b.addCylinderAlong(from: SIMD3(0, H * 0.68, -0.76), to: SIMD3(0, H * 0.68, -0.80), radiusA: 0.036, radiusB: 0.032, sides: 10, slot: 2)

        return try b.build()
    }

    // MARK: - 2. Cozy Carved-Timber Swiss Alpine Mountain Chalet

    /// Generates a cozy carved-timber Swiss Alpine Mountain Chalet resting on Y = 0, facing +Z.
    /// Material slots:
    /// - Slot 0: Carved wide-plank stained alpine timber walls, wraparound balcony, railing & rafters
    /// - Slot 1: Alpine stone masonry ground plinth, chimney & broad overhanging snow-mantled gable roof
    /// - Slot 2: Warm blazing hearth firelight mullioned windows & porch lantern
    public static func swissChalet(
        width: Double = 8.4,
        depth: Double = 7.4,
        height: Double = 6.8
    ) throws -> MeshHandle {
        let W = max(4.2, min(width, 20.0))
        let D = max(4.0, min(depth, 18.0))
        let H = max(4.0, min(height, 16.0))
        var b = Builder()

        let stoneH = H * 0.30
        let woodH  = H * 0.34
        let roofBaseY = stoneH + woodH
        let roofRidgeH = H * 0.36

        // 1. Alpine Stone Masonry Ground Story + Front Steps & Arched Doorway
        b.addBox(center: SIMD3(0, stoneH * 0.5, 0), size: SIMD3(W * 0.92, stoneH, D * 0.88), slot: 1)
        b.addBox(center: SIMD3(0, stoneH * 0.16, D * 0.50), size: SIMD3(W * 0.30, stoneH * 0.32, D * 0.18), slot: 1)
        // Warm glowing front entrance door & ground windows
        b.addBox(center: SIMD3(0, stoneH * 0.46, D * 0.445), size: SIMD3(W * 0.14, stoneH * 0.72, 0.08), slot: 2)
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * W * 0.28, stoneH * 0.54, D * 0.445), size: SIMD3(W * 0.14, stoneH * 0.44, 0.08), slot: 2)
        }

        // 2. Upper Carved Wide-Plank Timber Chalet Story + Wraparound Balcony Deck & Balustrade!
        b.addBox(center: SIMD3(0, stoneH + woodH * 0.5, 0), size: SIMD3(W * 0.96, woodH, D * 0.92), slot: 0)
        // Projecting front & side wooden balcony deck
        let balcZ = D * 0.56
        b.addBox(center: SIMD3(0, stoneH + 0.08, balcZ), size: SIMD3(W * 1.04, 0.16, D * 0.26), slot: 0)
        // Balcony top rail + carved vertical posts
        b.addBox(center: SIMD3(0, stoneH + 0.88, balcZ + D * 0.11), size: SIMD3(W * 1.04, 0.10, 0.10), slot: 0)
        b.addBox(center: SIMD3(0, stoneH + 0.48, balcZ + D * 0.11), size: SIMD3(W * 1.02, 0.44, 0.06), slot: 0)
        for i in 0..<7 {
            let px = (Double(i) / 6.0 - 0.5) * W * 0.98
            b.addBox(center: SIMD3(px, stoneH + 0.48, balcZ + D * 0.11), size: SIMD3(0.11, 0.84, 0.11), slot: 0)
        }
        // Upper chalet warm glowing double balcony doors & flanking windows + side windows
        b.addBox(center: SIMD3(0, stoneH + woodH * 0.46, D * 0.465), size: SIMD3(W * 0.20, woodH * 0.72, 0.08), slot: 2)
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * W * 0.30, stoneH + woodH * 0.54, D * 0.465), size: SIMD3(W * 0.14, woodH * 0.44, 0.08), slot: 2)
            b.addBox(center: SIMD3(sx * W * 0.485, stoneH + woodH * 0.54, 0), size: SIMD3(0.08, woodH * 0.44, D * 0.26), slot: 2)
        }

        // 3. Broad Overhanging Swiss A-Frame Gable Timber & Snow-Mantled Roof + Exposed Ridge Purlins!
        // Carved timber gable infill wall
        b.addGablePrismZ(centerX: 0, baseY: roofBaseY - 0.04, halfWidth: W * 0.48, ridgeH: roofRidgeH * 0.92, z0: -D * 0.46, z1: D * 0.46, slot: 0)
        // Attic glowing gable peak window!
        b.addBox(center: SIMD3(0, roofBaseY + roofRidgeH * 0.36, D * 0.465), size: SIMD3(W * 0.16, roofRidgeH * 0.34, 0.08), slot: 2)
        // Broad overhanging alpine snow-capped roof slab
        b.addGablePrismZ(centerX: 0, baseY: roofBaseY - 0.14, halfWidth: W * 0.72, ridgeH: roofRidgeH * 1.08, z0: -D * 0.64, z1: D * 0.68, slot: 1)
        // Exposed heavy carved timber ridge beam & eave purlins projecting under the front overhang!
        b.addBox(center: SIMD3(0, roofBaseY + roofRidgeH * 0.88, D * 0.62), size: SIMD3(0.24, 0.24, D * 0.28), slot: 0)
        for sx in [-1.0, 1.0] {
            b.addBox(center: SIMD3(sx * W * 0.46, roofBaseY + roofRidgeH * 0.24, D * 0.62), size: SIMD3(0.20, 0.20, D * 0.28), slot: 0)
        }

        // 4. Stone Fireplace Chimney Rising Cleanly Through Right Roof Slope!
        b.addBox(center: SIMD3(W * 0.26, roofBaseY + roofRidgeH * 0.62, -D * 0.14), size: SIMD3(0.86, roofRidgeH * 0.85, 0.86), slot: 1)
        b.addBox(center: SIMD3(W * 0.26, roofBaseY + roofRidgeH * 1.08, -D * 0.14), size: SIMD3(1.04, 0.16, 1.04), slot: 1)

        return try b.build()
    }
}
