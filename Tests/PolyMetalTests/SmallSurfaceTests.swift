import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

/// Hairs, blades of grass and jewelry are made of triangles far smaller than a square millimeter.
final class SmallSurfaceTests: XCTestCase {
    private func mean(_ mesh: MeshHandle, _ material: MaterialResource, turned: Quatd = Quatd(axis: [1, 0, 0], angleRadians: 0), lamp place: SIMD3<Double>, units: Bool,
                      eye: SIMD3<Double>, target: SIMD3<Double>, focal: Double, sky: Double = 0, samples: Int = 64) throws -> SIMD3<Double> {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        var doc = DocumentSnapshot.makeDefault()
        for id in doc.objects.keys { doc.objects[id]?.renderVisible = false }
        doc.calibratedLighting = units
        doc.environment.ambientIntensity = sky
        let object = SceneObject(name: "Shape", collectionID: doc.rootCollectionID, transform: Transform(rotation: turned),
                                 kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id])))
        let lamp = SceneObject(name: "Lamp", collectionID: doc.rootCollectionID, transform: Transform(translation: place),
                               kind: .light(LightData(kind: .point, intensity: 30)))
        doc = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: material), .addObject(object: object, mesh: mesh), .addObject(object: lamp, mesh: nil)],
                                                        label: "Shape"), to: doc, selection: SelectionState()).get().snapshot
        let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
            .lookAt(eye: eye, target: target, projection: .perspective(focalLengthMM: focal), aspectRatio: 1))
        var sum = SIMD3<Double>.zero, count = 0.0
        _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false),
                                                            plan: PathTraceTilePlan(width: 48, height: 48, transparentBackground: true)) { tile in
            for pixel in tile.beauty { sum += SIMD3(Double(pixel.x), Double(pixel.y), Double(pixel.z)); count += 1 }
        }
        return sum / count
    }

    /// A wall made of tiny triangles is lit like the same wall in two large ones. A lamp above it shows wrong normals best,
    /// because those point straight up.
    func testTinyTrianglesAreLitLikeLargeOnes() throws {
        let material = MaterialResource(name: "Black hair", baseColorFactor: [0.05, 0.04, 0.03, 1], roughnessFactor: 0.4)
        let upright = Quatd(axis: [1, 0, 0], angleRadians: .pi / 2)
        for units in [false, true] {
            for (side, lamp) in [("side", SIMD3<Double>(1.5, 0.1, 0.4)), ("above", [0, 1.5, 0.1]), ("behind", [0, 0.8, -0.8])] {
                func look(_ parts: UInt32) throws -> SIMD3<Double> {
                    try mean(.plane(width: 0.04, depth: 0.04, segX: parts, segZ: parts), material, turned: upright, lamp: lamp, units: units,
                             eye: [0, 0.05, 0.5], target: .zero, focal: 700)
                }
                let large = try look(1), tiny = try look(120) // A third of a millimeter each
                print("TINY \(side), units \(units): \(large) in two triangles, \(tiny) in many")
                if side != "behind" { XCTAssertGreaterThan(large.max(), 1e-5, side) }
                for c in 0..<3 { XCTAssertEqual(tiny[c], large[c], accuracy: max(1e-5, large[c] * 0.02), "lamp \(side), units \(units)") }
            }
        }
    }

    /// Hairs are tubes without ends. The sky lights them inside. Looking into one, the camera's distance must not color what it sees.
    func testLookingIntoATubeIsTheSameFromFarAway() throws {
        var skin = MaterialResource(name: "Hair", baseColorFactor: [0.8, 0.5, 0.4, 1], roughnessFactor: 0.6)
        skin.subsurfaceFactor = 0.6
        skin.subsurfaceColor = [0.9, 0.2, 0.1]
        skin.doubleSided = true
        let tube = MeshHandle.cylinder(radius: 0.2, height: 2, segments: 48, capEnds: false)
        for units in [false, true] {
            func look(_ distance: Double) throws -> SIMD3<Double> {
                let target = SIMD3<Double>(0, 1, 0)
                return try mean(tube, skin, lamp: [0.1, 1.6, 0.05], units: units, eye: target + simd_normalize(SIMD3(0.4, 1, 0)) * distance,
                                target: target, focal: 300 * distance, sky: 1, samples: 256)
            }
            let near = try look(1), far = try look(50)
            print("TUBE units \(units): \(near) from 1 m, \(far) from 50 m")
            XCTAssertGreaterThan(near.min(), 1e-4)
            XCTAssertLessThan(simd_reduce_max(abs(far - near) / near), 0.08, "\(near) from 1 m, \(far) from 50 m")
        }
    }

    /// The rounded foot of a block leaves a narrow gap to what it stands on. Little light finds its way in there, so the first samples
    /// of a pixel often all come back black. That must not count as finished.
    func testNoBlackPixelsWhereARoundedBlockStandsOnAPlinth() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        // The last one is what a new project has.
        for (name, units, surfaces, focal) in [("older scene", false, false, 80.0), ("real light units", true, false, 80), ("new scene", false, true, 80), ("new scene from afar", false, true, 25), ("new scene, close", false, true, 300)] {
            var doc = DocumentSnapshot.makeDefault()
            doc.realisticSurfaces = surfaces
            for id in doc.objects.keys where doc.objects[id]?.kind.meshData != nil { doc.objects[id]?.renderVisible = false }
            doc.calibratedLighting = units
            let stone = MaterialResource(name: "Stone", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 0.6)
            let blue = MaterialResource(name: "Blue", baseColorFactor: [0.2, 0.35, 0.7, 1], roughnessFactor: 0.4)
            let plinth = MeshHandle.cylinder(radius: 1.35, height: 0.28, segments: 96), id = MeshID()
            let block = try ParametricMeshGenerators.roundedBox(id: id, width: 0.46, height: 0.86, depth: 0.46, bevelRadius: 0.07, segments: 4)
            var commands: [DocumentCommand] = [.createMaterial(material: stone), .createMaterial(material: blue)]
            for (part, mesh, material, place, turn) in [("Plinth", plinth, stone, SIMD3<Double>(0, 0.14, 0), 0.0), ("Block", block, blue, [-0.68, 0.71, 0.36], 24.0)] {
                commands.append(.addObject(object: SceneObject(name: part, collectionID: doc.rootCollectionID,
                    transform: Transform(translation: place, rotation: Quatd.fromEulerXYZDegrees([0, turn, 0])),
                    kind: .mesh(MeshObjectData(meshID: mesh.meshID, materialSlots: [material.id]))), mesh: mesh))
            }
            doc = try DocumentReducer.apply(command: .batch(commands: commands, label: "Block"), to: doc, selection: SelectionState()).get().snapshot
            let packet = SceneEvaluator().evaluate(snapshot: doc, quality: .full, cameraOverride:
                .lookAt(eye: [-0.3, 0.75, 1.7], target: [-0.68, 0.29, 0.6], projection: .perspective(focalLengthMM: focal), aspectRatio: 1.5))
            var light: [Double] = []
            _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: PathTracerSettings(samplesPerPixel: 128, maxBounces: 6, enableDenoiser: false),
                                                                plan: PathTraceTilePlan(width: 480, height: 320, tileSize: 480, transparentBackground: true)) { tile in
                light += tile.beauty.filter { $0.w > 0.99 }.map { Double($0.x + $0.y + $0.z) / 3 }
            }
            light.sort()
            let middle = light[light.count / 2], black = light.filter { $0 < middle * 0.005 }.count
            print("FOOT \(name): \(light.count) pixels, middle \(middle), darkest \(light.prefix(5)), \(black) black, \(light.filter { $0 < middle * 0.05 }.count) below a twentieth")
            XCTAssertGreaterThan(middle, 1e-5)
            XCTAssertEqual(black, 0, name)
        }
    }
}
