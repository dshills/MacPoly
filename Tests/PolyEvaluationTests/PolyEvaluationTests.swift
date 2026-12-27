import XCTest
import simd
import PolyCore
@testable import PolyEvaluation

final class PolyEvaluationTests: XCTestCase {

    // MARK: - Q06: Dependency invalidation and reference replay

    func testQ06TenThousandSeededChangesMatchFullRebuild() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil })
        let meshID = try XCTUnwrap(cube.kind.meshData?.meshID)
        let camera = try XCTUnwrap(scene.renderSettings.activeCameraID)
        let root = SceneObject(name: "Parent", collectionID: scene.rootCollectionID, kind: .empty)
        let linked = SceneObject(name: "Linked", collectionID: scene.rootCollectionID, kind: cube.kind,
            constraints: [ObjectConstraint(influence: 0.5, kind: .copyLocation(
                targetObjectID: cube.id, useX: true, useY: true, useZ: true, offset: SIMD3(3, 0, 0)))])
        for object in [root, linked] {
            scene.objects[object.id] = object
            scene.objectOrder.insert(object.id, at: 0)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        }
        scene.objects[cube.id]?.parentID = root.id
        let history = TransactionHistory(initialSnapshot: scene, budgetBytes: 1 << 20)
        let evaluator = SceneEvaluator(maxCacheBytes: 1 << 20, mode: .differential)
        let cold = evaluator.evaluate(snapshot: scene)
        XCTAssertEqual(cold.stats.meshEvaluations, 1)
        XCTAssertTrue(cold.stats.replayDifferences.isEmpty)
        var seed: UInt64 = 0xC0DE_600D
        var edits = 0
        for index in 0..<10_000 {
            seed = 6364136223846793005 &* seed &+ 1442695040888963407
            let value = Double(seed >> 32) / Double(UInt32.max)
            let target = Transform(translation: SIMD3(value, value * 2, -value))
            let action = seed >> 60
            let command: DocumentCommand?
            switch action {
            case 0...2:
                let id = action == 0 ? cube.id : linked.id
                history.updateSelection(SelectionState(selectedObjectIDs: [id], activeObjectID: id))
                command = nil
            case 3...5:
                command = .setTransform(objectID: camera, transform: target)
            case 6...8:
                command = .setTransform(objectID: root.id, transform: target)
            case 9...11:
                command = .setTransform(objectID: cube.id, transform: target)
            case 12:
                let mesh = try XCTUnwrap(history.currentSnapshot.meshes[meshID])
                let edited = try mesh.applyTransform(Transform(translation: SIMD3(value - 0.5, 0, 0)).matrix).get().mesh
                command = .replaceMesh(meshID: meshID, newMesh: edited, label: "Move linked vertices")
                edits += 1
            case 13 where history.canUndo:
                _ = try history.undo().get()
                command = nil
            case 14 where history.canRedo:
                _ = try history.redo().get()
                command = nil
            default:
                let visible = try XCTUnwrap(history.currentSnapshot.objects[linked.id]?.viewportVisible)
                command = .setVisibility(objectIDs: [linked.id], viewportVisible: !visible)
            }
            if let command {
                guard history.commit(command: command).isCommitted else {
                    return XCTFail("Commit rejected at step \(index)")
                }
            }
            let packet = evaluator.evaluate(snapshot: history.currentSnapshot, selection: history.currentSelection,
                                            changes: command == nil ? nil : history.lastChanges)
            let stats = packet.stats
            guard !packet.hasBlockingErrors, stats.replayDifferences.isEmpty else {
                return XCTFail("Step \(index), seed \(seed): \(stats.replayDifferences) \(packet.diagnostics)")
            }
            if action <= 11 {
                XCTAssertEqual(stats.meshEvaluations, 0)
                XCTAssertEqual(stats.displayTriangulations, 0)
                XCTAssertEqual(stats.allocatedDisplayBytes, 0)
                let expected = action <= 2 ? 0 : action <= 5 ? 1 : action <= 8 ? 3 : 2
                XCTAssertEqual(stats.transformEvaluations, expected)
            } else if action == 12 {
                XCTAssertTrue(stats.changeDomains.contains(.positions))
                XCTAssertEqual(stats.changedObjects, 2)
                XCTAssertEqual(stats.changedVertexSpan, 8)
                XCTAssertEqual(stats.meshEvaluations, 1)
                XCTAssertEqual(stats.displayTriangulations, 1)
                XCTAssertEqual(stats.transformEvaluations, 0)
                XCTAssertEqual(stats.meshCacheHits, 1)
            }
        }
        XCTAssertGreaterThan(edits, 500)
    }

    func testQ06SameRevisionPreviewsPropagateTimeAndRecoverFromStaleCache() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let parent = SceneObject(name: "Orbit", collectionID: scene.rootCollectionID, kind: .empty,
            constraints: [ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 2,
                speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))])
        scene.objects[parent.id] = parent
        scene.objectOrder.append(parent.id)
        scene.objects[cube]?.parentID = parent.id
        let evaluator = SceneEvaluator(mode: .differential)
        let first = evaluator.evaluate(snapshot: scene, frame: 0)
        let later = evaluator.evaluate(snapshot: scene, frame: 24)
        XCTAssertEqual(later.stats.transformEvaluations, 2)
        XCTAssertTrue(later.stats.replayDifferences.isEmpty)
        scene.objects[cube]?.transform.translation.x = 3
        let preview = evaluator.evaluate(snapshot: scene, frame: 24)
        XCTAssertEqual(first.documentRevision, preview.documentRevision)
        XCTAssertTrue(preview.stats.replayDifferences.isEmpty)
        XCTAssertEqual(preview.stats.transformEvaluations, 1)
        XCTAssertEqual(evaluator.evaluate(snapshot: scene, frame: 24).stats.transformEvaluations, 0)

        let reference = SceneEvaluator(mode: .reference)
        let clean = reference.evaluate(snapshot: scene, frame: 24)
        XCTAssertEqual(reference.cacheSummary().estimatedCacheBytes, 0)
        XCTAssertEqual(clean.stats.transformCacheHits + clean.stats.meshCacheHits + clean.stats.displayCacheHits, 0)
        let recovered = evaluator.verify(later, against: clean)
        XCTAssertTrue(recovered.stats.replayDifferences.contains("pose"))
        XCTAssertEqual(recovered.worldMatrices, clean.worldMatrices)
        XCTAssertEqual(evaluator.cacheSummary().estimatedCacheBytes, 0)
        XCTAssertTrue(evaluator.evaluate(snapshot: scene, frame: 24).differences(from: clean).isEmpty)
    }

    func testQ06TriangleBudgetCannotBeBypassedByCacheHit() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[cube]?.kind.meshData)
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))]
        scene.objects[cube]?.kind = .mesh(data)
        let evaluator = SceneEvaluator(mode: .differential)
        for budget in [48, 47, 48, 1, 48] {
            let packet = evaluator.evaluate(snapshot: scene, quality: .full, maxTriangles: budget)
            XCTAssertEqual(packet.hasBlockingErrors, budget < 48)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty, "\(packet.stats.replayDifferences)")
        }
    }

    func testQ06SingleFlightAcrossConcurrentRequests() async throws {
        let scene = DocumentSnapshot.makeDefault()
        let evaluator = SceneEvaluator(maxConcurrentBranches: 2)
        let packets = await withTaskGroup(of: RenderPacket.self) { group in
            for frame in 0..<24 {
                group.addTask { evaluator.evaluate(snapshot: scene, frame: frame) }
            }
            var results = [RenderPacket]()
            for await packet in group { results.append(packet) }
            return results
        }
        XCTAssertEqual(Set(packets.map(\.packetSerial)).count, 24)
        XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.meshEvaluations }, 1)
        XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.displayTriangulations }, 1)
    }

    @MainActor
    func testQ06PreviewPublicationIsWindowScopedAndRejectsSupersededOrClosedJobs() async throws {
        let shared = SceneEvaluator(maxConcurrentBranches: 2)
        let a = ScenePreviewSession(evaluator: shared)
        let b = ScenePreviewSession(evaluator: shared)
        var first = DocumentSnapshot.makeDefault()
        let second = DocumentSnapshot.makeDefault()
        var published: [DocumentID: UInt64] = [:]
        let oldest = a.submit(snapshot: first, frame: 0) { _ in XCTFail("Stale packet was published") }
        first.revision += 1
        let newer = a.submit(snapshot: first, frame: 1) { published[$0.documentID] = $0.documentRevision }
        let other = b.submit(snapshot: second, frame: 2) { published[$0.documentID] = $0.documentRevision }
        await oldest?.value
        await newer?.value
        await other?.value
        XCTAssertEqual(published, [first.documentID: first.revision, second.documentID: second.revision])
        let history = TransactionHistory(initialSnapshot: first)
        let previous = a.submit(snapshot: first, frame: 3, history: history) { _ in XCTFail("Stale history packet") }
        history.updateSelection(SelectionState())
        await previous?.value
        try history.beginPreview(label: "Move").get()
        let objectID = try XCTUnwrap(first.objects.values.first { $0.kind.meshData != nil }?.id)
        let transform = Transform(translation: SIMD3(7, 0, 0))
        _ = try history.updatePreview(command: .setTransform(objectID: objectID, transform: transform)).get()
        let provisional = a.submit(snapshot: history.effectiveSnapshot, frame: 3, history: history) {
            published[$0.documentID] = $0.documentRevision
            XCTAssertEqual($0.worldMatrices[objectID], transform.matrix)
        }
        await provisional?.value
        XCTAssertEqual(published[first.documentID], history.effectiveSnapshot.revision)
        history.cancelPreview()
        let closing = a.submit(snapshot: first, frame: 3) { _ in XCTFail("Published after close") }
        a.close()
        await closing?.value
        XCTAssertNil(a.submit(snapshot: first, frame: 4) { _ in XCTFail("Closed session accepted work") })
        let last = b.submit(snapshot: second, frame: 5) { published[$0.documentID] = UInt64($0.evaluatedTick) }
        await last?.value
        XCTAssertEqual(published[second.documentID], UInt64(TimeClock.frameToTicks(frame: 5, fps: 24)))
    }

    /// A dragged value changes faster than the scene is solved. The canvas must keep moving and end on the newest value.
    @MainActor
    func testFollowedRequestsKeepShowingFramesAndEndOnTheNewest() async throws {
        let session = ScenePreviewSession(), scene = DocumentSnapshot.makeDefault()
        var shown = [UInt64]()
        func follow(_ revision: UInt64) -> Bool {
            var step = scene
            step.revision = revision
            return session.follow(snapshot: step, frame: 0) { shown.append($0.documentRevision) }
        }
        func settle(_ ready: () -> Bool) async throws {
            for _ in 0..<500 where !ready() { try await Task.sleep(for: .milliseconds(10)) }
        }
        for step in 1...50 { XCTAssertTrue(follow(UInt64(step))) }
        XCTAssertEqual(shown, [], "Nothing is solved while the pointer moves.")
        try await settle { shown.last == 50 }
        XCTAssertEqual(shown, [1, 50], "The running one appears, those between are skipped, the newest follows.")

        _ = follow(51)
        _ = follow(52)
        session.cancel()
        _ = follow(60)
        try await settle { shown.last == 60 }
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(shown, [1, 50, 60], "Canceled values never appear, not even late.")

        _ = follow(61)
        let submitted = session.submit(snapshot: scene, frame: 0) { shown.append($0.documentRevision) }
        await submitted?.value
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(shown, [1, 50, 60, scene.revision], "Another kind of request replaces a followed one.")

        _ = follow(70)
        session.close()
        XCTAssertFalse(follow(71))
        try await Task.sleep(for: .milliseconds(100))
        XCTAssertEqual(shown.count, 4)
    }

    func testQ06MorphReuseIgnoresCameraButInvalidatesForChangedDeltasAndWeights() throws {
        var scene = DocumentSnapshot.makeDefault()
        let camera = try XCTUnwrap(scene.renderSettings.activeCameraID)
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[cube]?.kind.meshData)
        let vertex = try XCTUnwrap(scene.meshes[data.meshID]?.vertices.first?.id)
        data.shapeKeys = [ShapeKey(name: "Stretch", weight: 0.4, vertexDeltas: [vertex: SIMD3(0, 0.5, 0)])]
        scene.objects[cube]?.kind = .mesh(data)
        let evaluator = SceneEvaluator(mode: .differential)
        XCTAssertEqual(evaluator.evaluate(snapshot: scene).stats.deformationEvaluations, 1)
        scene.objects[camera]?.transform.translation.x += 1
        let warm = evaluator.evaluate(snapshot: scene)
        XCTAssertTrue(warm.stats.replayDifferences.isEmpty)
        XCTAssertEqual(warm.stats.deformationCacheHits, 1)
        XCTAssertEqual(warm.stats.allocatedMeshBytes + warm.stats.allocatedDisplayBytes, 0)
        for edit in 0...1 {
            if edit == 0 { data.shapeKeys[0].weight = 0.9 }
            else { data.shapeKeys[0].vertexDeltas[vertex] = SIMD3(0, 0.7, 0) }
            scene.objects[cube]?.kind = .mesh(data)
            let packet = evaluator.evaluate(snapshot: scene)
            XCTAssertTrue(packet.stats.replayDifferences.isEmpty)
            XCTAssertEqual(packet.stats.deformationEvaluations, 1)
            XCTAssertEqual(packet.stats.meshEvaluations, 1)
            XCTAssertEqual(packet.stats.displayTriangulations, 1)
        }
    }

    func testQ06ResourceLeasesReleaseAndDeniedCacheUsesUncachedGeometry() {
        let scene = DocumentSnapshot.makeDefault()
        var limits = ResourceRequest.systemLimits
        limits.cacheBytes = 1
        let denied = ResourceBroker(limits: limits)
        let noCache = SceneEvaluator(resourceBroker: denied)
        let first = noCache.evaluate(snapshot: scene)
        let second = noCache.evaluate(snapshot: scene)
        XCTAssertTrue(first.differences(from: second).isEmpty)
        XCTAssertEqual(second.stats.meshCacheHits + second.stats.displayCacheHits + second.stats.transformCacheHits, 0)
        XCTAssertEqual(noCache.cacheSummary().estimatedCacheBytes, 0)
        XCTAssertEqual(denied.snapshot.activeLeases, 0)
        XCTAssertGreaterThan(denied.snapshot.refusals, 0)

        let broker = ResourceBroker()
        let cached = SceneEvaluator(resourceBroker: broker)
        let warm = cached.evaluate(snapshot: scene)
        XCTAssertGreaterThan(warm.stats.estimatedCacheBytes, 0)
        XCTAssertEqual(warm.stats.estimatedCacheBytes, broker.usage(for: scene.documentID).cacheBytes)
        broker.setPressure(.critical)
        let reduced = cached.evaluate(snapshot: scene)
        XCTAssertTrue(warm.differences(from: reduced).isEmpty)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        broker.setPressure(.normal)
        _ = cached.evaluate(snapshot: scene)
        XCTAssertGreaterThan(broker.snapshot.activeLeases, 0)
        cached.clearCaches()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    // MARK: - Q03: Evaluated world transforms

    func testQ03DependencyChainAppliesInfluenceOnceAndPropagatesToReflectedChildren() throws {
        var scene = DocumentSnapshot.makeDefault()
        let child = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let source = SceneObject(name: "Orbit", collectionID: scene.rootCollectionID, kind: .empty,
            constraints: [ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 8,
                speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))])
        scene.objects[source.id] = source
        scene.objectOrder.append(source.id)
        var target = source.id
        for i in 0..<4 {
            let follower = SceneObject(name: "Follower \(i)", collectionID: scene.rootCollectionID,
                transform: Transform(scale: SIMD3(1, -2, 1)), kind: .empty,
                constraints: [ObjectConstraint(influence: i == 0 ? 0.5 : 1, kind: .copyLocation(
                    targetObjectID: target, useX: true, useY: true, useZ: true, offset: SIMD3(0, 2, 0)))])
            scene.objects[follower.id] = follower
            scene.objectOrder.insert(follower.id, at: 0)
            target = follower.id
        }
        scene.objects[child]?.parentID = target
        scene.objects[child]?.transform = Transform(translation: SIMD3(0, 1, 0))
        let editorCamera = try XCTUnwrap(scene.renderSettings.activeCameraID)
        scene.objects[editorCamera]?.constraints = [ObjectConstraint(kind:
            .trackTo(targetObjectID: child, trackAxis: .negZ, upAxis: .y))]
        let evaluator = SceneEvaluator()
        for frame in [24, 0, 6, 12, 48, 24] {
            let theta = Double(frame) * .pi / 48
            // At the first follower y=1, three more offsets give y=7, then a reflected y=−2.
            let expected = SIMD3(4 * cos(theta), 5.0, 4 * sin(theta))
            let packet = evaluator.evaluate(snapshot: scene, frame: frame, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let instance = try XCTUnwrap(packet.instances.first { $0.objectID == child })
            XCTAssertLessThan(simd_length(instance.worldMatrix.transformPoint(.zero) - expected), 1e-9)
            XCTAssertLessThan(simd_length(instance.worldBounds.center - expected), 1e-9)
            XCTAssertEqual(instance.worldMatrix.columns.1.y, -2, accuracy: 1e-9)
            let direction = simd_normalize(expected - packet.activeCamera.position)
            XCTAssertGreaterThan(simd_dot(direction, packet.activeCamera.forward), 0.999999)
            scene.objectOrder.reverse()
        }
    }

    func testQ03CycleRejectsWholePacketAndMutedEdgesDoNotParticipate() throws {
        var scene = DocumentSnapshot.makeDefault()
        let cube = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let target = SceneObject(name: "Goal", collectionID: scene.rootCollectionID,
                                 parentID: cube, kind: .empty)
        scene.objects[target.id] = target
        scene.objectOrder.append(target.id)
        let follow = ObjectConstraint(kind: .copyLocation(targetObjectID: target.id,
            useX: true, useY: true, useZ: true, offset: .zero))
        scene.objects[cube]?.constraints = [follow]
        let evaluator = SceneEvaluator()
        let invalid = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
        XCTAssertTrue(invalid.hasBlockingErrors)
        XCTAssertTrue(invalid.worldMatrices.isEmpty)
        XCTAssertTrue(invalid.instances.isEmpty)
        let diagnostic = try XCTUnwrap(invalid.diagnostics.first { $0.code == "EVAL_CONSTRAINT_CYCLE" })
        XCTAssertTrue(diagnostic.message.contains("Goal"))
        XCTAssertTrue(diagnostic.message.contains("Cube"))
        XCTAssertThrowsError(try AnimationEvaluator.evaluatedWorldMatrices(
            snapshot: scene, pose: invalid.evaluatedPose)) { error in
            XCTAssertEqual((error as? WorldEvaluationError)?.diagnostic.message, diagnostic.message)
        }

        scene.objects[cube]?.constraints[0].enabled = false
        XCTAssertFalse(evaluator.evaluate(snapshot: scene, frame: 0, quality: .full).hasBlockingErrors)
        scene.objects[cube]?.constraints[0].enabled = true
        scene.objects[cube]?.constraints[0].influence = 0
        XCTAssertFalse(evaluator.evaluate(snapshot: scene, frame: 0, quality: .full).hasBlockingErrors)
        scene.objects[cube]?.constraints = [follow]
        scene.objects[target.id] = nil
        let missing = evaluator.evaluate(snapshot: scene, frame: 0, quality: .full)
        XCTAssertFalse(missing.hasBlockingErrors, "A deleted target is reported. It never takes the scene away.")
        XCTAssertFalse(missing.instances.isEmpty)
        XCTAssertTrue(missing.diagnostics.contains { $0.code == "EVAL_MISSING_DEPENDENCY" })
    }

    func testQ03PathAndOrderedConstraintsPreserveSignedScale() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let path = ObjectConstraint(kind: .followPath(controlPoints: [.zero, SIMD3(4, 0, 0)],
            cyclic: false, speed: 0.5, phase: 0, alignToTangent: true))
        let target = SceneObject(name: "Path", collectionID: scene.rootCollectionID,
            transform: Transform(scale: SIMD3(1, -3, 1)), kind: .empty, constraints: [path])
        let follower = SceneObject(name: "Follow", collectionID: scene.rootCollectionID, kind: .empty,
            constraints: [
                ObjectConstraint(kind: .copyScale(targetObjectID: target.id, useX: false, useY: true, useZ: false)),
                ObjectConstraint(kind: .copyLocation(targetObjectID: target.id,
                    useX: true, useY: false, useZ: false, offset: SIMD3(1, 0, 0))),
                ObjectConstraint(influence: 0.5, kind: .limitLocation(min: nil, max: SIMD3(2, 2, 2)))
            ])
        scene.objects = [target.id: target, follower.id: follower]
        scene.objectOrder = [follower.id, target.id]
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 24, quality: .full)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
        let matrices = try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: packet.evaluatedPose)
        XCTAssertEqual(matrices, packet.worldMatrices)
        let tangent = try XCTUnwrap(matrices[target.id]).transformDirection(SIMD3(0, 0, -1))
        XCTAssertEqual(tangent.x, 1, accuracy: 1e-9)
        let last = try XCTUnwrap(matrices[follower.id])
        XCTAssertEqual(last.columns.3.x, 2.5, accuracy: 1e-9)
        XCTAssertEqual(last.columns.1.y, -3, accuracy: 1e-9)

        scene.objects[target.id]?.constraints = [ObjectConstraint(kind: .followPath(
            controlPoints: [.zero, SIMD3(1, 0, 0)], cyclic: true, speed: .infinity, phase: 0,
            alignToTangent: true))]
        XCTAssertThrowsError(try AnimationEvaluator.evaluatedWorldMatrices(
            snapshot: scene, pose: packet.evaluatedPose))
    }

    func testQ03ShearedBasisSurvivesTranslationAndRejectsLossyRotation() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let parent = SceneObject(name: "Parent", collectionID: scene.rootCollectionID,
            transform: Transform(scale: SIMD3(1, 2, 1)), kind: .empty)
        let child = SceneObject(name: "Child", collectionID: scene.rootCollectionID, parentID: parent.id,
            transform: Transform(rotation: Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 45)),
            kind: .empty, constraints: [ObjectConstraint(kind: .limitLocation(min: SIMD3(1, 2, 3), max: nil))])
        scene.objects = [child.id: child, parent.id: parent]
        scene.objectOrder = [child.id, parent.id]
        let pose = EvaluatedPose()
        let raw = try XCTUnwrap(AnimationEvaluator.worldMatrices(snapshot: scene, pose: pose)[child.id])
        let solved = try XCTUnwrap(AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)[child.id])
        XCTAssertEqual(raw.upperLeft3x3, solved.upperLeft3x3)
        XCTAssertEqual(solved.columns.3, SIMD4(1, 2, 3, 1))
        scene.objects[child.id]?.constraints.append(ObjectConstraint(kind:
            .copyRotation(targetObjectID: parent.id, useX: true, useY: true, useZ: true)))
        XCTAssertThrowsError(try AnimationEvaluator.evaluatedWorldMatrices(snapshot: scene, pose: pose)) { error in
            XCTAssertEqual((error as? WorldEvaluationError)?.diagnostic.code, "EVAL_INVALID_CONSTRAINT")
        }
    }

    func testQ03IKUsesConstrainedTargetsAndRejectsInvalidDependencies() throws {
        var scene = DocumentSnapshot.makeEmpty()
        let target = SceneObject(name: "Target", collectionID: scene.rootCollectionID, kind: .empty,
            constraints: [ObjectConstraint(kind: .orbitAround(targetObjectID: nil, radius: 1,
                speedDegreesPerSecond: 90, axis: .y, phaseDegrees: 0))])
        scene.objects[target.id] = target
        scene.objectOrder = [target.id]
        var arm = SkeletonResource.makeTwoBoneRig()
        let tip = arm.joints[2].id
        arm.ikConstraints = [IKConstraint(endEffectorJointID: tip,
            targetObjectID: target.id, poleTargetPosition: SIMD3(0, 1, 0))]
        arm.joints.reverse()
        scene.skeletons[arm.id] = arm
        let evaluator = SceneEvaluator()
        for frame in Array(0...24) + [48, 12, 0, 24] {
            let packet = evaluator.evaluate(snapshot: scene, frame: frame, quality: .full)
            XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)")
            let mat = try XCTUnwrap(packet.skeletons.first?.jointWorldMatrices[tip])
            let angle = Double(frame) * .pi / 48
            let expected = SIMD3(cos(angle), 0, sin(angle))
            XCTAssertLessThan(simd_length(mat.transformPoint(.zero) - expected), 1e-6)
        }

        scene.objects[target.id] = nil
        let missing = evaluator.evaluate(snapshot: scene)
        XCTAssertFalse(missing.hasBlockingErrors)
        XCTAssertEqual(missing.skeletons.first?.bones.count, arm.joints.count, "The arm stays in its pose")
        XCTAssertTrue(missing.diagnostics.contains { $0.code == "EVAL_MISSING_DEPENDENCY" })

        arm.ikConstraints[0].weight = 0
        scene.skeletons[arm.id] = arm
        XCTAssertFalse(evaluator.evaluate(snapshot: scene).hasBlockingErrors)
        arm.joints[2].parentJointID = tip
        scene.skeletons[arm.id] = arm
        let cycle = evaluator.evaluate(snapshot: scene)
        XCTAssertTrue(cycle.hasBlockingErrors)
        XCTAssertTrue(cycle.skeletons.isEmpty)
        let error = try XCTUnwrap(cycle.diagnostics.first { $0.code == "EVAL_CONSTRAINT_CYCLE" })
        for joint in arm.joints { XCTAssertTrue(error.message.contains(joint.name)) }
    }

    func testQ03TwoBoneIKRespectsMinimumReachAndRejectsSingularChains() throws {
        var arm = SkeletonResource.makeTwoBoneRig(upperLength: 0.5, lowerLength: 1.5)
        let tip = arm.joints[2].id
        arm.ikConstraints = [IKConstraint(endEffectorJointID: tip, targetWorldPosition: SIMD3(0.25, 0, 0))]
        let solved = SkinningEvaluator.evaluateSkeleton(arm)
        let tipPosition = try XCTUnwrap(solved.jointWorldMatrices[tip]).transformPoint(.zero)
        XCTAssertLessThan(simd_length(tipPosition - SIMD3(1, 0, 0)), 1e-6)
        arm.joints[1].restLocalTransform.translation = .zero
        XCTAssertEqual(SkinningEvaluator.evaluateSkeleton(arm).failure?.code, "EVAL_INVALID_IK")
        arm.joints.append(arm.joints[0])
        XCTAssertEqual(SkinningEvaluator.evaluateSkeleton(arm).failure?.code, "EVAL_DUPLICATE_JOINT")
    }

    func testQ03FABRIKIterationLimitRejectsPartialPoseAndRecovers() throws {
        var scene = DocumentSnapshot.makeDefault()
        var arm = SkeletonResource.makeTwoBoneRig()
        let tip = JointNode(name: "Finger", parentJointID: arm.joints[2].id,
                            restLocalTransform: Transform(translation: SIMD3(0, 1, 0)))
        arm.joints.append(tip)
        arm.recomputeInverseBindMatrices()
        let goal = SIMD3(1.3, 1.7, -0.3)
        arm.ikConstraints = [IKConstraint(endEffectorJointID: tip.id, chainLength: 3,
                                         targetWorldPosition: goal, maxIterations: 1)]
        let direct = SkinningEvaluator.evaluateSkeleton(arm)
        XCTAssertEqual(direct.failure?.code, "EVAL_IK_NONCONVERGENCE")
        XCTAssertTrue(direct.jointWorldMatrices.isEmpty)
        scene.skeletons[arm.id] = arm
        let evaluator = SceneEvaluator()
        let failed = evaluator.evaluate(snapshot: scene)
        XCTAssertTrue(failed.hasBlockingErrors)
        XCTAssertTrue(failed.diagnostics.contains { $0.code == "EVAL_IK_NONCONVERGENCE" })
        XCTAssertTrue(failed.instances.isEmpty && failed.skeletons.isEmpty && failed.worldMatrices.isEmpty)

        scene.skeletons[arm.id]?.ikConstraints[0].maxIterations = 32
        let solved = evaluator.evaluate(snapshot: scene)
        XCTAssertFalse(solved.hasBlockingErrors, "\(solved.diagnostics)")
        let mat = try XCTUnwrap(solved.skeletons.first?.jointWorldMatrices[tip.id])
        XCTAssertLessThan(simd_length(mat.transformPoint(.zero) - goal), 1e-5)
    }

    // MARK: - Module Version

    func testModuleVersion() {
        XCTAssertEqual(PolyEvaluationModule.version, PolyCoreModule.version)
    }

    // MARK: - T10: Modifier Stack Operations & Linked Pair Sharing (GEO-03 / ARCH-03)

    func testT10SubdivideCubeOnceProduces24Quads() {
        let cube = MeshHandle.cube(size: SIMD3<Double>(2, 2, 2))
        let subMod = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        let result = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [subMod], quality: .full)

        XCTAssertTrue(result.isValid)
        XCTAssertNil(result.firstFailingModifierID)
        XCTAssertFalse(result.usedViewportReducedLevel)
        XCTAssertEqual(result.mesh.faceCount, 24)
        XCTAssertEqual(result.triangleCount, 48)
    }

    func testT10AllModifierKindsMirrorArrayBevelSolidifySubdivide() {
        // 1. Mirror with weld on half-cube shifted +X
        let halfCube = MeshHandle.cube(size: SIMD3<Double>(1, 2, 2))
        var shift = matrix_identity_double4x4
        shift.columns.3 = SIMD4<Double>(0.5, 0, 0, 1)
        let shiftedCube = try! halfCube.applyTransform(shift).get().mesh
        let mirrorMod = ModifierSpec(kind: .mirror(axis: .x, weldCenter: true, weldTolerance: 1e-4, bisect: false))
        let mirrorRes = ModifierStackEvaluator.evaluate(baseMesh: shiftedCube, modifiers: [mirrorMod], quality: .full)
        XCTAssertTrue(mirrorRes.isValid, "Mirror diagnostics: \(mirrorRes.allDiagnostics)")
        XCTAssertEqual(mirrorRes.mesh.bounds.min.x, -1.0, accuracy: 1e-5)
        XCTAssertEqual(mirrorRes.mesh.bounds.max.x, 1.0, accuracy: 1e-5)

        // 2. Array count = 4
        let cube = MeshHandle.cube(size: SIMD3<Double>(1, 1, 1))
        let arrayMod = ModifierSpec(kind: .array(count: 4, offset: SIMD3<Double>(2, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))
        let arrayRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [arrayMod], quality: .full)
        XCTAssertTrue(arrayRes.isValid, "Array diagnostics: \(arrayRes.allDiagnostics)")
        XCTAssertEqual(arrayRes.mesh.faceCount, 6 * 4)
        XCTAssertEqual(arrayRes.triangleCount, 12 * 4)

        // 3. Bevel on cube (angle filter 30°)
        let bevelMod = ModifierSpec(kind: .bevel(width: 0.1, segments: 2, filter: .angle, angleDegrees: 30.0))
        let bevelRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [bevelMod], quality: .full)
        XCTAssertTrue(bevelRes.isValid, "Bevel diagnostics: \(bevelRes.allDiagnostics)")
        XCTAssertGreaterThan(bevelRes.mesh.faceCount, cube.faceCount)

        // 4. Solidify on open sheet (plane) with rim faces
        let plane = MeshHandle.plane(width: 2.0, depth: 2.0, segX: 1, segZ: 1)
        let solidifyMod = ModifierSpec(kind: .solidify(thickness: 0.2, offset: 0.0, createRim: true))
        let solidRes = ModifierStackEvaluator.evaluate(baseMesh: plane, modifiers: [solidifyMod], quality: .full)
        XCTAssertTrue(solidRes.isValid, "Solidify diagnostics: \(solidRes.allDiagnostics)")
        // 1 outer face + 1 inner face + 4 rim quads = 6 faces (closed box)
        XCTAssertEqual(solidRes.mesh.faceCount, 6)
        XCTAssertEqual(solidRes.triangleCount, 12)

        // 5. Reordering stack changes result deterministically (Solidify -> Subdivide vs Subdivide -> Solidify)
        let subMod = ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        let orderA = ModifierStackEvaluator.evaluate(baseMesh: plane, modifiers: [solidifyMod, subMod], quality: .full)
        let orderB = ModifierStackEvaluator.evaluate(baseMesh: plane, modifiers: [subMod, solidifyMod], quality: .full)
        XCTAssertTrue(orderA.isValid, "Order A diagnostics: \(orderA.allDiagnostics)")
        XCTAssertTrue(orderB.isValid, "Order B diagnostics: \(orderB.allDiagnostics)")
        XCTAssertEqual(orderA.mesh.faceCount, 24)
        XCTAssertEqual(orderB.mesh.faceCount, 16)
        XCTAssertNotEqual(orderA.contentKey, orderB.contentKey)
        XCTAssertNotEqual(orderA.mesh.contentHashHex, orderB.mesh.contentHashHex)
    }

    func testT10LinkedPairCacheInvalidationOnTransformLightCameraMaterialEdits() {
        var snapshot = DocumentSnapshot.makeDefault(name: "LinkedPairTest")
        let rootCol = snapshot.rootCollectionID
        let matID = snapshot.materials.keys.first!

        // Remove starter cube and build a linked pair with a multi-stage modifier stack
        let baseMeshID = MeshID()
        let baseMesh = MeshHandle.cube(id: baseMeshID, size: SIMD3<Double>(1, 1, 1))
        snapshot.meshes[baseMeshID] = baseMesh
        snapshot.meshNames[baseMeshID] = "BladeBase"

        // Give each linked object its own ModifierIDs with identical modifier settings
        let stackA: [ModifierSpec] = [
            ModifierSpec(kind: .bevel(width: 0.05, segments: 1, filter: .angle, angleDegrees: 30.0)),
            ModifierSpec(kind: .array(count: 2, offset: SIMD3<Double>(2, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1))),
            ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        ]
        let stackB: [ModifierSpec] = [
            ModifierSpec(kind: .bevel(width: 0.05, segments: 1, filter: .angle, angleDegrees: 30.0)),
            ModifierSpec(kind: .array(count: 2, offset: SIMD3<Double>(2, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1))),
            ModifierSpec(kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        ]

        let objAID = ObjectID()
        let objBID = ObjectID()
        let objA = SceneObject(
            id: objAID,
            name: "LinkedA",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(-3, 0, 0)),
            kind: .mesh(MeshObjectData(meshID: baseMeshID, materialSlots: [matID], modifiers: stackA))
        )
        let objB = SceneObject(
            id: objBID,
            name: "LinkedB",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(3, 0, 0)),
            kind: .mesh(MeshObjectData(meshID: baseMeshID, materialSlots: [matID], modifiers: stackB))
        )

        // Keep only camera, light, and our linked pair
        let existingMeshIDs = snapshot.objects.values.compactMap { $0.kind.meshData != nil ? $0.id : nil }
        for mid in existingMeshIDs {
            snapshot.objects.removeValue(forKey: mid)
            snapshot.objectOrder.removeAll { $0 == mid }
        }
        snapshot.objects[objAID] = objA
        snapshot.objects[objBID] = objB
        snapshot.objectOrder.append(contentsOf: [objAID, objBID])

        let evaluator = SceneEvaluator()

        // First evaluation (cold cache): linked pair MUST share ONE EvaluatedRenderMesh!
        let p1 = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertFalse(p1.hasBlockingErrors)
        XCTAssertEqual(p1.instances.count, 2)
        XCTAssertEqual(p1.meshes.count, 1, "Linked pair with identical enabled stacks must share one EvaluatedRenderMesh")
        XCTAssertEqual(p1.instances[0].contentKey, p1.instances[1].contentKey)
        XCTAssertEqual(p1.stats.meshEvaluations, 1)
        XCTAssertEqual(p1.stats.meshCacheHits, 1)
        XCTAssertEqual(p1.stats.displayTriangulations, 1)
        XCTAssertEqual(p1.stats.displayCacheHits, 1)

        // Second evaluation after transform-only edit -> ZERO mesh evaluations, ZERO display triangulations!
        snapshot.revision += 1
        snapshot.objects[objAID]?.transform.translation = SIMD3<Double>(-5, 1.5, 2)
        snapshot.objects[objBID]?.transform.rotation = Quatd(axis: SIMD3<Double>(0, 1, 0), angleDegrees: 45.0)
        let p2 = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertEqual(p2.documentRevision, snapshot.revision)
        XCTAssertGreaterThan(p2.packetSerial, p1.packetSerial)
        XCTAssertEqual(p2.stats.meshEvaluations, 0, "Transform-only edit must cause ZERO new mesh evaluations")
        XCTAssertEqual(p2.stats.displayTriangulations, 0, "Transform-only edit must cause ZERO new display triangulations")
        XCTAssertEqual(p2.stats.meshCacheHits, 2)
        XCTAssertEqual(p2.stats.displayCacheHits, 2)

        // Third evaluation after light edit -> ZERO mesh evaluations!
        snapshot.revision += 1
        if let lightID = snapshot.objects.values.first(where: { $0.kind.lightData != nil })?.id,
           case .light(var ld) = snapshot.objects[lightID]?.kind {
            ld.intensity = 12.5
            snapshot.objects[lightID]?.kind = .light(ld)
        }
        let p3 = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertEqual(p3.stats.meshEvaluations, 0)
        XCTAssertEqual(p3.stats.displayTriangulations, 0)
        XCTAssertEqual(p3.lights.first?.intensity, 12.5)

        // Fourth evaluation after camera edit -> ZERO mesh evaluations!
        snapshot.revision += 1
        if let camID = snapshot.renderSettings.activeCameraID,
           case .camera(var cd) = snapshot.objects[camID]?.kind {
            cd.projection = .perspective(focalLengthMM: 50.0)
            snapshot.objects[camID]?.kind = .camera(cd)
        }
        let p4 = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertEqual(p4.stats.meshEvaluations, 0)
        XCTAssertEqual(p4.stats.displayTriangulations, 0)
        XCTAssertEqual(p4.activeCamera.focalLengthMM, 50.0)

        // Fifth evaluation after material edit -> ZERO mesh evaluations!
        snapshot.revision += 1
        snapshot.materials[matID]?.baseColorFactor = SIMD4<Double>(0.8, 0.2, 0.1, 1.0)
        snapshot.materials[matID]?.roughnessFactor = 0.25
        let p5 = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertEqual(p5.stats.meshEvaluations, 0)
        XCTAssertEqual(p5.stats.displayTriangulations, 0)
        XCTAssertEqual(p5.materials[matID]?.roughnessFactor, 0.25)
    }

    func testT10OverLimitRejectionBeforeAllocationAndDisableBrokenStage() {
        let cube = MeshHandle.cube(size: SIMD3<Double>(2, 2, 2))

        // 1. Array exceeding host triangle budget rejected BEFORE allocation
        let badArray = ModifierSpec(
            name: "TooManyCopies",
            enabled: true,
            kind: .array(count: 2_000_000, offset: SIMD3<Double>(1, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1))
        )
        let suffixSubdiv = ModifierSpec(
            name: "SuffixSubdiv",
            enabled: true,
            kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        )

        let failRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [badArray, suffixSubdiv], quality: .full)
        XCTAssertFalse(failRes.isValid)
        XCTAssertEqual(failRes.firstFailingModifierID, badArray.id)
        XCTAssertNotNil(failRes.stageDiagnostics[badArray.id])
        // Preserves base cage (6 faces, 12 tris)
        XCTAssertEqual(failRes.mesh.faceCount, 6)
        XCTAssertEqual(failRes.triangleCount, 12)

        // 2. Disabling broken stage cleanly skips it and lets suffix compute!
        var disabledArray = badArray
        disabledArray.enabled = false
        let recoveredRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [disabledArray, suffixSubdiv], quality: .full)
        XCTAssertTrue(recoveredRes.isValid)
        XCTAssertNil(recoveredRes.firstFailingModifierID)
        XCTAssertEqual(recoveredRes.mesh.faceCount, 24)
        XCTAssertEqual(recoveredRes.triangleCount, 48)

        // 3. Over-limit triangle growth (> 5M triangles or custom limit) rejected in preflight before allocation
        let hugeSubdiv = ModifierSpec(kind: .subdivide(levels: 3, viewportLevels: nil, preserveBoundaries: true))
        let arr200 = ModifierSpec(kind: .array(count: 200, offset: SIMD3<Double>(2, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))
        let arr200b = ModifierSpec(kind: .array(count: 200, offset: SIMD3<Double>(0, 2, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))
        // Cube = 12 tris; arr200 = 2,400 tris; arr200b = 480,000 tris; subdiv(3) = 480,000 * 64 = 30,720,000 tris > 5,000,000!
        // Test with tight maxTriangles = 500 first so test runs instantly while exercising exact preflight path
        let tightRes = ModifierStackEvaluator.evaluate(
            baseMesh: cube,
            modifiers: [arr200, hugeSubdiv],
            quality: .full,
            maxTriangles: 500
        )
        XCTAssertFalse(tightRes.isValid)
        XCTAssertEqual(tightRes.firstFailingModifierID, arr200.id)
        XCTAssertEqual(tightRes.mesh.faceCount, 6)

        // Also test default 5M cap using a subdivided mesh + large array preflight
        let highMesh = ModifierStackEvaluator.evaluate(
            baseMesh: cube,
            modifiers: [
                ModifierSpec(kind: .array(count: 200, offset: SIMD3<Double>(1, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1))),
                ModifierSpec(kind: .subdivide(levels: 3, viewportLevels: nil, preserveBoundaries: true)),
                arr200b
            ],
            quality: .full
        )
        // Stage 1: 12 * 200 = 2,400 tris. Stage 2: 2,400 * 64 = 153,600 tris. Stage 3: 153,600 * 200 = 30,720,000 > 5,000,000 -> rejected before allocation!
        XCTAssertFalse(highMesh.isValid)
        XCTAssertEqual(highMesh.firstFailingModifierID, arr200b.id)
        // Preserves last valid prefix (stage 2 result: 76,800 quads = 153,600 tris)!
        XCTAssertEqual(highMesh.triangleCount, 153_600)
    }

    func testT10ViewportReducedSubdivisionBadgeAndFullParity() {
        var snapshot = DocumentSnapshot.makeDefault()
        let cubeObjID = snapshot.objects.values.first(where: { $0.kind.meshData != nil })!.id
        let subMod = ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true))
        if case .mesh(var md) = snapshot.objects[cubeObjID]?.kind {
            md.modifiers = [subMod]
            snapshot.objects[cubeObjID]?.kind = .mesh(md)
        }

        let evaluator = SceneEvaluator()

        // Viewport uses reduced level 1 -> badge flag true, 24 quads = 48 tris
        let vpPacket = evaluator.evaluate(snapshot: snapshot, quality: .viewport)
        XCTAssertFalse(vpPacket.hasBlockingErrors)
        XCTAssertEqual(vpPacket.instances.count, 1)
        XCTAssertTrue(vpPacket.instances[0].usedReducedViewportLevel)
        XCTAssertEqual(vpPacket.meshes[vpPacket.instances[0].contentKey]?.triangleCount, 48)

        // Full quality uses full level 2 -> badge flag false, 96 quads = 192 tris
        let fullPacket = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertFalse(fullPacket.hasBlockingErrors)
        XCTAssertFalse(fullPacket.instances[0].usedReducedViewportLevel)
        XCTAssertEqual(fullPacket.meshes[fullPacket.instances[0].contentKey]?.triangleCount, 192)
    }

    func testQ09ViewportDetailKeepsAuthoredLevelsAndEditCages() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        data.modifiers = [ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: 1, preserveBoundaries: true))]
        scene.objects[id]?.kind = .mesh(data)
        let evaluator = SceneEvaluator()
        var selection = SelectionState(selectedObjectIDs: [id], activeObjectID: id)
        selection.mode = .edit
        let expected: [(EvaluationQuality, Int)] = [
            (.viewport, 48), (.interactive, 12), (.viewportFull, 192), (.viewport, 48), (.full, 192)
        ]
        for (quality, count) in expected {
            let packet = evaluator.evaluate(snapshot: scene, quality: quality, selection: selection)
            let instance = try XCTUnwrap(packet.instances.first)
            XCTAssertEqual(packet.meshes[instance.contentKey]?.triangleCount, count)
            XCTAssertEqual(instance.usedReducedViewportLevel, count < 192)
            if quality != .full { XCTAssertNotNil(instance.editCageContentKey) }
            XCTAssertEqual(scene.objects[id]?.kind.meshData, data)
        }
    }

    func testEditingPicksTheEditedShapeUnderDetailLevelsAndNodes() throws {
        var scene = DocumentSnapshot.makeDefault()
        let id = try XCTUnwrap(scene.objects.values.first { $0.kind.meshData != nil }?.id)
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), cage = try XCTUnwrap(scene.meshes[data.meshID])
        var selection = SelectionState(selectedObjectIDs: [id], activeObjectID: id)
        let evaluator = SceneEvaluator()
        func edited(_ scene: DocumentSnapshot) throws -> MeshHandle? {
            let packet = evaluator.evaluate(snapshot: scene, quality: .viewport, selection: selection)
            return try XCTUnwrap(packet.instances.first { $0.objectID == id }).editCageContentKey.flatMap { packet.meshes[$0]?.meshHandle }
        }
        var detailed = scene
        detailed.sculpts[data.meshID] = try MultiresSculpt(cage: cage, levels: 2)
        XCTAssertNil(try edited(detailed), "Only Edit mode needs it.")
        selection.mode = .edit
        XCTAssertNil(try edited(scene), "A plain shape is its own.")
        XCTAssertEqual(try edited(detailed)?.faces.map(\.id), cage.faces.map(\.id))
        // The selection is drawn on the round surface, so each face of the cage has to know its part of it.
        let packet = evaluator.evaluate(snapshot: detailed, quality: .viewport, selection: selection)
        let shown = try XCTUnwrap(packet.instances.first { $0.objectID == id }), round = try XCTUnwrap(packet.meshes[shown.contentKey]?.meshHandle)
        XCTAssertEqual(shown.facesPerCageFace, round.faceCount / cage.faceCount)
        XCTAssertGreaterThan(shown.facesPerCageFace, 1)
        for (i, face) in round.faces.enumerated() {
            let center = round.faceCenter(faceID: face.id)
            let nearest = cage.faces.min { simd_distance(cage.faceCenter(faceID: $0.id), center) < simd_distance(cage.faceCenter(faceID: $1.id), center) }
            XCTAssertEqual(nearest?.id, cage.faces[i / shown.facesPerCageFace].id)
        }
        var nodes = data
        nodes.geometryGraph = GeometryNodeGraph()
        scene.objects[id]?.kind = .mesh(nodes)
        XCTAssertEqual(try edited(scene)?.faces.map(\.id), cage.faces.map(\.id))
    }

    func testT10ApplyThroughPrefixReturnsUniqueMeshAndSuffix() throws {
        let baseMesh = MeshHandle.cube(size: SIMD3<Double>(2, 2, 2))
        let mod1 = ModifierSpec(name: "Sub1", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))
        let mod2 = ModifierSpec(name: "Arr2", kind: .array(count: 2, offset: SIMD3<Double>(3, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))
        let mod3 = ModifierSpec(name: "Sub2", kind: .subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true))

        let applied = try ModifierStackEvaluator.applyThrough(
            modifierID: mod1.id,
            in: [mod1, mod2, mod3],
            baseMesh: baseMesh,
            quality: .full
        )

        XCTAssertNotEqual(applied.mesh.meshID, baseMesh.meshID, "Applied prefix must be a unique MeshHandle with a fresh MeshID")
        XCTAssertEqual(applied.mesh.faceCount, 24)
        XCTAssertEqual(applied.remainingModifiers, [mod2, mod3])
        XCTAssertEqual(applied.appliedModifierIDs, [mod1.id])
        // Original base mesh remains completely untouched
        XCTAssertEqual(baseMesh.faceCount, 6)

        // Evaluating the remaining suffix against the applied prefix matches evaluating the full original stack!
        let fromPrefix = ModifierStackEvaluator.evaluate(baseMesh: applied.mesh, modifiers: applied.remainingModifiers, quality: .full)
        let fromBase = ModifierStackEvaluator.evaluate(baseMesh: baseMesh, modifiers: [mod1, mod2, mod3], quality: .full)
        XCTAssertTrue(fromPrefix.isValid)
        XCTAssertTrue(fromBase.isValid)
        XCTAssertEqual(fromPrefix.mesh.faceCount, fromBase.mesh.faceCount)
        XCTAssertEqual(fromPrefix.triangleCount, fromBase.triangleCount)
    }

    func testT10BlockingErrorPropagatedToRenderPacket() {
        var snapshot = DocumentSnapshot.makeDefault()
        let cubeObjID = snapshot.objects.values.first(where: { $0.kind.meshData != nil })!.id
        let brokenMod = ModifierSpec(kind: .array(count: 2_000_000, offset: SIMD3<Double>(1, 0, 0), rotationDegrees: .zero, scale: SIMD3<Double>(1, 1, 1)))
        if case .mesh(var md) = snapshot.objects[cubeObjID]?.kind {
            md.modifiers = [brokenMod]
            snapshot.objects[cubeObjID]?.kind = .mesh(md)
        }

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertTrue(packet.hasBlockingErrors)
        XCTAssertTrue(packet.instances[0].hasInvalidModifier)
        XCTAssertEqual(packet.instances[0].firstFailingModifierID, brokenMod.id)

        // Disabling the broken modifier clears the blocking error
        if case .mesh(var md) = snapshot.objects[cubeObjID]?.kind {
            md.modifiers[0].enabled = false
            snapshot.objects[cubeObjID]?.kind = .mesh(md)
        }
        snapshot.revision += 1
        let fixedPacket = evaluator.evaluate(snapshot: snapshot, quality: .full)
        XCTAssertFalse(fixedPacket.hasBlockingErrors)
        XCTAssertFalse(fixedPacket.instances[0].hasInvalidModifier)
    }

    func testCacheLRUEvictionAndFrustumCullingAndCameraRelativePrecision() {
        // 1. LRU eviction under tight budget
        let evaluator = SceneEvaluator(maxCacheBytes: 1) // Force eviction of unreferenced entries
        let snapA = DocumentSnapshot.makeDefault(name: "A")
        let pA = evaluator.evaluate(snapshot: snapA, quality: .full)
        XCTAssertEqual(pA.stats.cachedMeshCount, 1) // Protected while referenced by current eval

        // Evaluate a completely different mesh -> A's unreferenced cache entry should be evicted
        var snapB = DocumentSnapshot.makeDefault(name: "B")
        let sphereID = MeshID()
        snapB.meshes[sphereID] = MeshHandle.uvSphere(id: sphereID, radius: 1.0, segments: 16, rings: 8)
        let cubeObj = snapB.objects.values.first(where: { $0.kind.meshData != nil })!.id
        if case .mesh(var md) = snapB.objects[cubeObj]?.kind {
            md.meshID = sphereID
            snapB.objects[cubeObj]?.kind = .mesh(md)
        }
        let pB = evaluator.evaluate(snapshot: snapB, quality: .full)
        XCTAssertEqual(pB.stats.cachedMeshCount, 1, "Unreferenced entry from snapA must be evicted when over maxCacheBytes")

        // 2. Frustum culling & camera-relative Float32 precision
        var snapFar = DocumentSnapshot.makeEmpty(name: "FarScene")
        let rootCol = snapFar.rootCollectionID
        let cubeMeshID = MeshID()
        snapFar.meshes[cubeMeshID] = MeshHandle.cube(id: cubeMeshID, size: SIMD3<Double>(2, 2, 2))

        let inFrontID = ObjectID()
        let behindID = ObjectID()
        let hiddenViewportID = ObjectID()

        snapFar.objects[inFrontID] = SceneObject(
            id: inFrontID,
            name: "InFront",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(100_000.0, 0.0, 0.0)),
            kind: .mesh(MeshObjectData(meshID: cubeMeshID))
        )
        snapFar.objects[behindID] = SceneObject(
            id: behindID,
            name: "BehindCamera",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(100_000.0, 0.0, 50.0)),
            kind: .mesh(MeshObjectData(meshID: cubeMeshID))
        )
        snapFar.objects[hiddenViewportID] = SceneObject(
            id: hiddenViewportID,
            name: "HiddenInViewportOnly",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(100_001.0, 0.0, 0.0)),
            viewportVisible: false,
            renderVisible: true,
            kind: .mesh(MeshObjectData(meshID: cubeMeshID))
        )
        snapFar.objectOrder = [inFrontID, behindID, hiddenViewportID]

        let camOverride = CameraOverride.lookAt(
            eye: SIMD3<Double>(100_000.0, 0.0, 10.0),
            target: SIMD3<Double>(100_000.0, 0.0, 0.0),
            projection: .perspective(focalLengthMM: 36.0),
            near: 0.1,
            far: 100.0,
            aspectRatio: 16.0 / 9.0
        )
        let packet = evaluator.evaluate(snapshot: snapFar, quality: .viewport, cameraOverride: camOverride)

        // Verify camera-relative Float32 translation removes large world offset (100_000 -> 0, 0, -10)
        let frontInst = packet.instances.first { $0.objectID == inFrontID }!
        XCTAssertEqual(frontInst.cameraRelativeModelMatrix.columns.3.x, 0.0, accuracy: 1e-5)
        XCTAssertEqual(frontInst.cameraRelativeModelMatrix.columns.3.y, 0.0, accuracy: 1e-5)
        XCTAssertEqual(frontInst.cameraRelativeModelMatrix.columns.3.z, -10.0, accuracy: 1e-5)

        // Viewport frustum culling excludes behindID and hiddenViewportID
        let vpVisible = evaluator.frustumCulledInstances(in: packet, viewProj: packet.activeCamera.viewProjMatrix, forRender: false)
        XCTAssertEqual(vpVisible.map(\.objectID), [inFrontID])

        // Render frustum culling includes hiddenViewportID (renderVisible == true) and excludes behindID
        let renderVisible = evaluator.frustumCulledInstances(in: packet, viewProj: packet.activeCamera.viewProjMatrix, forRender: true)
        XCTAssertEqual(Set(renderVisible.map(\.objectID)), Set([inFrontID, hiddenViewportID]))
    }

    // MARK: - T15: Windmill Rotor Animation Oracle & Stateless Scrubbing (ANIM-01 / ANIM-02)

    private func makeWindmillFixture() -> (snapshot: DocumentSnapshot, rotorID: ObjectID, tipID: ObjectID, clipID: ClipID) {
        var snapshot = DocumentSnapshot.makeEmpty(name: "Windmill")
        let rootCol = snapshot.rootCollectionID

        let rotorID = ObjectID()
        let tipID = ObjectID()
        let camID = ObjectID()
        let lightID = ObjectID()

        let rotor = SceneObject(
            id: rotorID,
            name: "Rotor",
            collectionID: rootCol,
            parentID: nil,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0.0, 3.0, 1.25), rotation: .identity, scale: SIMD3<Double>(1, 1, 1)),
            kind: .empty
        )
        let tip = SceneObject(
            id: tipID,
            name: "Tip",
            collectionID: rootCol,
            parentID: rotorID,
            childOrder: 0,
            transform: Transform(translation: SIMD3<Double>(0.0, 2.25, 0.0), rotation: .identity, scale: SIMD3<Double>(1, 1, 1)),
            kind: .empty
        )
        let cam = SceneObject(
            id: camID,
            name: "ShotCamera",
            collectionID: rootCol,
            transform: CameraMath.cameraWorldTransform(eye: SIMD3<Double>(0, 3, 11), target: SIMD3<Double>(0, 3, 0)),
            kind: .camera(CameraData(projection: .perspective(focalLengthMM: 28.0)))
        )
        let keyLight = SceneObject(
            id: lightID,
            name: "Sun",
            collectionID: rootCol,
            transform: Transform(translation: SIMD3<Double>(4, 8, 6)),
            kind: .light(LightData(kind: .directional, color: SIMD3<Double>(1, 1, 1), intensity: 5.0))
        )

        snapshot.objects = [rotorID: rotor, tipID: tip, camID: cam, lightID: keyLight]
        // Intentionally put child before parent in objectOrder to verify topological ordering!
        snapshot.objectOrder = [tipID, rotorID, camID, lightID]
        snapshot.renderSettings.activeCameraID = camID

        // Build sign-continuous quaternion keyframes at frames 0, 12, 24, 36, 48 -> 0°, 90°, 180°, 270°, 360° around +Z
        let fps = 24
        let keyFramesAndAngles: [(Int, Double)] = [
            (0, 0.0),
            (12, 90.0),
            (24, 180.0),
            (36, 270.0),
            (48, 360.0)
        ]

        var keyframes: [Keyframe] = []
        var prevQ: Quatd?
        for (frame, deg) in keyFramesAndAngles {
            let rawQ = Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: deg)
            let continuousQ = prevQ.map { rawQ.ensuredSignContinuity(relativeTo: $0) } ?? rawQ
            prevQ = continuousQ
            keyframes.append(Keyframe(
                tick: TimeClock.frameToTicks(frame: frame, fps: fps),
                value: .quat(continuousQ),
                interpolation: .linear
            ))
        }

        let rotTrack = AnimationTrack(target: .objectRotation(rotorID), keyframes: keyframes)
        let clip = AnimationClip(
            name: "Turn",
            fps: fps,
            startFrame: 0,
            endFrame: 47,
            terminalKeyFrame: 48,
            tracks: [rotTrack]
        )
        snapshot.clips[clip.id] = clip
        snapshot.renderSettings.activeClipID = clip.id

        return (snapshot, rotorID, tipID, clip.id)
    }

    func testT15WindmillAnimationOracleAndRandomVsSequentialScrubbing() {
        let (snapshot, rotorID, tipID, clipID) = makeWindmillFixture()
        let sampleFrames = [0, 6, 12, 18, 24, 30, 36, 42, 48]
        let toleranceMeters = 1e-4 // 0.1 mm per ACCEPTANCE.md
        let toleranceDegrees = 0.1

        var sequentialPoses: [Int: EvaluatedPose] = [:]

        for frame in sampleFrames {
            let pose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame)
            sequentialPoses[frame] = pose

            let worldMats = AnimationEvaluator.worldMatrices(snapshot: snapshot, pose: pose)
            let tipWorldMat = worldMats[tipID]!
            let tipOrigin = SIMD3<Double>(tipWorldMat.columns.3.x, tipWorldMat.columns.3.y, tipWorldMat.columns.3.z)

            let theta = 2.0 * Double.pi * Double(frame) / 48.0
            let expected = SIMD3<Double>(
                -2.25 * sin(theta),
                3.0 + 2.25 * cos(theta),
                1.25
            )

            let posError = simd_length(tipOrigin - expected)
            XCTAssertLessThanOrEqual(
                posError,
                toleranceMeters,
                "Frame \(frame): Tip origin \(tipOrigin) differed from oracle \(expected) by \(posError * 1000.0) mm"
            )

            // Verify Rotor orientation error <= 0.1°
            let expectedQ = Quatd(axis: SIMD3<Double>(0, 0, 1), angleRadians: theta)
            let actualQ = pose.objectTransforms[rotorID]!.rotation
            let angErrDeg = actualQ.angularDistanceDegrees(to: expectedQ)
            XCTAssertLessThanOrEqual(angErrDeg, toleranceDegrees, "Frame \(frame): angular error \(angErrDeg)°")
        }

        // Scrub in non-sequential random order and require IDENTICAL poses!
        let shuffledFrames = [42, 0, 18, 48, 6, 30, 12, 36, 24]
        for frame in shuffledFrames {
            let randomPose = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame)
            XCTAssertEqual(randomPose, sequentialPoses[frame], "Stateless scrubbing at frame \(frame) must match sequential evaluation")
        }
    }

    func testT15PlaybackLoopSeamlessCycleWithoutBoundaryDuplication() {
        let (snapshot, _, _, clipID) = makeWindmillFixture()
        let clip = snapshot.clips[clipID]!

        // 24 fps, startFrame=0, endFrame=47, terminalKeyFrame=48 -> exact 2.0s cycle
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 0.0, clip: clip), TimeClock.frameToTicks(frame: 0, fps: 24))
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 0.5, clip: clip), TimeClock.frameToTicks(frame: 12, fps: 24))
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 47.0 / 24.0, clip: clip), TimeClock.frameToTicks(frame: 47, fps: 24))

        // At exactly 2.0s (frame 48 boundary), wraps seamlessly back to frame 0 without duplicating frame 48!
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 2.0, clip: clip), TimeClock.frameToTicks(frame: 0, fps: 24))
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 2.5, clip: clip), TimeClock.frameToTicks(frame: 12, fps: 24))
        XCTAssertEqual(AnimationEvaluator.playbackTick(forElapsedSeconds: 4.0, clip: clip), TimeClock.frameToTicks(frame: 0, fps: 24))

        // Halfway between frame 47 and terminal key 48 interpolates smoothly across the seam
        let seamTick = AnimationEvaluator.playbackTick(forElapsedSeconds: 47.5 / 24.0, clip: clip)
        let f47 = TimeClock.frameToTicks(frame: 47, fps: 24)
        let f48 = TimeClock.frameToTicks(frame: 48, fps: 24)
        XCTAssertGreaterThan(seamTick, f47)
        XCTAssertLessThan(seamTick, f48)
        XCTAssertEqual(seamTick, (f47 + f48) / 2)

        // Negative elapsed time wraps positively into [startTick, cycleEndTick)
        let negTick = AnimationEvaluator.playbackTick(forElapsedSeconds: -0.5, clip: clip)
        XCTAssertEqual(negTick, TimeClock.frameToTicks(frame: 36, fps: 24))
    }

    func testT15InterpolationModesStepLinearCubicHermiteEndpointsLightCamera() {
        var snapshot = DocumentSnapshot.makeDefault(name: "MotionTest")
        let cubeID = snapshot.objects.values.first(where: { $0.kind.meshData != nil })!.id
        let lightID = snapshot.objects.values.first(where: { $0.kind.lightData != nil })!.id
        let camID = snapshot.renderSettings.activeCameraID!

        let fps = 24
        let t0 = TimeClock.frameToTicks(frame: 10, fps: fps)
        let t1 = TimeClock.frameToTicks(frame: 34, fps: fps) // dt = 1.0 second
        let tMid = TimeClock.frameToTicks(frame: 22, fps: fps) // u = 0.5
        let tBefore = TimeClock.frameToTicks(frame: 0, fps: fps)
        let tAfter = TimeClock.frameToTicks(frame: 60, fps: fps)

        // 1. Translation: cubicHermite on [10, 34] with explicit slopes outTangent=(6, 0, 0), inTangent=(-6, 0, 0)
        // For p0=0, p1=2, dt=1, m0=6, m1=-6 at u=0.5:
        // h00(0.5)=0.5, h10(0.5)=0.125, h01(0.5)=0.5, h11(0.5)=-0.125
        // p(0.5) = 0.5*0 + 0.125*6 + 0.5*2 + (-0.125)*(-6) = 0.75 + 1.0 + 0.75 = 2.5
        let transTrack = AnimationTrack(
            target: .objectTranslation(cubeID),
            keyframes: [
                Keyframe(tick: t0, value: .vec3(SIMD3<Double>(0, 1, 0)), interpolation: .cubicHermite, outTangent: [6.0, 0.0, 0.0]),
                Keyframe(tick: t1, value: .vec3(SIMD3<Double>(2, 1, 0)), interpolation: .linear, inTangent: [-6.0, 0.0, 0.0])
            ]
        )

        // 2. Light intensity: step hold from 2.0 -> 10.0
        let lightTrack = AnimationTrack(
            target: .lightIntensity(lightID),
            keyframes: [
                Keyframe(tick: t0, value: .scalar(2.0), interpolation: .step),
                Keyframe(tick: t1, value: .scalar(10.0), interpolation: .step)
            ]
        )

        // 3. Camera focal length: linear from 24mm -> 72mm
        let camTrack = AnimationTrack(
            target: .cameraFocalLength(camID),
            keyframes: [
                Keyframe(tick: t0, value: .scalar(24.0), interpolation: .linear),
                Keyframe(tick: t1, value: .scalar(72.0), interpolation: .linear)
            ]
        )

        let clip = AnimationClip(
            name: "Channels",
            fps: fps,
            startFrame: 0,
            endFrame: 60,
            tracks: [transTrack, lightTrack, camTrack]
        )
        snapshot.clips[clip.id] = clip

        // Before first key -> holds first key values; unkeyed rotation/scale hold rest values
        let poseBefore = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: tBefore)
        XCTAssertEqual(poseBefore.objectTransforms[cubeID]?.translation, SIMD3<Double>(0, 1, 0))
        XCTAssertEqual(poseBefore.objectTransforms[cubeID]?.scale, SIMD3<Double>(1, 1, 1))
        XCTAssertEqual(poseBefore.lightIntensities[lightID], 2.0)
        XCTAssertEqual(poseBefore.cameraFocalLengths[camID], 24.0)

        // Midpoint u = 0.5
        let poseMid = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: tMid)
        XCTAssertEqual(poseMid.objectTransforms[cubeID]!.translation.x, 2.5, accuracy: 1e-12)
        XCTAssertEqual(poseMid.objectTransforms[cubeID]!.translation.y, 1.0, accuracy: 1e-12)
        // Step holds 2.0 until exact tick t1
        XCTAssertEqual(poseMid.lightIntensities[lightID], 2.0)
        // Linear focal length midpoint = 48.0 mm
        XCTAssertEqual(poseMid.cameraFocalLengths[camID]!, 48.0, accuracy: 1e-12)

        // Verify exact cubic Hermite boundary slope at t0 via finite difference
        let epsTicks: Int64 = 100
        let poseStart = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: t0)
        let poseStartPlus = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: t0 + epsTicks)
        let slopeAtStart = (poseStartPlus.objectTransforms[cubeID]!.translation.x - poseStart.objectTransforms[cubeID]!.translation.x)
            / TimeClock.ticksToSeconds(epsTicks)
        XCTAssertEqual(slopeAtStart, 6.0, accuracy: 1e-3)

        // After last key -> holds last key values
        let poseAfter = AnimationEvaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: tAfter)
        XCTAssertEqual(poseAfter.objectTransforms[cubeID]?.translation, SIMD3<Double>(2, 1, 0))
        XCTAssertEqual(poseAfter.lightIntensities[lightID], 10.0)
        XCTAssertEqual(poseAfter.cameraFocalLengths[camID], 72.0)

        // Verify RenderPacket wires animated light intensity and camera focal length through!
        let evaluator = SceneEvaluator()
        let packetMid = evaluator.evaluate(snapshot: snapshot, clipID: clip.id, tick: tMid, quality: .full)
        XCTAssertEqual(packetMid.lights.first { $0.objectID == lightID }?.intensity, 2.0)
        XCTAssertEqual(packetMid.activeCamera.focalLengthMM!, 48.0, accuracy: 1e-9)
    }

    func testT15ZeroCrossingScaleDetectionSignFlipAndCubicOvershoot() {
        var snapshot = DocumentSnapshot.makeDefault(name: "ScaleZeroCross")
        let cubeID = snapshot.objects.values.first(where: { $0.kind.meshData != nil })!.id
        let t0 = TimeClock.frameToTicks(frame: 0, fps: 24)
        let t1 = TimeClock.frameToTicks(frame: 24, fps: 24) // dt = 1.0s

        // Case 1: Direct sign flip from +1 to -1
        let signFlipTrack = AnimationTrack(
            target: .objectScale(cubeID),
            keyframes: [
                Keyframe(tick: t0, value: .vec3(SIMD3<Double>(1, 1, 1)), interpolation: .linear),
                Keyframe(tick: t1, value: .vec3(SIMD3<Double>(-1, 1, 1)), interpolation: .linear)
            ]
        )
        let signFlipDiags = AnimationEvaluator.validateScaleTrack(signFlipTrack)
        XCTAssertFalse(signFlipDiags.isEmpty)
        XCTAssertTrue(signFlipDiags.contains { $0.code == "ANIM_SCALE_ZERO_CROSSING" && $0.severity == .error })

        // Case 2: Both endpoints positive (+1 -> +1), but steep cubic Hermite tangents overshoot below 0 mid-segment!
        // p(0.5) = 1 + 0.125*(-10) - 0.125*(10) = -1.5 < 0
        let overshootTrack = AnimationTrack(
            target: .objectScale(cubeID),
            keyframes: [
                Keyframe(tick: t0, value: .vec3(SIMD3<Double>(1, 1, 1)), interpolation: .cubicHermite, outTangent: [-10.0, 0.0, 0.0]),
                Keyframe(tick: t1, value: .vec3(SIMD3<Double>(1, 1, 1)), interpolation: .cubicHermite, inTangent: [10.0, 0.0, 0.0])
            ]
        )
        let overshootDiags = AnimationEvaluator.validateScaleTrack(overshootTrack)
        XCTAssertFalse(overshootDiags.isEmpty)
        XCTAssertTrue(overshootDiags.contains { $0.code == "ANIM_SCALE_ZERO_CROSSING" && $0.severity == .error })

        // Verify SceneEvaluator flags hasBlockingErrors on zero-crossing scale clip
        let badClip = AnimationClip(name: "BadScale", fps: 24, startFrame: 0, endFrame: 24, tracks: [overshootTrack])
        snapshot.clips[badClip.id] = badClip

        let evalResult = AnimationEvaluator.evaluateWithDiagnostics(snapshot: snapshot, clipID: badClip.id, frame: 12)
        XCTAssertTrue(evalResult.hasErrors)

        let evaluator = SceneEvaluator()
        let packet = evaluator.evaluate(snapshot: snapshot, clipID: badClip.id, frame: 12, quality: .full)
        XCTAssertTrue(packet.hasBlockingErrors)
        XCTAssertTrue(packet.diagnostics.contains { $0.code == "ANIM_SCALE_ZERO_CROSSING" })
    }

    func testT15TwentyThreeFPSOneHourNoAccumulatedDrift() {
        // 23 fps over 1 hour = 82,800 frames; verify every sampled frame is within 0.5 tick of exact rational time!
        let fps = 23
        let oneHourFrames = fps * 3600
        for frame in stride(from: 0, through: oneHourFrames, by: 997) {
            let ticks = TimeClock.frameToTicks(frame: frame, fps: fps)
            let exactTicks = Double(frame) * Double(TimeClock.ticksPerSecond) / Double(fps)
            XCTAssertLessThanOrEqual(abs(Double(ticks) - exactTicks), 0.5 + 1e-6, "Drift exceeded half tick at frame \(frame)")
        }
    }

    func testConcurrentSceneEvaluatorThreadSafety() async {
        let (snapshot, _, _, clipID) = makeWindmillFixture()
        let evaluator = SceneEvaluator()

        await withTaskGroup(of: Int64.self) { group in
            for frame in 0..<48 {
                group.addTask {
                    let packet = evaluator.evaluate(snapshot: snapshot, clipID: clipID, frame: frame, quality: .viewport)
                    return packet.evaluatedTick
                }
            }
            var ticks: [Int64] = []
            for await tick in group {
                ticks.append(tick)
            }
            XCTAssertEqual(ticks.count, 48)
        }
    }

    // MARK: - V2.0 Deterministic Rigid-Body & Cloth Physics Simulation

    func testV20_RigidBodyDropAndClothDrapeDeterminism() throws {
        // 1. Rigid body drop from Y = 4.0 onto ground Y = 0.0
        var snapshot = DocumentSnapshot.makeEmpty(name: "PhysicsTest")
        let meshID = MeshID()
        let cubeMesh = MeshHandle.cube(id: meshID, size: SIMD3<Double>(1, 1, 1))
        snapshot.meshes[meshID] = cubeMesh
        snapshot.meshNames[meshID] = "Cube"

        let cubeA = SceneObject(
            name: "FallingCubeA",
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0, 4.0, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID))
        )
        let cubeB = SceneObject(
            name: "FallingCubeB",
            collectionID: snapshot.rootCollectionID,
            transform: Transform(translation: SIMD3<Double>(0.2, 6.2, 0)),
            kind: .mesh(MeshObjectData(meshID: meshID))
        )
        for obj in [cubeA, cubeB] {
            snapshot.objects[obj.id] = obj
            snapshot.objectOrder.append(obj.id)
            snapshot.collections[snapshot.rootCollectionID]?.objectIDs.append(obj.id)
        }

        let bodies = [RigidBodyConfig(objectID: cubeA.id), RigidBodyConfig(objectID: cubeB.id)]
        let opts = RigidBodySimulationOptions(frameCount: 60, fps: 24, clipName: "DropSim")
        let bake1 = PhysicsSimulator.simulateRigidBodies(snapshot: snapshot, bodies: bodies, options: opts)
        let bake2 = PhysicsSimulator.simulateRigidBodies(snapshot: snapshot, bodies: bodies, options: opts)

        XCTAssertEqual(bake1.dynamicObjectCount, 2)
        XCTAssertGreaterThan(bake1.totalCollisionContacts, 0, "Falling cubes must collide with ground / each other")
        let finalA = try XCTUnwrap(bake1.finalPositions[cubeA.id])
        XCTAssertLessThan(finalA.y, 1.5, "Falling cube A must drop from Y=4.0 toward Y=0.5 resting height, got \(finalA.y)")
        XCTAssertGreaterThanOrEqual(finalA.y, 0.45, "Ground collision must prevent cube A from falling below ground plane")
        // Bit-for-bit determinism across repeated runs
        XCTAssertEqual(bake1.finalPositions[cubeA.id], bake2.finalPositions[cubeA.id])
        XCTAssertEqual(bake1.finalPositions[cubeB.id], bake2.finalPositions[cubeB.id])

        // 2. Deterministic XPBD Cloth Drape (hanging vertical banner with top edge pinned + wind)
        let clothID = MeshID()
        let rawPlane = MeshHandle.plane(id: clothID, width: 2.0, depth: 2.0, segX: 8, segZ: 8)
        let verticalRot = Quatd(axis: SIMD3<Double>(1, 0, 0), angleRadians: .pi / 2.0)
        let clothTransform = Transform(translation: SIMD3<Double>(0, 2.5, 0), rotation: verticalRot)
        let clothOpts = ClothSimulationOptions(
            gravity: SIMD3<Double>(0, -9.81, 0),
            wind: SIMD3<Double>(0, 0, 3.5),
            steps: 60,
            pinTopFraction: 0.08
        )
        let drape1 = try PhysicsSimulator.simulateClothDrape(mesh: rawPlane, worldMatrix: clothTransform.matrix, options: clothOpts)
        let drape2 = try PhysicsSimulator.simulateClothDrape(mesh: rawPlane, worldMatrix: clothTransform.matrix, options: clothOpts)

        XCTAssertGreaterThan(drape1.pinnedVertexCount, 0, "Top edge of hanging cloth must be pinned")
        XCTAssertGreaterThan(drape1.maxDisplacementMeters, 0.05, "Cloth must deform noticeably under gravity and wind")
        XCTAssertEqual(drape1.drapedMesh.contentHashHex, drape2.drapedMesh.contentHashHex, "XPBD cloth simulation must be bit-for-bit deterministic")
    }

    func testV23SimpleDeformDisplaceModifiersAnd360Turntable() throws {
        // 1. Subdivided cube deformed non-destructively with Twist, Bend, Taper, and Noise Displace
        let baseCube = MeshHandle.cube(id: MeshID(), size: SIMD3<Double>(1.2, 2.4, 1.2))
        let subMod = ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true))
        let twistMod = ModifierSpec(kind: .simpleDeform(mode: .twist, axis: .y, angleDegrees: 180.0, factor: 0.0))
        let bendMod = ModifierSpec(kind: .simpleDeform(mode: .bend, axis: .y, angleDegrees: 75.0, factor: 0.0))
        let taperMod = ModifierSpec(kind: .simpleDeform(mode: .taper, axis: .y, angleDegrees: 0.0, factor: -0.5))
        let dispMod = ModifierSpec(kind: .displace(strength: 0.14, scale: 3.0, octaves: 4, seed: 421))

        let subRes = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod])
        XCTAssertTrue(subRes.isValid)

        let twistRes = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod, twistMod])
        XCTAssertTrue(twistRes.isValid)
        XCTAssertNotEqual(twistRes.mesh.contentHashHex, subRes.mesh.contentHashHex)

        let bendRes = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod, bendMod])
        XCTAssertTrue(bendRes.isValid)
        XCTAssertGreaterThan(bendRes.mesh.bounds.max.x - bendRes.mesh.bounds.min.x, subRes.mesh.bounds.max.x - subRes.mesh.bounds.min.x)

        let taperRes = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod, taperMod])
        XCTAssertTrue(taperRes.isValid)
        XCTAssertNotEqual(taperRes.mesh.contentHashHex, subRes.mesh.contentHashHex)

        let disp1 = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod, dispMod])
        let disp2 = ModifierStackEvaluator.evaluate(baseMesh: baseCube, modifiers: [subMod, dispMod])
        XCTAssertTrue(disp1.isValid)
        XCTAssertEqual(disp1.mesh.contentHashHex, disp2.mesh.contentHashHex, "Noise Displace must be bit-for-bit deterministic")
        XCTAssertNotEqual(disp1.mesh.contentHashHex, subRes.mesh.contentHashHex)

        // 2. 360° Turntable Animation Generator (Orbit Camera + Spin Object + Single-Step Undo)
        let doc = DocumentSnapshot.makeDefault(name: "TurntableTest")
        let history = TransactionHistory(initialSnapshot: doc)
        let hashBefore = history.currentSnapshot.semanticHash()

        let (orbitCmd, orbitPlan) = try TurntableGenerator.makeAtomicCommand(
            for: history.currentSnapshot,
            mode: .orbitCamera,
            frameCount: 48,
            fps: 24,
            clipName: "Orbit360"
        )
        XCTAssertNotNil(orbitPlan.cameraObject)
        XCTAssertEqual(orbitPlan.clip.tracks.count, 2)
        XCTAssertTrue(history.commit(command: orbitCmd).isCommitted)

        // Verify camera at frame 0 vs frame 24 (halfway around 180°) is on opposite side of subject
        let eval = SceneEvaluator()
        let p0 = eval.evaluate(snapshot: history.currentSnapshot, clipID: orbitPlan.clip.id, frame: 0, quality: .viewport)
        let pHalf = eval.evaluate(snapshot: history.currentSnapshot, clipID: orbitPlan.clip.id, frame: 24, quality: .viewport)
        let pLoop = eval.evaluate(snapshot: history.currentSnapshot, clipID: orbitPlan.clip.id, frame: 48, quality: .viewport)
        let distHalf = simd_length(p0.activeCamera.position - pHalf.activeCamera.position)
        let distLoop = simd_length(p0.activeCamera.position - pLoop.activeCamera.position)
        XCTAssertGreaterThan(distHalf, orbitPlan.orbitRadius * 1.5, "Camera at frame N/2 must orbit to opposite side")
        XCTAssertLessThan(distLoop, 1e-4, "Camera at terminal frame N must close the 360° loop cleanly")

        // Single Undo restores exact initial snapshot
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashBefore)
    }

    func testV90BlenderParityNonDestructiveModifiersBooleanRemeshDecimateSmoothWireframeScrew() throws {
        // 1. Live Cross-Object Non-Destructive Boolean (Difference)
        var doc = DocumentSnapshot.makeDefault(name: "V90ModifierParityTest")
        let baseObjID = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        let cutterMesh = MeshHandle.uvSphere(radius: 0.9, segments: 16, rings: 10)
        let cutterObj = SceneObject(
            id: ObjectID(),
            name: "BooleanCutter",
            collectionID: doc.rootCollectionID,
            transform: Transform(translation: SIMD3(0.65, 0.55, 0.55)),
            kind: .mesh(MeshObjectData(meshID: cutterMesh.meshID, materialSlots: [nil]))
        )
        let r1 = DocumentReducer.apply(command: .addObject(object: cutterObj, mesh: cutterMesh, meshName: "CutterMesh"), to: doc, selection: SelectionState())
        doc = try r1.get().snapshot

        let boolMod = ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: cutterObj.id))
        doc = try DocumentReducer.apply(command: .addModifier(objectID: baseObjID, modifier: boolMod), to: doc, selection: SelectionState()).get().snapshot

        let evaluator = SceneEvaluator()
        let packet1 = evaluator.evaluate(snapshot: doc, quality: .full)
        let inst1 = try XCTUnwrap(packet1.instances.first { $0.objectID == baseObjID })
        let evalMesh1 = try XCTUnwrap(packet1.meshes[inst1.contentKey])
        XCTAssertGreaterThan(evalMesh1.triangleCount, 12, "Live Boolean difference should carve geometry cleanly")

        // Moving cutter object dynamically invalidates Boolean cache and updates carved mesh!
        var movedXf = cutterObj.transform
        movedXf.translation = SIMD3(-0.4, 0.4, 0.4)
        doc = try DocumentReducer.apply(command: .setTransform(objectID: cutterObj.id, transform: movedXf), to: doc, selection: SelectionState()).get().snapshot
        let packet2 = evaluator.evaluate(snapshot: doc, quality: .full)
        let inst2 = try XCTUnwrap(packet2.instances.first { $0.objectID == baseObjID })
        let evalMesh2 = try XCTUnwrap(packet2.meshes[inst2.contentKey])
        XCTAssertNotEqual(evalMesh1.evaluatedMeshHash, evalMesh2.evaluatedMeshHash, "Moving Boolean cutter must invalidate cached evaluated mesh")

        // 2. Wireframe Struts Modifier
        let cube = MeshHandle.cube(size: SIMD3(2, 2, 2))
        let wireRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [ModifierSpec(kind: .wireframe(thickness: 0.08, replaceOriginal: true))])
        XCTAssertTrue(wireRes.isValid)
        XCTAssertGreaterThan(wireRes.mesh.faceCount, 120, "Wireframe modifier should generate solid hexagonal struts for all 12 cube edges")

        // 3. Laplacian Smooth Modifier (on subdivided cube)
        let subSmooth = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [
            ModifierSpec(kind: .subdivide(levels: 2, viewportLevels: nil, preserveBoundaries: true)),
            ModifierSpec(kind: .smooth(factor: 0.6, iterations: 4))
        ])
        XCTAssertTrue(subSmooth.isValid)
        XCTAssertGreaterThan(subSmooth.mesh.faceCount, 80)

        // 4. Voxel Remesh + QEM Decimate Modifiers
        let remeshDecimate = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [
            ModifierSpec(kind: .remesh(voxelSize: 0.25, maxResolution: 48)),
            ModifierSpec(kind: .decimate(ratio: 0.5, preserveBoundaries: true))
        ])
        XCTAssertTrue(remeshDecimate.isValid)
        XCTAssertGreaterThan(remeshDecimate.mesh.faceCount, 10)

        // 5. Helical Screw Modifier
        let screwRes = ModifierStackEvaluator.evaluate(baseMesh: cube, modifiers: [
            ModifierSpec(kind: .screw(angleDegrees: 360.0, steps: 12, screwOffset: 2.0, axis: .y))
        ])
        XCTAssertTrue(screwRes.isValid)
        XCTAssertGreaterThan(screwRes.mesh.faceCount, cube.faceCount * 4)
    }

    func testParallelDisplayPreTriangulationPreservesStatsAndHandlesCacheDenial() {
        var doc = DocumentSnapshot.makeEmpty(name: "TwoColdMeshes")
        let m1 = MeshHandle.cube(size: SIMD3(1, 1, 1))
        let m2 = MeshHandle.uvSphere(radius: 0.5, segments: 12, rings: 8)
        doc.meshes[m1.meshID] = m1
        doc.meshes[m2.meshID] = m2
        for (idx, mid) in [m1.meshID, m2.meshID].enumerated() {
            let obj = SceneObject(
                name: "Obj\(idx)",
                collectionID: doc.rootCollectionID,
                transform: Transform(translation: SIMD3(Double(idx) * 3, 0, 0)),
                kind: .mesh(MeshObjectData(meshID: mid))
            )
            doc.objects[obj.id] = obj
            doc.objectOrder.append(obj.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
        }

        let evaluator = SceneEvaluator()
        let cold = evaluator.evaluate(snapshot: doc, frame: 0, quality: .viewport)
        XCTAssertEqual(cold.stats.displayTriangulations, 2)
        XCTAssertEqual(cold.stats.displayCacheHits, 0)
        XCTAssertGreaterThan(cold.stats.allocatedDisplayBytes, 0)

        let warm = evaluator.evaluate(snapshot: doc, frame: 0, quality: .viewport)
        XCTAssertEqual(warm.stats.displayTriangulations, 0)
        XCTAssertEqual(warm.stats.displayCacheHits, 2)

        // When cache is disabled (maxCacheBytes == 0), pre-triangulation must still report exact stats and not fail.
        let uncachedEval = SceneEvaluator(maxCacheBytes: 0)
        let denied = uncachedEval.evaluate(snapshot: doc, frame: 0, quality: .viewport)
        XCTAssertEqual(denied.stats.displayTriangulations, 2)
        XCTAssertEqual(denied.stats.displayCacheHits, 0)
        XCTAssertGreaterThan(denied.stats.allocatedDisplayBytes, 0)
    }
}

final class MeshPreviewResidencyTests: XCTestCase {
    private func fixture(count: Int = 1, shape: Bool = false) throws -> TransactionHistory {
        var doc = DocumentSnapshot.makeEmpty()
        var centers = [UInt64]()
        for i in 0..<count {
            let plane = MeshHandle.plane(segX: 8, segZ: 8)
            let x = Double(i + 2)
            let mesh = try plane.applyTransform(Transform(translation: [x, 0, 0]).matrix).get().mesh
            let modifiers: [ModifierSpec] = [
                .init(kind: .mirror(axis: .x, weldCenter: false, weldTolerance: 0.001, bisect: false)),
                .init(kind: .subdivide(levels: 1, viewportLevels: 1, preserveBoundaries: true)),
                .init(kind: .array(count: 2, offset: [10, 0, 0], rotationDegrees: .zero, scale: .one))
            ]
            var data = MeshObjectData(meshID: mesh.meshID, modifiers: modifiers)
            if shape {
                data.shapeKeys = [ShapeKey(name: "Lift", weight: 0.6, vertexDeltas: [mesh.vertices[40].id: [0, 0.15, 0]])]
            }
            let obj = SceneObject(name: "Grid", collectionID: doc.rootCollectionID, kind: .mesh(data))
            doc.objects[obj.id] = obj
            doc.objectOrder.append(obj.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(obj.id)
            doc.meshes[mesh.meshID] = mesh
            centers.append(mesh.vertices[40].id)
        }
        var selection = SelectionState(mode: .edit, domain: .vertex, selectedObjectIDs: doc.objectOrder,
                                       activeObjectID: doc.objectOrder.first)
        for (id, vertex) in zip(doc.objectOrder, centers) {
            var components = MeshComponentSelection()
            components.vertices = [vertex]
            selection.setComponents(components, for: id)
        }
        return TransactionHistory(initialSnapshot: doc, initialSelection: selection)
    }

    private func solve(_ history: TransactionHistory, _ evaluator: SceneEvaluator) -> RenderPacket {
        evaluator.evaluate(snapshot: history.effectiveSnapshot, frame: 0, selection: history.effectiveSelection,
                           meshPreview: history.hasMeshPreview)
    }

    @MainActor private func move(_ history: TransactionHistory, step: Int) throws {
        let delta = SIMD3<Double>(Double(step) / 512, 0, 0)
        try MeshEditOperation.transform(.init(.move(delta), pivot: .zero)).preview(in: history)
        XCTAssertTrue(history.hasMeshPreview)
    }

    @MainActor func testShapeKeyPreviewReusesCommittedAndTransientDeformations() throws {
        for commit in [false, true] {
            let history = try fixture(shape: true), broker = ResourceBroker()
            let evaluator = SceneEvaluator(mode: .differential, resourceBroker: broker)
            let original = solve(history, evaluator)
            let baseline = broker.usage(for: original.documentID).cacheBytes
            XCTAssertEqual(solve(history, evaluator).stats.deformationCacheHits, 1)
            try history.beginPreview(label: "Drag").get()
            for step in 1...3 {
                try move(history, step: step)
                let preview = solve(history, evaluator)
                XCTAssertEqual(preview.stats.deformationEvaluations, 1)
                XCTAssertTrue(preview.stats.replayDifferences.isEmpty)
                XCTAssertEqual(preview.stats.estimatedCacheBytes, broker.usage(for: original.documentID).cacheBytes)
                XCTAssertEqual(solve(history, evaluator).stats.deformationCacheHits, 1)
            }
            if commit { XCTAssertTrue(history.commitPreview().isCommitted) }
            else { history.cancelPreview() }
            let final = solve(history, evaluator)
            XCTAssertEqual(final.stats.deformationCacheHits, 1)
            XCTAssertEqual(final.stats.deformationEvaluations, 0)
            XCTAssertTrue(final.stats.replayDifferences.isEmpty)
            XCTAssertEqual(solve(history, evaluator).stats.deformationCacheHits, 1)
            XCTAssertEqual(final.stats.estimatedCacheBytes, broker.usage(for: original.documentID).cacheBytes)
            if !commit {
                XCTAssertTrue(final.differences(from: original).isEmpty)
                XCTAssertEqual(final.stats.estimatedCacheBytes, baseline)
            }
            evaluator.clearCaches()
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }

    @MainActor private func overlap(_ snapshots: [DocumentSnapshot], selection: SelectionState,
                                    evaluator: SceneEvaluator) async -> [(Int, RenderPacket)] {
        await withTaskGroup(of: (Int, RenderPacket).self) { group in
            for (index, snapshot) in snapshots.enumerated() {
                group.addTask { (index, evaluator.evaluate(snapshot: snapshot, selection: selection, meshPreview: true)) }
            }
            var packets = [(Int, RenderPacket)]()
            for await packet in group { packets.append(packet) }
            return packets
        }
    }

    @MainActor func testOverlappingShapePreviewsShareEachDeformation() async throws {
        let history = try fixture(shape: true), broker = ResourceBroker()
        let evaluator = SceneEvaluator(maxConcurrentBranches: 2, resourceBroker: broker)
        let original = solve(history, evaluator)
        try history.beginPreview(label: "Drag").get()
        for step in 1...2 {
            try move(history, step: step)
            let snapshot = history.effectiveSnapshot, selection = history.effectiveSelection
            let reference = solve(history, SceneEvaluator(mode: .reference))
            let packets = await overlap(Array(repeating: snapshot, count: 24), selection: selection, evaluator: evaluator).map(\.1)
            XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.deformationEvaluations }, 1, "Step \(step)")
            XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.deformationCacheHits }, 23, "Step \(step)")
            XCTAssertTrue(packets.allSatisfy { $0.differences(from: reference).isEmpty })
            XCTAssertEqual(solve(history, evaluator).stats.deformationCacheHits, 1)
        }
        history.cancelPreview()
        let restored = solve(history, evaluator)
        XCTAssertTrue(restored.differences(from: original).isEmpty)
        XCTAssertEqual(restored.stats.deformationCacheHits, 1)
        XCTAssertEqual(broker.snapshot.usage.cacheBytes, original.stats.estimatedCacheBytes)
        evaluator.clearCaches()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    @MainActor func testOverlappingShapePreviewsKeepTheNewestInput() async throws {
        let history = try fixture(shape: true), broker = ResourceBroker()
        let evaluator = SceneEvaluator(maxConcurrentBranches: 2, resourceBroker: broker)
        _ = solve(history, evaluator)
        try history.beginPreview(label: "Drag").get()
        try move(history, step: 1)
        let first = history.effectiveSnapshot
        try move(history, step: 2)
        let second = history.effectiveSnapshot, selection = history.effectiveSelection
        let snapshots = (0..<24).map { $0.isMultiple(of: 2) ? first : second }
        let packets = await overlap(snapshots, selection: selection, evaluator: evaluator)
        // Admission order can differ from both task creation and completion order.
        let (index, newest) = try XCTUnwrap(packets.max { $0.1.packetSerial < $1.1.packetSerial })
        let reference = SceneEvaluator(mode: .reference).evaluate(snapshot: snapshots[index], selection: selection)
        XCTAssertTrue(newest.differences(from: reference).isEmpty)
        let repeatPacket = evaluator.evaluate(snapshot: snapshots[index], selection: selection, meshPreview: true)
        XCTAssertEqual(repeatPacket.stats.deformationCacheHits, 1)
        XCTAssertTrue(repeatPacket.differences(from: reference).isEmpty)
        broker.setPressure(.critical)
        XCTAssertTrue(solve(history, evaluator).differences(from: solve(history, SceneEvaluator(mode: .reference))).isEmpty)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    @MainActor func testShapeKeyReplacementFitsExactlyOnePreview() throws {
        let history = try fixture(shape: true)
        let probe = SceneEvaluator()
        _ = solve(history, probe)
        try history.beginPreview(label: "Size one preview").get()
        try move(history, step: 1)
        var limits = ResourceRequest.systemLimits
        limits.cacheBytes = solve(history, probe).stats.estimatedCacheBytes
        history.cancelPreview()
        probe.clearCaches()

        let broker = ResourceBroker(limits: limits)
        let evaluator = SceneEvaluator(resourceBroker: broker)
        _ = solve(history, evaluator)
        try history.beginPreview(label: "Drag").get()
        for step in 1...3 {
            try move(history, step: step)
            let preview = solve(history, evaluator)
            XCTAssertEqual(preview.stats.estimatedCacheBytes, limits.cacheBytes)
            XCTAssertEqual(preview.stats.estimatedCacheBytes, broker.snapshot.usage.cacheBytes)
        }
        XCTAssertTrue(history.commitPreview().isCommitted)
        let final = solve(history, evaluator)
        XCTAssertEqual(final.stats.deformationCacheHits, 1)
        XCTAssertEqual(final.stats.meshCacheHits, 1)
        XCTAssertEqual(final.stats.displayCacheHits, 2)
        XCTAssertLessThanOrEqual(broker.snapshot.highWater.cacheBytes, limits.cacheBytes)
        evaluator.clearCaches()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    @MainActor func testCancelRestoresCommittedWorkingSet() throws {
        let history = try fixture(), broker = ResourceBroker()
        let evaluator = SceneEvaluator(maxCacheBytes: 5 << 20, resourceBroker: broker)
        let original = solve(history, evaluator)
        let baseline = evaluator.cacheSummary()
        XCTAssertEqual(solve(history, evaluator).stats.meshCacheHits, 1)
        try history.beginPreview(label: "Drag").get()
        XCTAssertFalse(history.hasMeshPreview)
        for step in 1...12 {
            try move(history, step: step)
            let packet = solve(history, evaluator)
            XCTAssertFalse(packet.hasBlockingErrors)
            XCTAssertEqual(packet.stats.meshEvaluations, 1)
            XCTAssertEqual(evaluator.cacheSummary().cachedStackCount, baseline.cachedStackCount + 1)
            XCTAssertEqual(evaluator.cacheSummary().cachedDisplayCount, baseline.cachedDisplayCount + 2)
            XCTAssertEqual(packet.stats.estimatedCacheBytes, broker.usage(for: original.documentID).cacheBytes)
        }
        let repeatPacket = solve(history, evaluator)
        XCTAssertEqual(repeatPacket.stats.meshCacheHits, 1)
        XCTAssertEqual(repeatPacket.stats.displayCacheHits, 2)
        history.cancelPreview()
        let restored = solve(history, evaluator)
        XCTAssertEqual(restored.stats.meshCacheHits, 1)
        XCTAssertEqual(restored.stats.displayCacheHits, 2)
        XCTAssertTrue(restored.differences(from: original).isEmpty)
        XCTAssertEqual(restored.stats.estimatedCacheBytes, baseline.estimatedCacheBytes)
        XCTAssertEqual(broker.usage(for: original.documentID).cacheBytes, baseline.estimatedCacheBytes)
        evaluator.clearCaches()
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
    }

    @MainActor func testTwoMeshCommitUndoAndRedoReuse() throws {
        let history = try fixture(count: 2)
        let evaluator = SceneEvaluator(maxCacheBytes: 8 << 20, mode: .differential)
        let original = solve(history, evaluator)
        try history.beginPreview(label: "Drag").get()
        for i in 1...6 {
            try move(history, step: i)
            let preview = solve(history, evaluator)
            XCTAssertEqual(preview.stats.meshEvaluations, 2)
            XCTAssertTrue(preview.stats.replayDifferences.isEmpty)
        }
        XCTAssertTrue(history.commitPreview().isCommitted)
        XCTAssertFalse(history.hasMeshPreview)
        let committed = solve(history, evaluator)
        XCTAssertEqual(committed.stats.meshCacheHits, 2)
        XCTAssertEqual(committed.stats.displayCacheHits, 4)
        _ = try history.undo().get()
        let undone = solve(history, evaluator)
        XCTAssertEqual(undone.stats.meshCacheHits, 2)
        XCTAssertEqual(undone.instances.map(\.contentKey), original.instances.map(\.contentKey))
        _ = try history.redo().get()
        let redone = solve(history, evaluator)
        XCTAssertEqual(redone.stats.meshCacheHits, 2)
        XCTAssertEqual(redone.instances.map(\.contentKey), committed.instances.map(\.contentKey))
    }

    @MainActor func testConcurrentPreviewSharesOneBuildAndStaysDocumentScoped() async throws {
        let a = try fixture(), b = try fixture()
        let evaluator = SceneEvaluator(maxConcurrentBranches: 2)
        _ = solve(a, evaluator)
        _ = solve(b, evaluator)
        try a.beginPreview(label: "Drag").get()
        try b.beginPreview(label: "Drag").get()
        try move(a, step: 1)
        try move(b, step: 2)
        let snapshot = a.effectiveSnapshot, selection = a.effectiveSelection
        let packets = await withTaskGroup(of: RenderPacket.self) { group in
            for _ in 0..<24 {
                group.addTask { evaluator.evaluate(snapshot: snapshot, selection: selection, meshPreview: true) }
            }
            var packets = [RenderPacket]()
            for await packet in group { packets.append(packet) }
            return packets
        }
        XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.meshEvaluations }, 1)
        XCTAssertEqual(packets.reduce(0) { $0 + $1.stats.displayTriangulations }, 2)
        let session = ScenePreviewSession(evaluator: evaluator)
        var published = false
        let task = session.submit(snapshot: b.effectiveSnapshot, frame: 0, selection: b.effectiveSelection,
                                  history: b) { _ in published = true }
        await task?.value
        XCTAssertTrue(published)
        a.cancelPreview()
        XCTAssertEqual(solve(a, evaluator).stats.meshCacheHits, 1)
        XCTAssertEqual(solve(b, evaluator).stats.meshCacheHits, 1)
        b.cancelPreview()
        XCTAssertEqual(solve(b, evaluator).stats.meshCacheHits, 1)
        XCTAssertEqual(evaluator.cacheSummary().cachedStackCount, 6)
    }

    @MainActor func testTightBrokerReusesReplacementOnCommitAndRestoresBaseOnCancel() throws {
        // Two meshes also exercise parallel display triangulation.
        for (count, commit) in [(1, false), (1, true), (2, true)] {
            let history = try fixture(count: count)
            var limits = ResourceRequest.systemLimits
            limits.cacheBytes = count * (5 << 19) // 2.5 MiB per object fits the base and one preview.
            let broker = ResourceBroker(limits: limits)
            let evaluator = SceneEvaluator(maxCacheBytes: 5 << 20, resourceBroker: broker)
            let original = solve(history, evaluator)
            let base = original.stats.estimatedCacheBytes
            try history.beginPreview(label: "Drag").get()
            try move(history, step: 1)
            let first = solve(history, evaluator)
            let resident = first.stats.estimatedCacheBytes
            XCTAssertLessThan(resident, limits.cacheBytes)
            XCTAssertGreaterThan(resident + (resident - base), limits.cacheBytes)
            try move(history, step: 2)
            let replacement = solve(history, evaluator)
            XCTAssertNotEqual(replacement.instances.first?.contentKey, first.instances.first?.contentKey)
            XCTAssertEqual(replacement.stats.estimatedCacheBytes, resident)
            XCTAssertEqual(broker.snapshot.usage.cacheBytes, resident)
            XCTAssertTrue(replacement.differences(from: solve(history, SceneEvaluator(mode: .reference))).isEmpty)

            if commit {
                // Repeating the preview before commit could warm a missing entry.
                XCTAssertTrue(history.commitPreview().isCommitted)
            } else {
                let unchanged = solve(history, evaluator)
                XCTAssertEqual(unchanged.stats.meshCacheHits, count)
                XCTAssertEqual(unchanged.stats.displayCacheHits, 2 * count)
                history.cancelPreview()
            }
            XCTAssertFalse(history.hasMeshPreview)
            let restored = solve(history, evaluator)
            let expected = commit ? replacement : original
            XCTAssertEqual(restored.instances.map(\.contentKey), expected.instances.map(\.contentKey))
            XCTAssertEqual(restored.stats.meshCacheHits, count)
            XCTAssertEqual(restored.stats.displayCacheHits, 2 * count)
            XCTAssertEqual(restored.stats.estimatedCacheBytes, commit ? resident : base)
            XCTAssertTrue(restored.differences(from: solve(history, SceneEvaluator(mode: .reference))).isEmpty)
            XCTAssertLessThanOrEqual(broker.snapshot.highWater.cacheBytes, limits.cacheBytes)
            evaluator.clearCaches()
            XCTAssertEqual(broker.snapshot.activeLeases, 0)
        }
    }

    @MainActor func testTightBudgetAndPressure() throws {
        let history = try fixture(), broker = ResourceBroker()
        let evaluator = SceneEvaluator(resourceBroker: broker)
        let original = solve(history, evaluator)
        evaluator.maxCacheBytes = original.stats.estimatedCacheBytes
        try history.beginPreview(label: "Drag").get()
        try move(history, step: 1)
        let preview = solve(history, evaluator)
        XCTAssertLessThanOrEqual(preview.stats.estimatedCacheBytes, evaluator.maxCacheBytes)
        XCTAssertNotEqual(preview.instances.first?.contentKey, original.instances.first?.contentKey)
        history.cancelPreview()
        XCTAssertEqual(solve(history, evaluator).stats.meshCacheHits, 1)
        try history.beginPreview(label: "Drag").get()
        try move(history, step: 2)
        broker.setPressure(.critical)
        XCTAssertFalse(solve(history, evaluator).hasBlockingErrors)
        XCTAssertEqual(broker.snapshot.activeLeases, 0)
        XCTAssertEqual(evaluator.cacheSummary().estimatedCacheBytes, 0)
    }
}
