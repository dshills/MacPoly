import XCTest
import PolyCore
import PolyStorage

final class GeometryScenePackageTests: XCTestCase {
    private func scene(_ graph: (ObjectID) -> GeometryNodeGraph) throws -> (DocumentSnapshot, host: ObjectID, other: ObjectID) {
        let start = DocumentSnapshot.makeDefault()
        let host = try XCTUnwrap(start.objectOrder.first { start.objects[$0]?.kind.meshData != nil })
        let mesh = MeshHandle.cube(size: .one)
        let other = SceneObject(name: "Other", collectionID: start.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
        let made = try DocumentReducer.apply(command: .batch(commands: [
            .addObject(object: other, mesh: mesh), .setGeometryGraph(objectID: host, graph: graph(other.id))], label: "Set up"), to: start, selection: .init()).get().snapshot
        return (made, host, other.id)
    }

    private func write(_ scene: DocumentSnapshot) throws -> (URL, PackageManifest) {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        addTeardownBlock { try? FileManager.default.removeItem(at: url) }
        return (url, try PackageWriter().write(snapshot: scene, to: url).manifest)
    }

    func testNodesInputsAndValuesSurviveSaveAndReopen() throws {
        for starter in GeometryStarter.allCases {
            let made = try scene { other in
                var graph = starter.graph(path: .line, avoiding: other)
                if graph.inputs.contains(where: { $0.id == "seed" }) { graph.inputValues["seed"] = .int(99) }
                return graph
            }
            let (url, manifest) = try write(made.0)
            XCTAssertTrue(manifest.requiredFeatures.contains("geometry-scene.v1"))
            XCTAssertEqual(manifest.minimumReaderVersion, starter == .building || starter == .radial ? "1.17.0" : "1.14.0", starter.rawValue)
            if starter == .vine {
                XCTAssertFalse(manifest.requiredFeatures.contains("instance-axes.v1"))
                let graph = try XCTUnwrap(made.0.objects[made.host]?.kind.meshData?.geometryGraph)
                let turn = try XCTUnwrap(graph.nodes.first { $0.kind == .rotateInstances })
                XCTAssertNil(turn.parameters["pivot"])
                XCTAssertEqual(turn.parameters["local"], .bool(true))
            }
            let opened = try PackageReader().read(at: url).snapshot
            XCTAssertFalse(opened.isReadOnly)
            XCTAssertEqual(opened.objects[made.host]?.kind.meshData?.geometryGraph, made.0.objects[made.host]?.kind.meshData?.geometryGraph)
            XCTAssertEqual(opened.semanticHash(), made.0.semanticHash())
        }
    }

    func testEveryNodeKindSurvives() throws {
        let made = try scene { _ in
            let out = GeometryNode(name: "Out", kind: .groupOutput), into = GeometryNode(name: "In", kind: .groupInput)
            return GeometryNodeGraph(nodes: [into, out] + GeometryNodeKind.allCases.filter(\.needsSceneGraph).map { .fresh($0) },
                                     links: [NodeLink(fromNodeID: into.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")], formatVersion: 2)
        }
        let opened = try PackageReader().read(at: write(made.0).0).snapshot
        XCTAssertEqual(opened.objects[made.host]?.kind.meshData?.geometryGraph, made.0.objects[made.host]?.kind.meshData?.geometryGraph)
    }

    func testEarlierGraphsKeepTheirStoredFormAndReader() throws {
        for graph in [GeometryNodeGraph.makeScatterPreset(), .makeForestPreset(seed: 1, count: 8, coverage: 1, density: 1)] {
            let (url, manifest) = try write(scene { _ in graph }.0)
            XCTAssertFalse(manifest.requiredFeatures.contains("geometry-scene.v1"))
            XCTAssertNotEqual(manifest.minimumReaderVersion, "1.14.0")
            let files = try XCTUnwrap(FileManager.default.enumerator(at: url, includingPropertiesForKeys: nil)).compactMap { $0 as? URL }
            let text = try files.filter { $0.pathExtension == "json" }.map { try String(contentsOf: $0, encoding: .utf8) }.joined()
            for word in ["\"inputValues\"", "geometry-scene", "\"targets\""] { XCTAssertFalse(text.contains(word), word) }
        }
    }

    func testLibraryCopiesFollowTheirOwnSource() throws {
        let made = try scene { GeometryStarter.scatterAvoiding.graph(avoiding: $0) }
        var shot = DocumentSnapshot.makeEmpty()
        for mode in [LibraryImport.link, .append] {
            let plan = try LibraryService.prepare(mode, source: made.0, path: "Stones.macpoly", destination: shot)
            shot = try DocumentReducer.apply(command: plan.command(), to: shot, selection: .init()).get().snapshot
        }
        let sources = shot.objects.values.compactMap { $0.kind.meshData?.geometryGraph?.referencedObjects }.filter { !$0.isEmpty }
        XCTAssertEqual(sources.count, 2)
        XCTAssertEqual(Set(sources).count, 2)
        for id in sources.joined() {
            XCTAssertNotNil(shot.objects[id])
            XCTAssertNotEqual(id, made.other)
        }
    }

    func testTheSchemaListsEveryNodeAndOperation() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let text = try String(contentsOf: root.appendingPathComponent("Schemas/scene.schema.json"), encoding: .utf8)
        for name in GeometryNodeKind.allCases.map(\.rawValue) + GeometryFieldOperation.allCases.map(\.rawValue) {
            XCTAssertTrue(text.contains("\"\(name)\""), name)
        }
    }
}
