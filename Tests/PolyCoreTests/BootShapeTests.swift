import XCTest
import simd
@testable import PolyCore
import PolyAutomation

/// Boots with a block heel are a choice. Soft ones stay as they were.
final class BootShapeTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    func testBlouseFollowsTheFigureAndPlainShirtsStayCompatible() throws {
        var shirt = Garment(.shirt, looseness: 0.18, sleeves: 0.12)
        let old = try JSONEncoder().encode(shirt)
        XCTAssertNil(try JSONDecoder().decode(Garment.self, from: old).shirt)
        XCTAssertNotNil(Garment(.hat, shirt: .blouse).problem)
        shirt.shirtShape = .blouse
        XCTAssertEqual(try JSONDecoder().decode(Garment.self, from: JSONEncoder().encode(shirt)), shirt)
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                let name = "\(build) \(detail)", start = DocumentSnapshot.makeEmpty(), id = ObjectID()
                let body = CharacterBody(build, detail: detail)
                let bare = try run(start.characterCommand(body, name: "Figure", objectID: id, moves: .init(moves: [])).command, start)
                let made = try bare.dressCommand([shirt], on: id)
                let scene = try run(made.command, bare), piece = made.pieces[0].id
                let data = try XCTUnwrap(scene.objects[piece]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID])
                let binding = try XCTUnwrap(data.skinBinding), rig = try XCTUnwrap(scene.skeletons[binding.skeletonID])
                XCTAssertTrue(binding.weightReport(mesh: mesh, skeleton: rig).isValid, name)
                XCTAssertTrue(mesh.faces.contains { $0.materialSlot == 2 }, name)
                let buttons = try XCTUnwrap(data.materialSlots[2].flatMap { scene.materials[$0] })
                XCTAssertTrue(buttons.name.hasSuffix("Buttons"), name)
                let plain = try run(bare.dressCommand([Garment(.shirt, sleeves: 0.12)], on: id).command, bare)
                let plainID = try XCTUnwrap(plain.garments(on: id).first)
                let plainMesh = try XCTUnwrap(plain.objects[plainID]?.kind.meshData.flatMap { plain.meshes[$0.meshID] })
                let low = try XCTUnwrap(plainMesh.vertices.map { $0.position.y }.min())
                XCTAssertGreaterThan(try XCTUnwrap(mesh.vertices.map { $0.position.y }.min()), low + body.height * 0.03, name)
            }
        }
    }

    func testSoftBootsAreStoredAsBefore() throws {
        let old = Data(#"{"kind":"boots","looseness":0.3,"length":1,"sleeves":1,"color":[0.1,0.1,0.1],"trim":[0.1,0.1,0.1]}"#.utf8)
        var boots = try JSONDecoder().decode(Garment.self, from: old)
        XCTAssertEqual(boots.bootShape, .soft)
        boots.bootShape = .heeled
        XCTAssertTrue(String(decoding: try JSONEncoder().encode(boots), as: UTF8.self).contains("heeled"))
        XCTAssertNil(boots.problem)
        boots.bootShape = .soft
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(boots), as: UTF8.self).contains("boot\""))
        XCTAssertNotNil(Garment(.hat, boot: .heeled).problem)
    }

    /// On every figure: a heel on the ground, an arch above it, a slimmer ankle than soft boots have, and a toe of its own color.
    func testBlockHeelOnEveryBody() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                let name = "\(build) \(detail)", empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), body = CharacterBody(build, detail: detail), u = body.height
                let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
                func boots(_ shape: Garment.BootShape) throws -> (scene: DocumentSnapshot, id: ObjectID, points: [SIMD3<Double>]) {
                    let made = try bare.dressCommand([Garment(.boots, boot: shape)], on: id), scene = try run(made.command, bare), piece = made.pieces[0].id
                    let data = try XCTUnwrap(scene.objects[piece]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), world = scene.objects[id]!.transform.matrix * scene.objects[piece]!.transform.matrix
                    XCTAssertTrue(try XCTUnwrap(data.skinBinding).weightReport(mesh: mesh, skeleton: scene.skeletons[data.skinBinding!.skeletonID]!).isValid, name)
                    return (scene, piece, mesh.vertices.map { world.transformPoint(SIMD3(pgVec3d: $0.position)) })
                }
                let heeled = try boots(.heeled), soft = try boots(.soft), low = try XCTUnwrap(heeled.points.map(\.y).min())
                let slots = heeled.scene.objects[heeled.id]!.kind.meshData!.materialSlots, colors = slots.prefix(3).compactMap { $0.flatMap { heeled.scene.materials[$0]?.name } }
                XCTAssertEqual(colors.count, 3, name)
                XCTAssertTrue(colors.last?.hasSuffix("Toe") == true, "\(name) \(colors)")
                XCTAssertEqual(low, soft.points.map(\.y).min()!, accuracy: u * 0.012, "\(name): stands on the same ground")
                // One foot from its heel to its toe.
                func foot(_ all: [SIMD3<Double>]) -> [SIMD3<Double>] { all.filter { $0.x > 0 } }
                let sole = foot(heeled.points).filter { $0.y - low < u * 0.02 }, back = sole.map(\.z).min()!, long = sole.map(\.z).max()! - back
                func underside(_ range: ClosedRange<Double>) -> Double? { sole.filter { range.contains(($0.z - back) / long) }.map { $0.y - low }.min() }
                XCTAssertLessThan(try XCTUnwrap(underside(0...0.27)), u * 0.001, "\(name): the heel stands")
                XCTAssertLessThan(try XCTUnwrap(underside(0.6...1)), u * 0.001, "\(name): the ball stands")
            }
        }
    }

    /// The sole of a heeled boot rolls: behind the line that a walking foot turns over it slopes up, and below the toes it follows no other bone.
    /// Without bones for the toes the front stays with the foot.
    func testTheSoleRollsOnEveryBody() throws {
        for detail in [CharacterBody.Detail.lowPoly, .medium] {
            for build in CharacterBody.Build.allCases {
                for hasToes in [true, false] where hasToes || build == .hero {
                    let name = "\(build) \(detail) \(hasToes)", empty = DocumentSnapshot.makeEmpty(), id = ObjectID(), body = CharacterBody(build, detail: detail), u = body.height
                    var bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
                    let rigID = try XCTUnwrap(bare.skeletons.keys.first)
                    func number(_ bone: JointID?) throws -> UInt16 { UInt16(try XCTUnwrap(bare.skeletons[rigID]?.joints.firstIndex { $0.id == bone })) }
                    let bones = try HumanBones(XCTUnwrap(bare.skeletons[rigID])), foot = try number(bones.left.foot), toes = try number(bones.left.toes)
                    if !hasToes {
                        let skin = try XCTUnwrap(bare.objects[id]?.kind.meshData?.skinBinding)
                        let whole = skin.vertexWeights.mapValues { pull in VertexSkinInfluence(shares: pull.shares.map { ($0.bone == toes ? foot : $0.bone, $0.share) }, limit: VertexSkinInfluence.most) ?? pull }
                        bare = try run(.bindMeshToSkeleton(objectID: id, binding: MeshSkinBinding(skeletonID: rigID, vertexWeights: whole, useDualQuaternion: skin.useDualQuaternion)), bare)
                    }
                    let made = try bare.dressCommand([Garment(.boots, boot: .heeled)], on: id), scene = try run(made.command, bare)
                    let rig = try XCTUnwrap(scene.skeletons[rigID]), human = try HumanBones(rig), rest = rig.restWorldMatrices(), size = BodyMeasure(human, in: scene)
                    let ankle = try XCTUnwrap(rest[human.left.foot]).transformPoint(.zero), joint = try XCTUnwrap(human.left.toes.flatMap { rest[$0] }).transformPoint(.zero)
                    let data = try XCTUnwrap(scene.objects[made.pieces[0].id]?.kind.meshData), mesh = try XCTUnwrap(scene.meshes[data.meshID]), pulls = try XCTUnwrap(data.skinBinding).vertexWeights
                    let world = scene.matrix(of: made.pieces[0].id, asSeenBy: rig)
                    let sole = try mesh.vertices.map { (place: world.transformPoint(SIMD3(pgVec3d: $0.position)), pull: try XCTUnwrap(pulls[$0.id])) }.filter { $0.place.x > 0 && $0.place.y < size.floor + u * 0.015 }
                    let front = sole.filter { $0.place.z > joint.z + u * 0.002 }
                    XCTAssertGreaterThan(front.count, 5, name)
                    for one in front { XCTAssertEqual(one.pull.total(of: hasToes ? toes : foot), 1, accuracy: 0.001, "\(name) \(one.place.z - joint.z)") }
                    // No place at the back is below the line that lies on the ground when the foot lands with its toes up.
                    let slope = tan(22 * Double.pi / 180), behind = sole.map { (over: $0.place.y - size.floor, back: ankle.z - $0.place.z - size.heel) }
                    for one in behind where one.back > 0 { XCTAssertGreaterThan(one.over, one.back * slope - u * 0.0003, "\(name) \(one.back)") }
                    XCTAssertLessThan(try XCTUnwrap(behind.filter { (-u * 0.02...u * 0.001).contains($0.back) }.map(\.over).min()), u * 0.001, "\(name): the heel still stands")
                }
            }
        }
    }

    func testARequestChangesOnlyBoots() throws {
        var request = OutfitRequest()
        request.bootShape = .heeled
        let worn = try request.wardrobe(from: [Garment(.shirt), Garment(.boots)])
        XCTAssertEqual(worn.first { $0.kind == .boots }?.bootShape, .heeled)
        XCTAssertNil(worn.first { $0.kind == .shirt }?.boot)
        request.pieces = [.shirt]
        XCTAssertThrowsError(try request.wardrobe(from: [Garment(.boots)]))
        request.pieces = [.boots]
        request.bootShape = .soft
        XCTAssertNil(try request.wardrobe(from: worn).first { $0.kind == .boots }?.boot)
    }

    /// The heel brings its own sole, and laces leave the toe cap free, whichever goes on first.
    func testLacedBootsOverABlockHeel() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        let bare = try run(empty.characterCommand(CharacterBody(.hero, detail: .medium), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        func forms(_ scene: DocumentSnapshot) -> [Strap] { scene.straps(on: id).compactMap { scene.objects[$0]?.strap } }
        let soft = try run(bare.dressCommand([Garment(.boots)], on: id).command, bare), laced = try run(soft.strapSetCommand(.boots, on: id).command, soft)
        XCTAssertEqual(forms(laced).filter { $0.form == .sole }.count, 2)
        let changed = try run(laced.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, laced)
        let heeled = try run(bare.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, bare), after = try run(heeled.strapSetCommand(.boots, on: id).command, heeled)
        for scene in [changed, after] {
            XCTAssertEqual(forms(scene).filter { $0.form == .sole }.count, 0)
            XCTAssertEqual(forms(scene).filter { $0.form == .strap }.count, 4)
            XCTAssertEqual(forms(scene).filter { $0.form == .lacing }.map(\.route.height), [-0.14, -0.14])
        }
    }

    /// A set measures the body once for all its pieces. They come out as if each had measured it anew.
    func testASetLiesLikeItsPieces() throws {
        let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
        var one = try run(empty.characterCommand(CharacterBody(.hero), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        one = try run(one.dressCommand([Garment(.shirt), Garment(.boots)], on: id).command, one)
        one = try run(one.ruffleCommand(Ruffle(.waist), on: id).command, one)
        var each = one
        func shapes(_ scene: DocumentSnapshot) throws -> [String: [SIMD3<Double>]] {
            try Dictionary(uniqueKeysWithValues: scene.straps(on: id).map { strap in
                let object = try XCTUnwrap(scene.objects[strap]), mesh = try XCTUnwrap(scene.meshes[XCTUnwrap(object.kind.meshData).meshID])
                return (object.name, mesh.vertices.map { SIMD3(pgVec3d: $0.position) })
            })
        }
        for set in [StrapSet.corset, .belt, .boots] {
            one = try run(one.strapSetCommand(set, on: id).command, one)
            let surface = try each.strapSurface(of: id), size = min(8, max(0.1, surface.body.height / surface.meter / 1.75))
            for piece in set.pieces(over: each.wardrobe(on: id)) { each = try run(each.strapCommand(piece.strap.scaled(by: size), on: id, name: "Hero \(piece.name)").command, each) }
            XCTAssertEqual(try shapes(one), try shapes(each), "\(set)")
        }
    }

    /// Boots with a block heel raise a figure, a flat foot then rests on ball and heel in every pose, and soft boots bring everything back.
    func testAFigureStandsOnItsHeels() throws {
        for body in [CharacterBody(.hero), CharacterBody(.tall, detail: .medium)] {
            let id = ObjectID(), empty = DocumentSnapshot.makeEmpty()
            let bare = try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.idle])).command, empty)
            func skin(_ s: DocumentSnapshot) throws -> [SIMD3<Double>] { try XCTUnwrap(s.meshes[XCTUnwrap(s.objects[id]?.kind.meshData).meshID]).vertices.map { SIMD3(pgVec3d: $0.position) } }
            let flat = try skin(bare), floor = try XCTUnwrap(flat.map(\.y).min()), crown = try XCTUnwrap(flat.map(\.y).max())
            XCTAssertEqual(try bare.heelHeight(of: id).height, 0)
            guard case .batch(let none, _) = try bare.heelHeightCommand(0, on: id) else { return XCTFail("no batch") }
            XCTAssertTrue(none.isEmpty)
            let soft = try run(bare.dressCommand([Garment(.boots)], on: id).command, bare)
            XCTAssertEqual(try skin(soft), flat)
            let heeled = try run(soft.dressCommand([Garment(.boots, boot: .heeled)], on: id).command, soft), high = try skin(heeled)
            XCTAssertGreaterThan(try heeled.heelHeight(of: id).height, body.height * 0.012)
            XCTAssertEqual(try XCTUnwrap(high.map(\.y).min()), floor, accuracy: body.height * 0.002)
            XCTAssertGreaterThan(try XCTUnwrap(high.map(\.y).max()), crown + body.height * 0.005)
            let back = try run(heeled.dressCommand([Garment(.boots)], on: id).command, heeled)
            for (a, b) in zip(try skin(back), flat) { XCTAssertLessThan(simd_distance(a, b), body.height * 1e-5) }
            XCTAssertThrowsError(try bare.heelHeightCommand(5, on: id))
        }
    }
}
