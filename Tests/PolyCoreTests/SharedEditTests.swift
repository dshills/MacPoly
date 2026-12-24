import simd
import XCTest
@testable import PolyCore

final class SharedEditTests: XCTestCase {
    private var scene = DocumentSnapshot.makeEmpty()

    override func setUp() { scene = .makeEmpty() }

    @discardableResult
    private func add(_ name: String, _ kind: ObjectKind, at place: SIMD3<Double> = .zero) -> ObjectID {
        var object = SceneObject(name: name, collectionID: scene.rootCollectionID, kind: kind)
        object.transform.translation = place
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func cube(_ name: String, modifiers: [ModifierSpec] = [], materials: [MaterialID?] = []) -> ObjectID {
        let mesh = MeshHandle.cube()
        scene.meshes[mesh.meshID] = mesh
        var data = MeshObjectData(meshID: mesh.meshID)
        data.modifiers = modifiers
        data.materialSlots = materials
        return add(name, .mesh(data))
    }

    private func share(_ command: DocumentCommand, _ ids: [ObjectID]) throws -> (scene: DocumentSnapshot, edit: SharedEdit) {
        let edit = try scene.sharing(command, with: ids), history = TransactionHistory(initialSnapshot: scene)
        let result = history.commit(command: edit.command)
        XCTAssertTrue(result.isCommitted, "\(result)")
        let after = history.currentSnapshot
        _ = try history.undo().get()
        XCTAssertEqual(history.currentSnapshot.semanticHash(), scene.semanticHash(), "one step takes all of it back")
        return (after, edit)
    }

    private func light(_ id: ObjectID, in scene: DocumentSnapshot) throws -> LightData {
        guard case .light(let light)? = scene.objects[id]?.kind else { throw PolyCoreError.objectNotFound(id) }
        return light
    }

    func testOnlyTheFieldThatChangedGoesToTheOtherLights() throws {
        let sun = LightData(kind: .directional, color: [1, 0.9, 0.8], intensity: 3), spot = LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), color: [0, 0, 1], intensity: 9, range: 4)
        let a = add("Spot", .light(spot)), b = add("Sun", .light(sun)), c = add("Lamp", .light(.init(kind: .spot(innerConeDegrees: 5, outerConeDegrees: 60)))), other = add("Empty", .empty)
        var locked = LightData(); locked.intensity = 1
        let d = add("Locked", .light(locked))
        scene.objects[d]?.locked = true
        let ids = [b, c, other, d, a]

        var next = spot
        next.intensity = 50
        var (after, edit) = try share(.updateLight(objectID: a, light: next), ids)
        XCTAssertEqual(edit.objects, [a, b, c])
        XCTAssertEqual(edit.skipped, [other, d])
        for id in [a, b, c] { XCTAssertEqual(try light(id, in: after).intensity, 50) }
        XCTAssertEqual(try light(b, in: after).color, [1, 0.9, 0.8])
        XCTAssertEqual(try light(b, in: after).kind, .directional)
        XCTAssertEqual(try light(d, in: after).intensity, 1)

        // A sun has no cone.
        next = spot
        next.kind = .spot(innerConeDegrees: 20, outerConeDegrees: 45)
        (after, edit) = try share(.updateLight(objectID: a, light: next), ids)
        XCTAssertEqual(edit.objects, [a, c])
        XCTAssertEqual(try light(c, in: after).kind, .spot(innerConeDegrees: 5, outerConeDegrees: 45))
        // Another type and a color come over whole, and so does an option that was off.
        next.kind = .area(width: 1, height: 2)
        next.color = [0, 1, 1]
        next.range = nil
        after = try share(.updateLight(objectID: a, light: next), ids).scene
        XCTAssertEqual(try light(b, in: after).kind, .area(width: 1, height: 2))
        XCTAssertEqual(try light(b, in: after).color, [0, 1, 1])

        let mixed = scene.mixedSettings(of: a, in: ids)
        XCTAssertTrue(mixed.contains("intensity") && mixed.contains("kind") && mixed.contains("color") && mixed.contains("kind.spot.outerConeDegrees"))
        XCTAssertFalse(mixed.contains("castsShadows"))
    }

    func testMatchingGivesTheOthersOneValue() throws {
        let spot = LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), intensity: 9, range: 4)
        let a = add("Spot", .light(spot)), b = add("Sun", .light(.init(kind: .directional, intensity: 3))), c = add("Lamp", .light(.init(kind: .spot(innerConeDegrees: 5, outerConeDegrees: 60), intensity: 9)))
        func match(_ path: String) throws -> (DocumentSnapshot, [ObjectID]) {
            guard let edit = try scene.matching(path, of: .settings, with: [a, b, c]) else { return (scene, []) }
            return (try DocumentReducer.apply(command: edit.command, to: scene, selection: SelectionState()).get().snapshot, edit.objects)
        }
        var (after, changed) = try match("intensity")
        XCTAssertEqual(changed, [b])
        XCTAssertEqual(try light(b, in: after).intensity, 9)
        (after, changed) = try match("kind.spot.outerConeDegrees")
        XCTAssertEqual(changed, [c], "a sun has no cone")
        XCTAssertEqual(try light(c, in: after).kind, .spot(innerConeDegrees: 5, outerConeDegrees: 40))
        (after, changed) = try match("kind")
        XCTAssertEqual(try [b, c].map { try light($0, in: after).kind }, [spot.kind, spot.kind])
        (after, changed) = try match("range")
        XCTAssertEqual(try light(b, in: after).range, 4)
        XCTAssertEqual(try match("castsShadows").1, [])
        XCTAssertFalse(scene.mixed(.settings, in: [a, b]).contains("kind.spot.outerConeDegrees"))
        XCTAssertTrue(scene.mixed(.settings, in: [a, b]).contains("kind"))
    }

    func testCamerasShareALens() throws {
        var camera = CameraData()
        camera.projection = .perspective(focalLengthMM: 35)
        let a = add("A", .camera(camera))
        camera.optics.shiftX = 0.2
        let b = add("B", .camera(camera))
        guard var next = scene.objects[a]?.kind.cameraData else { return XCTFail() }
        next.projection = .perspective(focalLengthMM: 85)
        let after = try share(.updateCamera(objectID: a, camera: next), [b, a]).scene
        XCTAssertEqual(after.objects[b]?.kind.cameraData?.projection, .perspective(focalLengthMM: 85))
        XCTAssertEqual(after.objects[b]?.kind.cameraData?.optics.shiftX, 0.2)
        // A camera cannot focus on itself.
        next.optics.focus = CameraFocus()
        next.optics.focus?.objectID = b
        XCTAssertEqual(try scene.sharing(.updateCamera(objectID: a, camera: next), with: [b, a]).skipped, [b])
    }

    func testModifiersAreMatchedByTypeAndPlace() throws {
        func array(_ count: Int, _ offset: SIMD3<Double>) -> ModifierSpec { .init(kind: .array(count: count, offset: offset, rotationDegrees: .zero, scale: .one)) }
        let smooth = ModifierSpec(kind: .smooth(factor: 0.5, iterations: 3)), mine = [array(2, [1, 0, 0]), array(3, [0, 1, 0])]
        let a = cube("A", modifiers: mine), b = cube("B", modifiers: [array(5, [4, 5, 6]), smooth, array(7, [7, 8, 9])]), c = cube("C", modifiers: [array(9, .zero)])
        var second = mine[1]
        second.kind = .array(count: 3, offset: [0, 2, 0], rotationDegrees: .zero, scale: .one)
        second.enabled = false
        let (after, edit) = try share(.updateModifier(objectID: a, modifier: second), [b, c, a])
        XCTAssertEqual(edit.skipped, [c], "it has one array only")
        let changed = after.objects[b]?.kind.meshData?.modifiers
        XCTAssertEqual(changed?.map(\.id), scene.objects[b]?.kind.meshData?.modifiers.map(\.id))
        XCTAssertEqual(changed?[2].kind, .array(count: 7, offset: [7, 2, 9], rotationDegrees: .zero, scale: .one), "only Y was changed")
        XCTAssertEqual(changed?.map(\.enabled), [true, true, false])
        let mixed = scene.mixedModifier(mine[0], of: a, in: [b, c, a])
        XCTAssertEqual(mixed.count, 3)
        XCTAssertTrue(mixed.mixed.contains("array.count"))
        XCTAssertFalse(mixed.mixed.contains("array.scale") || mixed.mixed.contains("enabled"))

        let added = try share(.addModifier(objectID: a, modifier: smooth), [b, c, a]).scene
        let own = [a, b, c].compactMap { added.objects[$0]?.kind.meshData?.modifiers.last?.id }
        XCTAssertEqual(Set(own).count, 3)
        let removed = try share(.removeModifier(objectID: a, modifierID: mine[0].id), [b, c, a]).scene
        XCTAssertEqual([a, b, c].map { removed.objects[$0]?.kind.meshData?.modifiers.count }, [1, 2, 0])
        // Cutting B with B makes no sense.
        let cut = try scene.sharing(.addModifier(objectID: a, modifier: .init(kind: .boolean(operation: .difference, targetObjectID: b))), with: [b, c, a])
        XCTAssertEqual(cut.objects, [a, c])
    }

    func testMaterialsKeepWhatWasNotChanged() throws {
        var red = MaterialResource(name: "Red", roughnessFactor: 0.2), blue = MaterialResource(name: "Blue", roughnessFactor: 0.9)
        red.baseColorFactor = [1, 0, 0, 1]; blue.baseColorFactor = [0, 0, 1, 1]
        scene.materials = [red.id: red, blue.id: blue]
        let a = cube("A", materials: [red.id]), b = cube("B", materials: [blue.id]), c = cube("C", materials: [blue.id]), d = cube("D", materials: [nil]), apart = cube("E", materials: [red.id])
        var next = red
        next.roughnessFactor = 0.5
        let (after, edit) = try share(.updateMaterial(material: next), [b, c, d, a])
        XCTAssertEqual(edit.objects, [a, b, c])
        XCTAssertEqual(edit.skipped, [d])
        XCTAssertEqual(after.materials[blue.id]?.roughnessFactor, 0.5)
        XCTAssertEqual(after.materials[blue.id]?.baseColorFactor, [0, 0, 1, 1])
        XCTAssertEqual(after.materials[blue.id]?.name, "Blue")
        let given = try share(.assignMaterial(objectID: a, slotIndex: 0, materialID: red.id), [b, c, d, a]).scene
        XCTAssertEqual([b, c, d].map { given.objects[$0]?.kind.meshData?.materialSlots.first }, [red.id, red.id, red.id])
        let mixed = scene.mixedMaterial(slot: 0, of: a, in: [b, a])
        XCTAssertTrue(mixed.assignment && mixed.settings.contains("roughnessFactor"))
        XCTAssertFalse(mixed.settings.contains("metallicFactor"))
        XCTAssertFalse(scene.mixedMaterial(slot: 0, of: a, in: [apart, a]).assignment)
    }

    func testTransformCellsSetOneAxisOnAll() throws {
        let a = add("A", .empty, at: [1, 2, 3]), b = add("B", .empty, at: [4, 2, 6]), child = add("Child", .empty, at: [1, 0, 0])
        scene.objects[child]?.parentID = b
        var cells = try SharedTransformFields(scene: scene, objects: [a, b], world: false)
        XCTAssertTrue(cells.isMixed(.position, 0) && !cells.isMixed(.position, 1) && !cells.isMixed(.scale, 0))
        XCTAssertEqual(try cells.transforms(in: scene), [:])
        cells[.position, 0] = "1"
        cells[.rotation, 1] = "90"
        var moved = scene
        moved.objects[b]?.transform.translation.z = 8
        let places = try cells.transforms(in: moved)
        XCTAssertEqual(places[a]?.translation, [1, 2, 3])
        XCTAssertEqual(places[b]?.translation, [1, 2, 8], "a cell that nobody touched does not put it back")
        XCTAssertEqual(places[b]!.rotation.toEulerXYZDegrees().y, 90, accuracy: 1e-6)
        cells[.position, 0] = ""
        XCTAssertEqual(try cells.transforms(in: scene)[b]?.translation, [4, 2, 6])
        cells[.position, 0] = "far"
        XCTAssertThrowsError(try cells.transforms(in: scene))
        var world = try SharedTransformFields(scene: scene, objects: [a, child], world: true)
        world[.position, 0] = "2"
        XCTAssertEqual(try world.transforms(in: scene)[child]?.translation.x ?? 0, -2, accuracy: 1e-9)
    }
}
