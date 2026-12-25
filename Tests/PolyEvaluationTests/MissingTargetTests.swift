@testable import PolyCore
import XCTest
import simd
@testable import PolyEvaluation

/// An object that something follows can be deleted. Everything else must stay in the picture.
final class MissingTargetTests: XCTestCase {
    private var doc = DocumentSnapshot.makeDefault()
    private var box = ObjectID(), follower = ObjectID()

    override func setUpWithError() throws {
        box = try XCTUnwrap(doc.defaultInitialSelection.activeObjectID)
        let source = try XCTUnwrap(doc.objects[box])
        let object = SceneObject(name: "Follower", collectionID: source.collectionID, transform: Transform(translation: [3, 0, 0]), kind: source.kind)
        follower = object.id
        doc = try DocumentReducer.apply(command: .addObject(object: object), to: doc, selection: .init()).get().snapshot
        doc.objects[box]?.name = "Crate"
    }

    private func constraints(on target: ObjectID?) -> [ObjectConstraintKind] {
        [.trackTo(targetObjectID: target, trackAxis: .negZ, upAxis: .y),
         .copyLocation(targetObjectID: target, useX: true, useY: true, useZ: true, offset: .zero),
         .copyRotation(targetObjectID: target, useX: true, useY: true, useZ: true),
         .copyScale(targetObjectID: target, useX: true, useY: true, useZ: true),
         .orbitAround(targetObjectID: target, radius: 1, speedDegreesPerSecond: 10, axis: .y, phaseDegrees: 0)]
    }

    /// The links stay, as in a project from before deleting cleaned them up.
    private func losingCrate(_ doc: DocumentSnapshot) -> DocumentSnapshot {
        var lost = doc
        lost.objects[box] = nil
        lost.objectOrder.removeAll { $0 == box }
        for id in Array(lost.collections.keys) { lost.collections[id]?.objectIDs.removeAll { $0 == box } }
        return lost
    }

    private func deletingCrate(_ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .deleteObjects(objectIDs: [box], keepChildren: false), to: doc, selection: .init()).get().snapshot
    }

    /// Deleting cleans up, and nobody sees a difference in the picture.
    func testAfterDeletingThePictureIsTheOneWithTheLostLink() throws {
        let after = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        var scenes = try constraints(on: box).map { kind in
            var scene = try modified(doc, [after])
            scene.objects[follower]?.constraints = [.init(kind: kind)]
            return (kind.displayName, scene)
        }
        for kind in [ModifierKind.boolean(operation: .difference, targetObjectID: box), .surface(.shrinkwrap(.init(target: box))),
                     .surface(.transfer(.init(target: box))), .shape(.follow(.init(target: box))), .shape(.span(.init(from: box, to: nil))),
                     .shape(.waves(.init(shape: .rings, center: box)))] {
            scenes.append((ModifierSpec(kind: kind).name, try modified(doc, [kind, after])))
        }
        var nodes = try modified(doc, [after])
        var data = try XCTUnwrap(nodes.objects[follower]?.kind.meshData)
        data.geometryGraph = GraphSketch(nodes: [("Read", .objectInfo, ["object": .string(box.uuidString)], nil), ("Out", .groupOutput, [:], nil)],
                                         links: ["Read.Geometry > Out.Geometry"]).graph()
        nodes.objects[follower]?.kind = .mesh(data)
        scenes.append(("Nodes", nodes))
        for (name, scene) in scenes {
            let lost = look(losingCrate(scene)), cleaned = look(try deletingCrate(scene))
            XCTAssertEqual(cleaned.instances.map(\.objectID), [follower], name)
            XCTAssertNotNil(mesh(cleaned), name)
            XCTAssertEqual(mesh(cleaned), mesh(lost), name)
            XCTAssertEqual(cleaned.worldMatrices, lost.worldMatrices, name)
            XCTAssertEqual(lost.missingTargetWarnings.count, 1, name)
            XCTAssertFalse(cleaned.hasBlockingErrors, name)
            // Only the empty field of a node still asks for an object.
            XCTAssertEqual(cleaned.missingTargetWarnings.count, name == "Nodes" ? 1 : 0, name)
        }
    }

    func testTheDeleteSheetTellsWhatChanges() throws {
        var scene = doc
        scene.objects[follower]?.constraints = [.init(kind: constraints(on: box)[1])]
        let stamp = TransactionHistory(initialSnapshot: scene).request
        let review = ObjectDeletion(scene: scene, stamp: stamp, ids: [box])
        XCTAssertTrue(review.needsReview)
        XCTAssertEqual(review.consequences(includeDescendants: false), ["‘Follower’ no longer follows ‘Crate’."])
        XCTAssertNil(review.blocker(in: scene, includeDescendants: false))
        XCTAssertFalse(ObjectDeletion(scene: scene, stamp: stamp, ids: [follower]).needsReview)

        // Keys on a setting count as animation. A child that they place cannot stay behind, but it can go too.
        let clip = AnimationClip(name: "Take", endFrame: 24)
        scene.clips[clip.id] = clip
        scene.objects[follower]?.constraints = []
        scene.objects[follower]?.parentID = box
        scene.propertyAnimation = .init(curves: [.init(clipID: clip.id, target: .init(follower.rawValue, .locationX), keys: [.init(tick: 0, value: .scalar(1))])])
        let family = ObjectDeletion(scene: scene, stamp: stamp, ids: [box])
        XCTAssertEqual(family.tracked, [follower])
        XCTAssertTrue(family.blocker(in: scene, includeDescendants: false)?.contains("‘Follower’") == true)
        XCTAssertNil(family.blocker(in: scene, includeDescendants: true))
    }

    /// A character goes with its bones and moves. Its sword stays where the hand held it, or goes along. Whatever else followed one of them
    /// is cleaned up in the same step and named once, and one undo brings back exactly the scene from before.
    func testDeletingACharacterWithAndWithoutItsSword() throws {
        let hero = ObjectID()
        var scene = doc
        func apply(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let made = try scene.characterCommand(CharacterBody(.hero), name: "Hero", objectID: hero, at: [2, 0, -1], turn: 65, moves: .init(moves: [.swordSlash]))
        try apply(made.command)
        let clip = made.moves[0].clipID, grip = try XCTUnwrap(scene.weaponGrip(skeletonID: made.skeletonID))
        let hand = try XCTUnwrap(scene.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone }?.id)
        let blade = MeshHandle.cube(size: [0.05, 0.8, 0.02])
        let sword = SceneObject(name: "Sword", collectionID: scene.rootCollectionID, transform: Transform(translation: grip.position), kind: .mesh(.init(meshID: blade.meshID)))
        try apply(.addObject(object: sword, mesh: blade, meshName: "Sword"))
        let bone = try BoneAttachmentMotion.link(made.skeletonID, hand, in: scene), moment = BoneAttachmentMotion.Moment(clipID: clip, frame: 0)
        try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: bone, in: scene, at: moment)))

        // The follower looks at the character, copies its hand and turns with the sword. The crate is joined with the sword.
        let turning = ObjectConstraint(kind: .copyRotation(targetObjectID: sword.id, useX: true, useY: true, useZ: true))
        for constraint in [ObjectConstraint(kind: .trackTo(targetObjectID: hero, trackAxis: .negZ, upAxis: .y)),
                           ObjectConstraint(kind: .copyLocation(targetObjectID: nil, useX: true, useY: true, useZ: true, offset: .zero)).following(bone), turning] {
            try apply(.addConstraint(objectID: follower, constraint: constraint))
        }
        try apply(.addModifier(objectID: box, modifier: ModifierSpec(name: "Join", kind: .boolean(operation: .union, targetObjectID: sword.id))))
        let held = scene
        try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword.id], in: scene, at: .init(clipID: clip, frame: 6))))
        XCTAssertFalse(scene.influenceCurves(of: [sword.id]).isEmpty, "Letting go is a key")

        for (what, start) in [("held", held), ("with a cue", scene)] {
            let shown = evaluator.evaluate(snapshot: start, clipID: clip, frame: 0), place = try XCTUnwrap(shown.worldMatrices[sword.id])
            XCTAssertFalse(shown.hasBlockingErrors, "\(what), before \(shown.diagnostics.map(\.message))")
            for takesSword in [false, true] {
                let name = "\(what), \(takesSword ? "with" : "without") the sword", chosen = takesSword ? [hero, sword.id] : [hero]
                let history = TransactionHistory(initialSnapshot: start), before = history.committedSnapshot, hash = before.semanticHash()
                let removal = FigureRemoval(of: chosen, in: start).command(deleting: chosen, keepChildren: true, in: start)
                guard case .committed(_, _, let outcome) = history.commit(command: BoneAttachmentMotion.releasing(removal, in: start, at: moment)) else { return XCTFail(name) }
                let after = history.committedSnapshot
                XCTAssertEqual(Set(after.objects.keys), Set(doc.objects.keys).union(takesSword ? [] : [sword.id]), name)
                XCTAssertTrue(after.skeletons.isEmpty, name)
                // Nothing names what is gone.
                let left = try [JSONEncoder().encode(Array(after.objects.values)), JSONEncoder().encode(Array(after.clips.values)), JSONEncoder().encode(after.propertyAnimation)]
                    .map { String(decoding: $0, as: UTF8.self) }.joined()
                for id in Set(start.objects.keys).subtracting(after.objects.keys).map(\.uuidString) + [made.skeletonID.uuidString] { XCTAssertFalse(left.contains(id), name) }
                XCTAssertEqual(after.objects[follower]?.constraints, takesSword ? [] : [turning], name)
                XCTAssertEqual(after.objects[box]?.kind.meshData?.modifiers.count, takesSword ? 0 : 1, name)
                XCTAssertEqual(after.influenceCurves(of: [sword.id]), [], name)

                let told = outcome.diagnostics.filter { $0.code == LostObjectLink.code || $0.code == "BONE_ATTACHMENT" }.map(\.message)
                XCTAssertEqual(told, takesSword ? ["‘Follower’ no longer follows ‘Hero’ and ‘Sword’. ‘Join’ on ‘Crate’ goes too, because it used ‘Sword’."]
                    : ["“Sword” let go and stays where it is.", "‘Follower’ no longer follows ‘Hero’."], name)
                let packet = look(after)
                XCTAssertFalse(packet.hasBlockingErrors, "\(name) \(packet.diagnostics.map(\.message))")
                XCTAssertEqual(packet.missingTargetWarnings.map(\.message), [], name)
                if what == "held", !takesSword { assertSamePlace(try XCTUnwrap(packet.worldMatrices[sword.id]), place, 1e-9, name) }

                XCTAssertEqual(history.undoCount, 1, name)
                _ = try history.undo().get()
                let back = history.committedSnapshot
                XCTAssertEqual(back.semanticHash(), hash, name)
                XCTAssertEqual(back.objects, before.objects, name)
                XCTAssertEqual(back.objectOrder, before.objectOrder, name)
                XCTAssertEqual(back.collections, before.collections, name)
                XCTAssertEqual(back.skeletons, before.skeletons, name)
                XCTAssertEqual(back.clips, before.clips, name)
                XCTAssertEqual(back.propertyAnimation, before.propertyAnimation, name)
                XCTAssertEqual(back.renderSettings, before.renderSettings, name)
            }
        }
        // The sheet's words, before anything is deleted.
        let review = ObjectDeletion(scene: held, stamp: TransactionHistory(initialSnapshot: held).request, ids: [hero]) { BoneAttachmentMotion.releasing($0, in: held, at: moment) }
        XCTAssertFalse(review.needsReview, "A character is one thing")
        XCTAssertEqual(review.consequences(includeDescendants: false), ["‘Sword’ lets go of ‘Hero’ and stays where it is.", "‘Follower’ no longer follows ‘Hero’."])
    }

    func testThePanelsNameWhatIsGone() throws {
        let gone = ObjectID()
        for kind in constraints(on: gone) {
            XCTAssertTrue(FollowTarget.problem(ObjectConstraint(kind: kind), in: doc)?.hasPrefix("The object it follows was deleted.") == true)
        }
        XCTAssertNil(FollowTarget.problem(ObjectConstraint(kind: constraints(on: box)[0]), in: doc))
        XCTAssertNil(FollowTarget.problem(ObjectConstraint(kind: constraints(on: nil)[0]), in: doc))
        XCTAssertNotNil(FollowTarget.problem(ModifierSpec(kind: .surface(.shrinkwrap(.init(target: gone)))), in: doc))
        XCTAssertNil(FollowTarget.problem(ModifierSpec(kind: .surface(.shrinkwrap(.init(target: box)))), in: doc))
        let near = ModifierSpec(kind: .smooth(factor: 1, iterations: 1), reach: ModifierReach(.near(.init(object: gone))))
        XCTAssertTrue(FollowTarget.problem(near, in: doc)?.contains("area") == true)
    }

    func testDeletingWhatAnObjectFollowsLeavesTheRestOfThePicture() throws {
        for kind in constraints(on: box) {
            var scene = doc
            scene.objects[follower]?.constraints = [.init(kind: kind)]
            let packet = SceneEvaluator().evaluate(snapshot: losingCrate(scene), frame: 0)
            XCTAssertEqual(packet.instances.count, 1, kind.displayName)
            XCTAssertFalse(packet.lights.isEmpty, kind.displayName)
        }
    }

    private let evaluator = SceneEvaluator()

    private func look(_ scene: DocumentSnapshot, quality: EvaluationQuality = .full) -> RenderPacket {
        evaluator.evaluate(snapshot: scene, frame: 0, quality: quality)
    }

    /// The whole picture is there and exactly one thing is reported, in words.
    private func expectReport(_ packet: RenderPacket, _ name: String, on entity: String, line: UInt = #line) {
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics.map(\.message))", line: line)
        XCTAssertFalse(packet.lights.isEmpty, line: line)
        XCTAssertEqual(packet.missingTargetWarnings.count, 1, "\(packet.diagnostics.map(\.message))", line: line)
        let note = packet.missingTargetWarnings.first
        XCTAssertEqual(note?.targetEntity, entity, line: line)
        XCTAssertTrue(note?.message.contains("‘\(name)’") == true, note?.message ?? "", line: line)
        XCTAssertNil(note?.message.firstMatch(of: /[0-9A-Fa-f]{8}-/), "Nobody reads an ID", line: line)
    }

    func testALostTargetHasNoEffectIsReportedAndComesBackWithUndo() throws {
        for kind in constraints(on: box) + [.childOf(targetObjectID: box)] {
            var scene = doc
            scene.objects[box]?.transform.translation = [0, 2, 0]
            let constraint = ObjectConstraint(kind: kind)
            scene.objects[follower]?.constraints = [constraint]
            let before = look(scene)
            XCTAssertEqual(before.missingTargetWarnings.count, 0, kind.displayName)
            var lost = scene
            lost.objects[box] = nil
            lost.objectOrder.removeAll { $0 == box }
            for quality in [EvaluationQuality.viewport, .full] {
                let packet = look(lost, quality: quality)
                XCTAssertEqual(packet.instances.map(\.objectID), [follower], kind.displayName)
                XCTAssertEqual(packet.worldMatrices[follower], Transform(translation: [3, 0, 0]).matrix, kind.displayName)
                expectReport(packet, constraint.shownName, on: follower.uuidString)
            }
            // The same evaluator, so its memory of the last solution must not survive the undo.
            XCTAssertEqual(look(scene).worldMatrices, before.worldMatrices, kind.displayName)
            XCTAssertEqual(look(lost).worldMatrices[follower], Transform(translation: [3, 0, 0]).matrix)
            // Switched off, nothing is missing.
            lost.objects[follower]?.constraints[0].enabled = false
            XCTAssertEqual(look(lost).missingTargetWarnings.count, 0)
        }
    }

    func testOtherConstraintsOnTheObjectStillWork() throws {
        doc.objects[follower]?.constraints = constraints(on: ObjectID()).map { .init(kind: $0) }
            + [.init(kind: .limitLocation(min: nil, max: [1, 1, 1]))]
        let packet = look(doc)
        XCTAssertEqual(packet.missingTargetWarnings.count, 5)
        XCTAssertEqual(packet.worldMatrices[follower]?.columns.3.x ?? 0, 1, accuracy: 1e-9)
        XCTAssertEqual(packet.instances.count, 2)
    }

    func testALostCurveOrParentTouchesOnlyItsOwnObject() throws {
        var curve = doc
        curve.objects[follower]?.constraints = [.init(kind: .followCurve(targetObjectID: ObjectID(), speed: 1, phase: 0, alignToTangent: true))]
        expectReport(look(curve), "Follow a Curve", on: follower.uuidString)
        // An object that is there but is no curve is another matter. That stays an error.
        curve.objects[follower]?.constraints = [.init(kind: .followCurve(targetObjectID: box, speed: 1, phase: 0, alignToTangent: true))]
        XCTAssertTrue(look(curve).hasBlockingErrors)
        XCTAssertEqual(look(curve).missingTargetWarnings.count, 0)
        doc.objects[follower]?.parentID = ObjectID()
        let packet = look(doc)
        expectReport(packet, "Follower", on: follower.uuidString)
        XCTAssertEqual(packet.instances.count, 2)
    }

    /// Hiding is not deleting: everything keeps following.
    func testHiddenTargetsStillLead() throws {
        for kind in constraints(on: box) {
            var scene = doc
            scene.objects[box]?.transform.translation = [0, 2, 0]
            scene.objects[follower]?.constraints = [.init(kind: kind)]
            let shown = look(scene).worldMatrices[follower]
            for scene in try hidden(scene) {
                let packet = look(scene)
                XCTAssertEqual(packet.worldMatrices[follower], shown, kind.displayName)
                XCTAssertFalse(packet.lights.isEmpty)
                XCTAssertFalse(packet.hasBlockingErrors)
                XCTAssertEqual(packet.missingTargetWarnings.count, 0, kind.displayName)
            }
        }
    }

    func testHiddenTargetsStillShapeModifiers() throws {
        for kind in [ModifierKind.boolean(operation: .union, targetObjectID: box), .surface(.shrinkwrap(.init(target: box))),
                     .surface(.transfer(.init(target: box)))] {
            var scene = doc
            scene.objects[follower]?.transform.translation = [0.5, 0, 0]
            scene = try modified(scene, [kind])
            let shown = mesh(look(scene))
            XCTAssertNotNil(shown)
            for scene in try hidden(scene) {
                let packet = look(scene)
                XCTAssertEqual(mesh(packet), shown, "\(kind)")
                XCTAssertFalse(packet.hasBlockingErrors)
            }
        }
    }

    /// The object hidden by itself, and a collection of its own that is hidden.
    private func hidden(_ scene: DocumentSnapshot) throws -> [DocumentSnapshot] {
        var alone = scene
        alone.objects[box]?.viewportVisible = false
        alone.objects[box]?.renderVisible = false
        let group = CollectionID()
        var grouped = scene
        for command in [DocumentCommand.createCollection(name: "Hidden", id: group), .moveObjectToCollection(objectIDs: [box], targetCollectionID: group)] {
            grouped = try DocumentReducer.apply(command: command, to: grouped, selection: .init()).get().snapshot
        }
        grouped.collections[group]?.viewportVisible = false
        grouped.collections[group]?.renderVisible = false
        XCTAssertFalse(grouped.effectiveRenderVisible(objectID: box))
        return [alone, grouped]
    }

    private func modified(_ scene: DocumentSnapshot, _ kinds: [ModifierKind]) throws -> DocumentSnapshot {
        try kinds.reduce(scene) {
            try DocumentReducer.apply(command: .addModifier(objectID: follower, modifier: ModifierSpec(kind: $1)), to: $0, selection: .init()).get().snapshot
        }
    }

    private func mesh(_ packet: RenderPacket) -> String? {
        defer { withExtendedLifetime(packet) {} }
        return packet.instances.first { $0.objectID == follower }.flatMap { packet.meshes[$0.contentKey]?.meshHandle.contentHashHex }
    }

    func testAModifierWithoutItsObjectIsSkippedAndTheNextOnesRun() throws {
        let gone = ObjectID()
        let after = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        let expected = mesh(look(try modified(doc, [after])))
        XCTAssertNotEqual(expected, mesh(look(doc)))
        for kind in [ModifierKind.boolean(operation: .difference, targetObjectID: gone), .surface(.shrinkwrap(.init(target: gone))),
                     .surface(.transfer(.init(target: gone))), .surface(.curve(.init(target: gone))), .surface(.curveArray(.init(target: gone)))] {
            let scene = try modified(doc, [kind, after])
            let lost = try XCTUnwrap(scene.objects[follower]?.kind.meshData?.modifiers.first)
            let packet = look(scene)
            XCTAssertEqual(mesh(packet), expected, lost.name)
            XCTAssertEqual(packet.instances.count, 2)
            expectReport(packet, lost.name, on: lost.id.uuidString)
        }
        // Nothing chosen yet, or an object of the wrong kind, keeps its error.
        XCTAssertTrue(look(try modified(doc, [.surface(.curve(.init(target: nil)))])).hasBlockingErrors)
        XCTAssertTrue(look(try modified(doc, [.surface(.curve(.init(target: box)))])).hasBlockingErrors)
    }

    func testShapingModifiersAndAreasWithoutTheirObjectAreSkipped() throws {
        let gone = ObjectID()
        let after = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        let expected = mesh(look(try modified(doc, [after])))
        func stack(_ first: ModifierSpec) throws -> DocumentSnapshot {
            // Loaded from a file, not added: adding refuses an object that is not there.
            var scene = try modified(doc, [after])
            var data = try XCTUnwrap(scene.objects[follower]?.kind.meshData)
            data.modifiers.insert(first, at: 0)
            scene.objects[follower]?.kind = .mesh(data)
            return scene
        }
        let shapes: [ShapingModifier] = [.span(.init(from: gone, to: box)), .span(.init(from: box, to: gone)), .follow(.init(target: gone)),
                                         .project(.init(source: gone))]
        var lost = shapes.map { ModifierSpec(kind: .surface(.shape($0))) }
        // Any modifier can be limited to the surroundings of an object.
        lost.append(ModifierSpec(name: "Soft", kind: .smooth(factor: 0.5, iterations: 2), reach: ModifierReach(.near(.init(object: gone)))))
        for modifier in lost {
            let packet = look(try stack(modifier))
            XCTAssertEqual(mesh(packet), expected, modifier.name)
            XCTAssertEqual(packet.instances.count, 2)
            expectReport(packet, modifier.name, on: modifier.id.uuidString)
        }
        XCTAssertTrue(look(try stack(lost[4])).missingTargetWarnings.first?.message.contains("marks its area") == true)
        // Ripples carry on from the middle of the object, as before, and now say so.
        var waves = WaveSettings()
        waves.shape = .rings
        let middle = mesh(look(try stack(ModifierSpec(kind: .surface(.shape(.waves(waves)))))))
        waves.center = gone
        let ripples = ModifierSpec(kind: .surface(.shape(.waves(waves))))
        let packet = look(try stack(ripples))
        XCTAssertEqual(mesh(packet), middle)
        XCTAssertNotEqual(middle, expected)
        expectReport(packet, ripples.name, on: ripples.id.uuidString)
        // With their object, nothing is reported.
        XCTAssertEqual(look(try stack(ModifierSpec(name: "Soft", kind: .smooth(factor: 0.5, iterations: 2), reach: ModifierReach(.near(.init(object: box)))))).missingTargetWarnings.count, 0)
    }

    func testTwoObjectsWithTheSameLostModifierAreBothReported() throws {
        let scene = try modified(doc, [.surface(.shrinkwrap(.init(target: ObjectID())))])
        var twin = try XCTUnwrap(scene.objects[follower])
        twin = SceneObject(name: "Twin", collectionID: twin.collectionID, kind: twin.kind)
        let both = try DocumentReducer.apply(command: .addObject(object: twin), to: scene, selection: .init()).get().snapshot
        let messages = look(both).missingTargetWarnings.map(\.message)
        XCTAssertEqual(messages.count, 2)
        XCTAssertTrue(messages.contains { $0.contains("‘Twin’") } && messages.contains { $0.contains("‘Follower’") }, "\(messages)")
    }

    func testNodesWithoutTheirObjectDoNothingAndTheNextModifierRuns() throws {
        let after = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        let expected = mesh(look(try modified(doc, [after])))
        for (kind, key) in [(GeometryNodeKind.objectInfo, "object"), (.objectCurve, "object"), (.collectionInfo, "collection")] {
            var scene = try modified(doc, [after])
            let graph = GraphSketch(nodes: [("Read", kind, [key: .string(UUID().uuidString)], nil), ("Out", .groupOutput, [:], nil)],
                                    links: ["Read.Geometry > Out.Geometry"]).graph()
            var data = try XCTUnwrap(scene.objects[follower]?.kind.meshData)
            data.geometryGraph = graph
            scene.objects[follower]?.kind = .mesh(data)
            let packet = look(scene)
            XCTAssertEqual(mesh(packet), expected, "\(kind)")
            expectReport(packet, "Follower", on: follower.uuidString)
        }
    }

    /// The lost object may be named deep inside: in a group, in a group within a group, or by a setting of the group.
    func testANodeInsideAGroupWithoutItsObjectDoesNothingToo() throws {
        let after = ModifierKind.subdivide(levels: 1, viewportLevels: nil, preserveBoundaries: true)
        let expected = mesh(look(try modified(doc, [after])))
        func wrapped(_ nodes: [GeometryNode], _ links: [NodeLink], inputs: [GeometryGraphInput] = [], values: [String: NodeValue] = [:],
                     inner: [GeometryNodeGroup] = []) -> (graph: GeometryNodeGraph, group: GeometryNodeGroup) {
            // The last node hands on the geometry, inside and outside.
            let end = GeometryNode(name: "Out", kind: .groupOutput, ports: [.init(id: "Geometry", name: "Geometry", type: .geometry)])
            let last = nodes[nodes.count - 1]
            let group = GeometryNodeGroup(name: "Wrapped", nodes: nodes + [end],
                                          links: links + [NodeLink(fromNodeID: last.id, fromSocket: "Geometry", toNodeID: end.id, toSocket: "Geometry")],
                                          inputs: inputs)
            let host = GeometryNode(name: "Wrapped", kind: .group, parameters: values, group: group.id)
            let out = GeometryNode(name: "Out", kind: .groupOutput)
            return (GeometryNodeGraph(name: "Grouped", nodes: [host, out],
                                      links: [NodeLink(fromNodeID: host.id, fromSocket: "Geometry", toNodeID: out.id, toSocket: "Geometry")],
                                      groups: inner + [group]), group)
        }
        func reader(_ object: ObjectID) -> GeometryNode {
            GeometryNode(name: "Read", kind: .objectInfo, parameters: ["object": .string(object.uuidString)])
        }
        func deeper(_ object: ObjectID) -> GeometryNodeGraph {
            let first = wrapped([reader(object)], [])
            return wrapped([first.graph.nodes[0]], [], inner: [first.group]).graph
        }
        func chosen(_ object: ObjectID) -> GeometryNodeGraph {
            let node = GeometryNode(name: "Read", kind: .objectInfo)
            let input = GeometryGraphInput(id: "source", name: "Source", kind: .object, value: .string(""), targets: [.init(node.id, key: "object")])
            return wrapped([node], [], inputs: [input], values: ["source": .string(object.uuidString)]).graph
        }
        // Taller than the follower, so that nobody takes one for the other.
        let tall = MeshHandle.cube(size: [1, 2, 1])
        func packet(_ graph: GeometryNodeGraph, _ modifiers: [ModifierKind]) throws -> RenderPacket {
            try graph.validateForEvaluation()
            var scene = try modified(doc, modifiers)
            scene.meshes[tall.meshID] = tall
            scene.objects[box]?.kind = .mesh(.init(meshID: tall.meshID))
            var data = try XCTUnwrap(scene.objects[follower]?.kind.meshData)
            data.geometryGraph = graph
            scene.objects[follower]?.kind = .mesh(data)
            return look(scene)
        }
        let kinds: [(String, (ObjectID) -> GeometryNodeGraph)] = [("group", { wrapped([reader($0)], []).graph }), ("group in a group", deeper),
                                                                  ("setting of the group", chosen)]
        for (name, graph) in kinds {
            let lost = try packet(graph(ObjectID()), [after])
            XCTAssertEqual(mesh(lost), expected, name)
            XCTAssertEqual(lost.instances.count, 2, name)
            expectReport(lost, "Follower", on: follower.uuidString)
            // With its object, the same graph shows it where it stands, and nothing is reported. It comes as a copy, which modifiers refuse.
            let found = try packet(graph(box), [])
            XCTAssertFalse(found.diagnostics.contains { $0.severity == .error }, "\(name): \(found.diagnostics.map(\.message))")
            let copies = found.instanceBatches.filter { $0.prototype.objectID == follower }
            XCTAssertEqual(copies.map(\.placements.count), [1], name)
            let shown = try XCTUnwrap(copies.first.flatMap { found.meshes[$0.prototype.contentKey]?.meshHandle }, name)
            XCTAssertEqual(shown.bounds.max - shown.bounds.min, [1, 2, 1], name)
            XCTAssertEqual(shown.faceCount, tall.faceCount, name)
            XCTAssertEqual(copies.first?.placements.first?.localMatrix.columns.3.x, -3, "\(name): as far from the follower as the crate")
            XCTAssertEqual(found.missingTargetWarnings.count, 0, name)
        }
    }

    /// The goal of inverse kinematics can be deleted like any other object.
    func testABoneGoalCanBeDeleted() throws {
        var arm = SkeletonResource.makeTwoBoneRig()
        let tip = arm.joints[2].id
        let rest = SkinningEvaluator.evaluateSkeleton(arm, pose: EvaluatedPose()).jointWorldMatrices
        for asPole in [false, true] {
            arm.ikConstraints = [IKConstraint(name: "Reach", endEffectorJointID: tip, targetObjectID: asPole ? nil : box, targetWorldPosition: [1, 0, 0],
                                              poleTargetPosition: [0, 1, 0], poleObjectID: asPole ? box : nil)]
            doc.skeletons = [arm.id: arm]
            let packet = look(losingCrate(doc))
            XCTAssertEqual(packet.instances.map(\.objectID), [follower])
            expectReport(packet, "Reach", on: arm.id.uuidString)
            let solved = try XCTUnwrap(packet.skeletons.first)
            XCTAssertEqual(solved.bones.count, 3)
            XCTAssertEqual(solved.jointWorldMatrices == rest, !asPole, "Without a goal the arm keeps its pose. Without the elbow's object it still reaches.")
        }
    }

    func testBoneConstraintsWithoutTheirObjectAreSkipped() throws {
        var arm = SkeletonResource.makeTwoBoneRig()
        let gone = ObjectID(), bone = arm.joints[1].id
        // The report uses the names on screen, not the stored ones.
        for (kind, shown) in [(BoneRelation.Kind.dampedTrack(target: .object(gone), axis: .posY), "Aim At"),
                              (.stretchTo(target: .object(gone), keepVolume: true), "Stretch To"),
                              (.splineIK(curve: gone, chainLength: 2, stretch: false, twistDegrees: 0), "Follow a Curve")] {
            let relation = BoneRelation(jointID: bone, kind: kind)
            var rig = RigAuthoring(mode: .pose)
            rig.relations = [relation]
            arm.rigAuthoring = rig
            doc.skeletons = [arm.id: arm]
            let packet = look(doc)
            XCTAssertEqual(packet.skeletons.first?.bones.count, 3, relation.name)
            XCTAssertEqual(packet.instances.count, 2)
            expectReport(packet, shown, on: arm.id.uuidString)
        }
    }

    /// Add, Track To in the inspector, through the same button code and history as the app.
    func testTrackToWaitsForATargetWithoutAnyProblem() throws {
        // With another object there, the button aims at it.
        XCTAssertNil(FollowTarget.invitation(FollowTarget.trackTo(for: follower, in: doc)))
        // Alone in the scene there is nothing to aim at yet.
        let object = try XCTUnwrap(doc.objects[follower]), meshID = try XCTUnwrap(object.kind.meshData?.meshID)
        var alone = DocumentSnapshot.makeEmpty()
        alone = try DocumentReducer.apply(command: .addObject(object: SceneObject(id: follower, name: "Follower", collectionID: alone.rootCollectionID,
            transform: object.transform, kind: .mesh(.init(meshID: meshID))), mesh: doc.meshes[meshID]), to: alone, selection: .init()).get().snapshot
        let history = TransactionHistory(initialSnapshot: alone)
        func commit(_ command: DocumentCommand) throws {
            if case .failed(let error) = history.commit(command: command) { throw error }
        }
        let before = look(history.committedSnapshot)
        let added = FollowTarget.trackTo(for: follower, in: history.committedSnapshot)
        try commit(.addConstraint(objectID: follower, constraint: added))
        XCTAssertEqual(FollowTarget.invitation(added), "Choose the object to follow.")
        for quality in [EvaluationQuality.viewport, .full] {
            let waiting = look(history.committedSnapshot, quality: quality)
            XCTAssertFalse(waiting.hasBlockingErrors)
            XCTAssertEqual(waiting.instances.count, 1)
            XCTAssertEqual(waiting.worldMatrices, before.worldMatrices)
            XCTAssertEqual(waiting.diagnostics.filter(FollowTarget.isProblem).map(\.message), [], "The status bar says No problems")
            XCTAssertEqual(waiting.diagnostics.map(\.message), ["Choose the object to follow for ‘Aim At’ on ‘Follower’."], "Agents get the hint")
            XCTAssertEqual(waiting.diagnostics.map(\.severity), [.info])
        }
        // A target arrives and is chosen in the picker.
        let goal = SceneObject(name: "Goal", collectionID: alone.rootCollectionID, transform: Transform(translation: [3, 0, 9]), kind: .empty)
        try commit(.addObject(object: goal))
        var chosen = added
        chosen.kind = .trackTo(targetObjectID: goal.id, trackAxis: .negZ, upAxis: .y)
        try commit(.updateConstraint(objectID: follower, constraint: chosen))
        let aiming = look(history.committedSnapshot)
        XCTAssertNil(FollowTarget.invitation(chosen))
        XCTAssertEqual(aiming.diagnostics.map(\.message), [])
        XCTAssertNotEqual(aiming.worldMatrices[follower], before.worldMatrices[follower], "Now it turns to the goal")
        // The other three wait in the same way. Orbit Around circles the middle of the world, as before.
        var scene = doc
        scene.objects[follower]?.constraints = constraints(on: nil).map { .init(kind: $0) }
        XCTAssertEqual(look(scene).instances.count, 2)
        XCTAssertEqual(look(scene).diagnostics.filter { $0.code == RenderPacket.targetChoiceCode }.count, 4)
    }
}
