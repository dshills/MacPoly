import PolyCore
@testable import PolyStorage
import XCTest

final class NodeGroupStorageTests: XCTestCase {
    private func temp() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        addTeardownBlock { try FileManager.default.removeItem(at: url) }
        return url
    }

    private func applied(_ command: DocumentCommand, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
    }

    private func edit(_ url: URL, _ file: String, _ change: (inout [String: Any]) -> Void) throws {
        let path = url.appending(path: file)
        var object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: path)) as? [String: Any])
        change(&object)
        try JSONSerialization.data(withJSONObject: object, options: [.sortedKeys]).write(to: path)
    }

    /// The Window of a building is kept, the building is deleted, and the project is saved and opened again.
    func testAGroupWithoutUsersSurvivesSaving() throws {
        var scene = DocumentSnapshot.makeDefault(name: "Street")
        let graph = GeometryStarter.building.graph(), window = try XCTUnwrap(graph.groups.first)
        let bank = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        scene = try applied(.setGeometryGraph(objectID: bank, graph: graph), to: scene)
        scene = try applied(AssetMark.set(AssetMark(target: .group(window.id), catalog: "Houses"), in: scene), to: scene)
        scene = try applied(.deleteObjects(objectIDs: [bank], keepChildren: false), to: scene)

        let url = try temp().appending(path: "Street.macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        for feature in ["geometry-group-assets.v1", "geometry-groups.v1", "asset-marks.v1"] { XCTAssertTrue(manifest.requiredFeatures.contains(feature), feature) }
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.nodeGroups, [window])
        XCTAssertEqual(opened.semanticHash(), scene.semanticHash())
        XCTAssertEqual(try AssetCatalog.assets(in: url).map(\.name), ["Window"])

        // It is used from there in another project.
        var room = DocumentSnapshot.makeDefault(name: "Room")
        let cube = try XCTUnwrap(room.objectOrder.first { room.objects[$0]?.kind.meshData != nil })
        let made = try AssetImport(.group(window.id), from: LibraryArchive.read(url), path: "Street.macpoly", method: .reuse, into: room, slot: .init(objectID: cube, index: 0))
        room = try applied(made.command, to: room)
        XCTAssertEqual(room.objects[cube]?.kind.meshData?.geometryGraph?.group(window.id), window)
    }

    func testProjectsWithoutAGroupInTheLibraryAreWrittenAsBefore() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        scene = try applied(.setGeometryGraph(objectID: cube, graph: GeometryStarter.building.graph()), to: scene)
        scene = try applied(AssetMark.set(AssetMark(target: .object(cube)), in: scene), to: scene)
        let url = try temp().appending(path: "Plain.macpoly"), manifest = try PackageWriter().write(snapshot: scene, to: url).manifest
        XCTAssertFalse(manifest.requiredFeatures.contains("geometry-group-assets.v1"))
        XCTAssertFalse(String(decoding: try Data(contentsOf: url.appending(path: "scene.json")), as: UTF8.self).contains("nodeGroups"))
    }

    /// How a version that does not know a feature answers. The installed MacPoly has the same reader version, so only the name can stop it.
    func testAnUnknownFeatureIsRefusedWithTheSameReaderVersion() throws {
        let url = try temp().appending(path: "Later.macpoly")
        _ = try PackageWriter().write(snapshot: .makeDefault(), to: url)
        try edit(url, "manifest.json") {
            $0["requiredFeatures"] = (($0["requiredFeatures"] as? [String] ?? []) + ["geometry-group-assets.v9"]).sorted()
            $0["minimumReaderVersion"] = "1.17.0"
        }
        XCTAssertThrowsError(try PackageReader().read(at: url)) { print("REFUSED WITH: \($0.localizedDescription)") }
    }

    func testTheLibrarySkipsOnlyTheKindsItDoesNotKnow() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objectOrder.first { scene.objects[$0]?.kind.meshData != nil })
        scene = try applied(AssetMark.set(AssetMark(target: .object(cube)), in: scene), to: scene)
        scene = try applied(AssetMark.set(AssetMark(target: .world), in: scene), to: scene)
        let url = try temp().appending(path: "Shop.macpoly")
        _ = try PackageWriter().write(snapshot: scene, to: url)
        func rename(_ kinds: Set<String>) throws {
            try edit(url, "scene.json") { scene in
                scene["assets"] = (scene["assets"] as? [[String: Any]])?.map { mark in
                    var mark = mark
                    if kinds.contains(mark["kind"] as? String ?? "") { mark["kind"] = "hologram" }
                    return mark
                }
            }
        }
        try rename(["world"])
        XCTAssertEqual(try AssetCatalog.assets(in: url).map(\.target), [.object(cube)])
        try rename(["object"])
        XCTAssertEqual(try AssetCatalog.assets(in: url).count, 0)
        // Opening the project still refuses what saving would lose.
        XCTAssertThrowsError(try PackageReader().read(at: url))
    }
}
