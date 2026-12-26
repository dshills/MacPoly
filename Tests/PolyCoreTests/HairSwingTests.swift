import XCTest
import simd
@testable import PolyCore

final class HairSwingTests: XCTestCase {
    private struct Figure {
        var rig: SkeletonResource, body: HumanBones, place: simd_double4x4, layers: [HairLayer]
        var rest: [JointID: simd_double4x4] { rig.restWorldMatrices() }
        var chains: [HairSwing.Chain] { HairSwing.chains(for: layers, place: place, head: body.head, in: rig) }
        var obstacles: [HairSwing.Obstacle] { HairSwing.obstacles(body, place: place) }

        /// The whole body, with the head turned in place.
        func frames(_ count: Int, _ head: (Double) -> simd_quatd, moved: (Double) -> SIMD3<Double> = { _ in .zero }) -> [[JointID: simd_double4x4]] {
            (0..<count).map { frame in
                var all = rest
                let base = rest[body.head]!, at = base.columns.3, move = moved(Double(frame))
                var turned = simd_double4x4(head(Double(frame))) * base
                turned.columns.3 = at
                all[body.head] = turned
                for key in all.keys { all[key]!.columns.3 += SIMD4(move, 0) }
                return all
            }
        }
        func move(_ chain: HairSwing.Chain, _ frames: [[JointID: simd_double4x4]], loops: Bool, _ swing: HairSwing = HairSwing(), fps: Double = 24) -> HairSwing.Motion {
            swing.motion(of: chain, head: body.head, frames: frames, fps: fps, loops: loops, rest: rest, obstacles: obstacles)
        }
    }

    private func figure() throws -> Figure {
        let made = try CharacterBody(.realistic).make(name: "Swing"), body = try HumanBones(made.skeleton), top = made.skeleton.restWorldMatrices()[body.head]!.transformPoint(.zero)
        let size = 0.235, place = simd_double4x4(SIMD4(body.side * size, 0), SIMD4(body.up * size, 0), SIMD4(body.forward * size, 0), SIMD4(top + body.up * size * 0.55, 1))
        var braid = HairLayer("Braids", kind: .braid, guides: [[[0.42, -0.08, -0.12], [0.40, -0.42, 0.02], [0.40, -0.66, 0.24], [0.38, -1.0, 0.42], [0.37, -1.5, 0.46]]])
        braid.isMirrored = true
        let lock = HairLayer("Sides", guides: [[[0.1, 0.45, 0.05], [0.36, 0.2, 0.1], [0.38, -0.2, 0.15], [0.36, -0.5, 0.2], [0.33, -0.8, 0.24]]])
        let fringe = HairLayer("Fringe", guides: [[[0, 0.45, 0.05], [0, 0.3, 0.35], [0, 0.0, 0.42]]])
        return Figure(rig: made.skeleton, body: body, place: place, layers: [braid, lock, fringe])
    }

    private func degrees(_ a: Quatd, _ b: Quatd) -> Double { a.angularDistanceRadians(to: b) * 180 / .pi }

    func testBonesFollowTheGuidesAndShortHairGetsNone() throws {
        let f = try figure(), chains = f.chains
        XCTAssertEqual(chains.map(\.line), [4, 4, 2])
        XCTAssertEqual(chains.map(\.bones.count), [7, 7, 2], "The three loose ends of a braid have a bone each")
        XCTAssertEqual(Set(chains.flatMap { $0.bones.map(\.name) }).count, 16)
        XCTAssertEqual(chains[0].bones[0].name, "Hair Braids 1 1.L")
        XCTAssertEqual(chains[1].bones[0].name, "Hair Braids 1 1.R")
        // The bones stand where the chain says, and point along it.
        var rig = f.rig
        rig.joints += chains.flatMap(\.bones)
        let worlds = rig.restWorldMatrices()
        for chain in chains {
            for (i, bone) in chain.bones.prefix(chain.line).enumerated() {
                let world = try XCTUnwrap(worlds[bone.id])
                XCTAssertLessThan(simd_distance(world.transformPoint(.zero), chain.points[i]), 1e-9)
                XCTAssertLessThan(simd_distance(world.transformPoint([0, bone.boneLength, 0]), chain.points[i + 1]), 1e-9)
                XCTAssertLessThan(simd_distance((bone.inverseBindMatrix * world).columns.3, [0, 0, 0, 1]), 1e-9)
            }
        }
        XCTAssertNoThrow(try HumanBones(rig), "Hair bones do not confuse the search for the parts of the body")
        XCTAssertEqual(HairSwing.chains(for: f.layers, place: f.place, head: f.body.head, in: rig).map { $0.bones.map(\.id) }, chains.map { $0.bones.map(\.id) }, "New hair keeps the bones it had")
    }

    func testWeightsRunSmoothlyFromTheHeadToTheTip() throws {
        let f = try figure(), chain = f.chains[0], indices = Dictionary(uniqueKeysWithValues: chain.bones.enumerated().map { ($1.id, $0 + 50) })
        var before = [Int?: Double]()
        for i in 0...400 {
            let share = Double(i) / 400 * 1.4, pulls = chain.pulls(at: share), now = Dictionary(pulls.map { ($0.bone, $0.weight) }, uniquingKeysWith: +)
            XCTAssertEqual(pulls.reduce(0) { $0 + $1.weight }, 1, accuracy: 1e-9)
            if i > 0 { for key in Set(before.keys).union(now.keys) { XCTAssertLessThan(abs((now[key] ?? 0) - (before[key] ?? 0)), 0.08) } }
            before = now
        }
        XCTAssertEqual(chain.influence(at: 0, indices: indices, head: 7).jointIndices[0], 7)
        XCTAssertEqual(chain.influence(at: 2, indices: indices, head: 7).jointIndices[0], UInt16(49 + chain.line))
        XCTAssertEqual(chain.influence(at: 1, end: 1, indices: indices, head: 7).weights, chain.influence(at: 1, indices: indices, head: 7).weights, "An end begins as part of the braid")
        XCTAssertEqual(chain.influence(at: 2, end: 1, indices: indices, head: 7).jointIndices[0], UInt16(51 + chain.line))
        XCTAssertEqual(chain.influence(at: 1.1, end: 1, indices: indices, head: 7).weights.sum(), 1, accuracy: 1e-5)
        XCTAssertEqual(chain.share(near: chain.points[2]), chain.marks[2], accuracy: 1e-6)
    }

    func testAStillHeadKeepsItsHairStill() throws {
        let f = try figure(), still = f.frames(25) { _ in simd_quatd(angle: 0, axis: [0, 1, 0]) }
        for chain in f.chains {
            for loops in [true, false] {
                let motion = f.move(chain, still, loops: loops)
                XCTAssertEqual(motion.turns.count, 25)
                for row in motion.turns { for (turn, bone) in zip(row, chain.bones) { XCTAssertLessThan(degrees(turn, bone.restLocalTransform.rotation), 0.01) } }
            }
        }
    }

    func testHairFollowsATurnLateAndSettles() throws {
        let f = try figure(), chain = f.chains[0]
        // A quarter of a second for a turn of 50 degrees, then three seconds of rest.
        let turn = f.frames(80) { simd_quatd(angle: min(1, $0 / 6) * 50 * .pi / 180, axis: [0, 1, 0]) }
        let motion = f.move(chain, turn, loops: false, HairSwing(swing: 1, stiffness: 0.3)), fixed = f.move(chain, turn, loops: false, HairSwing(swing: 0))
        let tip = chain.line, size = simd_distance(chain.points[0], chain.points[tip])
        XCTAssertGreaterThan(simd_distance(motion.points[4][tip], fixed.points[4][tip]), size * 0.05, "The tip comes later than the head")
        XCTAssertLessThan(simd_distance(motion.points[60][tip], motion.points[79][tip]), size * 0.01, "It comes to rest")
        XCTAssertLessThan(simd_distance(motion.points[79][tip], motion.points[78][tip]), size * 0.0005)
    }

    func testLooseEndsFanOutInFastAirAndCloseAgain() throws {
        let f = try figure(), chain = f.chains[0], rest = f.rest
        let turn = f.frames(90) { simd_quatd(angle: min(1, $0 / 8) * 1.4, axis: [0, 1, 0]) }
        func apart(_ motion: HairSwing.Motion, _ frame: Int) -> Double {
            var above = turn[frame][f.body.head]!
            for i in 0..<chain.line { var local = chain.bones[i].restLocalTransform; local.rotation = motion.turns[frame][i]; above = above * local.matrix }
            let ways = (chain.line..<chain.bones.count).map { i -> SIMD3<Double> in var local = chain.bones[i].restLocalTransform; local.rotation = motion.turns[frame][i]; return simd_normalize((above * local.matrix).transformDirection([0, 1, 0])) }
            return [(0, 1), (1, 2), (0, 2)].map { acos(min(1, simd_dot(ways[$0.0], ways[$0.1]))) * 180 / .pi }.max()!
        }
        XCTAssertNotNil(rest[f.body.head])
        let free = f.move(chain, turn, loops: false, HairSwing(swing: 1, stiffness: 0.2)), fixed = f.move(chain, turn, loops: false, HairSwing(swing: 0))
        XCTAssertGreaterThan((4...16).map { apart(free, $0) }.max()!, 15, "Fast air drives the ends apart")
        XCTAssertLessThan(apart(free, 89), 4, "At rest they lie together again")
        XCTAssertLessThan((0..<90).map { apart(fixed, $0) }.max()!, 4)
    }

    func testRepeatingBodySamplesMatchStreamedBraidAndLooseEnds() throws {
        let f = try figure(), chain = f.chains[0]
        XCTAssertFalse(chain.fans.isEmpty)
        let loop = f.frames(65) { simd_quatd(angle: sin($0 * .pi / 32) * 0.55, axis: [0, 1, 0]) }
        // Remote capsules are never contacted but put these inputs above
        // the per-chain cache budget. Both paths must agree at every frame.
        let far = HairSwing.Obstacle(bone: f.body.head, a: [10, 10, 10], b: [10, 10, 11], radius: 0.1)
        let obstacles = f.obstacles + Array(repeating: far, count: 64)
        // 24 fps aligns both time grids, 27 fps needs separate fan samples.
        for fps in [24.0, 27.0] {
            let cached = f.move(chain, loop, loops: true, fps: fps)
            let streamed = HairSwing().motion(of: chain, head: f.body.head, frames: loop, fps: fps, loops: true,
                                              rest: f.rest, obstacles: obstacles)
            XCTAssertEqual(cached.points.count, loop.count)
            XCTAssertTrue(cached == streamed, "Different braid motion at \(fps) fps")
        }
    }

    func testALoopHasNoJump() throws {
        let f = try figure(), n = 24.0
        for travel in [0.0, 1.4] {
            let walk = f.frames(25, { simd_quatd(angle: sin($0 / n * 2 * .pi) * 0.35, axis: [0, 1, 0]) * simd_quatd(angle: cos($0 / n * 4 * .pi) * 0.1, axis: [1, 0, 0]) }, moved: { [0, sin($0 / n * 4 * .pi) * 0.03, $0 / n * travel] })
            for chain in f.chains {
                let motion = f.move(chain, walk, loops: true, HairSwing(swing: 1, stiffness: 0.1))
                for (a, b) in zip(motion.turns[0], motion.turns[24]) { XCTAssertLessThan(degrees(a, b), 0.001, "It ends as it begins") }
                // The step over the seam is no larger than the steps on both sides of it allow.
                for i in chain.bones.indices {
                    let steps = (1..<motion.turns.count).map { degrees(motion.turns[$0][i], motion.turns[$0 - 1][i]) }, change = zip(steps, steps.dropFirst()).map { abs($0 - $1) }.max()!
                    XCTAssertGreaterThan(steps.max()!, 0.05, "It swings")
                    XCTAssertLessThan(abs(steps.last! - steps[0]), change * 1.5 + 0.05)
                }
            }
        }
    }

    func testHairStaysOutOfTheBodyAndKeepsItsLength() throws {
        let f = try figure(), rest = f.rest
        let motions: [(Double) -> simd_quatd] = [{ simd_quatd(angle: sin($0 / 5) * 1.0, axis: [0, 1, 0]) }, { simd_quatd(angle: sin($0 / 6) * 0.7, axis: [1, 0, 0]) }, { simd_quatd(angle: sin($0 / 4) * 0.6, axis: [0, 0, 1]) }]
        for turn in motions {
            let frames = f.frames(60, turn)
            for chain in f.chains {
                for swing in [0.0, 0.5, 1] {
                    let motion = f.move(chain, frames, loops: false, HairSwing(swing: swing, stiffness: 0.2))
                    for (frame, points) in motion.points.enumerated() {
                        for i in 0..<chain.line {
                            let long = simd_distance(chain.points[i], chain.points[i + 1])
                            XCTAssertEqual(simd_distance(points[i], points[i + 1]), long, accuracy: long * 1e-6)
                            for thing in f.obstacles {
                                let carry = frames[frame][thing.bone]! * rest[thing.bone]!.inverse
                                let far = HairSwing.gap(points[i], points[i + 1], carry.transformPoint(thing.a), carry.transformPoint(thing.b)).far
                                let limit = min(thing.radius, HairSwing.gap(chain.points[i], chain.points[i + 1], thing.a, thing.b).far)
                                XCTAssertGreaterThan(far, limit - 0.003, "\(chain.bones[i].name) at frame \(frame) of swing \(swing)")
                            }
                        }
                    }
                }
            }
        }
    }

    func testABraidDoesNotSwingAcrossTheFace() throws {
        let f = try figure(), chains = f.chains, view = try XCTUnwrap(f.obstacles.first { $0.isOpen }), solid = f.obstacles.filter { !$0.isOpen }, back = f.rest[f.body.head]!.inverse
        let a = back.transformPoint(view.a), b = back.transformPoint(view.b)
        // The head turns fast to one side, ducks and comes back.
        let frames = f.frames(40) { frame in
            let t = min(1, max(0, (frame - 6) / 6)), u = min(1, max(0, (frame - 12) / 6)), ease = t * t * (3 - 2 * t) - u * u * (3 - 2 * u)
            return simd_quatd(angle: 1.9 * ease, axis: f.body.up) * simd_quatd(angle: 1.0 * ease, axis: f.body.side)
        }
        /// The nearest a chain comes to the middle of the view.
        func nearest(_ chain: HairSwing.Chain, _ things: [HairSwing.Obstacle]) -> Double {
            let motion = HairSwing(swing: 1, stiffness: 0.1).motion(of: chain, head: f.body.head, frames: frames, fps: 24, loops: false, rest: f.rest, obstacles: things)
            return zip(motion.points, frames).flatMap { points, worlds in
                let head = worlds[f.body.head]!
                return zip(points, points.dropFirst()).map { HairSwing.gap($0, $1, head.transformPoint(a), head.transformPoint(b)).far }
            }.min() ?? 0
        }
        let braids = chains.filter { $0.bones.count > $0.line }
        XCTAssertEqual(braids.count, 2)
        XCTAssertLessThan(braids.map { nearest($0, solid) }.min()!, view.radius * 0.2, "Without the view a braid crosses the face")
        for braid in braids { XCTAssertGreaterThan(nearest(braid, f.obstacles), view.radius) }
        // A fringe rests in front of the face and is not held.
        let fringe = try XCTUnwrap(chains.last)
        XCTAssertEqual(nearest(fringe, f.obstacles), nearest(fringe, solid), accuracy: 1e-9)
    }

    func testKeysPlayTheSameMotionAndComeOutTheSameTwice() throws {
        let f = try figure(), chain = f.chains[0], frames = f.frames(25) { simd_quatd(angle: sin($0 / 24 * 2 * .pi) * 0.5, axis: [0, 1, 0]) }
        let motion = f.move(chain, frames, loops: true)
        XCTAssertEqual(motion, f.move(chain, frames, loops: true))
        let clip = AnimationClip(name: "Turn", fps: 24, startFrame: 3, endFrame: 26, terminalKeyFrame: 27), tracks = HairSwing.tracks(motion, of: chain, skeleton: f.rig.id, clip: clip)
        XCTAssertEqual(tracks.count, chain.bones.count)
        for (i, track) in tracks.enumerated() {
            XCTAssertEqual(track.target, .jointRotation(f.rig.id, chain.bones[i].id))
            XCTAssertEqual(track.keyframes.first?.tick, clip.startTick)
            XCTAssertEqual(track.keyframes.last?.tick, clip.terminalKeyTick)
            // The rotations carry the bones to the same places as the solver.
            for frame in [0, 7, 15, 24] {
                let tick = clip.tick(atFrame: 3 + frame), after = track.keyframes.firstIndex { $0.tick >= tick }!, b = track.keyframes[after], a = track.keyframes[max(0, after - 1)]
                guard case .quat(let from) = a.value, case .quat(let to) = b.value else { return XCTFail("Not a rotation") }
                let share = b.tick == a.tick ? 1 : Double(tick - a.tick) / Double(b.tick - a.tick)
                XCTAssertLessThan(degrees(.slerp(from, to, t: share), motion.turns[frame][i]), 0.25)
            }
        }
        for frame in [0, 9, 20] {
            var world = frames[frame][f.body.head]!
            for (i, bone) in chain.bones.prefix(chain.line).enumerated() {
                var local = bone.restLocalTransform
                local.rotation = motion.turns[frame][i]
                world = world * local.matrix
                XCTAssertLessThan(simd_distance(world.transformPoint([0, bone.boneLength, 0]), motion.points[frame][i + 1]), 1e-6)
            }
        }
    }

    func testSettingsOutOfRangeAreNamed() {
        XCTAssertNil(HairSwing().problem)
        XCTAssertNotNil(HairSwing(swing: 1.2).problem)
        XCTAssertNotNil(HairSwing(stiffness: -0.1).problem)
    }
}
