import Foundation
import simd
import PolyCore
@testable import PolyExchange
import XCTest

final class DracoTests: XCTestCase {
    typealias Record = [String: Any]

    private func scene(_ mesh: MeshHandle = .torus()) -> DocumentSnapshot {
        var snapshot = DocumentSnapshot.makeEmpty(name: "Draco")
        snapshot.environment = .init(preset: .transparent, ambientIntensity: 0)
        snapshot.meshes[mesh.meshID] = mesh
        let object = SceneObject(name: "Surface", collectionID: snapshot.rootCollectionID,
                                 kind: .mesh(.init(meshID: mesh.meshID)))
        snapshot.objects[object.id] = object
        snapshot.objectOrder = [object.id]
        snapshot.collections[snapshot.rootCollectionID]?.objectIDs = [object.id]
        return snapshot
    }

    func testRequiredCompressedGeometryNoFallbackAndBoundedError() throws {
        let base = MeshHandle.torus()
        let uv = try XCTUnwrap(base.uvCoordinates())
        let mesh = try base.addingUVLayer(name: "Extra", coordinates: uv.map { $0 + 1 })
            .addingColorLayer(name: "Paint", colors: uv.map { SIMD4($0.x, $0.y, 0.5, 1) })
        let input = scene(mesh)
        let dense = try exportGLB(snapshot: input).data
        let reference = try XCTUnwrap(try importGLB(data: dense).snapshot.meshes.values.first)
        for bits in [8, 14, 15, 16, 20] {
            let options = GLBExportOptions(dracoBits: bits)
            let result = try exportGLB(snapshot: input, options: options)
            XCTAssertTrue(result.report.warnings.contains { $0.code == "GLB_DRACO_QUANTIZATION" })
            XCTAssertLessThan(result.data.count, dense.count)
            XCTAssertEqual(result.data, try exportGLB(snapshot: input, options: options).data)
            let (json, _) = try GLBImporter.parseGLBContainer(data: result.data)
            let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? Record)
            XCTAssertEqual(root["extensionsRequired"] as? [String], ["KHR_draco_mesh_compression"])
            let entries = try XCTUnwrap(root["accessors"] as? [Record])
            XCTAssertEqual(entries.filter { $0["bufferView"] == nil }.count, 3)
            let decoded = try XCTUnwrap(try importGLB(data: result.data).snapshot.meshes.values.first)
            XCTAssertEqual(decoded.faceCount, reference.faceCount)
            XCTAssertEqual(decoded.vertexCount, reference.vertexCount)
            XCTAssertEqual(decoded.cornerColors(), reference.cornerColors())
            XCTAssertEqual(decoded.uvCoordinates(layerID: 1), reference.uvCoordinates(layerID: 1))
            let tolerance = 0.5 / Double((1 << bits) - 1)
            for (a, b) in zip(reference.vertices, decoded.vertices) {
                XCTAssertEqual(a.position.x, b.position.x, accuracy: 2.5 * tolerance + 0.000001)
                XCTAssertEqual(a.position.y, b.position.y, accuracy: 2.5 * tolerance + 0.000001)
                XCTAssertEqual(a.position.z, b.position.z, accuracy: 2.5 * tolerance + 0.000001)
            }
            for (a, b) in zip(try XCTUnwrap(reference.uvCoordinates()), try XCTUnwrap(decoded.uvCoordinates())) {
                XCTAssertLessThanOrEqual(simd_abs(a - b).max(), Float(tolerance) + 0.000001)
            }
        }
        XCTAssertEqual(try exportGLB(snapshot: input).data, dense)
    }

    func testVarintConnectivityAndTruncation() throws {
        // 128² quad faces compact to exactly 2^16 face corners, the first
        // Draco variable-width index case. The glTF view must be UInt32.
        let source = scene(.plane(width: 4, depth: 3, segX: 128, segZ: 128))
        let output = try exportGLB(snapshot: source, options: .init(dracoBits: 16)).data
        let restored = try importGLB(data: output)
        XCTAssertEqual(restored.snapshot.meshes.values.first?.faceCount, 32768)
        let (json, bin) = try GLBImporter.parseGLBContainer(data: output)
        let root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? Record)
        let bytes = try XCTUnwrap(bin)
        let views = try XCTUnwrap(root["bufferViews"] as? [Record])
        let view = try XCTUnwrap(views.first)
        let start = try XCTUnwrap(view["byteOffset"] as? Int)
        let end = start + (try XCTUnwrap(view["byteLength"] as? Int))
        let bound = GLTFExchange.maxBytes
        XCTAssertThrowsError(try DracoMesh.decode(bytes: bytes, range: start..<end, points: 65536,
                                                   indexCount: 98304, indexSize: 4, budget: 1024))
        for length in [0, 10, 13, 16, end-start-1] {
            XCTAssertThrowsError(try DracoMesh.decode(bytes: bytes, range: start..<(start + length), points: 65536,
                                                       indexCount: 98304, indexSize: 4, budget: bound))
        }
    }

    func testPreflightScopeAndPrecision() throws {
        let input = scene(.plane(width: 10, depth: 0.001, segX: 2, segZ: 1))
        for bits in [-1, 7, 8, 21, Int.max] {
            XCTAssertTrue(ExchangeRegistry.preflight(.glb, snapshot: input, dracoBits: bits).isBlocked)
            XCTAssertThrowsError(try exportGLB(snapshot: input, options: .init(dracoBits: bits)))
        }
        XCTAssertFalse(ExchangeRegistry.preflight(.gltf, snapshot: input, dracoBits: 20).isBlocked)
        XCTAssertTrue(ExchangeRegistry.preflight(.obj, snapshot: input, dracoBits: 14).isBlocked)
        XCTAssertTrue(ExchangeRegistry.preflight(.glb, snapshot: .makeEmpty(), dracoBits: 14).isBlocked)
    }

    func testExternalBufferAuthorizationAndMutations() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appendingPathComponent("panel.gltf")
        let input = scene(.plane(width: 1, depth: 1, segX: 1, segZ: 1))
        try ExchangeRegistry.write(.gltf, snapshot: input, to: file, dracoBits: 14)
        XCTAssertThrowsError(try ExchangeRegistry.read(.gltf, from: file))
        let result = try ExchangeRegistry.read(.gltf, from: file, authorizedRoot: folder)
        XCTAssertEqual(result.snapshot.meshes.values.first?.faceCount, 2)
        let json = try Data(contentsOf: file)
        var root = try XCTUnwrap(try JSONSerialization.jsonObject(with: json) as? Record)
        let buffers = try XCTUnwrap(root["buffers"] as? [Record])
        let uri = try XCTUnwrap(buffers.first?["uri"] as? String)
        let binary = folder.appendingPathComponent(uri)
        let original = try Data(contentsOf: binary)
        let views = try XCTUnwrap(root["bufferViews"] as? [Record])
        let view = try XCTUnwrap(views.first)
        let start = try XCTUnwrap(view["byteOffset"] as? Int)
        let end = start + (try XCTUnwrap(view["byteLength"] as? Int))
        XCTAssertEqual(original[start..<(start+5)], Data("DRACO".utf8))
        // Version, Edgebreaker, count, direct-index range, first attribute id,
        // first symbol, nonfinite scalar span and invalid quantization.
        let corrupt: [(Int, UInt8)] = [(5, 3), (8, 1), (11, 255), (14, 4), (26, 9),
                                      (37, 1), (end-start-2, 255), (end-start-1, 255)]
        for (offset, value) in corrupt {
            var bad = original
            bad[start + offset] = value
            try bad.write(to: binary)
            XCTAssertThrowsError(try ExchangeRegistry.read(.gltf, from: file, authorizedRoot: folder), "Offset \(offset)")
        }
        try original.write(to: binary)
        var accessors = try XCTUnwrap(root["accessors"] as? [Record])
        accessors[0]["count"] = Int.max
        root["accessors"] = accessors
        try JSONSerialization.data(withJSONObject: root).write(to: file)
        XCTAssertThrowsError(try ExchangeRegistry.read(.gltf, from: file, authorizedRoot: folder))
    }
}
