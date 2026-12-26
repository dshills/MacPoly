import PolyCore
import PolyStorage
import XCTest

final class GeometryGroupStorageTests: XCTestCase {
    private func write(_ graph: GeometryNodeGraph) throws -> (URL, PackageManifest, ObjectID) {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let doc = try DocumentReducer.apply(command: .setGeometryGraph(objectID: host, graph: graph), to: start, selection: .init()).get().snapshot
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: doc, to: url).manifest, host)
    }

    func testAHeadingIsKeptAndNeedsTheNewerApp() throws {
        var graph = GeometryStarter.fence.graph(path: .line)
        graph.inputs[0].panel = "Size"
        let (url, manifest, id) = try write(graph)
        XCTAssertTrue(manifest.requiredFeatures.contains("geometry-groups.v1"))
        XCTAssertEqual(try PackageReader().read(at: url).snapshot.objects[id]?.kind.meshData?.geometryGraph, graph)
    }

    func testStoredValuesAndPartsAreKeptAndNeedTheNewerApp() throws {
        let graph = GeometryStarter.building.graph()
        let (url, manifest, id) = try write(graph)
        XCTAssertTrue(manifest.requiredFeatures.contains("geometry-values.v1"))
        XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
        let opened = try PackageReader().read(at: url).snapshot
        XCTAssertFalse(opened.isReadOnly)
        XCTAssertEqual(opened.objects[id]?.kind.meshData?.geometryGraph, graph)
        XCTAssertEqual(graph.nodes.first { $0.kind == .group }?.each?.settings.count, 5)
    }

    func testGroupsAndTheirValuesSurviveAndOtherGraphsStayAsTheyWere() throws {
        for starter in GeometryStarter.allCases where starter != .scatterAvoiding && starter != .building {
            let plain = starter.graph(path: .line)
            var graph = plain
            let host = NodeID()
            try graph.makeGroup(of: Set(plain.nodes.filter { $0.kind != .groupOutput && $0.kind != .groupInput }.map(\.id)), name: starter.title, as: host)
            // One group inside another, with a value of its own.
            try graph.makeGroup(of: [host], name: "Outer")
            let (url, manifest, id) = try write(graph)
            XCTAssertTrue(manifest.requiredFeatures.contains("geometry-groups.v1"))
            XCTAssertEqual(manifest.minimumReaderVersion, "1.17.0")
            let opened = try PackageReader().read(at: url).snapshot
            XCTAssertFalse(opened.isReadOnly)
            XCTAssertEqual(opened.objects[id]?.kind.meshData?.geometryGraph, graph)
            XCTAssertEqual(graph.groups.count, 2)

            let (old, before, _) = try write(plain)
            XCTAssertFalse(before.requiredFeatures.contains("geometry-groups.v1"))
            let files = try XCTUnwrap(FileManager.default.enumerator(at: old, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            let text = try files.filter { $0.pathExtension == "json" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
            for word in ["\"each\"", "geometry-values", "storeValue", "\"ports\"", "\"group\":", "geometry-groups", "\"panel\""] { XCTAssertFalse(text.contains(word), word) }
        }
    }
}
