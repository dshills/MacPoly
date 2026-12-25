import XCTest
@testable import PolyCore

/// After a deletion, nothing that stays points to an object that is gone, and one undo brings every link back.
final class ObjectLinkTests: XCTestCase {
    private var scene = DocumentSnapshot.makeDefault()
    private var crate = ObjectID(), rug = ObjectID(), camera = ObjectID()

    override func setUpWithError() throws {
        crate = try XCTUnwrap(scene.defaultInitialSelection.activeObjectID)
        camera = try XCTUnwrap(scene.objects.values.first { $0.kind.cameraData != nil }).id
        scene.objects[crate]?.name = "Crate"
        rug = try add("Rug")
    }

    @discardableResult
    private func add(_ name: String) throws -> ObjectID {
        let source = try XCTUnwrap(scene.objects[crate])
        let object = SceneObject(name: name, collectionID: source.collectionID, kind: source.kind)
        scene.objects[object.id] = object
        scene.objectOrder.append(object.id)
        scene.collections[source.collectionID]?.objectIDs.append(object.id)
        return object.id
    }

    private func change(_ id: ObjectID, _ edit: (inout MeshObjectData) -> Void) throws {
        var data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        edit(&data)
        scene.objects[id]?.kind = .mesh(data)
    }

    private func delete(_ ids: [ObjectID], keepChildren: Bool = false, from start: DocumentSnapshot? = nil) throws -> TransactionOutcome {
        try DocumentReducer.apply(command: .deleteObjects(objectIDs: ids, keepChildren: keepChildren), to: start ?? scene, selection: .init()).get()
    }

    private func names(_ id: ObjectID, _ value: some Encodable) throws -> Bool {
        String(decoding: try JSONEncoder().encode(value), as: UTF8.self).contains(id.uuidString)
    }

    // MARK: Every kind

    /// Every constraint with an object. A new case does not compile here until it is added to the list below.
    private func constraints(on id: ObjectID) throws -> [ObjectConstraintKind] {
        let all: [ObjectConstraintKind] = [
            .trackTo(targetObjectID: id, trackAxis: .negZ, upAxis: .y), .copyLocation(targetObjectID: id, useX: true, useY: true, useZ: true, offset: .zero),
            .copyRotation(targetObjectID: id, useX: true, useY: true, useZ: true), .copyScale(targetObjectID: id, useX: true, useY: true, useZ: true),
            .orbitAround(targetObjectID: id, radius: 1, speedDegreesPerSecond: 1, axis: .y, phaseDegrees: 0),
            .attachToBone(.init(bone: .init(skeletonID: SkeletonID(), jointID: JointID(), characterID: id))), .childOf(targetObjectID: id), .followCurve(targetObjectID: id, speed: 1, phase: 0, alignToTangent: true),
            .rule(.distance(.init(length: 1), to: id)), .rule(.surface(.init(), on: id)), .rule(.match(id)), .rule(.mix([MixMember(id)])),
            .rule(.move(.init(source: .init(.turn, .x, from: 0, to: 1), result: .init(.move, .x, from: 0, to: 1)), with: id))]
        let seen = Set(all.map { kind in
            switch kind {
            case .trackTo: 0
            case .copyLocation: 1
            case .copyRotation: 2
            case .copyScale: 3
            case .orbitAround: 4
            case .childOf: 5
            case .followCurve: 6
            case .attachToBone: 7
            case .rule(let rule):
                switch rule {
                case .distance: 8
                case .surface: 9
                case .match: 10
                case .mix: 11
                case .move: 12
                case .limitScale: -1
                }
            case .limitLocation, .limitRotation, .followPath: -1 // use no object
            }
        })
        XCTAssertEqual(seen, Set(0...12))
        return all
    }

    /// Every modifier with an object, the same way.
    private func modifiers(on id: ObjectID) -> [ModifierSpec] {
        var waves = WaveSettings()
        waves.center = id // kept although rows do not use it
        var rings = waves
        rings.shape = .rings
        let kinds: [ModifierKind] = [
            .boolean(operation: .union, targetObjectID: id), .surface(.shrinkwrap(.init(target: id))), .surface(.transfer(.init(target: id))),
            .surface(.curve(.init(target: id))), .surface(.curveArray(.init(target: id))), .surface(.shape(.span(.init(from: id, to: nil)))),
            .surface(.shape(.span(.init(from: nil, to: id)))), .surface(.shape(.follow(.init(target: id)))), .surface(.shape(.project(.init(source: id)))),
            .surface(.shape(.waves(waves))), .surface(.shape(.waves(rings)))]
        let seen = Set(kinds.map { kind in
            switch kind {
            case .boolean: 0
            case .surface(let surface):
                switch surface {
                case .shrinkwrap: 1
                case .transfer: 2
                case .curve: 3
                case .curveArray: 4
                case .shape(let shape):
                    switch shape {
                    case .span: 5
                    case .follow: 6
                    case .project: 7
                    case .waves: 8
                    case .relief, .hide, .triangulate, .build, .body: -1 // use no object
                    }
                case .lattice, .weightedNormal, .weld: -1
                }
            case .mirror, .array, .bevel, .solidify, .subdivide, .simpleDeform, .displace, .remesh, .decimate, .smooth, .wireframe, .screw,
                 .hairStrands, .particleEmitter: -1
            }
        })
        XCTAssertEqual(seen, Set(0...8))
        return kinds.map { ModifierSpec(kind: $0) }
            + [ModifierSpec(name: "Near", kind: .smooth(factor: 0.5, iterations: 1), reach: ModifierReach(.near(.init(object: id))))]
    }

    func testEveryConstraintGoesOrRefuses() throws {
        for kind in try constraints(on: crate) {
            for enabled in [true, false] {
                var constraint = ObjectConstraint(kind: kind)
                constraint.enabled = enabled
                let limit = ObjectConstraint(kind: .limitLocation(min: .zero, max: .one))
                scene.objects[rug]?.constraints = [constraint, limit]
                XCTAssertTrue(try names(crate, scene.objects[rug]!), "\(kind)")
                if kind.goesWithItsObject {
                    let made = try delete([crate])
                    XCTAssertEqual(made.snapshot.objects[rug]?.constraints, [limit], "\(kind)")
                    XCTAssertEqual(made.diagnostics.map(\.message), ["‘Rug’ no longer follows ‘Crate’."])
                } else {
                    XCTAssertThrowsError(try delete([crate])) { error in
                        let text = error.localizedDescription
                        let way = kind.attachment == nil ? "remove ‘\(constraint.shownName)’" : "Detach ‘Rug’ first"
                        XCTAssertTrue(text.contains("‘Rug’") && text.contains("‘Crate’") && text.contains(way), text)
                    }
                }
                XCTAssertNoThrow(try delete([rug]))
                XCTAssertNoThrow(try delete([crate, rug]))
            }
        }
    }

    func testEveryModifierGoesOrLosesItsLink() throws {
        for modifier in modifiers(on: crate) {
            for enabled in [true, false] {
                var first = modifier
                first.enabled = enabled
                let after = ModifierSpec(kind: .smooth(factor: 0.5, iterations: 1))
                try change(rug) { $0.modifiers = [first, after] }
                XCTAssertTrue(try names(crate, scene.objects[rug]!), modifier.name)
                let made = try delete([crate])
                XCTAssertFalse(try names(crate, made.snapshot.objects[rug]!), modifier.name)
                let left = try XCTUnwrap(made.snapshot.objects[rug]?.kind.meshData?.modifiers)
                if case .waves? = modifier.kind.shaping {
                    XCTAssertEqual(left.map(\.id), [first.id, after.id])
                    XCTAssertEqual(left[0].enabled, enabled)
                } else { XCTAssertEqual(left, [after], modifier.name) }
                XCTAssertEqual(made.diagnostics.count, 1)
                XCTAssertTrue(made.diagnostics.first?.message.contains("‘\(modifier.name)’ on ‘Rug’") == true, made.diagnostics.first?.message ?? "")
            }
        }
    }

    // MARK: All at once

    private func reader(_ kind: GeometryNodeKind, _ id: ObjectID) -> GeometryNode {
        GeometryNode(name: "Read", kind: kind, parameters: ["object": .string(id.uuidString)])
    }

    /// Every kind of link to the crate in one scene, on objects that also have things of their own.
    private func fillScene() throws -> SkeletonID {
        let lamp = try add("Lamp"), vine = try add("Vine"), pond = try add("Pond")
        for id in [rug, lamp] { scene.objects[id]?.constraints = try constraints(on: crate).filter(\.goesWithItsObject).map { ObjectConstraint(kind: $0) } }
        scene.objects[lamp]?.constraints.append(.init(kind: .copyLocation(targetObjectID: rug, useX: true, useY: false, useZ: false, offset: .zero)))
        let all = modifiers(on: crate)
        try change(rug) { $0.modifiers = Array(all.prefix(6)) }
        try change(pond) { $0.modifiers = Array(all.dropFirst(6)) + [ModifierSpec(kind: .surface(.shrinkwrap(.init(target: self.rug))))] }

        // In a node, a field lookup, a setting of the graph, a group, and a group within a group.
        var nodes = [reader(.objectInfo, crate)]
        nodes.append(GeometryNode(name: "Move", kind: .setPosition, fields: GeometryFieldProgram(
            nodes: [GeometryFieldNode("near", .nearestPosition, key: crate.uuidString)], outputs: ["position": "near"])))
        func group(_ inside: GeometryNode) -> GeometryNodeGroup { GeometryNodeGroup(name: "Part", nodes: [inside], links: []) }
        let deep = group(reader(.objectInfo, crate))
        let outer = group(GeometryNode(name: "Inner", kind: .group, group: deep.id))
        nodes.append(GeometryNode(name: "Outer", kind: .group, group: outer.id))
        let fed = GeometryNode(name: "Fed", kind: .objectInfo)
        nodes.append(fed)
        let input = GeometryGraphInput(id: "source", name: "Source", kind: .object, value: .string(crate.uuidString), targets: [.init(fed.id, key: "object")])
        try change(vine) { $0.geometryGraph = GeometryNodeGraph(nodes: nodes, inputs: [input], inputValues: ["source": .string(self.crate.uuidString)], groups: [deep, outer]) }

        scene.objects[pond]?.particles = ParticleEmitter(look: .objects([rug, crate]))
        scene.shatterGroups = [ShatterGroup(original: crate, bonds: [.init(a: pond, b: vine, area: 1)])]

        var rig = SkeletonResource.makeTwoBoneRig()
        let tip = rig.joints[2].id
        rig.name = "Arm"
        rig.ikConstraints = [.init(name: "Reach", endEffectorJointID: tip, targetObjectID: crate, targetWorldPosition: [1, 0, 0]),
                             .init(name: "Bend", endEffectorJointID: tip, targetObjectID: rug, targetWorldPosition: [1, 0, 0], poleObjectID: crate)]
        scene.skeletons[rig.id] = rig
        if var lens = scene.objects[camera]?.kind.cameraData {
            lens.optics.focus = CameraFocus(distance: 3, fStop: 2)
            lens.optics.focus?.objectID = crate
            scene.objects[camera]?.kind = .camera(lens)
        }
        scene.renderSettings.activeCameraID = camera

        // A key on a modifier that goes, and one on a modifier that stays.
        let clip = AnimationClip(name: "Take", endFrame: 24)
        scene.clips[clip.id] = clip
        let going = try XCTUnwrap(scene.objects[rug]?.kind.meshData?.modifiers.first { $0.kind.targetObjectID == self.crate && !$0.numbers.isEmpty })
        let staying = try XCTUnwrap(scene.objects[pond]?.kind.meshData?.modifiers.last)
        scene.propertyAnimation = PropertyAnimation(curves: try [(rug, going), (pond, staying)].map { owner, modifier in
            let setting = try XCTUnwrap(modifier.numbers.first)
            return PropertyCurve(clipID: clip.id, target: .init(owner.rawValue, .modifierNumber, element: modifier.id.rawValue, key: setting.key),
                                 keys: [Keyframe(tick: 0, value: .scalar(try XCTUnwrap(modifier[number: setting.key])))])
        })
        try scene.propertyAnimation?.validate(in: scene)
        return rig.id
    }

    func testOneUndoBringsBackTheObjectAndEveryLinkToIt() throws {
        let rig = try fillScene()
        let history = TransactionHistory(initialSnapshot: scene)
        let before = history.committedSnapshot
        let hash = before.semanticHash()
        XCTAssertTrue(history.commit(command: .deleteObjects(objectIDs: [crate], keepChildren: false)).isCommitted)
        let after = history.committedSnapshot
        for (what, isNamed) in try [("objects", names(crate, Array(after.objects.values))), ("rigs", names(crate, Array(after.skeletons.values))),
                                    ("collections", names(crate, Array(after.collections.values))), ("clips", names(crate, Array(after.clips.values))),
                                    ("settings", names(crate, after.renderSettings)), ("pieces", names(crate, after.shatterGroups)), ("keys", names(crate, after.propertyAnimation ?? .init()))] {
            XCTAssertFalse(isNamed, "\(what) still point to the deleted object")
        }
        XCTAssertNotEqual(after.semanticHash(), hash)
        XCTAssertEqual(after.skeletons[rig]?.ikConstraints.map(\.name), ["Bend"])
        XCTAssertEqual(after.propertyAnimation?.curves.count, 1)
        XCTAssertNoThrow(try after.propertyAnimation?.validate(in: after))
        XCTAssertEqual(after.objects.values.first { $0.name == "Lamp" }?.constraints.count, 1, "What follows the rug stays")

        XCTAssertNotNil(try history.undo().get())
        let back = history.committedSnapshot
        XCTAssertEqual(back.semanticHash(), hash)
        XCTAssertEqual(back.objects, before.objects)
        XCTAssertEqual(back.skeletons, before.skeletons)
        XCTAssertEqual(back.shatterGroups, before.shatterGroups)
        XCTAssertEqual(back.propertyAnimation, before.propertyAnimation)
        XCTAssertNotNil(try history.redo().get())
        XCTAssertEqual(history.committedSnapshot.semanticHash(), after.semanticHash())
    }

    func testAMixLosesOnePartAndGoesWithTheLast() throws {
        let post = try add("Post")
        scene.objects[rug]?.constraints = [ObjectConstraint(kind: .rule(.mix([MixMember(crate), MixMember(post)])))]
        XCTAssertEqual(scene.linksLost(deleting: [crate]).map(\.kind), [.mixMember])
        let made = try delete([crate])
        XCTAssertEqual(made.snapshot.objects[rug]?.constraints.first?.kind.rule?.members.map(\.objectID), [post])
        XCTAssertEqual(made.diagnostics.map(\.message), ["‘Rug’ no longer follows ‘Crate’."])
        XCTAssertEqual(try delete([post], from: made.snapshot).snapshot.objects[rug]?.constraints, [])
        XCTAssertEqual(try delete([crate, post]).snapshot.objects[rug]?.constraints, [])
    }

    func testTheSentencesAreShortAndCountObjects() throws {
        _ = try fillScene()
        let links = scene.linksLost(deleting: [crate])
        XCTAssertEqual(Set(links.map(\.kind)), Set(LostObjectLink.Kind.allCases).subtracting([.curveNodes, .boneAnchor, .hold, .mixMember])) // A mix has a test of its own.
        let text = DocumentSnapshot.sentences(about: links)
        XCTAssertEqual(text, ["2 objects no longer follow ‘Crate’.", "10 modifiers go too, because they used ‘Crate’.", "‘Arm’ no longer reaches for ‘Crate’.",
                              "2 modifiers no longer start at ‘Crate’.", "‘Arm’ no longer bends toward ‘Crate’.", "The nodes on ‘Vine’ no longer read ‘Crate’.",
                              "The particles of ‘Pond’ no longer look like ‘Crate’."])
        XCTAssertEqual(try delete([crate]).diagnostics.map(\.message), [text.joined(separator: " ")])
        // A bone of the crate that holds something refuses the deletion, so only somebody who asks beforehand hears about it.
        for name in ["Sword", "Shield"] {
            let held = try add(name)
            scene.objects[held]?.constraints = [.init(kind: .attachToBone(.init(bone: .init(skeletonID: SkeletonID(), jointID: JointID(), characterID: crate))))]
        }
        let holding = scene.linksLost(deleting: [crate])
        XCTAssertEqual(Set(holding.map(\.kind)), Set(links.map(\.kind)).union([.hold]))
        XCTAssertEqual(DocumentSnapshot.sentences(about: holding), ["2 objects let go of ‘Crate’ and stay where they are."] + text)
        XCTAssertThrowsError(try delete([crate]))
        // Many deleted objects are told together.
        let more = try (0..<4).map { try add("Post \($0)") }, watcher = try add("Watcher")
        scene.objects[watcher]?.constraints = more.map { .init(kind: .copyRotation(targetObjectID: $0, useX: true, useY: true, useZ: true)) }
        XCTAssertEqual(DocumentSnapshot.sentences(about: scene.linksLost(deleting: Set(more))), ["‘Watcher’ no longer follows the deleted objects."])
    }

    /// Whoever changes in several ways for one reason, or loses several objects, is still named once.
    func testEachObjectIsNamedOnce() throws {
        let post = try add("Post"), lamp = try add("Lamp")
        let bone = BoneLink(skeletonID: SkeletonID(), jointID: JointID(), characterID: crate)
        func copying(_ id: ObjectID) -> ObjectConstraint { .init(kind: .copyRotation(targetObjectID: id, useX: true, useY: true, useZ: true)) }
        scene.objects[lamp]?.constraints = [copying(crate), copying(crate).following(bone), copying(post)]
        XCTAssertEqual(DocumentSnapshot.sentences(about: scene.linksLost(deleting: [crate])), ["‘Lamp’ no longer follows ‘Crate’."])
        XCTAssertEqual(DocumentSnapshot.sentences(about: scene.linksLost(deleting: [crate, post])), ["‘Lamp’ no longer follows ‘Crate’ and ‘Post’."])
        XCTAssertEqual(try delete([crate]).snapshot.objects[lamp]?.constraints.map(\.kind.dependency), [post], "The rule with a bone of the crate goes too")
        scene.objects[rug]?.constraints = [copying(crate), .init(kind: .attachToBone(.init(bone: bone)))]
        XCTAssertEqual(DocumentSnapshot.sentences(about: scene.linksLost(deleting: [crate])),
                       ["‘Rug’ lets go of ‘Crate’ and stays where it is.", "‘Lamp’ no longer follows ‘Crate’."])
        scene.objects[rug]?.constraints.append(copying(post))
        XCTAssertEqual(DocumentSnapshot.sentences(about: scene.linksLost(deleting: [crate, post])),
                       ["‘Rug’ lets go of ‘Crate’ and stays where it is.", "‘Rug’ no longer follows ‘Post’.", "‘Lamp’ no longer follows ‘Crate’ and ‘Post’."])
        XCTAssertEqual(scene.linksLost(deleting: [crate, rug, lamp]), [])
    }

    // MARK: Edges

    func testANodeForACurveKeepsItsLink() throws {
        try change(rug) { $0.geometryGraph = GeometryNodeGraph(nodes: [self.reader(.objectCurve, self.crate), self.reader(.objectInfo, self.crate)]) }
        let made = try delete([crate])
        let nodes = try XCTUnwrap(made.snapshot.objects[rug]?.kind.meshData?.geometryGraph?.nodes)
        XCTAssertEqual(nodes[0].parameters["object"], .string(crate.uuidString), "An empty field would read the rug itself")
        XCTAssertEqual(nodes[1].parameters["object"], .string(""))
        XCTAssertEqual(made.diagnostics.map(\.message), ["The nodes on ‘Rug’ no longer read ‘Crate’. The nodes on ‘Rug’ have no effect without ‘Crate’."])
    }

    /// An armature that its figure carries keeps reaching for the place where the object was. A figure that goes as a whole is not mentioned.
    func testACarriedArmatureKeepsItsGoalsAsPoints() throws {
        var rig = SkeletonResource.makeTwoBoneRig()
        rig.name = "Arm"
        rig.ikConstraints = [.init(name: "Reach", endEffectorJointID: rig.joints[2].id, targetObjectID: crate, targetWorldPosition: .zero, poleObjectID: crate)]
        rig.carrier = RigCarrier(objectID: rug)
        scene.skeletons[rig.id] = rig
        try change(rug) { $0.skinBinding = MeshSkinBinding(skeletonID: rig.id) }
        scene.objects[crate]?.transform.translation = [1, 2, 3]
        let made = try delete([crate]), goal = try XCTUnwrap(made.snapshot.skeletons[rig.id]?.ikConstraints.first)
        XCTAssertEqual(goal.objectIDs, [])
        XCTAssertEqual(goal.targetWorldPosition, [1, 2, 3])
        XCTAssertEqual(made.diagnostics.map(\.message), ["‘Arm’ keeps reaching for the place where ‘Crate’ was."])
        XCTAssertEqual(scene.linksLost(deleting: [crate, rug]), [])
        let both = try delete([crate, rug])
        XCTAssertFalse(try names(crate, both.snapshot.skeletons[rig.id]!) || names(rug, both.snapshot.skeletons[rig.id]!))
    }

    /// A bone rule keeps the object it needs, unless the whole figure goes. Then its own rules hold nobody back.
    func testBoneRulesGoWithTheirWholeFigureOnly() throws {
        for isCarried in [false, true] {
            var rig = SkeletonResource.makeTwoBoneRig()
            rig.name = "Arm"
            let look = BoneRelation(name: "Look", jointID: rig.joints[1].id, kind: .dampedTrack(target: .object(crate), axis: .posY))
            let limit = BoneRelation(name: "Limit", jointID: rig.joints[0].id, kind: .limitRotation(minDegrees: [-10, -10, -10], maxDegrees: [10, 10, 10]))
            try rig.setRelations([look, limit])
            if isCarried { rig.carrier = RigCarrier(objectID: rug) }
            scene.skeletons = [rig.id: rig]
            try change(rug) { $0.skinBinding = MeshSkinBinding(skeletonID: rig.id) }

            XCTAssertThrowsError(try delete([crate]), "The arm still needs it") { XCTAssertTrue($0.localizedDescription.contains("Look"), $0.localizedDescription) }
            let history = TransactionHistory(initialSnapshot: scene), hash = history.committedSnapshot.semanticHash()
            XCTAssertTrue(history.commit(command: .deleteObjects(objectIDs: [crate, rug], keepChildren: false)).isCommitted)
            let left = history.committedSnapshot
            XCTAssertEqual(left.skeletons[rig.id]?.relations, [limit], "Only the rule about the crate goes")
            XCTAssertFalse(try names(crate, Array(left.skeletons.values)))
            XCTAssertEqual(scene.linksLost(deleting: [crate, rug]), [], "Nobody is left to hear about it")
            _ = try history.undo().get()
            XCTAssertEqual(history.committedSnapshot.semanticHash(), hash)
            XCTAssertEqual(history.committedSnapshot.skeletons, scene.skeletons)
        }
    }

    /// A project from before may hold links to objects that are long gone. Another deletion leaves them alone.
    func testOldLeftoversStayUntilSomeoneChangesThem() throws {
        let old = ObjectConstraint(kind: .trackTo(targetObjectID: ObjectID(), trackAxis: .negZ, upAxis: .y))
        scene.objects[rug]?.constraints = [old]
        let made = try delete([crate])
        XCTAssertEqual(made.snapshot.objects[rug]?.constraints, [old])
        XCTAssertEqual(made.diagnostics.count, 0)
    }

    func testADriverThatReadsARemovedModifierRefuses() throws {
        try change(rug) { $0.modifiers = [ModifierSpec(name: "Wrap", kind: .surface(.shrinkwrap(.init(target: self.crate))))] }
        let modifier = try XCTUnwrap(scene.objects[rug]?.kind.meshData?.modifiers.first), key = try XCTUnwrap(modifier.numbers.first).key
        let path = AnimatedPath(rug.rawValue, .modifierNumber, element: modifier.id.rawValue, key: key)
        scene.propertyAnimation = PropertyAnimation(drivers: [.init(target: .init(camera.rawValue, .locationZ), expression: "x", variables: ["x": path])])
        try scene.propertyAnimation?.validate(in: scene)
        XCTAssertThrowsError(try delete([crate])) {
            XCTAssertTrue($0.localizedDescription.contains("reads a setting of ‘Wrap’ on ‘Rug’"), $0.localizedDescription)
            XCTAssertTrue($0.localizedDescription.hasSuffix("then delete ‘Crate’."), $0.localizedDescription)
        }
    }

    func testAChildPlacedByKeysOrADriverCannotStayAlone() throws {
        scene.objects[rug]?.parentID = crate
        let clip = AnimationClip(name: "Take", endFrame: 24)
        scene.clips[clip.id] = clip
        let path = AnimatedPath(rug.rawValue, .locationX)
        for animation in [PropertyAnimation(curves: [PropertyCurve(clipID: clip.id, target: path, keys: [Keyframe(tick: 0, value: .scalar(1))])]),
                          PropertyAnimation(drivers: [.init(target: path, expression: "1", variables: [:])])] {
            scene.propertyAnimation = animation
            XCTAssertThrowsError(try delete([crate], keepChildren: true)) {
                XCTAssertTrue($0.localizedDescription.contains("‘Rug’") && $0.localizedDescription.contains("‘Crate’"), $0.localizedDescription)
            }
            XCTAssertNoThrow(try delete([crate]))
        }
        scene.propertyAnimation = nil
        XCTAssertNil(try delete([crate], keepChildren: true).snapshot.objects[rug]?.parentID)
    }

    func testNobodyReadsAnID() throws {
        scene.objects[crate]?.locked = true
        XCTAssertThrowsError(try delete([crate])) { XCTAssertTrue($0.localizedDescription.hasPrefix("‘Crate’ is locked."), $0.localizedDescription) }
        for error in [PolyCoreError.objectLocked(crate), .animatedReparentNotSupported(crate)] {
            XCTAssertNil(error.localizedDescription.firstMatch(of: /[0-9A-Fa-f]{8}-/), error.localizedDescription)
        }
    }
}
