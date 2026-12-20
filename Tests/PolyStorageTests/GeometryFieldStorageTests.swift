import Foundation
import XCTest
import PolyCore
@testable import PolyStorage

final class GeometryFieldStorageTests: XCTestCase {
    func testQ13ReadLegacyUpgradeAndProtectTypedFields() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: scene)
        var graph = GeometryNodeGraph.makeScatterPreset()
        XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let legacy = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
        XCTAssertEqual(legacy.manifest.minimumReaderVersion, "1.0.0")
        let read = try PackageReader().read(at: url)
        XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
        XCTAssertFalse(read.snapshot.isReadOnly)
        let edit = TransactionHistory(initialSnapshot: read.snapshot)
        graph.formatVersion = 2
        graph.nodes[1].fields = .scatter()
        graph.nodes[4].muted = true
        XCTAssertTrue(edit.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
        let hash = edit.currentSnapshot.semanticHash()
        _ = try edit.undo().get()
        XCTAssertEqual(edit.currentSnapshot.semanticHash(), read.snapshot.semanticHash())
        _ = try edit.redo().get()
        let saved = try PackageWriter().write(snapshot: edit.currentSnapshot, to: url)
        XCTAssertEqual(saved.manifest.minimumReaderVersion, "1.4.0")
        XCTAssertEqual(saved.manifest.requiredFeatures, ["geometry-fields.v2"])
        let reopened = try PackageReader().read(at: url)
        XCTAssertFalse(reopened.snapshot.isReadOnly)
        XCTAssertEqual(reopened.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
        XCTAssertEqual(reopened.snapshot.semanticHash(), hash)
        graph.nodes[1].fields?.sockets[1].value = .float(0.4)
        XCTAssertTrue(edit.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
        XCTAssertNotEqual(edit.currentSnapshot.semanticHash(), hash)
        graph.nodes[1].fields?.version = 99
        XCTAssertFalse(edit.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
        let data = try Data(contentsOf: url.appendingPathComponent("scene.json"))
        let string = String(decoding: data, as: UTF8.self)
        let unknown = string.replacingOccurrences(of: "\"coverage\",\"name\":", with: "\"coverage\",\"future\":true,\"name\":")
        XCTAssertNotEqual(string, unknown)
        var other: [String: Data] = [:]
        let decoded = try PackageCodec.decodeScene(from: CanonicalJSONParser.parseObject(data: Data(unknown.utf8)),
                                                   unknownOptionalJSON: &other)
        XCTAssertFalse(decoded.losslessUnknowns)
    }
}
