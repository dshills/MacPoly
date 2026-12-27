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

    /// The settings of a light are not stored while they are standard, and still go over one by one.
    func testNewLightSettingsGoOverOneByOne() throws {
        let plain = LightData(kind: .spot(innerConeDegrees: 20, outerConeDegrees: 40), intensity: 9)
        var soft = plain, first = LightProfile.builtIn[0], second = LightProfile.builtIn[1]
        let box = add("Box", .empty)
        soft.shaping = LightShaping(sourceRadius: 0.4, reach: .except([box]), group: "Lamps", pattern: .profile(first))
        let a = add("Plain", .light(plain)), b = add("Soft", .light(soft))
        XCTAssertTrue(scene.mixed(.settings, in: [a, b]).contains("shaping.sourceRadius"))
        XCTAssertFalse(scene.mixed(.settings, in: [a, b]).contains("shaping.exposureStops"))

        var next = plain
        next.shaping.temperatureKelvin = 2700
        soft.shaping.temperatureKelvin = 2700
        XCTAssertEqual(try light(b, in: share(.updateLight(objectID: a, light: next), [a, b]).scene), soft, "only the warmth changes")
        soft.shaping.temperatureKelvin = nil

        // Back to a standard light on one keeps what the other has.
        next = soft
        next.shaping = .standard
        scene.objects[a]?.kind = .light({ var light = plain; light.shaping.exposureStops = 2; return light }())
        scene.objects[b]?.kind = .light({ var light = soft; light.shaping.exposureStops = 1; return light }())
        XCTAssertEqual(try light(b, in: share(.updateLight(objectID: a, light: plain), [a, b]).scene), soft)

        // A pattern and what the light falls on go over whole, also onto a light with another kind of them.
        swap(&first, &second)
        scene.objects[a]?.kind = .light({ var light = plain; light.shaping.pattern = .profile(second); return light }())
        scene.objects[b]?.kind = .light({ var light = soft; light.shaping.pattern = .picture(ImageID()); return light }())
        next = plain
        next.shaping.pattern = .profile(first)
        next.shaping.reach = .only([box])
        let after = try light(b, in: share(.updateLight(objectID: a, light: next), [a, b]).scene)
        XCTAssertEqual(after.shaping.pattern, .profile(first))
        XCTAssertEqual(after.shaping.reach, .only([box]))
        XCTAssertEqual(after.shaping.sourceRadius, 0.4)
        XCTAssertEqual(after.shaping.group, "Lamps")

        guard let edit = try scene.matching("shaping.sourceRadius", of: .settings, with: [b, a]) else { return XCTFail("nothing to match") }
        let matched = try light(a, in: DocumentReducer.apply(command: edit.command, to: scene, selection: SelectionState()).get().snapshot)
        XCTAssertEqual(matched.shaping.sourceRadius, 0.4)
        XCTAssertNil(matched.shaping.group)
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
        camera.optics.squeeze = 2
        let b = add("B", .camera(camera))
        guard var next = scene.objects[a]?.kind.cameraData else { return XCTFail() }
        next.projection = .perspective(focalLengthMM: 85)
        let after = try share(.updateCamera(objectID: a, camera: next), [b, a]).scene
        XCTAssertEqual(after.objects[b]?.kind.cameraData?.projection, .perspective(focalLengthMM: 85))
        XCTAssertEqual(after.objects[b]?.kind.cameraData?.optics.shiftX, 0.2)
        XCTAssertEqual(after.objects[b]?.kind.cameraData?.optics.squeeze, 2)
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

    func testSharedAddCopiesVisibilityButKeepsReachLocal() throws {
        let owner = cube("Owner"), peer = cube("Peer"), locked = cube("Locked")
        scene.objects[locked]?.locked = true
        let group = VertexGroup(name: "Top", weights: .empty)
        var data = try XCTUnwrap(scene.objects[owner]?.kind.meshData)
        data.vertexGroups = [group]
        scene.objects[owner]?.kind = .mesh(data)
        for hidden in [ModifierPlaces.canvas, .finalRender, [.canvas, .editMode]] {
            let modifier = ModifierSpec(name: "Detail", kind: .displace(strength: 0.4, scale: 2, octaves: 3, seed: 7),
                                        reach: .init(.group(group.id)), hiddenIn: hidden)
            let (after, edit) = try share(.addModifier(objectID: owner, modifier: modifier), [owner, peer, locked])
            XCTAssertEqual(edit.objects, [owner, peer])
            XCTAssertEqual(edit.skipped, [locked])
            XCTAssertEqual(after.objects[locked], scene.objects[locked])
            XCTAssertEqual(after.objects[owner]?.kind.meshData?.modifiers, [modifier])
            let copy = try XCTUnwrap(after.objects[peer]?.kind.meshData?.modifiers.first)
            XCTAssertNotEqual(copy.id, modifier.id)
            XCTAssertNil(copy.reach)
            XCTAssertEqual(copy.hiddenIn, hidden)
        }
    }

    /// The newer modifiers share one case of the enum, and still a Relief is no counterpart of Waves.
    func testShapingModifiersFindTheirOwnType() throws {
        func waves(_ height: Double, _ length: Double) -> ModifierSpec { .init(kind: .shape(.waves(.init(height: height, length: length)))) }
        let relief = ModifierSpec(kind: .shape(.relief(.init(image: nil)))), weld = ModifierSpec(kind: .surface(.weld(.init())))
        var mine = waves(0.1, 1)
        let a = cube("A", modifiers: [relief, weld, mine]), other = waves(0.3, 2), b = cube("B", modifiers: [other]), c = cube("C", modifiers: [relief])
        let group = VertexGroup(name: "Top", weights: .empty)
        guard case .mesh(var data)? = scene.objects[a]?.kind else { return XCTFail() }
        data.vertexGroups = [group]
        scene.objects[a]?.kind = .mesh(data)

        mine[number: "length"] = 5
        mine.hiddenIn = .finalRender
        mine.reach = ModifierReach(.group(group.id))
        let (after, edit) = try share(.updateModifier(objectID: a, modifier: mine), [b, c, a])
        XCTAssertEqual(edit.skipped, [c])
        XCTAssertEqual(after.objects[a]?.kind.meshData?.modifiers.last, mine)
        let changed = after.objects[b]?.kind.meshData?.modifiers.first
        XCTAssertEqual(changed?[number: "length"], 5)
        XCTAssertEqual(changed?[number: "height"], 0.3)
        XCTAssertEqual(changed?.hiddenIn, .finalRender)
        XCTAssertNil(changed?.reach, "the group belongs to A")

        var limited = other
        limited.reach = ModifierReach(.mask)
        let alone = try scene.sharing(.updateModifier(objectID: b, modifier: limited), with: [b, a])
        XCTAssertEqual(alone.objects, [b], "an area stays with its object")
        let removed = try share(.removeModifier(objectID: a, modifierID: relief.id), [b, c, a]).scene
        XCTAssertEqual([a, b, c].map { removed.objects[$0]?.kind.meshData?.modifiers.count }, [2, 1, 0])

        let mixed = scene.mixedModifier(other, of: b, in: [b, a]).mixed
        XCTAssertTrue(mixed.contains("surface"))
        XCTAssertFalse(mixed.contains("hiddenIn"))
        XCTAssertTrue(after.mixedModifier(changed!, of: b, in: [b, a]).mixed.contains("surface"), "the heights still differ")
    }

    /// Each object holds on where it stands.
    func testFollowIsFittedToEachObject() throws {
        let body = cube("Body"), coat = cube("Coat"), a = cube("Shirt"), b = cube("Hat")
        scene.objects[a]?.transform.translation = [1, 0, 0]
        scene.objects[b]?.transform.translation = [0, 3, 0]
        scene.objects[coat]?.transform.translation = [0, 0, 5]
        func fit(_ target: ObjectID, _ host: ObjectID) -> [Double] { FollowSettings.fitted(to: target, host: host, in: scene).fit }
        func follow(_ id: ObjectID) throws -> FollowSettings {
            guard case .follow(let settings)? = scene.objects[id]?.kind.meshData?.modifiers.last?.kind.shaping else { throw CocoaError(.coderValueNotFound) }
            return settings
        }
        scene = try share(.addModifier(objectID: a, modifier: .init(kind: .shape(.follow(.fitted(to: body, host: a, in: scene))))), [a, b]).scene
        XCTAssertEqual(try follow(b).fit, fit(body, b))
        XCTAssertNotEqual(try follow(a).fit, try follow(b).fit)
        var mine = try XCTUnwrap(scene.objects[a]?.kind.meshData?.modifiers.last)
        XCTAssertFalse(scene.mixedModifier(mine, of: a, in: [a, b]).mixed.contains("surface"), "the fit is no difference")

        // They moved since, and a new strength does not fit them again.
        let held = fit(body, b)
        scene.objects[b]?.transform.translation = [0, 4, 0]
        mine[number: "strength"] = 0.5
        scene = try share(.updateModifier(objectID: a, modifier: mine), [a, b]).scene
        XCTAssertEqual(try follow(b).fit, held)
        XCTAssertEqual(try follow(b).strength, 0.5)
        // Something else to follow does, and a click on Mixed too.
        mine.kind = .shape(.follow(.fitted(to: coat, host: a, in: scene)))
        let edit = try share(.updateModifier(objectID: a, modifier: mine), [a, b]).scene
        guard case .follow(let next)? = edit.objects[b]?.kind.meshData?.modifiers.last?.kind.shaping else { return XCTFail() }
        XCTAssertEqual(next.target, coat)
        XCTAssertEqual(next.fit, fit(coat, b))
        XCTAssertNotEqual(next.fit, held)
    }

    /// The Model stage switches the anime look on for everything that is selected.
    func testAnimeLookReachesEverySelectedObject() throws {
        let red = MaterialResource(name: "Red"), blue = MaterialResource(name: "Blue")
        scene.materials = [red.id: red, blue.id: blue]
        let a = cube("A", materials: [red.id]), b = cube("B", materials: [blue.id])
        var next = red
        next.anime = AnimeLook(.cloth)
        scene = try share(.updateMaterial(material: next), [b, a]).scene
        XCTAssertEqual(scene.materials[blue.id]?.anime, AnimeLook(.cloth))
        next.anime?.line = 2
        scene = try share(.updateMaterial(material: next), [b, a]).scene
        XCTAssertEqual(scene.materials[blue.id]?.anime?.line, 2)
        next.anime = nil
        scene = try share(.updateMaterial(material: next), [b, a]).scene
        XCTAssertNil(scene.materials[blue.id]?.anime)
        XCTAssertEqual(scene.materials[blue.id]?.name, "Blue")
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
