import XCTest
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class LightBakeTests: XCTestCase {
    private struct Scene {
        var doc = DocumentSnapshot.makeEmpty()

        init(sky: Double = 0) throws {
            // The same light from everywhere, so that expected values are easy to tell.
            let data = try HDRILoader.encodeRadianceHDR(width: 16, height: 8, float32RGBA: [Float](repeating: 1, count: 16 * 8 * 4))
            let image = ImageResource(name: "Even.hdr", format: .hdr, width: 16, height: 8, encodedBytes: data)
            doc.images[image.id] = image
            doc.environment.hdriImageID = image.id
            doc.environment.ambientIntensity = sky
        }

        @discardableResult
        mutating func add(_ name: String, _ kind: ObjectKind, at transform: Transform = .init()) -> ObjectID {
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: transform, kind: kind)
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
            return object.id
        }

        mutating func add(_ name: String, _ mesh: MeshHandle, _ material: MaterialResource?, at transform: Transform = .init()) -> ObjectID {
            doc.meshes[mesh.meshID] = mesh
            if let material { doc.materials[material.id] = material }
            return add(name, .mesh(.init(meshID: mesh.meshID, materialSlots: material.map { [$0.id] } ?? [])), at: transform)
        }

        /// Shines straight down.
        mutating func addSun(_ strength: Double) {
            add("Sun", .light(LightData(kind: .directional, intensity: strength)),
                at: Transform(translation: [0, 10, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -90)))
        }
    }

    private let gray = MaterialResource(name: "Gray", baseColorFactor: [0.5, 0.5, 0.5, 1])

    /// Light at world places, read the way a game reads it: through the second UV map.
    private func light(_ doc: DocumentSnapshot, _ id: ObjectID, where wanted: (SIMD3<Double>, SIMD3<Double>) -> Bool) throws -> [Double] {
        let object = try XCTUnwrap(doc.objects[id]), data = try XCTUnwrap(object.kind.meshData), mesh = try XCTUnwrap(doc.meshes[data.meshID])
        let material = try XCTUnwrap(data.materialSlots.first.flatMap { $0 }.flatMap { doc.materials[$0] }), baked = try XCTUnwrap(material.bakedLight)
        let layer = try XCTUnwrap(baked.texture.uvLayerID), canvas = try TexturePaintCanvas(decoding: XCTUnwrap(doc.images[baked.texture.imageID]))
        XCTAssertNotEqual(layer, mesh.renderUVLayerID)
        let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: layer)), world = doc.worldMatrix(objectID: id)
        let display = try mesh.triangulateDisplay().get().displayMesh
        var found = [Double]()
        withExtendedLifetime(display) {
            for i in stride(from: 0, to: display.indices.count, by: 3) {
                let corners = (0..<3).map { Int(display.indices[i + $0]) }
                for weights in [(0.34, 0.33), (0.8, 0.1), (0.1, 0.8), (0.1, 0.1), (0.45, 0.45)] {
                    let w = [weights.0, weights.1, 1 - weights.0 - weights.1]
                    var p = SIMD3<Double>.zero, n = SIMD3<Double>.zero, t = SIMD2<Float>.zero
                    for k in 0..<3 {
                        let v = display.vertices[corners[k]]
                        p += SIMD3(Double(v.position.x), Double(v.position.y), Double(v.position.z)) * w[k]
                        n += SIMD3(Double(v.normal.x), Double(v.normal.y), Double(v.normal.z)) * w[k]
                        t += uv[corners[k]] * Float(w[k])
                    }
                    let q = world * SIMD4(p, 1)
                    guard wanted(SIMD3(q.x, q.y, q.z), n) else { continue }
                    let shade = Float(canvas.pixel(atUV: t).y) / 255
                    found.append(Double(ColorService.sRGBToLinear(shade)) * baked.strength)
                }
            }
        }
        XCTAssertFalse(found.isEmpty)
        return found
    }

    private func bake(_ scene: Scene, _ ids: [ObjectID], samples: Int = 64, bounces: Int = 0) throws -> (LightBakeResult, DocumentSnapshot) {
        let made = try LightBaker.bake(ids, settings: LightBakeSettings(size: 128, samples: samples, bounces: bounces), in: scene.doc)
        return (made, try DocumentReducer.apply(command: made.command, to: scene.doc, selection: SelectionState()).get().snapshot)
    }

    func testCutoutsKeepCoincidentBakedShadowsAndEmission() throws {
        let hole = MaterialResource(name: "Hole", baseColorFactor: [1, 1, 1, 0.25], alphaMode: .mask(cutoff: 0.5))
        let roof = MaterialResource(name: "Roof", emissiveFactor: [0.75, 0.5, 0.25])
        let panel = MeshHandle.plane(width: 16, depth: 16)
        let down = Transform(translation: [0, 1, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: 180))
        var base = try Scene()
        let floor = base.add("Floor", MeshHandle.plane(width: 2, depth: 2), gray)
        func readings(_ sheets: [MaterialResource]) throws -> [Double] {
            var scene = base
            for sheet in sheets { _ = scene.add(sheet.name, panel, sheet, at: down) }
            scene.addSun(.pi)
            let settings = LightBakeSettings(size: 64, samples: 4, bounces: 0)
            let made = try LightBaker.bake([floor], settings: settings, in: scene.doc)
            let after = try DocumentReducer.apply(command: made.command, to: scene.doc, selection: SelectionState()).get().snapshot
            return try light(after, floor, where: { _, _ in true })
        }
        let open = try readings([]), covered = try readings([roof])
        XCTAssertTrue(open.allSatisfy { abs($0 - 1) < 0.01 })
        XCTAssertTrue(covered.allSatisfy { $0 > 0.3 && $0 < 0.51 })
        XCTAssertEqual(try readings([hole]), open)
        XCTAssertEqual(try readings([hole, roof]), covered)
        XCTAssertEqual(try readings([roof, hole]), covered)
    }

    func testMaskedGapsDoNotConsumeBakedShadowSteps() throws {
        var scene = try Scene()
        scene.addSun(.pi)
        let point = LightBakePoint(position: .zero, normal: [0, 1, 0], face: [0, 1, 0], spacing: 0.01)
        func direct() throws -> Float {
            let packet = SceneEvaluator().evaluate(snapshot: scene.doc, frame: 0, quality: .full)
            return try LightTracer(packet).light(on: [point], samples: 1, bounces: 0)[0].x
        }
        let sheet = MeshHandle.plane(width: 4, depth: 4)
        let mask = MaterialResource(name: "Mask", baseColorFactor: [1, 1, 1, 0.5], alphaMode: .mask(cutoff: 0.5))
        let tinted = try sheet.addingColorLayer(name: "Alpha", colors: .init(repeating: [1, 1, 1, 0.5], count: sheet.cornerCount))
        for i in 1...17 {
            _ = scene.add("Gap", tinted, mask, at: Transform(translation: [0, Double(i), 0]))
        }
        XCTAssertEqual(try direct(), 1, accuracy: 0.001)
        // The same material without vertex paint is exactly at cutoff and blocks the lamp.
        _ = scene.add("Stop", MeshHandle.plane(width: 4, depth: 4), mask, at: Transform(translation: [0, 18, 0]))
        XCTAssertEqual(try direct(), 0)
    }

    func testSunAndShadowHaveTheStrengthTheyShould() throws {
        var scene = try Scene()
        scene.addSun(Double.pi)
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -0.5, 0], scale: [8, 1, 8]))
        let box = scene.add("Box", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, 2, 0]))
        let (result, after) = try bake(scene, [floor, box])
        XCTAssertEqual(result.objectIDs, [floor, box])
        XCTAssertEqual(result.materialIDs.count, 1, "Both show one material, and share one image.")
        for value in try light(after, floor, where: { p, n in n.y > 0.9 && max(abs(p.x), abs(p.z)) > 1 }) { XCTAssertEqual(value, 1, accuracy: 0.03) }
        for value in try light(after, floor, where: { _, n in n.y < 0.9 }) { XCTAssertLessThan(value, 0.02) }
        for value in try light(after, box, where: { _, n in n.y > 0.9 }) { XCTAssertEqual(value, 1, accuracy: 0.03) }
        // Colors keep their map.
        let mesh = try XCTUnwrap(after.objects[floor]?.kind.meshData.flatMap { after.meshes[$0.meshID] })
        XCTAssertEqual(mesh.renderUVLayerID, scene.doc.objects[floor]?.kind.meshData.flatMap { scene.doc.meshes[$0.meshID] }?.renderUVLayerID)
    }

    /// A lamp with a size counts by its size, as in the view.
    func testAreaLampsMatchTheView() throws {
        var scene = try Scene()
        let size = 0.2, height = 3.0
        scene.add("Lamp", .light(LightData(kind: .area(width: size, height: size), intensity: .pi * height * height / (size * size))),
                  at: Transform(translation: [0, height, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -90)))
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -0.5, 0], scale: [4, 1, 4]))
        let after = try bake(scene, [floor]).1
        var expected = [Double]()
        let values = try light(after, floor, where: { p, n in
            guard n.y > 0.9 else { return false }
            let fall = height * height / (height * height + p.x * p.x + p.z * p.z)
            expected.append(fall * fall)
            return true
        })
        for (value, right) in zip(values, expected) { XCTAssertEqual(value, right, accuracy: 0.04) }
    }

    /// The shadow of a wall has an edge as wide as the sun or bulb makes it, and a lamp leaves out what it should.
    func testSoftLampsAndReach() throws {
        let down = Transform(translation: [0, 10, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -90))
        /// Compares a floor below the edge of a roof, 2 meters up, with a calculated shadow.
        func check(_ light: LightData, _ expected: (Double) -> Double) throws {
            for width in [0.9, 6.0] {
                var scene = try Scene(), places = [Double]()
                scene.add("Lamp", .light(light), at: down)
                let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -0.5, 0], scale: [width, 1, 0.9]))
                _ = scene.add("Roof", MeshHandle.cube(size: .one), gray, at: Transform(translation: [-10, 2, 0], scale: [20, 0.002, 20]))
                let values = try self.light(bake(scene, [floor], samples: 256).1, floor) { p, n in
                    guard n.y > 0.9 else { return false }
                    places.append(p.x)
                    return true
                }
                // An image point of the large floor is about 15 centimeters wide, too wide for the edge itself.
                for (x, value) in zip(places, values) where abs(x) > (width < 1 ? 0.03 : 0.6) { XCTAssertEqual(value, expected(x), accuracy: 0.06, "\(x)") }
                if width < 1 { XCTAssertGreaterThan(places.filter { abs($0) < 0.3 }.count, 3) }
            }
        }
        let radius = 2 * tan(10 * Double.pi / 180)
        try check(LightData(kind: .directional, intensity: .pi)) { $0 > 0 ? 1 : 0 }
        // The roof hides a slice of the round sun.
        try check(LightData(kind: .directional, intensity: .pi, shaping: .init(sunAngleDegrees: 20))) { x in
            let t = min(1, max(-1, x / radius))
            return 0.5 + (t * (1 - t * t).squareRoot() + asin(t)) / .pi
        }

        var scene = try Scene()
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -0.5, 0], scale: [4, 1, 4]))
        let other = scene.add("Other", MeshHandle.cube(size: .one), gray, at: Transform(translation: [5, -0.5, 0], scale: [4, 1, 4]))
        scene.add("Sun", .light(LightData(kind: .directional, intensity: .pi, shaping: .init(reach: .except([other])))), at: down)
        let after = try bake(scene, [floor, other]).1
        for value in try self.light(after, floor, where: { _, n in n.y > 0.9 }) { XCTAssertEqual(value, 1, accuracy: 0.03) }
        for value in try self.light(after, other, where: { _, n in n.y > 0.9 }) { XCTAssertLessThan(value, 0.02) }
    }

    /// A smooth shape shows no step where one piece of its map ends and the next begins.
    func testLightGoesOnAcrossTheBordersOfTheMap() throws {
        var scene = try Scene()
        // Lamps close to the surface and off its axes, so that the light changes a lot from one image point to the next.
        for place in [SIMD3<Double>(1.3, 0.2, 0.25), [-1.3, -0.2, 0.25], [0.25, 0.2, 1.3], [0.25, -0.2, -1.3]] {
            scene.add("Lamp", .light(LightData(kind: .point, intensity: 1)), at: Transform(translation: place))
        }
        let ball = scene.add("Ball", MeshHandle.uvSphere(radius: 1, segments: 48), gray)
        func steps(_ smooths: Bool) throws -> (mean: Double, most: Double) {
            let made = try LightBaker.bake([ball], settings: LightBakeSettings(size: 64, samples: 8, bounces: 0, smooths: smooths), in: scene.doc)
            let doc = try DocumentReducer.apply(command: made.command, to: scene.doc, selection: SelectionState()).get().snapshot
            let data = try XCTUnwrap(doc.objects[ball]?.kind.meshData), mesh = try XCTUnwrap(doc.meshes[data.meshID])
            let baked = try XCTUnwrap(data.materialSlots.first.flatMap { $0 }.flatMap { doc.materials[$0] }?.bakedLight)
            let uv = try XCTUnwrap(mesh.uvCoordinates(layerID: XCTUnwrap(baked.texture.uvLayerID))), canvas = try TexturePaintCanvas(decoding: XCTUnwrap(doc.images[baked.texture.imageID]))
            func shade(_ at: SIMD2<Float>) -> Double {
                // Between pixels as the graphics chip reads them.
                let size = SIMD2(Float(canvas.width), Float(canvas.height)), p = at * size - 0.5, low = p.rounded(.down), t = p - low
                func pixel(_ x: Float, _ y: Float) -> Double {
                    Double(ColorService.sRGBToLinear(Float(canvas.pixel(atUV: (low + SIMD2(x + 0.5, y + 0.5)) / size).y) / 255)) * baked.strength
                }
                let (x, y) = (Double(t.x), Double(t.y))
                return (pixel(0, 0) * (1 - x) + pixel(1, 0) * x) * (1 - y) + (pixel(0, 1) * (1 - x) + pixel(1, 1) * x) * y
            }
            struct Side: Hashable { let a: UInt64, b: UInt64 }
            var first = [Side: (SIMD2<Float>, SIMD2<Float>)](), apart = [Double]()
            withExtendedLifetime(mesh) {
                for face in mesh.faces {
                    let start = Int(face.cornerStart), count = Int(face.cornerCount)
                    for i in 0..<count {
                        let c = start + i, d = start + (i + 1) % count, a = mesh.corners[c].vertexID, b = mesh.corners[d].vertexID
                        if let other = first[Side(a: b, b: a)] {
                            guard simd_distance(other.0, uv[d]) + simd_distance(other.1, uv[c]) > 1e-4 else { continue }
                            apart.append(abs(shade((other.0 + other.1) / 2) - shade((uv[c] + uv[d]) / 2)))
                        } else { first[Side(a: a, b: b)] = (uv[c], uv[d]) }
                    }
                }
            }
            XCTAssertGreaterThan(apart.count, 20, "The ball needs several pieces.")
            return (apart.reduce(0, +) / Double(apart.count), apart.max() ?? 0)
        }
        let plain = try steps(false), joined = try steps(true)
        XCTAssertLessThan(joined.mean, plain.mean / 2)
        XCTAssertLessThan(joined.most, plain.most / 2)
    }

    /// Under a sky that is the same everywhere, a shape without hollows gets all of it, and a corner gets less.
    func testSkyLightAndSoftCorners() throws {
        var scene = try Scene(sky: 1)
        let box = scene.add("Box", MeshHandle.cube(size: .one), gray)
        let alone = try bake(scene, [box]).1
        for value in try light(alone, box, where: { _, _ in true }) { XCTAssertEqual(value, 1, accuracy: 0.03) }
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -1, 0], scale: [8, 1, 8]))
        let corner = try bake(scene, [floor, box], samples: 256)
        // A wall that stands on a large black floor sees half of the sky.
        for value in try light(corner.1, box, where: { p, n in abs(n.y) < 0.1 && p.y < -0.2 }) { XCTAssertEqual(value, 0.5, accuracy: 0.12) }
        let bright = try bake(scene, [floor, box], samples: 256, bounces: 4)
        let less = try light(corner.1, box, where: { _, n in abs(n.y) < 0.1 }), more = try light(bright.1, box, where: { _, n in abs(n.y) < 0.1 })
        XCTAssertGreaterThan(more.reduce(0, +), less.reduce(0, +) * 1.2, "The floor sends light back up.")
    }

    func testCopiesGetLightOfTheirOwnAndOthersKeepTheirLook() throws {
        var scene = try Scene()
        scene.addSun(Double.pi)
        let mesh = MeshHandle.cube(size: .one)
        let low = scene.add("Low", mesh, gray), high = scene.add("High", mesh, gray, at: Transform(translation: [0, 3, 0])), other = scene.add("Other", mesh, gray, at: Transform(translation: [9, 0, 0]))
        let (result, after) = try bake(scene, [low, high])
        XCTAssertTrue(result.notes.contains { $0.contains("meshes of their own") }, "\(result.notes)")
        for value in try light(after, low, where: { _, n in n.y > 0.9 }) { XCTAssertLessThan(value, 0.02) }
        for value in try light(after, high, where: { _, n in n.y > 0.9 }) { XCTAssertEqual(value, 1, accuracy: 0.03) }
        XCTAssertEqual(after.objects[other], scene.doc.objects[other])
        XCTAssertNil(after.materials[gray.id]?.bakedLight)
        XCTAssertEqual(after.materials[result.materialIDs[0]]?.name, "Gray Lit")

        // A second bake replaces the first one, and removing it takes the map along.
        var again = scene
        again.doc = after
        let twice = try bake(again, [low, high]).1
        let count = { (doc: DocumentSnapshot, id: ObjectID) in doc.objects[id]?.kind.meshData.flatMap { doc.meshes[$0.meshID] }?.uvLayers.count }
        XCTAssertEqual(count(twice, low), count(after, low))
        XCTAssertEqual(twice.materials.count, after.materials.count)
        let plain = try DocumentReducer.apply(command: LightBaker.removal([low, high], in: twice), to: twice, selection: SelectionState()).get().snapshot
        XCTAssertEqual(count(plain, low), count(scene.doc, low))
        XCTAssertTrue(plain.materials.values.allSatisfy { $0.bakedLight == nil })
        XCTAssertThrowsError(try LightBaker.removal([low], in: plain))
    }

    /// The view shows color times light, with the lamps of the scene off.
    @MainActor
    func testTheViewShowsWhatAGameShows() throws {
        var scene = try Scene()
        scene.addSun(Double.pi)
        let green = MaterialResource(name: "Green", baseColorFactor: [0.1, 0.6, 0.2, 1], roughnessFactor: 1)
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), green, at: Transform(translation: [0, -0.5, 0], scale: [8, 1, 8]))
        let box = scene.add("Box", MeshHandle.cube(size: .one), green, at: Transform(translation: [0, 2, 0]))
        scene.add("Camera", .camera(CameraData()), at: Transform(translation: [6, 6, 0], rotation: Quatd(axis: [0, 1, 0], angleDegrees: 90) * Quatd(axis: [1, 0, 0], angleDegrees: -45)))
        var after = try bake(scene, [floor, box]).1
        // Without any lamp the baked light must still be there.
        for id in after.objectOrder where after.objects[id]?.name == "Sun" { after.objects[id]?.renderVisible = false }
        let packet = SceneEvaluator().evaluate(snapshot: after, frame: 0, quality: .full), renderer = try OffscreenRenderer()
        let dark = try renderer.renderDiagnosticLinear(packet: packet, width: 128, height: 128, mode: .none)
        let baked = try renderer.renderDiagnosticLinear(packet: packet, width: 128, height: 128, mode: .none, bakedLight: true)
        XCTAssertLessThan(dark.map(\.y).max() ?? 1, 0.3)
        let lit = baked.filter { abs($0.x - 0.1) < 0.01 && abs($0.y - 0.6) < 0.03 && abs($0.z - 0.2) < 0.015 }
        XCTAssertGreaterThan(lit.count, 1500, "The sunny floor has its own color.")
        XCTAssertTrue(baked.contains { $0.y < 0.02 }, "The shadow is there too.")
    }

    /// The faster shader for plain surfaces knows no baked light, so a plain color with nothing but a light image must not get it.
    @MainActor
    func testAPlainColorKeepsItsBakedLight() throws {
        var scene = try Scene()
        scene.addSun(Double.pi)
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray, at: Transform(translation: [0, -0.5, 0], scale: [8, 1, 8]))
        scene.add("Camera", .camera(CameraData()), at: Transform(translation: [0, 6, 0], rotation: Quatd(axis: [1, 0, 0], angleDegrees: -90)))
        var after = try bake(scene, [floor]).1
        for id in after.objectOrder where after.objects[id]?.name == "Sun" { after.objects[id]?.renderVisible = false }
        let id = try XCTUnwrap(after.objects[floor]?.kind.meshData?.materialSlots.first.flatMap { $0 }), material = try XCTUnwrap(after.materials[id])
        XCTAssertNotNil(material.bakedLight)
        XCTAssertNil(material.baseColorTexture)
        let renderer = try OffscreenRenderer()
        // A clear coat too thin to see takes the full shader in any case.
        let pictures = try [0, 5e-6].map { coat in
            after.materials[id]?.clearcoatFactor = coat
            let packet = SceneEvaluator().evaluate(snapshot: after, frame: 0, quality: .full)
            return try renderer.renderDiagnosticLinear(packet: packet, width: 64, height: 64, mode: .none, bakedLight: true)
        }
        XCTAssertGreaterThan(pictures[0][64 * 32 + 32].y, 0.1, "The floor is lit.")
        XCTAssertLessThan(zip(pictures[0], pictures[1]).map { abs($0.y - $1.y) }.max() ?? 1, 0.002)
    }

    /// Real size pictures and baked light can be on one material, and each keeps its own numbers.
    func testRealSizeAndBakedLightStayApart() throws {
        var scene = try Scene()
        scene.addSun(2)
        let floor = scene.add("Floor", MeshHandle.cube(size: .one), gray)
        var doc = try bake(scene, [floor]).1
        let id = try XCTUnwrap(doc.objects[floor]?.kind.meshData?.materialSlots.first.flatMap { $0 }), light = try XCTUnwrap(doc.materials[id]?.bakedLight)
        func layout() throws -> SurfaceMapUniforms {
            let maps = try SurfaceMaps(packet: SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full), cache: OffscreenRenderer().cache)
            return try XCTUnwrap(maps.layouts.first { $0.key.material == id }?.value)
        }
        let plain = try layout()
        XCTAssertEqual(plain.closure.w, 0)
        XCTAssertEqual(Float(bitPattern: plain.light.y), Float(light.strength))
        doc.materials[id]?.baseColorTexture = TextureBinding(imageID: light.texture.imageID)
        doc.materials[id]?.realSize = RealSize(meters: 1)
        let sized = try layout()
        XCTAssertGreaterThan(sized.closure.w, 0)
        XCTAssertEqual(sized.light, plain.light)
    }

    func testRefusals() throws {
        var scene = try Scene()
        let box = scene.add("Box", MeshHandle.cube(size: .one), nil)
        XCTAssertThrowsError(try LightBaker.bake([], settings: .init(), in: scene.doc))
        XCTAssertThrowsError(try LightBaker.bake([box], settings: .init(size: 100_000), in: scene.doc))
        let dark = try bake(scene, [box]).0
        XCTAssertTrue(dark.notes.contains { $0.contains("No light") }, "\(dark.notes)")
        // Many tiny pieces beside a large one get few points each, which is no reason to refuse.
        var crowd = try Scene()
        var ids = [crowd.add("Wall", MeshHandle.cube(size: [40, 40, 1]), nil)]
        for i in 0..<12 { ids.append(crowd.add("Olive \(i)", MeshHandle.uvSphere(radius: 0.05, segments: 16), nil, at: Transform(translation: [Double(i), 0, 2]))) }
        XCTAssertEqual(try bake(crowd, ids, samples: 1).0.objectIDs.count, 13)
        // The wall is far larger, but the small ones get more points for each meter.
        let room = try bake(crowd, ids, samples: 1).1
        func density(_ id: ObjectID) throws -> Double {
            let data = try XCTUnwrap(room.objects[id]?.kind.meshData), mesh = try XCTUnwrap(room.meshes[data.meshID])
            let layer = try XCTUnwrap(data.materialSlots.first.flatMap { $0 }.flatMap { room.materials[$0] }?.bakedLight?.texture.uvLayerID)
            let layout = try SurfaceWearSampler(mesh: mesh.settingRenderUVLayer(layer)).layout()
            return (layout.mapArea / layout.surfaceArea).squareRoot()
        }
        XCTAssertEqual(try density(ids[1]) / density(ids[0]), 4, accuracy: 0.4)
        // Both halves of a mirrored shape would show one light.
        if case .mesh(var data)? = crowd.doc.objects[ids[1]]?.kind {
            data.modifiers = [ModifierSpec(name: "Twin", kind: .array(count: 3, offset: [1, 0, 0], rotationDegrees: .zero, scale: .one))]
            crowd.doc.objects[ids[1]]?.kind = .mesh(data)
        }
        XCTAssertEqual(LightBaker.misfits(ids, in: crowd.doc).map(\.reason), ["apply ‘Twin’ first"])
        XCTAssertThrowsError(try bake(crowd, ids, samples: 1))
        scene.doc.objects[box]?.locked = true
        XCTAssertThrowsError(try LightBaker.bake([box], settings: .init(), in: scene.doc))
    }

    /// Points show the same light as an image where they are close enough, keep painted colors, and only show in the game view.
    func testPointsShowTheSameAsAnImage() throws {
        var scene = try Scene(sky: 0.5)
        scene.addSun(2)
        let paint = SIMD4<Float>(0.8, 0.4, 0.2, 1), paper = MaterialResource(name: "Paper", baseColorFactor: .one, roughnessFactor: 1)
        var ball = MeshHandle.uvSphere(radius: 1, segments: 48)
        ball = try ball.addingColorLayer(name: "Paint", colors: [SIMD4<Float>](repeating: paint, count: ball.cornerCount))
        let id = scene.add("Ball", ball, paper)
        scene.add("Camera", .camera(CameraData()), at: Transform(translation: [0, 0, 5]))
        let settings = LightBakeSettings(size: 256, samples: 128, bounces: 0)
        let made = try LightBaker.bakePoints([id], settings: settings, in: scene.doc)
        XCTAssertTrue(made.notes.isEmpty, "\(made.notes)")
        let points = try DocumentReducer.apply(command: made.command, to: scene.doc, selection: SelectionState()).get().snapshot
        let image = try DocumentReducer.apply(command: LightBaker.bake([id], settings: settings, in: scene.doc).command, to: scene.doc, selection: SelectionState()).get().snapshot
        let renderer = try OffscreenRenderer()
        func picture(_ doc: DocumentSnapshot, game: Bool) throws -> [SIMD4<Float>] {
            try renderer.renderDiagnosticLinear(packet: SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full), width: 96, height: 96, mode: .none, bakedLight: game)
        }
        let a = try picture(points, game: true), b = try picture(image, game: true)
        let apart = zip(a, b).map { abs($0.x - $1.x) + abs($0.y - $1.y) + abs($0.z - $1.z) }.reduce(0, +) / Float(a.count * 3)
        XCTAssertLessThan(apart, 0.01)
        XCTAssertGreaterThan(a.map(\.x).max() ?? 0, 0.5, "The upper side is lit.")
        XCTAssertEqual(try picture(points, game: false), try picture(scene.doc, game: false), "The lamps of the scene do not light it twice.")
        // It comes from the points and not from the lamps.
        func dark(_ doc: DocumentSnapshot) -> DocumentSnapshot {
            var doc = doc
            for id in doc.objectOrder where doc.objects[id]?.name == "Sun" { doc.objects[id]?.renderVisible = false }
            doc.environment.ambientIntensity = 0
            return doc
        }
        XCTAssertLessThan(try picture(dark(scene.doc), game: true).map(\.x).max() ?? 1, 0.3)
        XCTAssertEqual(try picture(dark(points), game: true).map(\.x).max() ?? 0, a.map(\.x).max() ?? 1, accuracy: 0.01)
    }
}
