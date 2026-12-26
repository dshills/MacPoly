import PolyCore
@testable import PolyEvaluation
import PolyGeometry
import XCTest
import simd

/// Whether shattered objects carry themselves: by default they do, until something hits them.
final class ShatterStandingTests: XCTestCase {
    private struct Thing {
        let name: String, mesh: MeshHandle, pieces: Int, height: Double
    }

    /// Turned from an outline that runs up the outside and down the inside, with a floor.
    private func turned(_ line: [SIMD2<Double>]) throws -> MeshHandle {
        let n = 32
        var points: [SIMD3<Double>] = [[0, 0, 0]], faces = [[Int]]()
        for q in line { for k in 0..<n { let a = 2 * Double.pi * Double(k) / Double(n); points.append([q.x * cos(a), q.y, -q.x * sin(a)]) } }
        points.append([0, line[line.count - 1].y, 0])
        let last = 1 + (line.count - 1) * n
        for k in 0..<n {
            let j = (k + 1) % n
            faces += [[0, 1 + j, 1 + k], [points.count - 1, last + k, last + j]]
            for a in stride(from: 1, to: last, by: n) { faces += [[a + k, a + j, a + n + j], [a + k, a + n + j, a + n + k]] }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }).get().mesh
    }

    private func cup() throws -> MeshHandle { try turned([[0.03, 0], [0.042, 0.09], [0.039, 0.09], [0.027, 0.004]]) }

    private func urn() throws -> MeshHandle {
        try turned([[0.115, 0], [0.12, 0.03], [0.075, 0.07], [0.12, 0.14], [0.215, 0.27], [0.25, 0.40], [0.215, 0.52], [0.125, 0.61], [0.105, 0.67], [0.15, 0.73],
                    [0.143, 0.734], [0.0965, 0.67], [0.1155, 0.606], [0.206, 0.514], [0.2405, 0.40], [0.206, 0.276], [0.1125, 0.150], [0.03, 0.112]])
    }

    /// Solid cells of a grid as one closed surface.
    private func cells(_ n: SIMD3<Int>, _ size: Double, _ isSolid: (Int, Int, Int) -> Bool) throws -> MeshHandle {
        var ids = [SIMD3<Int>: Int](), points = [SIMD3<Double>](), faces = [[Int]]()
        func solid(_ c: SIMD3<Int>) -> Bool { all(c .>= 0) && all(c .< n) && isSolid(c.x, c.y, c.z) }
        for i in 0..<n.x * n.y * n.z {
            let c = SIMD3(i % n.x, i / n.x % n.y, i / n.x / n.y)
            guard solid(c) else { continue }
            for axis in 0..<3 { for side in 0...1 {
                var next = c
                next[axis] += side == 1 ? 1 : -1
                guard !solid(next) else { continue }
                let ring = [[0, 0], [1, 0], [1, 1], [0, 1]].map { k -> Int in
                    var p = c
                    p[axis] += side
                    p[(axis + 1) % 3] += k[0]
                    p[(axis + 2) % 3] += k[1]
                    if let known = ids[p] { return known }
                    ids[p] = points.count
                    points.append(SIMD3<Double>(p) * size)
                    return points.count - 1
                }
                let turned = side == 1 ? ring : ring.reversed()
                faces += [[turned[0], turned[1], turned[2]], [turned[0], turned[2], turned[3]]]
            } }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map { UInt32($0.count) }, faceVertexIndices: faces.flatMap { $0.map(UInt32.init) }).get().mesh
    }

    /// The shapes that measuring showed to be the most delicate when they land from a millimeter.
    private func delicate() throws -> [Thing] {
        [Thing(name: "cup of 100", mesh: try cup(), pieces: 100, height: 0.09), Thing(name: "urn of 170", mesh: try urn(), pieces: 170, height: 0.734),
         Thing(name: "urn of 30", mesh: try urn(), pieces: 30, height: 0.734), Thing(name: "ball", mesh: .uvSphere(radius: 0.3, segments: 32, rings: 20), pieces: 40, height: 0.6),
         Thing(name: "T", mesh: try cells([11, 8, 3], 0.1) { x, y, z in y == 7 || (x == 5 && z == 1) }, pieces: 50, height: 0.8),
         Thing(name: "L", mesh: try cells([14, 6, 6], 0.1) { x, y, z in y < 2 && x < 9 || x < 2 || y == 5 }, pieces: 60, height: 0.6)]
    }

    private func things() throws -> [Thing] {
        [Thing(name: "cup", mesh: try cup(), pieces: 20, height: 0.09), Thing(name: "wall", mesh: .cube(size: [0.2, 2.5, 4]), pieces: 60, height: 2.5),
         Thing(name: "column", mesh: .cube(size: [0.05, 3, 0.05]), pieces: 30, height: 3)]
    }

    /// Standing on the ground or a little above it, free to fall from the first frame on, for two seconds.
    private func shattered(_ thing: Thing, strength: Double? = nil, above gap: Double = 0) throws -> (DocumentSnapshot, ShatterGroup) {
        var doc = DocumentSnapshot.makeEmpty()
        doc.physics = ScenePhysics(world: PhysicsWorld(endFrame: 48), joints: [])
        let object = SceneObject(name: thing.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, gap - thing.mesh.bounds.min.y, 0]),
                                 kind: .mesh(.init(meshID: thing.mesh.meshID)), physics: ObjectPhysics())
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: thing.mesh), to: doc, selection: SelectionState()).get().snapshot
        let result = try Shatter.result(doc, object: object.id, settings: .init(pieces: thing.pieces, strength: strength))
        doc = try DocumentReducer.apply(command: .shatter(result), to: doc, selection: SelectionState()).get().snapshot
        return (doc, try XCTUnwrap(doc.shatterGroups.first))
    }

    /// Bonds whose two pieces are no longer the same distance apart at the end.
    private func broken(_ doc: DocumentSnapshot, _ height: Double) throws -> Int {
        let bake = try PhysicsRun.bake(doc), group = doc.shatterGroups[0]
        var ends = [ObjectID: SIMD3<Double>]()
        for track in bake.clip.tracks { if case .objectTranslation(let id) = track.target, case .vec3(let place)? = track.keyframes.last?.value { ends[id] = place } }
        return try group.bonds.count { bond in
            let a = try XCTUnwrap(doc.objects[bond.a]).transform.translation, b = try XCTUnwrap(doc.objects[bond.b]).transform.translation
            return abs(simd_distance(ends[bond.a] ?? a, ends[bond.b] ?? b) - simd_distance(a, b)) > 0.0005 * height
        }
    }

    /// A stone ball a quarter as high as the thing, or at most half a metre, comes at 12 m/s.
    private func hit(_ doc: DocumentSnapshot, _ thing: Thing, from distance: Double = 1) throws -> DocumentSnapshot {
        let radius = min(thing.height / 4, 0.5) / 2, mesh = MeshHandle.uvSphere(radius: radius, segments: 16, rings: 10)
        let ball = SceneObject(name: "Ball", collectionID: doc.rootCollectionID, transform: Transform(translation: [thing.mesh.bounds.min.x - distance, thing.height * 0.55, 0]), kind: .mesh(.init(meshID: mesh.meshID)),
                               physics: ObjectPhysics(mass: 2400 * 4 / 3 * .pi * radius * radius * radius, linearDamping: 0, velocity: [12, 0, 0]))
        return try DocumentReducer.apply(command: .addObject(object: ball, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
    }

    private func with(_ strength: Double, _ doc: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: .setShatterStrength(group: doc.shatterGroups[0].id, strength: strength), to: doc, selection: SelectionState()).get().snapshot
    }

    func testThingsStandUntilTheyAreHit() throws {
        for thing in try things() {
            let start = ContinuousClock.now
            let (doc, group) = try shattered(thing)
            let duration = start.duration(to: .now)
            let standing = try broken(doc, thing.height)
            let impacted = try broken(hit(doc, thing), thing.height)
            print("SHATTER_COST \(thing.name) pieces=\(group.pieces.count) strength=\(group.strength) standingBreaks=\(standing) impactBreaks=\(impacted) setup=\(duration)")
            XCTAssertEqual(standing, 0, "\(thing.name) stands")
            XCTAssertGreaterThanOrEqual(impacted, 3, "\(thing.name) breaks at \(group.strength) N/m²")
        }
    }

    func testParallelTrialsAgreeWithSerialLandings() throws {
        let wall = Thing(name: "wall", mesh: .cube(size: [0.2, 1, 1]), pieces: 24, height: 1)
        let (doc, group) = try shattered(wall, strength: 1)
        let trial = try XCTUnwrap(ShatterTrial(group, doc))
        for strength in [1.0, 1_000_000] {
            let serial = try trial.stands(at: strength, parallel: false)
            XCTAssertEqual(try trial.stands(at: strength), serial)
        }
    }

    func testZeroStrengthStillChecksTheNeighboursAfterAllBondsBreak() throws {
        let wall = Thing(name: "wall", mesh: .cube(size: [0.2, 1, 1]), pieces: 8, height: 1)
        let (doc, group) = try shattered(wall, strength: 0)
        let trial = try XCTUnwrap(ShatterTrial(group, doc))
        var separated = false
        try trial.run(from: 0.001, for: 1, strength: 0) { world in
            separated = world.joints.isEmpty
            return !separated
        }
        XCTAssertTrue(separated)
        XCTAssertFalse(try trial.stands(at: 0))
    }

    /// The hint tells the truth: what it calls too weak falls apart, and what the button gives stands.
    func testTheButtonGivesJustEnough() throws {
        for thing in try things() {
            let (doc, group) = try shattered(thing, strength: 1), footing = try XCTUnwrap(Shatter.footing(of: group, in: doc), thing.name)
            XCTAssertEqual(group.strength, 1, "what someone chose stays")
            XCTAssertFalse(footing.stands, thing.name)
            XCTAssertGreaterThan(try broken(doc, thing.height), 0, thing.name)
            let enough = try XCTUnwrap(footing.enough), firm = try with(enough, doc)
            XCTAssertEqual(try broken(firm, thing.height), 0, "\(thing.name) at \(enough)")
            XCTAssertTrue(try XCTUnwrap(Shatter.footing(of: firm.shatterGroups[0], in: firm)).stands, "\(thing.name): the hint goes away")
            // A clearly lower one is too weak for the cup, which has the least to spare.
            if thing.name == "cup" { XCTAssertGreaterThan(try broken(with(enough * 0.05, doc), thing.height), 0, "at \(enough * 0.05)") }
        }
    }

    /// Nobody sees a gap of a millimeter, so nothing may break from it. Neither as MacPoly breaks it, nor with the button. And an
    /// object that holds with the usual strength keeps it, or a hit would hardly break it any more.
    func testTheSmallestGapsBreakNothing() throws {
        for thing in try delicate() {
            let (doc, group) = try shattered(thing, above: 0.001)
            XCTAssertEqual(group.strength, ShatterGroup.defaultStrength, thing.name)
            XCTAssertEqual(try broken(doc, thing.height), 0, "\(thing.name) as it is")
            XCTAssertTrue(try XCTUnwrap(Shatter.footing(of: group, in: doc)).stands, "\(thing.name): no hint")
            let weak = try with(1, doc), enough = try XCTUnwrap(Shatter.footing(of: weak.shatterGroups[0], in: weak)?.enough, thing.name)
            XCTAssertEqual(try broken(with(enough, doc), thing.height), 0, "\(thing.name) with the button, at \(enough)")
        }
    }

    /// A trial ends once everything rests. That is only right if nothing would move or break after that.
    func testNothingHappensAnyMoreOnceEverythingRests() throws {
        for thing in try things() + delicate() {
            let (doc, group) = try shattered(thing), trial = try XCTUnwrap(ShatterTrial(group, doc), thing.name)
            for gap in Shatter.gaps {
                var rest: [PhysicsBodyState]?, steps = 0, restedAfter = 0, last = [PhysicsBodyState](), whole = 0, wholeAtRest = 0
                try trial.run(from: gap, for: 1.5, strength: group.strength) { engine in
                    steps += 1
                    last = engine.states
                    whole = engine.joints.count { !$0.isBroken }
                    if rest == nil, engine.isAtRest { (rest, restedAfter, wholeAtRest) = (engine.states, steps, whole) }
                    return true
                }
                let still = try XCTUnwrap(rest, "\(thing.name) from \(gap) m comes to rest")
                XCTAssertLessThan(restedAfter, steps, thing.name)
                XCTAssertEqual(still, last, "\(thing.name) from \(gap) m")
                XCTAssertEqual(wholeAtRest, whole, "\(thing.name) from \(gap) m")
            }
        }
    }

    /// Whoever reports a strength that MacPoly chose needs no second trial.
    func testTheResultTellsWhatTheTrialFound() throws {
        let wall = Thing(name: "wall", mesh: .cube(size: [0.2, 1, 1]), pieces: 12, height: 1)
        var doc = DocumentSnapshot.makeEmpty()
        let object = SceneObject(name: wall.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 0.5, 0]), kind: .mesh(.init(meshID: wall.mesh.meshID)))
        doc = try DocumentReducer.apply(command: .addObject(object: object, mesh: wall.mesh), to: doc, selection: SelectionState()).get().snapshot
        let own = try Shatter.result(doc, object: object.id, settings: .init(pieces: 12)), footing = try XCTUnwrap(own.footing)
        XCTAssertEqual(footing.strength, own.group?.strength)
        let ids = own.pieces.map(\.id)
        XCTAssertEqual(ids, ids.sorted(), "solver order follows the seeded cut")
        let broken = try DocumentReducer.apply(command: .shatter(own), to: doc, selection: SelectionState()).get().snapshot
        XCTAssertEqual(try Shatter.footing(of: broken.shatterGroups[0], in: broken), footing)
        XCTAssertNil(try Shatter.result(doc, object: object.id, settings: .init(pieces: 12, strength: 1)).footing, "nobody tried out what someone chose")
        XCTAssertNil(try Shatter.result(doc, object: object.id, settings: .init(pieces: 12, holds: false)).footing)
    }

    /// A long thin wall needs more than usual to stand.
    func testMacPolyGivesMoreWhereTheUsualIsTooLittle() throws {
        let thing = Thing(name: "long wall", mesh: .cube(size: [10, 4, 0.08]), pieces: 150, height: 4), (doc, group) = try shattered(thing)
        XCTAssertGreaterThan(group.strength, ShatterGroup.defaultStrength)
        XCTAssertLessThan(group.strength, 3 * ShatterGroup.defaultStrength)
        XCTAssertEqual(try broken(doc, thing.height), 0)
    }

    func testARealDropStillBreaksIt() throws {
        let thing = Thing(name: "cup", mesh: try cup(), pieces: 20, height: 0.09), (doc, group) = try shattered(thing, above: 0.1)
        XCTAssertGreaterThanOrEqual(try broken(doc, thing.height), 3, "at \(group.strength)")
    }

    func testAHitBreaksItWhileItStillSettles() throws {
        for thing in try things() {
            // It lands after 14 milliseconds, and the ball is there after 4.
            let (doc, group) = try shattered(thing, above: 0.001), radius = min(thing.height / 4, 0.5) / 2
            XCTAssertGreaterThanOrEqual(try broken(hit(doc, thing, from: radius + 0.05), thing.height), 3, "\(thing.name) at \(group.strength)")
        }
    }

    /// What a project stores is all that counts: the solver does not know who chose it.
    func testAStoredStrengthMovesExactlyAsBefore() throws {
        let thing = Thing(name: "wall", mesh: .cube(size: [0.2, 1, 1]), pieces: 12, height: 1), (chosen, own) = try shattered(thing, above: 0.02)
        let stored = try JSONDecoder().decode(ShatterGroup.self, from: JSONEncoder().encode(own))
        XCTAssertEqual(stored, own)
        var byHand = chosen
        byHand.shatterGroups = [ShatterGroup(id: own.id, original: own.original, bonds: own.bonds, strength: own.strength, sizeFactor: own.sizeFactor, before: own.before)]
        func motion(_ doc: DocumentSnapshot) throws -> [TrackTarget: [KeyframeValue]] {
            Dictionary(uniqueKeysWithValues: try PhysicsRun.bake(doc).clip.tracks.map { ($0.target, $0.keyframes.map(\.value)) })
        }
        XCTAssertEqual(try motion(byHand), try motion(chosen))
        // A strength that is far too low stays, breaks, and is only pointed out.
        let weak = try with(7, chosen)
        XCTAssertEqual(weak.shatterGroups[0].strength, 7)
        XCTAssertGreaterThan(try broken(weak, thing.height), 0)
    }

    /// What decides is the shape and the pieces, so the same number is right for a small and heavy copy.
    func testSizeAndMassDoNotChangeIt() throws {
        func needed(_ size: Double, _ mass: Double) throws -> Double {
            let (doc, _) = try shattered(Thing(name: "wall", mesh: .cube(size: [0.1 * size, size, size]), pieces: 20, height: size), strength: 1)
            let heavy = try DocumentReducer.apply(command: .setShatterMass(group: doc.shatterGroups[0].id, mass: mass), to: doc, selection: SelectionState()).get().snapshot
            return try XCTUnwrap(ShatterTrial(heavy.shatterGroups[0], heavy)).load(from: 0)
        }
        let one = try needed(1, 240)
        XCTAssertEqual(try needed(1, 2400), one, accuracy: one * 0.02)
        XCTAssertEqual(try needed(0.1, 0.24), one, accuracy: one * 0.25)
    }

    func testTheTrialLeavesOutWhatIsAroundAndWhereItIs() throws {
        var (doc, group) = try shattered(Thing(name: "wall", mesh: .cube(size: [0.2, 1, 1]), pieces: 12, height: 1), strength: 1)
        let alone = try XCTUnwrap(Shatter.footing(of: group, in: doc))
        let mesh = MeshHandle.cube(size: [2, 0.5, 2])
        let slab = SceneObject(name: "Slab", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1.25, 0]), kind: .mesh(.init(meshID: mesh.meshID)), physics: ObjectPhysics(mass: 9000))
        doc = try DocumentReducer.apply(command: .addObject(object: slab, mesh: mesh), to: doc, selection: SelectionState()).get().snapshot
        for id in group.pieces { doc.objects[id]?.physics?.startsAsleep = true }
        XCTAssertEqual(try XCTUnwrap(Shatter.footing(of: group, in: doc)), alone)
        // Nothing falls without a pull, and pieces that are not free have nothing to carry.
        doc.physics?.world.gravity = .zero
        XCTAssertNil(try Shatter.footing(of: group, in: doc))
        doc.physics?.world.gravity = [0, -9.81, 0]
        doc.objects[group.pieces[0]]?.physics?.kind = .obstacle
        XCTAssertNil(try Shatter.footing(of: group, in: doc))
        group.bonds = []
        XCTAssertNil(try Shatter.footing(of: group, in: doc))
    }

    func testOnlyAStrengthThatNobodyChoseIsRaised() {
        XCTAssertTrue(ShatterSettings().standsByItself)
        XCTAssertFalse(ShatterSettings(strength: ShatterGroup.defaultStrength).standsByItself)
        var settings = ShatterSettings()
        settings.pieces = 9
        XCTAssertTrue(settings.standsByItself)
        settings.strength = 5
        XCTAssertFalse(settings.standsByItself)
    }

    func testTheWarningNamesTheNumbers() throws {
        let weak = ShatterFooting(strength: 14_000, enough: 26_000), text = try XCTUnwrap(weak.warning)
        for part in ["can't carry its own weight", "14000", "26000"] { XCTAssertTrue(text.contains(part), text) }
        XCTAssertTrue(try XCTUnwrap(ShatterFooting(strength: 5, enough: nil).warning).contains("fewer pieces"))
        XCTAssertNil(ShatterFooting(strength: 5, enough: 5).warning)
    }

    /// While the slider moves, only what lies between the two known values needs another trial.
    func testWhatOneTrialTellsAboutOtherStrengths() {
        let weak = ShatterFooting(strength: 100, enough: 200), firm = ShatterFooting(strength: 100, enough: 100), never = ShatterFooting(strength: 100, enough: nil)
        XCTAssertEqual([50, 100, 150, 200, 300].map(weak.stands(at:)), [false, false, nil, true, true])
        XCTAssertEqual([50, 100, 300].map(firm.stands(at:)), [nil, true, true])
        XCTAssertEqual([50, 100, 300].map(never.stands(at:)), [false, false, nil])
        XCTAssertEqual(ShatterFooting.rounded(25_741), 26_000)
        XCTAssertEqual(ShatterFooting.rounded(0), 0)
        XCTAssertLessThanOrEqual(ShatterFooting.rounded(1e15), ShatterGroup.strengthRange.upperBound)
    }
}
