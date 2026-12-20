import XCTest
import Metal
import simd
import PolyCore
import PolyEvaluation
@testable import PolyMetal

final class TransportPassTests: XCTestCase {
    private func tracer() throws -> MetalPathTracer {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else {
            throw XCTSkip("Hardware path tracing is unavailable.")
        }
        return try MetalPathTracer(device: device)
    }

    private func sample(_ tracer: MetalPathTracer, light: LightKind = .directional, intensity: Double = 1,
                        distance: Double = 1, emission: Double = 0, ambient: Double = 0,
                        transmission: Double = 0, linked: Bool? = nil, panoramic: Bool = false) throws -> PathTraceTile {
        let mesh = try MeshHandle.buildFromRaw(
            positions: [SIMD3(-1,-1,0), SIMD3(1,-1,0), SIMD3(1,1,0), SIMD3(-1,1,0)],
            faceCornerCounts: [4], faceVertexIndices: [0,1,2,3],
            cornerUVs: [[0,0],[1,0],[1,1],[0,1]]).get().mesh
        let material = MaterialResource(baseColorFactor: [0.5,0.5,0.5,1], metallicFactor: 0, roughnessFactor: 1,
            emissiveFactor: [emission,0,0], transmissionFactor: transmission)
        var scene = DocumentSnapshot.makeEmpty()
        let root = scene.rootCollectionID
        let panel = SceneObject(name: "Panel", collectionID: root,
            kind: .mesh(.init(meshID: mesh.meshID,materialSlots: [material.id])))
        let camera = SceneObject(name: "Camera", collectionID: root,
            transform: CameraMath.cameraWorldTransform(eye: [0,0,3],target: .zero),
            kind: .camera(CameraData(projection: .orthographic(width: 0.5))))
        let source = SceneObject(name: "Source", collectionID: root,
            transform: Transform(translation: [0,0,distance]), kind: .light(.init(kind: light, intensity: intensity)))
        scene.meshes[mesh.meshID] = mesh
        scene.materials[material.id] = material
        scene.objects = [panel.id: panel,camera.id: camera,source.id: source]
        scene.objectOrder = [panel.id,camera.id,source.id]
        scene.collections[root]?.objectIDs = [panel.id,camera.id,source.id]
        scene.renderSettings.activeCameraID = camera.id
        scene.environment = EnvironmentSettings(preset: .studio, ambientIntensity: ambient)
        let packet = SceneEvaluator().evaluate(snapshot: scene, frame: 0, quality: .full, aspectRatio: 1)
        let links = linked.map { [LightLink(light: source.id, receivers: $0 ? [panel.id] : [])] } ?? []
        let plan = PathTraceTilePlan(width: 33, height: 33, tileSize: 48, calibrated: true,
                                     transport: .init(panoramic: panoramic, links: links))
        let settings = PathTracerSettings(samplesPerPixel: 8, maxBounces: 3, enableDenoiser: false, enableAOVExport: true)
        var output: PathTraceTile?
        _ = try tracer.renderTiles(packet: packet, settings: settings, plan: plan) { output = $0 }
        let tile = try XCTUnwrap(output)
        let index = tile.width * tile.height / 2
        XCTAssertEqual(try XCTUnwrap(tile.passes["ObjectID"]?[index].x.bitPattern), packet.instances.first?.pickID)
        XCTAssertEqual(try XCTUnwrap(tile.passes["MaterialID"]?[index].x.bitPattern), 1)
        XCTAssertEqual(try XCTUnwrap(tile.passes["Position"]?[index].z), 0, accuracy: 0.0001)
        XCTAssertEqual(try XCTUnwrap(tile.passes["Vector"]?[index].x), 0, accuracy: 0.001)
        return tile
    }

    func testLinkedLightAndPanorama() throws {
        let renderer = try tracer()
        let on = try sample(renderer, linked: true)
        let off = try sample(renderer, linked: false)
        let panorama = try sample(renderer, linked: true, panoramic: true)
        let center = 33 * 16 + 16
        XCTAssertGreaterThan(on.beauty[center].x,0)
        XCTAssertEqual(off.beauty[center].x, 0)
        XCTAssertEqual(try XCTUnwrap(panorama.passes["ObjectID"]?[0].x.bitPattern),0)
        XCTAssertGreaterThan(try XCTUnwrap(panorama.passes["Direct"]?[center].x),0)
        let camera = SceneEvaluator().evaluate(snapshot: .makeEmpty(), frame: 0).activeCamera
        let left = TransportOptions(eye: .left).ray(uv: [0.5,0.5], camera: camera, origin: .zero,
                                                   direction: camera.forward)
        let right = TransportOptions(eye: .right).ray(uv: [0.5,0.5], camera: camera, origin: .zero,
                                                     direction: camera.forward)
        XCTAssertEqual(simd_distance(left.origin,right.origin),0.064,accuracy: 1e-9)
        let focal = camera.forward * 10
        XCTAssertLessThan(simd_length(simd_cross(focal-left.origin,left.direction)),1e-8)
        XCTAssertLessThan(simd_length(simd_cross(focal-right.origin,right.direction)),1e-8)
        let back = TransportOptions(panoramic: true).ray(uv: [0,0.5], camera: camera, origin: .zero,
                                                        direction: camera.forward)
        XCTAssertLessThan(simd_distance(back.direction,-camera.forward),1e-8)
    }

    func testRadiometricUnitsAndInverseSquareFalloff() throws {
        let renderer = try tracer()
        let cases: [(LightKind,Double,Double)] = [
            (.directional,1,1), (.point,4 * .pi,1), (.point,4 * .pi,2),
            (.area(width: 0.01,height: 0.01),.pi,1),
            (.spot(innerConeDegrees: 30,outerConeDegrees: 60),2 * .pi * (1 - (cos(.pi / 6) + 0.5) / 2),1)
        ]
        for (light,power,distance) in cases {
            let tile = try sample(renderer, light: light, intensity: power, distance: distance)
            let index = tile.width * tile.height / 2
            // At normal incidence roughness 1 gives D=1/π, G=1, F=0.04.
            let expected = (0.5 * 0.96 + 0.04 / 4) / Double.pi / (distance * distance)
            let value = Double(try XCTUnwrap(tile.passes["Direct"]?[index].x))
            XCTAssertEqual(value,expected,accuracy: 0.0002,"\(light)")
        }
    }

    func testLinearPassReconstructionAndUnclippedHighlights() throws {
        let renderer = try tracer()
        let tile = try sample(renderer, emission: 64, ambient: 1, transmission: 0.5)
        XCTAssertEqual(Set(tile.passes.keys),Set(PTTransportPasses.names))
        XCTAssertGreaterThan(try XCTUnwrap(tile.beauty.first?.x), 63)
        var maxError: Float = 0
        var transmitted: Float = 0
        let direct = try XCTUnwrap(tile.passes["Direct"])
        let indirect = try XCTUnwrap(tile.passes["Indirect"])
        let glossy = try XCTUnwrap(tile.passes["Glossy"])
        let diffuse = try XCTUnwrap(tile.passes["Diffuse"])
        let transmission = try XCTUnwrap(tile.passes["Transmission"])
        let emission = try XCTUnwrap(tile.passes["Emission"])
        let volume = try XCTUnwrap(tile.passes["Volume"])
        for i in tile.beauty.indices {
            transmitted += transmission[i].y
            let surface = tile.beauty[i] - emission[i] - volume[i]
            for c in 0..<3 {
                maxError = max(maxError, abs(surface[c] - direct[i][c] - indirect[i][c]))
                maxError = max(maxError, abs(surface[c] - glossy[i][c] - diffuse[i][c] - transmission[i][c]))
                XCTAssertTrue(surface[c].isFinite)
            }
        }
        XCTAssertGreaterThan(transmitted,0)
        XCTAssertLessThan(maxError,0.00005)
    }
}
