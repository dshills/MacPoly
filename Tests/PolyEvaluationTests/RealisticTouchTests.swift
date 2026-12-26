import PolyCore
@testable import PolyEvaluation
import simd
import XCTest

final class RealisticTouchTests: XCTestCase {
    private func scene(_ things: [(object: String, material: MaterialResource?)]) -> (DocumentSnapshot, [ObjectID]) {
        var scene = DocumentSnapshot.makeEmpty(), ids = [ObjectID]()
        for (index, thing) in things.enumerated() {
            let mesh = MeshHandle.cube()
            scene.meshes[mesh.meshID] = mesh
            if let material = thing.material { scene.materials[material.id] = material }
            let object = SceneObject(name: thing.object, collectionID: scene.rootCollectionID, transform: Transform(translation: [Double(index) * 3, 0, 0]),
                                     kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [thing.material?.id])))
            scene.objects[object.id] = object
            scene.objectOrder.append(object.id)
            scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
            ids.append(object.id)
        }
        return (scene, ids)
    }

    private func after(_ result: RealisticTouch.Result, _ scene: DocumentSnapshot) throws -> DocumentSnapshot {
        try DocumentReducer.apply(command: XCTUnwrap(result.command), to: scene, selection: SelectionState()).get().snapshot
    }

    func testNamesSayWhatThingsAreMadeOf() {
        for (name, id) in [("Oak Door", "oak-natural"), ("copperPot", "copper-hammered"), ("Stone_Wall_02", "limestone"), ("Old Bricks", "brick-old"),
                           ("Stone Oak Door", "oak-natural"), ("Slate Board", "slate"), ("Canvas Terracotta", "linen"), ("Chalk", nil), ("Water Barrel", "oak-natural"),
                           ("Marble Top", "marble-white"), ("Coat", "linen"),
                           ("Material 3", nil), ("Stonehenge", nil), ("Skin", "skin-light")] {
            XCTAssertEqual(RealisticTouch.surface(named: name), id, name)
        }
        let known = Set(RealMaterial.all.map(\.id))
        XCTAssertEqual(Set(RealisticTouch.tellings.flatMap(\.values)).subtracting(known), [])
        XCTAssertTrue(known.isSuperset(of: ["plaster-smooth", "silver-worn"]))
    }

    func testColorsStayAndPicturesCome() throws {
        let wood = MaterialResource(name: "Oak", baseColorFactor: [0.3, 0.15, 0.06, 1]), copper = MaterialResource(name: "Pot", baseColorFactor: [0.5, 0.2, 0.1, 1], metallicFactor: 1, roughnessFactor: 0.3)
        let lamp = MaterialResource(name: "Lamp", emissiveFactor: [2, 1, 0.5])
        let (scene, ids) = scene([("Door", wood), ("Pot", copper), ("Lamp", lamp), ("Snow Pile", nil)])
        let result = try RealisticTouch.make(objects: ids, in: scene, without: [.edges], pixels: 64)
        XCTAssertEqual(Set(result.changes.map(\.surface)), ["oak-natural", "silver-worn", "snow"])
        XCTAssertTrue(result.notes.contains { $0.contains("Lamp") && $0.contains("glows") }, "\(result.notes)")
        let done = try after(result, scene), oak = try XCTUnwrap(done.materials[wood.id])
        XCTAssertNotNil(oak.normalTexture)
        XCTAssertNotNil(oak.metallicRoughnessTexture)
        XCTAssertNotNil(oak.realSize)
        // The hue is exactly the old one. Brightness went up only to make up for the grain.
        let before = SIMD3(0.3, 0.15, 0.06), now = SIMD3(oak.baseColorFactor.x, oak.baseColorFactor.y, oak.baseColorFactor.z)
        XCTAssertLessThan(simd_distance(simd_normalize(before), simd_normalize(now)), 1e-9)
        XCTAssertGreaterThanOrEqual(now.x, before.x)
        XCTAssertLessThanOrEqual(simd_reduce_max(now), 1)
        XCTAssertEqual(done.materials[lamp.id], lamp)
        XCTAssertGreaterThan(try XCTUnwrap(done.materials[copper.id]).metallicFactor, 0.5)
        XCTAssertNotNil(done.objects[ids[3]]?.kind.meshData?.materialSlots.first ?? nil)
        XCTAssertEqual(done.objects.mapValues(\.transform), scene.objects.mapValues(\.transform))
        // A second click has nothing left to do.
        XCTAssertNil(try RealisticTouch.make(objects: ids, in: done, without: [.edges], pixels: 64).command)
    }

    func testColorShapeAndCorrectionsHelpWhereNamesDoNot() throws {
        let green = MaterialResource(name: "Material 3", baseColorFactor: [0.1, 0.3, 0.05, 1]), brown = MaterialResource(name: "Dark Brown", baseColorFactor: [0.2, 0.1, 0.05, 1])
        let gray = MaterialResource(name: "Material 4"), shiny = MaterialResource(name: "Material 5", metallicFactor: 1)
        let (scene, ids) = scene([("Big Tree", green), ("Big Tree 2", brown), ("Thing", gray), ("Part", shiny)])
        let first = try RealisticTouch.make(objects: ids, in: scene, without: [.edges], pixels: 64)
        XCTAssertEqual(first.changes.map(\.surface), ["leaf-green", "bark-oak", "plaster-smooth", "silver-worn"])
        XCTAssertFalse(first.changes.contains(where: \.isNamed))
        // Plaster is so quiet that the color has no picture.
        XCTAssertNil(try after(first, scene).materials[gray.id]?.baseColorTexture)
        let second = try RealisticTouch.make(objects: ids, in: scene, corrections: [first.changes[2].key: "linen"], without: [.edges], pixels: 64)
        XCTAssertEqual(second.changes.map(\.surface), ["leaf-green", "bark-oak", "linen", "silver-worn"])
        XCTAssertTrue(Set(RealMaterial.all.map(\.id)).isSuperset(of: RealisticTouch.choices.map(\.surface)))
    }

    func testEachPartCanBeLeftOut() throws {
        let oak = MaterialResource(name: "Oak", baseColorFactor: [0.3, 0.15, 0.06, 1]), leaf = MaterialResource(name: "Leaf", baseColorFactor: [0.1, 0.3, 0.05, 1])
        let (scene, ids) = scene([("Door", oak), ("Leaf", leaf)])
        func made(_ without: Set<RealisticTouch.Part>) throws -> (oak: MaterialResource, leaf: MaterialResource) {
            let result = try RealisticTouch.make(objects: ids, in: scene, without: without.union([.edges]), pixels: 64)
            XCTAssertEqual(result.offered, Set(RealisticTouch.Part.allCases), "What is left out is still on offer")
            let done = try after(result, scene)
            return try (XCTUnwrap(done.materials[oak.id]), XCTUnwrap(done.materials[leaf.id]))
        }
        let all = try made([])
        XCTAssertNotNil(all.oak.baseColorTexture)
        XCTAssertGreaterThan(all.leaf.subsurfaceFactor, 0)
        let noGrain = try made([.grain]).oak
        XCTAssertNil(noGrain.baseColorTexture)
        XCTAssertEqual(noGrain.baseColorFactor, oak.baseColorFactor)
        XCTAssertNotNil(noGrain.normalTexture)
        XCTAssertNil(try made([.relief]).oak.normalTexture)
        let noShine = try made([.shine]).oak
        XCTAssertNil(noShine.metallicRoughnessTexture)
        XCTAssertEqual(noShine.roughnessFactor, oak.roughnessFactor)
        XCTAssertEqual(try made([.inside]).leaf.subsurfaceFactor, 0)
        let nothing = try RealisticTouch.make(objects: ids, in: scene, without: Set(RealisticTouch.Part.allCases), pixels: 64)
        XCTAssertNil(nothing.command)
        XCTAssertEqual(nothing.changes.count, 2)
    }

    func testSharedMaterialsStayAsTheyAreElsewhere() throws {
        let stone = MaterialResource(name: "Stone")
        let (scene, ids) = scene([("Left", stone), ("Right", stone)])
        let done = try after(RealisticTouch.make(objects: [ids[0]], in: scene, without: [.edges], pixels: 64), scene)
        XCTAssertEqual(done.materials[stone.id], stone)
        XCTAssertEqual(done.objects[ids[1]]?.kind.meshData?.materialSlots, [stone.id])
        XCTAssertNotEqual(done.objects[ids[0]]?.kind.meshData?.materialSlots, [stone.id])
    }

    func testWearComesInTheSameStep() throws {
        let (scene, ids) = scene([("Rock", MaterialResource(name: "Granite"))])
        let result = try RealisticTouch.make(objects: ids, in: scene, pixels: 64)
        XCTAssertEqual(result.wornObjects, 1, "\(result.notes)")
        XCTAssertNotNil(try after(result, scene).objects[ids[0]]?.surfaceWear)
    }

    func testWornEdgesAreKeptBetweenPreviews() throws {
        let (scene, ids) = scene([("Rock", MaterialResource(name: "Granite")), ("Door", MaterialResource(name: "Oak"))])
        let memory = RealisticTouch.Memory(), clock = ContinuousClock()
        func edges(_ without: Set<RealisticTouch.Part>, _ scene: DocumentSnapshot, _ memory: RealisticTouch.Memory) throws -> (pictures: [Set<ImageID>], time: Duration) {
            let start = clock.now
            let result = try RealisticTouch.make(objects: ids, in: scene, without: without, pixels: 64, memory: memory), time = start.duration(to: clock.now)
            XCTAssertEqual(result.wornObjects, 2, "\(result.notes)")
            let done = try after(result, scene)
            for id in ids {
                XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: id, in: done).isCurrent, "The kept edges fit the new material")
            }
            return (ids.map { Set(done.objects[$0]?.surfaceWear?.slots.flatMap(\.images) ?? []) }, time)
        }
        let first = try edges([], scene, memory), second = try edges([.relief], scene, memory), third = try edges([.shine, .grain], scene, memory)
        XCTAssertEqual(first.pictures, second.pictures)
        XCTAssertEqual(first.pictures, third.pictures)
        XCTAssertFalse(first.pictures.contains([]))
        XCTAssertTrue(first.pictures[0].isDisjoint(with: first.pictures[1]))
        print("SWITCH first \(first.time), then \(second.time) and \(third.time)")
        // A changed shape gets edges of its own.
        var other = scene
        other.objects[ids[0]]?.transform.scale = [3, 1, 1]
        XCTAssertNotEqual(try edges([], other, memory).pictures, first.pictures)
    }

    func testASketchComesFirstThenTheSurfacesThenTheEdges() throws {
        let stone = MaterialResource(name: "Granite")
        let (scene, ids) = scene([("Rock", stone), ("Cloth", MaterialResource(name: "Linen"))])
        let memory = RealisticTouch.Memory()
        func stages(_ without: Set<RealisticTouch.Part> = []) throws -> (seen: [RealisticTouch.Result], last: RealisticTouch.Result) {
            var seen = [RealisticTouch.Result]()
            let last = try RealisticTouch.make(objects: ids, in: scene, without: without, pixels: 160, memory: memory, show: { seen.append($0) })
            return (seen, last)
        }
        let (seen, last) = try stages()
        XCTAssertEqual(seen.map(\.stage), [.sketch, .surfaces])
        XCTAssertEqual(last.stage, .done)
        XCTAssertEqual(last.wornObjects, 1)
        // Each stands for itself, and the pictures get larger under the same material.
        func width(_ result: RealisticTouch.Result) throws -> Int {
            let done = try after(result, scene), material = try XCTUnwrap(done.materials[stone.id])
            return try XCTUnwrap(material.normalTexture.flatMap { done.images[$0.imageID] }).width
        }
        XCTAssertEqual(try width(seen[0]), RealisticTouch.sketchDetail)
        XCTAssertEqual(try width(seen[1]), 160)
        XCTAssertEqual(try width(last), 160)
        XCTAssertEqual(seen.map { $0.changes.map(\.key) }, [last.changes.map(\.key), last.changes.map(\.key)])
        // The full pictures are still there, so no sketch comes between.
        XCTAssertEqual(try stages([.relief]).seen.map(\.stage), [.surfaces])
    }

    func testCopiesOfAShapeShareTheirWornEdges() throws {
        let stone = MaterialResource(name: "Granite")
        var (scene, ids) = scene([("Rock", stone), ("Rock 2", stone), ("Rock 3", stone)])
        let mesh = try XCTUnwrap(scene.objects[ids[0]]?.kind.meshData?.meshID)
        for id in ids.dropFirst() { scene.objects[id]?.kind = .mesh(.init(meshID: mesh, materialSlots: [stone.id])) }
        let result = try RealisticTouch.make(objects: ids, in: scene, pixels: 64)
        XCTAssertEqual(result.wornObjects, 3, "\(result.notes)")
        let done = try after(result, scene)
        let pictures = ids.map { id in (done.objects[id]?.surfaceWear?.slots.flatMap(\.images) ?? []).compactMap { done.images[$0] } }
        XCTAssertEqual(pictures[0].count, 2)
        XCTAssertEqual(pictures[0].map(\.sha256), pictures[1].map(\.sha256))
        XCTAssertEqual(pictures[0].map(\.sha256), pictures[2].map(\.sha256))
        XCTAssertEqual(Set(pictures.joined().map(\.id)).count, 6, "Each copy owns its entries, so that taking wear off one leaves the others")
        for id in ids { XCTAssertTrue(try SurfaceWearBaker.inspect(objectID: id, in: done).isCurrent) }
    }

    func testWhatIsLargeInViewComesFirst() {
        let (scene, ids) = scene([("Near", nil), ("Far", nil), ("Behind", nil)])
        var placed = scene
        placed.objects[ids[0]]?.transform.translation = [0, 0, -3]
        placed.objects[ids[1]]?.transform.translation = [0, 0, -40]
        placed.objects[ids[2]]?.transform.translation = [0, 0, 6]
        let viewer = RealisticTouch.Viewer(eye: .zero, target: [0, 0, -1]), sizes = ids.map { viewer.apparentSize(of: $0, in: placed) }
        XCTAssertGreaterThan(sizes[0], sizes[1])
        XCTAssertGreaterThan(sizes[1], sizes[2])
    }

    /// 50 materials on 200 objects, like a street. MACPOLY_REALISTIC_TIMES=1 measures.
    func testHowLongAStreetTakes() throws {
        guard ProcessInfo.processInfo.environment["MACPOLY_REALISTIC_TIMES"] == "1" else { throw XCTSkip("Set MACPOLY_REALISTIC_TIMES=1 to measure.") }
        let names = RealisticTouch.tellings.flatMap { Array($0) }.sorted { ($0.value, $0.key) < ($1.value, $1.key) }.reduce(into: [(String, String)]()) { list, word in
            if list.last?.1 != word.value { list.append((word.key, word.value)) }
        }.prefix(50).map(\.0)
        let materials = names.map { MaterialResource(name: $0, baseColorFactor: [0.4, 0.3, 0.2, 1]) }
        let (scene, ids) = scene((0..<200).map { ("Thing \($0)", materials[$0 % materials.count]) })
        let clock = ContinuousClock(), start = clock.now
        var seen = [String]()
        let result = try RealisticTouch.make(objects: ids, in: scene, viewer: .init(eye: [0, 2, 8], target: [20, 0, 0]), show: {
            seen.append("\($0.stage) with \($0.wornObjects) worn after \(start.duration(to: clock.now))")
        })
        print("REALISTIC \(materials.count) materials: \(seen.joined(separator: ", ")), done with \(result.wornObjects) worn after \(start.duration(to: clock.now))")
        let applied = clock.now
        _ = try after(result, scene)
        print("REALISTIC applying it once more takes \(applied.duration(to: clock.now))")
        XCTAssertEqual(result.stage, .done)
    }

    func testSmoothAndClearThingsStayAsTheyAre() {
        for (name, rough, stays) in [("Window Glass", 0.06, true), ("Rain Water 1", 0.04, true), ("Lace", 0.5, true), ("Coffee", 0.1, true), ("Water Barrel", 0.5, false),
                                     ("Window Wood", 0.55, false), ("China", 0.15, false), ("Shutters Teal", 0.5, false)] {
            XCTAssertEqual(RealisticTouch.reasonToSkip(MaterialResource(name: name, roughnessFactor: rough)) != nil, stays, name)
        }
    }

    /// Leaves once turned from dark green to pale yellow.
    func testTheColorStaysTheOneThatWasChosen() throws {
        let leaf = MaterialResource(name: "Leaves", baseColorFactor: [0.12, 0.24, 0.045, 1]), stone = MaterialResource(name: "Granite", baseColorFactor: [0.16, 0.14, 0.11, 1])
        let (scene, ids) = scene([("Bush", leaf), ("Step", stone)])
        let done = try after(RealisticTouch.make(objects: ids, in: scene, without: [.edges], pixels: 256), scene)
        for before in [leaf, stone] {
            let now = try XCTUnwrap(done.materials[before.id])
            func hue(_ c: SIMD3<Double>) -> SIMD3<Double> { simd_normalize(c) }
            let old = SIMD3(before.baseColorFactor.x, before.baseColorFactor.y, before.baseColorFactor.z)
            if now.subsurfaceFactor > 0 {
                XCTAssertLessThan(simd_distance(hue(old), hue(now.subsurfaceColor)), 1e-6, before.name)
                XCTAssertLessThanOrEqual(simd_reduce_max(now.subsurfaceColor), simd_reduce_max(old) * 1.5 + 1e-9)
            }
            let picture = try XCTUnwrap(now.baseColorTexture.flatMap { done.images[$0.imageID] })
            let pixels = try XCTUnwrap(ColorService.decodeRGBA8(data: picture.encodedBytes, isSRGB: true)).bytes
            let light = stride(from: 0, to: pixels.count, by: 4).map { Double(ColorService.sRGBToLinear(Float(pixels[$0 + 1]) / 255)) * now.baseColorFactor.y }
            let mean = light.reduce(0, +) / Double(light.count), spread = (light.reduce(0) { $0 + ($1 - mean) * ($1 - mean) } / Double(light.count)).squareRoot()
            XCTAssertEqual(mean, old.y, accuracy: old.y * 0.06, before.name)
            XCTAssertLessThan(spread / mean, 0.2, before.name)
        }
    }

    func testItSaysBeforehandWhenLittleWillChange() throws {
        XCTAssertEqual(RealisticTouch.expectation(changing: 0, of: 3, unsure: 0, steps: 0), "Nothing here will change.")
        XCTAssertEqual(RealisticTouch.expectation(changing: 2, of: 40, unsure: 0, steps: 1), "Only 2 of 40 objects will change.")
        XCTAssertNotNil(RealisticTouch.expectation(changing: 4, of: 4, unsure: 3, steps: 4))
        XCTAssertNil(RealisticTouch.expectation(changing: 4, of: 4, unsure: 1, steps: 4))
        let (scene, ids) = scene([("Pane", MaterialResource(name: "Window Glass", roughnessFactor: 0.05))])
        let result = try RealisticTouch.make(objects: ids, in: scene, pixels: 64)
        XCTAssertNil(result.command)
        XCTAssertEqual(result.notes.first, "Nothing here will change.")
    }

    func testAllThingsOfOneMaterialWearOrNone() throws {
        let many = MaterialResource(name: "Oak"), few = MaterialResource(name: "Granite")
        let (scene, ids) = scene((0..<30).map { ("Shutter \($0)", many) } + [("Step", few), ("Sill", few)])
        let result = try RealisticTouch.make(objects: ids, in: scene, pixels: 64)
        XCTAssertEqual(result.wornObjects, 2, "30 different shutters are too many, so none of them wears")
        XCTAssertTrue(result.notes.contains { $0.contains("2 of 32") }, "\(result.notes)")
    }

    func testTheGrainKeepsTheAverageBrightness() throws {
        for id in ["oak-natural", "brick-old", "granite-rough"] {
            let made = try XCTUnwrap(RealMaterial.all.first { $0.id == id }).colorless(pixels: 128)
            XCTAssertGreaterThanOrEqual(made.gain, 1, id)
            XCTAssertLessThan(made.gain, 6, id)
            XCTAssertTrue((0.05...1).contains(made.roughness), "\(id): \(made.roughness)")
        }
    }
}

extension RealisticTouchTests {
    func testLightingIsScopedAndDoesNotAccumulate() throws {
        let (plain, ids) = scene([("Bookcase", MaterialResource(name: "Oak"))])
        let local = try after(RealisticTouch.make(objects: ids, in: plain, without: [.edges], pixels: 64), plain)
        XCTAssertEqual(local.environment, plain.environment)
        XCTAssertEqual(local.objectOrder, plain.objectOrder)
        XCTAssertEqual(local.renderSettings, plain.renderSettings)
        let first = try after(RealisticTouch.make(objects: ids, in: plain, without: [.edges], sceneLook: true, weather: .rain, pixels: 64), plain)
        XCTAssertTrue(first.environment.postProcess.ssaoEnabled)
        XCTAssertEqual(first.environment.weather?.kind, .rain)
        XCTAssertEqual(first.renderSettings.realistic?.maxBounces, 8)
        XCTAssertEqual(first.objects.values.compactMap { $0.kind.lightData }.count, 1)
        var lit = first
        lit.renderSettings.realistic = PathTracerSettings(samplesPerPixel: 128, maxBounces: 10)
        let second = try RealisticTouch.make(objects: ids, in: lit, sceneLook: true, pixels: 64)
        XCTAssertNil(second.command)
        let snow = try after(RealisticTouch.make(objects: ids, in: lit, sceneLook: true, weather: .snow, pixels: 64), lit)
        XCTAssertEqual(snow.objects, lit.objects)
        XCTAssertEqual(snow.renderSettings, lit.renderSettings)
        XCTAssertEqual(snow.environment.weather?.kind, .snow)
    }
    func testSceneInfersOpticsUsesExistingLightsAndDoesNotStack() throws {
        let pool = MaterialResource(name: "Water"), honey = MaterialResource(name: "Honey")
        let marble = MaterialResource(name: "Stone"), neon = MaterialResource(name: "Glow", emissiveFactor: [4, 2, 1])
        var (input, ids) = scene([("Pond", pool), ("Sweet", honey), ("Polished Floor", marble), ("Sign", neon)])
        input.environment.postProcess.toneMapper = .neutral
        let sun = SceneObject(name: "Sun", collectionID: input.rootCollectionID,
                              kind: .light(LightData(kind: .directional, color: [1, 1, 1], intensity: 4, castsShadows: true)))
        input.objects[sun.id] = sun
        input.objectOrder.append(sun.id)
        input.collections[input.rootCollectionID]?.objectIDs.append(sun.id)
        let result = try RealisticTouch.make(objects: ids, in: input, without: [.edges], sceneLook: true, pixels: 64)
        let done = try after(result, input)
        let stone = try XCTUnwrap(done.materials[marble.id])
        XCTAssertNotNil(stone.baseColorTexture)
        XCTAssertNotNil(stone.normalTexture)
        XCTAssertNotNil(stone.metallicRoughnessTexture)
        XCTAssertLessThan(stone.roughnessFactor, 0.25)
        XCTAssertTrue(done.realisticSurfaces)
        XCTAssertTrue(done.environment.postProcess.ssaoEnabled)
        XCTAssertEqual(done.objectOrder, input.objectOrder)
        let lamp = try XCTUnwrap(done.objects[sun.id]?.kind.lightData)
        XCTAssertGreaterThan(lamp.shaping.sunAngleDegrees, 0)
        XCTAssertEqual(lamp.intensity, 4)
        XCTAssertGreaterThan(try XCTUnwrap(done.materials[honey.id]).subsurfaceFactor, 0)
        XCTAssertTrue(try XCTUnwrap(done.materials[pool.id]).isWater)
        XCTAssertGreaterThan(done.environment.waterLight, 0)
        XCTAssertTrue(done.environment.atmosphere.isActive)
        XCTAssertGreaterThan(done.environment.sunShafts, 0)
        XCTAssertTrue(done.environment.postProcess.bloomEnabled)
        XCTAssertEqual(done.materials[neon.id], neon)
        XCTAssertEqual(done.environment.postProcess.toneMapper, .aces)
        XCTAssertNil(try RealisticTouch.make(objects: ids, in: done, sceneLook: true, pixels: 64).command)
    }

    func testDrySceneAndAuthoredSettings() throws {
        let wood = MaterialResource(name: "Water Barrel")
        var (input, ids) = scene([("Barrel", wood)])
        input.environment.atmosphere = .goldenMist
        let unused = MaterialResource(name: "Unused Lamp", emissiveFactor: [8, 1, 1])
        input.materials[unused.id] = unused
        let result = try RealisticTouch.make(objects: ids, in: input, without: [.edges], sceneLook: true, pixels: 64)
        let done = try after(result, input)
        XCTAssertEqual(done.environment.waterLight, 0)
        XCTAssertFalse(done.environment.postProcess.bloomEnabled)
        XCTAssertEqual(done.environment.atmosphere, .goldenMist)
        XCTAssertFalse(try XCTUnwrap(done.materials[wood.id]).isWater)
        XCTAssertEqual(done.objects.values.compactMap { $0.kind.lightData }.count, 1)
    }

    func testWaterInAnEmptySlotDoesNotTurnOtherEmptySlotsIntoWater() throws {
        let (base, ids) = scene([("Water", nil), ("Water Barrel", nil)])
        let result = try RealisticTouch.make(objects: ids, in: base, without: [.edges], sceneLook: true, pixels: 64)
        let done = try after(result, base)
        let slots = try ids.map { id in try XCTUnwrap(done.objects[id]?.kind.meshData?.materialSlots.first ?? nil) }
        XCTAssertTrue(try XCTUnwrap(done.materials[slots[0]]).isWater)
        XCTAssertFalse(try XCTUnwrap(done.materials[slots[1]]).isWater)
        XCTAssertGreaterThan(done.environment.waterLight, 0)
    }
}
