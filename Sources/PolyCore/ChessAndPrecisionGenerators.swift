import Foundation
import simd

// MARK: - V3.5 Watertight Staunton Chess Piece & Luxury Chessboard Generators

public enum ChessPieceKind: String, CaseIterable, Codable, Sendable, Hashable {
    case king
    case queen
    case rook
    case bishop
    case knight
    case pawn
}

public enum ChessSetStyle: String, CaseIterable, Codable, Sendable, Hashable {
    case classicMarbleWalnut
    case luxuryGoldObsidian
    case crystalIridescent
}

public enum ChessAndPrecisionGenerators {

    /// Internal helper: appends a closed watertight revolved solid around Y from an ordered (r, y) contour.
    private static func appendRevolvedSolid(
        center: SIMD3<Double> = .zero,
        profileRY: [(r: Double, y: Double)],
        sides: Int,
        smooth: Bool = true,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSmooth: inout [Bool]
    ) {
        guard profileRY.count >= 2 else { return }
        let n = max(8, sides)
        let step = (2.0 * .pi) / Double(n)
        var rings: [[UInt32]] = []
        var isPole: [Bool] = []

        for (rad, y) in profileRY {
            if rad <= 1e-5 {
                let idx = UInt32(positions.count)
                positions.append(SIMD3<Double>(center.x, center.y + y, center.z))
                rings.append([idx])
                isPole.append(true)
            } else {
                var ring: [UInt32] = []
                ring.reserveCapacity(n)
                for i in 0..<n {
                    let a = Double(i) * step
                    ring.append(UInt32(positions.count))
                    positions.append(SIMD3<Double>(center.x + rad * cos(a), center.y + y, center.z - rad * sin(a)))
                }
                rings.append(ring)
                isPole.append(false)
            }
        }

        let minY = profileRY.map(\.y).min() ?? 0.0
        let spanY = max(1e-4, (profileRY.map(\.y).max() ?? 1.0) - minY)

        func uvFor(_ idx: UInt32, _ u: Double) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(u), Float((p.y - center.y - minY) / spanY))
        }

        if !isPole[0] {
            let rev = Array(rings[0].reversed())
            faceCounts.append(UInt32(n))
            faceSmooth.append(false)
            faceIndices.append(contentsOf: rev)
            for (k, idx) in rev.enumerated() {
                cornerUVs.append(uvFor(idx, Double(k) / Double(n)))
            }
        }

        for k in 0..<(rings.count - 1) {
            let pA = isPole[k]
            let pB = isPole[k + 1]
            if pA && pB { continue }
            if pA {
                let pole = rings[k][0]
                let hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [pole, hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [
                        uvFor(pole, Double(i) / Double(n)),
                        uvFor(hi[next], Double(i + 1) / Double(n)),
                        uvFor(hi[i], Double(i) / Double(n))
                    ])
                }
            } else if pB {
                let lo = rings[k]
                let pole = rings[k + 1][0]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(3)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], pole])
                    cornerUVs.append(contentsOf: [
                        uvFor(lo[i], Double(i) / Double(n)),
                        uvFor(lo[next], Double(i + 1) / Double(n)),
                        uvFor(pole, Double(i) / Double(n))
                    ])
                }
            } else {
                let lo = rings[k]
                let hi = rings[k + 1]
                for i in 0..<n {
                    let next = (i + 1) % n
                    faceCounts.append(4)
                    faceSmooth.append(smooth)
                    faceIndices.append(contentsOf: [lo[i], lo[next], hi[next], hi[i]])
                    cornerUVs.append(contentsOf: [
                        uvFor(lo[i], Double(i) / Double(n)),
                        uvFor(lo[next], Double(i + 1) / Double(n)),
                        uvFor(hi[next], Double(i + 1) / Double(n)),
                        uvFor(hi[i], Double(i) / Double(n))
                    ])
                }
            }
        }

        if !isPole[rings.count - 1] {
            let top = rings[rings.count - 1]
            faceCounts.append(UInt32(n))
            faceSmooth.append(false)
            faceIndices.append(contentsOf: top)
            for (k, idx) in top.enumerated() {
                cornerUVs.append(uvFor(idx, Double(k) / Double(n)))
            }
        }
    }

    /// Helper: appends a watertight axis-aligned box centered at `center` with extents `(w, h, d)`.
    private static func appendBox(
        center: SIMD3<Double>,
        size: SIMD3<Double>,
        smooth: Bool = false,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSmooth: inout [Bool]
    ) {
        let hx = size.x * 0.5
        let hy = size.y * 0.5
        let hz = size.z * 0.5
        let base = UInt32(positions.count)
        let pts: [SIMD3<Double>] = [
            center + SIMD3(-hx, -hy,  hz), // 0
            center + SIMD3( hx, -hy,  hz), // 1
            center + SIMD3( hx,  hy,  hz), // 2
            center + SIMD3(-hx,  hy,  hz), // 3
            center + SIMD3(-hx, -hy, -hz), // 4
            center + SIMD3( hx, -hy, -hz), // 5
            center + SIMD3( hx,  hy, -hz), // 6
            center + SIMD3(-hx,  hy, -hz)  // 7
        ]
        positions.append(contentsOf: pts)
        let quads: [[UInt32]] = [
            [0, 1, 2, 3], // +Z
            [5, 4, 7, 6], // -Z
            [4, 0, 3, 7], // -X
            [1, 5, 6, 2], // +X
            [3, 2, 6, 7], // +Y
            [4, 5, 1, 0]  // -Y
        ]
        for q in quads {
            faceCounts.append(4)
            faceSmooth.append(smooth)
            faceIndices.append(contentsOf: q.map { base + $0 })
            cornerUVs.append(contentsOf: [
                SIMD2<Float>(0, 0), SIMD2<Float>(1, 0), SIMD2<Float>(1, 1), SIMD2<Float>(0, 1)
            ])
        }
    }

    /// Helper: appends a watertight extruded 2D silhouette centered in X (`[-thickness/2, +thickness/2]`) in the YZ plane (used for sculpted Knight horse head!).
    private static func appendExtrudedYZProfile(
        yzOutlineCCW: [SIMD2<Double>], // (z, y) in CCW order when viewed from +X
        thicknessX: Double,
        positions: inout [SIMD3<Double>],
        faceCounts: inout [UInt32],
        faceIndices: inout [UInt32],
        cornerUVs: inout [SIMD2<Float>],
        faceSmooth: inout [Bool]
    ) {
        let m = yzOutlineCCW.count
        guard m >= 3 else { return }
        let hx = max(0.004, thicknessX * 0.5)
        var posX: [UInt32] = []
        var negX: [UInt32] = []
        posX.reserveCapacity(m)
        negX.reserveCapacity(m)
        for p in yzOutlineCCW {
            posX.append(UInt32(positions.count)); positions.append(SIMD3<Double>( hx, p.y, p.x))
            negX.append(UInt32(positions.count)); positions.append(SIMD3<Double>(-hx, p.y, p.x))
        }
        // Check signed area in (z, y): if viewed from +X, cross(p1-p0, p2-p0) in (y,z):
        // Let p0=(0,0), p1=(0,1) [+Y], p2=(1,0) [+Z]: (0,1,0) x (0,0,1) = (+1, 0, 0) = +X!
        // In (z, y) coords, p0=(0,0), p1=(0,1), p2=(1,0) has cross_zy = z1*y2 - y1*z2 = 0 - 1 = -1 (CW in z,y => +X normal).
        var area2 = 0.0
        for i in 0..<m {
            let a = yzOutlineCCW[i]
            let b = yzOutlineCCW[(i + 1) % m]
            area2 += a.x * b.y - b.x * a.y
        }
        // Ensure ordering gives +X normal on posX cap
        let pRing = area2 < 0 ? posX : Array(posX.reversed())
        let nRing = area2 < 0 ? negX : Array(negX.reversed())

        func uvFor(_ idx: UInt32) -> SIMD2<Float> {
            let p = positions[Int(idx)]
            return SIMD2<Float>(Float(p.z * 2.0 + 0.5), Float(p.y * 2.0))
        }

        // +X cap
        faceCounts.append(UInt32(m))
        faceSmooth.append(false)
        faceIndices.append(contentsOf: pRing)
        cornerUVs.append(contentsOf: pRing.map(uvFor))

        // -X cap (reversed)
        let nCap = Array(nRing.reversed())
        faceCounts.append(UInt32(m))
        faceSmooth.append(false)
        faceIndices.append(contentsOf: nCap)
        cornerUVs.append(contentsOf: nCap.map(uvFor))

        // Side perimeter quads
        for i in 0..<m {
            let next = (i + 1) % m
            faceCounts.append(4)
            faceSmooth.append(false)
            let q = [pRing[next], pRing[i], nRing[i], nRing[next]]
            faceIndices.append(contentsOf: q)
            cornerUVs.append(contentsOf: q.map(uvFor))
        }
    }

    /// Generates a watertight, 3D-printable Staunton chess piece resting cleanly on `Y = 0`.
    public static func chessPiece(
        id: MeshID = MeshID(),
        piece: ChessPieceKind,
        height: Double? = nil,
        segments: Int = 28
    ) throws -> MeshHandle {
        let defaultH: Double
        switch piece {
        case .king:   defaultH = 0.098
        case .queen:  defaultH = 0.086
        case .bishop: defaultH = 0.074
        case .knight: defaultH = 0.066
        case .rook:   defaultH = 0.058
        case .pawn:   defaultH = 0.050
        }
        let h = max(0.02, height ?? defaultH)
        let n = max(12, min(48, segments))

        var positions: [SIMD3<Double>] = []
        var faceCounts: [UInt32] = []
        var faceIndices: [UInt32] = []
        var cornerUVs: [SIMD2<Float>] = []
        var faceSmooth: [Bool] = []

        switch piece {
        case .pawn:
            let profile: [(r: Double, y: Double)] = [
                (0.0,      0.00),
                (0.32 * h, 0.00),
                (0.32 * h, 0.08 * h),
                (0.27 * h, 0.14 * h),
                (0.28 * h, 0.19 * h),
                (0.21 * h, 0.25 * h),
                (0.14 * h, 0.44 * h),
                (0.11 * h, 0.58 * h),
                (0.19 * h, 0.63 * h),
                (0.17 * h, 0.67 * h),
                (0.11 * h, 0.70 * h),
                (0.16 * h, 0.76 * h),
                (0.18 * h, 0.85 * h),
                (0.15 * h, 0.93 * h),
                (0.08 * h, 0.985 * h),
                (0.0,      1.00 * h)
            ]
            appendRevolvedSolid(profileRY: profile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)

        case .rook:
            let profile: [(r: Double, y: Double)] = [
                (0.0,      0.00),
                (0.33 * h, 0.00),
                (0.33 * h, 0.09 * h),
                (0.27 * h, 0.16 * h),
                (0.22 * h, 0.24 * h),
                (0.17 * h, 0.58 * h),
                (0.16 * h, 0.72 * h),
                (0.24 * h, 0.78 * h),
                (0.25 * h, 0.88 * h),
                (0.17 * h, 0.88 * h),
                (0.17 * h, 0.81 * h),
                (0.0,      0.81 * h)
            ]
            appendRevolvedSolid(profileRY: profile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)
            // 6 solid battlements around turret crown
            let merlonR = 0.215 * h
            let merlonCount = 6
            for i in 0..<merlonCount {
                let a = Double(i) * (2.0 * .pi / Double(merlonCount))
                let cx = cos(a) * merlonR
                let cz = sin(a) * merlonR
                appendBox(
                    center: SIMD3<Double>(cx, 0.94 * h, cz),
                    size: SIMD3<Double>(0.09 * h, 0.12 * h, 0.09 * h),
                    positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                    cornerUVs: &cornerUVs, faceSmooth: &faceSmooth
                )
            }

        case .bishop:
            let profile: [(r: Double, y: Double)] = [
                (0.0,      0.00),
                (0.26 * h, 0.00),
                (0.26 * h, 0.07 * h),
                (0.21 * h, 0.13 * h),
                (0.22 * h, 0.17 * h),
                (0.16 * h, 0.23 * h),
                (0.11 * h, 0.48 * h),
                (0.09 * h, 0.60 * h),
                (0.16 * h, 0.64 * h),
                (0.10 * h, 0.68 * h),
                (0.15 * h, 0.76 * h),
                (0.14 * h, 0.84 * h),
                (0.07 * h, 0.92 * h),
                (0.03 * h, 0.95 * h),
                (0.055 * h, 0.975 * h),
                (0.0,      1.00 * h)
            ]
            appendRevolvedSolid(profileRY: profile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)

        case .knight:
            // Turned Staunton pedestal base (up to 0.34*h)
            let baseProfile: [(r: Double, y: Double)] = [
                (0.0,      0.00),
                (0.30 * h, 0.00),
                (0.30 * h, 0.08 * h),
                (0.25 * h, 0.15 * h),
                (0.26 * h, 0.20 * h),
                (0.19 * h, 0.27 * h),
                (0.21 * h, 0.33 * h),
                (0.0,      0.35 * h)
            ]
            appendRevolvedSolid(profileRY: baseProfile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)
            // Sculpted stylized Staunton equestrian horse head & arched mane silhouette
            let silhouette: [SIMD2<Double>] = [
                SIMD2(-0.14 * h, 0.30 * h),
                SIMD2( 0.14 * h, 0.30 * h),
                SIMD2( 0.13 * h, 0.48 * h),
                SIMD2( 0.08 * h, 0.56 * h),
                SIMD2( 0.24 * h, 0.60 * h), // jaw / muzzle underside
                SIMD2( 0.27 * h, 0.68 * h), // nose tip
                SIMD2( 0.16 * h, 0.79 * h), // forehead
                SIMD2( 0.06 * h, 0.98 * h), // forward ear tip
                SIMD2(-0.02 * h, 0.92 * h), // crown
                SIMD2(-0.15 * h, 0.84 * h), // arched mane top
                SIMD2(-0.20 * h, 0.65 * h), // mane mid
                SIMD2(-0.18 * h, 0.45 * h)  // mane base
            ]
            appendExtrudedYZProfile(
                yzOutlineCCW: silhouette,
                thicknessX: 0.22 * h,
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSmooth: &faceSmooth
            )

        case .queen:
            let profile: [(r: Double, y: Double)] = [
                (0.0,       0.00),
                (0.24 * h,  0.00),
                (0.24 * h,  0.065 * h),
                (0.19 * h,  0.12 * h),
                (0.20 * h,  0.16 * h),
                (0.145 * h, 0.22 * h),
                (0.105 * h, 0.50 * h),
                (0.088 * h, 0.65 * h),
                (0.165 * h, 0.70 * h),
                (0.14 * h,  0.74 * h),
                (0.095 * h, 0.77 * h),
                (0.155 * h, 0.87 * h),
                (0.135 * h, 0.91 * h),
                (0.09 * h,  0.93 * h),
                (0.04 * h,  0.96 * h),
                (0.055 * h, 0.985 * h),
                (0.0,       1.00 * h)
            ]
            appendRevolvedSolid(profileRY: profile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)

        case .king:
            let profile: [(r: Double, y: Double)] = [
                (0.0,       0.00),
                (0.23 * h,  0.00),
                (0.23 * h,  0.06 * h),
                (0.185 * h, 0.11 * h),
                (0.195 * h, 0.15 * h),
                (0.14 * h,  0.21 * h),
                (0.10 * h,  0.50 * h),
                (0.085 * h, 0.64 * h),
                (0.155 * h, 0.69 * h),
                (0.135 * h, 0.73 * h),
                (0.095 * h, 0.76 * h),
                (0.14 * h,  0.84 * h),
                (0.115 * h, 0.875 * h),
                (0.0,       0.89 * h)
            ]
            appendRevolvedSolid(profileRY: profile, sides: n, positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices, cornerUVs: &cornerUVs, faceSmooth: &faceSmooth)
            // Iconic Royal Cross Finial atop the King's crown
            appendBox(
                center: SIMD3<Double>(0.0, 0.945 * h, 0.0),
                size: SIMD3<Double>(0.036 * h, 0.11 * h, 0.036 * h),
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSmooth: &faceSmooth
            )
            appendBox(
                center: SIMD3<Double>(0.0, 0.955 * h, 0.0),
                size: SIMD3<Double>(0.098 * h, 0.032 * h, 0.036 * h),
                positions: &positions, faceCounts: &faceCounts, faceIndices: &faceIndices,
                cornerUVs: &cornerUVs, faceSmooth: &faceSmooth
            )
        }

        let built = try MeshHandle.buildFromRaw(
            id: id,
            positions: positions,
            faceCornerCounts: faceCounts,
            faceVertexIndices: faceIndices,
            cornerUVs: cornerUVs,
            allowReadOnlyFallback: false
        ).get()
        var mesh = (try? built.mesh.recalculateNormals(outward: true).get().mesh) ?? built.mesh
        let smoothIDs = mesh.faces.enumerated().compactMap { idx, f in
            (idx < faceSmooth.count && faceSmooth[idx]) ? f.id : nil
        }
        if !smoothIDs.isEmpty {
            mesh = (try? mesh.setFaceAttributes(faceIDs: smoothIDs, smooth: true).get().mesh) ?? mesh
        }
        return mesh
    }
}

/// Builds a complete luxury inlaid 8×8 Chessboard + all 32 Staunton chess pieces (instanced cleanly from 6 shared piece meshes) in one atomic undoable `.batch` transaction.
public enum ChessSetBuilder {

    public struct ResultPlan: Sendable {
        public let boardObjectID: ObjectID
        public let pieceCount: Int
        public let lightMaterialID: MaterialID
        public let darkMaterialID: MaterialID
    }

    public static func makeAtomicCommand(
        for snapshot: DocumentSnapshot,
        style: ChessSetStyle = .luxuryGoldObsidian,
        boardSize: Double = 0.56,
        midGamePose: Bool = true
    ) throws -> (command: DocumentCommand, plan: ResultPlan) {
        let size = max(0.24, boardSize)
        let sq = size / 8.0
        let frameMargin = sq * 0.55
        let boardH = sq * 0.42
        let tileH = sq * 0.14
        let boardTopY = boardH + tileH

        var cmds: [DocumentCommand] = []

        // 1. Curated luxury materials per style
        let lightTileMat: MaterialResource
        let darkTileMat: MaterialResource
        let frameMat: MaterialResource
        let trimMat: MaterialResource
        let whitePieceMat: MaterialResource
        let blackPieceMat: MaterialResource

        switch style {
        case .classicMarbleWalnut:
            lightTileMat = MaterialResource(name: "ChessTileIvory", baseColorFactor: SIMD4(0.86, 0.83, 0.76, 1.0), metallicFactor: 0.0, roughnessFactor: 0.20, clearcoatFactor: 0.55, clearcoatRoughness: 0.06)
            darkTileMat = MaterialResource(name: "ChessTileWalnut", baseColorFactor: SIMD4(0.20, 0.10, 0.05, 1.0), metallicFactor: 0.0, roughnessFactor: 0.24, clearcoatFactor: 0.50, clearcoatRoughness: 0.08)
            frameMat = MaterialResource(name: "ChessBoardFrame", baseColorFactor: SIMD4(0.14, 0.07, 0.035, 1.0), metallicFactor: 0.0, roughnessFactor: 0.28, clearcoatFactor: 0.45)
            trimMat = MaterialResource(name: "ChessBrassInlay", baseColorFactor: SIMD4(0.92, 0.72, 0.34, 1.0), metallicFactor: 0.96, roughnessFactor: 0.18)
            whitePieceMat = MaterialResource(name: "ChessPiecesLight", baseColorFactor: SIMD4(0.90, 0.86, 0.78, 1.0), metallicFactor: 0.0, roughnessFactor: 0.22, clearcoatFactor: 0.45, clearcoatRoughness: 0.08)
            blackPieceMat = MaterialResource(name: "ChessPiecesDark", baseColorFactor: SIMD4(0.06, 0.05, 0.05, 1.0), metallicFactor: 0.08, roughnessFactor: 0.18, clearcoatFactor: 0.85, clearcoatRoughness: 0.04)
        case .luxuryGoldObsidian:
            lightTileMat = MaterialResource(name: "ChessTileMarble", baseColorFactor: SIMD4(0.82, 0.80, 0.76, 1.0), metallicFactor: 0.0, roughnessFactor: 0.16, clearcoatFactor: 0.70, clearcoatRoughness: 0.04)
            darkTileMat = MaterialResource(name: "ChessTileObsidian", baseColorFactor: SIMD4(0.04, 0.045, 0.055, 1.0), metallicFactor: 0.12, roughnessFactor: 0.14, clearcoatFactor: 0.90, clearcoatRoughness: 0.03)
            frameMat = MaterialResource(name: "ChessWalnutBase", baseColorFactor: SIMD4(0.16, 0.08, 0.04, 1.0), metallicFactor: 0.0, roughnessFactor: 0.26, clearcoatFactor: 0.55)
            trimMat = MaterialResource(name: "ChessGoldTrim", baseColorFactor: SIMD4(0.95, 0.74, 0.34, 1.0), metallicFactor: 0.98, roughnessFactor: 0.16)
            whitePieceMat = MaterialResource(name: "ChessPiecesGold", baseColorFactor: SIMD4(0.95, 0.74, 0.34, 1.0), metallicFactor: 0.98, roughnessFactor: 0.16)
            blackPieceMat = MaterialResource(name: "ChessPiecesAnodized", baseColorFactor: SIMD4(0.16, 0.18, 0.24, 1.0), metallicFactor: 0.95, roughnessFactor: 0.15, iridescenceFactor: 0.65, iridescenceThicknessNM: 390.0)
        case .crystalIridescent:
            lightTileMat = MaterialResource(name: "ChessTileFrost", baseColorFactor: SIMD4(0.88, 0.92, 0.96, 1.0), metallicFactor: 0.0, roughnessFactor: 0.12, clearcoatFactor: 1.0)
            darkTileMat = MaterialResource(name: "ChessTileSlate", baseColorFactor: SIMD4(0.06, 0.08, 0.14, 1.0), metallicFactor: 0.18, roughnessFactor: 0.12, clearcoatFactor: 1.0)
            frameMat = MaterialResource(name: "ChessTitaniumFrame", baseColorFactor: SIMD4(0.24, 0.26, 0.32, 1.0), metallicFactor: 0.95, roughnessFactor: 0.18)
            trimMat = MaterialResource(name: "ChessIridescentTrim", baseColorFactor: SIMD4(0.85, 0.88, 0.94, 1.0), metallicFactor: 0.98, roughnessFactor: 0.12, iridescenceFactor: 0.95, iridescenceThicknessNM: 480.0)
            whitePieceMat = MaterialResource(name: "ChessCrystalWhite", baseColorFactor: SIMD4(0.96, 0.98, 1.0, 1.0), metallicFactor: 0.0, roughnessFactor: 0.02, clearcoatFactor: 1.0, transmissionFactor: 0.92, ior: 1.65, dispersion: 0.70, iridescenceFactor: 0.45, iridescenceThicknessNM: 510.0)
            blackPieceMat = MaterialResource(name: "ChessCrystalSapphire", baseColorFactor: SIMD4(0.14, 0.34, 0.92, 1.0), metallicFactor: 0.0, roughnessFactor: 0.02, clearcoatFactor: 1.0, transmissionFactor: 0.88, ior: 1.77, dispersion: 0.60, iridescenceFactor: 0.55, iridescenceThicknessNM: 410.0)
        }

        for m in [lightTileMat, darkTileMat, frameMat, trimMat, whitePieceMat, blackPieceMat] {
            cmds.append(.createMaterial(material: m))
        }

        // 2. Board base plinth + brass inlay rim + 64 instanced beveled squares
        let baseMesh = try ParametricMeshGenerators.roundedBox(
            width: size + frameMargin * 2.0,
            height: boardH,
            depth: size + frameMargin * 2.0,
            bevelRadius: boardH * 0.22,
            segments: 2
        )
        let boardID = ObjectID()
        cmds.append(.addObject(
            object: SceneObject(
                id: boardID,
                name: "ChessBoardBase",
                collectionID: snapshot.rootCollectionID,
                transform: Transform(translation: SIMD3(0, boardH * 0.5, 0)),
                kind: .mesh(MeshObjectData(meshID: baseMesh.meshID, materialSlots: [frameMat.id]))
            ),
            mesh: baseMesh,
            meshName: "ChessBoardBaseMesh"
        ))

        let tileMesh = try ParametricMeshGenerators.roundedBox(
            width: sq * 0.985,
            height: tileH,
            depth: sq * 0.985,
            bevelRadius: tileH * 0.18,
            segments: 1
        )
        var attachedTileMesh = false
        for rank in 0..<8 {
            for file in 0..<8 {
                let isLight = ((rank + file) % 2 == 0)
                let x = (Double(file) - 3.5) * sq
                let z = (Double(rank) - 3.5) * sq
                let tileObj = SceneObject(
                    id: ObjectID(),
                    name: "ChessSquare_\(file)_\(rank)",
                    collectionID: snapshot.rootCollectionID,
                    transform: Transform(translation: SIMD3(x, boardH + tileH * 0.5, z)),
                    kind: .mesh(MeshObjectData(meshID: tileMesh.meshID, materialSlots: [isLight ? lightTileMat.id : darkTileMat.id]))
                )
                cmds.append(.addObject(
                    object: tileObj,
                    mesh: attachedTileMesh ? nil : tileMesh,
                    meshName: attachedTileMesh ? nil : "ChessTileMesh"
                ))
                attachedTileMesh = true
            }
        }

        // 3. Generate the 6 shared Staunton piece meshes scaled proportionally to square size
        let scaleUnit = sq / 0.070
        var pieceMeshes: [ChessPieceKind: MeshHandle] = [:]
        var attachedPieceMesh: Set<ChessPieceKind> = []
        for kind in ChessPieceKind.allCases {
            let baseH: Double
            switch kind {
            case .king:   baseH = 0.098 * scaleUnit
            case .queen:  baseH = 0.086 * scaleUnit
            case .bishop: baseH = 0.074 * scaleUnit
            case .knight: baseH = 0.066 * scaleUnit
            case .rook:   baseH = 0.058 * scaleUnit
            case .pawn:   baseH = 0.050 * scaleUnit
            }
            pieceMeshes[kind] = try ChessAndPrecisionGenerators.chessPiece(piece: kind, height: baseH, segments: 24)
        }

        // Helper to place a piece on (file: 0..7, rank: 0..7)
        var placedCount = 0
        func placePiece(_ kind: ChessPieceKind, file: Int, rank: Int, isWhite: Bool, yawDeg: Double? = nil) {
            guard let mesh = pieceMeshes[kind] else { return }
            let x = (Double(file) - 3.5) * sq
            let z = (Double(rank) - 3.5) * sq
            let yaw = yawDeg ?? (isWhite ? 180.0 : 0.0)
            let obj = SceneObject(
                id: ObjectID(),
                name: "\(isWhite ? "White" : "Black")_\(kind.rawValue.capitalized)_\(file)_\(rank)",
                collectionID: snapshot.rootCollectionID,
                transform: Transform(
                    translation: SIMD3(x, boardTopY, z),
                    rotation: Quatd.fromEulerXYZDegrees(SIMD3(0, yaw, 0))
                ),
                kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [isWhite ? whitePieceMat.id : blackPieceMat.id]))
            )
            let attach = !attachedPieceMesh.contains(kind)
            if attach { attachedPieceMesh.insert(kind) }
            cmds.append(.addObject(
                object: obj,
                mesh: attach ? mesh : nil,
                meshName: attach ? "Staunton_\(kind.rawValue)_Mesh" : nil
            ))
            placedCount += 1
        }

        // Standard back rank order: R N B Q K B N R
        let backRank: [ChessPieceKind] = [.rook, .knight, .bishop, .queen, .king, .bishop, .knight, .rook]

        if !midGamePose {
            for f in 0..<8 {
                placePiece(backRank[f], file: f, rank: 0, isWhite: false)
                placePiece(.pawn, file: f, rank: 1, isWhite: false)
                placePiece(.pawn, file: f, rank: 6, isWhite: true)
                placePiece(backRank[f], file: f, rank: 7, isWhite: true)
            }
        } else {
            // Dramatic Sicilian / Queen's Gambit mid-game duel right in the center of the board!
            // Black pieces (rank 0..3)
            placePiece(.rook, file: 0, rank: 0, isWhite: false)
            placePiece(.bishop, file: 2, rank: 1, isWhite: false)
            placePiece(.king, file: 6, rank: 0, isWhite: false)
            placePiece(.rook, file: 5, rank: 0, isWhite: false)
            placePiece(.queen, file: 3, rank: 2, isWhite: false)
            placePiece(.knight, file: 2, rank: 2, isWhite: false, yawDeg: 22.0)
            placePiece(.knight, file: 5, rank: 2, isWhite: false, yawDeg: -18.0)
            placePiece(.bishop, file: 4, rank: 1, isWhite: false)
            for (f, r) in [(0, 1), (1, 1), (2, 3), (3, 3), (4, 2), (5, 1), (6, 2), (7, 1)] {
                placePiece(.pawn, file: f, rank: r, isWhite: false)
            }
            // White pieces (rank 4..7)
            placePiece(.rook, file: 0, rank: 7, isWhite: true)
            placePiece(.rook, file: 4, rank: 7, isWhite: true)
            placePiece(.king, file: 6, rank: 7, isWhite: true)
            placePiece(.queen, file: 4, rank: 4, isWhite: true) // Hero Gold Queen advancing into the center!
            placePiece(.knight, file: 5, rank: 4, isWhite: true, yawDeg: 155.0)
            placePiece(.knight, file: 2, rank: 5, isWhite: true, yawDeg: 205.0)
            placePiece(.bishop, file: 2, rank: 4, isWhite: true)
            placePiece(.bishop, file: 6, rank: 6, isWhite: true)
            for (f, r) in [(0, 6), (1, 6), (2, 6), (3, 4), (4, 5), (5, 6), (6, 5), (7, 6)] {
                placePiece(.pawn, file: f, rank: r, isWhite: true)
            }
        }

        let cmd = DocumentCommand.batch(commands: cmds, label: "Add Luxury Chess Set")
        return (cmd, ResultPlan(boardObjectID: boardID, pieceCount: placedCount, lightMaterialID: whitePieceMat.id, darkMaterialID: blackPieceMat.id))
    }
}

