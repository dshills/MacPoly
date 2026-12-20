import Foundation
import XCTest
import PolyCore
@testable import PolyExchange

final class ExchangeProfileTests: XCTestCase {
    private let approved = Set(ExchangeLossCode.allCases)

    func testLinkedAssetsRequireExplicitLossApprovalAcrossWriters() throws {
        let input = DocumentSnapshot.makeDefault()
        let shot = DocumentSnapshot.makeEmpty()
        let link = try LibraryService.prepare(.link, source: input, path: "Set.macpoly", destination: shot)
        let linked = try DocumentReducer.apply(command: link.command(), to: shot, selection: .init()).get().snapshot
        let root = try sandbox()
        for format in [ExchangeFormat.glb, .gltf, .usdz, .obj, .stl, .ply, .fbx] {
            let preview = ExchangeRegistry.preflight(format, snapshot: linked)
            XCTAssertTrue(preview.losses.contains { $0.affectedEntities.contains("Library links and local overrides") }, format.rawValue)
            XCTAssertTrue(preview.requiredLossCodes.contains(.hierarchy))
            let target = root.appendingPathComponent("Shot." + format.rawValue)
            XCTAssertThrowsError(try ExchangeRegistry.write(format, snapshot: linked, to: target,
                                                           approved: approved.subtracting([.hierarchy])))
            XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
        }
    }

    private func sandbox() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder
    }

    private func triangle(_ folder: URL, compressed: Bool, invalid: Bool = false) throws -> URL {
        var accessor: [String: Any] = ["type":"VEC3","componentType":5126, "count":3,
                                      "min":[0,0,0],"max":[1,1,0]]
        var root: [String: Any] = ["asset":["version":"2.0"], "scene":0, "scenes":[["nodes":[0]]],
            "nodes":[["mesh":0]], "meshes":[["primitives":[["attributes":["POSITION":0]]]]]]
        var bytes: Data
        if compressed {
            // EXT v0 encoder, 3 float3s (0,0,0), (1,0,0), (0,1,0).
            bytes = Data(base64Encoded:"oAAAATwAAAD//wE8AAAAfn0AAAEMAAAA/wEMAAAAfgAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA==")!
            let ext = "EXT_meshopt_compression"
            let desc: [String: Any] = ["buffer":0,"byteLength":bytes.count,"byteStride":12,
                                       "count":invalid ? Int.max : 3, "mode":"ATTRIBUTES","filter":"NONE"]
            root["extensionsUsed"] = [ext]
            root["extensionsRequired"] = [ext]
            root["bufferViews"] = [["buffer":1,"byteLength":36,"extensions":[ext:desc]]]
            root["buffers"] = [["uri":"triangle.bin","byteLength":bytes.count],
                               ["byteLength":36,"extensions":[ext:["fallback":true]]]]
            accessor["bufferView"] = 0
        } else {
            bytes = Data([1,invalid ? 1 : 2,0,0])
            bytes.append([Float](arrayLiteral: 1,0,0,0,1,0).withUnsafeBytes { Data($0) })
            root["bufferViews"] = [["buffer":0,"byteLength":2],["buffer":0,"byteOffset":4,"byteLength":24]]
            root["buffers"] = [["uri":"triangle.bin","byteLength":bytes.count]]
            accessor["sparse"] = ["count":2,"indices":["bufferView":0,"componentType":5121],"values":["bufferView":1]]
        }
        root["accessors"] = [accessor]
        try bytes.write(to: folder.appendingPathComponent("triangle.bin"))
        let file = folder.appendingPathComponent("triangle.gltf")
        try JSONSerialization.data(withJSONObject: root).write(to: file)
        return file
    }

    func testMeshoptimizerAndImplicitZeroSparse() throws {
        for compressed in [true,false] {
            let folder = try sandbox()
            let file = try triangle(folder, compressed: compressed)
            XCTAssertThrowsError(try GLTFExchange.read(from: file))
            let result = try GLTFExchange.read(from: file, authorizedRoot: folder)
            XCTAssertEqual(result.snapshot.meshes.count, 1)
            XCTAssertEqual(result.bounds.max, SIMD3(1,1,0))
            _ = try triangle(folder, compressed: compressed, invalid: true)
            XCTAssertThrowsError(try GLTFExchange.read(from: file, authorizedRoot: folder))
        }
    }

    func testRootRejectsLinksTraversalRemoteAndMissing() throws {
        let folder = try sandbox()
        let file = try triangle(folder, compressed: false)
        let root = try ExchangeRoot(folder)
        try FileManager.default.createSymbolicLink(at: folder.appendingPathComponent("link"), withDestinationURL: file)
        for name in ["link","%2e%2e/other.bin","file:///etc/hosts","https://example.com","missing.bin","/etc/hosts"] {
            XCTAssertThrowsError(try root.read(name, relativeTo: file))
        }
        XCTAssertThrowsError(try root.read("triangle.bin", relativeTo: file, maximumBytes: 1))
    }

    func testSidecarsAndAtomicCommit() throws {
        let folder = try sandbox()
        let scene = DocumentSnapshot.makeDefault()
        let file = folder.appendingPathComponent("model.gltf")
        _ = try GLTFExchange.write(scene, to: file, options: .init(approvedLosses: approved))
        let first = try Data(contentsOf: file)
        let list = try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted()
        XCTAssertThrowsError(try GLTFExchange.write(scene, to: file, options: .init(approvedLosses: approved)))
        XCTAssertEqual(try Data(contentsOf: file), first)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path).sorted(), list)
        let roundtrip = try GLTFExchange.read(from: file, authorizedRoot: folder)
        XCTAssertEqual(roundtrip.snapshot.meshes.count, scene.meshes.count)
        let obj = folder.appendingPathComponent("scene.obj")
        _ = try OBJExchange.exportWithMaterials(snapshot: scene, to: obj, options: .init(approvedLosses: approved))
        let loaded = try OBJMaterials.read(from: obj, authorizedRoot: folder)
        XCTAssertFalse(loaded.snapshot.meshes.isEmpty)
        XCTAssertFalse(loaded.snapshot.materials.isEmpty)
    }
}

extension ExchangeProfileTests {
    func testComposedStageVariantsAndCrate() throws {
        let folder = try sandbox()
        let scene = DocumentSnapshot.makeDefault()
        for ext in ["usda","usdc","usdz","usd"] {
            let url = folder.appendingPathComponent("Stage." + ext)
            _ = try USDLayerExchange.write(scene, to: url, options: .init(approvedLosses: approved))
            if ext == "usd" { XCTAssertThrowsError(try USDLayerExchange.read(from: url)) }
            let result = try USDLayerExchange.read(from: url, authorizedRoot: folder)
            XCTAssertEqual(result.importedMeshCount, scene.meshes.count, ext)
            if ext == "usdz" {
                var bytes = try Data(contentsOf: url)
                bytes[72] ^= 1
                XCTAssertThrowsError(try USDImporter.importUSDZ(data: bytes))
            }
        }
        let variants = [USDVariant(name: "A", snapshot: scene), USDVariant(name: "B", snapshot: scene)]
        let stage = folder.appendingPathComponent("Review.usda")
        let reports = try USDLayerExchange.writeVariants(variants, selected: "B", to: stage,
                                                         options: .init(approvedLosses: approved))
        XCTAssertEqual(reports.count, 2)
        let selected = try USDLayerExchange.read(from: stage, authorizedRoot: folder)
        XCTAssertEqual(selected.importedMeshCount, scene.meshes.count)
        XCTAssertThrowsError(try USDLayerExchange.writeVariants(variants, selected: "Bad", to: stage))
    }

    func testUSDLayersMustBeAcyclicAndLocal() throws {
        let folder = try sandbox(), file = folder.appendingPathComponent("stage.usda")
        for ref in ["stage.usda","missing.usda","../sibling.usda","https://example.com/Layer.usda"] {
            let stage = "#usda 1.0\n(\n    subLayers = [@\(ref)@]\n)\n"
            try Data(stage.utf8).write(to: file)
            XCTAssertThrowsError(try USDLayerExchange.read(from: file, authorizedRoot: folder))
        }
    }
}

extension ExchangeProfileTests {
    func testRegistryCoversEveryChannelAndRequiresExplicitLosses() throws {
        let profiles = ExchangeRegistry.profiles
        XCTAssertEqual(Set(profiles.map(\.id)).count, ExchangeFormat.allCases.count * 2)
        for profile in profiles {
            XCTAssertEqual(profile.capabilities.count, ExchangeCapability.allCases.count)
            XCTAssertFalse(profile.notes.isEmpty)
            XCTAssertTrue(try JSONDecoder().decode(ExchangeProfile.self, from: JSONEncoder().encode(profile)) == profile)
        }
        let folder = try sandbox(), scene = DocumentSnapshot.makeDefault()
        let output = folder.appendingPathComponent("Test.obj")
        let report = ExchangeRegistry.preflight(.obj, snapshot: scene, sidecars: true)
        XCTAssertFalse(report.isBlocked)
        XCTAssertFalse(report.requiredLossCodes.isEmpty)
        try Data("old".utf8).write(to: output)
        XCTAssertThrowsError(try ExchangeRegistry.write(.obj, snapshot: scene, to: output,
                                                        sidecars: true, overwrite: true)) { error in
            guard case ExchangeError.unapprovedLosses(let missing, _) = error else { return XCTFail(error.localizedDescription) }
            XCTAssertEqual(missing, report.requiredLossCodes)
        }
        XCTAssertEqual(try Data(contentsOf: output), Data("old".utf8))
        let actual = try ExchangeRegistry.write(.obj, snapshot: scene, to: output,
            approved: report.requiredLossCodes, sidecars: true, overwrite: true)
        XCTAssertEqual(actual.requiredLossCodes, report.requiredLossCodes)
        XCTAssertTrue(ExchangeRegistry.preflight(.glb, snapshot: scene, sidecars: true).isBlocked)
        XCTAssertTrue(ExchangeRegistry.preflight(.gltf, snapshot: scene, frame: Int.max).isBlocked)
    }
}
