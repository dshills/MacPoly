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

        func picture(_ material: MaterialResource, _ mesh: MeshHandle, lift: Double, floorFirst: Bool, lit: Bool) throws -> [SIMD4<Float>] {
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
            let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, aspectRatio: 1)
            var pixels: [SIMD4<Float>] = []
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: PathTraceTilePlan(width: 96, height: 96, transparentBackground: true)) { pixels += $0.beauty }
            return pixels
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
            }
        }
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

        /// The mean color of the picture. Sheets are given from the bottom up.
        func mean(_ sheets: [(MaterialResource, Double)]) throws -> SIMD3<Double> {
            var doc = DocumentSnapshot.makeDefault()
            for (id, object) in doc.objects { if case .light = object.kind { doc.objects[id]?.renderVisible = false } }
            doc.environment.ambientIntensity = 0
            doc.images[notMetal.id] = notMetal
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

        let none = try mean([]), one = try mean([(yellow, 30)]), apart = try mean([(yellow, 30), (pink, 30.1)])
        XCTAssertGreaterThan(none.z, one.z * 1.2, "the first sheet has to matter")
        XCTAssertGreaterThan(one.y, apart.y * 1.2, "the second sheet has to matter")
        for (name, sheets) in [("yellow first", [(yellow, 30.0), (pink, 30.0)]), ("pink first", [(pink, 30.0), (yellow, 30.0)])] {
            let together = try mean(sheets), off = simd_reduce_max(abs(together - apart) / apart)
            XCTAssertLessThan(off, 0.03, "\(name): \(together), apart \(apart), one sheet \(one), none \(none)")
        }
        for (name, sheets, plain) in [("one", [(fromImage(yellow), 30.0)], one), ("two", [(fromImage(yellow), 30.0), (fromImage(pink), 30.0)], apart)] {
            let read = try mean(sheets), off = simd_reduce_max(abs(read - plain) / plain)
            XCTAssertLessThan(off, 0.03, "\(name) from images: \(read), by number \(plain)")
        }
    }
}
