import XCTest
import simd
@_spi(Automation) @testable import PolyCore
@testable import PolyEvaluation

/// Hands with a bone in every finger joint: made, posed and closed around things.
final class HandTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private func hero(_ look: HandModel.Look? = .ordinary, detail: CharacterBody.Detail = .medium, moves: [HumanMove] = [.idle]) throws -> (scene: DocumentSnapshot, rig: SkeletonID, clips: [ClipID]) {
        let empty = DocumentSnapshot.makeEmpty(), made = try empty.characterCommand(CharacterBody(.realistic, detail: detail, hand: look), name: "Mira", moves: .init(moves: moves))
        return (try run(made.command, empty), made.skeletonID, made.moves.map(\.clipID))
    }

    /// A round bar across the palm of a hand, that the hand carries.
    private func bar(_ scene: DocumentSnapshot, _ rig: SkeletonID, left: Bool = false, radius: Double = 0.016, away: SIMD3<Double> = .zero, isCarried: Bool = true) throws -> (scene: DocumentSnapshot, bar: ObjectID) {
        let skeleton = try XCTUnwrap(scene.skeletons[rig]), hand = try XCTUnwrap(try HandPosing.hands(of: skeleton, left ? .left : .right).first), object = ObjectID(), mesh = MeshID()
        var points = [SIMD3<Double>](), faces = [[Int]]()
        let around = 16, half = 0.25
        for end in [-1.0, 1] { for i in 0..<around { let a = Double(i) / Double(around) * 2 * .pi; points.append([radius * cos(a), radius * sin(a), half * end]) } }
        for i in 0..<around { let j = (i + 1) % around; faces.append([i, j, around + j, around + i]) }
        faces.append((0..<around).reversed().map { $0 })
        faces.append((0..<around).map { $0 + around })
        let handle = try MeshHandle.buildFromRaw(id: mesh, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map { UInt32($0) } }, cornerUVs: nil, faceMaterialSlots: nil).get().mesh
        // Under the roots of the fingers, against the palm.
        let middle = hand.outward([1.75, -0.42 - radius / hand.unit, 0]), across = simd_normalize(hand.outward([1.75, 0, 1]) - hand.outward([1.75, 0, 0]))
        let axis = simd_cross([0, 0, 1], across), turn = simd_length(axis) < 1e-9 ? .identity : Quatd(axis: axis, angleRadians: acos(min(max(across.z, -1), 1)))
        // Attaching looks at the first frame of the animation, so the bar lies where the hand is then.
        let link = BoneLink(skeletonID: rig, jointID: hand.hand, characterID: scene.character(of: rig)), rest = try XCTUnwrap(skeleton.restWorldMatrices()[hand.hand])
        let there = try BoneAttachmentMotion.Shown(scene, clipID: BoneAttachmentMotion.Moment.first(of: scene).clipID, tick: 0).bone(link) * rest.inverse * Transform(translation: middle + away, rotation: turn).matrix
        var after = try run(.addObject(object: SceneObject(id: object, name: "Bar", collectionID: scene.rootCollectionID, transform: try Transform.decompose(matrix: there, shearTolerance: 1e-6), kind: .mesh(MeshObjectData(meshID: mesh))), mesh: handle), scene)
        if isCarried { after = try run(try BoneAttachmentMotion.command(for: .init(action: .attach, objectIDs: [object], skeletonID: rig, jointID: hand.hand, movesOntoBone: false, frame: 0), in: after).command, after) }
        return (after, object)
    }

    private func shown(_ rig: SkeletonResource, _ bone: JointID) -> Transform { rig.poseOverrides[bone] ?? rig.joints.first { $0.id == bone }!.restLocalTransform }

    func testEveryFingerHasThreeBonesBelowTheOldHand() throws {
        let (scene, id, _) = try hero(), rig = try XCTUnwrap(scene.skeletons[id]), names = Set(rig.joints.map(\.name))
        for side in ["L", "R"] {
            for old in ["Hand", "Fingers", "Fingertips"] { XCTAssertTrue(names.contains("\(old).\(side)")) }
            for finger in ["Index", "Middle", "Ring", "Little"] { for k in 1...3 { XCTAssertTrue(names.contains("\(finger) \(k).\(side)")) } }
            for thumb in ["Thumb", "Thumb Tip", "Thumb 3"] { XCTAssertTrue(names.contains("\(thumb).\(side)")) }
        }
        XCTAssertEqual(try HandPosing.hands(of: rig).map { $0.digits.map(\.count) }, [[3, 3, 3, 3, 3], [3, 3, 3, 3, 3]])
        // The simple hand has the bones that detailed bodies had before.
        let simple = try hero(nil), old = try XCTUnwrap(simple.scene.skeletons[simple.rig])
        XCTAssertTrue(old.joints.contains { $0.name == "Thumb Tip.L" } && !old.joints.contains { $0.name.hasPrefix("Index") })
        XCTAssertThrowsError(try HandPosing.command(for: .init(skeletonID: simple.rig), in: simple.scene))
    }

    func testOddHandsOnEveryBodyCanBeMade() throws {
        let looks = [HandModel.Look(size: 0.6, fingerLength: 0.7, fingerThickness: 0.7, knuckles: 0, nails: 0), .init(size: 1.6, fingerLength: 1.4, fingerThickness: 1.4, knuckles: 2, nails: 3),
                     .init(size: 1, fingerLength: 1.4, fingerThickness: 0.7, knuckles: 2, nails: 1), .init(size: 1, fingerLength: 0.7, fingerThickness: 1.4, knuckles: 1, nails: 1)]
        // Every build once, and every look at least once.
        for (i, build) in CharacterBody.Build.allCases.enumerated() { let look = looks[i % looks.count]; XCTAssertNoThrow(try CharacterBody(build, detail: .medium, hand: look).make(name: "Rig"), "\(build) \(look)") }
        for detail in [CharacterBody.Detail.high, .highest] { XCTAssertNoThrow(try CharacterBody(.realistic, detail: detail).make(name: "Rig"), "\(detail)") }
    }

    func testAPoseHoldsInTheStillPoseAndInEveryClipThatMovesTheFingers() throws {
        let (scene, id, clips) = try hero(moves: [.idle, .walk]), before = try XCTUnwrap(scene.skeletons[id])
        let made = try HandPosing.command(for: .init(skeletonID: id, side: .left, pose: .fist), in: scene), after = try run(made.command, scene), rig = try XCTUnwrap(after.skeletons[id])
        let left = try HandPosing.hands(of: rig, .left)[0], right = try HandPosing.hands(of: rig, .right)[0], fist = left.locals(HandPose.Ready.fist.pose, in: rig)
        for (bone, local) in fist {
            XCTAssertEqual(abs(simd_dot(shown(rig, bone).rotation.xyzw, local.rotation.xyzw)), 1, accuracy: 1e-9)
            for clip in clips {
                let tracks = after.clips[clip]!.tracks.filter { $0.target == .jointRotation(id, bone) }
                XCTAssertEqual(tracks.flatMap(\.keyframes).count, 1)
            }
        }
        for bone in right.digits.joined() { XCTAssertEqual(shown(rig, bone), shown(before, bone), "the other hand stays") }
        // One key at one frame leaves the others.
        let opened = try run(try HandPosing.command(for: .init(skeletonID: id, side: .left, pose: .open, clipID: clips[0], frame: 12), in: after).command, after)
        XCTAssertEqual(opened.clips[clips[0]]!.tracks.first { $0.target == .jointRotation(id, left.digits[1][0]) }?.keyframes.count, 2)
        XCTAssertEqual(opened.clips[clips[1]]!.tracks, after.clips[clips[1]]!.tracks)
    }

    func testFingersCloseUntilTheyTouch() throws {
        for left in [true, false] { for radius in [0.010, 0.018, 0.028] {
            let (plain, id, clips) = try hero(), (scene, handle) = try bar(plain, id, left: left, radius: radius)
            let made = try HandPosing.command(for: .init(skeletonID: id, side: left ? .left : .right, gripID: handle), in: scene), after = try run(made.command, scene)
            XCTAssertGreaterThanOrEqual(made.touching[left ? .left : .right] ?? 0, 4, "\(left) \(radius)")
            // No fingertip goes through the bar, measured on the skin in the still pose and in the clip.
            for clip in [ClipID?.none, clips[0]] {
                let shown = try BoneAttachmentMotion.Shown(after, clipID: clip, tick: 0), into = try shown.world(handle).inverse, rig = try XCTUnwrap(after.skeletons[id]), rest = rig.restWorldMatrices()
                let object = try XCTUnwrap(after.objects.values.first { $0.kind.meshData?.skinBinding?.skeletonID == id }), data = try XCTUnwrap(object.kind.meshData), mesh = try XCTUnwrap(after.meshes[data.meshID])
                let hand = try HandPosing.hands(of: rig, left ? .left : .right)[0], fingers = Set(hand.digits.joined())
                let bones = try rig.joints.map { try shown.bone(BoneLink(skeletonID: id, jointID: $0.id, characterID: object.id)) * rest[$0.id]!.inverse }
                var deepest = 0.0
                for vertex in mesh.vertices {
                    let pull = data.skinBinding!.vertexWeights[vertex.id]!
                    guard (0..<4).contains(where: { pull.weights[$0] > 0.5 && fingers.contains(rig.joints[Int(pull.jointIndices[$0])].id) }) else { continue }
                    var p = SIMD3<Double>.zero
                    for k in 0..<4 where pull.weights[k] > 0 { p += bones[Int(pull.jointIndices[k])].transformPoint(SIMD3(pgVec3d: vertex.position)) * Double(pull.weights[k]) }
                    let q = into.transformPoint(p)
                    if abs(q.z) < 0.25 { deepest = max(deepest, radius - simd_length(SIMD2(q.x, q.y))) }
                }
                XCTAssertLessThan(deepest, 0.0045, "a finger goes \(deepest * 1000) mm into the bar, \(left) \(radius) \(clip == nil ? "still" : "clip")")
            }
        } }
    }

    func testAHandThatIsFarAwaySaysSo() throws {
        let (plain, id, _) = try hero(), (scene, handle) = try bar(plain, id)
        XCTAssertThrowsError(try HandPosing.command(for: .init(skeletonID: id, side: .left, gripID: handle), in: scene)) { XCTAssertTrue($0.localizedDescription.contains("does not reach")) }
        XCTAssertFalse(try HandPosing.command(for: .init(skeletonID: id, side: .both, gripID: handle), in: scene).notes.isEmpty)
        for wrong in [HandRequest(skeletonID: id, amount: 2), .init(skeletonID: id, curl: -3), .init(skeletonID: id, frame: 4)] { XCTAssertThrowsError(try HandPosing.command(for: wrong, in: scene)) }
    }

    func testThinThingsAreHeldBetweenTwoFingertips() throws {
        // A playing card, 70 x 1.2 x 108 mm, that the hand carries somewhere near its fingers.
        let (plain, id, _) = try hero(), rig = try XCTUnwrap(plain.skeletons[id])
        for left in [true, false] { for tilt in [0.0, 25] {
            let hand = try HandPosing.hands(of: rig, left ? .left : .right)[0], link = BoneLink(skeletonID: id, jointID: hand.hand, characterID: plain.character(of: id)), rest = try XCTUnwrap(rig.restWorldMatrices()[hand.hand])
            let half = SIMD3(0.035, 0.0006, 0.054), points = (0..<8).map { i in SIMD3(i & 1 == 0 ? -half.x : half.x, i & 2 == 0 ? -half.y : half.y, i & 4 == 0 ? -half.z : half.z) }
            let faces = [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]], mesh = MeshID(), card = ObjectID()
            let handle = try MeshHandle.buildFromRaw(id: mesh, positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map { UInt32($0) } }, cornerUVs: nil, faceMaterialSlots: nil).get().mesh
            let shown = try BoneAttachmentMotion.Shown(plain, clipID: BoneAttachmentMotion.Moment.first(of: plain).clipID, tick: 0)
            let there = try shown.bone(link) * rest.inverse * Transform(translation: hand.outward([3.4, -0.9, 0.3]), rotation: Quatd(axis: [0, 0, 1], angleRadians: tilt * .pi / 180)).matrix
            var scene = try run(.addObject(object: SceneObject(id: card, name: "Card", collectionID: plain.rootCollectionID, transform: try Transform.decompose(matrix: there, shearTolerance: 1e-6), kind: .mesh(MeshObjectData(meshID: mesh))), mesh: handle), plain)
            scene = try run(try BoneAttachmentMotion.command(for: .init(action: .attach, objectIDs: [card], skeletonID: id, jointID: hand.hand, movesOntoBone: false, frame: 0), in: scene).command, scene)
            for grasp in [HandGrasp.auto, .between] {
                let made = try HandPosing.command(for: .init(skeletonID: id, side: left ? .left : .right, pose: .hold, gripID: card, grasp: grasp), in: scene), name = "\(left) \(tilt) \(grasp)"
                XCTAssertGreaterThanOrEqual(made.touching[left ? .left : .right] ?? 0, 2, name)
                let after = try run(made.command, scene), now = try BoneAttachmentMotion.Shown(after, clipID: nil, tick: 0), into = try now.world(card).inverse
                func tip(_ finger: Int) throws -> SIMD3<Double> {
                    let chain = hand.model.chains[finger], bone = hand.digits[finger][2], home = rig.restWorldMatrices()[bone]!
                    let pad = hand.outward(simd_mix(chain.points[2], chain.points[3], SIMD3(repeating: 0.6)))
                    return into.transformPoint((try now.bone(BoneLink(skeletonID: id, jointID: bone, characterID: link.characterID)) * home.inverse).transformPoint(pad))
                }
                let a = try tip(grasp == .auto ? 0 : 1), b = try tip(grasp == .auto ? 1 : 2)
                XCTAssertLessThan(a.y * b.y, 0, "one finger on each side, \(name)")
                for p in [a, b] {
                    XCTAssertLessThan(abs(p.y), 0.016, "a fingertip is off the card, \(name)")
                    XCTAssertTrue(abs(p.x) < half.x + 0.01 && abs(p.z) < half.z + 0.01, "beside the card, \(name)")
                }
                // The card points out of the hand and does not run through the palm.
                XCTAssertGreaterThan(simd_distance(try now.world(card).transformPoint(.zero), try now.bone(link).transformPoint(.zero)), hand.unit * 3, name)
            }
        } }
    }

    func testAHandleStillGetsTheWholeHand() throws {
        let (plain, id, _) = try hero(), (scene, handle) = try bar(plain, id)
        func touching(_ grasp: HandGrasp) throws -> DocumentCommand { try HandPosing.command(for: .init(skeletonID: id, side: .right, pose: .hold, gripID: handle, grasp: grasp), in: scene).command }
        let auto = try run(try touching(.auto), scene), around = try run(try touching(.around), scene)
        XCTAssertEqual(auto.skeletons[id]?.poseOverrides, around.skeletons[id]?.poseOverrides)
    }

    func testThePalmGoesToTheThing() throws {
        for isCarried in [true, false] {
            let (plain, id, clips) = try hero(), (scene, handle) = try bar(plain, id, left: true, away: [0.01, -0.03, 0.02], isCarried: isCarried), before = try BoneAttachmentMotion.Shown(scene, clipID: nil, tick: 0)
            let still = try HandPosing.command(for: .init(skeletonID: id, side: .left, gripID: handle, clipID: isCarried ? nil : clips[0], frame: isCarried ? nil : 0), in: scene), after = try run(still.command, scene)
            XCTAssertGreaterThanOrEqual(still.touching[.left] ?? (isCarried ? 0 : 5), 4)
            let now = try BoneAttachmentMotion.Shown(after, clipID: isCarried ? nil : clips[0], tick: 0), rig = try XCTUnwrap(after.skeletons[id]), hand = try HandPosing.hands(of: rig, .left)[0]
            let link = BoneLink(skeletonID: id, jointID: hand.hand, characterID: after.character(of: id)), rest = rig.restWorldMatrices()[hand.hand]!
            let place = rest * (try now.bone(link)).inverse * (try now.world(handle)), a = hand.inward(place.transformPoint([0, 0, -0.2])), b = hand.inward(place.transformPoint([0, 0, 0.2])), way = simd_normalize(b - a)
            let palm = SIMD3(1.72, -0.36 - 0.016 / hand.unit, 0), gap = simd_length((palm - a) - way * simd_dot(palm - a, way))
            XCTAssertLessThan(gap, 0.12, "the bar lies in the palm, carried \(isCarried)")
            XCTAssertLessThan(abs(way.y), 0.05, "flat across it, carried \(isCarried)")
            // The hand that carries the bar stays where it was, and the bar stays when the hand comes to it.
            if isCarried { XCTAssertLessThan(simd_distance(try before.bone(link).transformPoint(.zero), try now.bone(link).transformPoint(.zero)), 1e-9) }
            else { XCTAssertLessThan(simd_distance(try before.world(handle).transformPoint(.zero), try now.world(handle).transformPoint(.zero)), 1e-9) }
        }
    }

    func testPartsThatReachIntoEachOtherAreOneSolid() {
        func box(_ low: SIMD3<Double>, _ high: SIMD3<Double>) -> [HandObstacle.Triangle] {
            func p(_ i: Int) -> SIMD3<Double> { [i & 1 == 0 ? low.x : high.x, i & 2 == 0 ? low.y : high.y, i & 4 == 0 ? low.z : high.z] }
            return [[0, 2, 3, 1], [4, 5, 7, 6], [0, 1, 5, 4], [2, 6, 7, 3], [0, 4, 6, 2], [1, 3, 7, 5]].flatMap { [(p($0[0]), p($0[1]), p($0[2])), (p($0[0]), p($0[2]), p($0[3]))] }
        }
        let thick = box([1, -1.4, -2], [1.8, -0.6, 2]), band = box([0.9, -1.5, -0.4], [1.9, -0.5, 0.4]), both = HandObstacle(triangles: thick + band)
        XCTAssertEqual(HandObstacle.shells(thick + band).count, 2)
        // Between the skin of the inner part and the skin of the outer one is no air.
        XCTAssertLessThan(both.distance([1.4, -0.56, 0]), -0.03)
        XCTAssertLessThan(both.distance([1.4, -1, 1]), -0.3)
        XCTAssertEqual(both.distance([1.4, -0.4, 1]), 0.2, accuracy: 0.03)
        XCTAssertEqual(both.distance([1.4, -0.4, 0]), 0.1, accuracy: 0.03)
        // The handle crosses many raster slices. The signs and distances
        // should stay continuous at their boundaries, even under the band.
        let repeatGrid = HandObstacle(triangles: thick + band)
        for z in stride(from: -1.8, through: 1.8, by: 0.035) {
            let p = SIMD3(1.4, -0.4, z)
            XCTAssertEqual(both.distance(p), repeatGrid.distance(p))
            XCTAssertLessThan(both.distance([1.4, -1, z]), -0.15)
            if abs(z) > 0.65 { XCTAssertEqual(both.distance(p), 0.2, accuracy: 0.03) }
        }
    }

    func testTheForearmSharesTheRollOfTheHand() throws {
        for side in ["L", "R"] {
            var rig = try CharacterBody(.realistic, detail: .medium).make(name: "Rig").skeleton
            func bone(_ name: String) throws -> JointNode { try XCTUnwrap(rig.joints.first { $0.name == "\(name).\(side)" }) }
            for i in rig.ikConstraints.indices { rig.ikConstraints[i].weight = 0 }
            let hand = try bone("Hand"), twist = try bone("Forearm Twist"), forearm = try bone("Forearm"), rest = rig.restWorldMatrices()
            let along = simd_normalize(rest[hand.id]!.transformPoint(.zero) - rest[forearm.id]!.transformPoint(.zero))
            func turned(_ turn: Quatd) throws -> Quatd {
                var posed = rig, local = hand.restLocalTransform
                let own = SkinningEvaluator.extractRotation(rest[hand.id]!)
                local.rotation = (local.rotation * own.inverse * turn * own).normalized()!
                posed.poseOverrides[hand.id] = local
                let solved = SkinningEvaluator.evaluateSkeleton(posed, pose: .init(), objectWorldMatrices: [:], curves: [:])
                return (SkinningEvaluator.extractRotation(solved.jointWorldMatrices[twist.id]!) * SkinningEvaluator.extractRotation(rest[twist.id]!).inverse).normalized()!
            }
            XCTAssertEqual(try turned(.identity).angularDistanceRadians(to: .identity), 0, accuracy: 1e-6)
            // Half of a roll, and nothing of a bend.
            XCTAssertEqual(try turned(Quatd(axis: along, angleDegrees: 80)).angularDistanceRadians(to: Quatd(axis: along, angleDegrees: 40)), 0, accuracy: 0.02)
            XCTAssertEqual(try turned(Quatd(axis: simd_normalize(simd_cross(along, [0, 0, 1])), angleDegrees: 50)).angularDistanceRadians(to: .identity), 0, accuracy: 0.05)
        }
    }

    /// Beside the palm a thumb touches a thick handle as well, but holds nothing.
    func testTheThumbComesAroundEveryHandle() {
        typealias V = SIMD3<Double>
        for thickness in [1.0, 1.16] {
            var look = HandModel.Look.ordinary
            look.size = 1.08; look.fingerLength = 0.94; look.fingerThickness = thickness
            let hand = HandModel(look), s = look.size
            for radius in [0.40, 0.48, 0.55, 0.6, 0.66, 0.72, 0.8] { for wish in [-0.15, 0.2, 0.55] { for off in [-0.08, 0, 0.08] {
                let slant = max(wish, HandGrip.leastSlant(radius)), way = V(sin(slant), 0, cos(slant)), middle = V(1.72 + off - HandGrip.depth(radius), -0.36 - radius, 0) * s
                @Sendable func side(_ p: V) -> V { let q = p - middle; return q - way * simd_dot(q, way) }
                let grip = HandGrip(hand) { p in simd_length(side(p)) - radius * s }, pose = grip.closed(), tip = side(pose.placed(hand)[0].points[3])
                // 0 is at the palm, half a turn on the far side.
                let around = abs(atan2(-tip.x, tip.y)) * 180 / .pi
                XCTAssertGreaterThan(around, 75, "\(thickness) \(radius) \(wish) \(off)")
                XCTAssertGreaterThanOrEqual(grip.touching(pose), 4, "\(thickness) \(radius) \(wish) \(off)")
            } } }
        }
    }

    /// A hammer that was posed keeps its direction. The hand turns to it, and what moves goes on moving the same way.
    func testAHandOnTheHipLiesOnTheBody() throws {
        let (scene, id, clips) = try hero(), rig = try XCTUnwrap(scene.skeletons[id]), clip = clips[0]
        for side in [HandRequest.Side.left, .right] {
            let made = try HandPosing.command(for: .init(skeletonID: id, side: side, pose: .hip, clipID: clip), in: scene), after = try run(made.command, scene)
            XCTAssertGreaterThanOrEqual(made.touching[side] ?? 0, 3, "\(side)")
            XCTAssertEqual(made.notes, [], "\(side)")
            let hand = try XCTUnwrap(try HandPosing.hands(of: rig, side).first), posed = try XCTUnwrap(after.skeletons[id]), rest = try XCTUnwrap(rig.restWorldMatrices()[hand.hand]), bones = try HumanBones(rig)
            for frame in [0, 9, 30] {
                let tick = try XCTUnwrap(after.clips[clip]).tick(atFrame: frame), now = try BoneAttachmentMotion.Shown(after, clipID: clip, tick: tick)
                let spot = try XCTUnwrap(try XCTUnwrap(try HandResting(posed, in: after)).spot(for: hand, now)), place = try now.bone(BoneLink(skeletonID: id, jointID: hand.hand)) * rest.inverse
                let palm = place.transformPoint(hand.outward([1.25, -0.4, 0])), root = place.transformPoint(hand.outward(.zero)), tip = place.transformPoint(hand.outward([1, 0, 0])), thumb = place.transformPoint(hand.outward([0, 0, 1]))
                XCTAssertLessThan(simd_distance(palm, spot.hand.transformPoint([1.25, -0.4, 0])), hand.unit * 0.3, "\(side) \(frame)")
                XCTAssertGreaterThan(simd_dot(simd_normalize(tip - root), bones.forward), 0.5, "the fingers point forward")
                XCTAssertGreaterThan(simd_dot(simd_normalize(thumb - root), bones.up), 0.5, "the thumb is on top")
                // The elbow points out to the side.
                let elbow = try now.bone(BoneLink(skeletonID: id, jointID: side == .left ? bones.left.forearm : bones.right.forearm)).transformPoint(.zero)
                XCTAssertGreaterThan(simd_dot(elbow - root, bones.side) * (side == .left ? 1 : -1), 0, "\(side) \(frame)")
            }
        }
        // Without the wrist only the fingers move.
        let still = try run(try HandPosing.command(for: .init(skeletonID: id, side: .left, pose: .hip, movesWrist: false, clipID: clip), in: scene).command, scene)
        let bones = try HumanBones(rig), link = BoneLink(skeletonID: id, jointID: bones.left.hand)
        XCTAssertLessThan(simd_distance(try BoneAttachmentMotion.Shown(still, clipID: clip, tick: 0).bone(link).transformPoint(.zero), try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: 0).bone(link).transformPoint(.zero)), 1e-9)
    }

    func testTheHandTurnsAndTheThingKeepsItsDirection() throws {
        for (tilt, keeps) in [(20.0, true), (-55, true), (75, false)] {
            let (plain, id, clips) = try hero(moves: [.idle, .attack])
            var (scene, handle) = try bar(plain, id, left: false)
            // Lay the bar askew in the hand, turned around its middle.
            var object = try XCTUnwrap(scene.objects[handle])
            let k = try XCTUnwrap(object.constraints.firstIndex { $0.kind.attachment != nil })
            guard case .attachToBone(var hold) = object.constraints[k].kind else { return XCTFail() }
            hold.offset = try ChildOfInverse(affine: hold.offset.matrix * object.transform.matrix * Transform(translation: .zero, rotation: Quatd(axis: [0, 1, 0], angleDegrees: tilt)).matrix * object.transform.matrix.inverse)
            object.constraints[k].kind = .attachToBone(hold)
            scene.objects[handle] = object
            func ways(_ scene: DocumentSnapshot) throws -> [SIMD3<Double>] {
                try [(ClipID?.none, 0)].appending(clips.flatMap { clip in [0, 3, 7, 11].map { (clip, $0) } }).map { clip, frame in
                    let shown = try BoneAttachmentMotion.Shown(scene, clipID: clip, tick: clip.flatMap { scene.clips[$0] }?.tick(atFrame: frame) ?? 0)
                    return simd_normalize(try shown.world(handle).transformDirection([0, 0, 1]))
                }
            }
            let before = try ways(scene), made = try HandPosing.command(for: .init(skeletonID: id, side: .right, gripID: handle), in: scene), after = try run(made.command, scene), now = try ways(after)
            XCTAssertGreaterThanOrEqual(made.touching[.right] ?? 0, 4, "\(tilt)")
            XCTAssertEqual(made.notes.count, 1, "\(tilt) \(made.notes)")
            for (a, b) in zip(before, now) {
                if keeps { XCTAssertLessThan(simd_distance(a, b), 1e-6, "\(tilt)") } else { XCTAssertGreaterThan(simd_distance(a, b), 0.2, "\(tilt)") }
            }
            // The arm itself is not touched.
            let rig = try XCTUnwrap(after.skeletons[id]), hand = try HandPosing.hands(of: rig, .right)[0], link = BoneLink(skeletonID: id, jointID: hand.hand, characterID: after.character(of: id))
            XCTAssertLessThan(simd_distance(try BoneAttachmentMotion.Shown(scene, clipID: clips[1], tick: 0).bone(link).transformPoint(.zero), try BoneAttachmentMotion.Shown(after, clipID: clips[1], tick: 0).bone(link).transformPoint(.zero)), 1e-9)
        }
    }
}

private extension Array { func appending(_ more: [Element]) -> [Element] { self + more } }
