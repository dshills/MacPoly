@_spi(Automation) @testable import PolyCore
@testable import PolyEvaluation
import PolyGeometry
import simd
import XCTest

final class BoneReducerTests: XCTestCase {
    private typealias V = SIMD3<Double>

    /// A ribbon that hangs from a hip and has a chain of bones. Bone 0 only leads to the ribbon and never moves.
    private struct Ribbon {
        var scene = DocumentSnapshot.makeEmpty()
        var rig = SkeletonResource(name: "Ribbon Rig")
        let object = ObjectID(), clip = ClipID(), bones: Int

        init(bones: Int = 7, dual: Bool = false, swing: Double = 9, moved: Transform = .identity) throws {
            self.bones = bones
            var above = try rig.addBone(name: "Root", parent: nil, rest: .identity, length: 0.5)
            for i in 0..<bones {
                above = try rig.addBone(name: "Ribbon.\(i)", parent: above, rest: Transform(translation: [0, i == 0 ? 0.5 : 0.2, 0], rotation: i == 0 ? Quatd(axis: [0, 0, 1], angleRadians: 0.4) : .identity), length: 0.2)
            }
            // A strip along the bones as they rest.
            let place = rig.restWorldMatrices()[rig.joints[1].id]!, rows = bones * 4
            var points = [V](), faces = [UInt32]()
            for r in 0...rows { for x in [-0.05, 0.05] { points.append(place.transformPoint([x, Double(r) * 0.05, 0])) } }
            for r in 0..<rows { faces += [r * 2, r * 2 + 1, r * 2 + 3, r * 2 + 2].map(UInt32.init) }
            let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: Array(repeating: 4, count: rows), faceVertexIndices: faces).get().mesh, data = MeshObjectData(meshID: mesh.meshID)
            var weights = [UInt64: VertexSkinInfluence]()
            for (i, vertex) in mesh.vertices.enumerated() {
                let at = Double(i / 2) / 4 + 0.5, low = min(bones, Int(at)), high = min(bones, low + 1), share = Float(at - Double(Int(at)))
                weights[vertex.id] = low == high ? VertexSkinInfluence(jointIndices: [UInt16(low), 0, 0, 0], weights: [1, 0, 0, 0]) : VertexSkinInfluence(jointIndices: [UInt16(low), UInt16(high), 0, 0], weights: [1 - share, share, 0, 0])
            }
            var tracks = [AnimationTrack]()
            for (i, joint) in rig.joints.enumerated() where i > 1 {
                tracks.append(AnimationTrack(target: .jointRotation(rig.id, joint.id), keyframes: (0...24).map { frame in
                    let angle = sin(Double(frame) / 24 * 2 * .pi - Double(i) * 0.5) * swing * .pi / 180
                    return Keyframe(tick: TimeClock.frameToTicks(frame: frame, fps: 24), value: .quat(joint.restLocalTransform.rotation * Quatd(axis: [0.3, 0, 1], angleRadians: angle)))
                }))
            }
            let binding = MeshSkinBinding(skeletonID: rig.id, vertexWeights: weights, useDualQuaternion: dual)
            try run(.addObject(object: SceneObject(id: object, name: "Ribbon", collectionID: scene.rootCollectionID, transform: moved, kind: .mesh(data)), mesh: mesh))
            try run(.createSkeleton(skeleton: rig))
            try run(.bindMeshToSkeleton(objectID: object, binding: binding))
            try run(.createClip(clip: AnimationClip(id: clip, name: "Sway", fps: 24, startFrame: 0, endFrame: 23, terminalKeyFrame: 24, tracks: tracks)))
        }

        mutating func run(_ command: DocumentCommand) throws { scene = try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        func bone(_ name: String) -> JointID { rig.joints.first { $0.name == name }!.id }
        var chain: Set<JointID> { Set(rig.joints.dropFirst().map(\.id)) }
    }

    /// Where the points of a mesh are, as the canvas shows them.
    private func surface(_ scene: DocumentSnapshot, _ clip: ClipID, _ frame: Int) throws -> [V] {
        let packet = SceneEvaluator().evaluate(snapshot: scene, clipID: clip, frame: frame, quality: .full)
        return try packet.instances.flatMap { instance -> [V] in
            let mesh = try XCTUnwrap(packet.meshes[instance.contentKey]).meshHandle, world = instance.worldMatrix
            return mesh.vertices.map { world.transformPoint(V(pgVec3d: $0.position)) }
        }
    }

    private func shift(_ a: DocumentSnapshot, _ b: DocumentSnapshot, _ clip: ClipID) throws -> Double {
        var most = 0.0
        for frame in 0...24 { for (p, q) in zip(try surface(a, clip, frame), try surface(b, clip, frame)) { most = max(most, simd_distance(p, q)) } }
        return most
    }

    private func applied(_ made: ReducedBones, to scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
    }

    private func refusal(_ body: () throws -> Void, file: StaticString = #filePath, line: UInt = #line) -> String {
        do { try body(); XCTFail("This should be refused.", file: file, line: line); return "" } catch { return error.localizedDescription }
    }

    /// Points that follow six bones keep more than four when a bone goes, and nothing else changes for the others.
    func testPointsWithMoreThanFourBonesKeepThem() throws {
        var ribbon = try Ribbon()
        var binding = try XCTUnwrap(ribbon.scene.objects[ribbon.object]?.kind.meshData?.skinBinding)
        let crowded = Set(binding.vertexWeights.keys.sorted().suffix(6)), wide = try XCTUnwrap(VertexSkinInfluence(shares: (2...7).map { (bone: UInt16($0), share: Float(1) / 6) }, limit: 8))
        for id in crowded { binding.vertexWeights[id] = wide }
        try ribbon.run(.bindMeshToSkeleton(objectID: ribbon.object, binding: binding))
        XCTAssertTrue(wide.usesMore)

        let made = try BoneReducer(ribbon.rig.id, in: ribbon.scene).reduce(.init(remove: [ribbon.bone("Ribbon.3")]))
        let after = try applied(made, to: ribbon.scene), rig = try XCTUnwrap(after.skeletons[ribbon.rig.id])
        let left = try XCTUnwrap(after.objects[ribbon.object]?.kind.meshData?.skinBinding)
        for id in crowded {
            let one = try XCTUnwrap(left.vertexWeights[id])
            XCTAssertGreaterThan(one.shares.count, 4)
            XCTAssertEqual(one.shares.reduce(0) { $0 + $1.share }, 1, accuracy: 1e-5)
            XCTAssertTrue(one.shares.allSatisfy { Int($0.bone) < rig.joints.count })
        }
        for (id, one) in left.vertexWeights where !crowded.contains(id) { XCTAssertFalse(one.usesMore) }
        // One of seven bones hardly shows.
        XCTAssertLessThan(try shift(ribbon.scene, after, ribbon.clip), 0.05)
    }

    func testABoneThatNeverMovesLeavesNoTrace() throws {
        let one = try Ribbon(), made = try BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: [one.bone("Ribbon.0")]))
        XCTAssertEqual(made.gone.first?.heirs.first?.name, "Root")
        XCTAssertLessThan(try XCTUnwrap(made.shift).most, 1e-8)
        let after = try applied(made, to: one.scene), clip = try XCTUnwrap(after.clips[one.clip])
        XCTAssertEqual(after.skeletons[one.rig.id]?.joints.count, 7)
        XCTAssertLessThan(try shift(one.scene, after, one.clip), 1e-6)
        // The keys of the next bone keep their number and their names.
        XCTAssertEqual(clip.tracks.count, 6)
        XCTAssertEqual(clip.tracks.flatMap { $0.keyframes.map(\.id) }, one.scene.clips[one.clip]!.tracks.flatMap { $0.keyframes.map(\.id) })
        XCTAssertEqual(after.skeletons[one.rig.id]?.joints[1].parentJointID, one.bone("Root"))
    }

    func testTheReportSaysHowFarTheCanvasMoves() throws {
        for dual in [false, true] {
            let one = try Ribbon(dual: dual), made = try BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: [one.bone("Ribbon.3")])), shown = try XCTUnwrap(made.shift)
            let after = try applied(made, to: one.scene), seen = try shift(one.scene, after, one.clip)
            XCTAssertEqual(shown.most, seen, accuracy: 1e-5, "dual \(dual)")
            XCTAssertGreaterThan(seen, 1e-6)
            XCTAssertLessThan(seen, 0.02, "one of seven bones hardly shows")
            XCTAssertLessThanOrEqual(shown.usual, shown.most)
            XCTAssertEqual(shown.clip, "Sway")
            XCTAssertEqual(Set(made.gone[0].heirs.prefix(2).map(\.name)), ["Ribbon.2", "Ribbon.4"])
        }
    }

    func testTheBonesThatStayMoveAsBefore() throws {
        let one = try Ribbon(), gone: Set = [one.bone("Ribbon.2"), one.bone("Ribbon.3"), one.bone("Ribbon.6")]
        let after = try applied(BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: gone)), to: one.scene), rig = try XCTUnwrap(after.skeletons[one.rig.id])
        XCTAssertEqual(rig.joints.map(\.name), ["Root", "Ribbon.0", "Ribbon.1", "Ribbon.4", "Ribbon.5"])
        for frame in 0...24 {
            let tick = TimeClock.frameToTicks(frame: frame, fps: 24)
            let a = SkinningEvaluator.evaluateSkeleton(one.rig, pose: AnimationEvaluator.evaluate(snapshot: one.scene, clipID: one.clip, tick: tick)).jointWorldMatrices
            let b = SkinningEvaluator.evaluateSkeleton(rig, pose: AnimationEvaluator.evaluate(snapshot: after, clipID: one.clip, tick: tick)).jointWorldMatrices
            for joint in rig.joints { for c in 0..<4 { XCTAssertLessThan(simd_distance(a[joint.id]![c], b[joint.id]![c]), 1e-5, "\(joint.name) at \(frame)") } }
        }
        for track in after.clips[one.clip]!.tracks { if case .jointRotation(_, let id) = track.target { XCTAssertFalse(gone.contains(id)) } }
    }

    func testALimitKeepsTheBonesThatShowMost() throws {
        let one = try Ribbon(), reducer = try BoneReducer(one.rig.id, in: one.scene)
        var last = 0.0
        for most in stride(from: 6, through: 2, by: -1) {
            let made = try reducer.reduce(.init(limits: [.init(one.chain, atMost: most)])), shift = try XCTUnwrap(made.shift).most
            XCTAssertEqual(made.after, most + 1)
            XCTAssertGreaterThanOrEqual(shift, last - 2e-4, "fewer bones cannot look better")
            last = shift
            if most == 6 { XCTAssertEqual(made.gone.map(\.name), ["Ribbon.0"], "the bone that never moves goes first"); XCTAssertLessThan(shift, 1e-8) }
            if most == 3 {
                // As good as the best choice that somebody could make by hand.
                let names = (0..<7).map { one.bone("Ribbon.\($0)") }
                var best = Double.infinity
                for a in 0..<7 { for b in (a + 1)..<7 { for c in (b + 1)..<7 {
                    let gone = Set(names).subtracting([names[a], names[b], names[c]])
                    if let hand = try? reducer.reduce(.init(remove: gone)).shift?.most { best = min(best, hand) }
                } } }
                XCTAssertLessThan(shift, best * 1.02 + 1e-6)
            }
        }
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(limits: [.init(one.chain, atMost: 7)])) }.contains("no more bones"))
    }

    func testBonesInUseAreRefusedWithTheReason() throws {
        var one = try Ribbon()
        let sword = ObjectID()
        let bell = MeshHandle.cube(size: SIMD3(repeating: 0.1))
        try one.run(.addObject(object: SceneObject(id: sword, name: "Bell", collectionID: one.scene.rootCollectionID, transform: .identity, kind: .mesh(.init(meshID: bell.meshID))), mesh: bell))
        try one.run(BoneAttachmentMotion.command(for: .init(action: .attach, objectIDs: [sword], skeletonID: one.rig.id, jointID: one.bone("Ribbon.5"), movesOntoBone: false, clipID: one.clip, frame: 0), in: one.scene).command)
        var rig = one.scene.skeletons[one.rig.id]!
        rig.ikConstraints.append(IKConstraint(name: "Tip Goal", endEffectorJointID: one.bone("Ribbon.3"), chainLength: 1, weight: 0))
        try one.run(.updateSkeleton(skeleton: rig))
        let reducer = try BoneReducer(one.rig.id, in: one.scene)
        let held = refusal { _ = try reducer.reduce(.init(remove: [one.bone("Ribbon.5")])) }
        XCTAssertTrue(held.contains("Bell") && held.contains("Ribbon.5"), held)
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(remove: [one.bone("Ribbon.3")])) }.contains("Tip Goal"))
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(remove: [one.bone("Ribbon.1")])) }.contains("measured against"))
        // A limit works around them, and says so.
        let made = try reducer.reduce(.init(limits: [.init(one.chain, atMost: 4)]))
        XCTAssertTrue(Set(made.gone.map(\.name)).isDisjoint(with: ["Ribbon.1", "Ribbon.2", "Ribbon.3", "Ribbon.5"]))
        XCTAssertFalse(made.notes.isEmpty)
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(limits: [.init(one.chain, atMost: 2)])) }.contains("cannot be reached"))
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(remove: Set(one.rig.joints.map(\.id)))) }.count > 10)
    }

    func testRulesBetweenObjectsKeepEveryBoneTheyFollow() throws {
        var one = try Ribbon()
        let bell = MeshHandle.cube(size: SIMD3(repeating: 0.1)), id = ObjectID()
        func link(_ name: String) -> BoneLink { BoneLink(skeletonID: one.rig.id, jointID: one.bone(name)) }
        let step = LinkedMovement(source: .init(.turn, .x, from: 0, to: 90), result: .init(.move, .y, from: 0, to: 1))
        var object = SceneObject(id: id, name: "Bell", collectionID: one.scene.rootCollectionID, transform: .identity, kind: .mesh(.init(meshID: bell.meshID)))
        object.constraints = [ObjectConstraint(kind: .rule(.mix([MixMember(link("Ribbon.1")), MixMember(link("Ribbon.2"))]))), ObjectConstraint(kind: .rule(.move(step, with: nil)), targetBone: link("Ribbon.5"))]
        try one.run(.addObject(object: object, mesh: bell))
        let reducer = try BoneReducer(one.rig.id, in: one.scene)
        // Moving in step is measured against the bone above, so that one stays as well.
        for name in ["Ribbon.1", "Ribbon.2", "Ribbon.4", "Ribbon.5"] {
            let held = refusal { _ = try reducer.reduce(.init(remove: [one.bone(name)])) }
            XCTAssertTrue(held.contains("Bell") && held.contains(name), "\(name): \(held)")
        }
        XCTAssertEqual(try reducer.reduce(.init(remove: [one.bone("Ribbon.3")])).gone.map(\.name), ["Ribbon.3"])
    }

    func testBoneGroupsLoseOnlyTheBonesThatGo() throws {
        var one = try Ribbon()
        var rig = one.scene.skeletons[one.rig.id]!
        let group = try rig.addBoneGroup(name: "Ends", joints: [one.bone("Ribbon.3"), one.bone("Ribbon.4")])
        try rig.editBoneGroup(group) { $0.color = .allCases[1]; $0.isHidden = true }
        try one.run(.updateSkeleton(skeleton: rig))
        try one.run(BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: [one.bone("Ribbon.3")])).command)
        let left = try XCTUnwrap(one.scene.skeletons[one.rig.id]?.rigAuthoring?.collections.first { $0.id == group })
        XCTAssertEqual(left.joints, [one.bone("Ribbon.4")])
        XCTAssertEqual(left.color, .allCases[1])
        XCTAssertTrue(left.isHidden)
    }

    func testAFigureKeepsItsBody() throws {
        var scene = DocumentSnapshot.makeEmpty()
        scene = try DocumentReducer.apply(command: scene.characterCommand(CharacterBody(.hero, detail: .lowPoly), name: "Hero").command, to: scene, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(scene.skeletons.values.first), reducer = try BoneReducer(rig.id, in: scene)
        for name in ["Hand.R", "Shin.L", "Hips"] {
            let bone = try XCTUnwrap(rig.joints.first { $0.name == name })
            XCTAssertTrue(refusal { _ = try reducer.reduce(.init(remove: [bone.id])) }.contains(name))
        }
    }

    func testOneStepBringsEverythingBack() throws {
        let one = try Ribbon(), made = try BoneReducer(one.rig.id, in: one.scene).reduce(.init(limits: [.init(one.chain, atMost: 4)]))
        let history = TransactionHistory(initialSnapshot: one.scene)
        history.commit(command: made.command)
        XCTAssertEqual(history.currentSnapshot.skeletons[one.rig.id]?.joints.count, 5)
        XCTAssertEqual(try history.undo().get(), "Use Fewer Bones")
        XCTAssertEqual(history.currentSnapshot.skeletons, one.scene.skeletons)
        XCTAssertEqual(history.currentSnapshot.clips, one.scene.clips)
        XCTAssertEqual(history.currentSnapshot.objects, one.scene.objects)
        // A project that changed meanwhile keeps its bones.
        var other = one
        var rig = one.scene.skeletons[one.rig.id]!
        rig.joints[2].name = "Other"
        try other.run(.updateSkeleton(skeleton: rig))
        XCTAssertThrowsError(try applied(made, to: other.scene))
    }

    func testSavedPosesAndAPosedFigureStayAsTheyAre() throws {
        var one = try Ribbon()
        var rig = one.scene.skeletons[one.rig.id]!
        for (i, joint) in rig.joints.enumerated() where i > 0 { rig.poseOverrides[joint.id] = Transform(translation: joint.restLocalTransform.translation, rotation: joint.restLocalTransform.rotation * Quatd(axis: [0, 0, 1], angleRadians: 0.1 * Double(i))) }
        let pose = try rig.capturePose(name: "Curl")
        try one.run(.updateSkeleton(skeleton: rig))
        let after = try XCTUnwrap(applied(BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: [one.bone("Ribbon.2"), one.bone("Ribbon.3")])), to: one.scene).skeletons[one.rig.id])
        let old = SkinningEvaluator.evaluateSkeleton(rig).jointWorldMatrices
        var applied = after
        applied.poseOverrides = [:]
        try applied.applyPose(pose)
        for now in [SkinningEvaluator.evaluateSkeleton(after).jointWorldMatrices, SkinningEvaluator.evaluateSkeleton(applied).jointWorldMatrices] {
            for joint in after.joints { XCTAssertLessThan(simd_distance(old[joint.id]![3], now[joint.id]![3]), 1e-9, joint.name) }
        }
    }

    func testKeysFarApartGetOnlyWhatTheyNeed() throws {
        var one = try Ribbon()
        var clip = one.scene.clips[one.clip]!
        for i in clip.tracks.indices { clip.tracks[i].keyframes = clip.tracks[i].keyframes.enumerated().filter { $0.offset % 12 == 0 }.map(\.element) }
        try one.run(.deleteClip(clipID: one.clip))
        try one.run(.createClip(clip: clip))
        let made = try BoneReducer(one.rig.id, in: one.scene).reduce(.init(remove: [one.bone("Ribbon.3")])), after = try applied(made, to: one.scene)
        XCTAssertEqual(try XCTUnwrap(made.shift).most, try shift(one.scene, after, one.clip), accuracy: 1e-5)
        for track in after.clips[one.clip]!.tracks { if case .jointRotation(_, let id) = track.target, id != one.bone("Ribbon.4") { XCTAssertEqual(track.keyframes.count, 3) } }
    }

    func testAnArmatureWithoutClipsStillWorks() throws {
        var one = try Ribbon()
        try one.run(.deleteClip(clipID: one.clip))
        let made = try BoneReducer(one.rig.id, in: one.scene).reduce(.init(limits: [.init(one.chain, atMost: 4)]))
        XCTAssertNil(made.shift)
        XCTAssertEqual(made.after, 5)
        XCTAssertTrue(made.summary.contains("could not compare"))
    }

    func testLockedWeightsStay() throws {
        var one = try Ribbon()
        var rig = one.scene.skeletons[one.rig.id]!
        rig.rigAuthoring?.lockedJoints = [one.bone("Ribbon.4")]
        try one.run(.updateSkeleton(skeleton: rig))
        let reducer = try BoneReducer(one.rig.id, in: one.scene)
        XCTAssertTrue(refusal { _ = try reducer.reduce(.init(remove: [one.bone("Ribbon.4")])) }.contains("locked"))
        let after = try applied(reducer.reduce(.init(remove: [one.bone("Ribbon.3")])), to: one.scene)
        let old = one.scene.objects[one.object]!.kind.meshData!.skinBinding!, new = after.objects[one.object]!.kind.meshData!.skinBinding!
        for id in old.vertexWeights.keys { XCTAssertEqual(old.weight(forVertexID: id, jointIndex: 5), new.weight(forVertexID: id, jointIndex: 4), accuracy: 1e-6) }
    }

    func testFamiliesFollowTheNames() throws {
        var rig = SkeletonResource()
        for name in ["Hips", "Skirt 0.0", "Skirt 0.1", "Skirt 12.3", "Braid L.0", "Braid R.1", "Thigh.L", "Thigh.R"] { try rig.addBone(name: name, parent: rig.joints.first?.id, rest: .identity, length: 0.1) }
        XCTAssertEqual(rig.boneFamilies.map { "\($0.name) \($0.bones.count)" }, ["Hips 1", "Skirt 3", "Braid 2", "Thigh 2"])
    }
}
