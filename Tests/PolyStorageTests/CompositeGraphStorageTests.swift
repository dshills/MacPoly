import Foundation
import PolyCore
import PolyStorage
import XCTest

final class CompositeGraphStorageTests: XCTestCase {
    func testPackageAndRecoveryRestoreGraphAndLegacyGrade() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let package = folder.appendingPathComponent("Shot.macpoly")
        let canvas = CompositeCanvas(width: 120, height: 72)
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = .legacy(.studioDefault, canvas: canvas)
        let output = try PackageWriter().write(snapshot: doc, to: package)
        XCTAssertEqual(output.manifest.minimumReaderVersion, "1.9.0")
        XCTAssertTrue(output.manifest.requiredFeatures.contains("composite-graph.v1"))
        let first = try PackageReader().read(at: package).snapshot
        XCTAssertEqual(first.compositeGraph, doc.compositeGraph)
        XCTAssertFalse(first.isReadOnly)
        XCTAssertEqual(first.semanticHash(), doc.semanticHash())
        doc.compositeGraph = .shot(canvas: canvas)
        let mgr = RecoveryManager(baseDirectory: folder.appendingPathComponent("Recovery"))
        _ = try await mgr.writeCheckpoint(for: doc, isUntitled: true)
        let candidates = try await mgr.discoverRecoverableDocuments()
        let restored = try await mgr.openRecoveredCopy(from: XCTUnwrap(candidates.first)).snapshot
        XCTAssertEqual(restored.compositeGraph, doc.compositeGraph)
        doc.compositeGraph?.formatVersion = 100
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: package))
        XCTAssertEqual(try PackageReader().read(at: package).snapshot.compositeGraph, first.compositeGraph)
    }
}

extension CompositeGraphStorageTests {
    func testDenoiseReaderIncludesIsolatedGuideReadersAndGroupMembers() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let canvas = CompositeCanvas(width: 64, height: 64)
        let plain = CompositeNode(.solid(.one))
        var graphs: [CompositeGraph] = [.denoising(canvas: canvas), .denoising(canvas: canvas, guidance: .both)]
        for socket in [CompositeSocket.normal, .albedo] {
            let isolated = CompositeNode(.input(.init("Render", pass: socket.rawValue, socket: socket)))
            graphs.append(.init(canvas: canvas, nodes: [plain, isolated], links: [],
                                outputs: [.init("Beauty", node: plain.id)]))
        }
        let group = CompositeNode(.group(name: "Filter", operations: [
            .denoise(radius: 1, strength: 0.5, guidance: .image)
        ]))
        graphs.append(.init(canvas: canvas, nodes: [plain, group], links: [plain.link(to: group)],
                            outputs: [.init("Beauty", node: group.id)]))
        for (index, graph) in graphs.enumerated() {
            let package = folder.appendingPathComponent("Graph-\(index).macpoly")
            var doc = DocumentSnapshot.makeDefault()
            doc.compositeGraph = graph
            let manifest = try PackageWriter().write(snapshot: doc, to: package).manifest
            XCTAssertEqual(manifest.minimumReaderVersion, "1.12.0")
            XCTAssertTrue(manifest.requiredFeatures.contains("composite-denoise.v1"))
            XCTAssertTrue(manifest.requiredFeatures.contains("composite-graph.v1"))
            let loaded = try PackageReader().read(at: package).snapshot
            XCTAssertEqual(loaded.compositeGraph, graph)
            XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
            XCTAssertFalse(loaded.isReadOnly)
        }
    }
}

extension CompositeGraphStorageTests {
    func testCanvasFeatureIsAskedForOnlyWhereItIsUsed() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let canvas = CompositeCanvas(width: 960, height: 540), old = CompositeGraph.denoising(canvas: canvas)
        var active = old, open = old, muted = old
        active.isActive = false
        open.links.removeAll()
        muted.muted = [old.outputs[0].node]
        var graphs = [(old, false), (active, true), (open, true), (muted, true)]
        graphs += try CompositeLook.allCases.map { (try $0.graph(canvas: canvas, options: .init(objects: [ObjectID()])), true) }
        for (index, (graph, isNew)) in graphs.enumerated() {
            let package = folder.appendingPathComponent("\(index).macpoly")
            var doc = DocumentSnapshot.makeDefault()
            doc.compositeGraph = graph
            let manifest = try PackageWriter().write(snapshot: doc, to: package).manifest
            XCTAssertEqual(manifest.requiredFeatures.contains("composite-canvas.v1"), isNew, "\(index)")
            XCTAssertEqual(manifest.minimumReaderVersion, isNew ? "1.17.0" : "1.12.0")
            let loaded = try PackageReader().read(at: package).snapshot
            XCTAssertEqual(loaded.compositeGraph, graph)
            XCTAssertEqual(loaded.semanticHash(), doc.semanticHash())
            XCTAssertFalse(loaded.isReadOnly)
        }
        var bad = active
        bad.muted = [NodeID()]
        var doc = DocumentSnapshot.makeDefault()
        doc.compositeGraph = bad
        XCTAssertThrowsError(try PackageWriter().write(snapshot: doc, to: folder.appendingPathComponent("Bad.macpoly")))
    }
}
