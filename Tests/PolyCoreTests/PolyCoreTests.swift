import XCTest
import simd
@testable import PolyCore
import PolyAutomation

final class PolyCoreTests: XCTestCase {

    // MARK: - Identifiers & Units (SCN-01 / SCN-04)

    func testEntityIDCodableAndComparable() throws {
        let a = ObjectID(uuidString: "00000000-0000-0000-0000-000000000001")!
        let b = ObjectID(uuidString: "00000000-0000-0000-0000-000000000002")!
        XCTAssertLessThan(a, b)

        let encoded = try JSONEncoder().encode(a)
        let jsonString = String(data: encoded, encoding: .utf8)
        XCTAssertEqual(jsonString, "\"00000000-0000-0000-0000-000000000001\"")
        let decoded = try JSONDecoder().decode(ObjectID.self, from: encoded)
        XCTAssertEqual(decoded, a)

        let roundTripBytes = ObjectID(bytes16: a.bytes16)
        XCTAssertEqual(roundTripBytes, a)
    }

    func testLengthUnitParsingAndFormatting() {
        XCTAssertEqual(LengthUnit.parse("100 cm") ?? -1, 1.0, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.parse("1 m") ?? -1, 1.0, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.parse("1000mm") ?? -1, 1.0, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.parse("-25.5 cm") ?? 0, -0.255, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.parse("2.5", defaultUnit: .centimeters) ?? 0, 0.025, accuracy: 1e-12)
        XCTAssertEqual(LengthUnit.parse("+0.5m") ?? 0, 0.5, accuracy: 1e-12)

        // Invalid inputs return nil
        XCTAssertNil(LengthUnit.parse(""))
        XCTAssertNil(LengthUnit.parse("abc"))
        XCTAssertNil(LengthUnit.parse("10 km"))
        XCTAssertNil(LengthUnit.parse("NaN"))
        XCTAssertNil(LengthUnit.parse("inf m"))
        XCTAssertNil(LengthUnit.parse("1.2.3 m"))
        XCTAssertNil(LengthUnit.parse("10 cm mm"))

        XCTAssertEqual(LengthUnit.centimeters.format(1.0), "100 cm")
        XCTAssertEqual(LengthUnit.millimeters.format(0.25), "250 mm")
        XCTAssertEqual(LengthUnit.meters.format(2.0), "2 m")
    }

    // MARK: - Transform, Reparent & CameraMath (T05 / SCN-01)

    func testTransformCompositionAndDecomposition() throws {
        let t = Transform(
            translation: SIMD3<Double>(3.5, -1.25, 7.0),
            rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(25, -40, 60)),
            scale: SIMD3<Double>(2.0, 0.5, 3.0)
        )
        let mat = t.matrix

        // Verify T * R * S on an arbitrary point
        let p = SIMD3<Double>(1.0, -2.0, 0.5)
        let scaled = SIMD3<Double>(p.x * t.scale.x, p.y * t.scale.y, p.z * t.scale.z)
        let expected = t.rotation.rotate(scaled) + t.translation
        let actual = mat.transformPoint(p)
        XCTAssertLessThan(simd_distance(expected, actual), 1e-12)

        // Decompose round-trip
        let decomposed = try Transform.decompose(matrix: mat)
        XCTAssertLessThan(simd_distance(decomposed.translation, t.translation), 1e-11)
        XCTAssertLessThan(simd_distance(decomposed.scale, t.scale), 1e-11)
        XCTAssertLessThan(decomposed.rotation.angularDistanceDegrees(to: t.rotation), 1e-9)
    }

    func testReparentPreserves2mCubeCornersWithin1Micrometer() throws {
        // Parent with arbitrary rotation and uniform scale
        let parent = Transform(
            translation: SIMD3<Double>(2.5, -1.0, 4.0),
            rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(33.0, 57.0, -21.0)),
            scale: SIMD3<Double>(1.75, 1.75, 1.75)
        )
        let childOriginal = Transform(
            translation: SIMD3<Double>(-0.5, 2.0, 1.5),
            rotation: Quatd.fromEulerXYZDegrees(SIMD3<Double>(-15.0, 42.0, 80.0)),
            scale: SIMD3<Double>(1.0, 2.0, 0.5)
        )

        let childWorldBefore = childOriginal.matrix
        let newLocal = try Transform.reparent(worldMatrix: childWorldBefore, newParentWorld: parent.matrix)
        let childWorldAfter = parent.matrix * newLocal.matrix

        // Check all 8 corners of a 2m cube ([-1, +1]^3)
        let coords: [Double] = [-1.0, 1.0]
        for x in coords {
            for y in coords {
                for z in coords {
                    let corner = SIMD3<Double>(x, y, z)
                    let before = childWorldBefore.transformPoint(corner)
                    let after = childWorldAfter.transformPoint(corner)
                    XCTAssertLessThan(simd_distance(before, after), 1e-6, "Corner drifted beyond 1 µm")
                }
            }
        }
    }

    func testTransformRejectsShearZeroScaleAndNonFinite() {
        // Non-uniformly scaled parent + rotated child produces unrepresentable shear on reparent
        let nonUniformParent = Transform(
            translation: .zero,
            rotation: .identity,
            scale: SIMD3<Double>(2.0, 1.0, 1.0)
        )
        let rotatedChild = Transform(
            translation: SIMD3<Double>(1, 0, 0),
            rotation: Quatd(axis: SIMD3<Double>(0, 0, 1), angleDegrees: 45.0),
            scale: SIMD3<Double>(1, 1, 1)
        )
        XCTAssertThrowsError(try Transform.reparent(worldMatrix: rotatedChild.matrix, newParentWorld: nonUniformParent.matrix)) { err in
            guard case TransformError.unrepresentableShear = err else {
                return XCTFail("Expected unrepresentableShear, got \(err)")
            }
            XCTAssertTrue(err.localizedDescription.contains("Apply"))
        }

        // Zero / tiny scale rejected
        let tinyScale = Transform(translation: .zero, rotation: .identity, scale: SIMD3<Double>(1.0, 1e-7, 1.0))
        XCTAssertThrowsError(try tinyScale.validate()) { err in
            guard case TransformError.degenerateScale = err else {
                return XCTFail("Expected degenerateScale, got \(err)")
            }
        }

        // Non-finite rejected
        let nanTransform = Transform(translation: SIMD3<Double>(.nan, 0, 0))
        XCTAssertThrowsError(try nanTransform.validate()) { err in
            guard case TransformError.nonFiniteValues = err else {
                return XCTFail("Expected nonFiniteValues, got \(err)")
            }
        }
    }

    func testCameraMathMetalNDCAndUnproject() {
        let eye = SIMD3<Double>(0, 3, 11)
        let target = SIMD3<Double>(0, 3, 0)
        let view = CameraMath.lookAt(eye: eye, target: target)
        let camTransform = CameraMath.cameraWorldTransform(eye: eye, target: target)

        // Camera world matrix inverse equals lookAt view matrix
        let composed = view * camTransform.matrix
        XCTAssertLessThan(simd_length(composed.columns.3 - SIMD4<Double>(0, 0, 0, 1)), 1e-12)

        // Perspective projection maps near (-0.5) to NDC z = 0 and far (-100) to NDC z = 1
        let proj = CameraMath.perspective(focalLengthMM: 28.0, aspectRatio: 16.0 / 9.0, near: 0.5, far: 100.0)
        let nearClip = proj * SIMD4<Double>(0, 0, -0.5, 1)
        let farClip = proj * SIMD4<Double>(0, 0, -100.0, 1)
        XCTAssertEqual(nearClip.z / nearClip.w, 0.0, accuracy: 1e-12)
        XCTAssertEqual(farClip.z / farClip.w, 1.0, accuracy: 1e-12)

        // Project & unproject round-trip
        let vp = proj * view
        let invVP = vp.inverse
        let viewport = SIMD2<Double>(1920, 1080)
        let worldPt = SIMD3<Double>(1.2, 4.5, -2.0)
        guard let screen = CameraMath.project(worldPoint: worldPt, viewProjection: vp, viewportSize: viewport),
              let unproj = CameraMath.unproject(screenPoint: SIMD2<Double>(screen.x, screen.y), ndcDepth: screen.z, inverseViewProjection: invVP, viewportSize: viewport)
        else {
            return XCTFail("Project/unproject failed")
        }
        XCTAssertLessThan(simd_distance(worldPt, unproj), 1e-9)
    }

    // MARK: - TimeClock (T15 / ANIM-01)

    func testTimeClockExactRatesAnd23FPSOneHourDrift() {
        XCTAssertEqual(TimeClock.ticksPerSecond, 27_720_000)

        // Exact integer division for all common rates
        let exactRates = [24, 25, 30, 48, 50, 60, 90, 120]
        for fps in exactRates {
            XCTAssertEqual(TimeClock.ticksPerSecond % Int64(fps), 0)
            let ticksForOneSecond = TimeClock.frameToTicks(frame: fps, fps: fps)
            XCTAssertEqual(ticksForOneSecond, TimeClock.ticksPerSecond)
            let ticksForOneFrame = TimeClock.frameToTicks(frame: 1, fps: fps)
            XCTAssertEqual(ticksForOneFrame * Int64(fps), TimeClock.ticksPerSecond)
        }

        // 23 fps over 1 hour = 82,800 frames: error <= 0.5 tick everywhere, zero drift at 3600s
        let fps = 23
        let oneHourFrames = 23 * 3600
        XCTAssertEqual(oneHourFrames, 82_800)
        XCTAssertEqual(TimeClock.frameToTicks(frame: oneHourFrames, fps: fps), Int64(3600) * TimeClock.ticksPerSecond)

        for frame in 0...oneHourFrames {
            let ticks = TimeClock.frameToTicks(frame: frame, fps: fps)
            // Exact rational error in ticks: |ticks - frame * 27_720_000 / 23| <= 0.5
            // Equivalent integer check: |ticks * 23 - frame * 27_720_000| * 2 <= 23
            let scaledActual = Int64(ticks) * Int64(fps)
            let scaledExact = Int64(frame) * TimeClock.ticksPerSecond
            let diff = abs(scaledActual - scaledExact)
            XCTAssertLessThanOrEqual(diff * 2, Int64(fps), "Drift exceeded 0.5 tick at frame \(frame)")
        }
    }

    // MARK: - Reducer & TransactionHistory (T01 / T05 / T15)

    func testSemanticHashIndependentOfDocumentIDAndGeneration() {
        var docA = DocumentSnapshot.makeEmpty(name: "TestScene")
        var docB = docA
        docB.documentID = DocumentID()
        docB.generation = 42
        docB.revision = 99
        XCTAssertEqual(docA.semanticHash(), docB.semanticHash())

        docA.displayUnit = .centimeters
        XCTAssertNotEqual(docA.semanticHash(), docB.semanticHash())
    }

    func test100InterleavedEditsPreviewCancelUndoRedoAndDirtyFlags() throws {
        // Two independent document sessions (default empty + populated with empty objects)
        let rootA = DocumentSnapshot.makeEmpty(name: "DocA")
        let rootB = DocumentSnapshot.makeEmpty(name: "DocB")

        let historyA = TransactionHistory(initialSnapshot: rootA)
        let historyB = TransactionHistory(initialSnapshot: rootB)

        XCTAssertFalse(historyA.isDirty)
        XCTAssertFalse(historyB.isDirty)

        // Add an object to DocA (DocB remains clean)
        let objID = ObjectID()
        let emptyObj = SceneObject(
            id: objID,
            name: "Actor",
            collectionID: rootA.rootCollectionID,
            kind: .empty
        )
        XCTAssertTrue(historyA.commit(command: .addObject(object: emptyObj)).isCommitted)
        XCTAssertTrue(historyA.isDirty)
        XCTAssertFalse(historyB.isDirty)

        // Mark DocA saved at current revision
        historyA.markSaved(revision: historyA.currentSnapshot.revision)
        XCTAssertFalse(historyA.isDirty)

        // Selection change alone never marks dirty
        var sel = historyA.currentSelection
        sel.cursor3D = SIMD3<Double>(1, 2, 3)
        historyA.updateSelection(sel)
        XCTAssertFalse(historyA.isDirty)

        var recordedHashes: [String] = [historyA.currentSnapshot.semanticHash()]
        var recordedSelections: [SelectionState] = [historyA.currentSelection]

        // 100 interleaved transforms and renames
        for i in 1...100 {
            let cmd: DocumentCommand
            if i % 2 == 1 {
                let t = Transform(translation: SIMD3<Double>(Double(i) * 0.1, 0, 0))
                cmd = .setTransform(objectID: objID, transform: t)
            } else {
                cmd = .renameObject(objectID: objID, newName: "Actor_\(i)")
            }
            let result = historyA.commit(command: cmd)
            XCTAssertTrue(result.isCommitted)
            recordedHashes.append(historyA.currentSnapshot.semanticHash())
            recordedSelections.append(historyA.currentSelection)
        }
        XCTAssertEqual(historyA.undoCount, 101)
        XCTAssertTrue(historyA.isDirty)

        // Preview begin -> update -> cancel restores exact hash, selection, and dirty state
        let hashBeforePreview = historyA.currentSnapshot.semanticHash()
        let selBeforePreview = historyA.currentSelection
        XCTAssertNoThrow(try historyA.beginPreview(label: "Move Preview").get())
        XCTAssertNoThrow(try historyA.updatePreview(command: .setTransform(objectID: objID, transform: Transform(translation: SIMD3<Double>(99, 99, 99)))).get())
        // Committed snapshot must NOT reflect preview
        XCTAssertEqual(historyA.committedSnapshot.semanticHash(), hashBeforePreview)
        XCTAssertNotEqual(historyA.effectiveSnapshot.semanticHash(), hashBeforePreview)
        historyA.cancelPreview()
        XCTAssertFalse(historyA.hasActivePreview)
        XCTAssertEqual(historyA.currentSnapshot.semanticHash(), hashBeforePreview)
        XCTAssertEqual(historyA.currentSelection, selBeforePreview)

        // Undo all 100 edits and check exact hash & selection at every step
        for i in stride(from: 99, through: 0, by: -1) {
            XCTAssertNoThrow(try historyA.undo().get())
            XCTAssertEqual(historyA.currentSnapshot.semanticHash(), recordedHashes[i])
            XCTAssertEqual(historyA.currentSelection, recordedSelections[i])
        }
        // Back at saved revision -> clean again!
        XCTAssertFalse(historyA.isDirty)

        // Redo all 100 edits and check exact hash & selection
        for i in 1...100 {
            XCTAssertNoThrow(try historyA.redo().get())
            XCTAssertEqual(historyA.currentSnapshot.semanticHash(), recordedHashes[i])
            XCTAssertEqual(historyA.currentSelection, recordedSelections[i])
        }
        XCTAssertTrue(historyA.isDirty)

        // Undo 1 step, commit a new edit -> redo stack cleared
        XCTAssertNoThrow(try historyA.undo().get())
        XCTAssertTrue(historyA.canRedo)
        XCTAssertTrue(historyA.commit(command: .renameObject(objectID: objID, newName: "Branched")).isCommitted)
        XCTAssertFalse(historyA.canRedo)
    }

    func testPositionHistoryFitsWithoutRetainingConnectivityTwice() throws {
        let scene = DocumentSnapshot.makeDefault()
        let owner = try XCTUnwrap(scene.objectOrder.first)
        let id = try XCTUnwrap(scene.objects[owner]?.kind.meshData?.meshID)
        let mesh = try XCTUnwrap(scene.meshes[id])
        let points = mesh.vertices.map { SIMD3<Double>(pgVec3d: $0.position) + SIMD3(0, 0, 0.015) }
        let moved = try XCTUnwrap(mesh.deformed(to: points))
        let edit = DocumentCommand.replaceMesh(meshID: id, newMesh: moved, label: "Move vertices")
        let initial = scene.semanticHash()
        let history = TransactionHistory(initialSnapshot: scene, budgetBytes: 2048)
        guard case .committed(_, _, let result) = history.commit(command: edit) else {
            return XCTFail("The position pair should fit")
        }
        XCTAssertGreaterThan(result.estimatedDeltaBytes, history.budgetBytes)
        XCTAssertLessThanOrEqual(history.totalHistoryBytes, history.budgetBytes)
        let end = history.currentSnapshot.semanticHash()
        XCTAssertNotEqual(initial, end)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), initial)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), end)
        let small = TransactionHistory(initialSnapshot: scene, budgetBytes: 512)
        guard case .requiresConfirmation = small.commit(command: edit) else {
            return XCTFail("Position history must respect the budget")
        }
        XCTAssertEqual(small.currentSnapshot.semanticHash(), initial)
    }

    func testHistoryBudgetEvictionAndOversizedEditWarning() {
        let empty = DocumentSnapshot.makeEmpty(name: "BudgetTest")
        // Small budget to deterministically exercise eviction & oversized edit warning
        let history = TransactionHistory(initialSnapshot: empty, budgetBytes: 4096)

        let objID = ObjectID()
        let obj = SceneObject(id: objID, name: "Item", collectionID: empty.rootCollectionID, kind: .empty)
        XCTAssertTrue(history.commit(command: .addObject(object: obj)).isCommitted)

        // Push 15 small edits (each ~512 bytes) -> oldest evicted to stay <= 4096 bytes
        var totalEvicted = 0
        for i in 1...15 {
            if case .committed(_, let evicted, _) = history.commit(command: .renameObject(objectID: objID, newName: "Item_\(i)")) {
                totalEvicted += evicted
            } else {
                XCTFail("Expected commit to succeed")
            }
        }
        XCTAssertGreaterThan(totalEvicted, 0)
        XCTAssertLessThanOrEqual(history.totalHistoryBytes, 4096)

        // Oversized image (> 4096 bytes) must trigger warning and NOT mutate state or drop undo
        let bigBytes = Data(repeating: 0xAB, count: 10_000)
        let bigImage = ImageResource(name: "Huge.png", format: .png, width: 64, height: 64, encodedBytes: bigBytes)
        let prevHash = history.currentSnapshot.semanticHash()
        let prevUndoCount = history.undoCount

        let warnResult = history.commit(command: .addImage(image: bigImage), policy: .warn)
        guard case .requiresConfirmation(let warning) = warnResult else {
            return XCTFail("Expected requiresConfirmation for oversized edit")
        }
        XCTAssertGreaterThan(warning.estimatedBytes, history.budgetBytes)
        XCTAssertEqual(history.currentSnapshot.semanticHash(), prevHash)
        XCTAssertEqual(history.undoCount, prevUndoCount)

        // Explicit "Save Copy and Continue" applies without silent drop
        let forceResult = history.commit(command: .addImage(image: bigImage), policy: .allowWithoutUndo)
        XCTAssertTrue(forceResult.isCommitted)
        XCTAssertNotNil(history.currentSnapshot.images[bigImage.id])
        XCTAssertEqual(history.undoCount, 0)
    }

    func testProtectedMaterialAndHierarchyCycleRejection() {
        let doc = DocumentSnapshot.makeEmpty(name: "Protections")
        let history = TransactionHistory(initialSnapshot: doc)

        let mat = MaterialResource(name: "Brass")
        XCTAssertTrue(history.commit(command: .createMaterial(material: mat)).isCommitted)

        let aID = ObjectID()
        let bID = ObjectID()
        let objA = SceneObject(id: aID, name: "A", collectionID: doc.rootCollectionID, kind: .empty)
        let objB = SceneObject(id: bID, name: "B", collectionID: doc.rootCollectionID, parentID: aID, kind: .empty)
        XCTAssertTrue(history.commit(command: .addObject(object: objA)).isCommitted)
        XCTAssertTrue(history.commit(command: .addObject(object: objB)).isCommitted)

        // Cycle A -> B when B is child of A must be rejected
        if case .failed(let err) = history.commit(command: .reparentObject(objectID: aID, newParentID: bID)) {
            guard case .hierarchyCycle = err else {
                return XCTFail("Expected hierarchyCycle, got \(err)")
            }
        } else {
            XCTFail("Expected cycle reparent to fail")
        }

        // Unreferenced material can be deleted, referenced material cannot
        let meshObjID = ObjectID()
        let meshID = MeshID()
        let cube = MeshHandle.cube(id: meshID)
        let meshObj = SceneObject(
            id: meshObjID,
            name: "Block",
            collectionID: doc.rootCollectionID,
            kind: .mesh(MeshObjectData(meshID: meshID, materialSlots: [mat.id]))
        )
        XCTAssertTrue(history.commit(command: .addObject(object: meshObj, mesh: cube, meshName: "Block")).isCommitted)

        if case .failed(let err) = history.commit(command: .deleteMaterial(materialID: mat.id)) {
            guard case .resourceInUse = err else {
                return XCTFail("Expected resourceInUse, got \(err)")
            }
        } else {
            XCTFail("Expected deleting referenced material to be blocked")
        }

        // Reassign slot to nil -> now delete succeeds
        XCTAssertTrue(history.commit(command: .assignMaterial(objectID: meshObjID, slotIndex: 0, materialID: nil)).isCommitted)
        XCTAssertTrue(history.commit(command: .deleteMaterial(materialID: mat.id)).isCommitted)
    }

    func testLinkedVsUniqueDuplicationAndMakeUniqueUndo() throws {
        let doc = DocumentSnapshot.makeDefault(name: "Instancing")
        let history = TransactionHistory(initialSnapshot: doc)

        let cubeID = try XCTUnwrap(doc.objectOrder.first)
        let originalMeshID = try XCTUnwrap(doc.objects[cubeID]?.kind.meshData?.meshID)
        XCTAssertEqual(history.currentSnapshot.meshInstanceCount(meshID: originalMeshID), 1)

        // Duplicate Linked -> shares base mesh
        let dupLinked = history.commit(command: .duplicateObjects(objectIDs: [cubeID], linked: true, offset: SIMD3<Double>(3, 0, 0)))
        guard case .committed(_, _, let linkedOutcome) = dupLinked, let linkedCopyID = linkedOutcome.createdObjectIDs.first else {
            return XCTFail("Linked duplicate failed")
        }
        XCTAssertEqual(history.currentSnapshot.meshInstanceCount(meshID: originalMeshID), 2)
        XCTAssertEqual(history.currentSnapshot.objects[linkedCopyID]?.kind.meshData?.meshID, originalMeshID)

        // Duplicate Unique -> gets distinct mesh ID
        let dupUnique = history.commit(command: .duplicateObjects(objectIDs: [cubeID], linked: false, offset: SIMD3<Double>(-3, 0, 0)))
        guard case .committed(_, _, let uniqueOutcome) = dupUnique, let uniqueCopyID = uniqueOutcome.createdObjectIDs.first else {
            return XCTFail("Unique duplicate failed")
        }
        XCTAssertEqual(history.currentSnapshot.meshInstanceCount(meshID: originalMeshID), 2)
        XCTAssertNotEqual(history.currentSnapshot.objects[uniqueCopyID]?.kind.meshData?.meshID, originalMeshID)

        // Make Unique on linked copy -> splits from shared mesh; Undo restores sharing!
        XCTAssertTrue(history.commit(command: .makeMeshUnique(objectID: linkedCopyID)).isCommitted)
        XCTAssertEqual(history.currentSnapshot.meshInstanceCount(meshID: originalMeshID), 1)
        XCTAssertNotEqual(history.currentSnapshot.objects[linkedCopyID]?.kind.meshData?.meshID, originalMeshID)

        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.meshInstanceCount(meshID: originalMeshID), 2)
        XCTAssertEqual(history.currentSnapshot.objects[linkedCopyID]?.kind.meshData?.meshID, originalMeshID)
    }

    func testAnimationKeyValidationCollisionsAndZeroCrossingScale() {
        let doc = DocumentSnapshot.makeEmpty(name: "AnimTest")
        let history = TransactionHistory(initialSnapshot: doc)

        let objID = ObjectID()
        let obj = SceneObject(id: objID, name: "Rotor", collectionID: doc.rootCollectionID, kind: .empty)
        XCTAssertTrue(history.commit(command: .addObject(object: obj)).isCommitted)

        let clip = AnimationClip(name: "Turn", fps: 24, startFrame: 0, endFrame: 47, terminalKeyFrame: 48)
        XCTAssertTrue(history.commit(command: .createClip(clip: clip)).isCommitted)

        // Positive scale key at frame 0, negative scale key at frame 12 -> must reject zero-crossing!
        let k0 = Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: .vec3(SIMD3<Double>(1, 1, 1)))
        let kNeg = Keyframe(tick: TimeClock.frameToTicks(frame: 12, fps: 24), value: .vec3(SIMD3<Double>(-1, 1, 1)))
        XCTAssertTrue(history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectScale(objID), keyframe: k0)).isCommitted)
        if case .failed(let err) = history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectScale(objID), keyframe: kNeg)) {
            guard case .scaleCrossesZero = err else {
                return XCTFail("Expected scaleCrossesZero, got \(err)")
            }
        } else {
            XCTFail("Expected zero-crossing scale keyframe to be rejected")
        }

        // Key collision on move rejected unless replaceCollisions == true
        let tk1 = Keyframe(tick: TimeClock.frameToTicks(frame: 0, fps: 24), value: .vec3(SIMD3<Double>(0, 0, 0)))
        let tk2 = Keyframe(tick: TimeClock.frameToTicks(frame: 10, fps: 24), value: .vec3(SIMD3<Double>(5, 0, 0)))
        XCTAssertTrue(history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectTranslation(objID), keyframe: tk1)).isCommitted)
        XCTAssertTrue(history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectTranslation(objID), keyframe: tk2)).isCommitted)

        let delta = TimeClock.frameToTicks(frame: 10, fps: 24)
        if case .failed(let err) = history.commit(command: .moveKeyframes(clipID: clip.id, keyIDs: [tk1.id], deltaTicks: delta, replaceCollisions: false)) {
            guard case .keyframeCollision = err else {
                return XCTFail("Expected keyframeCollision, got \(err)")
            }
        } else {
            XCTFail("Expected collision rejection")
        }

        // With replaceCollisions == true, move succeeds
        XCTAssertTrue(history.commit(command: .moveKeyframes(clipID: clip.id, keyIDs: [tk1.id], deltaTicks: delta, replaceCollisions: true)).isCommitted)

        // Scaling shares the collision rules, and an unrepresentable time fails instead of trapping
        XCTAssertTrue(history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectTranslation(objID), keyframe: tk2)).isCommitted)
        let late = Keyframe(tick: delta * 2, value: .vec3(SIMD3<Double>(1, 0, 0)))
        XCTAssertTrue(history.commit(command: .insertKeyframe(clipID: clip.id, target: .objectTranslation(objID), keyframe: late)).isCommitted)
        for (factor, replace) in [(0.5, false), (1e300, true)] {
            guard case .failed = history.commit(command: .scaleKeyframes(
                clipID: clip.id, keyIDs: [late.id], pivotTick: 0, factor: factor, replaceCollisions: replace)) else {
                return XCTFail("Expected scale by \(factor) to be rejected")
            }
        }
        XCTAssertTrue(history.commit(command: .scaleKeyframes(
            clipID: clip.id, keyIDs: [late.id], pivotTick: 0, factor: 0.5, replaceCollisions: true)).isCommitted)
        let moved = history.currentSnapshot.clips[clip.id]?.tracks.first { $0.target == .objectTranslation(objID) }?.keyframes
        XCTAssertEqual(moved?.map(\.id), [late.id])
        XCTAssertEqual(moved?.map(\.tick), [delta])

        // Animated reparent rejected
        let parentID = ObjectID()
        let parent = SceneObject(id: parentID, name: "Hub", collectionID: doc.rootCollectionID, kind: .empty)
        XCTAssertTrue(history.commit(command: .addObject(object: parent)).isCommitted)
        if case .failed(let err) = history.commit(command: .reparentObject(objectID: objID, newParentID: parentID)) {
            guard case .animatedReparentNotSupported = err else {
                return XCTFail("Expected animatedReparentNotSupported, got \(err)")
            }
        } else {
            XCTFail("Expected animated reparent rejection")
        }
    }

    // MARK: - Snapping (SCN-04)

    func testSnapEngineGridTargetsNormalAlignmentAndAxisConstraint() {
        // Grid snapping with 0.1m default & axis constraint
        let snapped = SnapEngine.snapToGrid(
            position: SIMD3<Double>(1.24, 2.36, -0.44),
            increment: 0.1,
            constraint: .axis(.x),
            referenceOrigin: SIMD3<Double>(0, 1, 0)
        )
        XCTAssertEqual(snapped.x, 1.2, accuracy: 1e-9)
        XCTAssertEqual(snapped.y, 1.0, accuracy: 1e-9)
        XCTAssertEqual(snapped.z, 0.0, accuracy: 1e-9)

        XCTAssertEqual(SnapEngine.snapAngleDegrees(13.0, increment: 5.0), 15.0, accuracy: 1e-9)
        let snappedScale = SnapEngine.snapScale(SIMD3<Double>(1.24, 0.01, -0.96), increment: 0.1)
        XCTAssertEqual(snappedScale.x, 1.2, accuracy: 1e-9)
        XCTAssertEqual(snappedScale.y, 0.1, accuracy: 1e-9)
        XCTAssertEqual(snappedScale.z, -1.0, accuracy: 1e-9)

        // Vertex / Edge / Face candidates within 10-pt screen radius + surface-normal alignment
        let faceNormal = SIMD3<Double>(1, 0, 0)
        let farVertex = SnapCandidate(
            kind: .vertex,
            worldPosition: SIMD3<Double>(5, 0, 0),
            screenPosition: SIMD2<Double>(200, 200) // > 10 pt away
        )
        let closeFace = SnapCandidate(
            kind: .faceSurface,
            worldPosition: SIMD3<Double>(2, 1, 0),
            worldNormal: faceNormal,
            screenPosition: SIMD2<Double>(104, 103) // 5 pt away
        )
        let settings = SnapSettings(
            enabled: true,
            targets: [.grid, .vertex, .edgeMidpoint, .faceSurface],
            alignToSurfaceNormal: true,
            screenRadiusPoints: 10.0
        )

        let hit = SnapEngine.findBestSnap(
            rawWorldPosition: SIMD3<Double>(2.2, 1.1, 0.0),
            cursorScreenPoint: SIMD2<Double>(100, 100),
            candidates: [farVertex, closeFace],
            settings: settings
        )
        XCTAssertEqual(hit?.targetKind, .faceSurface)
        XCTAssertEqual(hit?.snappedPosition, SIMD3<Double>(2, 1, 0))
        if let align = hit?.alignmentRotation {
            let rotatedUp = align.rotate(SIMD3<Double>(0, 1, 0))
            XCTAssertLessThan(simd_distance(rotatedUp, faceNormal), 1e-9)
        } else {
            XCTFail("Expected alignmentRotation for face surface snap")
        }
    }

    // MARK: - Keymap & CommandRegistry (UI-02)

    func testCommandPaletteAliasRespectsSavedBindingsAndScopeCollisions() throws {
        let registry = CommandRegistry.makeStandard()
        var map = Keymap.makeDefault(from: registry)
        let primary = KeyShortcut(key: "p", modifiers: [.command, .shift])
        let find = KeyShortcut(key: "k", modifiers: .command)
        let custom = KeyShortcut(key: "j", modifiers: [.control, .command])
        XCTAssertEqual(map.commandPaletteShortcuts, [find, primary])
        XCTAssertEqual(map.commandID(for: primary, activeScopes: [.global]), "app.commandPalette")
        XCTAssertEqual(map.commandID(for: find, activeScopes: [.viewport, .global]), "app.commandPalette")
        XCTAssertNil(map.commandID(for: find, activeScopes: [.viewport]))
        XCTAssertEqual(map.commandID(for: KeyShortcut(key: "k"), activeScopes: [.viewport, .global]), "animate.insertKey")

        try map.bind(commandID: "animate.insertKey", shortcut: find, in: .viewport)
        XCTAssertEqual(map.commandPaletteShortcuts, [primary])
        XCTAssertEqual(map.commandID(for: find, activeScopes: [.viewport, .global]), "animate.insertKey")
        XCTAssertNil(map.commandID(for: find, activeScopes: [.global]))
        map.resetToDefaults(using: registry)
        try map.bind(commandID: "app.commandPalette", shortcut: custom, in: .global)
        XCTAssertEqual(map.commandPaletteShortcuts, [custom])
        XCTAssertNil(map.commandID(for: find, activeScopes: [.global]))
        try map.bind(commandID: "app.commandPalette", shortcut: nil, in: .global)
        XCTAssertTrue(map.commandPaletteShortcuts.isEmpty)
        XCTAssertNil(map.commandID(for: primary, activeScopes: [.global]))
        XCTAssertNil(map.commandID(for: find, activeScopes: [.global]))
    }

    func testCommandPaletteSearchUsesCurrentKeysAndOmitsItselfOnlyInPalette() throws {
        let registry = CommandRegistry.makeStandard()
        var map = Keymap.makeDefault(from: registry)
        XCTAssertTrue(registry.search(query: "palette").contains { $0.id == "app.commandPalette" })
        for query in ["", "palette"] {
            XCTAssertFalse(registry.paletteResults(query: query, keymap: map).contains { $0.id == "app.commandPalette" })
        }
        let custom = KeyShortcut(key: "j", modifiers: [.control, .command])
        try map.bind(commandID: "viewport.frameScene", shortcut: custom, in: .viewport)
        XCTAssertEqual(registry.paletteResults(query: "frame \(custom.displayString)", keymap: map).map(\.id),
                       ["viewport.frameScene"])
        XCTAssertTrue(registry.paletteResults(query: "⇧F", keymap: map).isEmpty)
        try map.bind(commandID: "viewport.frameScene", shortcut: nil, in: .viewport)
        XCTAssertTrue(registry.paletteResults(query: custom.displayString, keymap: map).isEmpty)
        XCTAssertTrue(registry.paletteResults(query: "⇧F", keymap: map).isEmpty)
    }

    func testKeymapDuplicateRejectionAndCommandAvailability() throws {
        let registry = CommandRegistry.makeStandard()
        var keymap = Keymap.makeDefault(from: registry)

        // Command Palette search finds Extrude
        let matches = registry.search(query: "extrude")
        XCTAssertTrue(matches.contains(where: { $0.id == "model.extrude" }))

        // Duplicate binding in same scope (.viewport) must be rejected ("g" is bound to transform.move)
        XCTAssertThrowsError(try keymap.bind(commandID: "transform.rotate", shortcut: KeyShortcut(key: "g"), in: .viewport)) { err in
            guard case PolyCoreError.duplicateShortcut = err else {
                return XCTFail("Expected duplicateShortcut, got \(err)")
            }
        }

        // Same key in a DIFFERENT scope (.timeline) is allowed
        XCTAssertNoThrow(try keymap.bind(commandID: "timeline.custom", shortcut: KeyShortcut(key: "g"), in: .timeline))

        // Reset restores defaults
        keymap.resetToDefaults(using: registry)
        XCTAssertNil(keymap.shortcut(for: "timeline.custom"))
        XCTAssertEqual(keymap.shortcut(for: "transform.move"), KeyShortcut(key: "g"))

        // Availability reasons
        let noMetalCtx = CommandContext(hasMetalDevice: false)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "render.currentFrame", context: noMetalCtx).isEnabled)
        XCTAssertNotNil(registry.evaluateAvailability(commandID: "render.currentFrame", context: noMetalCtx).disabledReason)

        let editNoFaces = CommandContext(mode: .edit, selection: SelectionState(mode: .edit, domain: .face))
        let extrudeAvail = registry.evaluateAvailability(commandID: "model.extrude", context: editNoFaces)
        XCTAssertFalse(extrudeAvail.isEnabled)
        XCTAssertTrue(extrudeAvail.disabledReason?.contains("face") == true)
    }

    // MARK: - V1.3 3D Texture Painting Engine

    func testTexturePaintEngineStrokeAndUndoablePNG() throws {
        // Set up a scene with a standard 2m cube centered at the origin
        let doc = DocumentSnapshot.makeDefault(name: "PaintTest")
        let history = TransactionHistory(initialSnapshot: doc)
        let cubeID = try XCTUnwrap(doc.objectOrder.first { doc.objects[$0]?.kind.meshData != nil })
        let meshID = try XCTUnwrap(doc.objects[cubeID]?.kind.meshData?.meshID)
        let cubeMesh = try XCTUnwrap(doc.meshes[meshID])

        // Start with a blank neutral gray 256x256 RGBA8 paint canvas
        var canvas = TexturePaintCanvas(
            width: 256,
            height: 256,
            fillColor: SIMD4<Float>(0.20, 0.20, 0.20, 1.0)
        )
        let brush = PaintBrushSettings(
            color: SIMD4<Float>(0.95, 0.10, 0.10, 1.0),
            radiusPixels: 14.0,
            strength: 1.0,
            hardness: 0.85,
            erase: false
        )

        // Raycast onto the cube's +Z face and paint a continuous stroke across two points
        let hit1 = try XCTUnwrap(canvas.paintRay(
            mesh: cubeMesh,
            localOrigin: SIMD3<Double>(-0.2, 0.0, 5.0),
            localDirection: SIMD3<Double>(0.0, 0.0, -1.0),
            settings: brush,
            previousUV: nil
        ))
        let hit2 = try XCTUnwrap(canvas.paintRay(
            mesh: cubeMesh,
            localOrigin: SIMD3<Double>(0.2, 0.1, 5.0),
            localDirection: SIMD3<Double>(0.0, 0.0, -1.0),
            settings: brush,
            previousUV: hit1.uv
        ))

        // Verify painted pixels at both hit UVs reflect bright red brush color
        let px1 = canvas.pixel(atUV: hit1.uv)
        let px2 = canvas.pixel(atUV: hit2.uv)
        XCTAssertGreaterThan(px1.x, 210, "Expected high red channel at stroke start UV")
        XCTAssertLessThan(px1.y, 60, "Expected low green channel at stroke start UV")
        XCTAssertLessThan(px1.z, 60, "Expected low blue channel at stroke start UV")
        XCTAssertGreaterThan(px2.x, 210, "Expected high red channel at stroke end UV")

        // Apply UV-seam edge bleed and encode to color-tagged PNG
        canvas.applyUVSeamBleed(for: cubeMesh, marginPixels: 2)
        let imageResource = try canvas.makeImageResource(name: "CubePaint.png", isSRGB: true).get()

        // Verify valid PNG magic header bytes
        let pngSignature: [UInt8] = [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A]
        XCTAssertGreaterThan(imageResource.encodedBytes.count, pngSignature.count)
        XCTAssertEqual(Array(imageResource.encodedBytes.prefix(8)), pngSignature)
        XCTAssertEqual(imageResource.width, 256)
        XCTAssertEqual(imageResource.height, 256)

        // Verify round-trip decode preserves painted pixel
        let reloaded = try TexturePaintCanvas(decoding: imageResource)
        let reloadedPx = reloaded.pixel(atUV: hit1.uv)
        XCTAssertGreaterThan(reloadedPx.x, 210)
        XCTAssertLessThan(reloadedPx.y, 60)

        // Commit as ONE undoable DocumentCommand and verify single-step undo restores previous state
        let hashBefore = history.currentSnapshot.semanticHash()
        let commitResult = history.commit(command: .applyMaterialTexture(
            objectID: cubeID,
            slotIndex: 0,
            channel: .baseColor,
            image: imageResource,
            label: "Paint Texture"
        ))
        XCTAssertTrue(commitResult.isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.undoLabel, "Paint Texture")
        XCTAssertNotNil(history.currentSnapshot.images[imageResource.id])

        let assignedMatID = try XCTUnwrap(history.currentSnapshot.objects[cubeID]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertEqual(history.currentSnapshot.materials[assignedMatID]?.baseColorTexture?.imageID, imageResource.id)

        // Single Undo reverts the entire paint stroke + material texture binding cleanly
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashBefore)
        XCTAssertNil(history.currentSnapshot.images[imageResource.id])
    }

    func testPortraitStageTargetsLocksAndOwnership() throws {
        var scene = DocumentSnapshot.makeDefault()
        let head = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        scene.objects[head]?.name = "StudioStage_UserMesh"
        func marker(_ pos: SIMD3<Double>) -> SceneObject {
            SceneObject(name: "Target", collectionID: scene.rootCollectionID,
                        transform: Transform(translation: pos), kind: .empty)
        }
        let left = marker([0.3,0.0,0.45]), right = marker([-0.3,0.0,0.30])
        let history = TransactionHistory(initialSnapshot: scene)
        for o in [left,right] { XCTAssertTrue(history.commit(command: .addObject(object: o, mesh: nil, meshName: nil)).isCommitted) }
        scene = history.currentSnapshot
        func plan(_ doc: DocumentSnapshot, _ view: PortraitView, _ rim: Bool = false, _ eye: ObjectID? = nil) throws -> PortraitStagePlan {
            try StudioStageBuilder.portrait(for: doc, subject: head, leftEye: left.id, rightEye: eye ?? right.id,
                view: view, rimLit: rim, muteOtherLights: true) { mesh,_ in mesh }
        }
        XCTAssertThrowsError(try plan(scene, .front, false, left.id))
        let front = try plan(scene,.front)
        XCTAssertEqual(front.focusTarget, left.id)
        XCTAssertEqual(front.distance, front.camera.transform.translation.z - 0.45, accuracy: 1e-8)
        XCTAssertEqual(front.camera.kind.cameraData?.optics.focus?.fStop, 5.6)
        XCTAssertEqual(front.camera.kind.cameraData?.projection, .perspective(focalLengthMM: 85))
        XCTAssertTrue(front.lights.allSatisfy { $0.kind.lightData?.castsShadows == true })
        XCTAssertEqual(front.lights[0].kind.lightData!.intensity, 4 * front.lights[1].kind.lightData!.intensity)
        var far = scene
        var prop = marker([200,500,900])
        prop.kind = scene.objects[head]!.kind
        far.objects[prop.id] = prop
        far.objectOrder.append(prop.id)
        far.collections[scene.rootCollectionID]?.objectIDs.append(prop.id)
        XCTAssertEqual(try plan(far,.front).camera, front.camera)
        let mesh = try XCTUnwrap(scene.meshes[scene.objects[head]!.kind.meshData!.meshID])
        far.grooms[head] = try .bind(to: mesh, count: 50, length: 1.5, radius: 0.001, segments: 4, children: 1)
        XCTAssertGreaterThan(try plan(far,.front).distance, front.distance)
        let profile = try plan(scene,.profile)
        XCTAssertEqual(profile.focusTarget, right.id)
        XCTAssertEqual(profile.distance, -profile.camera.transform.translation.x - 0.3, accuracy: 1e-8)
        XCTAssertTrue(history.commit(command: front.command).isCommitted)
        let first = history.currentSnapshot
        XCTAssertEqual(first.renderSettings.width, 1600)
        XCTAssertEqual(first.renderSettings.height, 2000)
        XCTAssertEqual(first.renderSettings.activeCameraID, front.camera.id)
        let again = try plan(first,.front,true)
        XCTAssertEqual(again.replaced.count, 4)
        XCTAssertEqual(again.camera, front.camera)
        XCTAssertEqual(again.lights.prefix(2), front.lights.prefix(2))
        XCTAssertNotEqual(again.lights.last, front.lights.last)
        XCTAssertTrue(history.commit(command: again.command).isCommitted)
        let second = history.currentSnapshot
        XCTAssertEqual(first.objects.count,second.objects.count)
        XCTAssertEqual(second.objects[head],scene.objects[head])
        XCTAssertEqual(first.environment, second.environment)
        var locked = second
        locked.objects[front.lights[0].id]?.locked = true
        XCTAssertThrowsError(try plan(locked,.front))
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), first.semanticHash())
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
        _ = try history.redo().get()
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), second.semanticHash())
        let product = try StudioStageBuilder.makeAtomicCommand(for: second)
        XCTAssertFalse(product.plan.replacedObjectIDs.contains(head))
        XCTAssertTrue(history.commit(command: product.command).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects[head],scene.objects[head])
    }

    func testV22ParametricHardSurfaceGeneratorsAndAutoStudioStageAtomicUndo() throws {
        // 1. Rounded Box: watertight manifold with valid UVs and accurate bounding dimensions
        let box = try ParametricMeshGenerators.roundedBox(width: 2.4, height: 1.2, depth: 1.8, bevelRadius: 0.25, segments: 3)
        XCTAssertGreaterThan(box.vertexCount, 100)
        XCTAssertGreaterThan(box.faceCount, 100)
        let boxMetrics = try box.inspect().get()
        XCTAssertTrue(boxMetrics.isWatertight, "Rounded box must be watertight")
        XCTAssertTrue(boxMetrics.nonManifoldEdges.isEmpty, "Rounded box must be manifold")
        XCTAssertGreaterThan(boxMetrics.signedVolume, 3.0)
        XCTAssertEqual(box.bounds.max.x - box.bounds.min.x, 2.4, accuracy: 0.05)
        XCTAssertEqual(box.bounds.max.y - box.bounds.min.y, 1.2, accuracy: 0.05)
        XCTAssertEqual(box.bounds.max.z - box.bounds.min.z, 1.8, accuracy: 0.05)

        // 2. Mechanical Gear (with bore & solid hub): watertight manifold positive volume
        let gearWithBore = try ParametricMeshGenerators.mechanicalGear(teeth: 16, outerRadius: 1.0, innerRadius: 0.78, thickness: 0.3, boreRadius: 0.25)
        let gearMetrics = try gearWithBore.inspect().get()
        XCTAssertTrue(gearMetrics.isWatertight, "Gear with bore must be watertight")
        XCTAssertTrue(gearMetrics.nonManifoldEdges.isEmpty, "Gear with bore must be manifold")
        XCTAssertGreaterThan(gearMetrics.signedVolume, 0.3)

        let solidGear = try ParametricMeshGenerators.mechanicalGear(teeth: 12, outerRadius: 0.8, innerRadius: 0.6, thickness: 0.2, boreRadius: 0.0)
        XCTAssertTrue(try solidGear.inspect().get().isWatertight, "Solid hub gear must be watertight")

        // 3. Helix Spring: clean closed sweep
        let helix = try ParametricMeshGenerators.helixSpring(radius: 0.5, pitch: 0.4, turns: 3.0, wireRadius: 0.06, stepsPerTurn: 16, profileSegments: 10)
        XCTAssertGreaterThan(helix.vertexCount, 200)
        XCTAssertGreaterThan(helix.faceCount, 200)
        XCTAssertTrue(helix.bounds.isValid)

        // 4. Studio Cyclorama
        let cyc = try ParametricMeshGenerators.studioCyclorama(width: 12, depth: 10, height: 6, curveRadius: 2.0, curveSegments: 8)
        XCTAssertGreaterThan(cyc.faceCount, 8)
        XCTAssertTrue(cyc.bounds.isValid)

        // 5. Auto Studio Stage via atomic DocumentCommand.batch + single-step Undo
        let doc = DocumentSnapshot.makeDefault(name: "StageTest")
        let history = TransactionHistory(initialSnapshot: doc)
        let hashBefore = history.currentSnapshot.semanticHash()

        let (cmd1, plan1) = try StudioStageBuilder.makeAtomicCommand(for: history.currentSnapshot, style: .darkDramatic, includeCyclorama: true)
        XCTAssertEqual(plan1.lights.count, 3)
        XCTAssertGreaterThan(plan1.focusDistance, 1.0)
        XCTAssertTrue(history.commit(command: cmd1).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.currentSnapshot.renderSettings.activeCameraID, plan1.heroCamera.id)
        XCTAssertEqual(history.currentSnapshot.environment.postProcess, .studioCinema)

        // Re-staging replaces previous StudioStage_* objects cleanly without duplicating them
        let countAfterStage1 = history.currentSnapshot.objects.count
        let (cmd2, plan2) = try StudioStageBuilder.makeAtomicCommand(for: history.currentSnapshot, style: .brightProduct, includeCyclorama: true)
        XCTAssertEqual(plan2.replacedObjectIDs.count, 5, "Should replace cyclorama + 3 softboxes + hero camera")
        XCTAssertTrue(history.commit(command: cmd2).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects.count, countAfterStage1)

        // Undo twice returns bit-for-bit to original document
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashBefore)
    }

    func testV25ArchitecturalAndOrganicGenerators() throws {
        // 1. Classical Fluted Column
        let col = try ArchitecturalGenerators.flutedColumn(height: 3.2, radius: 0.28, fluteCount: 20, fluteDepth: 0.022)
        XCTAssertGreaterThan(col.vertexCount, 400)
        XCTAssertGreaterThan(col.faceCount, 400)
        XCTAssertEqual(col.bounds.min.y, 0.0, accuracy: 1e-4)
        XCTAssertEqual(col.bounds.max.y, 3.2, accuracy: 1e-4)

        // 2. Helical Spiral Staircase with handrail
        let stairs = try ArchitecturalGenerators.spiralStaircase(stepCount: 16, totalHeight: 3.2, outerRadius: 1.35, innerRadius: 0.24, totalTurns: 1.0, includeHandrail: true)
        XCTAssertGreaterThan(stairs.vertexCount, 500)
        XCTAssertGreaterThan(stairs.faceCount, 500)
        XCTAssertEqual(stairs.bounds.min.y, 0.0, accuracy: 1e-4)
        XCTAssertGreaterThan(stairs.bounds.max.y, 3.5)

        // 3. Deterministic Procedural Branching Tree (2 material slots: bark + foliage)
        let sharedTreeID = MeshID()
        let tree1 = try ArchitecturalGenerators.proceduralTree(id: sharedTreeID, height: 3.6, trunkRadius: 0.16, branchDepth: 2, seed: 421)
        let tree2 = try ArchitecturalGenerators.proceduralTree(id: sharedTreeID, height: 3.6, trunkRadius: 0.16, branchDepth: 2, seed: 421)
        XCTAssertGreaterThan(tree1.vertexCount, 400)
        XCTAssertEqual(tree1.contentHashHex, tree2.contentHashHex, "Procedural tree must be bit-for-bit deterministic for same seed")
        let slots = Set(tree1.faces.map(\.materialSlot))
        XCTAssertTrue(slots.contains(0) && slots.contains(1), "Procedural tree must assign slot 0 (bark) and slot 1 (foliage)")
    }

    func testV26TerrainGeneratorAndArticulatedIKCharacterRig() throws {
        // 1. Multi-biome Alpine Terrain determinism + 3 material slots
        let tID = MeshID()
        let terrain1 = try TerrainGenerator.generate(id: tID, style: .alpinePeaks, width: 10, depth: 10, maxHeight: 3.0, resolution: 32, seed: 421)
        let terrain2 = try TerrainGenerator.generate(id: tID, style: .alpinePeaks, width: 10, depth: 10, maxHeight: 3.0, resolution: 32, seed: 421)
        XCTAssertEqual(terrain1.contentHashHex, terrain2.contentHashHex, "Terrain generator must be bit-for-bit deterministic")
        let terrainSlots = Set(terrain1.faces.map(\.materialSlot))
        XCTAssertTrue(terrainSlots.contains(0) && terrainSlots.contains(1), "Terrain must assign valley & rock biome slots")

        // Verify all 4 terrain presets generate valid geometry
        for style in TerrainStyle.allCases {
            let m = try TerrainGenerator.generate(style: style, resolution: 20, seed: 99)
            XCTAssertGreaterThan(m.faceCount, 400)
        }

        // 2. Articulated 15-joint IK Studio Robot + Dual-Quaternion Skinning + Single-Step Undo
        let doc = DocumentSnapshot.makeEmpty(name: "RigTest")
        let history = TransactionHistory(initialSnapshot: doc)
        let hashBefore = history.currentSnapshot.semanticHash()

        let (cmd, plan) = try CharacterRigBuilder.makeAtomicCommand(for: history.currentSnapshot, name: "HeroBot", height: 1.85, pose: .heroWave)
        XCTAssertEqual(plan.skeleton.joints.count, 15)
        XCTAssertEqual(plan.skeleton.ikConstraints.count, 1)
        XCTAssertTrue(plan.binding.useDualQuaternion)
        XCTAssertEqual(plan.binding.vertexWeights.count, plan.mesh.vertexCount)
        XCTAssertTrue(history.commit(command: cmd).isCommitted)
        XCTAssertEqual(history.undoCount, 1)

        // Single undo restores empty scene bit-for-bit
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashBefore)
    }

    func testV30PrecisionStructuralGeneratorsWatertight() throws {
        // 1. Round Brilliant Diamond (watertight, sharp facets, positive volume)
        let brilliant = try PrecisionStructuralGenerators.facetedGemstone(cut: .brilliant, radius: 0.5, facets: 16, restOnY0: true)
        let bReport = try brilliant.inspect().get()
        XCTAssertTrue(bReport.isWatertight, "Round Brilliant Diamond must be watertight (boundary=\(bReport.boundaryEdges), nonManifold=\(bReport.nonManifoldEdges))")
        XCTAssertGreaterThan(bReport.signedVolume, 0.05)
        XCTAssertEqual(brilliant.bounds.min.y, 0.0, accuracy: 1e-4)

        // 2. Emerald Step-Cut Gemstone (watertight)
        let emerald = try PrecisionStructuralGenerators.facetedGemstone(cut: .emerald, radius: 0.45, restOnY0: true)
        let eReport = try emerald.inspect().get()
        XCTAssertTrue(eReport.isWatertight, "Emerald cut gemstone must be watertight")
        XCTAssertGreaterThan(eReport.signedVolume, 0.04)

        // 3. Classical Semicircular & Pointed Gothic Archways (watertight, resting on Y = 0)
        for style in ArchwayStyle.allCases {
            let arch = try PrecisionStructuralGenerators.archway(style: style, span: 2.2, height: 3.0, depth: 0.6, archThickness: 0.4, segments: 18)
            let aReport = try arch.inspect().get()
            XCTAssertTrue(aReport.isWatertight, "Archway \(style.rawValue) must be watertight")
            XCTAssertGreaterThan(aReport.signedVolume, 0.5)
            XCTAssertEqual(arch.bounds.min.y, 0.0, accuracy: 1e-4)
        }

        // 4. Full Geodesic Sphere & Thin-Walled Crystal Geodesic Hemisphere Cloche Dome (both watertight!)
        let sphere = try PrecisionStructuralGenerators.geodesicDome(radius: 1.0, subdivisions: 2, hemisphere: false)
        let sReport = try sphere.inspect().get()
        XCTAssertTrue(sReport.isWatertight, "Full Geodesic Sphere must be watertight")
        XCTAssertGreaterThan(sReport.signedVolume, 3.5)

        let dome = try PrecisionStructuralGenerators.geodesicDome(radius: 1.1, subdivisions: 2, hemisphere: true, wallThickness: 0.04)
        let dReport = try dome.inspect().get()
        XCTAssertTrue(dReport.isWatertight, "Thin-walled Crystal Geodesic Dome must be watertight (boundary=\(dReport.boundaryEdges), nonManifold=\(dReport.nonManifoldEdges))")
        XCTAssertGreaterThan(dReport.signedVolume, 0.05)
        XCTAssertEqual(dome.bounds.min.y, 0.0, accuracy: 1e-4)
    }

    func testV32VenetianBridgeGondolaAndLanternPostWatertight() throws {
        // 1. Arched Stone Bridge (watertight, positive volume, rests on Y = 0)
        let bridge = try ArchitecturalBridgeGenerator.archedBridge(span: 6.2, width: 2.2, archRise: 1.45, deckThickness: 0.34, parapetHeight: 0.68, segments: 24)
        let bReport = try bridge.inspect().get()
        XCTAssertTrue(bReport.isWatertight, "Arched bridge must be watertight (boundary=\(bReport.boundaryEdges), nonManifold=\(bReport.nonManifoldEdges))")
        XCTAssertGreaterThan(bReport.signedVolume, 3.0)
        XCTAssertEqual(bridge.bounds.min.y, 0.0, accuracy: 1e-4)

        // 2. Venetian Gondola Boat Hull (watertight, smooth-shaded)
        let boat = try ArchitecturalBridgeGenerator.gondolaBoat(length: 3.8, beam: 0.88, height: 0.44, prowCurve: 0.52, segments: 20)
        let gReport = try boat.inspect().get()
        XCTAssertTrue(gReport.isWatertight, "Gondola hull must be watertight (boundary=\(gReport.boundaryEdges), nonManifold=\(gReport.nonManifoldEdges))")
        XCTAssertGreaterThan(gReport.signedVolume, 0.15)

        // 3. Ornate Canal Lantern Post (watertight + 2 material slots: iron + glass)
        let post = try ArchitecturalBridgeGenerator.lanternPost(height: 3.2, baseRadius: 0.18, armReach: 0.42)
        let pReport = try post.inspect().get()
        XCTAssertTrue(pReport.isWatertight, "Lantern post must be watertight (boundary=\(pReport.boundaryEdges), nonManifold=\(pReport.nonManifoldEdges))")
        XCTAssertGreaterThan(pReport.signedVolume, 0.05)
        let slots = Set(post.faces.map(\.materialSlot))
        XCTAssertTrue(slots.contains(0) && slots.contains(1), "Lantern post must assign slot 0 (iron) and slot 1 (glass)")
    }

    func testV33ProductDesignGeneratorsWatertight() throws {
        // 1. Thin-walled hollow Crystal Wine Glass (watertight, rests on Y = 0)
        let glass = try ProductDesignGenerators.wineGlass(height: 0.24, bowlRadius: 0.048, stemHeight: 0.105, footRadius: 0.042, wallThickness: 0.0028, segments: 24)
        let gReport = try glass.inspect().get()
        XCTAssertTrue(gReport.isWatertight, "Wine glass must be watertight (boundary=\(gReport.boundaryEdges), nonManifold=\(gReport.nonManifoldEdges))")
        XCTAssertGreaterThan(gReport.signedVolume, 1e-6)
        XCTAssertEqual(glass.bounds.min.y, 0.0, accuracy: 1e-4)

        // 2. Mid-Century Modern Lounge Chair (watertight, 2 material slots: wood + upholstery)
        let chair = try ProductDesignGenerators.midCenturyChair(seatWidth: 0.72, seatDepth: 0.68, seatHeight: 0.42, backHeight: 0.84)
        let cReport = try chair.inspect().get()
        XCTAssertTrue(cReport.isWatertight, "Mid-Century chair must be watertight (boundary=\(cReport.boundaryEdges), nonManifold=\(cReport.nonManifoldEdges))")
        XCTAssertGreaterThan(cReport.signedVolume, 0.04)
        let cSlots = Set(chair.faces.map(\.materialSlot))
        XCTAssertTrue(cSlots.contains(0) && cSlots.contains(1), "Chair must assign slot 0 (wood) and slot 1 (upholstery)")

        // 3. Spun-Metal Dome Pendant Lamp (watertight, 2 material slots: metal shade + glowing bulb)
        let lamp = try ProductDesignGenerators.pendantLamp(shadeRadius: 0.28, shadeHeight: 0.22, cordLength: 0.95, segments: 24)
        let lReport = try lamp.inspect().get()
        XCTAssertTrue(lReport.isWatertight, "Pendant lamp must be watertight (boundary=\(lReport.boundaryEdges), nonManifold=\(lReport.nonManifoldEdges))")
        XCTAssertGreaterThan(lReport.signedVolume, 0.001)
        let lSlots = Set(lamp.faces.map(\.materialSlot))
        XCTAssertTrue(lSlots.contains(0) && lSlots.contains(1), "Pendant lamp must assign slot 0 (metal) and slot 1 (bulb)")
    }

    func testV35StauntonChessPiecesAndLuxurySetWatertight() throws {
        // Verify ALL 6 Staunton chess pieces are 100% watertight & rest cleanly on Y = 0
        for piece in ChessPieceKind.allCases {
            let mesh = try ChessAndPrecisionGenerators.chessPiece(piece: piece, segments: 20)
            let rep = try mesh.inspect().get()
            XCTAssertTrue(rep.isWatertight, "Staunton \(piece.rawValue) must be watertight (boundary=\(rep.boundaryEdges), nonManifold=\(rep.nonManifoldEdges))")
            XCTAssertGreaterThan(rep.signedVolume, 1e-6)
            XCTAssertEqual(mesh.bounds.min.y, 0.0, accuracy: 1e-4)
        }

        // Verify atomic 1-step creation + 1-step undo of full 8x8 inlaid board + 32 Staunton pieces
        let doc = DocumentSnapshot.makeEmpty(name: "ChessTest")
        let history = TransactionHistory(initialSnapshot: doc)
        let hashBefore = history.currentSnapshot.semanticHash()
        let (cmd, plan) = try ChessSetBuilder.makeAtomicCommand(for: history.currentSnapshot, style: .luxuryGoldObsidian, midGamePose: true)
        XCTAssertEqual(plan.pieceCount, 32)
        XCTAssertTrue(history.commit(command: cmd).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertNoThrow(try history.undo().get())
        XCTAssertEqual(history.currentSnapshot.semanticHash(), hashBefore)
    }

    func testV36ConcertGrandPianoAndBenchWatertight() throws {
        // 1. Concert Grand Piano (watertight, rests on Y = 0, 3 material slots: ebony, gold/brass, ivory keys)
        let piano = try AcousticInstrumentGenerators.concertGrandPiano(length: 2.25, width: 1.52, lidAngleDegrees: 36.0)
        let pRep = try piano.inspect().get()
        XCTAssertTrue(pRep.isWatertight, "Concert grand piano must be watertight (boundary=\(pRep.boundaryEdges), nonManifold=\(pRep.nonManifoldEdges))")
        XCTAssertGreaterThan(pRep.signedVolume, 0.4)
        XCTAssertEqual(piano.bounds.min.y, 0.0, accuracy: 1e-4)
        let pSlots = Set(piano.faces.map(\.materialSlot))
        XCTAssertTrue(pSlots.contains(0) && pSlots.contains(1) && pSlots.contains(2), "Grand piano must assign slots 0, 1, and 2")

        // 2. Tufted Concert Piano Bench (watertight, rests on Y = 0, 2 material slots)
        let bench = try AcousticInstrumentGenerators.pianoBench(width: 0.86, depth: 0.38, height: 0.49)
        let bRep = try bench.inspect().get()
        XCTAssertTrue(bRep.isWatertight, "Piano bench must be watertight (boundary=\(bRep.boundaryEdges), nonManifold=\(bRep.nonManifoldEdges))")
        XCTAssertGreaterThan(bRep.signedVolume, 0.02)
        XCTAssertEqual(bench.bounds.min.y, 0.0, accuracy: 1e-4)
        let bSlots = Set(bench.faces.map(\.materialSlot))
        XCTAssertTrue(bSlots.contains(0) && bSlots.contains(1), "Piano bench must assign slots 0 and 1")
    }

    func testV37CoastalLighthouseAndCliffIslandWatertight() throws {
        let tower = try CoastalLighthouseGenerator.lighthouseTower(height: 9.5, baseRadius: 1.45, topRadius: 0.88, stripes: 5, segments: 24)
        let tRep = try tower.inspect().get()
        XCTAssertTrue(tRep.isWatertight, "Lighthouse tower must be watertight (boundary=\(tRep.boundaryEdges), nonManifold=\(tRep.nonManifoldEdges))")
        XCTAssertGreaterThan(tRep.signedVolume, 20.0)
        XCTAssertEqual(tower.bounds.min.y, 0.0, accuracy: 1e-4)
        let tSlots = Set(tower.faces.map(\.materialSlot))
        XCTAssertTrue(tSlots.contains(0) && tSlots.contains(1) && tSlots.contains(2), "Lighthouse must assign slots 0, 1, and 2")

        let cliff = try CoastalLighthouseGenerator.cliffIsland(radius: 6.5, height: 3.2, plateauRadius: 2.6, seed: 421, segments: 28)
        let cRep = try cliff.inspect().get()
        XCTAssertTrue(cRep.isWatertight, "Cliff island must be watertight")
        XCTAssertGreaterThan(cRep.signedVolume, 100.0)
        XCTAssertEqual(cliff.bounds.min.y, 0.0, accuracy: 1e-4)
    }
}

extension PolyCoreTests {
    private func pairForEditing() -> (DocumentSnapshot, SceneObject, SceneObject) {
        let root = CollectionID()
        let a = MeshHandle.cube(size: SIMD3(repeating: 2))
        let b = MeshHandle.cube(size: SIMD3(repeating: 2))
        let first = SceneObject(id: ObjectID(), name: "A", collectionID: root,
                                kind: .mesh(MeshObjectData(meshID: a.meshID)))
        let second = SceneObject(id: ObjectID(), name: "B", collectionID: root,
            transform: Transform(translation: SIMD3(4, 0, 0), rotation: Quatd(axis: SIMD3(0, 0, 1), angleDegrees: 90),
                                 scale: SIMD3(-2, 1, 1)), kind: .mesh(MeshObjectData(meshID: b.meshID)))
        return (DocumentSnapshot(rootCollectionID: root,
            collections: [root: CollectionNode(id: root, name: "Scene", objectIDs: [first.id, second.id])],
            objects: [first.id: first, second.id: second], objectOrder: [first.id, second.id],
            meshes: [a.meshID: a, b.meshID: b]), first, second)
    }

    @MainActor
    func testQ11SimultaneousConstrainedNumericPreviewIsAtomic() throws {
        let (scene, a, b) = pairForEditing()
        var selection = SelectionState(domain: .vertex, selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        selection.selectAllComponents(in: scene)
        XCTAssertEqual(selection.totalComponentCount, 16)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        try history.beginPreview(label: "Move Vertices").get()
        func move(_ override: Double?) -> MeshEditOperation {
            .transform(.init(.move(SIMD3(1, 2, 3)), pivot: .zero, constraint: .axis(.y), numericOverride: override))
        }
        let first = history.request
        try move(nil).preview(in: history, for: first)
        XCTAssertThrowsError(try move(9).preview(in: history, for: first))
        try move(0.5).preview(in: history)
        XCTAssertEqual(history.committedSnapshot, scene)
        for obj in [a, b] {
            let id = try XCTUnwrap(obj.kind.meshData?.meshID)
            let base = try XCTUnwrap(scene.meshes[id])
            let out = try XCTUnwrap(history.effectiveSnapshot.meshes[id])
            for vertex in base.vertices {
                let actual = try XCTUnwrap(out.findVertex(id: vertex.id))
                let displacement = obj.transform.matrix.transformDirection(
                    SIMD3<Double>(pgVec3d: actual.position) - SIMD3<Double>(pgVec3d: vertex.position))
                XCTAssertLessThan(simd_distance(displacement, SIMD3(0, 0.5, 0)), 1e-10)
            }
        }
        XCTAssertTrue(history.commitPreview().isCommitted)
        let after = history.committedSnapshot
        XCTAssertEqual(after.revision, scene.revision + 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, selection)
        _ = try history.redo().get()
        XCTAssertEqual(history.committedSnapshot, after)
        try history.beginPreview(label: "Cancel Move").get()
        try move(4).preview(in: history)
        history.cancelPreview()
        XCTAssertEqual(history.committedSnapshot, after)
        var locked = scene
        locked.objects[b.id]?.locked = true
        XCTAssertThrowsError(try move(1).prepare(label: "Move", snapshot: locked, selection: selection))
        XCTAssertThrowsError(try move(.infinity).prepare(label: "Move", snapshot: scene, selection: selection))
    }

    @MainActor
    func testQ11ExtrudeRemapsOverlappingIDsIndependentlyAndUndoesOnce() throws {
        let (scene, a, b) = pairForEditing()
        var selection = SelectionState(domain: .face, selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        for id in [a.id, b.id] {
            let meshID = try XCTUnwrap(scene.objects[id]?.kind.meshData?.meshID)
            let mesh = try XCTUnwrap(scene.meshes[meshID])
            var set = MeshComponentSelection()
            set.faces = [mesh.faces[id == a.id ? 0 : 1].id]
            set.active = set.faces.first
            selection.setComponents(set, for: id)
        }
        let saved = selection
        selection.focusComponents(on: a.id)
        XCTAssertEqual(selection.selectedFaceIDs, saved.components(for: a.id).faces)
        selection.focusComponents(on: b.id)
        XCTAssertEqual(selection, saved)
        XCTAssertEqual(try JSONDecoder().decode(SelectionState.self, from: JSONEncoder().encode(selection)), selection)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        try history.beginPreview(label: "Extrude Region").get()
        let result = try MeshEditOperation.extrude(distance: 0.12).preview(in: history)
        XCTAssertEqual(result.remaps.count, 2)
        for id in [a.id, b.id] {
            let mapped = try XCTUnwrap(result.remaps[id])
            XCTAssertFalse(mapped.selectedResult.isEmpty)
            XCTAssertEqual(history.effectiveSelection.components(for: id).faces, Set(mapped.selectedResult))
        }
        XCTAssertTrue(history.commitPreview().isCommitted)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection, saved)
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertFalse(history.canUndo)
        _ = try history.redo().get()
        XCTAssertEqual(history.currentSelection, result.selection)
    }

    func testQ11TargetSurfaceSnapsToHitNotFaceCenterAndExcludesLinkedUsers() throws {
        var (scene, a, b) = pairForEditing()
        scene.objects[b.id]?.transform = Transform(translation: SIMD3(0, 0, -4))
        var settings = SnapSettings(enabled: true, targets: [.faceSurface], alignToSurfaceNormal: true,
                                    targetObjectID: b.id, surfaceOffsetMeters: 0.05)
        let camera = CameraMath.cameraWorldTransform(eye: SIMD3(0, 0, 5), target: .zero)
        let vp = CameraMath.orthographic(width: 4, aspectRatio: 1, near: 0.1, far: 30) * camera.matrix.inverse
        func snap(_ settings: SnapSettings) throws -> SnapResult {
            let query = try SnapScene(snapshot: scene, excluding: [], settings: settings)
            return try XCTUnwrap(query.snap(raw: .zero, pivot: .zero, cursor: SIMD2(112, 85),
                                           viewProjection: vp, viewport: SIMD2(repeating: 200)))
        }
        let hit = try snap(settings)
        XCTAssertEqual(hit.sourceObjectID, b.id)
        XCTAssertEqual(hit.snappedPosition.x, 0.24, accuracy: 1e-9)
        XCTAssertEqual(hit.snappedPosition.y, 0.3, accuracy: 1e-9)
        XCTAssertEqual(hit.snappedPosition.z, -2.95, accuracy: 1e-9)
        XCTAssertNotNil(hit.alignmentRotation)
        settings.targetObjectID = nil
        XCTAssertEqual(try snap(settings).sourceObjectID, a.id)
        scene.objects[b.id]?.kind = a.kind
        settings.targetObjectID = b.id
        XCTAssertThrowsError(try SnapScene(snapshot: scene, excluding: [a.id], settings: settings))
        var selection = SelectionState(selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        XCTAssertEqual(selection.selectedObjectIDs, [b.id])
    }
}

extension PolyCoreTests {
    @MainActor
    func testQ11InvalidLatestSampleCannotCommitEarlierGeometry() throws {
        let (scene, a, b) = pairForEditing()
        var selection = SelectionState(domain: .vertex, selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        selection.selectAllComponents(in: scene)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        try history.beginPreview(label: "Scale").get()
        let scale = MeshEditOperation.transform(.init(.scale(SIMD3(repeating: 1.3)), pivot: .zero))
        try scale.preview(in: history)
        let invalid = MeshEditOperation.transform(.init(.scale(.zero), pivot: .zero))
        XCTAssertThrowsError(try invalid.preview(in: history))
        XCTAssertEqual(history.effectiveSnapshot, scene)
        XCTAssertFalse(history.commitPreview().isCommitted)
        XCTAssertFalse(history.canUndo)
        try history.beginPreview(label: "Corrected Scale").get()
        XCTAssertThrowsError(try invalid.preview(in: history))
        try scale.preview(in: history)
        XCTAssertTrue(history.commitPreview().isCommitted)
    }

    @MainActor
    func testQ11FaceOrientationAndInactiveCagePaletteOperation() throws {
        let (scene, a, b) = pairForEditing()
        var selection = SelectionState(domain: .vertex, selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        let mesh = try XCTUnwrap(scene.meshes[try XCTUnwrap(a.kind.meshData?.meshID)])
        let basis = try mesh.orientation(faceID: mesh.faces[0].id, world: b.transform.matrix)
        XCTAssertEqual(basis.determinant, 1, accuracy: 1e-10)
        XCTAssertEqual(simd_dot(basis.columns.0, basis.columns.2), 0, accuracy: 1e-10)
        XCTAssertThrowsError(try mesh.orientation(faceID: .max, world: b.transform.matrix))
        let start = Int(mesh.faces[0].cornerStart)
        var endpoints = MeshComponentSelection()
        endpoints.vertices = [mesh.corners[start].vertexID, mesh.corners[start + 2].vertexID]
        selection.setComponents(endpoints, for: a.id)
        let registry = CommandRegistry.makeStandard()
        XCTAssertTrue(registry.search(query: "connect vertices").contains { $0.id == "model.connect" })
        let context = CommandContext(mode: .edit, domain: .vertex, selection: selection)
        XCTAssertEqual(registry.evaluateAvailability(commandID: "model.connect", context: context), .enabled)
        let edit = try MeshEditOperation.connect.prepare(label: "Connect", snapshot: scene, selection: selection)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        XCTAssertTrue(history.commit(command: edit.command).isCommitted)
        XCTAssertEqual(history.currentSelection.domain, .edge)
        XCTAssertEqual(history.currentSelection.components(for: a.id).edges.count, 1)
        XCTAssertEqual(history.currentSelection.components(for: b.id).edges.count, 0)
        let cut = try XCTUnwrap(history.committedSnapshot.meshes[mesh.meshID])
        XCTAssertTrue(cut.validate().isValid)
        XCTAssertEqual(cut.faceCount, 7)
        let dissolve = try MeshEditOperation.dissolve.prepare(label: "Dissolve", snapshot: history.committedSnapshot,
                                                              selection: history.currentSelection)
        XCTAssertTrue(history.commit(command: dissolve.command).isCommitted)
        XCTAssertEqual(history.committedSnapshot.meshes[mesh.meshID]?.faceCount, 6)
        _ = try history.undo().get()
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, selection)
    }

    func testQ11KnifeInterpolatesBothSeamSidesAndPreservesAuthoredIDs() throws {
        let base = MeshHandle.cube(size: SIMD3(repeating: 2))
        let start = Int(base.faces[0].cornerStart)
        let edges = [base.corners[start].edgeID, base.corners[start + 2].edgeID]
        let mesh = try base.setEdgeFlags(edgeIDs: edges, setFlags: 7).get().mesh
        let cut = try mesh.cutFace(domain: .edge, firstID: edges[0], secondID: edges[1],
                                   firstFraction: 0.25, secondFraction: 0.6).get()
        XCTAssertTrue(cut.mesh.validate().isValid)
        XCTAssertEqual(cut.mesh.faceCount, 7)
        XCTAssertEqual(cut.mesh.vertexCount, 10)
        XCTAssertEqual(cut.remap.selectedResult.count, 1)
        XCTAssertEqual(cut.remap.createdEdges.count, 3)
        XCTAssertEqual(cut.mesh.edges.filter { $0.flags == 7 }.count, 4)
        XCTAssertTrue(Set(mesh.corners.map(\.id)).isSubset(of: Set(cut.mesh.corners.map(\.id))))
        for i in 0...1 {
            let edge = try XCTUnwrap(mesh.findEdge(id: edges[i]))
            let midpoint = cut.remap.createdVertices[i]
            let factor: Float = i == 0 ? 0.25 : 0.6
            for face in mesh.faces {
                for j in 0..<face.cornerCount {
                    let c = mesh.corners[Int(face.cornerStart + j)]
                    guard c.edgeID == edge.id else { continue }
                    let next = mesh.corners[Int(face.cornerStart + ((j + 1) % face.cornerCount))]
                    let t = c.vertexID == edge.v0 ? factor : 1 - factor
                    let u = c.uv.x + t * (next.uv.x - c.uv.x)
                    let v = c.uv.y + t * (next.uv.y - c.uv.y)
                    XCTAssertTrue(cut.mesh.corners.contains {
                        $0.vertexID == midpoint && abs($0.uv.x - u) < 1e-6 && abs($0.uv.y - v) < 1e-6
                    })
                }
            }
        }
        XCTAssertThrowsError(try mesh.cutFace(domain: .edge, firstID: edges[0], secondID: edges[1], firstFraction: 1).get())
        XCTAssertThrowsError(try mesh.cutFace(domain: .vertex, firstID: mesh.corners[start].vertexID,
                                             secondID: mesh.corners[start + 1].vertexID).get())
    }

    func testQ11SlideQuadLoopWorksInEitherDirectionWithoutRenumbering() throws {
        let mesh = MeshHandle.cube(size: SIMD3(repeating: 2))
        let cut = try mesh.loopCut(startEdgeID: mesh.edges[0].id).get()
        let selected = cut.remap.selectedResult
        XCTAssertEqual(selected.count, 4)
        let a = try cut.mesh.slideEdges(edgeIDs: selected, factor: 0.25).get()
        let b = try cut.mesh.slideEdges(edgeIDs: selected.reversed(), factor: -0.25).get()
        XCTAssertTrue(a.mesh.validate().isValid)
        XCTAssertTrue(b.mesh.validate().isValid)
        XCTAssertEqual(a.mesh.edges.map(\.id), cut.mesh.edges.map(\.id))
        XCTAssertEqual(a.mesh.corners.map(\.id), cut.mesh.corners.map(\.id))
        for id in cut.remap.createdVertices {
            let middle = SIMD3<Double>(pgVec3d: try XCTUnwrap(cut.mesh.findVertex(id: id)).position)
            let left = SIMD3<Double>(pgVec3d: try XCTUnwrap(a.mesh.findVertex(id: id)).position)
            let right = SIMD3<Double>(pgVec3d: try XCTUnwrap(b.mesh.findVertex(id: id)).position)
            XCTAssertEqual(simd_distance(middle, left), 0.25, accuracy: 1e-10)
            XCTAssertLessThan(simd_distance((left + right) / 2, middle), 1e-10)
        }
        XCTAssertThrowsError(try cut.mesh.slideEdges(edgeIDs: selected, factor: .nan).get())
        XCTAssertThrowsError(try cut.mesh.slideEdges(edgeIDs: selected, factor: 1).get())
        XCTAssertThrowsError(try cut.mesh.slideEdges(edgeIDs: cut.mesh.edges.map(\.id), factor: 0.2).get())
    }
}

extension PolyCoreTests {
    func testQ11PositionRefinementAndPartialSubdivisionKeepAttributes() throws {
        let cube = try MeshHandle.cube(size: SIMD3(repeating: 2)).invertMask().get()
        let face = cube.faces[0]
        let edge = cube.corners[Int(face.cornerStart)].edgeID
        let flagged = try cube.setEdgeFlags(edgeIDs: [edge], setFlags: 7).get().mesh
        let base = try flagged.setFaceAttributes(faceIDs: [face.id], smooth: true, materialSlot: 3).get().mesh
        let normals = try base.weightedNormals(.init()).get().mesh
        let adjusted = try normals.smoothVertices(vertexIDs: nil, factor: 0.05).get()
        XCTAssertEqual(adjusted.meshID, base.meshID)
        XCTAssertEqual(adjusted.vertices.map(\.id), normals.vertices.map(\.id))
        XCTAssertEqual(adjusted.corners.map(\.id), normals.corners.map(\.id))
        XCTAssertEqual(adjusted.corners.map(\.flags), normals.corners.map(\.flags))
        XCTAssertEqual(adjusted.faces.map(\.flags), normals.faces.map(\.flags))
        XCTAssertTrue(adjusted.vertices.allSatisfy { $0.mask == 1 })
        XCTAssertEqual(adjusted.findEdge(id: edge)?.flags, 7)
        for cuts in 0...4 {
            let result = try (cuts == 0 ? normals.pokeFaces(faceIDs: [face.id])
                                        : normals.subdivideFaces(faceIDs: [face.id], cuts: cuts)).get()
            let pieces = cuts == 0 ? 4 : (cuts + 1) * (cuts + 1)
            XCTAssertTrue(result.validate().isValid)
            XCTAssertEqual(result.meshID, base.meshID)
            XCTAssertEqual(result.faceCount, 5 + pieces)
            XCTAssertEqual(result.faces.filter { $0.materialSlot == 3 && $0.flags != 0 }.count, pieces)
            XCTAssertEqual(result.edges.filter { $0.flags == 7 }.count, cuts + 1)
            XCTAssertTrue(result.vertices.allSatisfy { $0.mask == 1 })
            XCTAssertTrue(Set(base.corners.map(\.id)).isSubset(of: Set(result.corners.map(\.id))))
            XCTAssertEqual(result.vertexCount - result.edgeCount + result.faceCount, 2)
            let uses = Dictionary(grouping: result.corners, by: \.edgeID)
            XCTAssertTrue(uses.values.allSatisfy { $0.count == 2 })
            XCTAssertTrue(result.corners.allSatisfy { $0.flags & 1 != 0 })
        }
    }

    @MainActor
    func testQ11SeparateTwoCagesCommitsAsOneEditAndRestoresOriginals() throws {
        let (scene, a, b) = pairForEditing()
        var selection = SelectionState(domain: .face, selectedObjectIDs: [a.id, b.id], activeObjectID: b.id)
        try selection.beginMeshEditing(in: scene)
        for object in [a, b] {
            let mesh = try XCTUnwrap(scene.meshes[try XCTUnwrap(object.kind.meshData?.meshID)])
            var components = MeshComponentSelection()
            components.faces = [mesh.faces[0].id]
            selection.setComponents(components, for: object.id)
        }
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let command = try MeshEditOperation.separate(snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        XCTAssertEqual(history.undoCount, 1)
        XCTAssertEqual(history.committedSnapshot.objects.count, 4)
        XCTAssertEqual(history.committedSnapshot.meshes.values.map(\.faceCount).sorted(), [1, 1, 5, 5])
        XCTAssertEqual(history.currentSelection.totalComponentCount, 0)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSelection, selection)
        XCTAssertEqual(history.committedSnapshot, scene)
        let sub = try MeshEditOperation.subdivide(cuts: 1).prepare(label: "Subdivide", snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: sub.command).isCommitted)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 8)
        XCTAssertEqual(history.committedSnapshot.meshes.values.map(\.faceCount), [9, 9])
        let smooth = try MeshEditOperation.smooth(factor: 0.01, iterations: 1).prepare(
            label: "Smooth", snapshot: history.committedSnapshot, selection: history.currentSelection)
        XCTAssertTrue(history.commit(command: smooth.command).isCommitted)
        XCTAssertEqual(history.currentSelection.totalComponentCount, 8)
    }

    @MainActor
    func testQ11JoinRemapsSlotsPreservesFlagsAndRejectsDependentDeletion() throws {
        var (scene, a, b) = pairForEditing()
        let first = MaterialResource(name: "Steel"), second = MaterialResource(name: "Paint")
        scene.materials[first.id] = first
        scene.materials[second.id] = second
        var ad = try XCTUnwrap(a.kind.meshData), bd = try XCTUnwrap(b.kind.meshData)
        ad.materialSlots = [first.id]
        bd.materialSlots = [second.id]
        scene.objects[a.id]?.kind = .mesh(ad)
        scene.objects[b.id]?.kind = .mesh(bd)
        let original = try XCTUnwrap(scene.meshes[bd.meshID])
        scene.meshes[bd.meshID] = try original.setEdgeFlags(edgeIDs: [original.edges[0].id], setFlags: 7).get().mesh
        let selection = SelectionState(selectedObjectIDs: [a.id, b.id], activeObjectID: a.id)
        let history = TransactionHistory(initialSnapshot: scene, initialSelection: selection)
        let command = try MeshEditOperation.join(snapshot: scene, selection: selection)
        XCTAssertTrue(history.commit(command: command).isCommitted)
        let result = history.committedSnapshot
        XCTAssertEqual(result.objects[a.id]?.kind.meshData?.materialSlots, [first.id, second.id])
        XCTAssertNil(result.objects[b.id])
        let joined = try XCTUnwrap(result.meshes[ad.meshID])
        XCTAssertEqual(joined.faceCount, 12)
        XCTAssertEqual(joined.faces.filter { $0.materialSlot == 1 }.count, 6)
        XCTAssertEqual(joined.edges.filter { $0.flags == 7 }.count, 1)
        XCTAssertEqual(history.undoCount, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.committedSnapshot, scene)
        XCTAssertEqual(history.currentSelection, selection)
        ad.modifiers.append(ModifierSpec(kind: .boolean(operation: .difference, targetObjectID: b.id)))
        scene.objects[a.id]?.kind = .mesh(ad)
        XCTAssertThrowsError(try MeshEditOperation.join(snapshot: scene, selection: selection))
    }
}
