import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

final class OverlappingSurfacesTests: XCTestCase {
    /// A square in a plane of constant height, cut into `cuts` by `cuts` cells of two triangles.
    private func square(_ center: SIMD3<Float>, _ size: Float, cuts: Int = 1) -> OverlappingSurfaces.Part {
        var vertices: [PTVertex] = [], indices: [UInt32] = []
        for z in 0...cuts { for x in 0...cuts {
            let p = center + SIMD3(Float(x) / Float(cuts) - 0.5, 0, Float(z) / Float(cuts) - 0.5) * size
            vertices.append(PTVertex(positionAndU: SIMD4(p, 0), normalAndV: [0, 1, 0, 0]))
        } }
        for z in 0..<cuts { for x in 0..<cuts {
            let a = UInt32(z * (cuts + 1) + x), b = a + 1, c = a + UInt32(cuts) + 1, d = c + 1
            indices += [a, c, b, b, c, d]
        } }
        return .init(vertices: vertices, indices: indices[...], placements: [matrix_identity_float4x4])
    }

    private func count(_ marks: [UInt32]) -> Int { marks.reduce(0) { $0 + $1.nonzeroBitCount } }

    func testLightingAndLensReuseOnlyUnchangedOverlapInputs() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device), evaluator = SceneEvaluator()
        // Two overlapping triangles and a third one far away. Reassigning the
        // middle triangle changes the mask layout without changing the part count.
        var positions: [SIMD3<Double>] = [
            [-1,-1,-2], [1,-1,-2], [0,1,-2], [-0.5,-0.5,-2], [0.5,-0.5,-2], [0,0.5,-2],
            [4,-1,-2], [6,-1,-2], [5,1,-2]
        ]
        func panels(_ slots: [UInt32]) throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: [3,3,3],
                faceVertexIndices: positions.indices.map(UInt32.init), faceMaterialSlots: slots).get().mesh
        }
        var doc = DocumentSnapshot.makeEmpty(name: "Overlaps")
        let a = MaterialResource(name: "A"), b = MaterialResource(name: "B")
        let mesh = try panels([0,0,1])
        let host = SceneObject(name: "Panels", collectionID: doc.rootCollectionID,
                               kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [a.id, b.id])))
        var light = LightData(kind: .point, color: [1,1,1], intensity: 20)
        let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, kind: .light(light))
        func edit(_ command: DocumentCommand) throws {
            doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        try edit(.batch(commands: [.createMaterial(material: a), .createMaterial(material: b),
                                   .addObject(object: host, mesh: mesh), .addObject(object: lamp, mesh: nil)], label: "Setup"))
        func packet(_ lens: Double = 36, eye: SIMD3<Double> = .zero) -> RenderPacket {
            evaluator.evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride:
                .lookAt(eye: eye, target: [0,0,-1], projection: .perspective(focalLengthMM: lens), aspectRatio: 1), aspectRatio: 1)
        }
        func verify(_ p: RenderPacket, _ searches: Int, overlaps: Bool = true, line: UInt = #line) throws {
            let scene = try tracer.prepareScene(packet: p, forRender: true)
            XCTAssertEqual(scene.hasOverlaps, overlaps, line: line)
            XCTAssertEqual(tracer.overlapSearchCount, searches, line: line)
        }

        let first = packet()
        try verify(first, 1)
        light.intensity = 200
        try edit(.updateLight(objectID: lamp.id, light: light))
        let brighter = packet()
        XCTAssertNotEqual(first.sceneIdentity, brighter.sceneIdentity)
        try verify(brighter, 1)
        let longer = packet(70)
        try verify(longer, 1)
        let eye: SIMD3<Double> = [0,0,1]
        let translated = evaluator.reproject(longer, cameraOverride:
            .lookAt(eye: eye, target: [0,0,-1], projection: .perspective(focalLengthMM: 70), aspectRatio: 1))
        XCTAssertEqual(longer.sceneIdentity, translated.sceneIdentity)
        try verify(translated, 2)
        let split = try panels([0,1,1])
        try edit(.replaceMesh(meshID: mesh.meshID, newMesh: split, label: "Change material split"))
        try verify(packet(70, eye: eye), 3)
        for i in 3...5 { positions[i].z -= 1 }
        try edit(.replaceMesh(meshID: mesh.meshID, newMesh: split.rebuildingWithPositions(positions).get(), label: "Separate"))
        try verify(packet(70, eye: eye), 4, overlaps: false)
        let copy = SceneObject(name: "Linked", collectionID: doc.rootCollectionID, kind: host.kind)
        try edit(.addObject(object: copy, mesh: nil))
        try verify(packet(70, eye: eye), 5)
        try edit(.transformObjects(transforms: [copy.id: Transform(translation: [10,0,0])]))
        try verify(packet(70, eye: eye), 6, overlaps: false)
    }

    func testGrazingCameraHitPrefersEnteringFaceOnlyAtEqualDepth() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        // The bevel and the flat face share positions but have split vertices.
        // At x = 2^-20 the depth gap is 2^-24. Both depths round to 2.
        let a = SIMD3<Double>(0, -1, -2), b = SIMD3<Double>(0, 1, -2)
        let vertices = [a, b, [1, 0, -2.0625], b, a, [1, 0, -2]]
        let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: [3, 3],
                                               faceVertexIndices: [0, 1, 2, 3, 4, 5]).get().mesh
        var doc = DocumentSnapshot.makeEmpty(name: "Crease")
        let material = MaterialResource(name: "Matte")
        let object = SceneObject(name: "Wing", collectionID: doc.rootCollectionID,
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material),
            .addObject(object: object, mesh: mesh)], label: "Wing"), to: doc, selection: .init()).get().snapshot
        let scene = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full,
            cameraOverride: .lookAt(eye: .zero, target: [0, 0, -1], aspectRatio: 1), aspectRatio: 1)
        // Simulate Metal reporting the exiting triangle first. The second column
        // instead gives it a distinct depth, still in the candidate query window.
        let marker = "if (!kSettleTies && !kHasAlphaShadow) {"
        let setup = """
        \(marker)
            r.origin = float3(0x1p-20f, 0.0f, 0.0f);
            r.direction = float3(0, 0, -1);
        """
        let call = "ptResolveEdge(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], vertices, indices, submeshes, hit);"
        let forceExit = """
        {
            hit.primitive_id = 0u;
            hit.distance = as_type<float>(as_type<uint>(2.0f) - (gid.x & 1u));
            hit.triangle_barycentric_coord = float2(0.5f - 0x1p-21f, 0x1p-20f);
            \(call)
        }
        """
        let source = PathTracerShaderSources.pathTracerMSL.replacingOccurrences(of: marker, with: setup)
            .replacingOccurrences(of: call, with: forceExit)
        XCTAssertTrue(source.contains(forceExit))
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracer = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        var result: PathTraceTile?
        _ = try tracer.renderTiles(packet: scene, settings: settings, plan: .init(width: 16, height: 16)) { result = $0 }
        let tile = try XCTUnwrap(result)
        XCTAssertEqual(tile.normal[0].z, 1, accuracy: 0.001)
        XCTAssertEqual(tile.normal[0].x, 0, accuracy: 0.001)
        XCTAssertGreaterThan(abs(tile.normal[1].x), 0.05)
    }

    func testCameraLayersSharingADirectedEdgeResolveBothStartingFaces() throws {
        try checkDirectedLayers(transmitted: false)
    }

    func testTransmittedLayersSharingADirectedEdgeResolveBothStartingFaces() throws {
        try checkDirectedLayers(transmitted: true)
    }

    private func checkDirectedLayers(transmitted: Bool) throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        // An angled spine and its cover both start on the same vertical line.
        // At x=2^-21 both interiors cover the ray. The angled face is nearer
        // by 2^-25 but both depths round to 2. The weights are 2^-12 and 2^-11.
        let a = SIMD3<Double>(0, -1, -2), b = SIMD3<Double>(0, 1, -2)
        let vertices: [SIMD3<Double>] = [a, [1.0/512, 1, -2 + 1.0/8192], b, a, [1.0/1024, 1, -2], b]
        let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: [3, 3],
                                               faceVertexIndices: [0, 1, 2, 3, 4, 5]).get().mesh
        var doc = DocumentSnapshot.makeEmpty(name: "Layers")
        let material = MaterialResource(name: "Cloth")
        let object = SceneObject(name: "Book", collectionID: doc.rootCollectionID,
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material),
            .addObject(object: object, mesh: mesh)], label: "Book"), to: doc, selection: .init()).get().snapshot
        let scene = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full,
            cameraOverride: .lookAt(eye: .zero, target: [0, 0, -1], aspectRatio: 1), aspectRatio: 1)
        let marker = "if (!kSettleTies && !kHasAlphaShadow) {"
        let setup = """
        \(marker)
            within = \(transmitted ? "true" : "false");
            r.origin = float3(0x1p-21f, 0.0f, 0.0f);
            r.direction = float3(0, 0, -1);
        """
        let call = transmitted
            ? "ptSecondaryLayers(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], materials, vertices, indices, submeshes, false, hit);"
            : "ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);"
        let forced = """
        {
            hit.primitive_id = gid.y & 1u;
            float w = hit.primitive_id == 0u ? 0x1p-12f : 0x1p-11f;
            hit.triangle_barycentric_coord = float2(w, 0.5f - w);
            hit.distance = as_type<float>(as_type<uint>(2.0f) - (gid.x & 1u));
            \(call)
        }
        """
        // The visibility kernel shares the fast-path marker but has no
        // within flag. Only override the ray in the row kernel.
        var source = PathTracerShaderSources.pathTracerMSL
        let row = try XCTUnwrap(source.range(of: "kernel void pathtrace_rows_kernel("))
        let path = try XCTUnwrap(source.range(of: marker, range: row.upperBound..<source.endIndex))
        source.replaceSubrange(path, with: setup)
        source = source.replacingOccurrences(of: call, with: forced)
        XCTAssertTrue(source.contains(forced))
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracer = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        var result: PathTraceTile?
        _ = try tracer.renderTiles(packet: scene, settings: settings, plan: .init(width: 16, height: 16)) { result = $0 }
        let tile = try XCTUnwrap(result)
        for i in [0, 1, 16, 17] {
            // The second column gives the first hit a distinct depth. Preserve it.
            let normal = i == 17 ? SIMD3<Float>(0, 0, 1) : simd_normalize(SIMD3<Float>(-1, 0, 16))
            XCTAssertLessThan(simd_distance(tile.normal[i], SIMD4(normal, 1)), 0.001, "pixel \(i)")
            XCTAssertEqual(tile.depth[i], i % 2 == 0 ? 2 : Float(2).nextDown)
        }
    }

    func testCrossingCameraHitsUseTheNearerPlaneOnlyAtEqualDepth() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        try checkCrossing(device, split: false)
        try checkCrossing(device, split: true)
    }

    func testSameSlotCrossingNearOneEdgeResolvesBothStartingFaces() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        try checkCrossing(device, split: false, nearEdge: true)
    }

    func testSecondaryCrossingWithOneMarkedLayerKeepsTheNearerFace() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        try checkCrossing(device, split: false, mixed: true)
    }

    private func checkCrossing(_ device: MTLDevice, split: Bool, nearEdge: Bool = false, mixed: Bool = false) throws {
        // Both faces cover the ray. One plane is at depth 2 and
        // the other is at 2 + x/16. The nearer face switches at x = 0.
        // At y=0 the flat triangle's apex weight is 11/16384 (0.000671)
        // in the near-edge case. The slanted face has weights near 1/3.
        let h = 11.0 / 4096.0
        var vertices: [SIMD3<Double>] = [
            [0, 2, -2], [-1, -1, -1.9375], [1, -1, -2.0625],
            [0, nearEdge ? 4 - h : 3, -2], [-2, nearEdge ? -h : -2, -2], [2, nearEdge ? -h : -2, -2]
        ]
        // This extra sheet marks the flat face for overlap handling, but
        // does not cover the ray or mark the sloping triangle.
        if mixed {
            vertices += [[0, 2, -2], [-0.25, 1, -2], [0.25, 1, -2]]
        }
        let slots: [UInt32] = mixed ? [0, 0, 0] : [0, split ? 1 : 0]
        let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: Array(repeating: 3, count: slots.count),
                                               faceVertexIndices: vertices.indices.map(UInt32.init), faceMaterialSlots: slots).get().mesh
        var doc = DocumentSnapshot.makeEmpty(name: "Crossing")
        var material = MaterialResource(name: "Matte")
        material.baseColorFactor = [1, 0, 0, 1]
        var flat = MaterialResource(name: "Flat")
        flat.baseColorFactor = [0, 1, 0, 1]
        let object = SceneObject(name: "Panels", collectionID: doc.rootCollectionID,
                                 kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id, flat.id])))
        doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .createMaterial(material: flat),
            .addObject(object: object, mesh: mesh)], label: "Panels"), to: doc, selection: .init()).get().snapshot
        let scene = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full,
            cameraOverride: .lookAt(eye: .zero, target: [0, 0, -1], aspectRatio: 1), aspectRatio: 1)
        if mixed {
            // Force the wrong face in the fast intersection and in the
            // wavefront replay. Even paths must enqueue an unmarked seed.
            let launch = "uint packedFlags = 1u"
            let hit = "uint instIdx = hit.instance_id;"
            let read = "bool didHit = (hit.instIdx != 0xFFFFFFFFu);"
            let replay = PathTracerShaderSources.pathTracerMSL
                .replacingOccurrences(of: launch, with: """
                    nextOrigin = float3((pathId & 1u) == 0u ? 0x1p-21f : -0x1p-21f, 0, 0);
                    nextDir = float3(0, 0, -1);
                    pathRadiance[pathId] = float4(0, 0, 0, 1);
                    \(launch)
                    """)
                .replacingOccurrences(of: "(dot(nextDir, geomN) < 0.0f ? kWFFlagWithin : 0u)", with: "0u")
                .replacingOccurrences(of: hit, with: """
                    hit.primitive_id = r.origin.x > 0.0f ? 0u : 1u;
                    hit.triangle_barycentric_coord = float2(hit.primitive_id == 0u ? 1.0f/3.0f : 0.3f);
                    hit.distance = 2.0f;
                    \(hit)
                    """)
                .replacingOccurrences(of: read, with: """
                    \(read)
                    if (bounce == 1u) {
                        addedRad = hit.primId == 1u ? float3(0,1,0) : float3(1,0,0);
                        break;
                    }
                    """)
            try checkEdge(device, scene, replay, evenGreen: true)
        }
        // Start on the slanted face. At +2^-21 the flat one is nearer.
        // At -2^-21 the slanted one wins. In the third column the Metal
        // depth is one step different, so the first hit must be kept.
        let marker = "if (!kSettleTies && !kHasAlphaShadow) {"
        let setup = """
            r.origin = float3(gid.x == 1u ? -0x1p-21f : 0x1p-21f, 0.0f, 0.0f);
            r.direction = float3(0, 0, -1);
        \(marker)
        """
        let call = "ptPrimaryInterior(r, tlas, instances[hitInstIdx], hitSubmeshIdx, materials, vertices, indices, submeshes, hit);"
        let forceSloped = """
        {
            // When split, force either initial geometry. Both primitive IDs are zero.
            hit.geometry_id = \(split ? "gid.y & 1u" : "0u");
            hitSubmeshIdx = instances[hitInstIdx].submeshBaseIndex + hit.geometry_id;
            hit.primitive_id = 0u;
            hit.distance = as_type<float>(as_type<uint>(2.0f) - (gid.x == 2u ? 1u : 0u));
            hit.triangle_barycentric_coord = float2(1.0f / 3.0f);
            \(call)
        }
        """
        // In a single slot both faces enter the ray. Supply the actual
        // barycentrics for either initial primitive. The query still tests
        // the other face against the acceleration structure.
        let secondary = "ptSecondaryLayers(r, tlas, instances[hitInstIdx], submeshes[hitSubmeshIdx], materials, vertices, indices, submeshes, true, hit);"
        let forceEither = """
        {
            hit.primitive_id = gid.y & 1u;
            bool flatFace = hit.primitive_id == 1u;
            float base = flatFace ? \(mixed ? "0.6f" : "1.0f - 11.0f / 16384.0f") : 2.0f / 3.0f;
            float dx = r.origin.x / (flatFace ? 2.0f : 1.0f);
            hit.triangle_barycentric_coord = 0.5f * float2(base - dx, base + dx);
            hit.distance = as_type<float>(as_type<uint>(2.0f) - (gid.x == 2u ? 1u : 0u));
            \(mixed ? secondary : call)
        }
        """
        let forced = (nearEdge || mixed) ? forceEither : forceSloped
        let source = PathTracerShaderSources.pathTracerMSL.replacingOccurrences(of: marker, with: setup)
            .replacingOccurrences(of: call, with: forced)
        XCTAssertTrue(source.contains(forced))
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracer = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        var result: PathTraceTile?
        _ = try tracer.renderTiles(packet: scene, settings: settings, plan: .init(width: 16, height: 16)) { result = $0 }
        let tile = try XCTUnwrap(result)
        if nearEdge || mixed {
            // At x=±2^-21 the exact depth gap is 2^-25, so both round to 2.
            // Column 2 instead reports the seed one Float step closer.
            for pixel in [0, 1, 2, 16, 17, 18] {
                let column = pixel % 16
                let flat = column == 0 || pixel == 18
                let expected = flat ? SIMD3<Float>(0, 0, 1) : simd_normalize(SIMD3<Float>(1, 0, 16))
                XCTAssertLessThan(simd_distance(tile.normal[pixel], SIMD4(expected, 1)), 0.001, "pixel \(pixel)")
                XCTAssertEqual(tile.depth[pixel], column == 2 ? Float(2).nextDown : 2)
            }
            return
        }
        XCTAssertEqual(tile.normal[0].z, 1, accuracy: 0.001)
        XCTAssertEqual(tile.normal[0].x, 0, accuracy: 0.001)
        XCTAssertGreaterThan(abs(tile.normal[1].x), 0.05)
        XCTAssertGreaterThan(abs(tile.normal[2].x), 0.05)
        if split {
            let ids = scene.materials.keys.sorted()
            for pixel in [0, 1, 2, 16, 17, 18] {
                let nearFlat = pixel % 16 == 0 || pixel == 18
                let winner = try XCTUnwrap(ids.firstIndex(of: nearFlat ? flat.id : material.id))
                XCTAssertEqual(tile.passes["MaterialID"]?[pixel].x.bitPattern, UInt32(winner + 1))
                XCTAssertEqual(tile.passes["ObjectID"]?[pixel].x.bitPattern, scene.instances.first?.pickID)
                XCTAssertEqual(tile.depth[pixel], 2, accuracy: 1e-5)
                XCTAssertEqual(tile.albedo[pixel].y > tile.albedo[pixel].x, nearFlat)
                XCTAssertEqual(abs(tile.normal[pixel].x) < 0.001, nearFlat)
            }
        }
    }

    func testReflectedSharedEdgeFollowsRayOnBothSidesWithoutCoplanarLayers() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        // Two front faces meet at x=0. Triangle 0 is tilted, triangle 1 is
        // perpendicular to the test ray. They share no area or vertex indices.
        let a = SIMD3<Double>(0, -4, -2), b = SIMD3<Double>(0, 4, -2)
        let mesh = try MeshHandle.buildFromRaw(positions: [a, b, [-4, 0, -4], b, a, [4, 0, -2]],
            faceCornerCounts: [3, 3], faceVertexIndices: [0, 1, 2, 3, 4, 5]).get().mesh
        var doc = DocumentSnapshot.makeEmpty(name: "Ridge")
        let material = MaterialResource(name: "Matte")
        let object = SceneObject(name: "Panel", collectionID: doc.rootCollectionID,
            kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material),
            .addObject(object: object, mesh: mesh)], label: "Panel"), to: doc, selection: .init()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full,
            cameraOverride: .lookAt(eye: .zero, target: [0, 0, -1], aspectRatio: 1), aspectRatio: 1)

        // Send every surviving path along a known secondary ray. Simulate
        // a wrong face at both the fast intersection and the tie replay.
        // The odd paths start inside and must keep that hit.
        let launch = "uint packedFlags = 1u"
        let hit = "uint instIdx = hit.instance_id;"
        let read = "bool didHit = (hit.instIdx != 0xFFFFFFFFu);"
        let source = PathTracerShaderSources.pathTracerMSL
            .replacingOccurrences(of: launch, with: """
                nextOrigin = float3(0x1p-20f, 0, 0);
                nextDir = float3(0, 0, -1);
                pathRadiance[pathId] = float4(0, 0, 0, 1);
                \(launch)
                """)
            .replacingOccurrences(of: "(dot(nextDir, geomN) < 0.0f ? kWFFlagWithin : 0u)",
                                  with: "((pathId & 1u) != 0u ? kWFFlagWithin : 0u)")
            .replacingOccurrences(of: hit, with: """
                hit.primitive_id = 0u;
                hit.triangle_barycentric_coord = float2(0.5f, 0.0f);
                \(hit)
                """)
            .replacingOccurrences(of: read, with: """
                \(read)
                if (bounce == 1u) {
                    addedRad = hit.primId == 1u ? float3(0,1,0) : float3(1,0,0);
                    break;
                }
                """)
        try checkEdge(device, packet, source, evenGreen: true)
        // Move to the more grazing side and force the other starting face.
        // Always preferring the more perpendicular face fails this case.
        let opposite = source
            .replacingOccurrences(of: "nextOrigin = float3(0x1p-20f", with: "nextOrigin = float3(-0x1p-20f")
            .replacingOccurrences(of: "hit.primitive_id = 0u;", with: "hit.primitive_id = 1u;")
        try checkEdge(device, packet, opposite, evenGreen: false)
    }

    private func checkEdge(_ device: any MTLDevice, _ packet: RenderPacket, _ source: String, evenGreen: Bool) throws {
        let options = MTLCompileOptions()
        options.languageVersion = .version3_1
        options.mathMode = .safe
        let tracer = try MetalPathTracer(device: device, library: device.makeLibrary(source: source, options: options))
        // A tile has a pass buffer even with AOVs disabled. Use a frame to run
        // the wavefront intersection, tie queue and indirect shading kernels.
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 2, enableDenoiser: false, sceneGlow: false)
        let bytes = try tracer.renderFrame(packet: packet, width: 16, height: 16, settings: settings).rgba8SRGBBytes
        XCTAssertEqual(bytes.count, 256 * 4)
        var red = 0, green = 0
        for i in 0..<256 {
            let difference = Int(bytes[i * 4 + 1]) - Int(bytes[i * 4])
            if difference > 100 { green += 1 }
            if difference < -100 { red += 1 }
            if abs(difference) > 100 { XCTAssertEqual(difference > 0, i.isMultiple(of: 2) == evenGreen) }
        }
        XCTAssertGreaterThan(red, 64)
        XCTAssertGreaterThan(green, 64)
    }

    func testCoplanarMaskDropsOnlySeparatedInteriorsWithRoomForRounding() {
        // A duplicated triangle touches its unmarked neighbour on the
        // diagonal. Their boxes overlap even after the barycentric inset.
        for axis in 0..<3 {
            for reverse in [false, true] {
                func mask(_ side: Float, lift: Float = 0) -> [UInt32] {
                    let points: [SIMD3<Float>] = [[0,0,0], [side,0,0], [0,side,0], [side,side,lift]]
                    let vertices = points.map { p in
                        let value = SIMD3(p[axis], p[(axis+1)%3], p[(axis+2)%3])
                        return PTVertex(positionAndU: SIMD4(value, 0), normalAndV: .zero)
                    }
                    let ids: [UInt32] = reverse ? [2,1,0, 2,1,0, 2,3,1] : [0,1,2, 0,1,2, 1,3,2]
                    let indices = [UInt32.max] + ids
                    let part = OverlappingSurfaces.Part(vertices: vertices, indices: indices.dropFirst(),
                                                        placements: [matrix_identity_float4x4])
                    return OverlappingSurfaces.transportMarks([part])[0]
                }
                XCTAssertEqual(mask(4), [3, 0])
                XCTAssertEqual(mask(1), [3, 7])  // inside the conservative margin
                XCTAssertEqual(mask(4, lift: 0.001), [3, 7])  // tilted neighbour
            }
        }
    }

    func testMixedMaskPreservesStackWordsAndFindsBothSeedsAcrossWordBoundary() {
        // Only the first two faces are coplanar. A crossing at index 32
        // intersects the first one but misses the small second sheet.
        var points: [SIMD3<Float>] = [[-2,-2,0], [2,-2,0], [0,3,0], [0,2,0], [-0.25,1,0], [0.25,1,0]]
        for n in 2..<32 {
            let x = Float(n * 4)
            points += [[x,0,0], [x+1,0,0], [x,1,0]]
        }
        points += [[-1,-1,-1], [1,-1,1], [0,0.5,0]]
        let vertices = points.map { PTVertex(positionAndU: SIMD4($0, 0), normalAndV: .zero) }
        let indices = [UInt32(0)] + points.indices.map(UInt32.init)
        let part = OverlappingSurfaces.Part(vertices: vertices, indices: indices.dropFirst(), placements: [matrix_identity_float4x4])
        XCTAssertEqual(OverlappingSurfaces.marks([part]), [[3,0]])
        XCTAssertEqual(OverlappingSurfaces.transportMarks([part]), [[3,1,0,1]])
    }

    func testMovingNeighbourRefreshesBothLocalCrossingSeeds() {
        let points: [SIMD3<Float>] = [
            [-2,-2,0], [2,-2,0], [0,3,0], [8,-2,0], [12,-2,0], [10,3,0],
            [-1,-1,-1], [1,-1,1], [0,0.5,0]
        ]
        let vertices = points.map { PTVertex(positionAndU: SIMD4($0, 0), normalAndV: .zero) }
        let indices = [UInt32.max] + points.indices.map(UInt32.init)
        let host = OverlappingSurfaces.Part(vertices: vertices, indices: indices.dropFirst(),
                                             placements: [matrix_identity_float4x4])
        var cache: OverlappingSurfaces.Refinements? = .init()
        func check(_ x: Float, _ words: [UInt32], reused: Int = 0, line: UInt = #line) {
            var pose = matrix_identity_float4x4
            pose.columns.3.x = x
            let panel = OverlappingSurfaces.Part(vertices: vertices, indices: indices[1..<4], placements: [pose])
            let parts = [host, panel]
            let result = OverlappingSurfaces.transportMarks(parts, refinements: &cache)
            XCTAssertEqual(result[0], words, line: line)
            XCTAssertEqual(result, OverlappingSurfaces.transportMarks(parts), line: line)
            XCTAssertEqual(cache?.reused, reused, line: line)
        }
        check(0, [1, 5])
        check(0.5, [1, 5], reused: 1)
        check(10, [2, 0])  // same number of marked faces, different bits
        check(20, [])
        check(10, [2, 0])  // empty mask evicted the previous refinement
        check(0, [1, 5])
    }

    func testGeometryReplacementRecomputesCrossingsWithUnchangedStackWords() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Requires a ray-tracing Metal GPU.")
        }
        let tracer = try MetalPathTracer(device: device), evaluator = SceneEvaluator()
        var points: [SIMD3<Double>] = [
            [-2,-2,0], [2,-2,0], [0,3,0], [0,2,0], [-0.25,1,0], [0.25,1,0],
            [-1,-1,-1], [1,-1,1], [0,0.5,0]
        ]
        let mesh = try MeshHandle.buildFromRaw(positions: points, faceCornerCounts: [3,3,3],
            faceVertexIndices: points.indices.map(UInt32.init)).get().mesh
        var doc = DocumentSnapshot.makeEmpty(name: "Crossings")
        let host = SceneObject(name: "Panels", collectionID: doc.rootCollectionID,
                               kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [nil])))
        func edit(_ command: DocumentCommand) throws {
            doc = try DocumentReducer.apply(command: command, to: doc, selection: .init()).get().snapshot
        }
        func verify(_ expected: UInt32, line: UInt = #line) throws {
            let packet = evaluator.evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride:
                .lookAt(eye: [0,0,4], target: .zero, projection: .perspective(focalLengthMM: 36), aspectRatio: 1), aspectRatio: 1)
            let scene = try tracer.prepareScene(packet: packet, forRender: true)
            let buffer = scene.submeshBuffer
            let offset = MemoryLayout<PTSubmeshMeta>.stride
            guard scene.hasOverlaps, buffer.length >= offset + 8 else {
                return XCTFail("Missing masks", line: line)
            }
            XCTAssertEqual(buffer.contents().load(fromByteOffset: offset, as: UInt32.self), 3, line: line)
            XCTAssertEqual(buffer.contents().load(fromByteOffset: offset + 4, as: UInt32.self), expected, line: line)
        }
        try edit(.addObject(object: host, mesh: mesh))
        try verify(5)
        for i in 6...8 { points[i].x += 10 }
        let moved = try mesh.rebuildingWithPositions(points).get()
        try edit(.replaceMesh(meshID: mesh.meshID, newMesh: moved, label: "Move crossing"))
        try verify(0)
        try edit(.replaceMesh(meshID: mesh.meshID, newMesh: mesh, label: "Restore crossing"))
        try verify(5)
    }

    func testTranslatedRimKeepsBothTriangulationsInTheSamePlane() {
        // A single lip quad from HypercarStudioReveal, wound in opposite
        // directions with different diagonals. All four triangles overlap.
        let corners: [SIMD3<Float>] = [
            [-0.17043482, 0.0945, 0.2031163], [-0.1520835, 0.0945, 0.21719776],
            [-0.15866856, 0.1134, 0.2266022], [-0.17781447, 0.1134, 0.21191102]
        ]
        let pose = simd_float4x4(columns: ([2.313705e-16, -1.042, 0, 0],
            [1.1654723, 2.6201262e-16, -0.18459266, 0], [0.16300471, 2.892131e-17, 1.0291712, 0],
            [-2.9, -0.89, -6.07, 1]))
        let vertices = corners.map { PTVertex(positionAndU: SIMD4($0, 0), normalAndV: .zero) }
        let front: [UInt32] = [0, 1, 2, 0, 2, 3], back: [UInt32] = [1, 0, 3, 1, 3, 2]
        for indices in [front + back, back + front] {
            let both = OverlappingSurfaces.Part(vertices: vertices, indices: indices[...], placements: [pose])
            XCTAssertEqual(OverlappingSurfaces.marks([both]), [[15]])
        }
        var offset = pose
        offset.columns.3.x += 0.001
        let part = OverlappingSurfaces.Part(vertices: vertices, indices: front[...], placements: [pose, offset])
        XCTAssertEqual(OverlappingSurfaces.marks([part]), [[]])
    }

    func testMarksOnlyWhatOverlaps() {
        // A small tile on a large floor, a neighbour that shares an edge, and one just above.
        let floor = square([0, 0, 0], 4, cuts: 40), tile = square([0.52, 0, 0.52], 0.1), beside = square([4, 0, 0], 4), above = square([0, 0.01, 0], 1)
        let marks = OverlappingSurfaces.marks([floor, tile, beside, above])
        XCTAssertEqual(count(marks[1]), 2)
        XCTAssertGreaterThan(count(marks[0]), 0)
        XCTAssertLessThan(count(marks[0]), 20)
        XCTAssertTrue(marks[2].isEmpty)
        XCTAssertTrue(marks[3].isEmpty)
        XCTAssertTrue(OverlappingSurfaces.marks([floor]).allSatisfy(\.isEmpty))
        XCTAssertTrue(OverlappingSurfaces.marks([]).isEmpty)
    }

    func testFindsOverlapsBetweenPlacementsAndOnTiltedPlanes() {
        let turn = simd_float4x4(simd_quatf(angle: 0.7, axis: simd_normalize([1, 2, 3])))
        var move = matrix_identity_float4x4
        move.columns.3 = [0.5, 0, 0, 1]
        let one = square([0, 3, 0], 1), copies = OverlappingSurfaces.Part(vertices: one.vertices, indices: one.indices, placements: [turn, turn * move])
        XCTAssertEqual(count(OverlappingSurfaces.marks([copies])[0]), 2)
        move.columns.3 = [1, 0, 0, 1]
        let apart = OverlappingSurfaces.Part(vertices: one.vertices, indices: one.indices, placements: [turn, turn * move])
        XCTAssertTrue(OverlappingSurfaces.marks([apart])[0].isEmpty)
    }

    /// Many particles must not slow down each frame, and must not switch the search off for the rest of the scene.
    func testManyParticlesLeaveTheSearchToTheOthers() {
        let floor = square([0, 0, 0], 4), tile = square([0.5, 0, 0.5], 0.1), leaf = square([-1, 0, 1], 0.1, cuts: 10)
        func particles(_ count: Int) -> OverlappingSurfaces.Part {
            .init(vertices: leaf.vertices, indices: leaf.indices, placements: Array(repeating: matrix_identity_float4x4, count: count), isCrowd: true)
        }
        let few = OverlappingSurfaces.marks([floor, tile, particles(1)]), many = OverlappingSurfaces.marks([floor, tile, particles(OverlappingSurfaces.limit / 200 + 1)])
        XCTAssertEqual(count(few[2]), 200, "A few are looked at like everything else")
        XCTAssertEqual(count(many[1]), 2)
        XCTAssertEqual(count(many[0]), 1)
        XCTAssertTrue(many[2].isEmpty)
    }

    /// Without the rule, each new structure may show either surface.
    func testFirstSurfaceInTheSceneWinsInEveryBuild() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        var doc = DocumentSnapshot.makeDefault()
        func add(_ name: String, _ mesh: MeshHandle, _ color: SIMD3<Double>) throws {
            let material = MaterialResource(name: name, baseColorFactor: SIMD4(color, 1))
            let object = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1.4, 0]),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh)], label: name),
                                            to: doc, selection: SelectionState()).get().snapshot
        }
        try add("Red", .cube(size: [1, 1, 1]), [0.9, 0.02, 0.02])
        try add("Green", MeshHandle.cube(size: [1, 1, 1]).applySubdivide(levels: 2, preserveBoundaries: true, pinBoundaryCorners: true).get().mesh, [0.02, 0.9, 0.02])
        var fog = SceneObject(name: "Fog", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 1.4, 0]), kind: .empty)
        fog.volume = SceneVolume(kind: .fog, size: [4, 4, 4], look: VolumeLook(density: 0.1, color: [0.5, 0.5, 0.5], anisotropy: 0), fog: FogShape(edge: 0))
        let foggy = try DocumentReducer.apply(command: .addObject(object: fog, mesh: nil), to: doc, selection: SelectionState()).get().snapshot
        let settings = PathTracerSettings(samplesPerPixel: 2, maxBounces: 2, enableDenoiser: false, enableAOVExport: true)
        // Scenes with smoke or fog have a tracer of their own, which needs the same rule.
        for scene in [doc, foggy] {
            let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
            XCTAssertEqual(packet.volumes.isEmpty, scene.objects.count == doc.objects.count)
            var first: PathTraceTile?
            for _ in 0..<6 {
                let tracer = try MetalPathTracer(device: device)
                _ = try tracer.renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 96, height: 96, transparentBackground: true)) { tile in
                    if let first {
                        XCTAssertEqual(tile.beauty, first.beauty)
                        XCTAssertEqual(tile.albedo, first.albedo)
                    }
                    first = first ?? tile
                }
            }
        }
    }

    /// A decal or a piece of glass lying exactly on a floor must not open the floor. Whatever is under the floor, a bright
    /// panel and a lamp, may never change the picture, neither directly nor through the light that reaches the cube above.
    func testNothingUnderAFloorShowsThroughWhatLiesOnIt() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let cutOut = MaterialResource(name: "Cut-out", baseColorFactor: [0.9, 0.1, 0.1, 0.2], alphaMode: .mask(cutoff: 0.5))
        let faint = MaterialResource(name: "Faint", baseColorFactor: [0.9, 0.1, 0.1, 0.5], alphaMode: .blend)
        let glass = MaterialResource(name: "Glass", baseColorFactor: [0.9, 0.95, 1, 1], roughnessFactor: 0.05, transmissionFactor: 1)
        let sheet = MeshHandle.plane(width: 7, depth: 7, segX: 3, segZ: 3), block = MeshHandle.cube(size: [7, 0.4, 7])
        let cases: [(String, MaterialResource, MeshHandle, Double)] = [
            ("cut-out", cutOut, sheet, 0), ("faint", faint, sheet, 0), ("glass sheet", glass, sheet, 0), ("glass block", glass, block, 0.2)]
        let settings = PathTracerSettings(samplesPerPixel: 4, maxBounces: 6, enableDenoiser: false, enableAOVExport: true)

        func scene(_ material: MaterialResource, _ mesh: MeshHandle, lift: Double, floorFirst: Bool, lit: Bool) throws -> RenderPacket {
            var doc = DocumentSnapshot.makeDefault()
            func add(_ mesh: MeshHandle, _ material: MaterialResource, y: Double) throws {
                let object = SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, y, 0]),
                                         kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
                doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh)], label: material.name),
                                                to: doc, selection: SelectionState()).get().snapshot
            }
            let floor = MeshHandle.plane(width: 80, depth: 80), level = -1.6
            let floorMaterial = MaterialResource(name: "Floor", baseColorFactor: [0.4, 0.4, 0.4, 1])
            if floorFirst { try add(floor, floorMaterial, y: level) }
            try add(mesh, material, y: level + lift)
            if !floorFirst { try add(floor, floorMaterial, y: level) }
            try add(.plane(width: 40, depth: 40), MaterialResource(name: "Panel", baseColorFactor: [0, 0, 0, 1], emissiveFactor: lit ? [0, 1, 0] : .zero), y: level - 2)
            let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, level - 1, 0]),
                                   kind: .light(LightData(kind: .point, color: [0, 1, 0], intensity: lit ? 400 : 0)))
            doc = try DocumentReducer.apply(command: .addObject(object: lamp, mesh: nil), to: doc, selection: SelectionState()).get().snapshot
            return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
        }
        // Every lamp is asked. Otherwise the lamp below takes part in the draw for one lamp, and other lamps get drawn, without any light from below.
        let exact = try MetalPathTracer(device: device), quick = try MetalPathTracer(device: device)
        exact.asksEveryLamp = true
        func picture(_ material: MaterialResource, _ mesh: MeshHandle, lift: Double, floorFirst: Bool, lit: Bool) throws -> [SIMD4<Float>] {
            var pixels: [SIMD4<Float>] = []
            _ = try exact.renderTiles(packet: scene(material, mesh, lift: lift, floorFirst: floorFirst, lit: lit), settings: settings,
                                      plan: PathTraceTilePlan(width: 96, height: 96, transparentBackground: true)) { pixels += $0.beauty }
            return pixels
        }
        /// Mean color of a long run that draws one lamp at a time, as ordinary pictures do.
        func mean(_ material: MaterialResource, _ mesh: MeshHandle, lift: Double, floorFirst: Bool, lit: Bool) throws -> SIMD4<Float> {
            let long = PathTracerSettings(samplesPerPixel: 1024, maxBounces: 6, enableDenoiser: false)
            let beauty = try quick.cleanedPlanes(packet: scene(material, mesh, lift: lift, floorFirst: floorFirst, lit: lit), width: 64, height: 64,
                                                 settings: long, transparentBackground: true, isCancelled: { false }).beauty
            return beauty.reduce(.zero, +) / Float(beauty.count)
        }

        for (name, material, mesh, lift) in cases {
            for floorFirst in [false, true] {
                let dark = try picture(material, mesh, lift: lift, floorFirst: floorFirst, lit: false)
                let lit = try picture(material, mesh, lift: lift, floorFirst: floorFirst, lit: true)
                XCTAssertEqual(dark.count, 96 * 96)
                XCTAssertGreaterThan(dark.map(\.x).max() ?? 0, 0.05)
                let changed = zip(dark, lit).filter { simd_reduce_max(abs($0 - $1)) > 0.004 }.count
                // A ray that leaves glass within 1.5 mm of a floor can start below it. That happens in a stray pixel or two, also
                // where nothing overlaps.
                XCTAssertLessThanOrEqual(changed, mesh.meshID == block.meshID ? 3 : 0, "\(name), floor \(floorFirst ? "first" : "last"): \(changed) of \(dark.count) pixels show what is under the floor")
                // Lamp and panel are pure green. Light that came through would raise green and leave red alone.
                let below = try mean(material, mesh, lift: lift, floorFirst: floorFirst, lit: true) / mean(material, mesh, lift: lift, floorFirst: floorFirst, lit: false)
                print("QUICK floor over a lamp, \(name), floor \(floorFirst ? "first" : "last"): red \(below.x), green \(below.y)")
                XCTAssertEqual(below.x, 1, accuracy: 0.01, "\(name): red")
                XCTAssertEqual(below.y, 1, accuracy: 0.01, "\(name): green")
            }
        }
    }

    func testFortyEightMaskedTrianglesLeaveTheEmitterVisibleInTriples() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let mask = MaterialResource(name: "Cut-out", baseColorFactor: [0, 0, 0, 0], alphaMode: .mask(cutoff: 0.5))
        let red = MaterialResource(name: "Emitter", baseColorFactor: [0, 0, 0, 1], emissiveFactor: [1, 0, 0])
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        var reference: [UInt8]?
        for grouped in [false, true] {
            // Every camera ray crosses the interiors of 48 transparent masks
            // before reaching the red triangle at z = -3. Only spacing changes.
            var vertices = [SIMD3<Double>]()
            for i in 0...48 {
                let row = grouped ? (i / 3) * 3 : i
                let z = i == 48 ? -3.0 : -1.0 - Double(row) / 32
                vertices += [[-12, -8, z], [12, -8, z], [0, 16, z]]
            }
            let mesh = try MeshHandle.buildFromRaw(positions: vertices, faceCornerCounts: Array(repeating: 3, count: 49),
                faceVertexIndices: vertices.indices.map { UInt32($0) }, faceMaterialSlots: Array(repeating: 0, count: 48) + [1]).get().mesh
            var doc = DocumentSnapshot.makeEmpty()
            doc.environment.backgroundColor = .zero
            doc.environment.ambientIntensity = 0
            let stack = SceneObject(name: "Stack", collectionID: doc.rootCollectionID,
                kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [mask.id, red.id])))
            doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: mask), .createMaterial(material: red),
                .addObject(object: stack, mesh: mesh)], label: "Stack"), to: doc, selection: .init()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full,
                cameraOverride: .lookAt(eye: .zero, target: [0, 0, -1], aspectRatio: 1), aspectRatio: 1)
            var result: PathTraceTile?
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings,
                plan: .init(width: 16, height: 16)) { result = $0 }
            let tile = try XCTUnwrap(result)
            XCTAssertEqual(tile.beauty.count, 256)
            XCTAssertTrue(tile.beauty.allSatisfy { $0.x > 0.95 && $0.y < 0.01 && $0.z < 0.01 },
                          "Every ray should see the red emitter, triples=\(grouped)")
            var quick = settings
            quick.enableAOVExport = false
            quick.maxBounces = 2
            let frame = try MetalPathTracer(device: device).renderFrame(packet: packet, width: 16, height: 16, settings: quick)
            let bytes = Array(frame.rgba8SRGBBytes)
            XCTAssertGreaterThan(bytes[0], 64)
            if let reference { XCTAssertTrue(reference == bytes) }
            reference = bytes
        }
    }

    func testNinthCoincidentBlendSheetAttenuatesTheShadow() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let clear = try meanShadow([], device: device, settings: settings, realistic: false)
        XCTAssertGreaterThan(simd_reduce_min(clear), 0)
        // One direct lamp, no indirect bounces. Each sheet transmits 75%
        // of the remaining light, including the ninth sheet at the same height.
        for (count, gap) in [(8, 0.0), (9, 0.125), (9, 0.0)] {
            let sheets = (0..<count).map { i in
                (MaterialResource(name: "Sheet \(i)", baseColorFactor: [1, 1, 1, 0.25], alphaMode: .blend), 30 + Double(i) * gap)
            }
            let ratio = try meanShadow(sheets, device: device, settings: settings, realistic: false) / clear
            let expected = pow(0.75, Double(count))
            XCTAssertLessThan(simd_reduce_max(abs(ratio - SIMD3(repeating: expected))), 0.002,
                              "\(count) sheets spaced \(gap) transmitted \(ratio), expected \(expected)")
        }
    }

    func testMixedShadowStackUsesOneCutoffRegardlessOfTraversalOrder() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let settings = PathTracerSettings(samplesPerPixel: 1, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        let clear = try meanShadow([], device: device, settings: settings, realistic: false)
        let half = MaterialResource(name: "Half", baseColorFactor: [1, 1, 1, 0.5], alphaMode: .blend)
        let dark = MaterialResource(name: "Dark", baseColorFactor: [1, 1, 1, 0.99], alphaMode: .blend)
        let glass = MaterialResource(name: "Clear", baseColorFactor: [1, 1, 1, 1], transmissionFactor: 1)
        for order in [[half, dark, glass], [glass, dark, half], [dark, glass, half]] {
            let sheets = order.map { ($0, 30.0) }
            let ratio = try meanShadow(sheets, device: device, settings: settings, realistic: false) / clear
            XCTAssertLessThan(simd_reduce_max(abs(ratio - SIMD3(repeating: 0.005))), 0.0001)
        }
    }

    /// Sheets are given from the bottom up. Only the lamp above them lights the receiver.
    private func meanShadow(_ sheets: [(MaterialResource, Double)], device: any MTLDevice, settings: PathTracerSettings,
                            realistic: Bool, image: PolyCore.ImageResource? = nil) throws -> SIMD3<Double> {
        var doc = DocumentSnapshot.makeDefault()
        for (id, object) in doc.objects { if case .light = object.kind { doc.objects[id]?.renderVisible = false } }
        doc.environment.ambientIntensity = 0
        doc.realisticSurfaces = realistic
        if let image { doc.images[image.id] = image }
        func add(_ mesh: MeshHandle, _ material: MaterialResource, y: Double) throws {
            let object = SceneObject(name: material.name, collectionID: doc.rootCollectionID, transform: Transform(translation: [0, y, 0]),
                                     kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh)], label: material.name),
                                            to: doc, selection: SelectionState()).get().snapshot
        }
        try add(.plane(width: 80, depth: 80), MaterialResource(name: "Floor", baseColorFactor: [0.6, 0.6, 0.6, 1]), y: -1.6)
        for (material, y) in sheets { try add(.plane(width: 200, depth: 200, segX: 3, segZ: 3), material, y: y) }
        let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0, 40, 0]),
                               kind: .light(LightData(kind: .point, intensity: 4000)))
        doc = try DocumentReducer.apply(command: .addObject(object: lamp, mesh: nil), to: doc, selection: SelectionState()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
        var sum = SIMD3<Double>.zero, count = 0.0
        _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 96, height: 96, transparentBackground: true)) { tile in
            for pixel in tile.beauty { sum += SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z)); count += 1 }
        }
        return sum / count
    }

    /// Two sheets of colored glass in exactly the same place tint a shadow like the same sheets with a small gap. A ray of the
    /// view bends into the first sheet and never meets the second, so there only the shadow is compared: the sheets hang high
    /// above the camera, and nothing but the lamp over them gives light.
    func testTwoGlassSheetsInOnePlaceBothTintTheShadow() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let yellow = MaterialResource(name: "Yellow", baseColorFactor: [1, 1, 0.2, 1], roughnessFactor: 0.05, transmissionFactor: 1)
        let pink = MaterialResource(name: "Pink", baseColorFactor: [1, 0.2, 1, 1], roughnessFactor: 0.05, transmissionFactor: 1)
        let settings = PathTracerSettings(samplesPerPixel: 16, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)

        // Shared textures and many glTF files keep the metal in an image, and leave the number at one.
        let notMetal = ImageResource(name: "Not metal", format: .png, width: 8, height: 8, encodedBytes: try MeshHandle.encodeRGBA8ToPNG(
            rgba8: Data((0..<64).flatMap { _ in [255, 13, 0, 255] as [UInt8] }), width: 8, height: 8, isSRGB: false).get())
        func fromImage(_ glass: MaterialResource) -> MaterialResource {
            var made = MaterialResource(name: glass.name + " from an image", baseColorFactor: glass.baseColorFactor, metallicFactor: 1, roughnessFactor: 1,
                                        metallicRoughnessTexture: TextureBinding(imageID: notMetal.id))
            made.transmissionFactor = glass.transmissionFactor
            return made
        }

        func mean(_ sheets: [(MaterialResource, Double)], realistic: Bool) throws -> SIMD3<Double> {
            try meanShadow(sheets, device: device, settings: settings, realistic: realistic, image: notMetal)
        }

        // Realistic surfaces, which every new scene has, change reflections and never which glass lets a lamp through.
        for realistic in [false, true] {
            let none = try mean([], realistic: realistic), one = try mean([(yellow, 30)], realistic: realistic), apart = try mean([(yellow, 30), (pink, 30.1)], realistic: realistic)
            XCTAssertGreaterThan(none.z, one.z * 1.2, "the first sheet has to matter")
            XCTAssertGreaterThan(one.y, apart.y * 1.2, "the second sheet has to matter")
            for (name, sheets) in [("yellow first", [(yellow, 30.0), (pink, 30.0)]), ("pink first", [(pink, 30.0), (yellow, 30.0)])] {
                let together = try mean(sheets, realistic: realistic), off = simd_reduce_max(abs(together - apart) / apart)
                XCTAssertLessThan(off, 0.03, "\(name), realistic surfaces \(realistic ? "on" : "off"): \(together), apart \(apart), one sheet \(one), none \(none)")
            }
            for (name, sheets, plain) in [("one", [(fromImage(yellow), 30.0)], one), ("two", [(fromImage(yellow), 30.0), (fromImage(pink), 30.0)], apart)] {
                let read = try mean(sheets, realistic: realistic), off = simd_reduce_max(abs(read - plain) / plain)
                XCTAssertLessThan(off, 0.03, "\(name) from images, realistic surfaces \(realistic ? "on" : "off"): \(read), by number \(plain)")
            }
        }
    }

    func testOpenEdgesCancelAcrossSlotsAndKeepFirstSlotOnOddIncidence() {
        // Two independently indexed faces coincide at a material seam.
        let triangle: [SIMD3<Float>] = [[0,0,0], [1,0,0], [0,1,0]]
        let points = triangle + triangle + triangle.map { $0 + SIMD3<Float>(2,0,0) }
        let vertices = points.map { PTVertex(positionAndU: SIMD4($0, 0), normalAndV: .zero) }
        func slots(_ faces: [[UInt32]]) -> Set<UInt32> {
            let slots: [UInt32] = [4,1,7,9]
            let ranges = faces.indices.map { GPUSubmeshRange(materialSlot: slots[$0], indexOffset: 3*$0, indexCount: 3) }
            return OpenSurfaces.slots(vertices: vertices, indices: faces.flatMap { $0 }, submeshes: ranges)
        }
        let base: [[UInt32]] = [[0,1,2], [5,4,3], [6,7,8]]
        XCTAssertEqual(slots(base), [7])
        XCTAssertEqual(slots(base + [[3,4,5]]), [4,7])
        XCTAssertEqual(slots(base + [[0,0,0]]), [7])
        XCTAssertEqual(slots([[0,1,2],[3,4,5]]), [4])
    }

    func testOnlyShapesWithoutAnInsideAreOpen() throws {
        func open(_ mesh: MeshHandle, dropping count: Int = 0) throws -> Bool {
            let shown = try mesh.triangulateDisplay().get().displayMesh
            let vertices = shown.vertices.map { PTVertex(positionAndU: SIMD4($0.position.x, $0.position.y, $0.position.z, 0), normalAndV: .zero) }
            let indices = Array(shown.indices.dropLast(count * 3))
            return OpenSurfaces.slots(vertices: vertices, indices: indices, submeshes: [.init(materialSlot: 0, indexOffset: 0, indexCount: indices.count)]) == [0]
        }
        XCTAssertTrue(try open(.plane(width: 1, depth: 2, segX: 40, segZ: 40)))
        XCTAssertFalse(try open(.cube(size: [1, 1, 0.01])))
        let ball = MeshHandle.uvSphere(id: MeshID(), radius: 1, segments: 48, rings: 24)
        XCTAssertFalse(try open(ball))
        XCTAssertFalse(try open(ball, dropping: 6), "a small hole")
        XCTAssertTrue(try open(ball, dropping: ball.triangulateDisplay().get().displayMesh.indices.count / 6), "half a ball")
    }

    /// The back of a petal is lit by what is in front of it. How far away the camera stands does not matter.
    func testTheBackOfAPetalLooksTheSameFromFarAway() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        for (name, units, glass) in [("petal", false, false), ("petal in real light units", true, false), ("pane", false, true)] {
            var doc = DocumentSnapshot.makeDefault()
            for id in doc.objects.keys { doc.objects[id]?.renderVisible = false }
            doc.calibratedLighting = units
            var material = MaterialResource(name: name, baseColorFactor: [0.8, 0.3, 0.4, 1], roughnessFactor: 0.6)
            material.metallicFactor = 0
            material.doubleSided = true
            if glass { material.transmissionFactor = 0.5 } else { material.subsurfaceFactor = 0.6; material.subsurfaceColor = [0.9, 0.2, 0.1] }
            let mesh = MeshHandle.plane(width: 0.2, depth: 0.2)
            let sheet = SceneObject(name: name, collectionID: doc.rootCollectionID, transform: .identity,
                                    kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
            // Below the sheet and beside the camera's way.
            let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: [0.6, -0.8, 0]),
                                   kind: .light(LightData(kind: .point, intensity: 30)))
            doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: sheet, mesh: mesh), .addObject(object: lamp, mesh: nil)], label: name),
                                            to: doc, selection: SelectionState()).get().snapshot
            func color(_ distance: Double) throws -> SIMD3<Double> {
                let eye = simd_normalize(SIMD3<Double>(0, -1, 0.4)) * distance
                let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
                    .lookAt(eye: eye, target: .zero, projection: .perspective(focalLengthMM: 200 * distance), aspectRatio: 1))
                var sum = SIMD3<Double>.zero, count = 0.0
                _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 256, maxBounces: 4, enableDenoiser: false, enableAOVExport: true),
                                                                    plan: PathTraceTilePlan(width: 48, height: 48, transparentBackground: true)) { tile in
                    for pixel in tile.beauty { sum += SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z)); count += 1 }
                }
                return sum / count
            }
            let near = try color(1), far = try color(50)
            print("PETAL \(name): \(near) from 1 m, \(far) from 50 m")
            XCTAssertGreaterThan(near.max(), 1e-3, name)
            XCTAssertLessThan(simd_reduce_max(abs(far - near) / near), 0.08, "\(name): \(near) from 1 m, \(far) from 50 m")
        }
    }
}
