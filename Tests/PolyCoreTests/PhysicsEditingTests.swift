import PolyCore
import PolyAutomation
import PolyGeometry
import XCTest
import simd

/// What the physics controls decide, checked without a window.
final class PhysicsEditingTests: XCTestCase {
    private func run(_ doc: DocumentSnapshot, _ command: DocumentCommand) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot
    }

    /// Boxes of one metre, each with its own place and size.
    private func scene(_ boxes: [(name: String, transform: Transform)]) throws -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var doc = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for box in boxes {
            let mesh = MeshHandle.cube(size: SIMD3(1, 1, 1))
            let object = SceneObject(name: box.name, collectionID: doc.rootCollectionID, transform: box.transform, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try run(doc, .addObject(object: object, mesh: mesh))
            ids.append(object.id)
        }
        return (doc, ids)
    }

    private func pair(_ first: ObjectPhysics? = nil, _ second: ObjectPhysics? = nil) throws -> (doc: DocumentSnapshot, ids: [ObjectID]) {
        var (doc, ids) = try scene([("Door", .init(translation: [0, 0, 0])), ("Post", .init(translation: [1.2, 0, 0]))])
        doc = try run(doc, .setObjectPhysics(settings: [ids[0]: first, ids[1]: second]))
        return (doc, ids)
    }

    // MARK: - Selection

    func testChoosingAKindGivesValidSettings() throws {
        let (doc, ids) = try pair(ObjectPhysics(kind: .obstacle, shape: .mesh, friction: 0.9))
        for kind in ObjectPhysics.Kind.allCases {
            let edits = PhysicsSelection(doc, selected: ids, active: nil).choosing(kind)
            let next = try run(doc, .setObjectPhysics(settings: edits))
            XCTAssertEqual(Set(ids.map { next.objects[$0]?.physics?.kind }), [kind])
            XCTAssertEqual(next.objects[ids[0]]?.physics?.friction, 0.9, "Settings that still apply are kept.")
        }
        XCTAssertEqual(ObjectPhysics.starting(as: .soft, from: nil).fabric.preset, .jelly)
        let cloth = ObjectPhysics.starting(as: .cloth, from: ObjectPhysics(kind: .rigid, fabric: PhysicsFabric().applying(.silk)))
        XCTAssertEqual(cloth.fabric.preset, .silk)
    }

    func testASheetThatBecomesClothIsShadedSmooth() throws {
        let smooth = UInt32(PG_FACE_SMOOTH.rawValue)
        var doc = DocumentSnapshot.makeEmpty()
        let sheet = MeshHandle.plane(width: 1, depth: 1, segX: 3, segZ: 3), box = MeshHandle.cube(size: .one)
        let ids = try [sheet, box].map { mesh in
            let object = SceneObject(name: "Shape", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID)))
            doc = try run(doc, .addObject(object: object, mesh: mesh))
            return object.id
        }
        func isSmooth(_ mesh: MeshHandle, _ doc: DocumentSnapshot) -> Bool { doc.meshes[mesh.meshID]!.faces.contains { $0.flags & smooth != 0 } }
        for kind in ObjectPhysics.Kind.allCases {
            let next = try run(doc, PhysicsSelection(doc, selected: ids, active: nil).command(choosing: kind, in: doc))
            XCTAssertEqual(ids.map { next.objects[$0]?.physics?.kind }, [kind, kind])
            XCTAssertEqual(isSmooth(sheet, next), kind == .cloth)
            XCTAssertFalse(isSmooth(box, next), "A shape with corners keeps them.")
        }
        // Someone who then wants flat shading keeps it.
        var flat = doc
        flat = try run(flat, .setObjectPhysics(settings: [ids[0]: ObjectPhysics(kind: .cloth)]))
        XCTAssertFalse(isSmooth(sheet, try run(flat, PhysicsSelection(flat, selected: [ids[0]], active: nil).command(choosing: .cloth, in: flat))))
    }

    func testAOneFaceSheetIsMadeFinerForCloth() throws {
        var doc = DocumentSnapshot.makeEmpty()
        let sheet = MeshHandle.plane(width: 2, depth: 1), corner = sheet.vertices[0].id
        let object = SceneObject(name: "Sheet", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: sheet.meshID)))
        doc = try run(doc, .addObject(object: object, mesh: sheet))
        func chosen(_ doc: DocumentSnapshot) -> PhysicsSelection { PhysicsSelection(doc, selected: [object.id], active: nil) }
        for kind in [ObjectPhysics.Kind.rigid, .obstacle] {
            let solid = try run(doc, .setObjectPhysics(settings: [object.id: ObjectPhysics(kind: kind)]))
            XCTAssertNil(chosen(solid).coarseNote(in: solid))
            XCTAssertNil(try chosen(solid).refining(in: solid))
        }
        doc = try run(doc, .setObjectPhysics(settings: [object.id: ObjectPhysics(kind: .cloth, fabric: .init(pinnedVertexIDs: [corner]))]))
        XCTAssertEqual(chosen(doc).coarseNote(in: doc), "It has only 1 face, so it cannot bend.")
        let fine = try run(doc, XCTUnwrap(chosen(doc).refining(in: doc))), mesh = try XCTUnwrap(fine.meshes[sheet.meshID])
        XCTAssertEqual(mesh.faceCount, 256)
        XCTAssertEqual(mesh.vertices.count, 17 * 17, "The faces stay connected.")
        XCTAssertTrue(mesh.faces.allSatisfy { $0.flags & UInt32(PG_FACE_SMOOTH.rawValue) != 0 })
        XCTAssertEqual(fine.objects[object.id]?.physics?.fabric.pinnedVertexIDs, [corner])
        let old = sheet.vertices[0].position, new = try XCTUnwrap(mesh.vertices.first { $0.id == corner }).position
        XCTAssertEqual([old.x, old.y, old.z], [new.x, new.y, new.z], "The pin holds the same corner.")
        XCTAssertNil(chosen(fine).coarseNote(in: fine))
        XCTAssertNil(try chosen(fine).refining(in: fine))
    }

    func testMixedValuesAndSharedEdits() throws {
        let (doc, ids) = try pair(ObjectPhysics(mass: 2, bounce: 0.3), ObjectPhysics(mass: 5, bounce: 0.3))
        let chosen = PhysicsSelection(doc, selected: ids, active: ids[0])
        XCTAssertNil(chosen.common(\.mass))
        XCTAssertEqual(chosen.common(\.bounce), 0.3)
        XCTAssertEqual(chosen.kind, .rigid)
        XCTAssertEqual(chosen.changing { $0.mass = 5 }.keys.map { $0 }, [ids[0]], "Objects that have the value already are left alone.")
        let next = try run(doc, .setObjectPhysics(settings: chosen.changing { $0.friction = 1 }))
        XCTAssertEqual(ids.map { next.objects[$0]?.physics?.mass }, [2, 5], "One edit changes one setting.")
        let gone = try run(doc, .setObjectPhysics(settings: chosen.removing))
        XCTAssertTrue(ids.allSatisfy { gone.objects[$0]?.physics == nil })
    }

    func testPartlyPhysicalSelectionSaysSo() throws {
        let (doc, ids) = try pair(ObjectPhysics())
        let chosen = PhysicsSelection(doc, selected: ids, active: nil)
        XCTAssertNil(chosen.kind)
        XCTAssertTrue(chosen.hasPhysics)
        XCTAssertEqual(chosen.note, "1 of 2 objects takes part. Choose one above to make them all the same.")
        XCTAssertEqual(chosen.changing { $0.mass = 3 }.count, 1)
        let (other, both) = try pair(ObjectPhysics(), ObjectPhysics(kind: .obstacle))
        XCTAssertTrue(PhysicsSelection(other, selected: both, active: nil).note!.contains("different ways"))
        XCTAssertNil(PhysicsSelection(other, selected: [both[0]], active: nil).note)
    }

    // MARK: - Numbers

    func testNumbersAreReadWithTheirUnits() throws {
        let length = PhysicsQuantity.length("Height", in: .centimeters, range: -10...10)
        XCTAssertEqual(length.text(0.5), "50")
        XCTAssertEqual(try length.check("50").get(), 0.5, accuracy: 1e-12)
        XCTAssertEqual(try length.check(" 2 m ").get(), 2, accuracy: 1e-12)
        XCTAssertEqual(try length.check("5mm").get(), 0.005, accuracy: 1e-12)
        XCTAssertEqual(try PhysicsQuantity.mass.check("250 g").get(), 0.25, accuracy: 1e-12)
        XCTAssertEqual(try PhysicsQuantity.mass.check("3kg").get(), 3)
        XCTAssertEqual(try PhysicsQuantity.degrees("To", range: -.pi ... .pi).check("180°").get(), .pi)
        XCTAssertEqual(PhysicsQuantity.percent("Bounce").text(0.1), "10")
        XCTAssertEqual(PhysicsQuantity.mass.text(0.0001), "0.0001")
        XCTAssertEqual(PhysicsQuantity.length("T", in: .meters, range: 0...1).text(0.00001), "0.00001")
        XCTAssertEqual(PhysicsQuantity.mass.text(1e9), "1000000000")
    }

    func testWrongNumbersGiveAReason() {
        func reason(_ quantity: PhysicsQuantity, _ text: String) -> String? {
            if case .failure(let problem) = quantity.check(text) { problem.message } else { nil }
        }
        XCTAssertEqual(reason(.mass, "0"), "Mass must be 0.0001 kg or more.")
        XCTAssertEqual(reason(.mass, "2e9"), "Mass must be 1,000,000,000 kg or less.")
        XCTAssertEqual(reason(.mass, ""), "Type a number.")
        XCTAssertEqual(reason(.mass, "kg"), "Type a number.")
        for text in ["heavy", "nan", "inf", "0x10", "1,5", "1 2"] { XCTAssertEqual(reason(.mass, text), "‘\(text)’ is not a number.") }
        XCTAssertEqual(reason(.percent("Bounce"), "120"), "Bounce must be 100% or less.")
        XCTAssertEqual(reason(.degrees("Turn", range: -.pi ... .pi), "-200"), "Turn must be -180° or more.")
        XCTAssertEqual(reason(.init(name: "Last frame", range: 1...100, isWhole: true), "2.5"), "Last frame must be a whole number.")
    }

    // MARK: - Joints

    func testEveryNewJointIsValidAndSitsBetweenTheObjects() throws {
        let turned = Quatd(axis: [0, 1, 0], angleDegrees: 30)
        let (doc, ids) = try scene([("Door", .init(translation: [0, 0, 0], rotation: turned, scale: [1, 2, 0.1])),
                                    ("Post", .init(translation: [2, 0, 0], scale: [0.2, 2, -0.2]))])
        let placement = PhysicsJointPlacement(snapshot: doc)
        for kind in PhysicsJoint.Kind.allCases {
            for second in [doc.objects[ids[1]], nil] {
                let joint = placement.make(kind, first: doc.objects[ids[0]]!, second: second)
                let next = try run(doc, .setScenePhysics(world: .init(), joints: [joint]))
                XCTAssertEqual(next.physics?.joints.first?.name, kind.title)
                XCTAssertNotNil(placement.axis(joint), "\(kind) starts along a world axis")
            }
        }
        let hinge = placement.make(.hinge, first: doc.objects[ids[0]]!, second: doc.objects[ids[1]])
        let place = placement.worldPosition(hinge)
        XCTAssertGreaterThan(place.x, 0.4)
        XCTAssertLessThan(place.x, 1.95)
        XCTAssertEqual(place.y, 0, accuracy: 1e-9)
        XCTAssertEqual(placement.axis(hinge), 1, "A door turns about the upright side where it meets its post.")
        for axis in 0..<3 {
            var joint = hinge
            joint.rotation = placement.rotation(axis: axis, on: ids[0])
            XCTAssertEqual(placement.axis(joint), axis)
        }
        let hung = placement.make(.ball, first: doc.objects[ids[0]]!, second: nil)
        XCTAssertEqual(placement.worldPosition(hung).y, 1, accuracy: 1e-9, "One object hangs from its top.")
    }

    func testTheMovingObjectCarriesTheJoint() throws {
        func ends(_ a: ObjectPhysics?, _ b: ObjectPhysics?, active: Int) throws -> [String] {
            let (doc, ids) = try pair(a, b)
            let ends = try PhysicsJointPlacement(snapshot: doc).ends(of: .init(doc, selected: ids, active: ids[active]), active: ids[active]).get()
            return [ends.first.name, ends.second?.name].compactMap { $0 }
        }
        let falls = ObjectPhysics(), stays = ObjectPhysics(kind: .obstacle)
        XCTAssertEqual(try ends(stays, falls, active: 0), ["Post", "Door"])
        XCTAssertEqual(try ends(falls, stays, active: 1), ["Door", "Post"])
        XCTAssertEqual(try ends(falls, falls, active: 1), ["Post", "Door"])
        XCTAssertEqual(try ends(falls, nil, active: 1), ["Door", "Post"])
        XCTAssertEqual(try ends(nil, nil, active: 0), ["Door", "Post"])
        XCTAssertThrowsError(try ends(stays, stays, active: 0))
        XCTAssertThrowsError(try ends(ObjectPhysics(kind: .cloth), falls, active: 0))
    }

    func testJoinGivesBothEndsWhatTheyNeed() throws {
        let (doc, ids) = try pair()
        let placement = PhysicsJointPlacement(snapshot: doc)
        let missing = placement.missingSettings(first: doc.objects[ids[0]]!, second: doc.objects[ids[1]])
        let joint = placement.make(.hinge, first: doc.objects[ids[0]]!, second: doc.objects[ids[1]])
        XCTAssertNotNil(joint.problem(in: doc))
        let next = try run(doc, .batch(commands: [.setObjectPhysics(settings: missing), .setScenePhysics(world: .init(), joints: [joint])], label: "Join"))
        XCTAssertEqual(ids.map { next.objects[$0]?.physics?.kind }, [.rigid, .obstacle])
        XCTAssertNil(joint.problem(in: next))
        XCTAssertEqual(PhysicsJointPlacement(snapshot: next).freeName("Hinge"), "Hinge 2")
        XCTAssertEqual(joint.ends(in: next), "Door and Post")
        var lost = next
        lost.objects[ids[1]] = nil
        XCTAssertNotNil(joint.problem(in: lost), "A joint with one end gone does not work, though the other end falls.")
    }

    func testJointsShowAndKeepOnlyWhatTheirKindUses() throws {
        let (doc, ids) = try pair(ObjectPhysics(), ObjectPhysics())
        for kind in PhysicsJoint.Kind.allCases {
            var joint = PhysicsJoint(name: kind.title, kind: kind, first: ids[0], second: ids[1])
            joint.setLimits(true)
            XCTAssertEqual(joint.hasLimits, kind.limits != nil)
            _ = try run(doc, .setScenePhysics(world: .init(), joints: [joint]))
        }
        var joint = PhysicsJoint(name: "Hinge 2", kind: .hinge, first: ids[0], lowerLimit: -1, upperLimit: 1, motorSpeed: 2)
        joint.change(to: .slider)
        XCTAssertEqual(joint.name, "Slider 2")
        XCTAssertNil(joint.lowerLimit, "Radians must not turn into metres.")
        XCTAssertNil(joint.motorSpeed)
        joint.name = "Left wheel"
        joint.change(to: .hinge)
        XCTAssertEqual(joint.name, "Left wheel")
    }

    func testSpringsAndRopesAttachAtTheCenterOrAChosenPoint() throws {
        let (doc, ids) = try pair(ObjectPhysics(), ObjectPhysics()), placement = PhysicsJointPlacement(snapshot: doc)
        var spring = placement.make(.spring, first: doc.objects[ids[0]]!, second: doc.objects[ids[1]])
        XCTAssertNil(spring.secondPosition)
        let center = placement.secondPlace(spring)
        spring.secondPosition = center.local
        XCTAssertLessThan(simd_distance(placement.secondPlace(spring).world, center.world), 1e-9, "Choosing a point starts where the joint was.")
        _ = try run(doc, .setScenePhysics(world: .init(), joints: [spring]))
        var moved = spring
        moved.join(to: nil)
        XCTAssertNil(moved.secondPosition, "A point of one object means nothing on another.")
        spring.change(to: .distance)
        XCTAssertNotNil(spring.secondPosition)
        spring.change(to: .hinge)
        XCTAssertNil(spring.secondPosition)
        _ = try run(doc, .setScenePhysics(world: .init(), joints: [spring]))

        let rope = placement.make(.distance, first: doc.objects[ids[0]]!, second: nil)
        XCTAssertGreaterThan(placement.secondPlace(rope).world.y, placement.worldPosition(rope).y, "A rope to the world has a length.")
        _ = try run(doc, .setScenePhysics(world: .init(), joints: [rope]))
    }

    // MARK: - Pins

    func testPinsComeFromAnyKindOfSelection() throws {
        var (doc, ids) = try pair(ObjectPhysics(kind: .cloth), ObjectPhysics())
        let mesh = doc.meshes[doc.objects[ids[0]]!.kind.meshData!.meshID]!
        var selection = SelectionState(mode: .edit, domain: .face, selectedObjectIDs: ids, activeObjectID: ids[0])
        selection.selectedFaceIDs = [mesh.faces[0].id]
        XCTAssertEqual(PhysicsPins.chosen(on: ids[0], selection: selection, in: doc).count, 4)
        let edits = PhysicsPins.edits(pin: true, selection: selection, in: doc)
        XCTAssertEqual(Array(edits.keys), [ids[0]])
        doc = try run(doc, .setObjectPhysics(settings: edits))
        XCTAssertEqual(doc.objects[ids[0]]?.physics?.fabric.pinnedVertexIDs.count, 4)
        XCTAssertTrue(PhysicsPins.edits(pin: true, selection: selection, in: doc).isEmpty, "Pinning twice changes nothing.")
        selection.domain = .vertex
        selection.selectedVertexIDs = Set(doc.objects[ids[0]]!.physics!.fabric.pinnedVertexIDs.prefix(1))
        doc = try run(doc, .setObjectPhysics(settings: PhysicsPins.edits(pin: false, selection: selection, in: doc)))
        XCTAssertEqual(doc.objects[ids[0]]?.physics?.fabric.pinnedVertexIDs.count, 3)
        selection.mode = .object
        XCTAssertTrue(PhysicsPins.edits(pin: true, selection: selection, in: doc).isEmpty)
        XCTAssertEqual(PhysicsPins.countText(1), "1 point pinned")
    }

    // MARK: - Scene and run

    func testSceneChoices() {
        var world = PhysicsWorld()
        XCTAssertEqual(world.pull, .earth)
        XCTAssertEqual(world.quality, .normal)
        world.gravityStrength = 1.62
        XCTAssertEqual(world.pull, .moon)
        world.gravityStrength = 0
        XCTAssertEqual(world.pull, .zero)
        world.gravityStrength = 3
        XCTAssertEqual(world.gravity, [0, -3, 0], "Without a direction, gravity points down.")
        world.gravity = [2, 0, 0]
        world.gravityStrength = 4
        XCTAssertEqual(world.gravity, [4, 0, 0])
        XCTAssertFalse(world.pullsStraightDown)
        world.apply(.fine)
        XCTAssertEqual(world.quality, .fine)
        XCTAssertEqual(PhysicsWorld.Quality.allCases.map(\.steps), [4, 8, 16, 32], "The tools for scripts use the same steps.")
        world.iterations = 3
        XCTAssertNil(world.quality)
        XCTAssertTrue(PhysicsWorld().lengthText(fps: 24).contains("5 seconds"))
        XCTAssertTrue(PhysicsWorld(endFrame: 23).lengthText(fps: 24).contains("1 second at"))
    }

    func testFailuresNameTheirObject() throws {
        let (doc, ids) = try pair()
        XCTAssertEqual(PhysicsFailure.about("‘Post’: The mesh is open. Close its holes.", in: doc).objectID, ids[1])
        XCTAssertNil(PhysicsFailure.about("Too many frames.", in: doc).objectID)
        let twins = try scene([("Box", .identity), ("Box", .identity)]).doc
        XCTAssertNil(PhysicsFailure.about("‘Box’: The mesh is open.", in: twins).objectID, "A shared name could select the wrong object.")
    }

    func testOnlyStatesWithWorkToDoOfferARun() {
        XCTAssertEqual(PhysicsRunState.neverRun.runTitle, "Simulate")
        XCTAssertEqual(PhysicsRunState.outOfDate.runTitle, "Update")
        XCTAssertNil(PhysicsRunState.current.runTitle)
        XCTAssertNil(PhysicsRunState.running(0.5).runTitle)
        XCTAssertNil(PhysicsRunState.empty.runTitle)
    }

    func testGuideOffersPhysicsWhereItHelps() {
        func steps(_ change: (inout StudioGuide.Situation) -> Void) -> [String] {
            var now = StudioGuide.Situation()
            change(&now)
            return StudioGuide(now).steps.map(\.text)
        }
        XCTAssertTrue(steps { $0.subject = .mesh; $0.hasPhysics = true; $0.physicsRun = "Simulate" }.contains("Simulate Physics"))
        XCTAssertTrue(steps { $0.subject = .mesh; $0.hasPhysics = true; $0.physicsRun = "Update" }.contains("Update Physics"))
        XCTAssertFalse(steps { $0.subject = .mesh; $0.physicsRun = "Simulate" }.contains("Simulate Physics"))
        XCTAssertEqual(steps { $0.workspace = .animate; $0.physicsRun = "Update" }.last, "Update")
        XCTAssertTrue(steps { $0.workspace = .animate; $0.subject = .mesh; $0.physicsRun = "Update" }.contains("Add Key"))
        XCTAssertTrue(steps { $0.mode = .edit; $0.domain = .vertex; $0.componentCount = 1; $0.canPin = true }.contains("Pin Selected Points"))
    }

    func testCommandsAreInThePalette() {
        let registry = CommandRegistry.makeStandard(), keymap = Keymap.makeDefault(from: registry)
        XCTAssertTrue(registry.paletteResults(query: "simulate physics", keymap: keymap).contains { $0.id == "physics.simulate" })
        for kind in ObjectPhysics.Kind.allCases { XCTAssertNotNil(registry.descriptor(for: "physics.\(kind.rawValue)")) }
        for kind in PhysicsJoint.Kind.allCases { XCTAssertNotNil(registry.descriptor(for: "physics.join.\(kind.rawValue)")) }
        XCTAssertFalse(registry.evaluateAvailability(commandID: "physics.rigid", context: CommandContext()).isEnabled)
        XCTAssertTrue(registry.evaluateAvailability(commandID: "physics.simulate", context: CommandContext()).isEnabled)
        XCTAssertFalse(registry.evaluateAvailability(commandID: "physics.pin", context: CommandContext(mode: .edit)).isEnabled)
    }
}
