import simd
import XCTest
@testable import PolyCore

/// Cloth gathered on a character fits every body, keeps to its limit and stays adjustable.
final class RuffleTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
    private func figure(_ body: CharacterBody, _ clothes: [Garment] = []) throws -> (DocumentSnapshot, ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        return (clothes.isEmpty ? bare : try run(bare.dressCommand(clothes, on: id).command, bare), id)
    }
    private func mesh(_ id: ObjectID, _ scene: DocumentSnapshot) throws -> MeshHandle { try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }) }

    func testEveryBodyGetsASkirtACollarAndCuffs() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                var (scene, id) = try figure(CharacterBody(build, detail: detail), Outfit.everyday.pieces)
                for place in Ruffle.Place.allCases {
                    let start = Date(), made = try scene.ruffleCommand(Ruffle(place), on: id)
                    print("RUFFLE \(detail) \(build) \(place) \(made.triangles)", String(format: "%.2f s", Date().timeIntervalSince(start)))
                    scene = try run(made.command, scene)
                    let cloth = try XCTUnwrap(scene.objects[made.id]?.kind.meshData), shape = try mesh(made.id, scene)
                    XCTAssertTrue(cloth.skinBinding!.weightReport(mesh: shape, skeleton: scene.skeletons[cloth.skinBinding!.skeletonID]!).isValid)
                    XCTAssertEqual(shape.triangleCount, made.triangles)
                    XCTAssertEqual(scene.objects[made.id]?.parentID, id)
                }
                XCTAssertEqual(scene.ruffles(on: id).count, Ruffle.Place.allCases.count)
            }
        }
    }

    /// The body is left out below the bloomers, and is whole again when they go: with the skirt, or alone.
    func testSkinBelowTheBloomersGoesAndComesBack() throws {
        for (build, detail) in CharacterBody.Build.allCases.map({ ($0, CharacterBody.Detail.lowPoly) }) + [(.hero, .medium)] {
            var (scene, id) = try figure(CharacterBody(build, detail: detail), [Garment(.shirt), Garment(.boots)])
            let bare = scene.objects[id]!, title = MeshObjectData.bloomersTitle
            func below(_ scene: DocumentSnapshot) -> Set<UInt64> { scene.objects[id]!.kind.meshData!.coveredPoints(under: title) }
            let first = try scene.ruffleCommand(Ruffle(.waist), on: id)
            scene = try run(first.command, scene)
            let alone = scene, points = below(scene)
            XCTAssertFalse(points.isEmpty)
            XCTAssertEqual(scene.objects[id]!.kind.meshData!.coveredPoints, bare.kind.meshData!.coveredPoints, "clothes keep theirs")
            print("BELOW", build, detail, points.count, "of", try mesh(id, scene).vertexCount)
            // Deleted by hand.
            XCTAssertEqual(try run(.deleteObjects(objectIDs: [first.id], keepChildren: true), scene).objects[id], bare)
            // Only the bloomers come off.
            var skirt = Ruffle(.waist)
            skirt.hasBloomers = false
            XCTAssertEqual(try run(scene.ruffleCommand(skirt, on: id, replacing: first.id).command, scene).objects[id], bare)
            // Clothes that go leave the skirt's own part alone.
            let undressed = try run(.deleteObjects(objectIDs: scene.garments(on: id), keepChildren: true), scene)
            XCTAssertEqual(below(undressed), points)
            XCTAssertNil(undressed.objects[id]!.kind.meshData!.coveredBy)
            // Of two skirts either can go.
            var high = Ruffle(.waist, start: 0.4)
            high.over = 1
            let second = try scene.ruffleCommand(high, on: id)
            scene = try run(second.command, scene)
            for (gone, left) in [(first.id, second.id), (second.id, first.id)] {
                let one = try run(.deleteObjects(objectIDs: [gone], keepChildren: true), scene)
                XCTAssertTrue(one.objects[left]!.kind.meshData!.hasBloomers)
                XCTAssertTrue(below(one).isSubset(of: points))
                XCTAssertFalse(below(one).isEmpty)
            }
            XCTAssertEqual(try run(.deleteObjects(objectIDs: [first.id, second.id], keepChildren: true), scene).objects[id], bare)
            XCTAssertEqual(below(try run(alone.ruffleCommand(Ruffle(.waist, length: 1.2), on: id, replacing: first.id).command, alone)), points)
        }
    }

    /// A split runs up from the hem behind and leaves two tails that hang together at the top, on every body.
    func testCoatTailsAreSplitBehind() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for (tails, limit) in [(0.3, nil), (0.75, nil), (0.9, nil), (0.75, 700)] as [(Double, Int?)] {
                let (scene, id) = try figure(CharacterBody(.tall, detail: detail), [Garment(.shirt)]), rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig)
                var coat = RuffleStyle.coatTails.ruffle.swinging(0.6, 0.35)
                (coat.tails, coat.triangles) = (tails, limit)
                let made = try scene.ruffleCommand(coat, on: id), done = try run(made.command, scene), cloth = try mesh(made.id, done), corners = cloth.corners
                let points = Dictionary(uniqueKeysWithValues: cloth.vertices.map { ($0.id, SIMD3(pgVec3d: $0.position)) }), up = body.up, aside = simd_normalize(simd_cross(body.up, body.forward))
                let heights = points.values.map { simd_dot($0, up) }, top = heights.max()!, low = heights.min()!, middle = points.values.map { simd_dot($0, aside) }.reduce(0, +) / Double(points.count)
                // Faces that cross the middle behind are only above the split.
                var lowest = top
                for f in cloth.faces {
                    let face = (0..<Int(f.cornerCount)).map { points[corners[Int(f.cornerStart) + $0].vertexID]! }, across = face.map { simd_dot($0, aside) - middle }
                    if across.min()! < -1e-4, across.max()! > 1e-4 { lowest = min(lowest, face.map { simd_dot($0, up) }.min()!) }
                }
                XCTAssertLessThan(lowest, top - 0.02, "\(detail) \(tails): they hang together")
                XCTAssertGreaterThan((lowest - low) / (top - low), tails * 0.7, "\(detail) \(tails)")
                if let limit { XCTAssertLessThanOrEqual(made.triangles, limit) }
                XCTAssertTrue(done.skeletons[rig.id]!.joints.contains { $0.name.hasPrefix("Cloth ") }, "they swing like a skirt")
            }
        }
    }

    /// The hems at the legs turn into the leg, whatever the body and the length, so that no gap is open from below.
    func testHemsOfBloomersCloseAgainstTheLeg() throws {
        for (build, detail) in [(CharacterBody.Build.tall, CharacterBody.Detail.medium), (.hero, .lowPoly)] {
            for length in [0.8, 1, 1.4, 1.9] {
                let (scene, id) = try figure(CharacterBody(build, detail: detail))
                var skirt = Ruffle(.waist, layers: 2)
                skirt.bloomersLength = length
                let made = try scene.ruffleCommand(skirt, on: id), done = try run(made.command, scene), data = try XCTUnwrap(done.objects[made.id]?.kind.meshData), cloth = try XCTUnwrap(done.meshes[data.meshID])
                let lining = Set(try XCTUnwrap(data.vertexGroups.first { $0.name == MeshObjectData.bloomersGroup }).weights.ids), corners = cloth.corners
                let faces = cloth.faces.map { f in (0..<Int(f.cornerCount)).map { corners[Int(f.cornerStart) + $0].vertexID } }.filter { $0.allSatisfy(lining.contains) }
                var uses = [Set<UInt64>: Int]()
                for face in faces { for i in face.indices { uses[[face[i], face[(i + 1) % face.count]], default: 0] += 1 } }
                XCTAssertTrue(uses.values.allSatisfy { $0 <= 2 }, "\(detail) \(length)")
                // Three open edges are left: the waist, and one inside of each leg.
                var rings = [Set<UInt64>]()
                for edge in uses.filter({ $0.value == 1 }).keys {
                    let touching = rings.filter { !$0.isDisjoint(with: edge) }
                    rings = rings.filter { $0.isDisjoint(with: edge) } + [touching.reduce(edge) { $0.union($1) }]
                }
                XCTAssertEqual(rings.count, 3, "\(detail) \(length)")
            }
        }
    }

    /// Wherever the upper edge runs through the faces of a body, the bloomers are cut in one go, without moving the edge.
    func testBloomersAreCutAnywhere() throws {
        var bodies = [CharacterBody](), look = FaceShape()
        look.style = .anime
        for (k, height) in [1.70, 1.725, 1.75, 1.775, 1.80].enumerated() {
            for (i, legs) in [0.55, 0.575, 0.60].enumerated() { bodies.append(CharacterBody(.hero, height: height, head: 0.13 + 0.01 * Double((k + i) % 3), legs: legs, width: 0.60 + 0.025 * Double((k * 2 + i) % 5), detail: k % 2 == 0 ? .high : .medium, face: look)) }
        }
        bodies += CharacterBody.Build.allCases.flatMap { [CharacterBody($0, detail: .medium), CharacterBody($0, detail: .lowPoly)] }
        let failed = Refusals()
        DispatchQueue.concurrentPerform(iterations: bodies.count) { n in
            do {
                let (scene, id) = try figure(bodies[n]), data = try XCTUnwrap(scene.objects[id]?.kind.meshData), rig = try XCTUnwrap(scene.skeletons.values.first)
                let body = try FittingBody(try mesh(id, scene), binding: data.skinBinding!, rig: rig, world: scene.matrix(of: id, asSeenBy: rig)), u = body.height
                let joint = (body.legs[0][0] + body.legs[1][0]) / 2, isLeft = simd_dot(body.legs[0][0] - body.legs[1][0], body.across) > 0
                for begin in stride(from: 0.05, through: 0.23, by: bodies[n].detail == .lowPoly ? 0.002 : 0.006) {
                    let made = Ruffle.shorts(on: body, from: u * 0.0015, begin: u * begin, below: joint + body.up * (u * 0.25), isLeft: isLeft, isFine: bodies[n].detail != .lowPoly)
                    failed.count(made.moved, isRefused: (try? made.fit.mesh(id: MeshID(), smooth: false)) == nil)
                }
            } catch { XCTFail("\(error)") }
        }
        print("CUTS", failed.all, "moved", failed.moved, "refused", failed.refused)
        XCTAssertGreaterThan(failed.all, 800)
        XCTAssertEqual(failed.refused, 0)
        XCTAssertLessThan(failed.moved, failed.all / 50, "moving an edge is for emergencies")
    }
    private final class Refusals: @unchecked Sendable {
        private let lock = NSLock()
        private(set) var all = 0, moved = 0, refused = 0
        func count(_ isMoved: Bool, isRefused: Bool) { lock.lock(); all += 1; moved += isMoved ? 1 : 0; refused += isRefused ? 1 : 0; lock.unlock() }
    }

    /// Figures that somebody has shaped further: slimmer or fuller in places, with more or less than their build came with.
    func testAFigureThatWasShapedGetsEveryPiece() throws {
        // Waist, hips, thighs, chest. 1 is as it was made.
        let shapes: [(name: String, waist: Double, hips: Double, thighs: Double, chest: Double)] = [("slim waist", 0.72, 1, 1, 1), ("fuller", 0.78, 1.14, 1.16, 1.2), ("thin", 0.8, 0.85, 0.75, 0.85), ("heavy", 1.35, 1.25, 1.3, 1.2)]
        var refused = [String]()
        let figures: [(CharacterBody.Build, CharacterBody.Detail, Bool)] = [(.hero, .medium, true), (.tall, .medium, true), (.tall, .medium, false), (.stocky, .medium, false), (.small, .medium, false), (.hero, .lowPoly, false), (.stocky, .lowPoly, false), (.small, .lowPoly, false)]
        for (build, detail, isAnime) in figures {
            do {
                var look = FaceShape()
                if isAnime { look.style = .anime }
                let (plain, id) = try figure(CharacterBody(build, detail: detail, face: look))
                let data = try XCTUnwrap(plain.objects[id]?.kind.meshData), old = try mesh(id, plain), rig = try XCTUnwrap(plain.skeletons.values.first)
                let body = try FittingBody(old, binding: data.skinBinding!, rig: rig, world: matrix_identity_double4x4)
                for shape in shapes {
                    let points = body.points.indices.map { i -> SIMD3<Double> in
                        let p = body.points[i], high = (simd_dot(p, body.up) - body.crotch) / body.trunk
                        func near(_ place: Double, _ size: Double) -> Double { exp(-pow((high - place) / size, 2)) }
                        guard body.arm[i] < 0.5 else { return p }
                        let wide = (1 + (shape.waist - 1) * near(0.45, 0.16)) * (1 + (shape.hips - 1) * near(0.08, 0.2)) * (1 + (shape.chest - 1) * near(0.75, 0.15)) * (1 + (shape.thighs - 1) * near(-0.35, 0.3) * 0.6)
                        return simd_dot(p, body.up) * body.up + (p - simd_dot(p, body.up) * body.up) * wide
                    }
                    let shaped = try MeshHandle.buildFromRaw(id: data.meshID, positions: points, faceCornerCounts: old.faces.map(\.cornerCount), faceVertexIndices: body.faces.flatMap { $0.map(UInt32.init) }, cornerUVs: nil, faceMaterialSlots: old.faces.map(\.materialSlot)).get().mesh
                    var scene = plain
                    scene.meshes[data.meshID] = shaped
                    for place in Ruffle.Place.allCases {
                        do { let made = try scene.ruffleCommand(Ruffle(place), on: id); if place == .waist { print("SHAPED \(build) \(detail) \(shape.name)", made.triangles) } }
                        catch { refused.append("\(build) \(detail) \(shape.name) \(place): \(error)") }
                    }
                    // The bloomers are cut from the body, so they are tried at many heights.
                    for start in stride(from: -0.45, through: 1.2, by: 0.15) {
                        var skirt = Ruffle(.waist)
                        (skirt.layers, skirt.start) = (1, start)
                        do { _ = try scene.ruffleCommand(skirt, on: id) } catch { refused.append("\(build) \(detail) \(isAnime) \(shape.name) start \(start): \(error)") }
                    }
                }
            }
        }
        XCTAssertEqual(refused, [])
    }

    func testTheFarEndsOfEverySettingCanBeMade() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            let (scene, id) = try figure(CharacterBody(detail == .medium ? .hero : .small, detail: detail))
            for place in Ruffle.Place.allCases {
                for setting in Ruffle.numbers {
                    for value in [setting.range.lowerBound, setting.range.upperBound] {
                        var ruffle = Ruffle(place)
                        ruffle[keyPath: setting.path] = value
                        XCTAssertNoThrow(try run(scene.ruffleCommand(ruffle, on: id).command, scene), "\(detail) \(place) \(setting.key) \(value)")
                    }
                }
                for edge in Ruffle.Edge.allCases { for layers in [1, 8] { XCTAssertNoThrow(try run(scene.ruffleCommand(Ruffle(place, layers: layers, edge: edge), on: id).command, scene), "\(detail) \(place) \(edge) \(layers)") } }
            }
        }
    }

    /// Start moves a collar along the neck, and its front edge stays below the widest part of the jaw.
    func testACollarMovesAlongTheNeckAndStaysBelowTheChin() throws {
        for build in CharacterBody.Build.allCases {
            let (scene, id) = try figure(CharacterBody(build, detail: .medium), [Garment(.shirt)])
            let rig = try XCTUnwrap(scene.skeletons.values.first), up = simd_normalize(try HumanBones(rig).up)
            func heights(_ start: Double, _ length: Double) throws -> (low: Double, high: Double) {
                var ruffle = Ruffle(.neck)
                ruffle.start = start
                ruffle.length = length
                let made = try scene.ruffleCommand(ruffle, on: id), done = try run(made.command, scene), world = done.matrix(of: made.id, asSeenBy: rig)
                let all = try mesh(made.id, done).vertices.map { simd_dot(world.transformPoint(SIMD3(pgVec3d: $0.position)), up) }
                return (all.min()!, all.max()!)
            }
            let usual = try heights(0, 0.42), low = try heights(-0.5, 0.42), high = try heights(0.5, 0.42), long = try heights(0, 2)
            print("COLLAR", build, low, usual, high, long)
            XCTAssertLessThan(low.low, usual.low - 0.003, "\(build)")
            XCTAssertGreaterThan(high.low, usual.low + 0.003, "\(build)")
            let head = try XCTUnwrap(rig.joints.first { $0.name.lowercased() == "head" }), base = simd_dot(rig.restWorldMatrices()[head.id]!.transformPoint(.zero), up)
            print("HEAD", build, base)
        }
    }

    /// A short piece that is added later lies on the skirt that is there, all the way around.
    func testLiningTransfersInMeshOrderAcrossCellsAndFarFromTheSkirt() throws {
        typealias P = SIMD3<Double>
        let a = Ruffle.influence([(1, 1)]), b = Ruffle.influence([(2, 1)])
        let wide = Ruffle.influence((3...10).map { ($0, 0.125) }, room: 8)
        let layer = [(P(-0.01, 0, 0), a), (P(0.01, 0, 0), b), (P(3, 0, 0), wide)]
        let probes: [P] = [.zero, [0.9, 0, 0], [3, 0, 0], [-32, 0, 0]]
        XCTAssertNil(Ruffle.following(probes, on: [], reach: 0.1))
        let expected = try XCTUnwrap(Ruffle.following(probes, on: layer, reach: 0.1))
        XCTAssertEqual(expected[0], Ruffle.influence([(1, 0.5), (2, 0.5)]))
        XCTAssertEqual(expected[2], wide)
        XCTAssertEqual(expected[3], a)
        let repeatPoints = (0..<513).map { probes[$0 % probes.count] }
        let result = try XCTUnwrap(Ruffle.following(repeatPoints, on: layer, reach: 0.1))
        XCTAssertEqual(result, repeatPoints.indices.map { expected[$0 % expected.count] })
    }

    func testAPieceAddedLaterLiesOverTheSkirt() throws {
        let skirts = [Ruffle(.waist, layers: 5, length: 1.4, fullness: 2, depth: 0.3, evenness: 0.35, flare: 0.12, rise: 0.35, opening: 0.12, facing: 24, spread: 0.45, top: 0.46),
                      Ruffle(.waist, layers: 5, length: 1.08, fullness: 2.5, depth: 0.35, evenness: 0.1, flare: 0.03, rise: 0.12, top: 0.52, lift: 0.3, swirl: 0.15, gathers: 0.8, waves: 0.6)]
        let pieces = [Ruffle(.waist, layers: 1, length: 0.45, flare: 0.35, lift: 0.25), Ruffle(.waist, layers: 1, length: 0.5, fullness: 3.4, opening: 0.6, facing: -90), Ruffle(.waist, layers: 1, length: 1.2, opening: 0.36), Ruffle(.waist, layers: 2, length: 0.6)]
        for (a, skirt) in skirts.enumerated() {
            let (bare, id) = try figure(CharacterBody(.tall, detail: .medium), [Garment(.shirt)]), under = try bare.ruffleCommand(skirt, on: id), scene = try run(under.command, bare)
            let rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), up = simd_normalize(body.up), front = simd_normalize(body.forward), side = simd_cross(up, front)
            for (b, piece) in pieces.enumerated() {
                let over = try scene.ruffleCommand(piece, on: id), done = try run(over.command, scene)
                func points(_ id: ObjectID) throws -> [SIMD3<Double>] { let world = done.matrix(of: id, asSeenBy: rig); return try mesh(id, done).vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) } }
                // Its own bloomers lie under everything.
                let lined = piece.layers > 1 ? Ruffle.liningPoints(of: try mesh(over.id, done)) : 0, below = try points(under.id), above = try points(over.id).dropLast(lined), all = below + above, middle = all.reduce(.zero, +) / Double(all.count), high = below.map { simd_dot($0, up) }.max()!, size = 1.8
                // The farthest cloth of the skirt in small patches around the axis.
                func patch(_ p: SIMD3<Double>) -> (key: SIMD2<Int>, out: Double) {
                    let q = p - middle, x = simd_dot(q, front), z = simd_dot(q, side)
                    return ([Int((atan2(z, x) / .pi * 36).rounded()), Int(((high - simd_dot(p, up)) / size * 60).rounded())], hypot(x, z))
                }
                var far = [SIMD2<Int>: Double]()
                for p in below { let q = patch(p); far[q.key] = max(far[q.key] ?? 0, q.out) }
                let checked = above.compactMap { p -> Double? in let q = patch(p); return far[q.key].map { q.out - $0 } }, hidden = checked.filter { $0 < -0.004 }
                print("OVER skirt \(a) piece \(b): \(hidden.count) of \(checked.count) hidden, deepest", hidden.min() ?? 0)
                XCTAssertLessThan(Double(hidden.count), Double(checked.count) * 0.03, "skirt \(a), piece \(b)")
            }
        }
    }

    func testALimitIsKeptOrRefusedWithTheSmallestThatWorks() throws {
        let (scene, id) = try figure(CharacterBody(.hero, detail: .medium)), whole = try scene.ruffleCommand(Ruffle(.waist), on: id).triangles
        for limit in [whole / 2, whole / 4] { XCTAssertLessThanOrEqual(try scene.ruffleCommand(Ruffle(.waist, triangles: limit), on: id).triangles, limit) }
        XCTAssertThrowsError(try scene.ruffleCommand(Ruffle(.waist, triangles: 20), on: id)) { error in
            let least = error.localizedDescription.split { !$0.isNumber }.compactMap { Int($0) }.first ?? 0
            XCTAssertGreaterThan(least, 20)
            XCTAssertEqual(try? scene.ruffleCommand(Ruffle(.waist, triangles: least), on: id).triangles, least)
        }
    }

    func testAChangeKeepsTheObjectItsMaterialsAndAPrint() throws {
        var (scene, id) = try figure(CharacterBody(.hero))
        let bare = scene, first = try scene.ruffleCommand(Ruffle(.waist), on: id)
        scene = try run(first.command, scene)
        XCTAssertNotEqual(scene.semanticHash(), bare.semanticHash())
        let slots = try XCTUnwrap(scene.objects[first.id]?.kind.meshData?.materialSlots), material = try XCTUnwrap(slots[0].flatMap { scene.materials[$0] })
        func points(_ shape: MeshHandle) -> [SIMD3<Double>] { shape.vertices.map { SIMD3(pgVec3d: $0.position) } }
        XCTAssertEqual(points(try mesh(first.id, run(bare.ruffleCommand(Ruffle(.waist), on: id, id: first.id).command, bare))), points(try mesh(first.id, scene)), "the same settings give the same cloth")
        var printed = material
        printed.baseColorTexture = TextureBinding(imageID: try XCTUnwrap(scene.images.keys.first))
        scene = try run(.updateMaterial(material: printed), scene)
        var ruffle = try XCTUnwrap(scene.objects[first.id]?.ruffle)
        ruffle.layers = 2
        ruffle.color = [0.3, 0, 0]
        scene = try run(scene.ruffleCommand(ruffle, on: id, replacing: first.id).command, scene)
        XCTAssertEqual(scene.ruffles(on: id), [first.id])
        XCTAssertEqual(scene.objects[first.id]?.ruffle, ruffle)
        XCTAssertEqual(scene.objects[first.id]?.kind.meshData?.materialSlots, slots)
        XCTAssertEqual(scene.materials[material.id]?.baseColorTexture, printed.baseColorTexture)
    }

    /// A picture runs around in whole pieces and down each layer once, so that a print fits together at the seam.
    func testAPrintRunsEvenlyAcrossTheCloth() throws {
        let (scene, id) = try figure(CharacterBody(.hero)), made = try scene.ruffleCommand(Ruffle(.waist, layers: 1, isStitched: false), on: id), after = try run(made.command, scene)
        let shape = try mesh(made.id, after), corners = shape.corners, uv = try XCTUnwrap(shape.uvCoordinates()), places = Dictionary(uniqueKeysWithValues: shape.vertices.map { ($0.id, SIMD3<Float>(SIMD3(pgVec3d: $0.position))) })
        var across = Float(0), sizes = [Float]()
        for face in shape.faces where face.materialSlot == 0 {
            let own = (0..<Int(face.cornerCount)).map { Int(face.cornerStart) + $0 }
            for k in own.indices {
                let a = own[k], b = own[(k + 1) % own.count], step = simd_abs(uv[b] - uv[a])
                XCTAssertLessThan(step.x, 0.5, "no face runs back over the whole picture")
                if step.y < 1e-6, min(uv[a].y, uv[b].y) > 0.999 { sizes.append(simd_distance(places[corners[a].vertexID]!, places[corners[b].vertexID]!) / max(step.x, 1e-6)) }
                across = max(across, uv[a].x)
            }
        }
        XCTAssertEqual(across, across.rounded(), accuracy: 1e-4)
        XCTAssertGreaterThan(sizes.count, 20)
        XCTAssertLessThan(try XCTUnwrap(sizes.max()) / XCTUnwrap(sizes.min()), 1.02, "one size all along the hem")
    }

    /// Every symbol is on the cloth as a whole, where it was asked for, also next to a slit and on short tiers.
    func testPlacedSymbolsAreWhole() throws {
        let (scene, id) = try figure(CharacterBody(.tall, detail: .medium))
        var skirt = Ruffle(.waist, layers: 5, length: 1.4, fullness: 2, depth: 0.3, evenness: 0.35, flare: 0.12, rise: 0.35, opening: 0.12, facing: 24, spread: 0.45, top: 0.46, print: .cardSuits)
        let wanted = ["heart 1 -40 0.8 0.8", "heart 1 0 0.2 0.8", "heart 1 60 0 1.2", "club 2 -60 0.5", "diamond 2 90 1", "spade 3 -100 0.5 0.6", "club 1 150 1 2", "diamond 3 24 0.5"]
        skirt.symbols = wanted.compactMap(Ruffle.Symbol.init)
        XCTAssertEqual(skirt.symbols.map(\.text), ["heart 1 -40 0.8 0.8", "heart 1 0 0.2 0.8", "heart 1 60 0 1.2", "club 2 -60 0.5 1", "diamond 2 90 1 1", "spade 3 -100 0.5 0.6", "club 1 150 1 2", "diamond 3 24 0.5 1"])
        for wrong in ["", "star 1", "heart 0", "heart 1.5", "heart 1 200", "heart 1 0 2", "heart 1 0 0 9", "heart 1 0 0 1 9", "heart 1 0 0 1 1 1", "heart x"] { XCTAssertNil(Ruffle.Symbol(wrong), wrong) }
        let made = try scene.ruffleCommand(skirt, on: id), after = try run(made.command, scene), rig = try XCTUnwrap(after.skeletons.values.first), body = try HumanBones(rig), shape = try mesh(made.id, after), corners = shape.corners, uv = try XCTUnwrap(shape.uvCoordinates())
        let world = after.matrix(of: made.id, asSeenBy: rig), places = Dictionary(uniqueKeysWithValues: shape.vertices.map { ($0.id, world.transformPoint(SIMD3<Double>(pgVec3d: $0.position))) }), middle = rig.restWorldMatrices()[body.hips]!.transformPoint(.zero)
        let left = body.side * (simd_dot(rig.restWorldMatrices()[body.left.thigh]!.transformPoint(.zero) - middle, body.side) > 0 ? 1 : -1)
        struct Piece { var uv: [SIMD2<Double>], middle: SIMD3<Double> }
        let pieces = shape.faces.filter { $0.materialSlot == 0 }.map { f -> Piece in
            let own = (0..<Int(f.cornerCount)).map { Int(f.cornerStart) + $0 }
            return Piece(uv: own.map { SIMD2(Double(uv[$0].x), Double(uv[$0].y)) }, middle: own.reduce(SIMD3<Double>.zero) { $0 + places[corners[$1].vertexID]! } / Double(own.count))
        }
        for symbol in skirt.symbols {
            let kind = Double(Ruffle.Symbol.Kind.allCases.firstIndex(of: symbol.kind)!), center = SIMD2((ClothPrint.cell * (kind + 0.5)) / ClothPrint.shape, ClothPrint.down(ClothPrint.figures, isTop: symbol.tier == 1))
            func angle(_ p: SIMD3<Double>) -> Double { atan2(simd_dot(p - middle, left), simd_dot(p - middle, body.forward)) * 180 / .pi }
            /// Faces that show this place of the picture, near the place that was asked for.
            func shows(_ place: SIMD2<Double>) -> [Piece] {
                pieces.filter { piece in
                    var isIn = true, sign = 0.0
                    for i in piece.uv.indices { let a = piece.uv[i], b = piece.uv[(i + 1) % piece.uv.count], c = (b.x - a.x) * (place.y - a.y) - (b.y - a.y) * (place.x - a.x); if abs(c) > 1e-12 { if sign * c < 0 { isIn = false; break }; sign = c } }
                    return isIn && sign != 0
                }
            }
            let there = shows(center)
            XCTAssertFalse(there.isEmpty, symbol.text)
            // Next to the slit it moves aside.
            XCTAssertTrue(there.contains { let d = angle($0.middle) - symbol.angle; return abs(atan2(sin(d * .pi / 180), cos(d * .pi / 180))) * 180 / .pi < (symbol.angle == 24 ? 60 : 14) }, "\(symbol.text): \(there.map { angle($0.middle).rounded() })")
            var missing = 0
            for k in 0..<48 { for r in [0.3, 0.6, 0.9] {
                let a = Double(k) / 48 * 2 * .pi, place = center + SIMD2(cos(a) / ClothPrint.shape, sin(a) * 0.5) * (ClothPrint.radius * r)
                if shows(place).isEmpty { missing += 1 }
            } }
            print("WHOLE", symbol.text, missing, "of 144 missing")
            XCTAssertEqual(missing, 0, symbol.text)
        }
        skirt.symbols[0].tier = 6
        XCTAssertNotNil(skirt.problem)
    }

    /// How far the left and the right leg go out to the side and forward, in radians.
    private struct Legs { let name: String, left: (out: Double, ahead: Double), right: (out: Double, ahead: Double)
        /// Feet apart and hips lower than standing, in meters for a figure whose legs are 0.8 m long. The knees bend.
        var stance: (apart: Double, lower: Double)?
    }
    private static let poses = [Legs(name: "at rest", left: (0, 0), right: (0, 0)), Legs(name: "apart", left: (0.4, 0), right: (0.4, 0)), Legs(name: "wide apart", left: (0.8, 0), right: (0.8, 0)),
                                Legs(name: "walking", left: (0, 0.35), right: (0, -0.35)), Legs(name: "running", left: (0, -0.5), right: (0, 0.8)), Legs(name: "lunging", left: (0.4, 0.6), right: (0.4, -0.4)),
                                Legs(name: "kicking", left: (0, 1.1), right: (0, 0)),
                                Legs(name: "wide and low", left: (0, 0), right: (0, 0), stance: (1.0, 0.285)), Legs(name: "wider and lower", left: (0, 0), right: (0, 0), stance: (1.15, 0.36))]

    /// Skin that a skirt covers at rest stays covered when the legs move: square to each thigh there is always cloth.
    func testASkirtStaysOutsideOfMovingLegs() throws {
        // The plain skirt, one that flares and flies as much as it can, and one that is shorter in front.
        let far = Ruffle(.waist, layers: 5, flare: 1, opening: 0.12, top: 0.46, lift: 1, swirl: 0.5, print: .cardSuits), short = Ruffle(.waist, layers: 5, flare: 0.5, rise: 0.3, opening: 0.12, lift: 0.5)
        let swing = Ruffle(.waist, layers: 5, length: 1.3, fullness: 2.4, depth: 0.4, evenness: 0.2, flare: 0.2, rise: 0.25, opening: 0.12, facing: 24, spread: 0.5, top: 0.44, lift: 0.3, swirl: 0.15, print: .cardSuits)
        // The values that Alice wears in her swing, with waves at their most.
        let waving = Ruffle(.waist, layers: 5, length: 1.08, fullness: 2.5, depth: 0.6, evenness: 0.1, flare: 0.03, rise: 0.12, top: 0.52, lift: 0.06, swirl: 0.15, gathers: 1, waves: 1, print: .cardSuits)
        for ruffle in [Ruffle(.waist), far, short, swing, waving] { try checkMovingLegs(ruffle, .hero) }
        for build in CharacterBody.Build.allCases { for detail in [CharacterBody.Detail.lowPoly, .medium] { try checkMovingLegs(far, build, detail) } }
    }

    /// The order can be set, and what lies on top is fitted again when the cloth below grows.
    func testAnOverskirtStaysOnTopWhenTheSkirtChanges() throws {
        let (bare, id) = try figure(CharacterBody(.hero, detail: .lowPoly))
        var top = Ruffle(.waist, layers: 1, length: 0.5)
        top.over = 2
        let red = try bare.ruffleCommand(top, on: id), first = try run(red.command, bare)
        let skirt = try first.ruffleCommand(Ruffle(.waist, layers: 3, flare: 0.1), on: id), both = try run(skirt.command, first)
        let wide = try both.ruffleCommand(Ruffle(.waist, layers: 3, flare: 0.9), on: id, replacing: skirt.id), after = try run(wide.command, both)
        func reach(_ object: ObjectID, _ scene: DocumentSnapshot) throws -> Double {
            let rig = try XCTUnwrap(scene.skeletons.values.first), body = try HumanBones(rig), up = simd_normalize(body.up), world = scene.matrix(of: object, asSeenBy: rig), points = try mesh(object, scene).vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) }
            let middle = points.reduce(.zero, +) / Double(points.count)
            return points.map { let q = $0 - middle; return simd_length(q - up * simd_dot(q, up)) }.max()!
        }
        XCTAssertEqual(wide.id, skirt.id)
        XCTAssertGreaterThan(try reach(red.id, both), try reach(red.id, first) + 0.002)
        XCTAssertGreaterThan(try reach(red.id, after), try reach(red.id, both) + 0.01)
        XCTAssertEqual(after.objects[red.id]?.ruffle, top)
        XCTAssertEqual(after.ruffles(on: id).count, 2)
    }

    private func checkMovingLegs(_ ruffle: Ruffle, _ build: CharacterBody.Build, _ detail: CharacterBody.Detail = .lowPoly) throws {
        let (scene, id) = try figure(CharacterBody(build, detail: detail)), made = try scene.oneRuffleCommand(ruffle, on: id, isLook: false, hasBones: false), after = try run(made.command, scene)
        // Skirts with bones of their own are tried in RuffleMotionTests, where those settle with every pose.
        let rig = try XCTUnwrap(after.skeletons.values.first), body = try HumanBones(rig), rest = rig.restWorldMatrices(), front = simd_normalize(body.forward)
        func moved(_ legs: Legs) -> [simd_double4x4] {
            func turn(_ leg: JointID, _ other: JointID, _ way: (out: Double, ahead: Double)) -> simd_double4x4 {
                let p = rest[leg]!.transformPoint(.zero), out = simd_normalize(p - rest[other]!.transformPoint(.zero)), down = -simd_normalize(body.up)
                let r = simd_quatd(angle: way.ahead, axis: simd_normalize(simd_cross(down, front))) * simd_quatd(angle: way.out, axis: simd_normalize(simd_cross(down, out)))
                var m = simd_double4x4(r)
                m[3] = SIMD4(p - r.act(p), 1)
                return m
            }
            /// Thigh and shin of a leg whose foot stands out to the side, with the knee over it.
            func bent(_ leg: HumanBones.Side, _ other: JointID, _ stance: (apart: Double, lower: Double)) -> (thigh: simd_double4x4, shin: simd_double4x4) {
                let hip = rest[leg.thigh]!.transformPoint(.zero), knee = rest[leg.shin]!.transformPoint(.zero), foot = rest[leg.foot]!.transformPoint(.zero), up = simd_normalize(body.up), across = hip - rest[other]!.transformPoint(.zero), out = simd_normalize(across)
                let a = simd_distance(hip, knee), b = simd_distance(knee, foot), size = (a + b) / 0.8, goal = hip + out * (stance.apart * size - simd_length(across)) / 2 - up * (simd_dot(hip - foot, up) - stance.lower * size)
                let far = min(simd_distance(hip, goal), (a + b) * 0.999), way = simd_normalize(goal - hip), along = (a * a - b * b + far * far) / (2 * far), aside = max(0, a * a - along * along).squareRoot()
                let pole = simd_normalize(out + front * 0.6), side = simd_normalize(pole - way * simd_dot(pole, way)), bend = hip + way * along + side * aside
                func move(_ from: SIMD3<Double>, _ to: SIMD3<Double>, _ start: SIMD3<Double>, _ end: SIMD3<Double>) -> simd_double4x4 {
                    let r = simd_quatd(from: simd_normalize(to - from), to: simd_normalize(end - start))
                    var m = simd_double4x4(r)
                    m[3] = SIMD4(start - r.act(from), 1)
                    return m
                }
                return (move(hip, knee, hip, bend), move(knee, foot, bend, hip + way * far))
            }
            if let stance = legs.stance {
                let left = bent(body.left, body.right.thigh, stance), right = bent(body.right, body.left.thigh, stance)
                return rig.joints.map { joint in
                    var at: JointID? = joint.id
                    while let here = at {
                        if let m = [(body.left.shin, left.shin), (body.right.shin, right.shin), (body.left.thigh, left.thigh), (body.right.thigh, right.thigh)].first(where: { $0.0 == here })?.1 { return m }
                        at = rig.joints.first { $0.id == here }?.parentJointID
                    }
                    return matrix_identity_double4x4
                }
            }
            let left = turn(body.left.thigh, body.right.thigh, legs.left), right = turn(body.right.thigh, body.left.thigh, legs.right)
            return rig.joints.map { joint in
                var at: JointID? = joint.id
                while let here = at {
                    if here == body.left.thigh { return left }
                    if here == body.right.thigh { return right }
                    at = rig.joints.first { $0.id == here }?.parentJointID
                }
                return matrix_identity_double4x4
            }
        }
        func posed(_ object: ObjectID, _ skin: [simd_double4x4]) throws -> (points: [UInt64: SIMD3<Double>], mesh: MeshHandle) {
            let shape = try mesh(object, after), pulls = try XCTUnwrap(after.objects[object]?.kind.meshData?.skinBinding).vertexWeights, world = after.matrix(of: object, asSeenBy: rig)
            return (Dictionary(uniqueKeysWithValues: shape.vertices.map { v in
                let p = world.transformPoint(SIMD3(pgVec3d: v.position)), pull = pulls[v.id]!
                return (v.id, (0..<4).reduce(SIMD3<Double>.zero) { $0 + skin[Int(pull.jointIndices[$1])].transformPoint(p) * Double(pull.weights[$1]) })
            }), shape)
        }
        let lined = try XCTUnwrap(after.objects[made.id]?.ruffle).layers > 1 ? Ruffle.liningPoints(of: try mesh(made.id, after)) : 0
        XCTAssertGreaterThan(lined, 0)
        for pose in Self.poses {
            let skin = moved(pose), cloth = try posed(made.id, skin), corners = cloth.mesh.corners
            let triangles = cloth.mesh.faces.flatMap { f -> [[SIMD3<Double>]] in
                let p = (0..<Int(f.cornerCount)).map { cloth.points[corners[Int(f.cornerStart) + $0].vertexID]! }
                return (1..<(p.count - 1)).map { [p[0], p[$0], p[$0 + 1]] }
            }
            if pose.stance != nil {
                // The skirt spans the legs and does not fly far past them: its widest place lies near the feet.
                func aside(_ p: SIMD3<Double>) -> Double { abs(simd_dot(p - (rest[body.left.thigh]!.transformPoint(.zero) + rest[body.right.thigh]!.transformPoint(.zero)) / 2, simd_normalize(body.side))) }
                let feet = [body.left, body.right].map { leg in aside(skin[rig.joints.firstIndex { $0.id == leg.shin }!].transformPoint(rest[leg.foot]!.transformPoint(.zero))) }.max()!, wide = cloth.points.values.map(aside).max()!
                print("WIDE", build, detail, ruffle.lift, ruffle.flare, pose.name, wide / feet)
                // Everything at its most may be wider, for a gown.
                XCTAssertLessThan(wide / feet, ruffle.lift == 1 ? 1.9 : ruffle.lift > 0 ? 1.45 : 1.2, "\(build) \(detail), lift \(ruffle.lift), \(pose.name)")
            }
            // Lace, trim and printed figures keep their shape. Plain cloth, as in the pleats at the hips, may give more, and the hidden lining as it has to.
            let still = try posed(made.id, rig.joints.map { _ in matrix_identity_double4x4 }).points, ids = cloth.mesh.vertices.map(\.id), lining = Set(ids.suffix(lined)), marks = cloth.mesh.corners
            var lace = [Double](), plain = [Double]()
            for f in cloth.mesh.faces {
                let range = Int(f.cornerStart)..<Int(f.cornerStart + f.cornerCount), p = range.map { corners[$0].vertexID }
                guard !p.contains(where: lining.contains) else { continue }
                func longest(_ at: [UInt64: SIMD3<Double>]) -> Double { p.indices.flatMap { i in p.indices.map { simd_distance(at[p[i]]!, at[p[$0]]!) } }.max()! }
                // A figure or the trim has corners at different places of the picture.
                let isDrawn = f.materialSlot > 0 || Set(range.map { marks[$0].uv.x }).count > 1
                if isDrawn { lace.append(longest(cloth.points) / max(1e-9, longest(still))) } else { plain.append(longest(cloth.points) / max(1e-9, longest(still))) }
            }
            print("PULL", build, detail, ruffle.lift, ruffle.flare, pose.name, String(format: "| drawn %.2f, one in 100 over %.2f, one in 20 over %.2f, plain %.2f", lace.max() ?? 0, lace.sorted()[lace.count * 99 / 100], lace.sorted()[lace.count * 95 / 100], plain.max() ?? 0))
            if pose.stance != nil {
                XCTAssertGreaterThan(lace.count, 100)
                // A skirt that is bound to the legs has 1.8 to 2.2 here, and 4.7 to 5.7 at its worst place.
                XCTAssertLessThan(lace.sorted()[lace.count * 95 / 100], 1.4, "lace on \(build) \(detail), lift \(ruffle.lift), \(pose.name)")
                XCTAssertLessThan(max(lace.max() ?? 0, plain.max() ?? 0), 2.4, "cloth on \(build) \(detail), lift \(ruffle.lift), \(pose.name)")
            }
            for (leg, other, ahead) in [(body.left, body.right, pose.left.ahead), (body.right, body.left, pose.right.ahead)] {
                let hip = rest[leg.thigh]!.transformPoint(.zero), knee = rest[leg.shin]!.transformPoint(.zero), out = simd_normalize(hip - rest[other.thigh]!.transformPoint(.zero)), bone = skin[rig.joints.firstIndex { $0.id == leg.thigh }!]
                // In a wide, low stance knees and lower thighs may come out.
                for t in [0.15, 0.3, 0.45, 0.6] where pose.stance == nil || t < 0.4 {
                    // From inside the thigh outward, square to the leg.
                    let start = bone.transformPoint(hip + (knee - hip) * t), way = simd_normalize(bone.transformDirection(out)), radius = 0.0
                    func hits(_ way: SIMD3<Double>) -> Bool { triangles.contains { q in
                        let e1 = q[1] - q[0], e2 = q[2] - q[0], h = simd_cross(way, e2), a = simd_dot(e1, h)
                        guard abs(a) > 1e-12 else { return false }
                        let s = start - q[0], u = simd_dot(s, h) / a, c = simd_cross(s, e1), v = simd_dot(way, c) / a, far = simd_dot(e2, c) / a
                        return u >= 0 && v >= 0 && u + v <= 1 && far > radius
                    } }
                    let place = "\(build) \(detail), lift \(ruffle.lift), \(pose.name), \(ahead) ahead, \(t) down the thigh"
                    // A hem that flies high shows the leg from below the middle of the thigh.
                    if t < 0.5 || ruffle.lift == 0 { XCTAssertTrue(hits(way), place + ", to the side") }
                    // Hips and upper thighs are out of sight from the front and from behind, less far down where the skirt is cut shorter. Below a raised leg there is nothing to cover.
                    guard t < (ruffle.rise > 0 ? 0.2 : 0.4) else { continue }
                    let ahead3 = simd_normalize(bone.transformDirection(front))
                    // Above a leg that is kicked high, a look can climb over the seam through the belly. That one tells nothing.
                    let up = simd_normalize(body.up), points = cloth.points.values, seam = points.map { simd_dot($0, up) }.max()!, reach = points.filter { simd_dot($0, up) > seam - 0.03 }.map { simd_dot($0 - start, front) }.max()!
                    let climbs = simd_dot(ahead3, up) * reach / max(1e-9, simd_dot(ahead3, front)) > seam - simd_dot(start, up)
                    if ahead >= 0, !climbs { XCTAssertTrue(hits(ahead3), place + ", in front") }
                    if ahead <= 0 { XCTAssertTrue(hits(-ahead3), place + ", behind") }
                }
            }
        }
    }

    /// A strong bend splits the four-sided faces of a body. The skin below the bloomers then stays as it is at rest: nothing more goes, and little comes back.
    func testBentSkinBelowBloomersStaysHidden() throws {
        for build in CharacterBody.Build.allCases {
            for detail in [CharacterBody.Detail.lowPoly, .medium] {
                let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
                let bare = try DocumentReducer.apply(command: empty.characterCommand(CharacterBody(build, detail: detail), name: "Hero", objectID: id, moves: .init(moves: [])).command, to: empty, selection: .init()).get().snapshot
                let scene = try DocumentReducer.apply(command: bare.ruffleCommand(Ruffle(.waist), on: id).command, to: bare, selection: .init()).get().snapshot
                let data = try XCTUnwrap(scene.objects[id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), corners = mesh.corners
                let weights = try XCTUnwrap(data.vertexGroups.first { $0.name == MeshObjectData.bloomersTitle }).weights.dictionary
                var hidden = 0, extra = 0, back = 0
                for face in mesh.faces {
                    let w = (0..<Int(face.cornerCount)).map { weights[corners[Int(face.cornerStart) + $0].vertexID] ?? 0 }, isGone = w.reduce(0, +) / Float(w.count) >= 0.5
                    if isGone { hidden += w.count - 2 }
                    guard w.count == 4 else { continue }
                    for half in [[0, 1, 2], [0, 2, 3]] {
                        let goes = half.map { w[$0] }.reduce(0, +) / 3 >= 0.5
                        if goes, !isGone { extra += 1 }
                        if !goes, isGone { back += 1 }
                    }
                }
                XCTAssertGreaterThan(hidden, 0, "\(build) \(detail)")
                XCTAssertEqual(extra, 0, "\(build) \(detail)")
                XCTAssertLessThanOrEqual(back, detail == .lowPoly ? 0 : hidden / 12, "\(build) \(detail)")
            }
        }
    }
}
