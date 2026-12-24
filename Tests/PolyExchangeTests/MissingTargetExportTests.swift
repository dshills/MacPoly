import PolyCore
import PolyEvaluation
import PolyExchange
import XCTest

/// One link to a deleted object must not stop an export, and the report must name it.
final class MissingTargetExportTests: XCTestCase {
    func testEveryFormatExportsAndSaysWhatIsMissing() throws {
        var doc = DocumentSnapshot.makeDefault()
        let box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let gone = ObjectID()
        doc.objects[box]?.constraints = [.init(kind: .trackTo(targetObjectID: gone, trackAxis: .negZ, upAxis: .y))]
        doc = try DocumentReducer.apply(command: .addModifier(objectID: box, modifier: ModifierSpec(kind: .surface(.shrinkwrap(.init(target: gone))))),
                                        to: doc, selection: .init()).get().snapshot
        var data = try XCTUnwrap(doc.objects[box]?.kind.meshData)
        data.modifiers.append(ModifierSpec(name: "Bridge", kind: .surface(.shape(.span(.init(from: gone, to: gone))))))
        doc.objects[box]?.kind = .mesh(data)
        let meshID = try XCTUnwrap(doc.objects[box]?.kind.meshData?.meshID)
        let graph = GeometryNodeGraph(nodes: [.init(name: "Read", kind: .objectInfo, parameters: ["object": .string(gone.uuidString)]),
                                              .init(name: "Out", kind: .groupOutput)])
        let reader = SceneObject(name: "Reader", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: meshID, geometryGraph: graph)))
        doc = try DocumentReducer.apply(command: .addObject(object: reader), to: doc, selection: .init()).get().snapshot
        let reports: [(String, ExchangeConversionReport)] = [
            ("GLB", GLBExporter.preflightGLBExport(snapshot: doc, options: .init())),
            ("USD", USDExporter.preflightUSDExport(snapshot: doc, options: .init())),
            ("OBJ", preflightOBJExport(snapshot: doc, options: .init())),
            ("STL", STLExchange.preflight(snapshot: doc)),
        ]
        for (name, report) in reports {
            XCTAssertFalse(report.isBlocked, "\(name) \(report.errors)")
            for link in ["‘Track To’", "‘Shrinkwrap’", "‘Bridge’", "‘Reader’"] {
                XCTAssertEqual(report.warnings.count { $0.message.contains(link) }, 1, "\(name) \(report.warnings.map(\.message))")
            }
        }
        let losses = Set(reports[0].1.losses.map(\.code))
        let result = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: losses))
        XCTAssertGreaterThan(result.data.count, 1000)
        XCTAssertEqual(STLExchange.analyze3DPrintReadiness(snapshot: doc).warnings.count { $0.contains("was deleted") || $0.contains("no longer in the scene") }, 4)
    }
}
