import Foundation
import PolyCore
@testable import PolyStorage
import XCTest

final class ShaderPassStorageTests: XCTestCase {
    private func fixture() throws -> (DocumentSnapshot,MaterialID,[ShaderAOV]) {
        var doc = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(doc.materials.keys.first)
        let group = MaterialGroup(id: "tones", name: "Tones", sockets: [], nodes: [
            .init("ink", .constant, value: .color([0.3,0.7,0.4,1]))
        ],output: "ink")
        let graph = MaterialProgram(nodes: [
            .init("tones",.group,key:"tones"),
            .init("gain",.constant,value:.float(0.5)),
            .init("out",.emission,inputs:["color":"tones","strength":"gain"])
        ], groups:[group], output:"out")
        doc.materials[id]?.shaderGraph = .init(program:graph)
        return (doc,id,[
            .init(name:"Chroma",kind:.color,source:.shaderNode,materialID:id,nodeID:"tones"),
            .init(name:"Weight",kind:.value,source:.shaderNode,materialID:id,nodeID:"gain"),
            .init(name:"Brush",kind:.value,source:.roughness)
        ])
    }

    func testGateRoundTripUndoAndMaterialDependency() throws {
        let (initial,id,outputs) = try fixture()
        let history = TransactionHistory(initialSnapshot: initial)
        XCTAssertTrue(history.commit(command:.setShaderAOVs(outputs)).isCommitted)
        let doc = history.currentSnapshot
        XCTAssertNotEqual(initial.semanticHash(),doc.semanticHash())
        XCTAssertEqual(try outputs[0].instructions(in:doc.materials).count,1)
        XCTAssertFalse(history.commit(command:.setShaderGraph(materialID:id,graph:nil)).isCommitted)
        XCTAssertFalse(history.commit(command:.deleteMaterial(materialID:id)).isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),initial.semanticHash())
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(),doc.semanticHash())
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at:url) }
        let saved = try PackageWriter().write(snapshot:doc,to:url)
        XCTAssertEqual(saved.manifest.requiredFeatures,["material-programs.v2","shader-aovs.v1"])
        XCTAssertEqual(saved.manifest.minimumReaderVersion,"1.12.0")
        let read = try PackageReader().read(at:url).snapshot
        XCTAssertFalse(read.isReadOnly)
        XCTAssertEqual(read.shaderAOVs,outputs)
        XCTAssertEqual(read.semanticHash(),doc.semanticHash())
        var damaged = saved.manifest
        damaged.requiredFeatures.removeAll { $0 == "shader-aovs.v1" }
        XCTAssertThrowsError(try PackageFeature.validate(manifest:damaged,snapshot:doc,limits:.default))
        XCTAssertTrue(history.commit(command:.setShaderAOVs([])).isCommitted)
        let legacy = try PackageWriter().write(snapshot:history.currentSnapshot,to:url)
        XCTAssertEqual(legacy.manifest.minimumReaderVersion,"1.5.0")
        XCTAssertEqual(try PackageReader().read(at:url).snapshot.semanticHash(),initial.semanticHash())
    }

    func testRejectsNamesTypesUnsupportedNodesAndOverBudgetExpansion() throws {
        var (doc,id,outputs) = try fixture()
        for name in ["", "combined", "Normal", "CRYPTOMATERIAL00", "extra.R", "Bad\nPass", String(repeating:"x",count:49)] {
            XCTAssertThrowsError(try ShaderAOV.validate([.init(name:name,kind:.color,source:.baseColor)],materials:doc.materials))
        }
        var conflict = outputs[0]
        conflict.name = "chroma"
        XCTAssertThrowsError(try ShaderAOV.validate(outputs+[conflict], materials:doc.materials))
        XCTAssertThrowsError(try ShaderAOV.validate((0..<5).map {
            .init(name:"Paint\($0)",kind:.color,source:.baseColor)
        }, materials:doc.materials))
        let invalid: [ShaderAOV] = [
            .init(name:"Test",kind:.value,source:.baseColor),
            .init(name:"Test",kind:.value,source:.shaderNode,nodeID:"gain"),
            .init(name:"Test",kind:.value,source:.shaderNode,materialID:id,nodeID:"out"),
            .init(name:"Test",kind:.value,source:.shaderNode,materialID:id,nodeID:"missing"),
            .init(name:"Test",kind:.color,source:.shaderNode,materialID:id,nodeID:"gain"),
            .init(name:"Test",kind:.color,source:.emission,materialID:MaterialID())
        ]
        for pass in invalid { XCTAssertThrowsError(try ShaderAOV.validate([pass],materials:doc.materials)) }
        var graph = try XCTUnwrap(doc.materials[id]?.shaderGraph?.program)
        graph.nodes.append(.init("v",.uv))
        graph.nodes.append(.init("raw",.noise,inputs:["vector":"v","scale":"gain"]))
        var previous = "gain"
        for index in 0...16 {
            let key = "node\(index)"
            graph.nodes.append(.init(key,.add,inputs:["a":"gain","b":previous]))
            previous = key
        }
        doc.materials[id]?.shaderGraph?.program = graph
        outputs[1].nodeID = "raw"
        XCTAssertThrowsError(try ShaderAOV.validate(outputs,materials:doc.materials))
        outputs[1].nodeID = previous
        XCTAssertThrowsError(try ShaderAOV.validate(outputs,materials:doc.materials))
        doc.shaderAOVs = outputs
        let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".macpoly")
        defer { try? FileManager.default.removeItem(at:file) }
        XCTAssertThrowsError(try PackageWriter().write(snapshot:doc,to:file))
    }
}
