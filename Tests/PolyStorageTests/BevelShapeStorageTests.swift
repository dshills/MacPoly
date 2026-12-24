import PolyCore
import PolyStorage
import XCTest

final class BevelShapeStorageTests: XCTestCase {
    private func write(_ kind: ModifierKind) throws -> (url: URL, manifest: PackageManifest, scene: DocumentSnapshot, host: ObjectID) {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let scene = try DocumentReducer.apply(command: .addModifier(objectID: host, modifier: ModifierSpec(kind: kind)), to: start, selection: .init()).get().snapshot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: scene, to: url).manifest, scene, host)
    }

    func testChoicesSurviveSaveAndReopenBehindTheirFeature() throws {
        let shaped: [ModifierKind] = [
            .bevel(width: 0.1, segments: 4, filter: .sharp, angleDegrees: 45, shape: .init(points: true, profile: 0.7, corner: .flat)),
            .bevel(width: 0.1, segments: 4, filter: .all, angleDegrees: 30, shape: .init(corner: .point)),
            .bevel(width: 0.1, segments: 20, filter: .all, angleDegrees: 30, shape: .earlier),
            .bevel(width: 0.1, segments: 4, filter: .all, angleDegrees: 30)
        ]
        for kind in shaped {
            let made = try write(kind)
            XCTAssertTrue(made.manifest.requiredFeatures.contains("modeling-tools.v1"))
            XCTAssertEqual(made.manifest.minimumReaderVersion, "1.17.0")
            let opened = try PackageReader().read(at: made.url).snapshot
            XCTAssertFalse(opened.isReadOnly)
            XCTAssertEqual(opened.objects[made.host]?.kind.meshData?.modifiers.map(\.kind), [kind])
            XCTAssertEqual(opened.semanticHash(), made.scene.semanticHash())
        }
    }

    func testPlainBevelsAreWrittenAsBefore() throws {
        let made = try write(.bevel(width: 0.05, segments: 3, filter: .angle, angleDegrees: 30, shape: .earlier))
        XCTAssertFalse(made.manifest.requiredFeatures.contains("modeling-tools.v1"))
        XCTAssertNotEqual(made.manifest.minimumReaderVersion, "1.17.0")
        let text = String(decoding: try PackageCodec.encodeScene(from: made.scene), as: UTF8.self)
        XCTAssertTrue(text.contains("angleDegrees"))
        XCTAssertEqual(try PackageReader().read(at: made.url).snapshot.objects[made.host]?.kind.meshData?.modifiers.map(\.kind), made.scene.objects[made.host]?.kind.meshData?.modifiers.map(\.kind))
        for word in ["\"shape\"", "\"profile\"", "\"corner\""] { XCTAssertFalse(text.contains(word), word) }
    }

    func testBevelWeightsSurviveAndPlainCreasesAreWrittenAsBefore() throws {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil }), key = try XCTUnwrap(start.objects[host]?.kind.meshData?.meshID)
        func saved(_ mesh: MeshHandle) throws -> (PackageManifest, MeshHandle) {
            var scene = start
            scene.meshes[key] = mesh
            let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
            addTeardownBlock { try? FileManager.default.removeItem(at: url) }
            let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
            return (manifest, try XCTUnwrap(try PackageReader().read(at: url).snapshot.meshes[key]))
        }
        let cube = try XCTUnwrap(start.meshes[key]), ids = cube.edges.map(\.id)
        let (plain, _) = try saved(cube.settingCreases(edgeIDs: [ids[0]], weights: [0.3]))
        XCTAssertTrue(plain.requiredFeatures.contains("weighted-creases.v1"))
        XCTAssertFalse(plain.requiredFeatures.contains("modeling-tools.v1"))
        let both = try cube.settingCreases(edgeIDs: [ids[0]], weights: [0.3]).settingBevelWeights(edgeIDs: [ids[0], ids[1]], weights: [0.6, 1])
        let (manifest, opened) = try saved(both)
        XCTAssertTrue(manifest.requiredFeatures.contains("modeling-tools.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        XCTAssertEqual(opened.edges.map(\.flags), both.edges.map(\.flags))
    }

    func testSmoothSurfacesStayEditableAfterSaving() throws {
        var scene = DocumentSnapshot.makeDefault()
        let object = SceneObject(name: "Hood", collectionID: scene.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        var surface = SurfaceSource(.torus)
        surface.points[3].weight = 1.0 / 3
        scene = try DocumentReducer.apply(command: .addGeometry(object: object, source: .surface(surface)), to: scene, selection: .init()).get().snapshot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        let manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertTrue(manifest.requiredFeatures.contains("modeling-tools.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.geometrySources[try XCTUnwrap(object.kind.meshData?.meshID)], .surface(surface))
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
    }

    /// Other programs read the scene schema, which is written by hand.
    func testTheSceneSchemaKnowsSurfacesAndShapedBevels() throws {
        typealias Object = [String: Any]
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let schema = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: root.appendingPathComponent("Schemas/scene.schema.json"))) as? Object)
        let parts = try XCTUnwrap(schema["$defs"] as? Object)
        func fields(_ part: Any?) throws -> Object { try XCTUnwrap((part as? Object)?["properties"] as? Object) }
        func check(_ part: Any?, _ written: Any?) throws {
            let written = try XCTUnwrap(written as? Object), part = try XCTUnwrap(part as? Object)
            XCTAssertEqual(try Set(fields(part).keys), Set(written.keys))
            XCTAssertEqual(Set(try XCTUnwrap(part["required"] as? [String])), Set(written.keys))
        }
        let surface = try XCTUnwrap(JSONSerialization.jsonObject(with: JSONEncoder().encode(SurfaceSource(.torus))) as? Object)
        try check(parts["surfaceSource"], surface)
        try check(parts["surfaceAxis"], surface["u"])
        try check((try fields(parts["surfaceSource"])["points"] as? Object)?["items"], (surface["points"] as? [Any])?.first)

        let modifier = try XCTUnwrap(parts.values.lazy.compactMap { ($0 as? Object)?["properties"] as? Object }.first { $0["segments"] != nil && $0["filter"] != nil })
        XCTAssertEqual((modifier["segments"] as? Object)?["maximum"] as? Int, BevelShape.segmentRange.upperBound)
        XCTAssertEqual((modifier["filter"] as? Object)?["enum"] as? [String], BevelFilter.allCases.map(\.rawValue))
        try check(modifier["shape"], JSONSerialization.jsonObject(with: JSONEncoder().encode(BevelShape())))
        XCTAssertEqual((try fields(modifier["shape"])["corner"] as? Object)?["enum"] as? [String], MeshBevelCorner.allCases.map(\.rawValue))
    }
}
