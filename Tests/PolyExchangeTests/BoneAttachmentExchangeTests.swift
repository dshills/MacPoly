import XCTest
import simd
import PolyCore
@testable import PolyEvaluation
@testable import PolyExchange

final class BoneAttachmentExchangeTests: XCTestCase {
    /// A character of one skinned box with a swinging arm, and a sword.
    private struct Stage {
        var doc = DocumentSnapshot.makeEmpty(name: "Hero")
        let hero: ObjectID, sword: ObjectID, rig: SkeletonResource, clip: ClipID
        var hand: BoneLink { BoneLink(skeletonID: rig.id, jointID: rig.joints[2].id, characterID: hero) }

        init() {
            doc.environment = EnvironmentSettings(preset: .transparent, ambientIntensity: 0)
            var joints = [JointNode(name: "Hips", restLocalTransform: Transform(translation: [0, 1, 0]), boneLength: 1)]
            joints.append(JointNode(name: "Arm", parentJointID: joints[0].id, restLocalTransform: Transform(translation: [0, 1, 0], rotation: .fromEulerXYZDegrees([0, 0, -90])), boneLength: 1))
            joints.append(JointNode(name: "Hand", parentJointID: joints[1].id, restLocalTransform: Transform(translation: [0, 1, 0], rotation: .fromEulerXYZDegrees([0, 25, 10])), boneLength: 0.3))
            var rig = SkeletonResource(name: "Rig", joints: joints)
            rig.recomputeInverseBindMatrices()
            let body = MeshHandle.cube(size: [0.5, 2, 0.5]), blade = MeshHandle.cube(size: [0.1, 1, 0.2])
            let hero = SceneObject(name: "Hero", collectionID: doc.rootCollectionID, transform: Transform(translation: [0.5, 0, 0.25], rotation: .fromEulerXYZDegrees([0, 30, 0])), kind: .mesh(.init(meshID: body.meshID, materialSlots: [nil],
                skinBinding: .computeAutomaticWeights(mesh: body, meshWorldMatrix: matrix_identity_double4x4, skeleton: rig))))
            let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: [1.6, 2, 0.3], rotation: .fromEulerXYZDegrees([20, 40, 60])),
                                    kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
            doc.meshes = [body.meshID: body, blade.meshID: blade]
            doc.objects = [hero.id: hero, sword.id: sword]
            doc.objectOrder = [sword.id, hero.id]
            doc.collections[doc.rootCollectionID]?.objectIDs = doc.objectOrder
            doc.skeletons[rig.id] = rig
            var clip = AnimationClip(name: "Swing", fps: 24, startFrame: 0, endFrame: 24)
            let rest = joints[1].restLocalTransform.rotation
            clip.tracks = [AnimationTrack(target: .jointRotation(rig.id, joints[1].id), keyframes: [
                Keyframe(tick: 0, value: .quat(rest)), Keyframe(tick: clip.tick(atFrame: 24), value: .quat(rest * .fromEulerXYZDegrees([0, 70, 50])))])]
            doc.clips[clip.id] = clip
            doc.renderSettings.activeClipID = clip.id
            (self.hero, self.sword, self.rig, self.clip) = (hero.id, sword.id, rig, clip.id)
        }

        mutating func apply(_ change: BoneAttachmentChange) throws {
            doc = try DocumentReducer.apply(command: .changeAttachments(change), to: doc, selection: SelectionState()).get().snapshot
        }
    }

    /// The eight corners of the sword in the scene, sorted so that files may order vertices as they like.
    private func corners(_ doc: DocumentSnapshot, frame: Int, clip name: String? = nil, line: UInt = #line) throws -> [SIMD3<Double>] {
        let sword = try XCTUnwrap(doc.objects.values.first { $0.name == "Sword" }, line: line), clip = try XCTUnwrap(doc.clips.values.first { name == nil || $0.name == name }, "\(doc.clips.values.map(\.name))", line: line)
        let packet = SceneEvaluator().evaluate(snapshot: doc, clipID: clip.id, frame: clip.startFrame + frame)
        XCTAssertFalse(packet.hasBlockingErrors, "\(packet.diagnostics)", line: line)
        let world = try XCTUnwrap(packet.worldMatrices[sword.id], line: line), mesh = try XCTUnwrap(sword.kind.meshData.flatMap { doc.meshes[$0.meshID] }, line: line)
        return mesh.vertices.map { world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
    }

    private func assertSameMotion(_ a: DocumentSnapshot, _ b: DocumentSnapshot, _ note: String, line: UInt = #line) throws {
        for frame in [0, 5, 11, 18, 24] {
            let x = try corners(a, frame: frame, line: line), y = try corners(b, frame: frame, line: line)
            for p in x { XCTAssertLessThan(y.map { simd_distance($0, p) }.min() ?? .infinity, 1e-4, "\(note), frame \(frame)", line: line) }
            XCTAssertFalse(y.isEmpty, line: line)
        }
    }

    private func glb(_ doc: DocumentSnapshot, selection: Set<ObjectID>? = nil) throws -> (json: [String: Any], doc: DocumentSnapshot, notes: [String]) {
        let report = GLBExporter.preflightGLBExport(snapshot: doc, options: .init(selectedObjectIDs: selection))
        XCTAssertFalse(report.isBlocked, "\(report.errors)")
        let (data, made) = try GLBExporter.exportGLB(snapshot: doc, options: .init(selectedObjectIDs: selection, approvedLosses: report.requiredLossCodes))
        let length = data[12..<16].enumerated().reduce(0) { $0 + Int($1.element) << (8 * $1.offset) }
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data[20..<(20 + length)]) as? [String: Any])
        return (json, try GLBImporter.importGLB(data: data).snapshot, made.informationalNotes)
    }

    private func fbx(_ doc: DocumentSnapshot) throws -> (scene: FBXScene, doc: DocumentSnapshot) {
        let exporter = try FBXExporter(doc, options: .init())
        return (exporter.scene, try FBXImporter.importFBX(data: exporter.scene.encoded(), name: "Hero").snapshot)
    }

    func testAHeldSwordHangsBelowTheHandInGameFiles() throws {
        var s = Stage()
        try s.apply(BoneAttachmentMotion.attach([s.sword], to: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 0)))
        XCTAssertGreaterThan(simd_distance(try corners(s.doc, frame: 0)[0], try corners(s.doc, frame: 24)[0]), 0.5)

        let file = try glb(s.doc)
        let nodes = try XCTUnwrap(file.json["nodes"] as? [[String: Any]])
        let hand = try XCTUnwrap(nodes.first { $0["name"] as? String == "Hand" }), sword = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Sword" })
        XCTAssertEqual(hand["children"] as? [Int], [sword])
        let skin = try XCTUnwrap((file.json["skins"] as? [[String: Any]])?.first), roots = try XCTUnwrap((file.json["scenes"] as? [[String: Any]])?.first?["nodes"] as? [Int])
        XCTAssertFalse(try XCTUnwrap(skin["joints"] as? [Int]).contains(sword))
        XCTAssertFalse(roots.contains(sword))
        let channels = (file.json["animations"] as? [[String: Any]] ?? []).flatMap { $0["channels"] as? [[String: Any]] ?? [] }
        XCTAssertFalse(channels.isEmpty)
        XCTAssertFalse(channels.contains { ($0["target"] as? [String: Any])?["node"] as? Int == sword }, "The bone alone moves it.")
        XCTAssertTrue(file.notes.contains { $0.contains("hangs below the bone “Hand”") }, "\(file.notes)")
        try assertSameMotion(s.doc, file.doc, "GLB")

        let scene = try fbx(s.doc)
        let node = try XCTUnwrap(scene.scene.nodes.first { $0.name == "Sword" })
        XCTAssertEqual(node.parent.map { scene.scene.nodes[$0].name }, "Hand")
        try assertSameMotion(s.doc, scene.doc, "FBX")

        let losses = USDExporter.preflightUSDExport(snapshot: s.doc)
        XCTAssertFalse(losses.isBlocked, "\(losses.errors)")
        let usd = try USDExporter.exportUSDA(snapshot: s.doc, options: .init(approvedLosses: losses.requiredLossCodes)).usdaString
        try assertSameMotion(s.doc, USDImporter.importUSD(data: Data(usd.utf8)).snapshot, "USD")
    }

    /// With a character that is moved, turned and scaled, files show the sword where the canvas does.
    func testAScaledCharacterKeepsTheSwordInPlaceInFiles() throws {
        for (scale, hangs) in [(SIMD3<Double>(repeating: 1.5), true), ([2, 1, 0.5], false)] {
            var s = Stage()
            s.doc.objects[s.hero]?.transform = Transform(translation: [2, 0.5, -1], rotation: .fromEulerXYZDegrees([10, 70, 5]), scale: scale)
            try s.apply(BoneAttachmentMotion.attach([s.sword], to: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 0)))
            let packed = try glb(s.doc), film = try fbx(s.doc)
            let sword = try XCTUnwrap(film.scene.nodes.first { $0.name == "Sword" })
            if hangs { XCTAssertEqual(sword.parent.map { film.scene.nodes[$0].name }, "Hand") }
            try assertSameMotion(s.doc, packed.doc, "GLB \(scale)")
            try assertSameMotion(s.doc, film.doc, "FBX \(scale)")
        }
    }

    /// Picked up, held through a swing and dropped: the file holds the same motion, and says that it is sampled.
    func testPickedUpAndDroppedReadsBackTheSame() throws {
        var s = Stage()
        try s.apply(BoneAttachmentMotion.pickUp([s.sword], with: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 5)))
        try s.apply(BoneAttachmentMotion.letGo([s.sword], in: s.doc, at: .init(clipID: s.clip, frame: 18)))
        let file = try glb(s.doc)
        XCTAssertTrue(file.notes.contains { $0.contains("“Sword” is written with sampled motion") }, "\(file.notes)")
        try assertSameMotion(s.doc, file.doc, "GLB")
        try assertSameMotion(s.doc, fbx(s.doc).doc, "FBX")
    }

    /// The whole story with a ready low-poly character: it walks, takes a sword on cue, drops it on cue, and game files read back the same.
    func testALowPolyCharacterWalksWithASwordAndDropsIt() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Walk")
        func apply(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot }
        let made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", at: [1, 0, 2], turn: 40, moves: .init(moves: [.walk]))
        try apply(made.command)
        let blade = MeshHandle.cube(size: [0.05, 0.8, 0.02]), clip = made.moves[0].clipID, frames = made.moves[0].motion.frames
        let grip = try XCTUnwrap(doc.weaponGrip(skeletonID: made.skeletonID)), hand = try XCTUnwrap(doc.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone })
        let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: grip.position), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
        try apply(.addObject(object: sword, mesh: blade))
        let lying = try corners(doc, frame: 0), taken = 5, dropped = frames * 2 / 3
        XCTAssertGreaterThan(dropped, 12)
        try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword.id], with: BoneAttachmentMotion.link(made.skeletonID, hand.id, in: doc), in: doc, at: .init(clipID: clip, frame: taken))))
        try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword.id], in: doc, at: .init(clipID: clip, frame: dropped))))
        func apart(_ a: Int, _ b: Int) throws -> Double { try zip(corners(doc, frame: a), corners(doc, frame: b)).map { simd_distance($0, $1) }.max() ?? 0 }
        XCTAssertLessThan(try zip(corners(doc, frame: taken), lying).map { simd_distance($0, $1) }.max() ?? 1, 1e-6, "It waits for the hand.")
        XCTAssertGreaterThan(try apart(taken, 12), 0.02, "The walk carries it.")
        XCTAssertLessThan(try apart(dropped, frames), 1e-6, "It stays where it was dropped.")
        try assertSameMotion(doc, glb(doc).doc, "GLB")
        try assertSameMotion(doc, fbx(doc).doc, "FBX")
    }

    /// A hero that was moved, turned and resized after it was made, and one that also slides along keys, holds its sword in files.
    func testAMovedHeroHoldsTheSwordInFiles() throws {
        for slides in [false, true] {
            var doc = DocumentSnapshot.makeEmpty(name: "Moved")
            func apply(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot }
            let id = ObjectID(), made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, at: [1, 0, 2], turn: 40, moves: .init(moves: [.walk]))
            try apply(made.command)
            let blade = MeshHandle.cube(size: [0.05, 0.8, 0.02]), clip = made.moves[0].clipID, grip = try XCTUnwrap(doc.weaponGrip(skeletonID: made.skeletonID))
            let hand = try XCTUnwrap(doc.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone })
            let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: grip.position), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
            try apply(.addObject(object: sword, mesh: blade))
            try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: BoneAttachmentMotion.link(made.skeletonID, hand.id, in: doc), in: doc, at: .init(clipID: clip, frame: 0))))
            try apply(.setTransform(objectID: id, transform: Transform(translation: [-2, 0.5, 1], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 130), scale: SIMD3(repeating: 0.5))))
            if slides {
                let end = doc.clips[clip]!.tick(atFrame: 24)
                doc.clips[clip]?.tracks.append(AnimationTrack(target: .objectTranslation(id), keyframes: [Keyframe(tick: 0, value: .vec3([-2, 0.5, 1])),
                                                                                                          Keyframe(tick: end, value: .vec3([1, 0.5, 3]))]))
            }
            let packed = try glb(doc), film = try fbx(doc), note = slides ? "sliding" : "moved"
            let nodes = try XCTUnwrap(packed.json["nodes"] as? [[String: Any]]), node = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Sword" })
            XCTAssertEqual(nodes.first { ($0["children"] as? [Int])?.contains(node) == true }?["name"] as? String, hand.name, note)
            try assertSameMotion(doc, packed.doc, "GLB \(note)")
            try assertSameMotion(doc, film.doc, "FBX \(note)")
            // USD holds one pose of a figure with goals for its hands and feet.
            let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + ".usda")
            defer { try? FileManager.default.removeItem(at: file) }
            try ExchangeRegistry.write(.usda, snapshot: doc, to: file, frame: 6, approved: Set(ExchangeLossCode.allCases))
            let still = try ExchangeRegistry.read(.usda, from: file).snapshot, copy = try XCTUnwrap(still.objects.values.first { $0.name == "Sword" })
            let world = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: still).worldMatrices[copy.id]), mesh = try XCTUnwrap(copy.kind.meshData.flatMap { still.meshes[$0.meshID] })
            let points = mesh.vertices.map { world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }
            XCTAssertFalse(points.isEmpty)
            for p in try corners(doc, frame: 6) { XCTAssertLessThan(points.map { simd_distance($0, p) }.min() ?? .infinity, 1e-4, "USD \(note)") }
        }
    }

    /// The guard is shown and the hero walks on by itself. A file with one pose shows the scene as it is. A file with clips keeps
    /// the cues in the hero's clip, and the sword lies still in the guard's.
    func testFilesFollowTheClipTheHeroPlays() throws {
        var doc = DocumentSnapshot.makeEmpty(name: "Two")
        func apply(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState(), nextRevision: doc.revision + 1).get().snapshot }
        let made = try doc.characterCommand(CharacterBody(.hero), name: "Hero", at: [1, 0, 2], turn: 40, moves: .init(moves: [.walk]))
        try apply(made.command)
        let blade = MeshHandle.cube(size: [0.05, 0.8, 0.02]), clip = made.moves[0].clipID, grip = try XCTUnwrap(doc.weaponGrip(skeletonID: made.skeletonID))
        let hand = try XCTUnwrap(doc.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone })
        let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: grip.position), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
        try apply(.addObject(object: sword, mesh: blade))
        try apply(.changeAttachments(BoneAttachmentMotion.pickUp([sword.id], with: BoneAttachmentMotion.link(made.skeletonID, hand.id, in: doc), in: doc, at: .init(clipID: clip, frame: 5))))
        try apply(.changeAttachments(BoneAttachmentMotion.letGo([sword.id], in: doc, at: .init(clipID: clip, frame: 14))))
        let more = try doc.characterCommand(CharacterBody(.tall), name: "Guard", at: [5, 0, 0], moves: .init(moves: [.run]))
        try apply(more.command)
        var render = doc.renderSettings
        render.activeClipID = more.moves[0].clipID
        try apply(.updateRenderSettings(render))
        XCTAssertEqual(doc.skeletons[made.skeletonID]?.carrier?.clipID, clip)

        func assertSame(_ a: [SIMD3<Double>], _ b: [SIMD3<Double>], _ note: String, line: UInt = #line) {
            XCTAssertFalse(b.isEmpty, note, line: line)
            for p in a { XCTAssertLessThan(b.map { simd_distance($0, p) }.min() ?? .infinity, 1e-4, note, line: line) }
        }
        for frame in [9, 17] {
            let scene = try corners(doc, frame: frame, clip: "Guard Run")
            assertSame(try corners(doc, frame: frame, clip: "Hero Walk"), scene, "scene \(frame)")
            for format in [ExchangeFormat.glb, .fbx, .usda] {
                let file = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString + "." + format.rawValue)
                defer { try? FileManager.default.removeItem(at: file) }
                try ExchangeRegistry.write(format, snapshot: doc, to: file, frame: frame, approved: Set(ExchangeLossCode.allCases))
                let still = try ExchangeRegistry.read(format, from: file).snapshot, copy = try XCTUnwrap(still.objects.values.first { $0.name == "Sword" })
                let world = try XCTUnwrap(SceneEvaluator().evaluate(snapshot: still).worldMatrices[copy.id]), mesh = try XCTUnwrap(copy.kind.meshData.flatMap { still.meshes[$0.meshID] })
                assertSame(scene, mesh.vertices.map { world.transformPoint(SIMD3($0.position.x, $0.position.y, $0.position.z)) }, "\(format) pose \(frame)")
            }
        }
        let bare = doc.withoutCompanions()
        for (note, read) in [("GLB", try glb(doc).doc), ("FBX", try fbx(doc).doc)] {
            for frame in [0, 5, 9, 14, 17] {
                for name in ["Hero Walk", "Guard Run"] {
                    assertSame(try corners(bare, frame: frame, clip: name), try corners(read.withoutCompanions(), frame: frame, clip: name), "\(note) \(name) \(frame)")
                }
            }
        }
    }

    func testMovingCharactersAndMissingCharacters() throws {
        var s = Stage()
        try s.apply(BoneAttachmentMotion.attach([s.sword], to: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 0)))
        // Only the sword is exported.
        let alone = try glb(s.doc, selection: [s.sword])
        XCTAssertTrue(alone.notes.contains { $0.contains("its character is not in this file") }, "\(alone.notes)")
        XCTAssertNil(alone.json["skins"])
        try assertSameMotion(s.doc, alone.doc, "Alone")
        // The character object walks as well.
        let end = s.doc.clips[s.clip]!.tick(atFrame: 24)
        let walk = AnimationTrack(target: .objectTranslation(s.hero), keyframes: [Keyframe(tick: 0, value: .vec3([0.5, 0, 0.25])), Keyframe(tick: end, value: .vec3([4, 0, 0]))])
        s.doc.clips[s.clip]?.tracks.append(walk)
        let walking = try glb(s.doc)
        XCTAssertTrue(walking.notes.contains { $0.contains("its character moves as an object") }, "\(walking.notes)")
        try assertSameMotion(s.doc, walking.doc, "Walking")
        try assertSameMotion(s.doc, fbx(s.doc).doc, "Walking FBX")
    }

    /// A bone that jumps from one key to the next does not break sampling.
    func testSteppedBonesCanBeSampled() throws {
        var s = Stage()
        let tick = s.doc.clips[s.clip]!.tick(atFrame: 11), rest = s.rig.joints[1].restLocalTransform.rotation
        let steps = [Keyframe(tick: 0, value: .quat(rest), interpolation: .step), Keyframe(tick: tick, value: .quat(rest * .fromEulerXYZDegrees([0, 90, 0])), interpolation: .step)]
        s.doc.clips[s.clip]?.tracks[0].keyframes = steps
        try s.apply(BoneAttachmentMotion.attach([s.sword], to: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 0)))
        try assertSameMotion(s.doc, glb(s.doc, selection: [s.sword]).doc, "Stepped")
    }

    /// The new characters, also with a face and fingers, take a sword or a bow into game files.
    func testMovingCharactersTakeTheirWeaponIntoGameFiles() throws {
        for (detail, move) in [(CharacterBody.Detail.lowPoly, HumanMove.swordSlash), (.lowPoly, .bowShot), (.lowPoly, .staffStrike), (.medium, .run)] {
            var doc = DocumentSnapshot.makeEmpty()
            func apply(_ command: DocumentCommand) throws { doc = try DocumentReducer.apply(command: command, to: doc, selection: SelectionState()).get().snapshot }
            let made = try doc.characterCommand(CharacterBody(.hero, detail: detail), name: "Hero", at: [1, 0, 2], turn: 40, moves: .init(moves: [move]))
            try apply(made.command)
            let clip = made.moves[0].clipID, grip = try XCTUnwrap(doc.weaponGrip(skeletonID: made.skeletonID, isBow: move.isBow)), blade = MeshHandle.cube(size: [0.05, 0.8, 0.02])
            let hand = try XCTUnwrap(doc.skeletons[made.skeletonID]?.joints.first { $0.name == grip.bone })
            let sword = SceneObject(name: "Sword", collectionID: doc.rootCollectionID, transform: Transform(translation: grip.position, rotation: .fromEulerXYZDegrees([20, 30, 40])), kind: .mesh(.init(meshID: blade.meshID, materialSlots: [nil])))
            try apply(.addObject(object: sword, mesh: blade))
            try apply(.changeAttachments(BoneAttachmentMotion.attach([sword.id], to: BoneAttachmentMotion.link(made.skeletonID, hand.id, in: doc), in: doc, at: .init(clipID: clip, frame: doc.clips[clip]!.startFrame))))
            let length = doc.clips[clip]!.endFrame - doc.clips[clip]!.startFrame, name = doc.clips[clip]!.name
            let game = try glb(doc), nodes = try XCTUnwrap(game.json["nodes"] as? [[String: Any]])
            let index = try XCTUnwrap(nodes.firstIndex { $0["name"] as? String == "Sword" })
            XCTAssertEqual(nodes.first { ($0["children"] as? [Int])?.contains(index) == true }?["name"] as? String, hand.name, "\(move)")
            let film = try fbx(doc)
            XCTAssertEqual(film.scene.nodes.first { $0.name == "Sword" }?.parent.map { film.scene.nodes[$0].name }, hand.name, "\(move)")
            for (format, read) in [("GLB", game.doc), ("FBX", film.doc)] {
                // A file has seconds, and reading it may choose another frame rate. A sixth of a second is a whole frame in both.
                let title = read.clips.count == 1 ? nil : name, rate = try XCTUnwrap(read.clips.values.first { title == nil || $0.name == title }).fps
                XCTAssertTrue(rate % 6 == 0 && doc.clips[clip]!.fps == 30 && length >= 15, "\(format) \(move) \(rate)")
                for frame in stride(from: 0, through: length, by: 5) {
                    let x = try corners(doc, frame: frame, clip: name), y = try corners(read, frame: frame * rate / 30, clip: title)
                    for p in x { XCTAssertLessThan(y.map { simd_distance($0, p) }.min() ?? .infinity, 1e-3, "\(format) \(detail) \(move) \(frame)") }
                }
            }
        }
    }

    func testASwordWhoseCharacterIsGoneIsStillExported() throws {
        var s = Stage()
        try s.apply(BoneAttachmentMotion.attach([s.sword], to: s.hand, in: s.doc, at: .init(clipID: s.clip, frame: 0)))
        let name = try XCTUnwrap(s.doc.objects[s.sword]?.constraints.first?.name)
        let hero = s.hero
        s.doc.objects[hero] = nil
        s.doc.objectOrder.removeAll { $0 == hero }
        s.doc.collections[s.doc.rootCollectionID]?.objectIDs = s.doc.objectOrder
        for format in [ExchangeFormat.glb, .fbx, .usda] {
            let report = ExchangeRegistry.preflight(format, snapshot: s.doc)
            XCTAssertFalse(report.isBlocked, "\(format) \(report.errors.map(\.message))")
            XCTAssertEqual(report.warnings.count { $0.message.contains("‘\(name)’ on ‘Sword’ has no effect") }, 1, "\(format) \(report.warnings.map(\.message))")
        }
        XCTAssertTrue(try glb(s.doc).doc.objects.values.contains { $0.name == "Sword" })
    }
}
