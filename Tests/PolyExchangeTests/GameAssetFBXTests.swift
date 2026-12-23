import Foundation
import PolyCore
import PolyEvaluation
import XCTest
import simd
@testable import PolyExchange

final class GameAssetFBXTests: XCTestCase {
    private func export(_ doc: DocumentSnapshot, _ convention: GameAssetConvention = .unreal, frame: Int? = nil, selection: Set<ObjectID>? = nil) -> FBXExporter {
        FBXExporter(doc, options: .init(selection: selection, frame: frame, convention: convention))
    }

    private func parent(_ name: String, _ scene: FBXScene) -> String? {
        scene.nodes.first { $0.name == name }?.parent.map { scene.nodes[$0].name }
    }

    func testEulerAnglesMatchTheReaderConvention() {
        var previous: SIMD3<Double>?
        for step in 0..<200 {
            let t = Double(step) * 0.17
            let q = Quatd(axis: simd_normalize([sin(t), cos(t * 0.7), 0.4]), angleRadians: t)
            let e = FBXScene.euler(q, near: previous) * .pi / 180
            let r = simd_quatd(angle: e.z, axis: [0, 0, 1]) * simd_quatd(angle: e.y, axis: [0, 1, 0]) * simd_quatd(angle: e.x, axis: [1, 0, 0])
            XCTAssertEqual(abs(r.real * q.w + simd_dot(r.imag, [q.x, q.y, q.z])), 1, accuracy: 1e-9)
            previous = e * 180 / .pi
        }
        // A steady turn about one axis never jumps back by a full circle.
        var angle = SIMD3<Double>.zero
        for step in 1...40 { angle = FBXScene.euler(Quatd(axis: [0, 1, 0], angleRadians: Double(step) * 0.3), near: angle) }
        XCTAssertEqual(angle, [0, 40 * 0.3 * 180 / .pi, 0], accuracy: 1e-6)
    }

    func testRigSkinShapesAndAnimation() throws {
        let arm = GameAssetFixtures.arm()
        let result = export(arm.doc), scene = result.scene
        XCTAssertFalse(result.report.isBlocked, "\(result.report.errors)")
        XCTAssertTrue(result.report.losses.isEmpty, "\(result.report.losses)")
        XCTAssertEqual(parent("Lower", scene), "Upper")
        XCTAssertEqual(parent("End", scene), "Lower")
        XCTAssertNil(parent("Upper", scene))
        let geometry = try XCTUnwrap(scene.geometries.first)
        XCTAssertEqual(geometry.shapes.map(\.name), ["Flex"])
        XCTAssertEqual(geometry.clusters.map { scene.nodes[$0.node].name }, ["Upper", "Lower"])
        var total = [Double](repeating: 0, count: geometry.points.count)
        for cluster in geometry.clusters { for (p, w) in zip(cluster.points, cluster.weights) { total[p] += w } }
        XCTAssertTrue(total.allSatisfy { abs($0 - 1) < 1e-6 })
        let clip = try XCTUnwrap(scene.clips.first)
        XCTAssertEqual(clip.times.count, 13)
        XCTAssertEqual(try XCTUnwrap(clip.times.last), 0.5, accuracy: 1e-9)
        XCTAssertEqual(clip.transforms.count, 1)
        let elbow = try XCTUnwrap(clip.transforms.first)
        XCTAssertEqual(scene.nodes[elbow.node].name, "Lower")
        XCTAssertEqual(elbow.values[6], [0, 0, 45], accuracy: 1e-6)
        XCTAssertEqual(elbow.values[12], [0, 0, 90], accuracy: 1e-6)
        XCTAssertEqual(clip.weights.first?.values.last ?? 0, 1, accuracy: 1e-9)
    }

    func testFrozenFrameBakesTheDeformation() throws {
        let arm = GameAssetFixtures.arm()
        let result = export(arm.doc, frame: 12)
        XCTAssertEqual(result.report.requiredLossCodes, [.animation])
        XCTAssertTrue(result.scene.clips.isEmpty)
        let geometry = try XCTUnwrap(result.scene.geometries.first)
        XCTAssertTrue(geometry.clusters.isEmpty && geometry.shapes.isEmpty)
        // The tip bent from (0,2,0) to (-1,1,0), so the arm reaches x = -1.
        XCTAssertEqual(geometry.points.map(\.x).min() ?? 0, -1, accuracy: 0.05)
    }

    func testDetailLevelsAndCollisionPerEngine() throws {
        let (doc, _) = GameAssetFixtures.prop()
        let unreal = export(doc)
        XCTAssertFalse(unreal.report.isBlocked, "\(unreal.report.errors)")
        let names = unreal.scene.nodes.map(\.name)
        XCTAssertEqual(names, ["Crate", "Crate_LOD0", "Crate_LOD1", "Crate_LOD2", "UBX_Crate_LOD0_00", "USP_Crate_LOD0_01",
                               "UCP_Crate_LOD0_02", "UCX_Crate_LOD0_03", "UCX_Crate_LOD0_04"])
        guard case .detailGroup(let thresholds) = unreal.scene.nodes[0].kind else { return XCTFail("Missing LOD group") }
        XCTAssertEqual(thresholds, [40, 10, 2], accuracy: 1e-9)
        XCTAssertEqual(parent("Crate_LOD2", unreal.scene), "Crate")
        XCTAssertNil(parent("UBX_Crate_LOD0_00", unreal.scene), "Unreal pairs collision with siblings only.")
        XCTAssertEqual(unreal.scene.nodes[4].transform.translation, [1, 2, 3])

        let unity = export(doc, .unity).scene
        XCTAssertTrue(unity.nodes.contains { $0.name == "Crate_LOD0_Collider_00" })
        if case .null = unity.nodes[0].kind {} else { XCTFail("Unity builds its LOD Group from a plain parent.") }

        let godot = export(doc, .godot)
        XCTAssertEqual(godot.scene.nodes.map(\.name), ["Crate", "Crate_00-convcolonly", "Crate_01-convcolonly", "Crate_02-convcolonly",
                                                       "Crate_03-convcolonly", "Crate_04-colonly"])
        XCTAssertEqual(godot.report.requiredLossCodes, [.hierarchy])
    }

    func testReimportSkipsStandIns() throws {
        let (doc, _) = GameAssetFixtures.prop()
        let ball = try FBXFixture.flattened(export(doc).scene.encoded())
        let source = try XCTUnwrap(export(doc).scene.geometries.first)
        XCTAssertEqual(ball.counts.count, source.triangles.count / 3)
        XCTAssertEqual(try FBXFixture.flattened(export(doc, .unity).scene.encoded()).counts.count, ball.counts.count)
        XCTAssertFalse(GameAssetNaming.standsIn("UCX_Rock_00", among: ["UCX_Rock_00"]), "Nothing to collide for.")
        XCTAssertFalse(GameAssetNaming.standsIn("Tree_LOD1", among: ["Tree_LOD1"]), "A lone level is an ordinary mesh.")
    }

    func testInstancesShareGeometryAndHierarchySurvives() throws {
        var doc = GameAssetFixtures.empty("Pair")
        let cube = MeshHandle.cube(size: [1, 1, 1])
        let first = GameAssetFixtures.add(cube, name: "A", to: &doc, transform: Transform(translation: [0, 1, 0], scale: [2, 1, 1]))
        GameAssetFixtures.add(cube, name: "B", to: &doc, transform: Transform(translation: [0, 0, 5]), parent: first)
        let result = export(doc)
        XCTAssertTrue(result.report.losses.isEmpty, "\(result.report.losses)")
        XCTAssertEqual(result.scene.geometries.count, 1)
        XCTAssertEqual(parent("B", result.scene), "A")
        let merged = try FBXFixture.flattened(result.scene.encoded())
        XCTAssertEqual(merged.points.map(\.z).max() ?? 0, 5.5, accuracy: 1e-9)
    }

    func testSelectionExportsOnlyTheTransformOfAnOuterParent() {
        var doc = GameAssetFixtures.empty("Nested")
        let base = GameAssetFixtures.add(.cube(), name: "Base", to: &doc, transform: Transform(translation: [5, 0, 0]))
        let lid = GameAssetFixtures.add(.cube(), name: "Lid", to: &doc, transform: Transform(translation: [0, 2, 0]), parent: base)
        let scene = export(doc, selection: [lid]).scene
        XCTAssertEqual(scene.nodes.map(\.name), ["Base", "Lid"])
        XCTAssertEqual(scene.geometries.map(\.name), ["Lid"])
        if case .null = scene.nodes[0].kind {} else { XCTFail("The parent mesh was not selected.") }
    }

    func testCamerasLightsAndMaterialsReportLosses() throws {
        var doc = GameAssetFixtures.empty("Losses")
        let paint = MaterialResource(name: "Paint", baseColorFactor: [0.8, 0.2, 0.1, 1])
        doc.materials[paint.id] = paint
        GameAssetFixtures.add(.cube(), name: "Box", to: &doc, slots: [paint.id])
        for (name, kind) in [("Bulb", ObjectKind.light(.init(kind: .point))), ("Shot", .camera(.init()))] {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, kind: kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
        }
        let result = export(doc)
        XCTAssertEqual(result.report.requiredLossCodes, [.lighting, .optics, .materials])
        XCTAssertEqual(result.scene.materials.map(\.name), ["Paint"])
        XCTAssertEqual(result.scene.nodes.first?.materials, [0])
    }

    func testWritesIndependentReaderFixtures() throws {
        let folder = try GameAssetFixtures.outputFolder()
        for convention in GameAssetConvention.supported(by: .fbx) {
            try export(GameAssetFixtures.prop().0, convention).scene.encoded().write(to: folder.appendingPathComponent("prop-\(convention.rawValue).fbx"))
        }
        try export(GameAssetFixtures.arm(levels: true).doc).scene.encoded().write(to: folder.appendingPathComponent("arm-unreal.fbx"))
        try export(GameAssetFixtures.arm(levels: true).doc, .godot).scene.encoded().write(to: folder.appendingPathComponent("arm-godot.fbx"))
        let motion = GameAssetFixtures.motion()
        try export(motion).scene.encoded().write(to: folder.appendingPathComponent("motion.fbx"))
        // What MacPoly itself draws. Blender must reach the same points from the file alone.
        var frames = [String: [String: [[Double]]]]()
        for frame in stride(from: 10, through: 34, by: 6) {
            let packet = SceneEvaluator().evaluate(snapshot: motion, clipID: motion.renderSettings.activeClipID, frame: frame, quality: .full)
            for instance in packet.instances {
                let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).displayMesh
                frames[String(frame - 10), default: [:]][instance.name] = withExtendedLifetime(mesh) {
                    mesh.vertices.map {
                        let p = instance.worldMatrix.transformPoint([Double($0.position.x), Double($0.position.y), Double($0.position.z)])
                        return [p.x, p.y, p.z]
                    }
                }
            }
        }
        try JSONEncoder().encode(frames).write(to: folder.appendingPathComponent("motion.json"))
        try export(try GameAssetFixtures.materials()).scene.encoded().write(to: folder.appendingPathComponent("paint.fbx"))
    }
}

private func XCTAssertEqual(_ a: SIMD3<Double>, _ b: SIMD3<Double>, accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThan(simd_distance(a, b), accuracy, "\(a) is not \(b)", file: file, line: line)
}

private func XCTAssertEqual(_ a: [Double], _ b: [Double], accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertEqual(a.count, b.count, file: file, line: line)
    for (x, y) in zip(a, b) { XCTAssertEqual(x, y, accuracy: accuracy, file: file, line: line) }
}
