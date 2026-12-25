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
