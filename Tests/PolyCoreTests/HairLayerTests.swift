import XCTest
import simd
@_spi(Automation) @testable import PolyCore
@testable import PolyAutomation

final class HairLayerTests: XCTestCase {
    private func run(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }

    private func hero(_ body: CharacterBody = CharacterBody(.hero)) throws -> (scene: DocumentSnapshot, id: ObjectID) {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        return (try run(empty.characterCommand(body, name: "Hero", objectID: id, moves: .init(moves: [.idle])).command, empty), id)
    }

    private func material(_ name: String, _ scene: DocumentSnapshot) throws -> MaterialResource { try XCTUnwrap(scene.materials.values.first { $0.name == name }, name) }

    func testEveryDrawnStyleIsSoundOnSimpleDetailedAndAnimeHeads() throws {
        var anime = CharacterBody(.realistic, detail: .medium)
        anime.face = FaceShape(.anime)
        for body in [CharacterBody(.hero), CharacterBody(.realistic, detail: .medium), anime] {
            let (start, id) = try hero(body)
            for cut in LayeredCut.allCases {
                let made = try start.drawnHairCommand(cut, on: id), scene = try run(made.command, start), data = try XCTUnwrap(scene.objects[made.objectID]?.kind.meshData)
                let mesh = try XCTUnwrap(scene.meshes[data.meshID])
                XCTAssertTrue(mesh.validate().isValid, "\(cut)")
                XCTAssertGreaterThan(made.triangles, 2_000, "\(cut)")
                XCTAssertLessThan(made.triangles, 20_000, "\(cut)")
                XCTAssertEqual(scene.objects[made.objectID]?.hair?.drawn, cut)
                // Every face has a material.
                for slot in Set(mesh.faces.map(\.materialSlot)) { XCTAssertNotNil(data.materialSlots.indices.contains(Int(slot)) ? data.materialSlots[Int(slot)] : nil, "\(cut) slot \(slot)") }
                XCTAssertEqual(data.skinBinding?.vertexWeights.count, mesh.vertexCount)
            }
        }
    }

    func testAFringeForLowerEyesEndsAboveTheEyesOfThisHead() throws {
        var anime = CharacterBody(.realistic, detail: .medium)
        anime.face = FaceShape(.anime)
        let (start, id) = try hero(anime), head = try start.hairHead(of: id)
        XCTAssertEqual(head.eyes.count, 2)
        for eye in head.eyes { XCTAssertTrue(eye.high.y > eye.low.y && eye.high.x > eye.low.x && eye.low.x * eye.high.x > 0, "\(eye)") }
        // The fringe hangs lower than it should, as one that was made for another head.
        var style = try start.drawnStyle(.twinBraids, on: id)
        XCTAssertEqual(style.overEyes, HairStyle.usualOverEyes)
        for i in style.layers!.indices where style.layers![i].name.contains("Fringe") {
            style.layers![i].guides = style.layers![i].guides.map { guide in guide.enumerated().map { $1 - [0, 0.18 * pow(Double($0) / Double(guide.count - 1), 2), 0] } }
        }
        /// How many places in the opening of both eyes hair covers, seen from the front.
        func covered(_ over: Double) throws -> Int {
            style.overEyes = over
            let mesh = try style.make(on: head).mesh, index = try mesh.makeSurfaceIndex().get(), way = simd_normalize(head.place.transformDirection([0, 0, -1]))
            XCTAssertTrue(mesh.validate().isValid)
            return head.eyes.reduce(0) { sum, eye in
                sum + (0..<64).filter { k in
                    let at = eye.low + (eye.high - eye.low) * SIMD2((Double(k % 8) + 0.5) / 8, (Double(k / 8) + 0.5) / 8)
                    return index.raycast(origin: head.place.transformPoint([at.x, at.y, 3]), direction: way).map { head.place.inverse.transformPoint($0.point).z > 0.1 } ?? false
                }.count
            }
        }
        let free = try covered(0), some = try covered(0.5), all = try covered(1)
        XCTAssertGreaterThan(all, 40)
        XCTAssertLessThan(free, 6)
        XCTAssertLessThan(some, all)
        XCTAssertGreaterThanOrEqual(some, free)
        style.overEyes = 1.2
        XCTAssertNotNil(style.problem)
        XCTAssertThrowsError(try HairStyle(.bob).covering(0.5))
        style.overEyes = 0.25
        XCTAssertEqual(try JSONDecoder().decode(HairStyle.self, from: JSONEncoder().encode(style)).overEyes, 0.25)
    }

    func testCrownBowIsAPinnedEditableLayer() throws {
        let (scene, id) = try hero(CharacterBody(.realistic, detail: .medium, face: FaceShape.Preset.resolute.face))
        let head = try scene.hairHead(of: id), style = try scene.drawnStyle(.ribbonBraids, on: id)
        XCTAssertEqual(try JSONDecoder().decode(HairStyle.self, from: JSONEncoder().encode(style)), style)
        XCTAssertFalse(LayeredCut.twinBraids.layers(on: head).contains { $0.kind == .bow })
        var bow = try XCTUnwrap(style.layers?.first(where: { $0.kind == .bow }))
        XCTAssertEqual(Set(bow.settings.map(\.key)), ["length", "width", "thickness", "twist", "fold"])
        func points(_ layer: HairLayer) -> [SIMD3<Double>] {
            var growth = HairLayerGrowth(head)
            growth.grow(layer)
            XCTAssertTrue(growth.mesh.slots.allSatisfy { $0 == HairLayerMesh.ribbon })
            XCTAssertTrue(growth.mesh.places.allSatisfy { $0.share == 0 })
            XCTAssertTrue(growth.mesh.normals.joined().allSatisfy(\.isFinite))
            return growth.mesh.points
        }
        let a = points(bow)
        XCTAssertFalse(a.isEmpty)
        XCTAssertGreaterThan(bow.fold, 0)
        XCTAssertTrue(style.layers?.contains { $0.name == "Temple Curls" && !$0.isMirrored } == true)
        var straight = bow
        straight.fold = 0
        let old = try JSONEncoder().encode(straight)
        XCTAssertFalse(String(decoding: old, as: UTF8.self).contains("bowFold"))
        let recovered = try JSONDecoder().decode(HairLayer.self, from: old)
        XCTAssertEqual(recovered.fold, 0)
        XCTAssertEqual(points(recovered), points(straight))
        XCTAssertEqual(points(recovered).count, a.count)
        XCTAssertNotEqual(points(recovered), a)
        bow.fold = 1
        XCTAssertTrue(points(bow).allSatisfy(\.isFinite))
        bow.twist += 0.2
        XCTAssertNotEqual(a, points(bow))
        bow.guides = [[[0, 0.5, 0], [0, 0.8, 0]]]
        XCTAssertTrue(points(bow).allSatisfy(\.isFinite))
    }

    func testRoundBraidsTakeMoreTrianglesAndPlainOnesFewer() throws {
        let (start, id) = try hero(), head = try start.hairHead(of: id)
        var braid = try XCTUnwrap(LayeredCut.twinBraids.layers(on: head).last)
        XCTAssertEqual(braid.kind, .braid)
        func faces(_ roundness: Double) -> Int { braid.roundness = roundness; var growth = HairLayerGrowth(head); growth.grow(braid, number: 0); return growth.mesh.faces.count }
        let light = faces(0), usual = faces(0.5), round = faces(1)
        XCTAssertLessThan(light, usual)
        XCTAssertLessThan(usual, round)
        XCTAssertEqual(try JSONDecoder().decode(HairLayer.self, from: JSONEncoder().encode(braid)).roundness, 1)
    }

    func testFineLinesOnABraidAddNoTrianglesAndMoveOnlyThePicture() throws {
        let (scene, id) = try hero(), head = try scene.hairHead(of: id)
        var braid = HairLayer("Braid", kind: .braid, guides: [[[0.3, -0.1, -0.2], [0.35, -0.6, 0.1], [0.35, -1.3, 0.5]]])
        func grown(_ lines: Int) -> HairLayerMesh { braid.lines = lines; var growth = HairLayerGrowth(head); growth.grow(braid, number: 0); return growth.mesh }
        let plain = grown(1), fine = grown(3)
        XCTAssertEqual(plain.points, fine.points)
        XCTAssertEqual(plain.faces.count, fine.faces.count)
        XCTAssertEqual(try JSONDecoder().decode(HairLayer.self, from: JSONEncoder().encode(braid)).lines, 3)
        braid.lines = 9
        XCTAssertNotNil(braid.problem)
    }

    func testAGuideBendsUnderThePointerAndItsNeighborsFollow() throws {
        let (scene, id) = try hero(), head = try scene.hairHead(of: id)
        var side = HairLayer("Side", guides: [[[0.45, 0.4, 0.1], [0.55, 0.1, 0.1], [0.58, -0.2, 0.1], [0.58, -0.5, 0.1], [0.58, -0.8, 0.1]]])
        side.isMirrored = true
        let other = HairLayer("Other", guides: [[[0, 0.5, 0], [0, 0.6, 0.4], [0, 0.2, 0.7]]])
        func look(_ x: Double, _ y: Double) throws -> HairGuideDrag.Ray { try XCTUnwrap(.init(origin: [x, y, 5], direction: [0, 0, -1])) }
        func handle(_ x: Double, _ y: Double) throws -> HairGuideDrag.Handle? { try HairGuideDrag.handle(under: look(x, y), beside: look(x + 0.05, y), in: [other, side], chosen: side.id) }
        // The mirrored side has points of its own, and empty space has none.
        XCTAssertEqual(try handle(0.59, -0.21), .init(layer: side.id, guide: 0, point: 2))
        XCTAssertEqual(try handle(-0.59, -0.21), .init(layer: side.id, guide: 0, point: 2, isFlipped: true))
        XCTAssertEqual(try handle(0.01, 0.2)?.layer, other.id)
        XCTAssertNil(try handle(1.2, 0))
        for (x, sign) in [(0.59, 1.0), (-0.59, -1.0)] {
            let held = try XCTUnwrap(HairGuideDrag(XCTUnwrap(handle(x, -0.21)), in: [other, side], on: head, ray: look(x, -0.21)))
            let bent = try XCTUnwrap(held.bent(to: look(x + 0.3 * sign, -0.31))).guides[0], old = side.guides[0]
            // It goes outward on both sides by as much as the pointer, and does not jump to it.
            XCTAssertEqual(bent[2], old[2] + [0.3, -0.1, 0], accuracy: 1e-6)
            XCTAssertEqual(bent[3], old[3] + [0.255, -0.085, 0], accuracy: 1e-6)
            XCTAssertEqual(bent[0], old[0], accuracy: 1e-9)
        }
        // Pushed into the head, the lock lies on the skin.
        let inward = try XCTUnwrap(XCTUnwrap(HairGuideDrag(.init(layer: side.id, guide: 0, point: 1), in: [side], on: head, ray: look(0.55, 0.1))).bent(to: look(0.1, 0.1))).guides[0][1]
        XCTAssertGreaterThan(simd_length(inward), head.radius(simd_normalize(inward)) + 0.019)
    }

    func testBrowsAndChinLieOnTheFrontOfTheFace() throws {
        let (scene, id) = try hero(), marks = try scene.hairHead(of: id).faceMarks
        XCTAssertGreaterThan(marks.brows.y, -0.16)
        XCTAssertLessThan(marks.brows.y, 0.12)
        XCTAssertGreaterThan(marks.brows.z, 0.25)
        XCTAssertLessThan(marks.chin.y, -0.45)
        XCTAssertGreaterThan(marks.chin.z, 0.1)
        XCTAssertEqual(marks.brows.x, 0, accuracy: 1e-9)
    }

    func testRemovingTheLastLockOfALayerTakesTheLayerAlong() throws {
        let (scene, id) = try hero()
        var style = try scene.drawnStyle(.layered, on: id)
        let first = try XCTUnwrap(style.layers?.first), count = try XCTUnwrap(style.layers?.count)
        for left in stride(from: first.guides.count - 1, through: 0, by: -1) {
            style = try style.removing(.init(layer: first.id, guide: 0, point: 0))
            XCTAssertEqual(style.layers?.first { $0.id == first.id }?.guides.count, left == 0 ? nil : left)
        }
        XCTAssertEqual(style.layers?.count, count - 1)
        style.layers = [HairLayer("One", guides: [first.guides[0]])]
        XCTAssertThrowsError(try style.removing(.init(layer: XCTUnwrap(style.layers?.first).id, guide: 0, point: 0)))
    }

    func testTonesFollowTheHairAndBlackHairShinesClearly() throws {
        let (start, id) = try hero()
        // The ready styles leave the band of light to the look, so this hair asks for a painted one.
        var painted = try start.drawnStyle(.twinBraids, on: id)
        painted.layers = painted.layers?.map { var layer = $0; layer.shine = 0.9; return layer }
        let made = try start.hairCommand(painted, on: id)
        var scene = try run(made.command, start)
        XCTAssertEqual(try material("Hero Drawn Hair", scene).anime?.shine, AnimeLook.Shine.none)
        for color in [SIMD3(0.012, 0.010, 0.010), [0.13, 0.055, 0.03], [0.42, 0.11, 0.025], [0.90, 0.60, 0.22]] as [SIMD3<Double>] {
            var style = try XCTUnwrap(scene.objects[made.objectID]?.hair)
            style.color = color
            scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
            let hair = try material("Hero Drawn Hair", scene).baseColorFactor, shine = try material("Hero Hair Shine", scene).baseColorFactor, shade = try material("Hero Hair Shade", scene).baseColorFactor
            for i in 0..<3 {
                XCTAssertGreaterThan(shine[i], hair[i])
                XCTAssertLessThan(shade[i], hair[i])
                XCTAssertLessThanOrEqual(shine[i], 1)
            }
            if color.x < 0.02 { XCTAssertGreaterThan(shine.x, 0.1) }
        }
        // A color of its own stays.
        var shine = try material("Hero Hair Shine", scene)
        shine.baseColorFactor = [0, 0, 1, 1]
        scene = try run(.updateMaterial(material: shine), scene)
        var style = try XCTUnwrap(scene.objects[made.objectID]?.hair)
        style.color = [0.2, 0.1, 0.05]
        scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
        XCTAssertEqual(try material("Hero Hair Shine", scene).baseColorFactor, [0, 0, 1, 1])
    }

    func testDrawnHairStartsWithInkLinesPenLinesAndARibbonOfAnyColor() throws {
        let (start, id) = try hero()
        var style = try start.drawnStyle(.twinBraids, on: id)
        style.ribbonColor = [0.02, 0.05, 0.40]
        let made = try start.hairCommand(style, on: id)
        var scene = try run(made.command, start)
        let hair = try material("Hero Drawn Hair", scene), tie = try material("Hero Hair Tie", scene)
        XCTAssertNotNil(hair.anime)
        XCTAssertEqual(hair.anime?.shine, AnimeLook.Shine.none, "A band painted across the locks needs no second shader highlight")
        XCTAssertNotNil(try material("Hero Hair Shine", scene))
        XCTAssertNotNil(tie.anime)
        XCTAssertEqual(SIMD3(tie.baseColorFactor.x, tie.baseColorFactor.y, tie.baseColorFactor.z), [0.02, 0.05, 0.40])
        let picture = try XCTUnwrap(hair.baseColorTexture.flatMap { scene.images[$0.imageID] })
        XCTAssertEqual(picture.sha256, HairLinePicture.image?.sha256)
        XCTAssertEqual(try material("Hero Hair Shade", scene).baseColorTexture?.imageID, picture.id, "The undersides show the lines as well")
        // A look that someone chose stays when the hair changes, and the picture is kept once.
        var own = hair
        own.anime = nil
        scene = try run(.updateMaterial(material: own), scene)
        style.color = [0.05, 0.03, 0.02]
        scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
        XCTAssertNil(try material("Hero Drawn Hair", scene).anime)
        XCTAssertEqual(scene.images.values.filter { $0.sha256 == picture.sha256 }.count, 1)
    }

    func testRibbonBraidsKeepPaintedLines() throws {
        let (start, id) = try hero()
        var style = try start.drawnStyle(.ribbonBraids, on: id)
        let made = try start.hairCommand(style, on: id)
        var scene = try run(made.command, start)
        var hair = try material("Hero Drawn Hair", scene)
        let picture = try XCTUnwrap(hair.baseColorTexture.flatMap { scene.images[$0.imageID] })
        let original = try XCTUnwrap(HairLinePicture.image)
        XCTAssertEqual(picture.sha256, HairLinePicture.illustrated?.sha256)
        XCTAssertNotEqual(picture.sha256, original.sha256)
        XCTAssertEqual(try material("Hero Hair Shade", scene).baseColorTexture?.imageID, picture.id)

        // A document saved with the original art must keep it after a recolor.
        scene = try run(.addImage(image: original), scene)
        hair.baseColorTexture = TextureBinding(imageID: original.id)
        scene = try run(.updateMaterial(material: hair), scene)
        style.color = [0.8, 0.35, 0.07]
        scene = try run(scene.hairCommand(style, on: id, replacing: made.objectID).command, scene)
        XCTAssertEqual(scene.materials[hair.id]?.baseColorTexture?.imageID, original.id)
        XCTAssertEqual(scene.objects[made.objectID]?.kind.meshData?.materialSlots.first ?? nil, hair.id)
    }

    func testAtelierFringeLeavesBothIrisesVisible() throws {
        let body = CharacterBody(.realistic, height: 1.72, head: 0.124, legs: 0.60,
                                 width: 0.818, detail: .medium, face: FaceShape.Preset.atelier.face)
        let (scene, id) = try hero(body), head = try scene.hairHead(of: id)
        let style = try scene.drawnStyle(.ribbonBraids, on: id)
        let hair = try style.make(on: head)
        XCTAssertLessThan(hair.triangles, 20_000)
        XCTAssertEqual(head.eyes.count, 2)
        let surface = try hair.mesh.makeSurfaceIndex().get()
        let way = simd_normalize(head.place.transformDirection([0, 0, -1]))
        for eye in head.eyes {
            for x in [0.35, 0.5, 0.65] {
                for y in [0.35, 0.5, 0.65] {
                    let at = eye.low + (eye.high - eye.low) * SIMD2(x, y)
                    let origin = head.place.transformPoint([at.x, at.y, 3])
                    if let hit = surface.raycast(origin: origin, direction: way) {
                        XCTAssertLessThan(head.place.inverse.transformPoint(hit.point).z, 0.1)
                    }
                }
            }
        }
    }

    func testSmoothBendsKeepsHandlesAndLegacyLayers() throws {
        let points: [SIMD3<Double>] = [[0, 0.3, 0.3], [0.19, 0.42, 0.35], [0.25, 0.02, 0.4]]
        var layer = HairLayer("Fringe", guides: [points])
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let original = try encoder.encode(layer)
        XCTAssertFalse(String(decoding: original, as: UTF8.self).contains("smoothingShare"))
        XCTAssertEqual(try JSONDecoder().decode(HairLayer.self, from: original).smoothing, 0)
        layer.smoothing = 1
        let curve = try XCTUnwrap(layer.laid.first)
        XCTAssertEqual(layer.guides, [points])
        XCTAssertEqual(curve.first, points.first)
        XCTAssertEqual(curve.last, points.last)
        XCTAssertLessThan(HairCurve(curve).turning, HairCurve(points).turning)
        let encoded = try encoder.encode(layer)
        XCTAssertEqual(try JSONDecoder().decode(HairLayer.self, from: encoded), layer)
        layer.smoothing = 0
        XCTAssertEqual(try encoder.encode(layer), original)
        XCTAssertEqual(layer.laid, [points])
        layer.smoothing = 1
        layer.guides = [[points[0], points[0], points[0]], [points[0], points[1]]]
        XCTAssertEqual(layer.laid, layer.guides)
    }

    func testLengthShortensAndLengthensTheGuides() throws {
        var layer = HairLayer("Lock", guides: [[[0, 0.4, 0.3], [0, 0, 0.45], [0, -0.6, 0.4]]])
        let whole = HairCurve(layer.guides[0]).length
        XCTAssertEqual(layer.laid, layer.guides)
        layer.length = 0.5
        XCTAssertEqual(HairCurve(layer.laid[0]).length, whole * 0.5, accuracy: whole * 0.03)
        layer.length = 1.5
        XCTAssertEqual(HairCurve(layer.laid[0]).length, whole * 1.5, accuracy: whole * 0.05)
        XCTAssertEqual(try JSONDecoder().decode(HairLayer.self, from: JSONEncoder().encode(layer)), layer)
        layer.length = 1
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(layer), as: UTF8.self).contains("length"))
    }

    func testRingsLieCloserWhereALockCurves() {
        let curve = HairCurve([[0, 0, 0], [0, -1, 0], [0, -2, 0], [0.3, -2.3, 0], [0, -2.5, 0]]), rings = curve.rings(20)
        XCTAssertEqual(rings.count, 20)
        XCTAssertEqual(rings[0], 0)
        XCTAssertTrue(zip(rings, rings.dropFirst()).allSatisfy(<))
        XCTAssertLessThan(rings[19], 1)
        XCTAssertGreaterThan(rings.filter { $0 > 0.7 }.count, 8, "The hook gets more rings than its share of the way")
    }

    func testLayersChangeByNameAndNothingIsGuessed() throws {
        let (start, id) = try hero(), style = try start.drawnStyle(.twinBraids, on: id), layers = try XCTUnwrap(style.layers), first = try XCTUnwrap(layers.first).name
        var thinner = HairLayerEdit(first.uppercased())
        (thinner.numbers, thinner.rename) = (["width": 0.02, "locks": 5], "Thin")
        var second = HairLayerEdit("Second")
        second.like = "Thin"
        let changed = try XCTUnwrap(style.applying([thinner, second]).layers)
        XCTAssertEqual(changed.count, layers.count + 1)
        XCTAssertEqual(changed[0].name, "Thin")
        XCTAssertEqual(changed[0].width, 0.02)
        XCTAssertEqual(changed.last?.locks, 5)
        XCTAssertNotEqual(changed.last?.id, changed[0].id)
        XCTAssertEqual(changed[1...(layers.count - 1)], layers[1...])
        var gone = HairLayerEdit("Second")
        gone.remove = true
        XCTAssertEqual(try style.applying([thinner, second, gone]).layers?.count, layers.count)
        XCTAssertEqual(try style.swinging(0.2, nil).swing, HairSwing(swing: 0.2))
        XCTAssertThrowsError(try style.swinging(1.5, nil))
        XCTAssertThrowsError(try HairStyle(.bob).swinging(0.5, nil))
        func refused(_ change: (inout HairLayerEdit) -> Void, _ name: String? = nil, line: UInt = #line) {
            var edit = HairLayerEdit(name ?? first)
            change(&edit)
            XCTAssertThrowsError(try style.applying([edit]), line: line)
        }
        refused { $0.numbers = ["width": 9] }
        refused { $0.numbers = ["locks": 2.5] }
        refused { $0.numbers = ["plaits": 4] }
        refused { $0.rename = layers[1].name }
        refused { $0.guides = [[[0, 0, 0]]] }
        refused { $0.guides = [[[0, 0, 0], [0, .nan, 0]]] }
        refused({ _ in }, "Nobody")
        refused({ $0.remove = true }, "Nobody")
        XCTAssertThrowsError(try HairStyle(.bob).applying([thinner]))
        var cards = style
        cards.finish = .cards
        XCTAssertNotNil(cards.problem)
        var empty = style
        empty.layers = []
        XCTAssertNotNil(empty.problem)
    }

    func testEverySettingHasLimitsThatTheStartingValuesKeep() {
        for kind in HairLayer.Kind.allCases {
            let layer = HairLayer("Test", kind: kind, guides: [[[0, 0.5, 0], [0, 0, 0.6]]])
            XCTAssertNil(layer.problem)
            for setting in HairLayerSetting.all {
                var other = layer
                XCTAssertNoThrow(try setting.set(setting.range.upperBound, on: &other), setting.key)
                XCTAssertEqual(setting.get(other), setting.range.upperBound, setting.key)
                XCTAssertThrowsError(try setting.set(setting.range.upperBound + 1, on: &other), setting.key)
            }
        }
        // A new number of a layer needs a row in HairLayerSetting.all.
        let stored = Set(Mirror(reflecting: HairLayer("Test", guides: [])).children.compactMap(\.label)), other: Set = ["id", "name", "kind", "guides", "isMirrored", "hasRibbon", "seed"]
        // The share that is shown of a guide is called length outside.
        XCTAssertEqual(Set(stored.subtracting(other).map { ["lengthShare": "length", "gapShare": "gaps", "lineBands": "lines", "roundShare": "roundness", "bowFold": "fold", "smoothingShare": "smoothing"][$0] ?? $0 }), Set(HairLayerSetting.all.map(\.key)))
    }

    func testOneUndoStepAndBackToAnOrdinaryStyle() throws {
        let (start, id) = try hero(), made = try start.drawnHairCommand(.flowing, on: id)
        guard case .batch = made.command else { return XCTFail("One command") }
        let scene = try run(made.command, start), plain = HairStyle.changing(scene.objects[made.objectID]?.hair, to: .bob)
        XCTAssertNil(plain.layers)
        let after = try run(scene.hairCommand(plain, on: id, replacing: made.objectID).command, scene)
        XCTAssertEqual(after.objects.values.filter { $0.hair != nil }.count, 1)
        XCTAssertEqual(after.objects[made.objectID]?.hair, plain)
    }

    func testADrawnStrokeGrowsFromTheHeadUnderThePointer() throws {
        let (start, id) = try hero(CharacterBody(.realistic, detail: .medium)), rig = try XCTUnwrap(start.objects[id]?.kind.meshData?.skinBinding.flatMap { start.skeletons[$0.skeletonID] })
        let made = try start.drawnHairCommand(.layered, on: id), scene = try run(made.command, start)
        // The head stands where it does at rest, and then turned and moved.
        let rest = rig.restWorldMatrices()
        var turned = simd_double4x4(simd_quatd(angle: 0.8, axis: [0, 1, 0]))
        turned.columns.3 = [2, 0.5, -1, 1]
        let still = try scene.hairCanvas(of: id) { rest[$0] }, moved = try scene.hairCanvas(of: id) { rest[$0].map { turned * $0 } }
        XCTAssertLessThan(simd_distance(moved.world.transformPoint([0.1, 0.2, 0.3]), turned.transformPoint(still.world.transformPoint([0.1, 0.2, 0.3]))), 1e-9)
        var stroke = HairStroke(on: still.head)
        XCTAssertFalse(stroke.add(origin: [0.9, 0.9, 3], direction: [0, 0, -1]), "A stroke begins on the head")
        // Straight down past the side of the face, seen from the front.
        for i in 0...40 { stroke.add(origin: [0.36, 0.3 - Double(i) * 0.03, 3], direction: [0, 0, -1]) }
        let guide = try XCTUnwrap(stroke.guide), root = simd_normalize(guide[0])
        XCTAssertEqual(simd_length(guide[0]), still.head.radius(root) + 0.03, accuracy: 1e-9)
        XCTAssertGreaterThan(guide[1].z, 0, "In front, not on the far side")
        XCTAssertEqual(try XCTUnwrap(guide.last), [0.36, -0.9, guide.last!.z], accuracy: 0.03)
        XCTAssertLessThan(zip(guide, guide.dropFirst()).map { simd_distance($0, $1) }.max()!, 0.45)
        var dot = HairStroke(on: still.head)
        dot.add(origin: [0, 0.2, 3], direction: [0, 0, -1])
        XCTAssertNil(dot.guide, "A click draws nothing")
        // All drawn locks share a layer.
        let style = try XCTUnwrap(scene.objects[made.objectID]?.hair), count = try XCTUnwrap(style.layers?.count), two = try style.drawing(guide).drawing(guide)
        XCTAssertEqual(two.layers?.count, count + 1)
        XCTAssertEqual(two.layers?.last?.guides.count, 2)
        XCTAssertNoThrow(try run(scene.hairCommand(two, on: id, replacing: made.objectID).command, scene))
        XCTAssertThrowsError(try HairStyle(.short).drawing(guide))
    }

    func testBonesComeAndGoWithTheHair() throws {
        let (start, id) = try hero(CharacterBody(.realistic, detail: .medium)), rigID = try XCTUnwrap(start.objects[id]?.kind.meshData?.skinBinding?.skeletonID), body = try XCTUnwrap(start.skeletons[rigID])
        let made = try start.drawnHairCommand(.twinBraids, on: id), hair = made.objectID
        var scene = try run(made.command, start)
        let rig = try XCTUnwrap(scene.skeletons[rigID]), extra = rig.joints.dropFirst(body.joints.count)
        XCTAssertEqual(Array(rig.joints.prefix(body.joints.count)), body.joints, "The body keeps its bones and their numbers")
        XCTAssertGreaterThanOrEqual(extra.count, 6)
        XCTAssertEqual(try HumanBones(rig).head, try HumanBones(body).head)
        // Every hair bone moves something, and every weight adds up.
        let pulls = try XCTUnwrap(scene.objects[hair]?.kind.meshData?.skinBinding?.vertexWeights)
        var used = Set<Int>()
        for pull in pulls.values {
            XCTAssertEqual(pull.weights.sum(), 1, accuracy: 1e-4)
            for k in 0..<4 where pull.weights[k] > 0 { used.insert(Int(pull.jointIndices[k])) }
        }
        XCTAssertTrue(used.isSuperset(of: body.joints.count..<rig.joints.count))
        // At rest a bone lies within its own hair: the vertices that follow it alone are near it.
        let mesh = try XCTUnwrap(scene.objects[hair]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), worlds = rig.restWorldMatrices(), place = scene.matrix(of: hair, asSeenBy: rig)
        for vertex in mesh.vertices {
            guard let pull = pulls[vertex.id], pull.weights.x > 0.999, Int(pull.jointIndices.x) >= body.joints.count else { continue }
            let bone = rig.joints[Int(pull.jointIndices.x)], at = try XCTUnwrap(worlds[bone.id]).inverse.transformPoint(place.transformPoint(SIMD3(pgVec3d: vertex.position)))
            XCTAssertLessThan(simd_length(at - [0, min(bone.boneLength, max(0, at.y)), 0]), 0.12, bone.name)
        }

        // Someone hangs a bone on a braid, keys it, and paints the body with a bone that comes after.
        var edited = rig
        let braid = try XCTUnwrap(extra.last), charm = JointNode(id: JointID(), name: "Charm", parentJointID: braid.id, restLocalTransform: .identity, inverseBindMatrix: braid.inverseBindMatrix, boneLength: 0.05)
        edited.joints.append(charm)
        edited.poseOverrides[braid.id] = braid.restLocalTransform
        scene = try run(.updateSkeleton(skeleton: edited), scene)
        var bodySkin = try XCTUnwrap(scene.objects[id]?.kind.meshData?.skinBinding)
        // On the crown, because everything that follows a bone below the head counts as head.
        let figure = try XCTUnwrap(scene.objects[id]?.kind.meshData.flatMap { scene.meshes[$0.meshID] }), vertex = try XCTUnwrap(figure.vertices.max { $0.position.y < $1.position.y }).id
        bodySkin.vertexWeights[vertex] = VertexSkinInfluence(jointIndices: [UInt16(edited.joints.count - 1), 0, 0, 0], weights: [1, 0, 0, 0])
        scene = try run(.bindMeshToSkeleton(objectID: id, binding: bodySkin), scene)
        let clip = try XCTUnwrap(scene.clips.values.first)
        scene = try run(.insertKeyframe(clipID: clip.id, target: .jointRotation(rigID, braid.id), keyframe: Keyframe(tick: 0, value: .quat(.identity))), scene)
        let charmAt = try XCTUnwrap(edited.restWorldMatrices()[charm.id])

        // A change keeps the bones, and an ordinary style takes them away with their keys.
        let again = try XCTUnwrap(scene.objects[hair]?.hair).applying([])
        let same = try run(scene.hairCommand(again, on: id, replacing: hair).command, scene)
        XCTAssertEqual(same.skeletons[rigID]?.joints.map(\.id), edited.joints.map(\.id))
        let bob = try run(scene.hairCommand(HairStyle(.bob), on: id, replacing: hair).command, scene), left = try XCTUnwrap(bob.skeletons[rigID])
        XCTAssertEqual(left.joints.map(\.id), body.joints.map(\.id) + [charm.id])
        XCTAssertNil(left.poseOverrides[braid.id])
        XCTAssertFalse(bob.clips.values.contains { $0.tracks.contains { $0.target == .jointRotation(rigID, braid.id) } })
        XCTAssertLessThan(simd_distance(try XCTUnwrap(left.restWorldMatrices()[charm.id]).columns.3, charmAt.columns.3), 1e-6)
        XCTAssertEqual(bob.objects[id]?.kind.meshData?.skinBinding?.vertexWeights[vertex]?.jointIndices.x, UInt16(left.joints.count - 1))
        // Removing the hair takes its bones along, and leaves the bone that someone added.
        let bald = try run(scene.hairRemovalCommand(hair), scene)
        XCTAssertNil(bald.objects[hair])
        XCTAssertEqual(bald.skeletons[rigID]?.joints.map(\.id), body.joints.map(\.id) + [charm.id])
        XCTAssertFalse(bald.clips.values.contains { $0.tracks.contains { $0.target == .jointRotation(rigID, braid.id) } })
        // Without swing there are no bones either.
        let still = try run(scene.hairCommand(again.swinging(0, nil), on: id, replacing: hair).command, scene)
        XCTAssertEqual(still.skeletons[rigID]?.joints.count, body.joints.count + 1)
        // A second piece of drawn hair leaves the bones of the first alone.
        let second = try start.drawnHairCommand(.twinBraids, on: id), one = try run(second.command, start), two = try run(one.drawnHairCommand(.flowing, on: id).command, one)
        XCTAssertEqual(two.skeletons[rigID], one.skeletons[rigID])
    }

    func testAnyChangeByHandTakesTheMarkOffASwingTrack() throws {
        let target = TrackTarget.jointRotation(SkeletonID(), JointID()), turns = [0.0, 20, 0].map { Quatd(axis: [0, 0, 1], angleDegrees: $0) }
        let plain = AnimationTrack(target: target, keyframes: turns.enumerated().map { Keyframe(tick: Int64($0) * 1000, value: .quat($1)) }), swing = plain.markedAsSwing()
        XCTAssertFalse(plain.isSwing)
        XCTAssertTrue(swing.isSwing)
        XCTAssertEqual(Set(swing.keyframes.map(\.id)).count, 3)
        var moved = swing, turned = swing, shorter = swing, longer = swing
        moved.keyframes[1].tick += 40
        turned.keyframes[1].value = .quat(Quatd(axis: [0, 0, 1], angleDegrees: 21))
        shorter.keyframes.remove(at: 1)
        longer.keyframes.append(Keyframe(tick: 4000, value: .quat(.identity)))
        for track in [moved, turned, shorter, longer] { XCTAssertFalse(track.isSwing) }
    }

    func testBonesOfEveryStyle() throws {
        let (start, id) = try hero(CharacterBody(.realistic, detail: .medium)), count = start.skeletons.values.first?.joints.count ?? 0
        for cut in LayeredCut.allCases {
            let made = try start.drawnHairCommand(cut, on: id), scene = try run(made.command, start)
            print("HAIR \(cut.toolName): \(made.triangles) triangles, \((scene.skeletons.values.first?.joints.count ?? 0) - count) bones")
        }
    }

    func testAStyleWithoutLayersIsWrittenAsBefore() throws {
        let text = String(decoding: try JSONEncoder().encode(HairStyle(.bob)), as: UTF8.self)
        XCTAssertFalse(text.contains("layers"))
        XCTAssertFalse(text.contains("drawn"))
        XCTAssertFalse(text.contains("swing"))
    }

    func testScriptsDrawListAndChangeLayers() throws {
        let (start, id) = try hero(), rig = try XCTUnwrap(start.objects[id]?.kind.meshData?.skinBinding?.skeletonID), hair = UUID().uuidString
        func call(_ fields: String, _ scene: DocumentSnapshot) throws -> (output: [String: Any], scene: DocumentSnapshot) {
            let action = try JSONDecoder().decode(AutomationRegistry.Action.self, from: Data("{\"op\":\"character.hair\",\"id\":\"\(hair)\",\"skeletonID\":\"\(rig.uuidString)\"\(fields)}".utf8))
            let outcome = try AutomationHair.perform(action, scene: scene)
            return (outcome.output, try outcome.command.map { try run($0, scene) } ?? scene)
        }
        let made = try call(#","style":"twin_braids""#, start), listed = try call("", made.scene)
        XCTAssertEqual(listed.scene.semanticHash(), made.scene.semanticHash())
        let layers = try XCTUnwrap(listed.output["layers"] as? [[String: Any]]), braid = try XCTUnwrap(layers.first { $0["kind"] as? String == "braid" }), name = try XCTUnwrap(braid["name"] as? String)
        let changed = try call(",\"layers\":[{\"name\":\"\(name)\",\"plaits\":9,\"ribbon\":false}]", made.scene)
        XCTAssertEqual(changed.scene.objects.values.compactMap(\.hair).first?.layers?.first { $0.name == name }?.plaits, 9)
        for wrong in [#","length":2"#, #","layers":[{"name":"\#(name)","sparkle":1}]"#, #","style":"mullet""#, #","finish":"cards""#] { XCTAssertThrowsError(try call(wrong, made.scene), wrong) }
    }
}

private func XCTAssertEqual(_ a: SIMD3<Double>, _ b: SIMD3<Double>, accuracy: Double, file: StaticString = #filePath, line: UInt = #line) {
    XCTAssertLessThan(simd_distance(a, b), accuracy, file: file, line: line)
}
