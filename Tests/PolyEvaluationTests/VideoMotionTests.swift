@testable import PolyCore
import PolyEvaluation
import XCTest
import simd

/// A made-up person in front of a made-up camera, so that the truth is known.
final class VideoMotionTests: XCTestCase {
    private static let points: [(BodyPoint, BodyPart)] = [(.hips, .hips), (.chest, .chest), (.head, .head),
        (.leftShoulder, .leftUpperArm), (.leftElbow, .leftForearm), (.leftWrist, .leftHand), (.leftHip, .leftThigh), (.leftKnee, .leftShin), (.leftAnkle, .leftFoot),
        (.rightShoulder, .rightUpperArm), (.rightElbow, .rightForearm), (.rightWrist, .rightHand), (.rightHip, .rightThigh), (.rightKnee, .rightShin), (.rightAnkle, .rightFoot)]

    private struct Actor { let scene: DocumentSnapshot, rig: SkeletonResource, moves: [String: SkeletonMotion] }

    private func actor(_ build: CharacterBody.Build = .realistic) throws -> Actor {
        var scene = DocumentSnapshot.makeDefault()
        let made = try scene.characterCommand(CharacterBody(build), name: "Actor", at: .zero, moves: .init(moves: [.idle, .walk, .jump, .twoHandChop]))
        scene = try DocumentReducer.apply(command: made.command, to: scene, selection: .init()).get().snapshot
        let rig = try XCTUnwrap(scene.skeletons[made.skeletonID])
        var moves = [String: SkeletonMotion]()
        for move in made.moves { moves[String(move.name.dropFirst("Actor ".count))] = try SkeletonMotion(try XCTUnwrap(scene.clips[move.clipID]), of: rig.id, in: scene) }
        return Actor(scene: scene, rig: rig, moves: moves)
    }

    /// What a camera that stands `angle` degrees around the figure sees. The body in three dimensions is a little wrong, as in truth.
    private func seen(_ motion: SkeletonMotion, angle: Double, wrong: Double = 0.02) -> [SeenBody] {
        let parts = BodyParts(motion.skeleton), index = Self.points.map { point, part in (point, motion.skeleton.joints.firstIndex { $0.id == parts[part] }!) }
        return motion.poses.enumerated().map { f, pose in
            var places = Dictionary(uniqueKeysWithValues: index.map { ($0.0, pose.places[$0.1]) })
            places[.neck] = (places[.leftShoulder]! + places[.rightShoulder]!) / 2
            var body = [BodyPoint: SIMD3<Double>](), picture = [BodyPoint: SeenBody.Spot]()
            for (i, point) in BodyPoint.allCases.enumerated() {
                let p = places[point]!, k = Double(f * 7 + i * 13)
                body[point] = p + SIMD3(sin(k), sin(k * 1.7), sin(k * 2.3)) * wrong
                let view = VideoMotion.turn(p, angle * .pi / 180)
                picture[point] = .init([500 + view.x * 300, 100 + view.y * 300], trust: 0.8)
            }
            return SeenBody(time: Double(f) / motion.rate, body: body, picture: picture)
        }
    }

    /// Mean angle in degrees between the limbs of the found move and the true ones as the camera sees them.
    private func off(_ found: SkeletonMotion, _ truth: SkeletonMotion, angle: Double) -> Double {
        let a = BodyParts(found.skeleton), b = BodyParts(truth.skeleton)
        func place(_ m: SkeletonMotion, _ p: BodyParts, _ f: Int, _ part: BodyPart) -> SIMD3<Double> { m.poses[f].places[m.skeleton.joints.firstIndex { $0.id == p[part] }!] }
        let limbs = [BodyPart.leftArm, BodyPart.rightArm, BodyPart.leftLeg, BodyPart.rightLeg].flatMap { [($0[0], $0[1]), ($0[1], $0[2])] }
        var sum = 0.0, count = 0.0
        for f in 0..<min(found.poses.count, truth.poses.count) { for (from, to) in limbs {
            // Standing feet are put to rest, which moves the ankle a little away from the shin, so look at the turn of the shin instead.
            let own = found.poses[f].turns[found.skeleton.joints.firstIndex { $0.id == a[from] }!].rotate([0, -1, 0])
            let real = VideoMotion.turn(place(truth, b, f, to) - place(truth, b, f, from), angle * .pi / 180)
            sum += acos(min(1, max(-1, simd_dot(simd_normalize(own), simd_normalize(real))))) * 180 / .pi
            count += 1
        } }
        return sum / count
    }

    func testAMoveIsFoundFromEverySide() throws {
        let actor = try actor()
        for name in ["Walk", "Jump"] { for angle in [0.0, 40, 90, -120] {
            let truth = try XCTUnwrap(actor.moves[name]), found = try VideoMotion.motion(from: seen(truth, angle: angle), name: name)
            XCTAssertEqual(found.poses.count, truth.poses.count)
            XCTAssertLessThan(off(found, truth, angle: angle), 15, "\(name) from \(angle) degrees")
        } }
    }

    func testTheTurnOfTheBodyComesFromThePicture() throws {
        let walk = try XCTUnwrap(try actor().moves["Walk"])
        for angle in [0.0, 40, 90, 180, -90] {
            for found in VideoMotion.turned(seen(walk, angle: angle)) {
                let apart = abs(atan2(sin(found - angle * .pi / 180), cos(found - angle * .pi / 180))) * 180 / .pi
                XCTAssertLessThan(apart, 20, "\(angle) degrees")
            }
        }
    }

    func testWalkingLeavesTheGroundOnlyInALeap() throws {
        let actor = try actor()
        func rise(_ name: String) throws -> Double {
            let found = try VideoMotion.motion(from: seen(try XCTUnwrap(actor.moves[name]), angle: 90), name: name), parts = BodyParts(found.skeleton)
            let feet = [BodyPart.leftFoot, .rightFoot].map { part in found.skeleton.joints.firstIndex { $0.id == parts[part] }! }
            let low = found.poses.map { pose in feet.map { pose.places[$0].y }.min()! }
            return low.max()! - low.min()!
        }
        XCTAssertLessThan(try rise("Walk"), 0.03)
        XCTAssertGreaterThan(try rise("Jump"), 0.12)
    }

    func testStandingFeetStayWhereTheyAre() throws {
        let actor = try actor(), hero = try self.actor(.hero)
        for (name, angle) in [("Idle", 0.0), ("Idle", 90), ("Walk", 0), ("Walk", 90)] {
            let found = try VideoMotion.motion(from: seen(try XCTUnwrap(actor.moves[name]), angle: angle), name: name)
            let brought = try hero.scene.bringMove(found, to: hero.rig.id, settings: .init(travel: .onTheSpot), name: "Copied")
            XCTAssertLessThan(brought.check?.slide ?? 0, 0.03, "\(name) from \(angle) degrees")
            XCTAssertEqual(brought.match.missing, [])
        }
    }

    func testHandsThatHoldOneThingStayTogether() throws {
        let actor = try actor(), hero = try self.actor(.hero)
        func apart(_ motion: SkeletonMotion) -> [Double] {
            let parts = BodyParts(motion.skeleton), arm = BodyPart.leftArm.map { part in motion.skeleton.joints.firstIndex { $0.id == parts[part] }! }, other = motion.skeleton.joints.firstIndex { $0.id == parts[.rightHand] }!
            return motion.poses.map { p in simd_distance(p.places[arm[2]], p.places[other]) / (simd_distance(p.places[arm[0]], p.places[arm[1]]) + simd_distance(p.places[arm[1]], p.places[arm[2]])) }
        }
        let chop = try XCTUnwrap(actor.moves["Two Hand Chop"] ?? actor.moves.first { $0.key.lowercased().contains("chop") }?.value)
        for angle in [0.0, 40] {
            let found = try VideoMotion.motion(from: seen(chop, angle: angle), name: "Chop")
            XCTAssertLessThan(try XCTUnwrap(apart(found).max()), 0.45, "\(angle) degrees")
            let brought = try hero.scene.bringMove(found, to: hero.rig.id, name: "Copied")
            let after = try DocumentReducer.apply(command: brought.command, to: hero.scene, selection: .init()).get().snapshot
            let copy = apart(try SkeletonMotion(try XCTUnwrap(after.clips.values.first { $0.name == "Copied" }), of: hero.rig.id, in: after))
            XCTAssertLessThan(try XCTUnwrap(copy.max()), 0.45, "\(angle) degrees")
        }
        // Arms that swing next to each other hold nothing, even where one hides the other.
        for name in ["Walk", "Jump", "Idle"] { for angle in [0.0, 40, 90] {
            let motion = try XCTUnwrap(actor.moves[name])
            XCTAssertGreaterThan(try XCTUnwrap(apart(try VideoMotion.motion(from: seen(motion, angle: angle), name: name)).max()), 0.5, "\(name) from \(angle) degrees")
        } }
    }

    func testMixedUpSidesArePutRight() throws {
        let walk = try XCTUnwrap(try actor().moves["Walk"]), good = seen(walk, angle: 60), turns = VideoMotion.turned(good)
        XCTAssertNil(VideoMotion.righted(good, turns), "Nothing was wrong")
        var mixed = good
        let wrong = 5..<17
        for f in wrong { for (left, right) in [(BodyPoint.leftShoulder, BodyPoint.rightShoulder), (.leftElbow, .rightElbow), (.leftWrist, .rightWrist)] {
            mixed[f].picture[left] = good[f].picture[right]
            mixed[f].picture[right] = good[f].picture[left]
        } }
        XCTAssertGreaterThan(simd_distance(mixed[5].picture[.leftWrist]!.place, good[5].picture[.leftWrist]!.place), 20)
        let righted = try XCTUnwrap(VideoMotion.righted(mixed, turns))
        // Where the arms cross, both readings fit, so the edges may be off by a picture or two.
        let still = good.indices.filter { simd_distance(righted[$0].picture[.leftWrist]!.place, good[$0].picture[.leftWrist]!.place) > 20 }
        XCTAssertLessThanOrEqual(still.count, 3, "\(still)")
    }

    func testALeapFallsAsABodyDoes() throws {
        let actor = try actor(), hero = try self.actor(.hero), jump = try XCTUnwrap(actor.moves["Jump"])
        for angle in [0.0, 40, 90] {
            var blurred = seen(jump, angle: angle)
            // Feet are too quick to be seen when they leave the ground.
            for f in 10..<14 { blurred[f].picture[.leftAnkle] = nil; blurred[f].picture[.rightAnkle] = nil }
            let brought = try hero.scene.bringMove(try VideoMotion.motion(from: blurred, name: "Jump"), to: hero.rig.id, name: "Copied")
            let flight = try XCTUnwrap(brought.check?.flight, "\(angle) degrees")
            XCTAssertEqual(flight.gravity, 1, accuracy: 0.15, "\(angle) degrees")
        }
    }

    func testSlowMotionStaysSlow() throws {
        let jump = try XCTUnwrap(try actor().moves["Jump"])
        var slow = seen(jump, angle: 90)
        for f in slow.indices { slow[f].time *= 3 }
        let found = try VideoMotion.motion(from: slow, name: "Jump"), hips = found.poses.map { $0.places[0].y }
        // Three times as long in the air would be nine times as high.
        XCTAssertLessThan(hips.max()! - hips[0], 0.8)
    }

    func testAShortHoleIsBridgedAndALongOneIsRefused() throws {
        let walk = try XCTUnwrap(try actor().moves["Walk"]), whole = seen(walk, angle: 40)
        var some = whole
        some.removeSubrange(6..<9)
        some[3].body[.leftElbow] = nil
        let found = try VideoMotion.motion(from: some, name: "Walk")
        XCTAssertEqual(found.poses.count, whole.count)
        XCTAssertTrue(found.poses.allSatisfy { $0.places.allSatisfy { $0.x.isFinite && $0.y.isFinite && $0.z.isFinite } && $0.turns.allSatisfy(\.isNormalized) })
        var far = whole
        for i in 10..<far.count { far[i].time += 0.6 }
        XCTAssertThrowsError(try VideoMotion.motion(from: far, name: "Walk")) { XCTAssertTrue("\($0)".contains("out of sight")) }
        XCTAssertThrowsError(try VideoMotion.motion(from: [], name: "Nothing")) { XCTAssertTrue("\($0)".contains("No person")) }
        XCTAssertThrowsError(try VideoMotion.motion(from: whole, name: "Walk", cancelled: { true })) { XCTAssertTrue($0 is CancellationError) }
    }

    func testPointsThatNobodySawAreLeftToTheBody() throws {
        let walk = try XCTUnwrap(try actor().moves["Walk"])
        var blind = seen(walk, angle: 0)
        for i in blind.indices { blind[i].picture = [:] }
        let found = try VideoMotion.motion(from: blind, name: "Walk")
        XCTAssertLessThan(off(found, walk, angle: 0), 15)
    }

    /// A jump on the spot comes down where it left the ground, however the body leans before it.
    func testAJumpOnTheSpotLandsThere() throws {
        let jump = try XCTUnwrap(try actor().moves["Jump"])
        for angle in [0.0, 40, 90] {
            let found = try VideoMotion.motion(from: seen(jump, angle: angle), name: "Jump"), hips = found.poses.map { MotionTransfer.flat($0.places[0]) }
            XCTAssertLessThan(simd_distance(hips[0], hips[hips.count - 1]), 0.2, "\(angle) degrees")
        }
    }

    /// Where the depth was not found, the picture and the sights around it tell the rest.
    func testPicturesWithoutDepthAreUsed() throws {
        let walk = try XCTUnwrap(try actor().moves["Walk"]), whole = seen(walk, angle: 40)
        var some = whole
        for f in some.indices where f % 4 != 0 { some[f].body = [:] }
        let found = try VideoMotion.motion(from: some, name: "Walk")
        XCTAssertEqual(found.poses.count, walk.poses.count)
        XCTAssertLessThan(off(found, walk, angle: 40), 15)
    }

    /// Hips that are seen next to the neck or far away for a moment do not make anybody bow.
    func testATrunkThatIsSeenWronglyStaysUpright() throws {
        let idle = try XCTUnwrap(try actor().moves["Idle"])
        for place in [SIMD2<Double>(40, 10), [-260, 140]] {
            var wrong = seen(idle, angle: 0)
            for f in 10..<15 { wrong[f].picture[.hips]!.place = wrong[f].picture[.neck]!.place + place }
            let found = try VideoMotion.motion(from: wrong, name: "Idle"), parts = BodyParts(found.skeleton)
            let hips = found.skeleton.joints.firstIndex { $0.id == parts[.hips] }!, neck = found.skeleton.joints.firstIndex { $0.id == parts[.neck] }!
            for pose in found.poses { XCTAssertGreaterThan(simd_normalize(pose.places[neck] - pose.places[hips]).y, 0.9, "\(place)") }
        }
    }
}
