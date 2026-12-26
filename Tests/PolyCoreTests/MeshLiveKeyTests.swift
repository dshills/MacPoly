import PolyCore
import XCTest

final class MeshLiveKeyTests: XCTestCase {
    private let id = MeshID()

    private func grid(_ n: Int, move: Int? = nil, uv: Int? = nil, normal: Int? = nil, slot: Int? = nil) throws -> MeshHandle {
        var points: [SIMD3<Double>] = [], faces: [UInt32] = []
        for y in 0...n { for x in 0...n { points.append(SIMD3(Double(x), Double(y), 0)) } }
        for y in 0..<n { for x in 0..<n {
            let corner = UInt32(y * (n + 1) + x), up = UInt32(n + 1)
            faces += [corner, corner + 1, corner + up + 1, corner + up]
        } }
        var uvs = faces.map { v -> SIMD2<Float> in let p = points[Int(v)]; return SIMD2(Float(p.x), Float(p.y)) }
        var normals = [SIMD3<Float>](repeating: SIMD3(0, 0, 1), count: faces.count), slots = [UInt32](repeating: 0, count: n * n)
        if let move { points[move].z += 1e-9 }
        if let uv { uvs[uv].x += 0.25 }
        if let normal { normals[normal] = SIMD3(0, 1, 0) }
        if let slot { slots[slot] = 1 }
        return try MeshHandle.buildFromRaw(id: id, positions: points, faceCornerCounts: .init(repeating: 4, count: n * n), faceVertexIndices: faces,
                                           cornerUVs: uvs, cornerNormals: normals, faceMaterialSlots: slots).get().mesh
    }

    func testBigMeshesAreToldApartByEveryDetail() throws {
        let n = 140, plain = try grid(n)
        XCTAssertTrue(plain.liveKey.hasPrefix(MeshHandle.liveNamespace))
        XCTAssertEqual(try grid(n).liveKey, plain.liveKey, "Equal content shares its cached results")
        XCTAssertEqual(try grid(n).contentHashHex, plain.contentHashHex)
        var keys: Set = [plain.liveKey]
        let points = (n + 1) * (n + 1), corners = 4 * n * n
        for i in [0, points / 16, points / 2, points - 1] { XCTAssertTrue(keys.insert(try grid(n, move: i).liveKey).inserted, "point \(i)") }
        for i in [0, corners / 16 - 1, corners - 1] {
            XCTAssertTrue(keys.insert(try grid(n, uv: i).liveKey).inserted, "coordinate \(i)")
            XCTAssertTrue(keys.insert(try grid(n, normal: i).liveKey).inserted, "normal \(i)")
        }
        for i in [0, n * n / 2, n * n - 1] { XCTAssertTrue(keys.insert(try grid(n, slot: i).liveKey).inserted, "material \(i)") }
        let edge = plain.edges[plain.edges.count / 2].id
        XCTAssertTrue(keys.insert(try plain.settingCreases(edgeIDs: [edge], weights: [0.5]).liveKey).inserted)
    }

    func testLayerEditsChangeTheLiveKey() throws {
        let base = MeshHandle.plane(segX: 128, segZ: 128)
        let layered = try base.addingUVLayer(name: "Bake").addingColorLayer(name: "Tint")
        XCTAssertTrue(layered.liveKey.hasPrefix(MeshHandle.liveNamespace))
        XCTAssertNotEqual(layered.liveKey, try layered.renamingLayer(1, name: "Detail").liveKey)
        XCTAssertNotEqual(layered.liveKey, try layered.settingRenderUVLayer(1).liveKey)
        var uv = try XCTUnwrap(layered.uvCoordinates(layerID: 1))
        uv[uv.count - 1].x += 0.125
        XCTAssertNotEqual(layered.liveKey, try layered.replacingUVLayer(1, coordinates: uv).liveKey)
        var colors = try XCTUnwrap(layered.cornerColors())
        colors[0].x += colors[0].x < 0.5 ? 0.2 : -0.2
        let tint = try XCTUnwrap(layered.renderColorLayerID)
        XCTAssertNotEqual(layered.liveKey, try layered.replacingColorLayer(tint, colors: colors).liveKey)
    }

    func testSmallMeshesUseTheirFingerprint() throws {
        let mesh = try grid(8)
        XCTAssertEqual(mesh.liveKey, mesh.contentHashHex)
    }
}
