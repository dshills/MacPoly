import Foundation
import PolyCore
import PolyStorage
import XCTest

final class ShapeKeyStorageTests: XCTestCase {
    private func scene(_ keys: [ShapeKey], _ controls: [FaceControl] = []) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Face")
        let mesh = MeshHandle.cube(size: [2, 2, 2])
        doc.meshes[mesh.meshID] = mesh
        var data = MeshObjectData(meshID: mesh.meshID, materialSlots: [nil])
        data.shapeKeys = keys
        data.faceControls = controls
        let object = SceneObject(name: "Head", collectionID: doc.rootCollectionID, kind: .mesh(data))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        return doc
    }
    private func file() -> URL { FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly") }

    func testPlainKeysNeedNoNewReader() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let doc = scene([ShapeKey(name: "Smile", weight: 0.5, vertexDeltas: [1: [0, 1, 0]])])
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertFalse(written.manifest.requiredFeatures.contains("shape-key-tools.v1"))
        // Nothing new is written, so the project keeps the bytes it always had.
        let text = try String(contentsOf: url.appendingPathComponent("scene.json"), encoding: .utf8)
        for word in ["\"minimum\"", "\"maximum\"", "\"muted\"", "\"solo\"", "\"basis\"", "\"area\"", "\"faceControls\"", "\"blinking\""] { XCTAssertFalse(text.contains(word), word) }
    }

    func testToolsPersistAndAskForTheNewReader() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let smile = ShapeKey(name: "Smile", weight: -0.5, vertexDeltas: [1: [0, 1, 0]], range: -1...2, isMuted: true)
        let grin = ShapeKey(name: "Grin", isSolo: true, basis: smile.id)
        let pad = FaceControl(name: "Mouth", position: [1, 2, 3], links: [.init(smile.id, .up, amount: 2), .init(grin.id, .left)], value: [-0.25, 0.5])
        let doc = scene([smile, grin], [pad])
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("shape-key-tools.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects, doc.objects)
        for only in [[ShapeKey(name: "A", range: 0...2)], [ShapeKey(name: "A", isMuted: true)], [ShapeKey(name: "A", isSolo: true)]] {
            XCTAssertEqual(try PackageWriter().write(snapshot: scene(only), to: url).manifest.minimumReaderVersion, "1.17.0")
        }
    }

    func testBlinkingPersistsAndAsksForTheNewReader() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let key = ShapeKey(name: "eyeBlinkLeft", vertexDeltas: [1: [0, 1, 0]])
        var doc = scene([key])
        let id = doc.objectOrder[0]
        doc = try DocumentReducer.apply(command: try doc.blinkingCommand(true, for: id), to: doc, selection: .init()).get().snapshot
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertEqual(written.manifest.minimumReaderVersion, "1.17.0")
        XCTAssertTrue(written.manifest.requiredFeatures.contains("blinking.v1"))
        let read = try PackageReader().read(at: url).snapshot
        XCTAssertEqual(read.objects, doc.objects)
        XCTAssertEqual(read.objects[id]?.kind.meshData?.blinking?.keys, [key.id])
        var broken = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        broken.blinking = Blinking(keys: [ShapeKeyID()])
        doc.objects[id]?.kind = .mesh(broken)
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: url))
    }

    func testTheAreaOfAKeyPersists() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        let group = VertexGroup(name: "Mouth", weights: VertexWeights([1: 1, 2: 0.25]))
        var doc = scene([ShapeKey(name: "Smile", vertexDeltas: [1: [0, 1, 0]], area: .init(group.id, inverted: true))])
        let id = doc.objectOrder[0]
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: url), "the group is missing")
        var data = try XCTUnwrap(doc.objects[id]?.kind.meshData)
        data.vertexGroups = [group]
        doc.objects[id]?.kind = .mesh(data)
        let written = try PackageWriter().write(snapshot: doc, to: url)
        XCTAssertTrue(written.manifest.requiredFeatures.contains("shape-key-tools.v1"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects, doc.objects)
    }

    func testBrokenKeysAreNotSaved() throws {
        let url = file()
        defer { try? FileManager.default.removeItem(at: url) }
        XCTAssertThrowsError(try PackageWriter().write(snapshot: scene([ShapeKey(name: "A", basis: ShapeKeyID())]), to: url))
        let lost = FaceControl(name: "Mouth", position: .zero, links: [.init(ShapeKeyID(), .up)])
        XCTAssertThrowsError(try PackageWriter().write(snapshot: scene([ShapeKey(name: "A")], [lost]), to: url))
    }

    func testTheManifestSchemaKnowsTheFeature() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Schemas/manifest.schema.json"), encoding: .utf8)
        XCTAssertTrue(text.contains("shape-key-tools.v1"))
        XCTAssertTrue(text.contains("blinking.v1"))
        XCTAssertTrue(text.contains("1.17.0"))
    }
}
