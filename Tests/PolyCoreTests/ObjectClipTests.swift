import XCTest
import simd
@testable import PolyCore

final class ObjectClipTests: XCTestCase {
    private struct Scene {
        var document = DocumentSnapshot.makeEmpty()
        var body = ObjectID(), child = ObjectID(), cutter = ObjectID(), parent = ObjectID()
        var material = MaterialID(), rig = SkeletonID(), joint = JointID(), clip = ClipID()
    }

    /// A skinned, painted, animated body with a child and a boolean cutter, below a parent that moved.
    private func makeScene() throws -> Scene {
        var s = Scene()
        func mesh(_ id: ObjectID, _ name: String, at place: SIMD3<Double>, parent: ObjectID? = nil, edit: (inout MeshObjectData, MeshHandle) -> Void = { _, _ in }) {
            let shape = MeshHandle.cube()
            var data = MeshObjectData(meshID: shape.meshID)
            edit(&data, shape)
            s.document.meshes[shape.meshID] = shape
            s.document.meshNames[shape.meshID] = name
            var object = SceneObject(id: id, name: name, collectionID: s.document.rootCollectionID, parentID: parent, kind: .mesh(data))
            object.transform.translation = place
            s.document.objects[id] = object
            s.document.objectOrder.append(id)
            s.document.collections[s.document.rootCollectionID]?.objectIDs.append(id)
        }
        let material = MaterialResource(id: s.material, name: "Paint", metallicFactor: 0.3, roughnessFactor: 0.4)
        s.document.materials[material.id] = material
        let joint = JointNode(id: s.joint, name: "Root")
        s.document.skeletons[s.rig] = SkeletonResource(id: s.rig, name: "Rig", joints: [joint])
        mesh(s.parent, "Parent", at: [10, 0, 0])
        mesh(s.cutter, "Cutter", at: [0, 5, 0])
        mesh(s.body, "Body", at: [1, 2, 3], parent: s.parent) { data, shape in
            data.materialSlots = [material.id]
            data.modifiers = [ModifierSpec(name: "Cut", kind: .boolean(operation: .difference, targetObjectID: s.cutter))]
            data.skinBinding = MeshSkinBinding(skeletonID: s.rig, vertexWeights: Dictionary(uniqueKeysWithValues: shape.vertices.map {
                ($0.id, VertexSkinInfluence(jointIndices: [0, 0, 0, 0], weights: [1, 0, 0, 0]))
            }))
        }
        mesh(s.child, "Child", at: [0, 1, 0], parent: s.body)
        s.document.clips[s.clip] = AnimationClip(id: s.clip, name: "Walk", tracks: [
            AnimationTrack(target: .jointRotation(s.rig, s.joint), keyframes: [Keyframe(tick: 0, value: .quat(.identity))]),
            AnimationTrack(target: .objectTranslation(s.child), keyframes: [Keyframe(tick: 0, value: .vec3([0, 1, 0]))]),
            AnimationTrack(target: .objectTranslation(s.parent), keyframes: [Keyframe(tick: 0, value: .vec3([10, 0, 0]))])
        ])
        s.document.propertyAnimation = PropertyAnimation(custom: [CustomProperty(objectID: s.child, key: "Mood", value: 2)])
        try s.document.validateLibraryClosure()
        return s
    }

    private func apply(_ paste: ObjectPaste, to document: DocumentSnapshot) throws -> (scene: DocumentSnapshot, selection: SelectionState) {
        let result = try DocumentReducer.apply(command: paste.command, to: document, selection: SelectionState()).get()
        return (result.snapshot, result.selection)
    }

    func testPasteInTheSameProjectSharesMaterialsAndTargets() throws {
        let s = try makeScene()
        let paste = try s.document.paste(s.document.copyObjects([s.body]), offset: [0.5, 0, 0])
        let (after, selection) = try apply(paste, to: s.document)
        XCTAssertEqual(paste.objects.count, 2)
        XCTAssertEqual(after.objects.count, 6)
        XCTAssertEqual(selection.selectedObjectIDs, paste.objects)
        let copies = paste.objects.compactMap { after.objects[$0] }
        let body = try XCTUnwrap(copies.first { $0.name.hasPrefix("Body") }), child = try XCTUnwrap(copies.first { $0.name.hasPrefix("Child") })
        XCTAssertEqual(body.parentID, s.parent)
        XCTAssertEqual(child.parentID, body.id)
        XCTAssertEqual(body.transform.translation, [1.5, 2, 3])
        XCTAssertEqual(child.transform.translation, [0, 1, 0])
        let data = try XCTUnwrap(body.kind.meshData)
        XCTAssertEqual(data.materialSlots, [s.material])
        XCTAssertEqual(after.materials.count, s.document.materials.count)
        XCTAssertEqual(data.modifiers.first?.kind.targetObjectID, s.cutter)
        XCTAssertNotEqual(data.meshID, s.document.objects[s.body]?.kind.meshData?.meshID)
        // The copy has a rig of its own, and it moves in the same action.
        let rig = try XCTUnwrap(data.skinBinding?.skeletonID)
        XCTAssertNotEqual(rig, s.rig)
        XCTAssertNotNil(after.skeletons[rig])
        XCTAssertEqual(after.clips.count, 1)
        XCTAssertEqual(after.clips[s.clip]?.tracks.count, 5)
        XCTAssertEqual(Set(after.clips[s.clip]!.tracks.map(\.id)).count, 5)
        XCTAssertEqual(after.propertyAnimation?.custom.count, 2)
    }

    func testPasteInAnotherProjectBringsEverythingAndStaysInPlace() throws {
        let s = try makeScene(), other = DocumentSnapshot.makeEmpty()
        let clip = try s.document.copyObjects([s.body])
        XCTAssertFalse(clip.overlapsOriginals(in: other))
        let paste = try other.paste(clip)
        let (after, _) = try apply(paste, to: other)
        XCTAssertEqual(paste.objects.count, 2)
        XCTAssertEqual(after.objects.count, 3, "the cutter comes along")
        XCTAssertFalse(after.objects.values.contains { $0.name == "Parent" })
        let body = try XCTUnwrap(after.objects.values.first { $0.name == "Body" })
        XCTAssertNil(body.parentID)
        XCTAssertLessThan(simd_distance(after.worldMatrix(objectID: body.id).columns.3, SIMD4(11, 2, 3, 1)), 1e-9)
        let data = try XCTUnwrap(body.kind.meshData)
        XCTAssertEqual(after.materials[try XCTUnwrap(data.materialSlots.first ?? nil)]?.roughnessFactor, 0.4)
        XCTAssertEqual(data.modifiers.first?.kind.targetObjectID.flatMap { after.objects[$0]?.name }, "Cutter")
        XCTAssertEqual(after.skeletons.count, 1)
        XCTAssertEqual(after.clips.values.first?.tracks.count, 2, "the parent's own track stays behind")
        XCTAssertEqual(after.renderSettings.activeClipID, after.clips.keys.first)
        try after.validateLibraryClosure()

        // A second paste shares the material, and a material that changed since is not touched.
        let (twice, _) = try apply(after.paste(clip), to: after)
        XCTAssertEqual(twice.materials.count, after.materials.count)
        XCTAssertEqual(twice.objects.count, 6)
        var changed = after
        for id in changed.materials.keys { changed.materials[id]?.roughnessFactor = 0.9 }
        let (third, _) = try apply(changed.paste(clip), to: changed)
        XCTAssertEqual(Set(third.materials.values.map(\.roughnessFactor)).intersection([0.4, 0.9]), [0.4, 0.9])
    }

    func testRecordedMotionBakedSmokeAndJointsComeAlong() throws {
        var s = try makeScene()
        let shape = try XCTUnwrap(s.document.objects[s.child]?.kind.meshData.flatMap { s.document.meshes[$0.meshID] })
        let rest = shape.vertices.map { SIMD3(Double($0.position.x), Double($0.position.y), Double($0.position.z)) }
        let recorded = MeshCache(motion: try MeshMotion(mesh: shape, fps: 24, startFrame: 0, frames: [rest, rest.map { $0 + SIMD3(0, 1, 0) }]), name: "Hop")
        s.document.meshCaches[s.child] = recorded
        var volume = SceneVolume(kind: .smoke), smoking = SceneObject(name: "Plume", collectionID: s.document.rootCollectionID, parentID: s.body, kind: .empty)
        volume.simulation?.emitters = [GasEmitter(objectID: s.child)]
        smoking.volume = volume
        s.document.objects[smoking.id] = smoking
        s.document.objectOrder.append(smoking.id)
        s.document.collections[s.document.rootCollectionID]?.objectIDs.append(smoking.id)
        let smoke = try VolumeBake.synthetic(dimensions: [8, 8, 8]) { _, _ in (1, 0, 0) }
        s.document.volumeBakes[smoking.id] = smoke
        s.document.physics = ScenePhysics(joints: [PhysicsJoint(name: "Hinge", kind: .hinge, first: s.body, second: s.child),
                                                   PhysicsJoint(name: "Loose", kind: .hinge, first: s.body, second: s.parent)])
        let clip = try s.document.copyObjects([s.body])
        for (place, before) in [(s.document, 1), (DocumentSnapshot.makeEmpty(), 0)] {
            let (after, _) = try apply(place.paste(clip), to: place)
            let news = Set(after.objects.keys).subtracting(place.objects.keys)
            let child = try XCTUnwrap(news.first { after.objects[$0]?.name.hasPrefix("Child") == true })
            XCTAssertEqual(after.meshCaches[child], recorded)
            XCTAssertEqual(after.meshCaches.count, before + 1)
            let joints = (after.physics?.joints ?? []).filter { news.contains($0.first) }
            XCTAssertEqual(joints.map(\.name), ["Hinge"], "a joint to something that stayed behind is not copied")
            XCTAssertEqual(joints.first?.second, child)
            let plume = try XCTUnwrap(news.first { after.objects[$0]?.volume != nil })
            XCTAssertEqual(after.volumeBakes[plume], smoke)
            XCTAssertEqual(after.volumeBakes.count, before + 1)
            XCTAssertEqual(after.objects[plume]?.volume?.sourceIDs, [child], "the smoke points at the copied emitter")
        }
        // Smoke that is copied alone brings its emitter into another project, and keeps the one in its own.
        let alone = try s.document.copyObjects([smoking.id]), empty = DocumentSnapshot.makeEmpty()
        let away = try apply(empty.paste(alone), to: empty).scene, home = try apply(s.document.paste(alone), to: s.document).scene
        XCTAssertEqual(away.objects.values.first { $0.volume != nil }?.volume?.sourceIDs, away.objects.values.filter { $0.name == "Child" }.map(\.id))
        XCTAssertEqual(home.volumeBakes.count, 2)
        XCTAssertEqual(home.objects.values.filter { $0.volume?.sourceIDs == [s.child] }.count, 2)
    }

    /// Groups, areas and the shaping modifiers point at groups, bones, objects and pictures. Every copy needs its own, or ones that are there.
    func testVertexGroupsAndShapingModifiersComeAlong() throws {
        var s = try makeScene()
        let png = try XCTUnwrap(Data(base64Encoded: "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mNk+M9QDwADhgGAWjR9awAAAABJRU5ErkJggg=="))
        let picture = ImageResource(id: ImageID(), name: "Bark", format: .png, width: 1, height: 1, encodedBytes: png)
        s.document.images[picture.id] = picture
        let shape = try XCTUnwrap(s.document.meshes[XCTUnwrap(s.document.objects[s.body]?.kind.meshData).meshID])
        let moss = VertexGroup(name: "Moss", weights: .init(Dictionary(uniqueKeysWithValues: shape.vertices.enumerated().map { ($1.id, Float($0 + 1) / 8) })))
        let kinds: [ShapingModifier] = [
            .relief(.init(image: picture.id)), .waves(.init(center: s.cutter)), .hide, .triangulate, .span(.init(from: s.parent, to: s.cutter)),
            .build(.init()), .follow(.init(target: s.cutter)), .body(.init()), .project(.init(source: s.cutter))
        ]
        let areas: [ModifierReach] = [.init(.group(moss.id)), .init(.bone(s.joint), inverted: true), .init(.mask), .init(.near(.init(object: s.cutter, full: 0.2, end: 1))),
                                      .init(.picture(.init(image: picture.id, uvLayer: nil)))]
        var data = try XCTUnwrap(s.document.objects[s.body]?.kind.meshData)
        data.vertexGroups = [moss]
        data.modifiers = kinds.enumerated().map { i, kind in
            var modifier = ModifierSpec(name: "\(i)", kind: .shape(kind))
            modifier.reach = areas[i % areas.count]
            modifier.hiddenIn = i == 2 ? .finalRender : nil
            return modifier
        }
        s.document.objects[s.body]?.kind = .mesh(data)
        try s.document.validateLibraryClosure()

        for (home, target) in [(true, s.document), (false, DocumentSnapshot.makeEmpty())] {
            let paste = try target.paste(s.document.copyObjects([s.body])), (after, _) = try apply(paste, to: target)
            try after.validateLibraryClosure()
            let object = try XCTUnwrap(paste.objects.compactMap { after.objects[$0] }.first { $0.name.hasPrefix("Body") }), copy = try XCTUnwrap(object.kind.meshData)
            let mesh = try XCTUnwrap(after.meshes[copy.meshID]), rig = try XCTUnwrap(copy.skinBinding.flatMap { after.skeletons[$0.skeletonID] })
            XCTAssertEqual(copy.vertexGroups.map(\.name), ["Moss"])
            XCTAssertEqual(copy.vertexGroups[0].weights.dense(on: mesh), moss.weights.dense(on: shape))
            XCTAssertEqual(copy.modifiers.map(\.name), data.modifiers.map(\.name))
            XCTAssertEqual(copy.modifiers[2].hiddenIn, .finalRender)
            func name(_ id: ObjectID?) -> String? { id.flatMap { after.objects[$0]?.name } }
            for (modifier, original) in zip(copy.modifiers, kinds) {
                guard let kind = modifier.kind.shaping else { XCTFail("\(modifier.name) is gone"); continue }
                XCTAssertEqual(kind.name, original.name)
                switch kind {
                case .relief(let v): XCTAssertNotNil(v.image.flatMap { after.images[$0] })
                case .waves(let v): XCTAssertEqual(name(v.center), "Cutter")
                case .span(let v): XCTAssertEqual([name(v.from), name(v.to)], ["Parent", "Cutter"])
                case .follow(let v): XCTAssertEqual(name(v.target), "Cutter")
                case .project(let v): XCTAssertEqual(name(v.source), "Cutter")
                default: XCTAssertEqual(kind, original)
                }
                switch modifier.reach?.source {
                case .group(let id): XCTAssertEqual(copy.vertexGroups.first { $0.id == id }?.name, "Moss")
                case .bone(let id): XCTAssertTrue(rig.joints.contains { $0.id == id } && modifier.reach?.inverted == true, "home \(home)")
                case .near(let v): XCTAssertEqual(name(v.object), "Cutter")
                case .picture(let v): XCTAssertNotNil(after.images[v.image])
                case .mask: break
                default: XCTFail("\(modifier.name) lost its area")
                }
            }
        }
    }

    func testCutAndPasteIsWholeAndUndoes() throws {
        let s = try makeScene()
        let clip = try s.document.copyObjects([s.body, s.cutter])
        let history = TransactionHistory(initialSnapshot: s.document)
        let cut = history.commit(command: try s.document.cutObjects([s.body, s.cutter]))
        XCTAssertTrue(cut.isCommitted, "\(cut)")
        XCTAssertFalse(clip.overlapsOriginals(in: history.currentSnapshot))
        XCTAssertTrue(history.commit(command: try history.currentSnapshot.paste(clip).command).isCommitted)
        XCTAssertEqual(history.currentSnapshot.objects.count, 4)
        XCTAssertEqual(Set(history.currentSnapshot.objects.values.map(\.name)), ["Parent", "Body", "Child", "Cutter"])
        XCTAssertEqual(history.currentSnapshot.skeletons.count, 1, "the rig is taken up again")
        XCTAssertEqual(history.currentSnapshot.propertyAnimation?.custom.count, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.objects.count, 1)
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), s.document.semanticHash())
    }

    func testRefusals() throws {
        var s = try makeScene()
        XCTAssertThrowsError(try s.document.copyObjects([]))
        let clip = try s.document.copyObjects([s.child])
        s.document.collections[s.document.rootCollectionID]?.locked = true
        XCTAssertThrowsError(try s.document.paste(clip))
        s.document.isReadOnly = true
        XCTAssertThrowsError(try s.document.paste(clip))
    }
}
