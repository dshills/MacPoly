import XCTest
import simd
import PolyCore
import PolyEvaluation
import PolyGeometry
@testable import PolyExchange

/// Sculpted detail follows the bones of its cage, on screen and in files.
final class RiggedSculptTests: XCTestCase {
    private typealias Arm = (doc: DocumentSnapshot, object: ObjectID, rig: SkeletonID, cage: MeshHandle, sculpt: MultiresSculpt)

    /// A box of two metres with a bone in each half. The upper one is bent by 90 degrees.
    private func arm(levels: Int = 3, bent: Bool = true, hiding hidden: Bool = false) throws -> Arm {
        let low = JointNode(name: "Low", restLocalTransform: Transform(translation: [0, -1, 0]), boneLength: 1)
        let high = JointNode(name: "High", parentJointID: low.id, restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 1)
        var rig = SkeletonResource(name: "Arm", joints: [low, high])
        rig.recomputeInverseBindMatrices()
        let cage = MeshHandle.cube(size: [0.5, 2, 0.5])
        let binding = MeshSkinBinding.computeAutomaticWeights(mesh: cage, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig)
        if bent { rig.poseOverrides[high.id] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 90)) }
        // Detail that is not on the smooth surface: every third point stands out, by less than the size of a quad.
        var sculpt = try MultiresSculpt(cage: cage, levels: levels)
        let bump = 1 + 0.12 / pow(2, Double(levels))
        let bumpy = sculpt.activeMesh.vertices.enumerated().map { $0.offset % 3 == 0 ? place($0.element) * bump : place($0.element) }
        sculpt = try sculpt.reshaped(to: sculpt.activeMesh.rebuildingWithPositions(bumpy).get(), cage: cage)
        if hidden { sculpt = try sculpt.settingFaceSet("Back", indices: Array(0..<UInt32(sculpt.activeMesh.faceCount / 4)), hidden: true, cage: cage) }
        var doc = DocumentSnapshot.makeEmpty(name: "Arm")
        let object = SceneObject(name: "Arm", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: cage.meshID, skinBinding: binding)))
        doc.objects[object.id] = object
        doc.objectOrder = [object.id]
        doc.collections[doc.rootCollectionID]?.objectIDs = [object.id]
        doc.meshes[cage.meshID] = cage
        doc.sculpts[cage.meshID] = sculpt
        doc.skeletons[rig.id] = rig
        return (doc, object.id, rig.id, cage, sculpt)
    }

    private func place(_ vertex: PGVertexRecord) -> SIMD3<Double> { SIMD3(pgVec3d: vertex.position) }

    /// The places of all points. The surface has to stay alive while they are read.
    private func places(_ mesh: MeshHandle) -> [SIMD3<Double>] { withExtendedLifetime(mesh) { mesh.vertices.map(place) } }

    private func only(_ packet: RenderPacket) throws -> MeshHandle {
        XCTAssertEqual(packet.instances.count, 1)
        return try XCTUnwrap(packet.meshes[packet.instances[0].contentKey]).meshHandle
    }

    private func shown(_ arm: Arm, _ quality: EvaluationQuality) throws -> MeshHandle {
        try only(SceneEvaluator().evaluate(snapshot: arm.doc, clipID: nil, frame: 0, quality: quality))
    }

    /// The rule must be the rule of the surface itself: places carried along land where subdividing puts them.
    func testTheRuleIsTheRuleOfTheSurface() throws {
        let box = MeshHandle.cube(size: [1, 2, 3]), sheet = try MultiresSculpt(cage: .plane(width: 2, depth: 2), levels: 2).activeMesh
        let creased = try box.settingCreases(edgeIDs: box.edges.prefix(7).map(\.id), weights: [1, 1, 0.5, 0.3, 1, 0.8, 0.2])
        let torn = try sheet.settingCreases(edgeIDs: sheet.edges.prefix(20).map(\.id), weights: (0..<20).map { Float($0 % 4) / 3 })
        for (name, cage) in [("box", box), ("sheet", sheet), ("creased box", creased), ("creased sheet", torn)] { for level in 1...4 {
            let sculpt = try MultiresSculpt(cage: cage, levels: level), rule = try XCTUnwrap(sculpt.levelRule(cage: cage), name)
            let points = sculpt.activeMesh.vertices
            XCTAssertEqual(rule.pointIDs, points.map(\.id))
            let carried = rule.carry(Dictionary(uniqueKeysWithValues: cage.vertices.map { ($0.id, place($0)) }))
            for point in points { XCTAssertLessThan(simd_distance(carried[point.id] ?? .zero, place(point)), 1e-12, "\(name) at level \(level)") }
        } }
    }

    func testEverySculptedPointFollowsTheBones() throws {
        for hidden in [false, true] { for quality in [EvaluationQuality.full, .interactive] {
            let still = try arm(bent: false, hiding: hidden), bent = try arm(hiding: hidden)
            let before = try places(shown(still, quality)), after = try places(shown(bent, quality))
            XCTAssertEqual(before.count, after.count)
            XCTAssertGreaterThan(before.count, 250)
            var moved = 0
            for (a, b) in zip(before, after) where a.y > 0.6 {
                moved += 1
                XCTAssertGreaterThan(simd_distance(a, b), 0.2, "A point at \(a) stayed behind")
            }
            XCTAssertGreaterThan(moved, 40)
        } }
    }

    /// The middle level of a sculpt bends too, and a sculpt without bones is left alone.
    func testLowerLevelsAndPlainSculpts() throws {
        var low = try arm()
        low.doc.sculpts[low.cage.meshID] = try low.sculpt.switching(to: 1, cage: low.cage)
        XCTAssertEqual(try shown(low, .full).vertexCount, 26)
        XCTAssertLessThan(try XCTUnwrap(places(shown(low, .full)).map(\.y).max()), 0.6)
        low.doc.sculpts[low.cage.meshID] = try low.sculpt.switching(to: 0, cage: low.cage)
        XCTAssertEqual(try shown(low, .full).vertexCount, 8)

        var plain = try arm()
        guard case .mesh(var data) = plain.doc.objects[plain.object]?.kind else { return XCTFail("No mesh") }
        data.skinBinding = nil
        plain.doc.objects[plain.object]?.kind = .mesh(data)
        XCTAssertFalse(plain.doc.hasRiggedSculpts)
        XCTAssertEqual(plain.doc.bakingRiggedSculpts().sculpts.count, 1)
        XCTAssertEqual(try shown(plain, .full).contentHashHex, plain.sculpt.surface.contentHashHex)
    }

    func testTheDocumentTakesARiggedSculpt() throws {
        let scene = try arm()
        XCTAssertNoThrow(try scene.doc.validateSculpts())
        var bare = scene.doc
        bare.sculpts = [:]
        let next = try DocumentReducer.apply(command: .setMultires(meshID: scene.cage.meshID, sculpt: scene.sculpt), to: bare, selection: .init()).get().snapshot
        XCTAssertTrue(next.hasRiggedSculpts)
    }

    /// Files get the fine surface with weights of its own. A posed picture of the file matches MacPoly.
    func testFilesCarryTheFineSurfaceAndItsWeights() throws {
        let scene = try arm(), want = try places(shown(scene, .full))
        let glb = try GLBExporter.exportGLB(snapshot: scene.doc, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene.doc).requiredLossCodes))
        XCTAssertEqual(glb.report.errors.map(\.message), [])
        let fbx = FBXExporter(scene.doc, options: .init(selection: nil, frame: nil, convention: .unreal))
        XCTAssertEqual(fbx.report.errors.map(\.message), [])
        let clusters = fbx.scene.geometries.flatMap(\.clusters)
        XCTAssertEqual(clusters.count, 2)

        let back = try GLBImporter.importGLB(data: glb.data).snapshot
        let data = try XCTUnwrap(back.objects.values.compactMap(\.kind.meshData).first), mesh = try XCTUnwrap(back.meshes[data.meshID])
        XCTAssertEqual(data.skinBinding?.vertexWeights.count, mesh.vertexCount)
        XCTAssertGreaterThanOrEqual(mesh.vertexCount, want.count)
        var posed = back
        for (id, var rig) in posed.skeletons {
            for (i, joint) in rig.joints.enumerated() where joint.name == "High" {
                rig.poseOverrides[rig.joints[i].id] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 90))
            }
            posed.skeletons[id] = rig
        }
        let got = try places(only(SceneEvaluator().evaluate(snapshot: posed, clipID: nil, frame: 0, quality: .full)))
        for point in got { XCTAssertLessThan(try XCTUnwrap(want.map { simd_distance($0, point) }.min()), 1e-4) }
    }

    /// A shape on the cage moves the sculpted detail on screen, also with hidden faces, and arrives with it in a file.
    func testSculptedPointsFollowShapesOnScreenAndInFiles() throws {
        func raised(_ weight: Double, hiding hidden: Bool = false) throws -> Arm {
            var scene = try arm(bent: false, hiding: hidden)
            guard case .mesh(var data) = scene.doc.objects[scene.object]?.kind else { throw PolyCoreError.invalidOperation("No mesh") }
            data.skinBinding = nil
            data.shapeKeys = [ShapeKey(name: "Rise", weight: weight, vertexDeltas: Dictionary(uniqueKeysWithValues: scene.cage.vertices.map { ($0.id, SIMD3(0, 1 + 0.5 * place($0).x, 0)) }))]
            scene.doc.objects[scene.object]?.kind = .mesh(data)
            scene.doc.skeletons = [:]
            return scene
        }
        for hidden in [false, true] { for quality in [EvaluationQuality.full, .interactive] {
            let still = try places(shown(raised(0, hiding: hidden), quality)), moved = try places(shown(raised(1, hiding: hidden), quality))
            XCTAssertEqual(still.count, moved.count)
            XCTAssertGreaterThan(still.count, 250)
            for (a, b) in zip(still, moved) { XCTAssertGreaterThan(b.y - a.y, 0.85, "A point at \(a) stayed behind") }
        } }
        let scene = try raised(1), want = try places(shown(scene, .full))
        XCTAssertNoThrow(try scene.doc.validateSculpts())
        let glb = try GLBExporter.exportGLB(snapshot: scene.doc, options: .init(approvedLosses: GLBExporter.preflightGLBExport(snapshot: scene.doc).requiredLossCodes))
        XCTAssertEqual(glb.report.errors.map(\.message), [])
        let back = try GLBImporter.importGLB(data: glb.data).snapshot
        XCTAssertEqual(back.objects.values.compactMap(\.kind.meshData).flatMap(\.shapeKeys).map(\.name), ["Rise"])
        let got = try places(only(SceneEvaluator().evaluate(snapshot: back, clipID: nil, frame: 0, quality: .full)))
        XCTAssertGreaterThanOrEqual(got.count, want.count)
        for point in got { XCTAssertLessThan(try XCTUnwrap(want.map { simd_distance($0, point) }.min()), 1e-4) }
        XCTAssertEqual(FBXExporter(scene.doc, options: .init(selection: nil, frame: nil, convention: .unreal)).report.errors.map(\.message), [])
    }

    /// Without a clip nothing moves, and USD keeps no bones. It gets the fine surface in its bent pose, and the report says what stays behind.
    func testUSDGetsTheBentSurfaceAndSaysWhatItLeavesOut() throws {
        let scene = try arm(), report = USDExporter.preflightUSDExport(snapshot: scene.doc)
        XCTAssertFalse(report.isBlocked)
        let loss = try XCTUnwrap(report.losses.first { $0.message.contains("Skin weights") })
        XCTAssertEqual(loss.affectedEntities, ["Arm"])
        let text = try USDExporter.exportUSDA(snapshot: scene.doc, options: .init(approvedLosses: report.requiredLossCodes)).usdaString
        let list = try XCTUnwrap(text.range(of: "point3f[] points = [")), end = try XCTUnwrap(text[list.upperBound...].firstIndex(of: "]"))
        let numbers = text[list.upperBound..<end].split { "(), \n".contains($0) }.compactMap { Double($0) }, want = try places(shown(scene, .full))
        XCTAssertEqual(numbers.count % 3, 0)
        XCTAssertGreaterThanOrEqual(numbers.count / 3, want.count)
        for i in stride(from: 0, to: numbers.count, by: 3) {
            let point = SIMD3(numbers[i], numbers[i + 1], numbers[i + 2])
            XCTAssertLessThan(try XCTUnwrap(want.map { simd_distance($0, point) }.min()), 1e-4)
        }
    }

    /// A clip asks for the same weights in every frame, so only the first one may cost much.
    func testLaterFramesAreQuick() throws {
        var scene = try arm(levels: 6)
        let evaluator = SceneEvaluator(), clock = ContinuousClock()
        var times = [Duration]()
        for step in 0..<8 {
            var rig = try XCTUnwrap(scene.doc.skeletons[scene.rig])
            rig.poseOverrides[rig.joints[1].id] = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: Double(step) * 9))
            scene.doc.skeletons[scene.rig] = rig
            times.append(clock.measure { _ = evaluator.evaluate(snapshot: scene.doc, clipID: nil, frame: step, quality: .full) })
        }
        print("Rigged sculpt with \(scene.sculpt.activeMesh.vertexCount) points:", times)
        XCTAssertLessThan(times.dropFirst().min()!, .milliseconds(250))
    }
}
