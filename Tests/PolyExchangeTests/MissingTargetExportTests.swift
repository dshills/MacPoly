import PolyCore
import PolyEvaluation
@testable import PolyExchange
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

    /// A moving camera that looked at the deleted object, in the formats that carry a lens over time.
    func testAMovingCameraWithoutItsTargetExports() throws {
        var doc = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(doc.objects.values.first { $0.kind.cameraData != nil }?.id)
        let second = TimeClock.secondsToTicks(1)
        var clip = AnimationClip(name: "Take", fps: 24, startFrame: 0, endFrame: 24)
        clip.tracks = [.init(target: .objectTranslation(camera), keyframes: [.init(tick: 0, value: .vec3([1, 2, 3]), interpolation: .linear),
                                                                             .init(tick: second, value: .vec3([4, 2, 3]), interpolation: .linear)])]
        doc.clips = [clip.id: clip]
        doc.renderSettings.activeClipID = clip.id
        doc.objects[camera]?.name = "Shot"
        let free = doc
        doc.objects[camera]?.constraints = [.init(kind: .trackTo(targetObjectID: ObjectID(), trackAxis: .negZ, upAxis: .y))]
        for format in [ExchangeFormat.fbx, .abc, .usda, .glb] {
            let report = ExchangeRegistry.preflight(format, snapshot: doc)
            XCTAssertFalse(report.isBlocked, "\(format) \(report.errors.map(\.message))")
            XCTAssertEqual(report.warnings.count { $0.message.contains("‘Track To’ on ‘Shot’") }, 1, "\(format) \(report.warnings.map(\.message))")
        }
        // The camera moves in the file just as it does without the link.
        func places(_ scene: DocumentSnapshot) throws -> [SIMD4<Double>] {
            let back = try FBXImporter.importFBX(data: FBXExporter(scene, options: .init()).scene.encoded(), name: "Back").snapshot
            let id = try XCTUnwrap(back.objects.values.first { $0.kind.cameraData != nil }?.id)
            return try [0, 0.5, 1].flatMap { seconds -> [SIMD4<Double>] in
                let pose = AnimationEvaluator.evaluate(snapshot: back, clipID: back.renderSettings.activeClipID, tick: TimeClock.secondsToTicks(seconds))
                let world = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: back, pose: pose)[id])
                return [world.columns.0, world.columns.1, world.columns.2, world.columns.3]
            }
        }
        let moved = try places(doc)
        XCTAssertEqual(moved, try places(free))
        XCTAssertNotEqual(moved[3], moved[11])
    }
}
