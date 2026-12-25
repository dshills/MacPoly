import XCTest
import simd
import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange

final class BoneRelationExchangeTests: XCTestCase {
    /// A tail on a curve whose tip looks at an object that moves, bound to a mesh.
    private func scene(stretch: Bool = false, scaled: Bool = false) throws -> (DocumentSnapshot, SkeletonResource, AnimationClip) {
        var doc = DocumentSnapshot.makeEmpty(name: "Tail")
        func add(_ name: String, _ kind: ObjectKind, _ place: Transform = .identity) -> ObjectID {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: place, kind: kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }
        var joints = [JointNode]()
        for i in 0..<5 {
            joints.append(JointNode(name: "Tail\(i)", parentJointID: joints.last?.id, restLocalTransform: Transform(translation: i == 0 ? .zero : [0, 0.4, 0]), boneLength: 0.4))
        }
        var rig = SkeletonResource(name: "Tail", joints: joints)
        rig.recomputeInverseBindMatrices()
        rig.rigAuthoring = RigAuthoring()
        rig.rigAuthoring?.connectedJoints = joints.dropFirst().map(\.id)
        let source = CurveSource(points: [CurvePoint([0, 0, 0], outgoing: [0, 0.6, 0]), CurvePoint([1, 1.2, 0.5], incoming: [0.2, 1.2, 0.5])], basis: .bezier)
        let plainDoc = doc
        let guide = SceneObject(name: "Path", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: MeshID())))
        doc = try DocumentReducer.apply(command: .addGeometry(object: guide, source: .curve(source)), to: doc, selection: .init()).get().snapshot
        let path = guide.id
        if scaled { doc = plainDoc }
        let aim = add("Aim", .empty)
        if !scaled {
            try rig.setRelations([
                .init(name: "Follow", jointID: joints[3].id, kind: .splineIK(curve: path, chainLength: 4, stretch: stretch, twistDegrees: 30)),
                .init(name: "Look", jointID: joints[4].id, kind: .dampedTrack(target: .object(aim), axis: .posY))])
        }
        doc.skeletons[rig.id] = rig
        let mesh = MeshHandle.cube(size: [0.3, 0.3, 0.3])
        doc.meshes[mesh.meshID] = mesh
        _ = add("Skin", .mesh(.init(meshID: mesh.meshID, materialSlots: [nil],
            skinBinding: .computeAutomaticWeights(mesh: mesh, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
        var clip = AnimationClip(name: "Wag", fps: 24, startFrame: 0, endFrame: 12)
        clip.tracks = [
            .init(target: .objectRotation(path), keyframes: [.init(tick: 0, value: .quat(.identity)), .init(tick: clip.tick(atFrame: 12), value: .quat(.init(axis: [0, 0, 1], angleDegrees: 60)))]),
            .init(target: .objectTranslation(aim), keyframes: [.init(tick: 0, value: .vec3([3, 0, 0])), .init(tick: clip.tick(atFrame: 12), value: .vec3([0, 3, 2]))])]
        if scaled { clip.tracks = [.init(target: .jointScale(rig.id, joints[0].id), keyframes: [.init(tick: 0, value: .vec3([1, 1, 1])), .init(tick: clip.tick(atFrame: 12), value: .vec3([1, 2, 1]))])] }
        doc.clips[clip.id] = clip
        doc.renderSettings.activeClipID = clip.id
        return (doc, rig, clip)
    }

    private func heads(_ doc: DocumentSnapshot, frame: Int) throws -> [String: SIMD3<Double>] {
        let clip = try XCTUnwrap(doc.clips.values.first), rig = try XCTUnwrap(doc.skeletons.values.first)
        let pose = AnimationEvaluator.evaluateWithDiagnostics(snapshot: doc, clipID: clip.id, frame: clip.startFrame + frame).pose
        let worlds = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: doc, pose: pose)
        let solved = try SkinningEvaluator.checkedSkeleton(rig, pose: pose, objectWorldMatrices: worlds, curves: doc.rigCurves)
        return Dictionary(uniqueKeysWithValues: solved.bones.map { ($0.name, $0.headWorld) })
    }

    private func assertSameMotion(_ a: DocumentSnapshot, _ b: DocumentSnapshot, line: UInt = #line) throws {
        for frame in [0, 3, 7, 12] {
            let x = try heads(a, frame: frame), y = try heads(b, frame: frame)
            for (name, place) in x { XCTAssertLessThan(simd_distance(place, try XCTUnwrap(y[name], name)), 2e-4, "\(name) at \(frame)", line: line) }
        }
        XCTAssertGreaterThan(simd_distance(try XCTUnwrap(heads(a, frame: 0)["Tail4"]), try XCTUnwrap(heads(a, frame: 12)["Tail4"])), 0.3)
    }

    func testGLBAndFBXCarryTheEvaluatedMotion() throws {
        for stretch in [false, true] {
            let (doc, _, _) = try scene(stretch: stretch), hash = doc.semanticHash()
            let report = GLBExporter.preflightGLBExport(snapshot: doc)
            XCTAssertFalse(report.isBlocked, "\(report.errors)")
            let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
            try assertSameMotion(doc, GLBImporter.importGLB(data: glb).snapshot)
            let fbx = try FBXExporter(doc, options: .init()).scene.encoded()
            try assertSameMotion(doc, FBXImporter.importFBX(data: fbx, name: "Tail").snapshot)
            XCTAssertEqual(doc.semanticHash(), hash)
        }
    }

    func testKeyedScaleReachesGLB() throws {
        let (doc, rig, _) = try scene(scaled: true)
        let report = GLBExporter.preflightGLBExport(snapshot: doc)
        let glb = try GLBExporter.exportGLB(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).data
        XCTAssertNotNil(glb.range(of: Data("\"path\":\"scale\"".utf8)))
        XCTAssertThrowsError(try BVHMotion.encode(doc, skeletonID: rig.id, clipID: XCTUnwrap(doc.clips.keys.first), coordinates: .init(up: .y, unit: .metres))) {
            XCTAssertTrue("\($0)".contains("scale"), "\($0)")
        }
    }

    func testBlendNamesEveryConstraintAndSavesTheMotion() throws {
        var (doc, rig, _) = try scene()
        // Blender files hold no MacPoly curves. The refusal and the constraint are both named.
        let blocked = BlendSavePlan(doc)
        XCTAssertTrue(blocked.report.isBlocked)
        XCTAssertTrue(blocked.report.losses.contains { $0.contains("Follow") }, "\(blocked.report.losses)")

        let path = try XCTUnwrap(doc.objects.values.first { $0.name == "Path" }).id, aim = try XCTUnwrap(doc.objects.values.first { $0.name == "Aim" }).id
        try rig.setRelations([
            .init(name: "Reach", jointID: rig.joints[1].id, kind: .stretchTo(target: .object(aim), keepVolume: false), influence: 0.4),
            .init(name: "Look", jointID: rig.joints[3].id, kind: .dampedTrack(target: .object(aim), axis: .posY)),
            .init(name: "Same", jointID: rig.joints[4].id, kind: .copyRotation(source: rig.joints[3].id, fromRest: true)),
            .init(name: "Stop", jointID: rig.joints[2].id, kind: .limitRotation(minDegrees: [-10, -10, -10], maxDegrees: [10, 10, 10]), enabled: false)])
        doc = try DocumentReducer.apply(command: .updateSkeleton(skeleton: rig), to: doc, selection: .init()).get().snapshot
        // Convert to Mesh is what the message asks for.
        doc = try DocumentReducer.apply(command: .convertGeometry(objectID: path, duplicate: false), to: doc, selection: .init()).get().snapshot
        let plan = BlendSavePlan(doc)
        XCTAssertFalse(plan.report.isBlocked, "\(plan.report.errors)")
        for name in ["Reach", "Look", "Same", "Stop"] { XCTAssertTrue(plan.report.losses.contains { $0.contains(name) }, name) }
        let copy = try BlendProject(source: URL(fileURLWithPath: "Tail.blend"), data: BlendWriter(plan: plan).encode()).convert(acceptLosses: true)
        XCTAssertNoThrow(try plan.verifyCharacters(source: doc, reopened: copy))
        try assertSameMotion(doc, copy)

        let (scaled, _, _) = try scene(scaled: true)
        let sized = BlendSavePlan(scaled)
        XCTAssertFalse(sized.report.isBlocked, "\(sized.report.errors)")
        try assertSameMotion(scaled, BlendProject(source: URL(fileURLWithPath: "Tail.blend"), data: BlendWriter(plan: sized).encode()).convert(acceptLosses: true))
    }

    func testBVHRefusesRigsThatFollowOtherThings() throws {
        let (doc, rig, clip) = try scene()
        XCTAssertThrowsError(try BVHMotion.encode(doc, skeletonID: rig.id, clipID: clip.id, coordinates: .init(up: .y, unit: .metres)))
    }

    /// Bones that follow other objects or bones arrive as plain motion of the bones.
    func testUSDCarriesTheMotion() throws {
        let (doc, _, _) = try scene()
        let report = USDExporter.preflightUSDExport(snapshot: doc)
        XCTAssertFalse(report.isBlocked, "\(report.errors)")
        try assertSameMotion(doc, USDImporter.importUSD(data: Data(USDExporter.exportUSDA(snapshot: doc, options: .init(approvedLosses: report.requiredLossCodes)).usdaString.utf8)).snapshot)
        let still = USDExporter.preflightUSDExport(snapshot: doc, options: .init(currentPoseFrame: 6))
        XCTAssertFalse(still.isBlocked, "\(still.errors)")
    }
}
