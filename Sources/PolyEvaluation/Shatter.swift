import Foundation
import PolyCore
import PolyGeometry
import simd

/// How an object breaks.
public struct ShatterSettings: Hashable, Sendable {
    /// From 2 to 500.
    public var pieces: Int
    public var seed: UInt64
    /// World space. Pieces get smaller toward this point. Nil breaks evenly.
    public var focus: SIMD3<Double>?
    /// From 0, even, to 1, most of the pieces at the focus.
    public var focusStrength: Double
    /// For the broken faces. Nil makes a new material.
    public var insideMaterial: MaterialID?
    /// Holds the pieces together until something hits them.
    public var holds: Bool
    /// N/m². See `ShatterGroup.strength`.
    public var strength: Double

    public init(pieces: Int = 20, seed: UInt64 = 1, focus: SIMD3<Double>? = nil, focusStrength: Double = 0.7, insideMaterial: MaterialID? = nil,
                holds: Bool = true, strength: Double = 10_000) {
        self.pieces = pieces
        self.seed = seed
        self.focus = focus
        self.focusStrength = focusStrength
        self.insideMaterial = insideMaterial
        self.holds = holds
        self.strength = strength
    }
}

public enum Shatter {
    /// Everything `DocumentCommand.shatter` needs. Runs synchronously and stops when its task is cancelled.
    public static func result(_ snapshot: DocumentSnapshot, object: ObjectID, settings: ShatterSettings = .init()) throws -> ShatterResult {
        throw PolyCoreError.invalidOperation("Shattering is not available in this version yet.")
    }

    /// Cuts a closed mesh into the cells around `seeds`, in its local space. Cells that miss the mesh give no piece.
    /// Bonds hold two indices into `meshes` and the area the two pieces share.
    public static func pieces(of mesh: MeshHandle, seeds: [SIMD3<Double>], insideSlot: UInt32) throws
        -> (meshes: [MeshHandle], bonds: [(Int, Int, Double)]) {
        guard ShatterGroup.pieceRange.contains(seeds.count), seeds.allSatisfy(\.isFinite) else {
            throw PolyCoreError.invalidOperation("Choose from 2 to 500 pieces.")
        }
        var pieces = [PGMeshRef?](repeating: nil, count: seeds.count), bonds = PGShatterBondList(items: nil, count: 0)
        var diagnostics = PGDiagnosticList(items: nil, count: 0)
        defer { pg_diagnostic_list_free(&diagnostics); pg_shatter_bonds_free(&bonds) }
        let points = seeds.map { PGVec3d(x: $0.x, y: $0.y, z: $0.z) }
        let status = pg_mesh_shatter(mesh.rawRef, points, points.count, insideSlot, { _ in !Task.isCancelled }, nil, &pieces, &bonds, &diagnostics)
        // Owning them first frees them on every way out.
        let meshes = pieces.map { $0.map { MeshHandle(takingOwnership: $0) } }
        if status == PG_ERR_CANCELLED { throw CancellationError() }
        guard status == PG_OK else {
            var message = "This mesh could not be shattered. Repair it, or use another number of pieces."
            if diagnostics.count > 0, let first = diagnostics.items?.pointee {
                message = withUnsafeBytes(of: first.message) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
            }
            throw PolyCoreError.invalidOperation(message)
        }
        var indices = [Int?](), kept = [MeshHandle]()
        for mesh in meshes {
            indices.append(mesh == nil ? nil : kept.count)
            if let mesh { kept.append(mesh) }
        }
        let list = UnsafeBufferPointer(start: bonds.items, count: bonds.count).compactMap { bond -> (Int, Int, Double)? in
            guard indices.indices.contains(Int(bond.a)), indices.indices.contains(Int(bond.b)), let a = indices[Int(bond.a)], let b = indices[Int(bond.b)] else { return nil }
            return (a, b, bond.area)
        }
        return (kept, list)
    }
}
