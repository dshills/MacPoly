import Foundation
import PolyCore
import XCTest
@testable import PolyStorage

final class CADLinkStorageTests: XCTestCase {
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: root) }
        return root
    }

    private func linkedScene(shaped: Bool = false) throws -> DocumentSnapshot {
        let editable = UUID()
        let data = Data("""
        {"version":1,"linkID":"\(UUID())","revision":"\(UUID())","units":"mm","up":"Z",
         "parts":[{"id":"\(UUID())","name":"Plate","positions":[0,0,0,100,0,0,0,100,0],
         "indices":[0,1,2],"editable":false,
         "finish":{"color":[0.8,0.7,0.1],"metallic":0.25,"roughness":0.5,"opacity":1}},
         {"id":"\(editable)","name":"Grip","positions":[0,0,5,100,0,5,0,100,5],
         "indices":[0,1,2],"editable":true,"sculpt":{"axis":[0,0,1],"weights":[0,1,0],"limitMM":2,"basis":[0,0,0,0,0.5,0,0.25,0.25,0,0,0,0]},
         "finish":{"color":[0.1,0.5,0.8],"metallic":0.25,"roughness":0.5,"opacity":1}}],
         "frames":[{"time":0,"poses":[]},{"time":1,"poses":[{"id":"\(editable)","matrix":[1,0,0,0,0,1,0,0,0,0,1,0,0,0,30,1]}]}]}
        """.utf8)
        let link = try JSONDecoder().decode(CADLink.self, from: data)
        let empty = DocumentSnapshot.makeEmpty()
        let command = try empty.cadLinkCommand(link)
        let scene = try DocumentReducer.apply(command: command, to: empty, selection: .init()).get().snapshot
        let offset = try shaped ? scene.cadSculptCommand(id: editable, controlsMM: [1,-1,0,2])
                                : scene.cadSculptCommand(id: editable, amountMM: 1.5)
        return try DocumentReducer.apply(command: offset, to: scene, selection: .init()).get().snapshot
    }

    func testRequiredFeatureAndRoundTripWithoutSourceFile() throws {
        let url = try folder().appending(path: "Plate.macpoly")
        var scene = try linkedScene()
        let saved = try PackageWriter().write(snapshot: scene, to: url)
        XCTAssertTrue(saved.manifest.requiredFeatures.contains("cad-link.v1"))
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.17.0")
        let reopened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(reopened.isReadOnly)
        XCTAssertNotNil(reopened.cadBinding)
        XCTAssertEqual(reopened.cadBinding, scene.cadBinding)
        XCTAssertEqual(reopened.semanticHash(), scene.semanticHash())
        var manifest = saved.manifest
        manifest.requiredFeatures.removeAll { $0 == "cad-link.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest: manifest, snapshot: scene, limits: .default))

        XCTAssertEqual(try reopened.cadReturnData(), try scene.cadReturnData())
        let id = MeshID(try XCTUnwrap(scene.cadLink?.parts.first).id)
        scene.meshes[id] = .cube(id: id)
        XCTAssertThrowsError(try PackageWriter().write(snapshot: scene, to: url))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.semanticHash(), reopened.semanticHash())
    }

    func testInvalidBindingAndForwardCompatibility() throws {
        let bytes = try PackageCodec.encodeScene(from: linkedScene())
        var scene = try CanonicalJSONParser.parseObject(data: bytes, memberName: "scene.json")
        var binding = try XCTUnwrap(scene["cadBinding"]?.objectValue)
        var unknown = [String: Data]()
        binding["future"] = .bool(true)
        scene["cadBinding"] = .object(binding)
        let decoded = try PackageCodec.decodeScene(from: scene, unknownOptionalJSON: &unknown)
        XCTAssertFalse(decoded.losslessUnknowns)
        binding["amounts"] = .object([UUID().uuidString: .double(1)])
        scene["cadBinding"] = .object(binding)
        XCTAssertThrowsError(try PackageCodec.decodeScene(from: scene, unknownOptionalJSON: &unknown))
    }

    func testRecoveryPreservesBinding() async throws {
        let scene = try linkedScene(shaped: true)
        let manager = RecoveryManager(baseDirectory: try folder())
        _ = try await manager.writeCheckpoint(for: scene, isUntitled: true)
        let copies = try await manager.discoverRecoverableDocuments()
        let copy = try await manager.openRecoveredCopy(from: XCTUnwrap(copies.first))
        XCTAssertEqual(copy.snapshot.cadBinding, scene.cadBinding)
        XCTAssertNotNil(copy.snapshot.cadBinding)
        XCTAssertEqual(try copy.snapshot.cadReturnData(), try scene.cadReturnData())
    }
}
