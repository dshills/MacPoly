import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Clear materials that get darker with depth. MACPOLY_REAL_PICTURES keeps pictures of a jar, a thread, a puddle and a ball in that folder,
/// for the materials in MACPOLY_REAL_NAMES. MACPOLY_REAL_TRACE=1 also traces them.
final class TintDepthTests: XCTestCase {
    private func turned(_ outline: [SIMD2<Double>], around count: Int = 72) throws -> MeshHandle {
        var points: [SIMD3<Double>] = [], corners: [Int] = [], faces: [Int] = []
        var rings: [[Int]] = []
        for p in outline {
            if p.x < 1e-9 { rings.append([points.count]); points.append([0, p.y, 0]); continue }
            rings.append((0..<count).map { points.count + $0 })
            for i in 0..<count { let a = Double(i) / Double(count) * 2 * .pi; points.append([p.x * cos(a), p.y, -p.x * sin(a)]) }
        }
        for (a, b) in zip(rings, rings.dropFirst()) {
            for i in 0..<count {
                let j = (i + 1) % count, face = a.count == 1 ? [a[0], b[j], b[i]] : b.count == 1 ? [a[i], a[j], b[0]] : [a[i], a[j], b[j], b[i]]
                faces.append(face.count)
                corners += face
            }
        }
        return try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: faces.map(UInt32.init), faceVertexIndices: corners.map(UInt32.init)).get().mesh
    }

    private func scene(_ parts: [(MeshHandle, Transform, MaterialResource)], images: [PolyCore.ImageResource] = [], realistic: Bool) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Depth")
        doc.realisticSurfaces = realistic
        for image in images { doc.images[image.id] = image }
        for (mesh, transform, material) in parts {
            doc.meshes[mesh.meshID] = mesh
            doc.materials[material.id] = material
            add(SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: transform, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id]))), to: &doc)
        }
        return doc
    }

    private func add(_ object: SceneObject, to doc: inout DocumentSnapshot) {
        doc.objects[object.id] = object
        doc.objectOrder.append(object.id)
        doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
    }

    private func packet(_ doc: DocumentSnapshot, from eye: SIMD3<Double>, to target: SIMD3<Double>, lens: Double, aspect: Double) -> RenderPacket {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: lens), near: 0.005, far: 50, aspectRatio: aspect)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
    }

    /// Three slabs in front of a glowing wall. The thicker one is darker and redder, by the same amount in both views.
    func testDeepPlacesAreDarkerInBothViews() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("No ray tracing device") }
        let live = try OffscreenRenderer(device: device), tracer = try MetalPathTracer(device: device)
        var amber = MaterialResource(name: "Amber", baseColorFactor: [0.8, 0.4, 0.1, 1], roughnessFactor: 0.01, transmissionFactor: 1, ior: 1.3)
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0.6, 0.6, 0.6])
        func colors(_ depth: Double, realistic: Bool) throws -> [[SIMD3<Int>]] {
            amber.tintDepth = depth
            var parts = [(MeshHandle.cube(size: [6, 6, 0.1]), Transform(translation: [0, 0, -1]), wall)]
            for (i, thick) in [0.05, 0.2, 0.6].enumerated() {
                parts.append((.cube(size: [0.5, 0.5, thick]), Transform(translation: [Double(i - 1) * 0.6, 0, 0.3 - thick / 2]), amber))
            }
            let shot = packet(scene(parts, realistic: realistic), from: [0, 0, 6], to: .zero, lens: 100, aspect: 2)
            return try [live.renderFrame(packet: shot, settings: RenderSettings(width: 128, height: 64, transparentBackground: true)).rgba8SRGBBytes,
                        tracer.renderFrame(packet: shot, width: 128, height: 64, settings: .init(samplesPerPixel: 32, maxBounces: 6, enableDenoiser: false), transparentBackground: true).rgba8SRGBBytes]
                .map { bytes in (0..<3).map { i in
                    let x = 64 + Int((Double(i - 1) * 0.6 / 5.85 * 100 / 36 * 128).rounded())
                    var sum = SIMD3<Int>.zero
                    for dy in -2...2 { for dx in -2...2 { for c in 0..<3 { sum[c] += Int(bytes[((32 + dy) * 128 + x + dx) * 4 + c]) } } }
                    return SIMD3(sum.x / 25, sum.y / 25, sum.z / 25)
                } }
        }
        for realistic in [false, true] {
            let deep = try colors(0.2, realistic: realistic), flat = try colors(0, realistic: realistic)
            print("DEPTH realistic \(realistic): live \(deep[0]) final \(deep[1]), without depth live \(flat[0]) final \(flat[1])")
            for view in deep {
                XCTAssertGreaterThan(view[0].z, view[1].z + 30, "Thin places are pale")
                XCTAssertGreaterThan(view[1].z, view[2].z + 20, "Deep places are dark")
                XCTAssertGreaterThan(view[2].x - view[2].z, view[0].x - view[0].z, "and have a stronger color")
            }
            for i in 0..<3 { for c in 0..<3 { XCTAssertEqual(deep[0][i][c], deep[1][i][c], accuracy: 14, "Slab \(i), channel \(c), realistic \(realistic)") } }
            XCTAssertLessThan(abs(flat[0][0].z - flat[0][2].z), 6, "Without a depth the color stays the same in the live view")
        }
    }

    /// Many files mark honey and glass as blended. When nothing about it fades, light goes through as in any clear material.
    func testClearMaterialsThatBlendAreStillClear() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device)
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0.6, 0.6, 0.6])
        func color(_ edit: (inout MaterialResource) -> Void) throws -> SIMD3<Int> {
            var amber = MaterialResource(name: "Amber", baseColorFactor: [0.8, 0.4, 0.1, 1], roughnessFactor: 0.01, transmissionFactor: 1, ior: 1.3)
            amber.tintDepth = 0.4
            edit(&amber)
            let shot = packet(scene([(.cube(size: [6, 6, 0.1]), Transform(translation: [0, 0, -1]), wall), (.cube(size: [0.5, 0.5, 0.05]), .identity, amber)], realistic: true),
                              from: [0, 0, 6], to: .zero, lens: 100, aspect: 1)
            let bytes = try live.renderFrame(packet: shot, settings: RenderSettings(width: 64, height: 64)).rgba8SRGBBytes, at = (32 * 64 + 32) * 4
            return SIMD3(Int(bytes[at]), Int(bytes[at + 1]), Int(bytes[at + 2]))
        }
        let clear = try color { _ in }, blended = try color { $0.alphaMode = .blend }, faded = try color { ($0.alphaMode, $0.baseColorFactor.w) = (.blend, 0.5) }
        print("DEPTH clear \(clear), blended \(blended), half faded \(faded)")
        for c in 0..<3 { XCTAssertEqual(blended[c], clear[c], accuracy: 1) }
        XCTAssertGreaterThan(clear.z, 90, "A thin piece in front of a bright wall is pale")
        XCTAssertNotEqual(faded, clear, "One that fades is still blended")
    }

    /// Glass whose alpha was tuned by hand is drawn as before: anything that fades a little, or may, stays blended.
    func testGlassThatFadesStaysBlended() {
        var glass = MaterialResource(name: "Facet", baseColorFactor: [0.9, 0.7, 0.8, 1], roughnessFactor: 0.02, alphaMode: .blend, transmissionFactor: 1)
        XCTAssertFalse(SurfaceBinding.fades(glass))
        XCTAssertTrue(SurfaceBinding.isClear(glass))
        let edits: [(String, (inout MaterialResource) -> Void)] = [
            ("alpha", { $0.baseColorFactor.w = 0.999 }), ("low alpha", { $0.baseColorFactor.w = 0.1 }),
            ("picture", { $0.baseColorTexture = TextureBinding(imageID: ImageID()) }), ("nodes", { $0.shaderGraph = MaterialPreset.continuous.graph() }),
            ("no transmission", { $0.transmissionFactor = 0 }),
        ]
        for (name, edit) in edits {
            var changed = glass
            edit(&changed)
            XCTAssertTrue(SurfaceBinding.fades(changed), name)
            XCTAssertFalse(SurfaceBinding.isClear(changed), name)
        }
        glass.alphaMode = .opaque
        glass.baseColorFactor.w = 0.5
        XCTAssertFalse(SurfaceBinding.fades(glass))
        XCTAssertTrue(SurfaceBinding.isClear(glass))
    }

    /// A jar that is open at the top, 1 wide and 1 high, with thick glass.
    private func jar() throws -> MeshHandle {
        try turned([[0, 0], [0.5, 0], [0.5, 1], [0.44, 1], [0.44, 0.06], [0, 0.06]])
    }

    /// What stands inside a clear object is drawn before it, from wherever the camera looks. What sits on its outside comes after it.
    func testClearThingsInsideOthersComeFirst() throws {
        let glass = MaterialResource(name: "Jar", transmissionFactor: 1), honey = MaterialResource(name: "Honey", transmissionFactor: 1)
        let straw = MaterialResource(name: "Straw", transmissionFactor: 1), drop = MaterialResource(name: "Drop", transmissionFactor: 1)
        let bead = MaterialResource(name: "Bead", transmissionFactor: 1), ball = MaterialResource(name: "Ball", transmissionFactor: 1)
        let filling = try turned([[0, 0.07], [0.43, 0.07], [0.43, 0.7], [0, 0.7]]), stick = try turned([[0, 0.1], [0.03, 0.1], [0.03, 1.8], [0, 1.8]])
        let doc = scene([(try jar(), .identity, glass), (filling, .identity, honey), (stick, Transform(translation: [0.1, 0, 0.05]), straw),
                         (.uvSphere(radius: 0.04, segments: 24, rings: 12), Transform(translation: [0, 0.5, 0.53]), drop),
                         (.uvSphere(radius: 0.05, segments: 24, rings: 12), Transform(translation: [0.1, 0.3, 0.05]), bead),
                         (.uvSphere(radius: 0.2, segments: 24, rings: 12), Transform(translation: [3, 0.5, 0]), ball)], realistic: true)
        func rounds(_ eye: SIMD3<Double>) -> [String: Int] {
            let shot = packet(doc, from: eye, to: [0, 0.5, 0], lens: 40, aspect: 1.6)
            var found: [String: Int] = [:]
            for (n, round) in ClearOrder().rounds(shot.instances, packet: shot).enumerated() { for instance in round.instances { found[instance.name] = n } }
            return found
        }
        for eye: SIMD3<Double> in [[0, 0.6, 4], [0, 3, 3], [0, -1.5, 3.5], [2.6, 1.2, 2.6], [-2.6, 1.2, 2.6]] {
            let at = try XCTUnwrap(rounds(eye) as [String: Int]?)
            XCTAssertEqual(at.count, 6)
            let jar = at["Jar"]!, honey = at["Honey"]!
            XCTAssertLessThan(at["Bead"]!, honey, "Something in the honey, from \(eye)")
            XCTAssertLessThan(honey, jar, "The honey in its jar, from \(eye)")
            XCTAssertLessThan(at["Straw"]!, jar, "A straw that sticks out, from \(eye)")
            XCTAssertGreaterThan(at["Drop"]!, jar, "A drop on the front, from \(eye)")
        }
        let behind = rounds([0, 0.6, -4])
        XCTAssertLessThan(behind["Drop"]!, behind["Jar"]!, "The same drop seen through the jar")
        XCTAssertEqual(rounds([0, 0.6, 4])["Ball"], 0, "Something beside it waits for nothing")

        // Panes one behind the other are as cheap as before.
        let panes = scene((0..<5).map { (.cube(size: [1, 1, 0.02]), Transform(translation: [0, 0, Double($0)]), glass) }, realistic: true)
        let shot = packet(panes, from: [0, 0, 9], to: .zero, lens: 50, aspect: 1), row = ClearOrder().rounds(shot.instances, packet: shot)
        XCTAssertEqual(row.map(\.instances.count), [1, 1, 3])
        XCTAssertEqual(row.last?.instances.map { $0.worldBounds.center.z.rounded() }, [2, 3, 4])
    }

    /// Red honey in a clear jar is seen from every side, and a sign in front of the jar is seen once.
    func testClearThingsInsideOthersAreSeen() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let live = try OffscreenRenderer(device: device)
        let wall = MaterialResource(name: "Wall", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0.6, 0.6, 0.6])
        let glass = MaterialResource(name: "Jar", roughnessFactor: 0.01, transmissionFactor: 1, ior: 1.5)
        var honey = MaterialResource(name: "Honey", baseColorFactor: [0.9, 0.2, 0.05, 1], roughnessFactor: 0.01, transmissionFactor: 1, ior: 1.45)
        honey.tintDepth = 0.8
        let sign = MaterialResource(name: "Sign", baseColorFactor: [0, 0, 0, 1], roughnessFactor: 1, emissiveFactor: [0, 3, 0])
        let filling = try turned([[0, 0.07], [0.43, 0.07], [0.43, 0.7], [0, 0.7]]), room = MeshHandle.cube(size: [12, 12, 0.1])
        let walls = [(room, Transform(translation: [0, 0, -5]), wall), (room, Transform(translation: [0, 0, 5]), wall)]
        func shot(_ parts: [(MeshHandle, Transform, MaterialResource)], from eye: SIMD3<Double>, size: Int = 128) throws -> [UInt8] {
            try live.renderFrame(packet: packet(scene(walls + parts, realistic: true), from: eye, to: [0, 0.4, 0], lens: 60, aspect: 1), settings: RenderSettings(width: size, height: size)).rgba8SRGBBytes
        }
        let full = [(try jar(), Transform.identity, glass), (filling, .identity, honey)]
        for eye: SIMD3<Double> in [[0, 0.4, 4], [0, 1.6, 3.6], [0, -0.6, 3.8], [0, 0.4, -4], [1.5, 1, -3.4]] {
            let bytes = try shot(full, from: eye), at = (64 * 128 + 64) * 4
            print("DEPTH jar from \(eye): \(bytes[at]), \(bytes[at + 1]), \(bytes[at + 2])")
            XCTAssertGreaterThan(Int(bytes[at]), Int(bytes[at + 1]) + 50, "Red honey, not clear glass, from \(eye)")
        }
        // Green belongs to the sign alone. Without the sign's own place, the picture has almost none.
        let plate = (MeshHandle.cube(size: [0.16, 0.16, 0.01]), Transform(translation: [0, 0.4, 0.54]), sign)
        let bare = try shot([plate], from: [0, 1.2, 3.8]), dressed = try shot([(try turned([[0, 0], [0.5, 0], [0.5, 1], [0, 1]]), .identity, glass), plate], from: [0, 1.2, 3.8])
        func green(_ bytes: [UInt8]) -> Int { stride(from: 0, to: bytes.count, by: 4).filter { Int(bytes[$0 + 1]) > Int(bytes[$0]) + 60 }.count }
        print("DEPTH green points: \(green(bare)) without glass, \(green(dressed)) in front of glass")
        XCTAssertGreaterThan(green(bare), 20)
        XCTAssertLessThanOrEqual(green(dressed), green(bare) * 5 / 4 + 4, "The sign shows once")
    }

    /// What the order costs while the camera turns, with a mesh of its own for each object. Prints times. The indexes are made only once.
    func testOrderOfClearThingsIsCheap() throws {
        let glass = MaterialResource(name: "Glass", transmissionFactor: 1)
        func time(_ name: String, limit: Double, _ place: (Int) -> Transform) {
            let doc = scene((0..<6).map { (.uvSphere(radius: 0.5, segments: 160 + UInt32($0), rings: 80), place($0), glass) }, realistic: true), order = ClearOrder(), live = ClearOrder()
            let shots = (0..<50).map { n -> RenderPacket in
                let turn = Double(n) * 0.1
                return packet(doc, from: [6 * sin(turn), 1, 6 * cos(turn)], to: .zero, lens: 50, aspect: 1.6)
            }
            func each(_ order: ClearOrder, later: Bool) -> Double {
                let start = ContinuousClock.now
                for shot in shots { _ = order.rounds(shot.instances, packet: shot, later: later) }
                let one = (ContinuousClock.now - start) / shots.count
                return Double(one.components.seconds) * 1000 + Double(one.components.attoseconds) / 1e15
            }
            _ = order.rounds(shots[0].instances, packet: shots[0]) // Makes the search indexes
            let waits = each(order, later: false), goesOn = each(live, later: true)
            print("DEPTH order of \(name): \(waits) ms when it waits, \(goesOn) ms in the live view, \(order.indexesBuilt) indexes")
            XCTAssertLessThanOrEqual(order.indexesBuilt, 6, "One index for each mesh, kept")
            XCTAssertLessThan(waits, limit)
            XCTAssertLessThan(goesOn, 2)
        }
        time("six inside each other", limit: 20) { Transform(scale: SIMD3(repeating: Double($0 + 1) / 6)) }
        time("six side by side", limit: 20) { Transform(translation: [Double($0) * 1.1 - 2.75, 0, 0]) }
    }

    /// The live view starts with a guess, looks in the background, and then shows what a final picture shows.
    func testLiveOrderSettlesOnTheExactOne() throws {
        let glass = MaterialResource(name: "Jar", transmissionFactor: 1), honey = MaterialResource(name: "Honey", transmissionFactor: 1), drop = MaterialResource(name: "Drop", transmissionFactor: 1)
        let doc = scene([(try jar(), .identity, glass), (try turned([[0, 0.07], [0.43, 0.07], [0.43, 0.7], [0, 0.7]]), .identity, honey),
                         (.uvSphere(radius: 0.04, segments: 24, rings: 12), Transform(translation: [0, 0.5, 0.53]), drop)], realistic: true)
        let live = ClearOrder()
        func names(_ order: ClearOrder, _ shot: RenderPacket, later: Bool) -> [[String]] { order.rounds(shot.instances, packet: shot, later: later).map { $0.instances.map(\.name).sorted() } }
        for eye: SIMD3<Double> in [[0, 0.6, 4], [0, 0.6, -4], [2.6, 1.2, 2.6]] {
            let shot = packet(doc, from: eye, to: [0, 0.5, 0], lens: 40, aspect: 1.6), settled = expectation(description: "Settled")
            settled.assertForOverFulfill = false
            live.whenChanged { settled.fulfill() }
            let first = names(live, shot, later: true)
            XCTAssertEqual(first.flatMap { $0 }.sorted(), ["Drop", "Honey", "Jar"], "Nothing is missing before the answer is there")
            let limit = Date().addingTimeInterval(20)
            while live.isWorking, Date() < limit { Thread.sleep(forTimeInterval: 0.005) }
            let exact = names(ClearOrder(), shot, later: false)
            XCTAssertEqual(names(live, shot, later: true), exact, "From \(eye)")
            XCTAssertFalse(live.isWorking, "Nothing moved, so nothing is searched")
            if first != exact { wait(for: [settled], timeout: 5) } else { settled.fulfill(); wait(for: [settled], timeout: 5) }
        }
    }

    /// Only draws pictures.
    func testPicturesOfHoney() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MACPOLY_REAL_PICTURES"] else { throw XCTSkip("Only draws pictures") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device), tracer = environment["MACPOLY_REAL_TRACE"] == "1" ? try MetalPathTracer(device: device) : nil
        let glass = MaterialResource(name: "Jar", baseColorFactor: [0.98, 0.99, 0.98, 1], roughnessFactor: 0.01, transmissionFactor: 1, ior: 1.5)
        let wood = MaterialResource(name: "Table", baseColorFactor: [0.42, 0.25, 0.14, 1], roughnessFactor: 0.55)
        let cloth = MaterialResource(name: "Wall", baseColorFactor: [0.75, 0.73, 0.68, 1], roughnessFactor: 0.9)
        let shell = try turned([[0, 0], [0.039, 0], [0.041, 0.003], [0.041, 0.085], [0.036, 0.092], [0.036, 0.1], [0.034, 0.1], [0.034, 0.092], [0.0385, 0.084], [0.0385, 0.005], [0.037, 0.004], [0, 0.004]])
        let filling = try turned([[0, 0.0045], [0.0365, 0.0045], [0.0381, 0.0055], [0.0381, 0.071], [0.0365, 0.0702], [0, 0.0698]])
        let puddle = try turned([[0, 0.0001], [0.03, 0.0001], [0.0325, 0.0012], [0.031, 0.0028], [0.024, 0.0042], [0.01, 0.005], [0.003, 0.0075], [0.0014, 0.013], [0.0010, 0.05], [0.0013, 0.13], [0, 0.131]])
        for id in environment["MACPOLY_REAL_NAMES"]?.split(separator: ",").map(String.init) ?? ["honey"] {
            let made = try XCTUnwrap(RealMaterial.all.first { $0.id == id }, id).make()
            var doc = scene([(.cube(size: [2, 0.04, 1.2]), Transform(translation: [0, -0.02, 0]), wood), (.cube(size: [2, 1.2, 0.02]), Transform(translation: [0, 0.5, -0.5]), cloth),
                             (shell, Transform(translation: [-0.055, 0, 0]), glass), (filling, Transform(translation: [-0.055, 0, 0]), made.material),
                             (puddle, Transform(translation: [0.03, 0, 0.012]), made.material),
                             (.uvSphere(radius: 0.02, segments: 72, rings: 36), Transform(translation: [0.092, 0.02, 0.0]), made.material)], images: made.images, realistic: true)
            doc.environment.ambientIntensity = 0.7
            doc.environment.hdriVisibleInBackground = true
            let sun = CameraMath.cameraWorldTransform(eye: [-0.5, 0.55, -0.35], target: .zero)
            add(SceneObject(name: "Sun", collectionID: doc.rootCollectionID, transform: sun, kind: .light(LightData(kind: .directional, color: [1, 0.86, 0.68], intensity: 3.5))), to: &doc)
            let shot = packet(doc, from: [0.02, 0.13, 0.42], to: [0.012, 0.045, 0], lens: 62, aspect: 1.6)
            let folder = URL(fileURLWithPath: path)
            try raster.renderFrame(packet: shot, settings: RenderSettings(width: 960, height: 600)).pngData.write(to: folder.appendingPathComponent("\(id)-jar-live.png"))
            if let tracer {
                try tracer.renderFrame(packet: shot, width: 480, height: 300, settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 12, enableDenoiser: true))
                    .pngData.write(to: folder.appendingPathComponent("\(id)-jar-final.png"))
            }
        }
    }
}
