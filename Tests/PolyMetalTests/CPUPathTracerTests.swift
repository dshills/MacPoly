import Foundation
import Metal
import simd
import XCTest
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class CPUPathTracerTests: XCTestCase {
    func testPortableCropDeterminismAndAOVs() throws {
        let packet = SceneEvaluator().evaluate(snapshot:.makeDefault(),quality:.full)
        let config = PathTracerSettings(samplesPerPixel:3,maxBounces:3,enableDenoiser:true,enableAOVExport:true)
        let renderer = CPUPathTracer()
        var reference: PathTraceTile?
        try renderer.renderTiles(packet:packet,settings:config,plan:.init(width:61,height:41,tileSize:64)) {
            reference = $0
        }
        let whole = try XCTUnwrap(reference)
        XCTAssertTrue(whole.depth.contains { $0 > 0 })
        XCTAssertTrue(whole.beauty.contains { $0.x > 0 })
        let plan = PathTraceTilePlan(width:61,height:41,tileSize:17,cropX:5,cropY:3,cropWidth:47,cropHeight:31)
        var covered = 0
        try renderer.renderTiles(packet:packet,settings:config,plan:plan) { tile in
            let direct = try XCTUnwrap(tile.passes["Direct"])
            let indirect = try XCTUnwrap(tile.passes["Indirect"])
            let emission = try XCTUnwrap(tile.passes["Emission"])
            let diffuse = try XCTUnwrap(tile.passes["Diffuse"])
            let glossy = try XCTUnwrap(tile.passes["Glossy"])
            let transmission = try XCTUnwrap(tile.passes["Transmission"])
            for i in tile.beauty.indices {
                let j = (tile.y+3+i/tile.width)*61 + tile.x+5+i%tile.width
                XCTAssertEqual(tile.beauty[i],whole.beauty[j])
                XCTAssertEqual(tile.rgba8[i*4..<(i+1)*4],whole.rgba8[j*4..<(j+1)*4])
                let sum = direct[i] + indirect[i] + emission[i]
                let lobes = diffuse[i] + glossy[i] + transmission[i] + emission[i]
                for k in 0..<3 {
                    XCTAssertEqual(sum[k],whole.beauty[j][k],accuracy:1e-5)
                    XCTAssertEqual(lobes[k],whole.beauty[j][k],accuracy:1e-5)
                }
                covered += 1
            }
        }
        XCTAssertEqual(covered,47*31)
        XCTAssertThrowsError(try renderer.renderTiles(packet:packet,settings:config,plan:plan,
            isCancelled:{ true },consume:{ _ in XCTFail("Cancelled tile published") })) {
            XCTAssertTrue($0 is CancellationError)
        }
    }

    /// A lamp is as bright on the processor as on the graphics chip, whatever its size and with or without physical units.
    func testLampsAreAsBrightAsOnTheGraphicsChip() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Requires a ray-tracing Metal GPU.") }
        let lamps: [(String, LightKind)] = [("large panel", .area(width: 2, height: 1.5)), ("small panel", .area(width: 0.4, height: 0.3)),
                                            ("point", .point), ("spot", .spot(innerConeDegrees: 20, outerConeDegrees: 40))]
        let settings = PathTracerSettings(samplesPerPixel: 32, maxBounces: 1, enableDenoiser: false, enableAOVExport: true)
        for calibrated in [false, true] {
            for (name, kind) in lamps {
                var scene = DocumentSnapshot.makeDefault()
                for id in scene.objectOrder where scene.objects[id]?.kind.cameraData == nil { scene.objects[id]?.renderVisible = false }
                scene.environment.ambientIntensity = 0
                let floor = MeshHandle.plane(width: 8, depth: 8), chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], roughnessFactor: 1)
                let ground = SceneObject(name: "Floor", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [chalk.id])))
                let down = Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)
                let lamp = SceneObject(name: "Lamp", collectionID: scene.rootCollectionID, transform: Transform(translation: [0, 2, 0], rotation: down),
                                       kind: .light(LightData(kind: kind, intensity: 6)))
                scene = try DocumentReducer.apply(command: .batch(commands: [.createMaterial(material: chalk), .addObject(object: ground, mesh: floor),
                    .addObject(object: lamp, mesh: nil)], label: "Lamp"), to: scene, selection: SelectionState()).get().snapshot
                let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
                let plan = PathTraceTilePlan(width: 48, height: 48, transparentBackground: true, calibrated: calibrated)
                func mean(_ render: ((PathTraceTile) throws -> Void) throws -> Void) throws -> Double {
                    var sum = 0.0, count = 0.0
                    try render { tile in for pixel in tile.beauty { sum += Double(pixel.y); count += 1 } }
                    return sum / count
                }
                let chip = try mean { _ = try MetalPathTracer(device: device).renderTiles(packet: packet, settings: settings, plan: plan, consume: $0) }
                let processor = try mean { _ = try CPUPathTracer().renderTiles(packet: packet, settings: settings, plan: plan, consume: $0) }
                XCTAssertGreaterThan(chip, 0.001, name)
                XCTAssertEqual(processor / chip, 1, accuracy: 0.03, "\(name), \(calibrated ? "with" : "without") physical units: \(processor) against \(chip)")
            }
        }
    }

    /// Clear glass under an even sky all but vanishes, however few bounces are chosen. Light that is cut short inside it would leave it black.
    func testGlassStaysClearWithFewBounces() throws {
        var scene = DocumentSnapshot.makeEmpty(name: "Glass")
        scene.realisticSurfaces = true
        scene.environment.backgroundColor = [0.5, 0.5, 0.5]
        scene.environment.ambientIntensity = 1
        let glass = MaterialResource(name: "Glass", baseColorFactor: [1, 1, 1, 1], metallicFactor: 0, roughnessFactor: 0, transmissionFactor: 1, ior: 1.5)
        let mesh = MeshID()
        scene.materials[glass.id] = glass
        scene.meshes[mesh] = .uvSphere(id: mesh, radius: 1, segments: 48, rings: 24)
        let ball = SceneObject(name: "Ball", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: mesh, materialSlots: [glass.id])))
        scene.objects[ball.id] = ball
        scene.objectOrder.append(ball.id)
        scene.collections[scene.rootCollectionID]?.objectIDs.append(ball.id)
        let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 0, 6), target: .zero, aspectRatio: 1))
        for bounces in [1, 2, 16] {
            var seen: [Float] = []
            try CPUPathTracer().renderTiles(packet: packet, settings: .init(samplesPerPixel: 64, maxBounces: bounces, enableDenoiser: false),
                                            plan: .init(width: 32, height: 32, tileSize: 64)) { tile in
                for y in 14..<18 { for x in 14..<18 { seen.append(tile.beauty[y * tile.width + x].y) } }
                XCTAssertEqual(tile.beauty[0].y, 0.5, accuracy: 0.01, "the sky")
            }
            XCTAssertEqual(seen.reduce(0, +) / Float(seen.count), 0.5, accuracy: 0.03, "\(bounces) bounces")
        }
    }

    /// Realistic surfaces change how a surface reflects, never how strong a lamp is. Only real-world light units do that.
    func testRealisticSurfacesKeepTheStrengthOfLampsOnTheProcessor() throws {
        let kinds: [(String, LightKind)] = [("panel", .area(width: 1, height: 0.75)), ("point", .point), ("spot", .spot(innerConeDegrees: 20, outerConeDegrees: 40))]
        for (name, kind) in kinds {
            func brightness(realistic: Bool) throws -> Float {
                var scene = DocumentSnapshot.makeEmpty(name: "Lamp")
                scene.realisticSurfaces = realistic
                scene.environment.ambientIntensity = 0
                scene.environment.backgroundColor = [0, 0, 0]
                let chalk = MaterialResource(name: "Chalk", baseColorFactor: [0.7, 0.7, 0.7, 1], metallicFactor: 0, roughnessFactor: 1)
                let floor = MeshHandle.plane(width: 8, depth: 8)
                scene.materials[chalk.id] = chalk
                scene.meshes[floor.meshID] = floor
                for object in [SceneObject(name: "Floor", collectionID: scene.rootCollectionID, kind: .mesh(MeshObjectData(meshID: floor.meshID, materialSlots: [chalk.id]))),
                               SceneObject(name: "Lamp", collectionID: scene.rootCollectionID,
                                           transform: Transform(translation: [0, 2, 0], rotation: Quatd(axis: [1, 0, 0], angleRadians: -.pi / 2)),
                                           kind: .light(LightData(kind: kind, intensity: 6)))] {
                    scene.objects[object.id] = object
                    scene.objectOrder.append(object.id)
                    scene.collections[scene.rootCollectionID]?.objectIDs.append(object.id)
                }
                let packet = SceneEvaluator().evaluate(snapshot: scene, quality: .full, cameraOverride: .lookAt(eye: SIMD3(0, 3, 4), target: .zero, aspectRatio: 1))
                var sum: Float = 0
                try CPUPathTracer().renderTiles(packet: packet, settings: .init(samplesPerPixel: 32, maxBounces: 1, enableDenoiser: false),
                                                plan: .init(width: 32, height: 32, tileSize: 64)) { tile in sum += tile.beauty.reduce(0) { $0 + $1.y } }
                return sum
            }
            let plain = try brightness(realistic: false)
            XCTAssertGreaterThan(plain, 0.1, name)
            XCTAssertEqual(try brightness(realistic: true) / plain, 1, accuracy: 0.1, name)
        }
    }
}
