import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import simd
import XCTest

/// Set MACPOLY_COPY_PICTURES to a folder to keep pictures of a brick wall and a wooden floor, before and after.
/// MACPOLY_COPY_SIZE sets their width.
final class CopyVarietyTests: XCTestCase {
    private typealias Made = (material: MaterialResource, images: [PolyCore.ImageResource])

    func testTheNumberBelongsToThePieceAndStaysTheSame() {
        let object = ObjectID(uuidString: "11111111-2222-3333-4444-555555555555")!
        XCTAssertEqual(CopyLooks.number(object), CopyLooks.number(object))
        let pieces = (0..<4_000).map { CopyLooks.number(object, piece: $0) }
        XCTAssertGreaterThan(Set(pieces).count, 3_990)
        XCTAssertTrue(pieces.allSatisfy { $0 > 0 && $0 < 1 << 24 })
        XCTAssertNotEqual(CopyLooks.number(ObjectID()), CopyLooks.number(ObjectID()))
        // The path tracer carries the number as a float.
        XCTAssertTrue(pieces.allSatisfy { UInt32(Float($0)) == $0 })
        let place = RenderPlacement(localMatrix: matrix_identity_float4x4, stableID: 7)
        XCTAssertEqual(GPUPlacement(place, of: object).copy, pieces[7])
    }

    func testLooksStayInRangeAndSpreadBothWays() {
        let gentle = CopyLooks.settings(material { $0.copyVariety = .gentle })
        let looks = (1...4_000).map { CopyLook(copy: UInt32($0 * 4_001), settings: gentle) }
        let bright = looks.map(\.color.y), rough = looks.map(\.roughness)
        XCTAssertGreaterThan(bright.min()!, 0.79)
        XCTAssertLessThan(bright.max()!, 1.26)
        XCTAssertGreaterThan(rough.min()!, 0.74)
        XCTAssertLessThan(rough.max()!, 1.35)
        XCTAssertEqual(Double(looks.filter { $0.color.y > 1 }.count) / 4_000, 0.5, accuracy: 0.04)
        XCTAssertEqual(Double(looks.filter { $0.roughness > 1 }.count) / 4_000, 0.5, accuracy: 0.04)
        XCTAssertTrue(looks.allSatisfy { $0.slide == .zero })
        XCTAssertEqual(CopyLook(copy: 0, settings: gentle), CopyLook(copy: 5, settings: 0))
    }

    func testPicturesOnlyMoveWhereAnotherPartFits() {
        func settings(_ edit: (inout MaterialResource) -> Void) -> UInt32 {
            CopyLooks.settings(material { $0.copyVariety = CopyVariety(shift: true); $0.baseColorTexture = TextureBinding(imageID: ImageID()); edit(&$0) })
        }
        XCTAssertEqual(CopyLooks.settings(material { _ in }), 0)
        XCTAssertEqual(settings { _ in }, 1 << 16)
        XCTAssertEqual(settings { $0.alphaMode = .mask(cutoff: 0.5) }, 0)
        XCTAssertEqual(settings { $0.transmissionFactor = 1 }, 0)
        XCTAssertEqual(settings { $0.baseColorTexture?.wrapS = .clampToEdge }, 0)
        XCTAssertEqual(settings { $0.baseColorTexture?.udimTiles = [1002: ImageID()] }, 0)
        XCTAssertEqual(settings { $0.occlusionTexture = TextureBinding(imageID: ImageID(), uvLayerID: 9) }, 0)
    }

    /// Sixteen gray cards: all alike without the setting, and with it the same sixteen tones in every renderer.
    func testAllRenderersGiveACardTheSameTone() throws {
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device)
        func tones(_ rgba: [UInt8]) -> [Double] {
            (0..<16).map { card in
                let x = card % 4 * 32 + 16, y = card / 4 * 32 + 16
                return Double(rgba[(y * 128 + x) * 4 + 1])
            }
        }
        let alike = try cards { _ in }, varied = try cards { $0.copyVariety = CopyVariety(tone: 1) }
        let size = RenderSettings(width: 128, height: 128)
        let before = tones(try raster.renderFrame(packet: alike, settings: size).rgba8SRGBBytes)
        let live = tones(try raster.renderFrame(packet: varied, settings: size).rgba8SRGBBytes)
        XCTAssertLessThan(before.max()! - before.min()!, 4)
        XCTAssertGreaterThan(live.max()! - live.min()!, 40)
        // The expected order comes from the same numbers on the processor.
        let settings = CopyLooks.settings(try XCTUnwrap(varied.materials.values.first))
        let wanted = varied.instances.map { Double(CopyLook(copy: CopyLooks.number($0.objectID), settings: settings).color.y) }
        XCTAssertGreaterThan(likeness(live, wanted), 0.97)
        XCTAssertEqual(tones(try raster.renderFrame(packet: varied, settings: size).rgba8SRGBBytes), live, "Nothing flickers.")
        guard device.supportsRaytracing else { return }
        let traced = tones(try MetalPathTracer(device: device).renderFrame(packet: varied, width: 128, height: 128,
            settings: PathTracerSettings(samplesPerPixel: 64, maxBounces: 1, enableDenoiser: false)).rgba8SRGBBytes)
        XCTAssertGreaterThan(likeness(traced, wanted), 0.95)
    }

    /// How closely two rows of numbers rise and fall together, from -1 to 1.
    private func likeness(_ a: [Double], _ b: [Double]) -> Double {
        let x = a.reduce(0, +) / Double(a.count), y = b.reduce(0, +) / Double(b.count)
        let both = zip(a, b).reduce(0) { $0 + ($1.0 - x) * ($1.1 - y) }
        let own = a.reduce(0) { $0 + ($1 - x) * ($1 - x) } * b.reduce(0) { $0 + ($1 - y) * ($1 - y) }
        return own > 0 ? both / own.squareRoot() : 0
    }

    private func material(_ edit: (inout MaterialResource) -> Void) -> MaterialResource {
        var material = MaterialResource(name: "Card", baseColorFactor: [0.3, 0.3, 0.3, 1], roughnessFactor: 1)
        edit(&material)
        return material
    }

    private func cards(_ edit: (inout MaterialResource) -> Void) throws -> RenderPacket {
        let mesh = MeshHandle.cube(size: [0.9, 0.9, 0.1])
        let places = (0..<16).map { Transform(translation: [Double($0 % 4) - 1.5, 1.5 - Double($0 / 4), 0]) }
        return packet(scene([(mesh, places, (material(edit), []))], light: [0, 0, 0], intensity: 3), eye: [0, 0, 6], target: .zero, projection: .orthographic(width: 4), aspect: 1)
    }

    private func scene(_ groups: [(MeshHandle, [Transform], Made)], light turn: SIMD3<Double>, intensity: Double) -> DocumentSnapshot {
        var doc = DocumentSnapshot.makeEmpty(name: "Copies")
        doc.realisticSurfaces = true
        func add(_ object: SceneObject) {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        for (mesh, places, made) in groups {
            doc.meshes[mesh.meshID] = mesh
            doc.materials[made.material.id] = made.material
            for image in made.images { doc.images[image.id] = image }
            for (n, place) in places.enumerated() {
                // The same identities in every picture, so before and after differ only in the setting.
                let id = ObjectID(uuidString: String(format: "00000000-0000-4000-8000-%012X", doc.objects.count * 7919 + n))!
                add(SceneObject(id: id, name: "Copy", collectionID: doc.rootCollectionID, transform: place,
                                kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [made.material.id]))))
            }
        }
        add(SceneObject(name: "Sun", collectionID: doc.rootCollectionID, transform: Transform(translation: .zero, rotation: .fromEulerXYZDegrees(turn), scale: .one),
                        kind: .light(LightData(kind: .directional, color: [1, 0.86, 0.68], intensity: intensity))))
        return doc
    }

    private func packet(_ doc: DocumentSnapshot, eye: SIMD3<Double>, target: SIMD3<Double>, projection: CameraProjection, aspect: Double) -> RenderPacket {
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: projection, near: 0.01, far: 100, aspectRatio: aspect)
        return SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: aspect)
    }

    func testPicturesOfAWallAndAFloor() throws {
        let environment = ProcessInfo.processInfo.environment
        guard let path = environment["MACPOLY_COPY_PICTURES"] else { throw XCTSkip("Only draws pictures") }
        guard let device = MTLCreateSystemDefaultDevice() else { throw XCTSkip("No Metal device") }
        let raster = try OffscreenRenderer(device: device), tracer = device.supportsRaytracing ? try MetalPathTracer(device: device) : nil
        let width = environment["MACPOLY_COPY_SIZE"].flatMap(Int.init) ?? 480, height = width * 9 / 16
        let brick = MeshHandle.cube(size: [0.215, 0.065, 0.1]), plank = MeshHandle.cube(size: [1.2, 0.02, 0.14])
        var bricks: [Transform] = [], planks: [Transform] = []
        for row in 0..<16 {
            let shift: Double = row % 2 == 0 ? 0 : 0.1125, y: Double = Double(row) * 0.075 + 0.0325
            for n in 0..<11 { bricks.append(Transform(translation: [Double(n) * 0.225 - 1.2 + shift, y, 0])) }
        }
        for row in 0..<14 {
            let shift: Double = Double(row * 5 % 7) * 0.17, z: Double = Double(row) * 0.142 - 1
            for n in 0..<4 { planks.append(Transform(translation: [Double(n) * 1.203 - 2 + shift, 0, z])) }
        }
        func real(_ id: String) throws -> Made { try XCTUnwrap(RealMaterial.all.first { $0.id == id }, id).make(pixels: 1024) }
        let mortar: Made = (MaterialResource(name: "Mortar", baseColorFactor: [0.42, 0.39, 0.35, 1], roughnessFactor: 0.95), [])
        let clay: Made = (MaterialResource(name: "Clay", baseColorFactor: [0.40, 0.13, 0.075, 1], roughnessFactor: 0.8), [])
        let back = (MeshHandle.cube(size: [3, 1.4, 0.08]), [Transform(translation: [0, 0.6, -0.002])], mortar)
        for (name, shift, variety) in [("before", false, nil), ("gentle", false, CopyVariety.gentle), ("gentle-shift", true, CopyVariety(tone: 0.35, shine: 0.35, shift: true)),
                                       ("strong", true, CopyVariety(tone: 0.8, shine: 0.8, shift: true))] as [(String, Bool, CopyVariety?)] {
            var red = clay, oak = try real("oak-natural")
            red.material.copyVariety = variety
            oak.material.copyVariety = variety
            if shift { XCTAssertTrue(oak.material.canShiftCopies) }
            let shots = [("wall", packet(scene([(brick, bricks, red), back], light: [-38, 42, 0], intensity: 4), eye: [0.55, 0.75, 1.9], target: [0, 0.6, 0], projection: .perspective(focalLengthMM: 40), aspect: 16.0 / 9)),
                         ("floor", packet(scene([(plank, planks, oak)], light: [-32, -150, 0], intensity: 4), eye: [0.2, 0.95, 1.7], target: [0, 0, -0.1], projection: .perspective(focalLengthMM: 32), aspect: 16.0 / 9))]
            for (view, shot) in shots {
                let live = try raster.renderFrame(packet: shot, settings: RenderSettings(width: width, height: height))
                XCTAssertEqual(raster.cache.surfaceDiagnostics, [])
                try live.pngData.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(view)-\(name)-live.png"))
                if let tracer, name != "strong" {
                    let final = try tracer.renderFrame(packet: shot, width: width, height: height,
                                                       settings: PathTracerSettings(samplesPerPixel: 96, maxBounces: 3, enableDenoiser: false))
                    try final.pngData.write(to: URL(fileURLWithPath: path).appendingPathComponent("\(view)-\(name)-final.png"))
                }
            }
        }
    }
}
