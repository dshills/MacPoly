// Frame-zero production controls for studio_reference.py. Export the same
// evaluated triangles and vertex normals used for the native render.
import Foundation
import simd
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyGeometry

private typealias V = SIMD3<Double>
private struct Failure: Error, CustomStringConvertible {
    let description: String
    init(_ message: String) { description = message }
}

private struct Fixture {
    let name, camera, sourceHash: String
    let lens: Double
    let lamps, meshes, triangles: Int

    static let all = [
        Fixture(name: "Hypercar", camera: "HypercarHeroCam",
                sourceHash: "78bce18c1a7d2aca16a2c9c16b8d93dd65c44c82d1eff507a9b1b3b0c80b8567",
                lens: 41, lamps: 5, meshes: 39, triangles: 106_988),
        Fixture(name: "Watch", camera: "MacroBokehCam",
                sourceHash: "85b09fc990b2be8ad37394d34977ccb05d839dd35b2800979d6dc46bd4b511c1",
                lens: 56, lamps: 3, meshes: 72, triangles: 119_423),
        Fixture(name: "Lounge", camera: "LoungeHeroCam",
                sourceHash: "c405580874f0427c3e3f4bc38fcbff678fcb17672b0002692e3850591bc4981b",
                lens: 34, lamps: 1, meshes: 68, triangles: 111_288)
    ]
}

private struct Studio: Codable, Equatable {
    struct Panel: Codable, Equatable {
        let name: String
        let at, forward, up, color: V
        let width, height, watts: Double
    }

    struct Part: Codable, Equatable {
        let name, material: String
        let color, emission: V
        let metal, rough, glass, ior: Double
        let points, normals: [V]
        let indices: [UInt32]
    }

    let at, forward, up: V
    let focal: Double
    let lights: [Panel]
    let objects: [Part]

    init(_ packet: RenderPacket, fixture: Fixture, finish: MaterialResource) throws {
        let camera = packet.activeCamera
        guard !packet.hasBlockingErrors, packet.evaluatedTick == 0,
              packet.volumes.isEmpty, packet.instanceBatches.isEmpty,
              camera.name == fixture.camera, camera.optics == .standard,
              let lens = camera.focalLengthMM, lens == fixture.lens, camera.aspectRatio == 800.0/560,
              abs(camera.projMatrix.columns.0.x - 2*lens/36) < 1e-9 else {
            throw Failure("Expected the frame-zero horizontal camera and 36 mm sensor")
        }
        at = camera.position
        forward = camera.forward
        up = camera.up
        focal = lens
        lights = try packet.lights.filter(\.renderVisible).map { lamp in
            guard case .area = lamp.kind, lamp.areaWidth > 0, lamp.areaHeight > 0,
                  lamp.intensity > 0, lamp.shaping == .standard, lamp.castsShadows,
                  lamp.range == nil, simd_length(simd_cross(lamp.worldDirection, lamp.worldUp) - lamp.worldRight) < 1e-8 else {
                throw Failure("Expected an unshaped area lamp: \(lamp.name)")
            }
            return Panel(name: lamp.name, at: lamp.worldPosition, forward: lamp.worldDirection,
                         up: lamp.worldUp, color: lamp.linearColor, width: lamp.areaWidth,
                         height: lamp.areaHeight, watts: lamp.intensity)
        }
        objects = try packet.instances.filter(\.renderVisible).map { instance in
            guard let mesh = packet.meshes[instance.contentKey]?.displayMesh,
                  !instance.hasNegativeScale, !instance.hasInvalidModifier,
                  mesh.indexCount > 0, mesh.indexCount.isMultiple(of: 3),
                  mesh.indices.allSatisfy({ Int($0) < mesh.vertexCount }),
                  mesh.submeshes.allSatisfy({ Int($0.materialSlot) < instance.materialSlots.count }) else {
                throw Failure("Invalid evaluated geometry on \(instance.name)")
            }
            let points = mesh.vertices.map { v in
                instance.worldMatrix.transformPoint(V(Double(v.position.x), Double(v.position.y), Double(v.position.z)))
            }
            let normals = try mesh.vertices.map { v -> V in
                // Inverse transpose matters on the nonuniformly scaled rear wheels.
                let n = instance.normalMatrix * SIMD3(v.normal.x, v.normal.y, v.normal.z)
                guard simd_length_squared(n) > 0 else { throw Failure("Zero normal on \(instance.name)") }
                return V(simd_normalize(n))
            }
            let c = finish.baseColorFactor
            return Part(name: instance.name, material: finish.name, color: V(c.x,c.y,c.z),
                        emission: finish.emissiveFactor, metal: finish.metallicFactor,
                        rough: finish.roughnessFactor, glass: finish.transmissionFactor, ior: finish.ior,
                        points: points, normals: normals, indices: Array(mesh.indices))
        }
        guard lights.count == fixture.lamps, objects.count == fixture.meshes, triangles == fixture.triangles,
              triangles == packet.stats.visibleTriangleCount else {
            throw Failure("Unexpected scene inventory: \(lights.count) lamps, \(objects.count) meshes, \(triangles) triangles")
        }
    }

    var triangles: Int { objects.reduce(0) { $0 + $1.indices.count / 3 } }
}

@main private enum Control {
    static func main() {
        do { try run() }
        catch {
            FileHandle.standardError.write(Data("Production control failed: \(error)\n".utf8))
            exit(1)
        }
    }

    static func run() throws {
        let args = CommandLine.arguments
        guard args.count == 5, let fixture = Fixture.all.first(where: { $0.name == args[4] }) else { throw Failure("Run hypercar_control.sh") }
        let source = URL(fileURLWithPath: args[1])
        let folder = URL(fileURLWithPath: args[2], isDirectory: true)
        let package = folder.appendingPathComponent(fixture.name + ".macpoly")
        let json = folder.appendingPathComponent(fixture.name + ".json")
        let original = try PackageReader().read(at: source).snapshot
        guard original.semanticHash() == fixture.sourceHash else { throw Failure("Source fingerprint changed") }
        // Reuse a stable material ID for repeatable scene hashes. Build the
        // resource from defaults so no original maps or optical effects survive.
        guard let slot = original.materials.keys.min(by: { $0.rawValue.uuidString < $1.rawValue.uuidString }) else {
            throw Failure("Expected source materials")
        }
        let interior = fixture.name == "Lounge"
        let finish = MaterialResource(id: slot, name: interior ? "Neutral plaster" : "Neutral metal", baseColorFactor: [0.45,0.45,0.45,1],
                                      metallicFactor: interior ? 0 : 1, roughnessFactor: interior ? 0.8 : 0.45, doubleSided: true)
        func evaluate(_ snapshot: DocumentSnapshot) -> RenderPacket {
            SceneEvaluator().evaluate(snapshot: snapshot, frame: 0, quality: .full, aspectRatio: 800.0/560)
        }
        var scene = original
        // The shared reference driver supports rectangular lights. Keep only
        // the daylight panel for the interior and disable the sun and practicals.
        if interior {
            for id in scene.objectOrder {
                if case .light = scene.objects[id]?.kind, scene.objects[id]?.name != "WindowSunSoftbox" {
                    scene.objects[id]?.renderVisible = false
                }
            }
        }
        let expected = try Studio(evaluate(scene), fixture: fixture, finish: finish)
        scene.documentID = DocumentID()
        scene.name = fixture.name + " control"
        scene.calibratedLighting = true
        scene.realisticSurfaces = true
        scene.environment = .init(backgroundColor: .zero, exposureStops: 0, ambientIntensity: 0)
        scene.renderSettings = .init(width: 800, height: 560, activeCameraID: original.renderSettings.activeCameraID,
                                     realistic: .init(maxBounces: 8, enableDenoiser: false))
        scene.filmColor = try FilmColorConfiguration.load(from: URL(fileURLWithPath: args[3]))
        scene.materials = [finish.id: finish]
        for id in scene.objectOrder {
            guard case .mesh(var data) = scene.objects[id]?.kind else { continue }
            data.materialSlots = data.materialSlots.map { _ in finish.id }
            scene.objects[id]?.kind = .mesh(data)
        }
        try PackageWriter().publishImport(scene, to: package)
        let saved = try PackageReader().read(at: package).snapshot
        let packet = evaluate(saved)
        guard saved.documentID != original.documentID, saved.renderSettings == scene.renderSettings,
              packet.environment == scene.environment, packet.calibratedLighting, packet.realisticSurfaces,
              packet.filmColor == scene.filmColor, packet.materials == scene.materials,
              packet.instances.allSatisfy({ !$0.materialSlots.isEmpty && $0.materialSlots.allSatisfy { $0 == finish.id } }) else {
            throw Failure("Reopened control changed the settings or the neutral material")
        }
        let output = try Studio(packet, fixture: fixture, finish: finish)
        guard output == expected else { throw Failure("Geometry, camera or lights changed on reopen") }
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        try encoder.encode(output).write(to: json, options: .withoutOverwriting)
        let decoded = try JSONDecoder().decode(Studio.self, from: Data(contentsOf: json))
        guard decoded == expected else { throw Failure("Reference JSON changed the scene") }
        print("PASS: \(output.objects.count) meshes, \(output.triangles) triangles, \(output.lights.count) area lamps, \(output.focal) mm")
        print("Source hash: \(original.semanticHash())\nControl hash: \(saved.semanticHash())")
        print("Native: \(package.path)\nReference: \(json.path)")
    }
}
