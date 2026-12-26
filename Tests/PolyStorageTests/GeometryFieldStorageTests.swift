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

extension GeometryFieldStorageTests {
    func testPrimitiveDepthKeepsOriginalDimensionAndReaderVersion() throws {
        let doc = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: doc)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        for version in [1, 2] {
            var graph = GeometryNodeGraph.makeScatterPreset(instanceKind: .primitiveGrid)
            graph.formatVersion = version
            graph.nodes[2].parameters["depth"] = .float(4.25)
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
            let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
            XCTAssertEqual(saved.manifest.minimumReaderVersion, version == 1 ? "1.0.0" : "1.4.0")
            let read = try PackageReader().read(at: url)
            XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
        }
    }

    func testGeometrySocketsRequireNewReaderOnlyWhenUsed() throws {
        let doc = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(doc.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: doc)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let base = GeometryNodeGraph.makeForestPreset()
        let point = try XCTUnwrap(base.nodes.first { $0.kind == .distributePointsOnFaces })
        var invalid = base
        for value in [NodeValue.float(-1), .float(.nan), .float(.leastNonzeroMagnitude), .bool(true)] {
            XCTAssertThrowsError(try invalid.editNode(point.id) { $0.parameters["distanceMin"] = value })
            XCTAssertEqual(invalid, base)
        }
        for depth in [-1, Int.max] {
            XCTAssertThrowsError(try invalid.insertRealization(depth: depth))
            XCTAssertEqual(invalid, base)
        }
        for (spacing, depth) in [(0.0, nil as Int?), (0.2, nil), (0, 0), (0.3, 1)] {
            var graph = base
            try graph.editNode(point.id) { $0.parameters["distanceMin"] = .float(spacing) }
            try graph.insertRealization(depth: depth)
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
            let hash = history.currentSnapshot.semanticHash()
            _ = try history.undo().get()
            XCTAssertNotEqual(hash, history.currentSnapshot.semanticHash())
            _ = try history.redo().get()
            let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
            let feature = spacing > 0 || depth != nil
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("geometry-sockets.v1"), feature)
            XCTAssertEqual(saved.manifest.minimumReaderVersion, feature ? "1.12.0" : "1.4.0")
            let read = try PackageReader().read(at: url)
            XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
            XCTAssertEqual(read.snapshot.semanticHash(), hash)
            XCTAssertFalse(read.snapshot.isReadOnly)
        }
    }
}

extension GeometryFieldStorageTests {
    func testCurveSamplingReaderAndRoundTrip() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        for kind in [GeometryNodeKind.resampleCurve, .curveToPoints] {
            for mode in ["length", "blenderLength", "evaluated"] {
                let history = TransactionHistory(initialSnapshot: scene)
                var graph = GeometryStarter.vine.graph(path: .line)
                let index = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == kind })
                graph.nodes[index].parameters["mode"] = .string(mode)
                XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
                let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
                XCTAssertEqual(saved.manifest.requiredFeatures.contains("curve-sampling.v1"),mode != "length")
                let read = try PackageReader().read(at: url)
                XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph,graph)
            }
        }
    }

    func testPointTransformMarkerAndRoundTrip() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: scene)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        var graph = GeometryNodeGraph.makeForestPreset()
        let index = try XCTUnwrap(graph.nodes.firstIndex { $0.kind == .instanceOnPoints })
        for key in ["axes", "rotation", "scale"] {
            let value: NodeValue = key == "scale" ? .float(1) : .vec3(.one)
            graph.nodes[index].fields = .init(nodes: [.init("amount", .constant, value: value)], outputs: [key: "amount"])
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
            let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("point-transforms.v1"), key != "scale")
            let read = try PackageReader().read(at: url)
            XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
        }
    }

    func testPerCopyAxesRequireCapableReaderOnlyWhenUsed() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: scene)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        let stepped = try XCTUnwrap(GeometryNodeKind.scaleInstances.fieldStarters.first { $0.title == "Stepped Heights" })
        let alternate = try XCTUnwrap(GeometryNodeKind.translateInstances.fieldStarters.first { $0.title == "Alternate Local Space" })
        for node in [
            GeometryNode(name: "Rise", kind: .scaleInstances, fields: stepped.program),
            GeometryNode(name: "Move", kind: .translateInstances, fields: alternate.program),
            GeometryNode(name: "Move", kind: .translateInstances, parameters: ["local": .bool(false)]),
            GeometryNode(name: "Rise", kind: .scaleInstances)
        ] {
            var graph = GeometryNodeGraph.makeForestPreset()
            let output = try XCTUnwrap(graph.nodes.first { $0.kind == .groupOutput })
            let index = try XCTUnwrap(graph.links.firstIndex { $0.toNodeID == output.id })
            let old = graph.links.remove(at: index)
            graph.nodes.append(node)
            graph.links.append(.init(fromNodeID: old.fromNodeID, fromSocket: old.fromSocket, toNodeID: node.id, toSocket: "Geometry"))
            graph.links.append(.init(fromNodeID: node.id, fromSocket: "Geometry", toNodeID: output.id, toSocket: "Geometry"))
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
            let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("instance-axes.v1"), node.fields == stepped.program)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("instance-space.v1"), node.fields == alternate.program)
            let read = try PackageReader().read(at: url)
            XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
        }
    }

    func testRealizationFieldsRequireCapableReaderOnlyWhenPresent() throws {
        let scene = DocumentSnapshot.makeDefault()
        let object = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let history = TransactionHistory(initialSnapshot: scene)
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at: url) }
        for enabled in [true, false] {
            var graph = GeometryNodeGraph.makeForestPreset()
            let starter = try XCTUnwrap(GeometryNodeKind.realizeInstances.fieldStarters.first?.program)
            try graph.insertRealization(fields: enabled ? starter : nil)
            XCTAssertTrue(history.commit(command: .setGeometryGraph(objectID: object.id, graph: graph)).isCommitted)
            let saved = try PackageWriter().write(snapshot: history.currentSnapshot, to: url)
            XCTAssertEqual(saved.manifest.requiredFeatures.contains("realization-fields.v1"), enabled)
            XCTAssertEqual(saved.manifest.minimumReaderVersion, enabled ? "1.17.0" : "1.4.0")
            let read = try PackageReader().read(at: url)
            XCTAssertEqual(read.snapshot.objects[object.id]?.kind.meshData?.geometryGraph, graph)
            XCTAssertFalse(read.snapshot.isReadOnly)
        }
    }
}
