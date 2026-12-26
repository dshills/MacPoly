import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Fire lights its surroundings in the quick views. All but the last tests need no graphics chip.
final class FireLightTests: XCTestCase {
    /// A flame about 0.9 m tall in a box of 1.8 × 2.6 × 1.8 m. It leans to one side, and burns taller and hotter in the second frame.
    private static let flame = Result {
        try VolumeBake.synthetic(dimensions: [36, 52, 36], frameCount: 3) { frame, q in
            let tall = [0.3, 0.42, 0.36][frame], x = q.x - 0.5 - 0.25 * q.y, z = q.z - 0.5, up = q.y / tall
            guard up < 1 else { return (max(0, 0.4 - 8 * (x * x + z * z)), 0, 0) }
            let wide = 0.13 * (1 - 0.7 * up), core = max(0, 1 - (x * x + z * z) / (wide * wide))
            return (0.3 * core, core * (1 - 0.4 * up) * [0.85, 1, 0.9][frame], min(1, 2 * core))
        }
    }

    private func fire(_ look: VolumeLook = VolumeLook(for: .fire), at place: SIMD3<Double> = [0, 1.3, 0], scale: Double = 1, frame: Double = 0, shown: Bool = true,
                      baked: Bool = true) throws -> EvaluatedVolume {
        let world = Transform(translation: place, scale: SIMD3(repeating: scale)).matrix
        return EvaluatedVolume(objectID: ObjectID(), world: world, volume: SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8], look: look),
                               bake: baked ? try Self.flame.get() : nil, frame: frame, seconds: frame / 24, viewportVisible: shown, renderVisible: shown)
    }

    private func packet(_ fires: [EvaluatedVolume], calibrated: Bool = false) -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        scene.calibratedLighting = calibrated
        let empty = SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
        return RenderPacket(documentID: empty.documentID, documentRevision: 0, packetSerial: 1, evaluatedTick: 0, clipID: nil, quality: .full,
                            cameraPositionWorld: empty.cameraPositionWorld, activeCamera: empty.activeCamera, lights: empty.lights, environment: empty.environment,
                            calibratedLighting: calibrated, meshes: [:], instances: [], pickIDToObjectID: [:], materials: [:], images: [:],
                            sceneBounds: .empty, hasBlockingErrors: false, diagnostics: [], stats: empty.stats, evaluatedPose: empty.evaluatedPose, volumes: fires)
    }

    private func lamps(_ fires: [EvaluatedVolume], behind: Int = 0, calibrated: Bool = false) -> [LightUniform] {
        var lights = [LightUniform](repeating: LightUniform(intensity: 1), count: behind)
        FireLight.add(to: &lights, packet: packet(fires, calibrated: calibrated), forRender: true)
        XCTAssertEqual(lights.prefix(behind).count { $0.colorAndIntensity.w == 1 && $0.spotParams.z == 0 }, behind, "The lights of the scene go first.")
        return Array(lights.dropFirst(behind))
    }

    private func power(_ lamps: [LightUniform]) -> SIMD3<Double> {
        lamps.reduce(.zero) { $0 + SIMD3<Double>($1.colorAndIntensity.xyz) * Double($1.colorAndIntensity.w) }
    }

    private func place(_ lamp: LightUniform, _ packet: RenderPacket) -> SIMD3<Double> { SIMD3<Double>(lamp.positionAndKind.xyz) + packet.cameraPositionWorld }

    /// Light on level ground, as the shaders add it up.
    private func ground(_ lamps: [LightUniform], at point: SIMD3<Double>, _ packet: RenderPacket) -> SIMD3<Double> {
        lamps.reduce(.zero) { sum, lamp in
            let way = place(lamp, packet) - point, square = simd_length_squared(way)
            return sum + SIMD3<Double>(lamp.colorAndIntensity.xyz) * Double(lamp.colorAndIntensity.w) * max(0, way.y / square.squareRoot()) / (square + Double(lamp.spotParams.w))
        }
    }

    /// The same light from the flames themselves, with rays through the box as the path tracer follows them.
    private func traced(_ packet: RenderPacket, at point: SIMD3<Double>) throws -> SIMD3<Double> {
        let tracer = try XCTUnwrap(try CPUVolumeTracer(packet: packet)), box = packet.volumes[0].worldBounds, middle = box.center
        let away = simd_normalize(SIMD3(middle.x - point.x, 0, middle.z - point.z)), side = SIMD3(-away.z, 0, away.x)
        let wide = box.diagonal, columns = 120, rows = 160, cell = wide / Double(columns) * box.extents.y * 1.4 / Double(rows)
        var random: UInt32 = 1, sum = SIMD3<Double>.zero
        for row in 0..<rows { for column in 0..<columns {
            let target = SIMD3(middle.x, box.min.y, middle.z) + side * (((Double(column) + 0.5) / Double(columns) - 0.5) * wide)
                + SIMD3(0, (Double(row) + 0.5) / Double(rows) * box.extents.y * 1.4, 0)
            let way = target - point, far = simd_length(way), direction = way / far
            // Smoke passes a part of the light on in new directions.
            var from = SIMD3<Float>(point), heading = SIMD3<Float>(direction), weight = SIMD3<Float>.one, light = SIMD3<Float>.zero
            for _ in 0..<12 {
                let hit = tracer.travel(smooth: false, origin: from, direction: heading, limit: 1e6, random: &random, away: 1)
                light += weight * hit.glow
                guard hit.index >= 0 else { break }
                weight *= tracer.color(hit.index)
                from += heading * hit.distance
                heading = tracer.turn(hit.index, heading, random: &random)
            }
            sum += SIMD3<Double>(light) * max(0, direction.y) * abs(simd_dot(direction, away)) / (far * far) * cell
        } }
        return sum
    }

    func testLampsSitInTheFlamesAndMoveWithThem() throws {
        let still = try fire(), scene = packet([still]), found = lamps([still])
        XCTAssertEqual(found.count, 3)
        let places = found.map { place($0, scene) }
        XCTAssertEqual(places.map(\.y), places.map(\.y).sorted(), "From the bottom to the top.")
        for p in places {
            XCTAssertTrue((0.05...0.8).contains(p.y), "\(p)")
            // The flame leans to the right by a quarter of its height, in a box that is 1.8 m wide.
            XCTAssertEqual(p.x, 0.25 * p.y / 2.6 * 1.8, accuracy: 0.03, "\(p)")
            XCTAssertEqual(p.z, 0, accuracy: 0.03, "\(p)")
        }
        for lamp in found {
            XCTAssertEqual(lamp.spotParams.z, -1, "It belongs to the first volume.")
            XCTAssertTrue((0.05...0.4).contains(lamp.spotParams.w.squareRoot()), "About as wide as the flame: \(lamp.spotParams.w)")
        }
        let moved = try fire(at: [2, 1.3, -1]), after = lamps([moved]), scene2 = packet([moved])
        for (a, b) in zip(found, after) {
            XCTAssertLessThan(simd_distance(place(a, scene) + SIMD3(2, 0, -1), place(b, scene2)), 1e-5)
            XCTAssertEqual(a.colorAndIntensity, b.colorAndIntensity)
        }
    }

    func testGroundIsAsBrightAndAsOrangeAsUnderTheFlames() throws {
        for (scale, detail) in [(1.0, 0.55), (1, 0), (2, 0.55)] {
            var look = VolumeLook(for: .fire)
            look.flameDetail = detail
            let fire = try fire(look, at: [0, 1.3 * scale, 0], scale: scale), scene = packet([fire]), lamps = lamps([fire])
            for far in [0.7, 1.4, 2.8] {
                let point = SIMD3(0, 0, far * scale), found = ground(lamps, at: point, scene), real = try traced(scene, at: point)
                print(String(format: "FIRELIGHT scale %.0f detail %.2f at %.1f m: %.4f and traced %.4f, green to red %.3f and %.3f", scale, detail, far * scale,
                             found.x, real.x, found.y / found.x, real.y / real.x))
                XCTAssertEqual(found.x / real.x, 1, accuracy: 0.25, "scale \(scale), detail \(detail), \(far) m away")
                XCTAssertEqual(found.y / found.x, real.y / real.x, accuracy: 0.03, "scale \(scale), detail \(detail), \(far) m away")
            }
        }
    }

    func testColorAndStrengthFollowTheLook() throws {
        func light(_ change: (inout VolumeLook) -> Void) throws -> SIMD3<Double> {
            var look = VolumeLook(for: .fire)
            change(&look)
            return power(lamps([try fire(look)]))
        }
        let usual = try light { _ in }, hot = try light { $0.temperature = 6_000 }
        XCTAssertGreaterThan(usual.x, usual.y * 2)
        XCTAssertGreaterThan(usual.y, usual.z * 2)
        XCTAssertGreaterThan(hot.z / hot.x, usual.z / usual.x * 3, "Hotter flames are whiter.")
        for (factor, change) in [(2.0, { (l: inout VolumeLook) in l.glow *= 2 }), (0.5, { $0.firelight = 0.5 })] as [(Double, (inout VolumeLook) -> Void)] {
            XCTAssertLessThan(simd_length(try light(change) - usual * factor), simd_length(usual) * 1e-5)
        }
        for change in [{ $0.glow = 0 }, { $0.firelight = 0 }] as [(inout VolumeLook) -> Void] { XCTAssertEqual(try light(change), .zero) }
        // A calibrated lamp states its light in all directions together.
        XCTAssertLessThan(simd_length(power(lamps([try fire()], calibrated: true)) - usual * 4 * .pi), simd_length(usual) * 1e-3)
    }

    func testLightFlickersWithTheBakeAndIsTheSameEveryTime() throws {
        func at(_ frame: Double) throws -> [LightUniform] { lamps([try fire(frame: frame)]) }
        func strength(_ frame: Double) throws -> Double { power(try at(frame)).x }
        let low = try strength(0), high = try strength(1), between = try strength(0.5)
        XCTAssertGreaterThan(high, low * 1.2)
        XCTAssertEqual(between, (low + high) / 2, accuracy: (high - low) * 0.01)
        XCTAssertEqual(try strength(-5), low, "Before the bake it stays as in its first frame.")
        XCTAssertEqual(try strength(50), try strength(2), "And after it as in its last.")
        let bake = try Self.flame.get(), medium = try XCTUnwrap(try fire(frame: 1).medium(origin: .zero))
        let fresh = (0..<2).map { _ in FireLight.measure(bake, frame: 1, foot: 5, medium: medium, sides: [1.8, 2.6, 1.8], count: 3) }
        XCTAssertEqual(fresh[0].count, 3)
        XCTAssertEqual(fresh[0], fresh[1])
        XCTAssertEqual(try at(1).count, 3)
        for (a, b) in zip(try at(1), try at(1)) {
            XCTAssertEqual([a.positionAndKind, a.colorAndIntensity, a.spotParams], [b.positionAndKind, b.colorAndIntensity, b.spotParams])
        }
    }

    /// The first look at a fire on the canvas prepares its whole bake in the background, and gives the same light.
    func testCanvasPreparesTheOtherFramesInTheBackground() async throws {
        let bake = try VolumeBake.synthetic(dimensions: [20, 24, 20], frameCount: 12) { frame, q in (0, 0.9 - 0.01 * Double(frame), q.y < 0.4 ? 0.8 : 0) }
        func at(_ frame: Int) -> EvaluatedVolume {
            EvaluatedVolume(objectID: ObjectID(), world: matrix_identity_double4x4, volume: SceneVolume(kind: .fire, size: [1, 1.2, 1]), bake: bake, frame: Double(frame), seconds: 0)
        }
        let sides = SIMD3<Float>(1, 1.2, 1)
        func known() -> Int { (0..<12).count { FireLight.isKnown(at($0).fireKey(bake, $0, 3, sides)) } }
        _ = at(5).fireLights(3, sides: [1, 1.2, 1])
        XCTAssertEqual(known(), 1, "A finished picture needs only its own frame.")
        _ = at(6).fireLights(3, sides: [1, 1.2, 1], ahead: true)
        // As long as a busy Mac may need. It ends as soon as they are there.
        let limit = ContinuousClock.now + .seconds(180)
        while known() < 12, ContinuousClock.now < limit { try await Task.sleep(for: .milliseconds(50)) }
        XCTAssertEqual(known(), 12)
        XCTAssertEqual(at(9).fireLights(3, sides: [1, 1.2, 1]).count, 3)
    }

    func testOnlyBurningVisibleFiresGiveLight() throws {
        XCTAssertTrue(lamps([]).isEmpty)
        XCTAssertTrue(lamps([try fire(shown: false)]).isEmpty)
        XCTAssertTrue(lamps([try fire(baked: false)]).isEmpty)
        var smoke = VolumeLook()
        smoke.firelight = 1
        let gray = EvaluatedVolume(objectID: ObjectID(), world: matrix_identity_double4x4, volume: SceneVolume(kind: .smoke, size: [1.8, 2.6, 1.8], look: smoke),
                                   bake: try Self.flame.get())
        XCTAssertTrue(lamps([gray]).isEmpty)
        XCTAssertEqual(lamps([gray, try fire()]).map(\.spotParams.z), [-2, -2, -2], "Each lamp knows which of the volumes it belongs to.")
        for squeezed in [SIMD3<Double>(0, 1, 1), SIMD3(repeating: 1e-200), SIMD3(repeating: 1e200)] {
            let world = Transform(scale: squeezed).matrix
            for lamp in lamps([EvaluatedVolume(objectID: ObjectID(), world: world, volume: SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8]), bake: try Self.flame.get())]) {
                for part in [lamp.positionAndKind, lamp.colorAndIntensity, lamp.spotParams] {
                    XCTAssertTrue((0..<4).allSatisfy { part[$0].isFinite }, "\(squeezed)")
                }
            }
        }
    }

    func testSceneLightsGoFirstAndFiresShareTheRest() throws {
        func owners(_ fires: Int, behind: Int) throws -> [Int] {
            lamps(try (0..<fires).map { try fire(at: [Double($0) * 3, 1.3, 0]) }, behind: behind).map { Int(-$0.spotParams.z) }
        }
        XCTAssertEqual(try owners(1, behind: 13), [1, 1, 1])
        XCTAssertEqual(try owners(1, behind: 15), [1])
        XCTAssertEqual(try owners(1, behind: 16), [])
        XCTAssertEqual(try owners(2, behind: 11), [1, 1, 2, 2])
        XCTAssertEqual(try owners(3, behind: 14), [1, 2], "The last ones get none.")
        XCTAssertEqual(try owners(8, behind: 0), (1...8).flatMap { [$0, $0] })
        // Fewer lamps give the same light.
        let one = power(lamps([try fire()], behind: 15)), three = power(lamps([try fire()]))
        XCTAssertLessThan(simd_length(one - three), simd_length(three) * 1e-5)
    }

    /// The tracers meet the flames themselves. A lamp on top would count their light twice, and end Golden Hour.
    func testLampsAreNoLightsOfTheScene() throws {
        let lit = packet([try fire()])
        XCTAssertEqual(lit.lights.count, packet([]).lights.count)
        XCTAssertTrue(ViewStage.suits(lit))
        var dark = VolumeLook(for: .fire)
        dark.firelight = 0
        XCTAssertEqual(try XCTUnwrap(try fire(dark).medium(origin: .zero)).around, .zero, "A fire without the setting throws the light that it is drawn with.")
    }

    /// Finished pictures light the ground as strongly as the canvas does. The flames keep their looks wherever somebody sees them.
    func testRealisticLightsTheGroundAndLeavesTheFlamesAsTheyAre() throws {
        func picture(_ firelight: Double, ground: MeshHandle?, rough: Double = 1, metal: Double = 0, from eye: Eye = .whole, side: Int = 16, samples: Int = 16) throws -> PathTraceTile {
            var look = VolumeLook(for: .fire), made: PathTraceTile?
            look.firelight = firelight
            try CPUPathTracer().renderTiles(packet: scene(look, ground: ground, rough: rough, metal: metal, from: eye),
                                            settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 2, enableDenoiser: false),
                                            plan: PathTraceTilePlan(width: side, height: side, tileSize: 64)) { made = $0 }
            return try XCTUnwrap(made)
        }
        let flames = try picture(1, ground: nil).beauty
        XCTAssertGreaterThan(flames.map(\.x).max() ?? 0, 0.02, "There are flames to see.")
        XCTAssertEqual(flames, try picture(0, ground: nil).beauty, "Flames and their own smoke")
        let ground = try Self.ground(), mirror = try picture(1, ground: ground, rough: 0.03, metal: 1).beauty
        XCTAssertGreaterThan(front(mirror, 16).x, 0.002, "There are flames in the mirror.")
        XCTAssertEqual(mirror, try picture(0, ground: ground, rough: 0.03, metal: 1).beauty, "Flames in a mirror")
        // Few rays from the ground find the flames, so this looks only at a spot near them, with 8,192 rays.
        func spot(_ firelight: Double) throws -> SIMD4<Float> {
            let made = try picture(firelight, ground: ground, from: .spot, side: 8, samples: 128)
            XCTAssertTrue(made.depth.allSatisfy { $0 > 0 } && made.albedo.allSatisfy { abs($0.x - 0.6) < 0.01 }, "All of it is ground.")
            return made.beauty.reduce(.zero, +) / 64
        }
        let off = try spot(0), one = try spot(1), two = try spot(2)
        XCTAssertGreaterThan(off.x, 1e-5, "The flames light it even without the setting.")
        XCTAssertGreaterThan(one.x, off.x * 4)
        XCTAssertEqual(two.x / one.x, 2, accuracy: 0.1)
        XCTAssertGreaterThan(one.y / one.x, off.y / off.x * 1.2, "More golden than the flames as a whole.")
        let rays = try traced(scene(VolumeLook(for: .fire), ground: nil), at: [0, 0, 1.1]).x * 0.6 / .pi
        XCTAssertEqual(Double(one.x) / rays, 1, accuracy: 0.2, "As much light as rays through the flames bring there: \(one.x) and \(rays)")
    }

    private static func ground() throws -> MeshHandle {
        try MeshHandle.buildFromRaw(positions: [[-9, 0, 9], [9, 0, 9], [9, 0, -9], [-9, 0, -9]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3]).get().mesh
    }

    /// Where the camera of `scene` stands: the whole fire and the ground before it, or 30 cm of ground 1.1 m from its middle, seen from above.
    private enum Eye { case whole, spot }

    /// The ground between 1.2 and 2.4 m in front of the fire, clear of its box. The camera looks down a little, so it is not in the lowest rows.
    private func front(_ side: Int) -> [(x: Int, y: Int)] {
        (side * 47 / 64..<side * 52 / 64).flatMap { y in (side * 3 / 8..<side * 5 / 8).map { ($0, y) } }
    }

    private func front(_ picture: [SIMD4<Float>], _ side: Int) -> SIMD4<Float> {
        let found = front(side)
        return found.reduce(.zero) { $0 + picture[$1.y * side + $1.x] } / Float(found.count)
    }

    /// The same places in the world, with the camera of `Eye.whole`.
    private func frontPlaces(_ side: Int) -> [SIMD3<Double>] {
        let eye = SIMD3(0, 1.6, 5.0), ahead = simd_normalize(SIMD3(0, -1, -5.0)), up = simd_cross(SIMD3(1, 0, 0), ahead)
        return front(side).map { pixel in
            let right = ((Double(pixel.x) + 0.5) / Double(side) - 0.5) * 3.5, high = (0.5 - (Double(pixel.y) + 0.5) / Double(side)) * 3.5
            let start = eye + SIMD3(right, 0, 0) + up * high
            return start + ahead * (start.y / -ahead.y)
        }
    }

    private var ids = (fire: ObjectID(), ground: ObjectID(), camera: ObjectID())

    private func scene(_ look: VolumeLook, ground: MeshHandle?, rough: Double = 1, metal: Double = 0, coat: Double? = nil, from eye: Eye = .whole, ambient: Double = 0,
                       drawn: Bool = false, lamps: [(LightData, SIMD3<Double>)] = []) throws -> RenderPacket {
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID, bake = try Self.flame.get()
        var fire = SceneObject(id: ids.fire, name: "Fire", collectionID: root, transform: Transform(translation: [0, 1.3, 0]), kind: .empty)
        fire.volume = SceneVolume(kind: .fire, size: [1.8, 2.6, 1.8], look: look)
        let camera = SceneObject(id: ids.camera, name: "Camera", collectionID: root, transform: eye == .whole ? CameraMath.cameraWorldTransform(eye: [0, 1.6, 5], target: [0, 0.6, 0])
                                     : CameraMath.cameraWorldTransform(eye: [0, 2, 2.5], target: [0, 0, 1.1]),
                                 kind: .camera(CameraData(projection: .orthographic(width: eye == .whole ? 3.5 : 0.3))))
        var all = [fire, camera]
        if let ground {
            var paint = MaterialResource(baseColorFactor: [0.6, 0.6, 0.6, 1], metallicFactor: metal, roughnessFactor: rough)
            if drawn { paint.anime = AnimeLook(.cloth) }
            if let coat { (paint.clearcoatFactor, paint.clearcoatRoughness) = (1, coat) }
            scene.meshes[ground.meshID] = ground
            scene.materials[paint.id] = paint
            all.append(SceneObject(id: ids.ground, name: "Ground", collectionID: root, kind: .mesh(.init(meshID: ground.meshID, materialSlots: [paint.id]))))
        }
        for (index, lamp) in lamps.enumerated() {
            all.append(SceneObject(name: "Lamp \(index)", collectionID: root, transform: CameraMath.cameraWorldTransform(eye: lamp.1, target: [0, 0, 1.5]), kind: .light(lamp.0)))
        }
        scene.objects = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
        scene.objectOrder = all.map(\.id)
        scene.collections[root]?.objectIDs = all.map(\.id)
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(preset: .studio, backgroundColor: .zero, ambientIntensity: ambient)
        scene.volumeBakes = [fire.id: bake]
        return SceneEvaluator().evaluate(snapshot: scene, clipID: nil, tick: 0, quality: .full, aspectRatio: 1)
    }

    // MARK: - On the graphics chip

    func testCanvasLightsTheGroundButNotTheFireItself() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let offscreen = try OffscreenRenderer(), side = 64
        var dark = VolumeLook(for: .fire)
        dark.firelight = 0
        func picture(_ look: VolumeLook, _ ground: MeshHandle?, ambient: Double = 0) throws -> [SIMD4<Float>] {
            try offscreen.renderDiagnosticLinear(packet: scene(look, ground: ground, ambient: ambient), width: side, height: side, mode: .none)
        }
        let packet = try scene(VolumeLook(for: .fire), ground: nil)
        // Places of lamps count from the camera, so these have to come from this very scene.
        var lamps: [LightUniform] = []
        FireLight.add(to: &lamps, packet: packet, forRender: true)
        XCTAssertEqual(lamps.count, 3, "The pictures below have lamps to show.")
        let flames = try picture(VolumeLook(for: .fire), nil)
        XCTAssertGreaterThan(flames.map(\.x).max() ?? 0, 0.02, "There are flames to see.")
        XCTAssertEqual(flames, try picture(dark, nil), "The flames and their own smoke stay as they are.")
        let ground = try Self.ground()
        XCTAssertGreaterThan(front(try picture(dark, ground, ambient: 0.5), side).x, front(try picture(dark, nil, ambient: 0.5), side).x + 0.01, "The ground is in the picture.")
        let lit = front(try picture(VolumeLook(for: .fire), ground), side), unlit = front(try picture(dark, ground), side), gain = lit - unlit
        XCTAssertGreaterThan(gain.x, gain.y * 1.5, "It is orange.")
        // As much light falls there as the lamps bring by the sums. More than a meter from this small flame that is little.
        let places = frontPlaces(side), sum = places.reduce(0) { $0 + self.ground(lamps, at: $1, packet).x } / Double(places.count) * 0.6 / .pi
        XCTAssertGreaterThan(sum, 1e-4)
        XCTAssertEqual(Double(gain.x) / sum, 1, accuracy: 0.15, "\(gain.x) and \(sum)")
    }

    /// A fire is several lamps, and the path tracers draw no firelight on drawn surfaces. So those stay as they are, with and without a lamp.
    func testDrawnSurfacesTakeNoFirelight() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let offscreen = try OffscreenRenderer(), side = 64, ground = try Self.ground()
        var dark = VolumeLook(for: .fire)
        dark.firelight = 0
        for lamps in [[], [(LightData(kind: .point, color: [0.4, 0.6, 1], intensity: 6), SIMD3<Double>(1, 2, 3))]] {
            func picture(_ look: VolumeLook, _ ground: MeshHandle?) throws -> [SIMD4<Float>] {
                try offscreen.renderDiagnosticLinear(packet: scene(look, ground: ground, drawn: true, lamps: lamps), width: side, height: side, mode: .none)
            }
            let lit = try picture(VolumeLook(for: .fire), ground)
            XCTAssertGreaterThan(front(lit, side).x, front(try picture(dark, nil), side).x + 0.01, "The ground is in the picture.")
            XCTAssertEqual(lit, try picture(dark, ground), "\(lamps.count) lamps")
        }
    }

    /// Metal and varnish by a fire show a glow of the size of its flames, never points of light that outshine them.
    func testPolishedGroundIsNotBrighterThanTheFlames() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let offscreen = try OffscreenRenderer(), ground = try Self.ground(), side = 128
        var dark = VolumeLook(for: .fire)
        dark.firelight = 0
        func brightness(_ p: SIMD4<Float>) -> Float { 0.2126 * p.x + 0.7152 * p.y + 0.0722 * p.z }
        func picture(_ packet: RenderPacket) throws -> [Float] { try offscreen.renderDiagnosticLinear(packet: packet, width: side, height: side, mode: .none).map(brightness) }
        let flame = try XCTUnwrap(try picture(scene(dark, ground: nil)).max())
        XCTAssertGreaterThan(flame, 0.02, "There are flames to see.")
        for varnish in [false, true] { for rough in [0.05, 0.12, 0.2] {
            func packet(_ look: VolumeLook) throws -> RenderPacket {
                try varnish ? scene(look, ground: ground, coat: rough) : scene(look, ground: ground, rough: rough, metal: 1)
            }
            var lit = try picture(packet(VolumeLook(for: .fire)))
            // Varnish lies on matte ground, which the fire lights too.
            let under = try varnish ? picture(scene(VolumeLook(for: .fire), ground: ground)) : picture(packet(dark))
            for i in lit.indices { lit[i] -= under[i] }
            let share = (lit.max() ?? 0) / flame, name = "\(varnish ? "varnish" : "metal") with a roughness of \(rough)"
            print(String(format: "GLINT %@: brightest spot %.2f of the brightest flame", name, share))
            XCTAssertLessThan(share, 1.5, "A glaring spot on \(name)")
            if !varnish { XCTAssertGreaterThan(share, 0.05, "The fire shows on \(name)") }
        } }
    }

    /// Fire has highlights of its own. The sun and ordinary lamps keep theirs, on polished metal too, whether flames shine beside them or not.
    func testOtherLampsKeepTheirHighlights() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let offscreen = try OffscreenRenderer(), ground = try Self.ground(), side = 96
        let kinds: [(String, LightKind, Double)] = [("sun", .directional, 1), ("point", .point, 2), ("spot", .spot(innerConeDegrees: 25, outerConeDegrees: 40), 2), ("area", .area(width: 0.5, height: 0.4), 4)]
        for (name, kind, strength) in kinds { for rough in [0.1, 0.3] {
            // Mirrored into the camera from the ground in front of the fire.
            let lamp = (LightData(kind: kind, color: [0.5, 0.8, 1], intensity: strength), SIMD3(0, 0.6, -1.5))
            func gain(_ firelight: Double) throws -> [SIMD4<Float>] {
                var look = VolumeLook(for: .fire)
                look.firelight = firelight
                let with = try offscreen.renderDiagnosticLinear(packet: scene(look, ground: ground, rough: rough, metal: 1, lamps: [lamp]), width: side, height: side, mode: .none)
                let without = try offscreen.renderDiagnosticLinear(packet: scene(look, ground: ground, rough: rough, metal: 1), width: side, height: side, mode: .none)
                return zip(with, without).map { $0 - $1 }
            }
            let beside = try gain(1), alone = try gain(0), most = alone.map(\.z).max() ?? 0
            XCTAssertGreaterThan(most, 0.05, "The \(name) has a highlight at roughness \(rough).")
            // In every pixel, as a share of its own light and a little for the rounding of dark ones.
            let change = zip(beside, alone).map { a, b in (0..<3).map { abs(a[$0] - b[$0]) / (0.004 * abs(b[$0]) + 0.002) }.max() ?? 0 }.max() ?? .infinity
            XCTAssertLessThan(change, 1, "The \(name) at roughness \(rough)")
        } }
    }

    /// A board that stands among the flames and faces the camera. The lamps are all behind it, but there are flames in front of it as well.
    /// This compares the light on the whole board. Three lamps cannot tell where on it a flame as narrow as this one is brightest: they light
    /// it further up than rays do. In the baked campfires, whose flames are wider, the light on the logs fits place by place.
    func testCanvasLightsWhatStandsAmongTheFlames() throws {
        guard MTLCreateSystemDefaultDevice() != nil else { throw XCTSkip("No graphics chip.") }
        let board = try MeshHandle.buildFromRaw(positions: [[-0.2, 0.05, 0.1], [0.2, 0.05, 0.1], [0.2, 0.5, 0.1], [-0.2, 0.5, 0.1]], faceCornerCounts: [4], faceVertexIndices: [0, 1, 2, 3]).get().mesh
        let offscreen = try OffscreenRenderer(), side = 32
        func gain(_ draw: (RenderPacket) throws -> [SIMD4<Float>]) throws -> SIMD4<Float> {
            var dark = VolumeLook(for: .fire)
            dark.firelight = 0
            let lit = try draw(scene(VolumeLook(for: .fire), ground: board)), unlit = try draw(scene(dark, ground: board))
            return (17..<22).flatMap { y in (14..<18).map { lit[y * side + $0] - unlit[y * side + $0] } }.reduce(.zero, +) / 20
        }
        let canvas = try gain { try offscreen.renderDiagnosticLinear(packet: $0, width: side, height: side, mode: .none) }
        let traced = try gain { packet in
            var made: PathTraceTile?
            try CPUPathTracer().renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 128, maxBounces: 2, enableDenoiser: false), plan: PathTraceTilePlan(width: side, height: side, tileSize: 64)) { made = $0 }
            return try XCTUnwrap(made).beauty
        }
        XCTAssertGreaterThan(traced.x, 0.005, "The board is in the picture, and lit.")
        // At a firelight of 0 the tracer still gives an eighth of the light, and the canvas none.
        XCTAssertEqual(canvas.x / (traced.x * 8 / 7), 1, accuracy: 0.4, "canvas \(canvas), traced \(traced)")
    }
}
