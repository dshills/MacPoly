import XCTest
@testable import PolyCore

/// Deleting an object takes its own animation with it and nothing else.
final class DeletedAnimationTests: XCTestCase {
    private var scene = DocumentSnapshot.makeDefault()
    private var box = ObjectID(), other = ObjectID(), child = ObjectID(), camera = ObjectID()
    private var clip = ClipID(), moves = ClipID()

    override func setUpWithError() throws {
        box = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }).id
        let source = try XCTUnwrap(scene.objects[box])
        for (name, parent) in [("Other", nil), ("Child", box)] as [(String, ObjectID?)] {
            var object = SceneObject(name: name, collectionID: source.collectionID, kind: source.kind)
            object.parentID = parent
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[source.collectionID]?.objectIDs.append(object.id)
            if parent == nil { other = object.id } else { child = object.id }
        }
        let tracks = [box, other, child].map { AnimationTrack(target: .objectTranslation($0), keyframes: [
            .init(tick: 0, value: .vec3(.zero)), .init(tick: 480, value: .vec3(.one))]) }
        let source2 = AnimationClip(name: "Moves", endFrame: 48, tracks: tracks)
        var shot = AnimationClip(name: "Shot", endFrame: 96, tracks: tracks.map { .init(target: $0.target, keyframes: $0.keyframes) })
        shot.action = ActionSettings(
            layers: [.init(name: "Base", strips: [.init(clip: source2)])],
            channels: shot.tracks.map { .init(trackID: $0.id, modifiers: [.stepped(ticks: 40)]) },
            markers: [.init(name: "Start", tick: 0), .init(name: "Cut", tick: 480, camera: camera)])
        clip = shot.id
        moves = source2.id
        scene.clips = [shot.id: shot, source2.id: source2]
        scene.renderSettings.activeClipID = shot.id
        scene.renderSettings.activeCameraID = camera

        var animation = PropertyAnimation()
        for id in [box, other, child] {
            let speed = CustomProperty(objectID: id, key: "Speed", value: 2.5)
            animation.custom.append(speed)
            animation.curves += [curve(.init(id.rawValue, .scaleX)), curve(speed.path)]
            animation.drivers.append(.init(target: .init(id.rawValue, .locationY), expression: "speed * 2", variables: ["speed": speed.path]))
        }
        animation.curves.append(curve(.init(camera.rawValue, .cameraShiftX)))
        scene.propertyAnimation = animation
        try animation.validate(in: scene)
        try scene.validateActions()
    }

    /// Two keys with tangents, a weighted handle, an ease and a modifier.
    private func curve(_ target: AnimatedPath) -> PropertyCurve {
        let id = TrackID()
        let keys = [Keyframe(tick: 0, value: .scalar(0.5), interpolation: .cubicHermite, inTangent: [0.1], outTangent: [0.2]),
                    Keyframe(tick: 480, value: .scalar(1), interpolation: .cubicHermite, inTangent: [0.3], outTangent: [0.4])]
        return .init(id: id, clipID: clip, target: target, keys: keys, channel: .init(
            trackID: id, handles: [.init(keyID: keys[0].id, incoming: 0.25, outgoing: 0.5)], modifiers: [.affine(scale: 1, offset: 0)],
            eases: [.init(keyID: keys[1].id, curve: .init(.sine, .easeIn))]))
    }

    private func delete(_ ids: [ObjectID], keepChildren: Bool = false, from start: DocumentSnapshot? = nil) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .deleteObjects(objectIDs: ids, keepChildren: keepChildren), to: start ?? scene, selection: .init()).get().snapshot
    }

    /// Reads the animation as it is written, so a reference in any field is found.
    private func assertGone(_ ids: [ObjectID], in doc: DocumentSnapshot, line: UInt = #line) throws {
        let encoder = JSONEncoder()
        let texts = try [encoder.encode(Array(doc.clips.values)), encoder.encode(doc.propertyAnimation ?? .init()), encoder.encode(Array(doc.objects.values))]
            .map { String(decoding: $0, as: UTF8.self) }
        for id in ids {
            XCTAssertNil(doc.objects[id], line: line)
            for text in texts { XCTAssertFalse(text.contains(id.uuidString), "Something still points to a deleted object.", line: line) }
        }
        XCTAssertNoThrow(try doc.propertyAnimation?.validate(in: doc), line: line)
        XCTAssertNoThrow(try doc.validateActions(), line: line)
    }

    private func assertUntouched(_ ids: [ObjectID], in doc: DocumentSnapshot, line: UInt = #line) {
        let owners = Set(ids.map(\.rawValue)), before = scene.propertyAnimation!
        XCTAssertEqual(doc.propertyAnimation, .init(curves: before.curves.filter { owners.contains($0.target.owner) },
                                                    drivers: before.drivers.filter { owners.contains($0.target.owner) },
                                                    custom: before.custom.filter { owners.contains($0.path.owner) }), line: line)
        for id in [clip, moves] {
            let kept = scene.clips[id]!.tracks.filter { ids.contains($0.target.objectID) }
            XCTAssertEqual(doc.clips[id]?.tracks, kept, line: line)
            XCTAssertEqual(doc.clips[id]?.action?.channels, scene.clips[id]?.action?.channels.filter { c in kept.contains { $0.id == c.trackID } }, line: line)
            XCTAssertEqual(doc.clips[id]?.action?.layers, scene.clips[id]?.action?.layers, line: line)
        }
    }

    func testKeysDriversAndSettingsGoWithTheirObject() throws {
        let made = try delete([other])
        try assertGone([other], in: made)
        assertUntouched([box, child, camera], in: made)
        XCTAssertEqual(made.clips[clip]?.action?.markers, scene.clips[clip]?.action?.markers)
    }

    func testChildrenAreDeletedWithTheirAnimation() throws {
        let made = try delete([box])
        try assertGone([box, child], in: made)
        assertUntouched([other, camera], in: made)
    }

    func testAChildThatStaysKeepsItsAnimation() throws {
        // A child with keys of its own on its place cannot change parents, so this one has none.
        for id in [clip, moves] {
            let gone = Set(scene.clips[id]!.tracks.filter { $0.target.objectID == child }.map(\.id))
            scene.clips[id]?.tracks.removeAll { gone.contains($0.id) }
            scene.clips[id]?.action?.channels.removeAll { gone.contains($0.trackID) }
        }
        // Its keyed scale and driven position are measured from the parent as well.
        XCTAssertThrowsError(try delete([box], keepChildren: true)) { XCTAssertTrue($0.localizedDescription.contains("‘Child’"), $0.localizedDescription) }
        scene.propertyAnimation?.curves.removeAll { $0.target == .init(child.rawValue, .scaleX) }
        scene.propertyAnimation?.drivers.removeAll { $0.target.owner == child.rawValue }
        XCTAssertTrue(scene.propertyAnimation?.curves.contains { $0.target.owner == child.rawValue } == true, "The keys on its own setting are left")
        let made = try delete([box], keepChildren: true)
        try assertGone([box], in: made)
        XCTAssertNil(try XCTUnwrap(made.objects[child]).parentID)
        assertUntouched([child, other, camera], in: made)
    }

    func testAMarkerStaysWhenItsCameraGoes() throws {
        let made = try delete([camera])
        try assertGone([camera], in: made)
        assertUntouched([box, other, child], in: made)
        XCTAssertNil(made.renderSettings.activeCameraID)
        let markers = try XCTUnwrap(made.clips[clip]?.action?.markers), before = try XCTUnwrap(scene.clips[clip]?.action?.markers)
        XCTAssertEqual(markers.map(\.id), before.map(\.id))
        XCTAssertEqual(markers.map(\.name), ["Start", "Cut"])
        XCTAssertEqual(markers.map(\.camera), [nil, nil])
    }

    func testPasteKeepsMarkerTimingAndOnlyBindsCamerasThatTravelWithTheClip() throws {
        let original = try XCTUnwrap(scene.objects[camera])
        let second = SceneObject(name: "Wide", collectionID: original.collectionID, kind: original.kind)
        scene.objects[second.id] = second
        scene.objectOrder.append(second.id)
        scene.collections[second.collectionID]?.objectIDs.append(second.id)
        scene.clips[clip]?.action?.markers.append(.init(name: "Wide", tick: 720, camera: second.id))
        try scene.validateActions()
        let markers = try XCTUnwrap(scene.clips[clip]?.action?.markers)
        let sourceHash = scene.semanticHash()
        for cameras in [[], [camera], [camera, second.id]] {
            let copy = try scene.copyObjects([other] + cameras)
            for home in [true, false] {
                let label = "home \(home), cameras \(cameras.count)"
                var destination = home ? scene : DocumentSnapshot.makeDefault()
                if !home {
                    // The same ID in a different project does not identify the source camera.
                    let unrelated = SceneObject(id: camera, name: "Unrelated", collectionID: destination.rootCollectionID, kind: original.kind)
                    destination.objects[camera] = unrelated
                    destination.objectOrder.append(camera)
                    destination.collections[destination.rootCollectionID]?.objectIDs.append(camera)
                }
                let paste = try destination.paste(copy)
                let history = TransactionHistory(initialSnapshot: destination)
                XCTAssertTrue(history.commit(command: paste.command).isCommitted, label)
                let after = history.currentSnapshot
                try after.validateActions()
                let shot = try XCTUnwrap(after.clips.values.first { $0.name == "Shot" })
                let moves = try XCTUnwrap(after.clips.values.first { $0.name == "Moves" })
                let ids = Dictionary(uniqueKeysWithValues: zip(copy.objects, paste.objects))
                let expected = markers.map { marker in
                    var marker = marker
                    if !home { marker.camera = marker.camera.flatMap { ids[$0] } }
                    return marker
                }
                XCTAssertEqual(shot.action?.markers, expected, label)
                XCTAssertEqual(shot.action?.layers.first?.strips.first?.clipID, moves.id, label)
                XCTAssertEqual(shot.tracks.count, home ? 4 : 1, label)
                XCTAssertEqual(moves.tracks.count, home ? 4 : 1, label)
                XCTAssertEqual(after.objects.count, destination.objects.count + 1 + cameras.count, label)
                XCTAssertEqual(after.shotCamera(clipID: shot.id, tick: 480), expected[1].camera ?? destination.renderSettings.activeCameraID, label)
                XCTAssertEqual(after.shotCamera(clipID: shot.id, tick: 720), expected[2].camera ?? expected[1].camera ?? destination.renderSettings.activeCameraID, label)
                XCTAssertEqual(paste.notes.count, !home && cameras.count < 2 ? 1 : 0, label)
                if !home && cameras.count < 2 {
                    XCTAssertTrue(paste.notes.first?.contains("camera") == true, label)
                    XCTAssertTrue(paste.notes.first?.contains("\(2 - cameras.count) marker") == true, label)
                }
                _ = try history.undo().get()
                XCTAssertEqual(history.currentSnapshot.semanticHash(), destination.semanticHash(), label)
                _ = try history.redo().get()
                XCTAssertEqual(history.currentSnapshot.clips, after.clips, label)
                XCTAssertEqual(history.currentSnapshot.semanticHash(), after.semanticHash(), label)
                XCTAssertEqual(scene.semanticHash(), sourceHash)
            }
        }
    }

    func testCopyDoesNotRepairInvalidCameraMarkers() throws {
        for invalid in [other, ObjectID()] {
            scene.clips[clip]?.action?.markers[1].camera = invalid
            XCTAssertThrowsError(try scene.copyObjects([other])) { error in
                XCTAssertTrue(error.localizedDescription.contains("Cut"))
            }
        }
    }

    func testDeletingEveryAnimatedObjectLeavesNoAnimation() throws {
        let made = try delete([box, other, camera])
        try assertGone([box, other, child, camera], in: made)
        XCTAssertNil(made.propertyAnimation)
        XCTAssertEqual(made.clips.count, 2)
    }

    func testUndoAndRedoRestoreEverything() throws {
        let history = TransactionHistory(initialSnapshot: scene)
        let result = history.commit(command: .deleteObjects(objectIDs: [box, camera], keepChildren: false))
        XCTAssertTrue(result.isCommitted, "\(result)")
        let deleted = history.currentSnapshot
        try assertGone([box, child, camera], in: deleted)
        for _ in 0..<2 {
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.propertyAnimation, scene.propertyAnimation)
            XCTAssertEqual(history.currentSnapshot.clips, scene.clips)
            XCTAssertEqual(history.currentSnapshot.objects, scene.objects)
            XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash())
            _ = try history.redo().get()
            XCTAssertEqual(history.currentSnapshot.propertyAnimation, deleted.propertyAnimation)
            XCTAssertEqual(history.currentSnapshot.semanticHash(), deleted.semanticHash())
        }
    }

    /// An armature takes the keys of its bones along, also from a clip that moves something else.
    func testTheKeysOfBonesGoWithTheirArmature() throws {
        let rig = SkeletonResource.makeTwoBoneRig(), second = SkeletonResource.makeTwoBoneRig()
        XCTAssertNotEqual(rig.id, second.id)
        for armature in [rig, second] { scene.skeletons[armature.id] = armature }
        let turn: (SkeletonResource) -> AnimationTrack = { armature in
            AnimationTrack(target: .jointRotation(armature.id, armature.joints[1].id), keyframes: [
                .init(tick: 0, value: .quat(.identity)), .init(tick: 480, value: .quat(Quatd(axis: [0, 0, 1], angleDegrees: 60)))])
        }
        let going = turn(rig), staying = turn(second), shot = try XCTUnwrap(scene.clips[clip])
        scene.clips[clip]?.tracks += [going, staying]
        scene.clips[clip]?.action?.channels += [going, staying].map { .init(trackID: $0.id, modifiers: [.stepped(ticks: 40)]) }
        // One more clip moves nothing but the bones. Only deleting the whole character takes it along.
        let walk = AnimationClip(name: "Walk", endFrame: 48, tracks: [turn(rig)])
        scene.clips[walk.id] = walk
        try scene.validateActions()

        let history = TransactionHistory(initialSnapshot: scene), before = history.committedSnapshot
        let result = history.commit(command: .deleteSkeleton(skeletonID: rig.id))
        XCTAssertTrue(result.isCommitted, "\(result)")
        let made = history.committedSnapshot
        XCTAssertEqual(Set(made.skeletons.keys), [second.id])
        try assertGone([ObjectID(rawValue: rig.id.rawValue)], in: made)
        XCTAssertEqual(made.clips[clip]?.tracks, shot.tracks + [staying])
        XCTAssertEqual(made.clips[clip]?.action?.channels.map(\.trackID), (shot.tracks + [staying]).map(\.id))
        XCTAssertEqual(made.clips[moves], scene.clips[moves])
        XCTAssertEqual(made.clips[walk.id]?.tracks, [])
        XCTAssertEqual(made.propertyAnimation, scene.propertyAnimation)

        XCTAssertNotNil(try history.undo().get())
        XCTAssertEqual(history.committedSnapshot.clips, before.clips)
        XCTAssertEqual(history.committedSnapshot.skeletons, before.skeletons)
        XCTAssertEqual(history.committedSnapshot.semanticHash(), before.semanticHash())
    }

    /// Objects, skeletons and materials can use the same UUID. The property channel identifies its owner.
    private func sharedOwners() throws -> (rig: SkeletonID, bone: AnimatedPath, paint: AnimatedPath) {
        let rig = SkeletonID(rawValue: other.rawValue), joint = JointNode(name: "Root")
        scene.skeletons[rig] = SkeletonResource(id: rig, name: "Arm", joints: [joint])
        let material = MaterialResource(id: MaterialID(rawValue: other.rawValue), name: "Paint")
        scene.materials[material.id] = material
        let bone = AnimatedPath(other.rawValue, .jointX, element: joint.id.rawValue)
        let paint = AnimatedPath(other.rawValue, .roughness)
        scene.propertyAnimation?.curves += [curve(bone), curve(paint)]
        scene.propertyAnimation?.drivers += [
            .init(target: .init(other.rawValue, .jointY, element: joint.id.rawValue), expression: "r", variables: ["r": paint]),
            .init(target: .init(other.rawValue, .metallic), expression: "r", variables: ["r": paint])]
        try scene.validateLibraryClosure()
        try scene.propertyAnimation?.validate(in: scene)
        return (rig, bone, paint)
    }

    func testCopyOnlyTakesPropertiesOfTheSelectedOwner() throws {
        let (_, bone, paint) = try sharedOwners()
        let target = AnimatedPath(other.rawValue, .locationZ)
        let external = PropertyDriver(target: target, expression: "x + r", variables: ["x": bone, "r": paint])
        scene.propertyAnimation?.drivers.append(external)
        try scene.propertyAnimation?.validate(in: scene)
        for linked in [false, true] {
            let command = DocumentCommand.duplicateObjects(objectIDs: [other], linked: linked)
            let duplicate = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot
            XCTAssertEqual(duplicate.propertyAnimation, scene.propertyAnimation)
        }

        let copy = try scene.copyObjects([other])
        let contents = try XCTUnwrap(copy.contents.scene.propertyAnimation)
        XCTAssertEqual(contents.curves.map(\.target.channel), [.scaleX, .custom])
        XCTAssertEqual(contents.drivers.map(\.target.channel), [.locationY, .locationZ])
        XCTAssertEqual(copy.contents.looseDrivers, 1)
        for home in [true, false] {
            let destination = home ? scene : DocumentSnapshot.makeEmpty()
            let paste = try destination.paste(copy)
            let id = try XCTUnwrap(paste.objects.first)
            XCTAssertNotEqual(id, other)
            let history = TransactionHistory(initialSnapshot: destination)
            let result = history.commit(command: paste.command)
            XCTAssertTrue(result.isCommitted, "\(result)")
            let after = history.currentSnapshot
            try after.propertyAnimation?.validate(in: after)
            let motion = try XCTUnwrap(after.propertyAnimation)
            XCTAssertEqual(motion.curves.count, (destination.propertyAnimation?.curves.count ?? 0) + 2)
            XCTAssertEqual(motion.drivers.count, (destination.propertyAnimation?.drivers.count ?? 0) + (home ? 2 : 1))
            let driver = motion.drivers.first { $0.target == AnimatedPath(id.rawValue, .locationZ) }
            if home {
                XCTAssertEqual(driver?.variables, external.variables)
                XCTAssertEqual(after.objects[other], scene.objects[other])
                XCTAssertTrue(paste.notes.isEmpty)
            } else {
                XCTAssertNil(driver)
                XCTAssertTrue(paste.notes.contains { $0.contains("1 driver") })
                XCTAssertTrue(paste.notes.contains { $0.contains("camera") })
            }
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.semanticHash(), destination.semanticHash())
        }
    }

    func testPastingSharedIDsIncludesBoundRigAndMaterialOnlyOnce() throws {
        let (rig, bone, paint) = try sharedOwners()
        let material = MaterialID(rawValue: paint.owner)
        var data = try XCTUnwrap(scene.objects[other]?.kind.meshData)
        data.materialSlots = [material]
        let vertices = try XCTUnwrap(scene.meshes[data.meshID]).vertices
        data.skinBinding = MeshSkinBinding(skeletonID: rig, vertexWeights: Dictionary(uniqueKeysWithValues: vertices.map {
            ($0.id, VertexSkinInfluence(jointIndices: [0, 0, 0, 0], weights: [1, 0, 0, 0]))
        }))
        scene.objects[other]?.kind = .mesh(data)
        let driver = PropertyDriver(target: .init(other.rawValue, .locationZ), expression: "x + r", variables: ["x": bone, "r": paint])
        scene.propertyAnimation?.drivers.append(driver)
        try scene.validateLibraryClosure()
        try scene.propertyAnimation?.validate(in: scene)
        let copy = try scene.copyObjects([other])
        XCTAssertEqual(copy.contents.looseDrivers, 0)
        XCTAssertEqual(Set(copy.contents.scene.materials.keys), [material])
        XCTAssertEqual(Set(copy.contents.scene.skeletons.keys), [rig])
        for home in [true, false] {
            let destination = home ? scene : DocumentSnapshot.makeEmpty()
            let paste = try destination.paste(copy)
            let id = try XCTUnwrap(paste.objects.first)
            XCTAssertNotEqual(id, other)
            let after = try DocumentReducer.apply(command: paste.command, to: destination, selection: .init()).get().snapshot
            try after.validateLibraryClosure()
            try after.propertyAnimation?.validate(in: after)
            let skin = try XCTUnwrap(after.objects[id]?.kind.meshData)
            let newRig = try XCTUnwrap(skin.skinBinding?.skeletonID)
            XCTAssertNotEqual(newRig, rig)
            let joint = try XCTUnwrap(after.skeletons[newRig]?.joints.first)
            XCTAssertEqual(skin.materialSlots, [material])
            let motion = try XCTUnwrap(after.propertyAnimation)
            let copied = try XCTUnwrap(motion.drivers.first { $0.target == AnimatedPath(id.rawValue, .locationZ) })
            XCTAssertEqual(copied.variables["x"], AnimatedPath(newRig.rawValue, .jointX, element: joint.id.rawValue))
            XCTAssertEqual(copied.variables["r"], paint)
            XCTAssertEqual(motion.curves.filter { $0.target == paint }.count, 1)
            XCTAssertTrue(motion.curves.contains { $0.target == copied.variables["x"] })
        }
    }

    func testDeletingOneOwnerPreservesTheOthersWithTheSameUUID() throws {
        let (rig, bone, paint) = try sharedOwners()
        let original = try XCTUnwrap(scene.propertyAnimation)
        for deleteObject in [true, false] {
            let history = TransactionHistory(initialSnapshot: scene)
            let command: DocumentCommand = deleteObject ? .deleteObjects(objectIDs: [other], keepChildren: false) : .deleteSkeleton(skeletonID: rig)
            let result = history.commit(command: command)
            XCTAssertTrue(result.isCommitted, "\(result)")
            let after = history.currentSnapshot
            try after.propertyAnimation?.validate(in: after)
            var expected = original
            if deleteObject {
                expected.custom.removeAll { $0.path.owner == other.rawValue }
                expected.curves.removeAll { $0.target.owner == other.rawValue && $0.target.channel.isObjectProperty }
                expected.drivers.removeAll { $0.target.owner == other.rawValue && $0.target.channel.isObjectProperty }
            } else {
                expected.curves.removeAll { $0.target == bone }
                expected.drivers.removeAll { $0.target.channel == .jointY }
            }
            XCTAssertEqual(after.propertyAnimation, expected)
            XCTAssertTrue(after.propertyAnimation?.curves.contains { $0.target == paint } == true)
            _ = try history.undo().get()
            XCTAssertEqual(history.currentSnapshot.propertyAnimation, original)
        }
    }

    func testDriverDeletionUsesTheKindsOfBothOwners() throws {
        let (rig, bone, paint) = try sharedOwners()
        let object = AnimatedPath(other.rawValue, .locationX)
        let delete = DocumentCommand.deleteObjects(objectIDs: [other], keepChildren: false)
        let removeRig = DocumentCommand.deleteSkeleton(skeletonID: rig)
        for (reader, input, command, allowed) in [
            (AnimatedPath(camera.rawValue, .locationY), bone, delete, true),
            (AnimatedPath(camera.rawValue, .locationY), paint, delete, true),
            (paint, object, delete, false), (bone, object, delete, false),
            (paint, bone, removeRig, false), (object, bone, removeRig, false)
        ] {
            var start = scene
            let driver = PropertyDriver(target: reader, expression: "input", variables: ["input": input])
            start.propertyAnimation?.drivers.append(driver)
            try start.propertyAnimation?.validate(in: start)
            let history = TransactionHistory(initialSnapshot: start)
            let result = history.commit(command: command)
            let label = "\(reader.channel) reads \(input.channel)"
            if allowed {
                XCTAssertTrue(result.isCommitted, label)
                XCTAssertTrue(history.currentSnapshot.propertyAnimation?.drivers.contains(driver) == true, label)
                try history.currentSnapshot.propertyAnimation?.validate(in: history.currentSnapshot)
            } else {
                guard case .failed(let error) = result else { XCTFail(label); continue }
                let who = reader == paint ? "Paint" : (reader == bone ? "Arm" : "Other")
                let source = input == bone ? "Arm" : "Other"
                XCTAssertTrue(error.localizedDescription.hasPrefix("‘\(who)’ reads"), label)
                XCTAssertTrue(error.localizedDescription.contains("of ‘\(source)’ in a driver"), label)
                XCTAssertFalse(history.canUndo)
                XCTAssertEqual(history.currentSnapshot.semanticHash(), start.semanticHash(), label)
            }
        }
    }

    /// The refusal for a scene with these drivers more: who reads what. The project stays as it was.
    private func refusal(_ readers: [(AnimatedPath, [String: AnimatedPath])], deleting ids: [ObjectID], line: UInt = #line) throws -> String {
        var read = scene
        read.propertyAnimation?.drivers += readers.map { .init(target: $0.0, expression: $0.1.keys.sorted().joined(separator: "+"), variables: $0.1) }
        try read.propertyAnimation?.validate(in: read)
        let history = TransactionHistory(initialSnapshot: read)
        guard case .failed(let error) = history.commit(command: .deleteObjects(objectIDs: ids, keepChildren: false)) else {
            XCTFail("A driver lost its input.", line: line)
            return ""
        }
        XCTAssertEqual(history.currentSnapshot.semanticHash(), read.semanticHash(), line: line)
        XCTAssertFalse(history.canUndo, line: line)
        XCTAssertNil(error.localizedDescription.firstMatch(of: /[0-9A-Fa-f]{8}-[0-9A-Fa-f]{4}/), error.localizedDescription, line: line)
        // Nothing is refused when all the readers go in the same step.
        let owners = readers.map { ObjectID(rawValue: $0.0.owner) }
        if owners.allSatisfy({ read.objects[$0] != nil }) { try assertGone(ids + owners, in: delete(ids + owners, from: read), line: line) }
        return error.localizedDescription
    }

    func testARefusalSaysWhoReadsWhat() throws {
        scene.objects[box]?.name = "Crate"
        scene.objects[camera]?.name = "Wide"
        let x = AnimatedPath(box.rawValue, .locationX), speed = AnimatedPath(box.rawValue, .custom, key: "Speed")
        let reader = AnimatedPath(other.rawValue, .locationZ), second = AnimatedPath(camera.rawValue, .locationZ)
        XCTAssertEqual(try refusal([(reader, ["x": x])], deleting: [box]),
                       "‘Other’ reads Position X of ‘Crate’ in a driver. Remove that driver first, then delete ‘Crate’.")
        XCTAssertEqual(try refusal([(reader, ["x": speed])], deleting: [box]),
                       "‘Other’ reads Speed of ‘Crate’ in a driver. Remove that driver first, then delete ‘Crate’.")
        // The same object twice counts once, and its drivers are plural.
        XCTAssertEqual(try refusal([(reader, ["x": x]), (.init(other.rawValue, .locationX), ["x": x])], deleting: [box]),
                       "‘Other’ reads Position X of ‘Crate’ in drivers. Remove those drivers first, then delete ‘Crate’.")
        XCTAssertEqual(try refusal([(reader, ["x": x, "y": speed])], deleting: [box]),
                       "‘Other’ reads settings of ‘Crate’ in a driver. Remove that driver first, then delete ‘Crate’.")
        let material = MaterialResource(name: "Glow")
        scene.materials[material.id] = material
        XCTAssertEqual(try refusal([(reader, ["x": x]), (second, ["x": x]), (.init(material.id.rawValue, .roughness), ["x": x])], deleting: [box]),
                       "‘Other’ and 2 more read Position X of ‘Crate’ in drivers. Remove those drivers first, then delete ‘Crate’.")
        XCTAssertEqual(try refusal([(.init(material.id.rawValue, .roughness), ["x": x])], deleting: [box]),
                       "‘Glow’ reads Position X of ‘Crate’ in a driver. Remove that driver first, then delete ‘Crate’.")
        // A child that would go along is named, not the parent someone chose.
        XCTAssertEqual(try refusal([(reader, ["x": .init(child.rawValue, .scaleY)])], deleting: [box]),
                       "‘Other’ reads Scale Y of ‘Child’ in a driver. Remove that driver first, then delete ‘Child’.")
    }

    func testAReaderCanBeDeletedAlone() throws {
        scene.propertyAnimation?.drivers.append(.init(target: .init(other.rawValue, .locationZ), expression: "x", variables: ["x": .init(box.rawValue, .locationX)]))
        try assertGone([other], in: delete([other]))
    }

    func testCutTakesTheSameAndRefusesTheSame() throws {
        func cut(_ ids: [ObjectID], from start: DocumentSnapshot) throws -> TransactionOutcome {
            try DocumentReducer.apply(command: start.cutObjects(ids), to: start, selection: .init()).get()
        }
        for ids in [[other], [box], [box, other, camera]] {
            let made = try cut(ids, from: scene)
            XCTAssertEqual(made.snapshot.semanticHash(), try delete(ids).semanticHash())
            XCTAssertTrue(made.label.hasPrefix("Cut "), made.label)
        }
        for path in [AnimatedPath(box.rawValue, .locationX), .init(box.rawValue, .custom, key: "Speed")] {
            var read = scene
            read.propertyAnimation?.drivers.append(.init(target: .init(other.rawValue, .locationZ), expression: "x", variables: ["x": path]))
            var reasons = [String]()
            XCTAssertThrowsError(try cut([box], from: read)) { reasons.append($0.localizedDescription) }
            XCTAssertThrowsError(try delete([box], from: read)) { reasons.append($0.localizedDescription) }
            XCTAssertEqual(Set(reasons).count, 1, "\(reasons)")
            XCTAssertTrue(reasons.first?.hasPrefix("‘Other’ reads ") == true, "\(reasons)")
        }
    }

    /// A strip can play one object's motion on another. Neither may go while the strip needs it.
    func testAnObjectThatAStripPlaysStays() throws {
        scene.clips[clip]?.action?.layers[0].strips[0].slot = .init(source: box, target: other)
        try scene.validateActions()
        for id in [box, other] {
            XCTAssertThrowsError(try delete([id])) {
                XCTAssertTrue($0.localizedDescription.contains("A strip in ‘Base’ of ‘Shot’ plays the motion of"), $0.localizedDescription)
            }
        }
        scene.clips[clip]?.action?.layers = []
        try assertGone([box, child], in: delete([box]))
    }
}
