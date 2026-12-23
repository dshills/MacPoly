import Metal
import PolyCore
import PolyEvaluation
@testable import PolyMetal
import XCTest
import simd

/// Set MACPOLY_WEAR_PICTURES to a folder to keep before-and-after pictures. MACPOLY_WEAR_SIZE sets their width.
final class SurfaceWearRenderTests: XCTestCase {
    /// Several closed parts in one mesh.
    private struct Parts {
        var positions = [SIMD3<Double>](), counts = [UInt32](), indices = [UInt32]()

        mutating func add(_ mesh: MeshHandle, at offset: SIMD3<Double> = .zero, scale: SIMD3<Double> = .one) {
            let first = UInt32(positions.count)
            let index = Dictionary(uniqueKeysWithValues: mesh.vertices.enumerated().map { ($1.id, first + UInt32($0)) })
            positions += mesh.vertices.map { SIMD3($0.position.x, $0.position.y, $0.position.z) * scale + offset }
            counts += mesh.faces.map(\.cornerCount)
            indices += mesh.corners.map { index[$0.vertexID]! }
        }

        mutating func box(_ low: SIMD3<Double>, _ high: SIMD3<Double>) {
            add(.cube(size: high - low), at: (low + high) / 2)
        }

        func mesh() throws -> MeshHandle {
            try MeshHandle.buildFromRaw(positions: positions, faceCornerCounts: counts, faceVertexIndices: indices).get().mesh
        }
    }

    private func crate() throws -> MeshHandle {
        var p = Parts()
        p.box([-0.94, 0.06, -0.94], [0.94, 1.94, 0.94])
        for x in [-1.0, 0.8] { for z in [-1.0, 0.8] { p.box([x, 0, z], [x + 0.2, 2, z + 0.2]) } }
        for y in [0.0, 1.8] {
            for side in [-1.0, 0.8] {
                p.box([-0.8, y, side], [0.8, y + 0.2, side + 0.2])
                p.box([side, y, -0.8], [side + 0.2, y + 0.2, 0.8])
            }
        }
        return try p.mesh()
    }

    private func bracket() throws -> MeshHandle {
        var p = Parts()
        p.box([-1.1, 0, -0.8], [1.1, 0.25, 0.8])
        p.box([-1.1, 0.25, -0.8], [1.1, 1.6, -0.55])
        for x in [-0.95, 0.75] { p.box([x, 0.25, -0.55], [x + 0.2, 0.95, 0.35]) }
        p.add(.cylinder(radius: 0.38, height: 0.5, segments: 48), at: [0, 0.5, 0.1])
        for x in [-0.5, 0.5] { p.add(.cylinder(radius: 0.12, height: 0.12, segments: 6), at: [x, 0.31, 0.55]) }
        return try p.mesh()
    }

    private func stone() throws -> MeshHandle {
        var p = Parts(), state: UInt64 = 7
        func random() -> Double {
            state = state &* 6364136223846793005 &+ 1442695040888963407
            return Double(state >> 40) / Double(1 << 24)
        }
        for (size, offset) in [(SIMD3(1.15, 0.75, 0.95), SIMD3(-0.15, 0.6, 0.0)), (SIMD3(0.55, 0.4, 0.5), SIMD3(0.95, 0.32, 0.6))] {
            let points = (0..<26).map { _ -> SIMD3<Double> in
                let y = 2 * random() - 1, a = 2 * .pi * random(), r = (1 - y * y).squareRoot()
                return SIMD3(r * cos(a), y, r * sin(a)) * size
            }
            let hull = try ConvexHull(of: points)
            p.add(try MeshHandle.buildFromRaw(positions: hull.points, faceCornerCounts: hull.triangles.map { _ in 3 },
                                              faceVertexIndices: hull.triangles.flatMap { [UInt32($0.x), UInt32($0.y), UInt32($0.z)] }).get().mesh, at: offset)
        }
        return try p.mesh()
    }

    private func scene(_ mesh: MeshHandle, _ material: MaterialResource) -> (doc: DocumentSnapshot, id: ObjectID) {
        var doc = DocumentSnapshot.makeEmpty(name: "Wear")
        let floor = MeshHandle.plane(width: 40, depth: 40), ground = MaterialResource(name: "Ground", baseColorFactor: [0.16, 0.16, 0.17, 1], roughnessFactor: 0.9)
        let object = SceneObject(name: "Prop", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: mesh.meshID, materialSlots: [material.id])))
        let base = SceneObject(name: "Floor", collectionID: doc.rootCollectionID, kind: .mesh(.init(meshID: floor.meshID, materialSlots: [ground.id])))
        let key = SceneObject(name: "Key", collectionID: doc.rootCollectionID,
                              transform: Transform(translation: [4, 6, 4], rotation: .fromEulerXYZDegrees([-40, 35, 0]), scale: .one),
                              kind: .light(LightData(kind: .directional, intensity: 1.6)))
        for mesh in [mesh, floor] { doc.meshes[mesh.meshID] = mesh }
        for material in [material, ground] { doc.materials[material.id] = material }
        for object in [object, base, key] {
            doc.objects[object.id] = object
            doc.objectOrder.append(object.id)
            doc.collections[doc.rootCollectionID]?.objectIDs.append(object.id)
        }
        doc.environment.ambientIntensity = 0.45
        return (doc, object.id)
    }

    private func render(_ doc: DocumentSnapshot, _ tracer: MetalPathTracer, size: Int, samples: Int) throws -> PathTraceOutput {
        let eye = SIMD3<Double>(3.1, 2.7, 4.2), target = SIMD3<Double>(0, 0.75, 0)
        let z = simd_normalize(eye - target), x = simd_normalize(simd_cross([0, 1, 0], z)), y = simd_cross(z, x)
        let view = simd_double4x4(columns: (SIMD4(x.x, y.x, z.x, 0), SIMD4(x.y, y.y, z.y, 0), SIMD4(x.z, y.z, z.z, 0),
                                            SIMD4(-simd_dot(x, eye), -simd_dot(y, eye), -simd_dot(z, eye), 1)))
        let camera = CameraOverride(position: eye, viewMatrix: view, projection: .perspective(focalLengthMM: 50), near: 0.05, far: 100, aspectRatio: 1)
        let packet = SceneEvaluator().evaluate(snapshot: doc, frame: 0, quality: .full, cameraOverride: camera, aspectRatio: 1)
        return try tracer.renderFrame(packet: packet, width: size, height: size,
                                      settings: PathTracerSettings(samplesPerPixel: samples, maxBounces: 4, enableDenoiser: false))
    }

    func testRendererShowsTheWearOnCrateMetalAndStone() throws {
        guard let device = MTLCreateSystemDefaultDevice(), device.supportsRaytracing else { throw XCTSkip("Hardware ray tracing unavailable") }
        let tracer = try MetalPathTracer(device: device)
        let environment = ProcessInfo.processInfo.environment
        let folder = environment["MACPOLY_WEAR_PICTURES"].map { URL(fileURLWithPath: $0) }
        let size = folder == nil ? 64 : environment["MACPOLY_WEAR_SIZE"].flatMap(Int.init) ?? 320
        let samples = folder == nil ? 8 : 128, resolution = folder == nil ? 256 : 2048
        let subjects: [(String, MeshHandle, MaterialResource, SurfaceWearPreset)] = [
            ("crate", try crate(), MaterialResource(name: "Wood", baseColorFactor: [0.21, 0.105, 0.045, 1], roughnessFactor: 0.6), .wood),
            ("metal", try bracket(), MaterialResource(name: "Paint", baseColorFactor: [0.6, 0.13, 0.03, 1], roughnessFactor: 0.45), .paintedMetal),
            ("stone", try stone(), MaterialResource(name: "Rock", baseColorFactor: [0.2, 0.195, 0.185, 1], roughnessFactor: 0.85), .stone)
        ]
        for (name, mesh, material, preset) in subjects {
            let (doc, id) = scene(mesh, material)
            let start = Date()
            let result = try SurfaceWearBaker.bake(objects: [id], recipe: preset.recipe(size: 2.2, resolution: resolution), in: doc, unwrap: true)
            print("WEAR \(name) \(resolution) px \(Date().timeIntervalSince(start)) s, worn \(result.wornShare), dirty \(result.dirtyShare), \(result.notes)")
            let worn = try DocumentReducer.apply(command: result.command, to: doc, selection: SelectionState()).get().snapshot
            let before = try render(doc, tracer, size: size, samples: samples), after = try render(worn, tracer, size: size, samples: samples)
            let changed = zip(before.rgba8SRGBBytes, after.rgba8SRGBBytes).filter { abs(Int($0) - Int($1)) > 16 }.count
            XCTAssertGreaterThan(changed, size * size / 40, name)
            if let folder {
                try before.pngData.write(to: folder.appendingPathComponent("\(name)-before.png"))
                try after.pngData.write(to: folder.appendingPathComponent("\(name)-after.png"))
                let map = worn.objects[id]?.surfaceWear?.slots.first?.images.first.flatMap { worn.images[$0] }
                try map?.encodedBytes.write(to: folder.appendingPathComponent("\(name)-map.png"))
            }
        }
    }
}
