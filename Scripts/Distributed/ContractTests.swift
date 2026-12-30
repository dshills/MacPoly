import Foundation

@main
struct ContractTests {
    typealias Package = DistributedPackage
    typealias Scene = DistributedScene

    static func chart() -> Package {
        var blobs = [String: Data]()
        func store<T>(_ values: [T]) -> String {
            let bytes = values.withUnsafeBytes { Data($0) }
            let digest = Package.digest(bytes)
            blobs[digest] = bytes
            return digest
        }
        let identity: [Double] = [1,0,0,0, 0,1,0,0, 0,0,1,0, 0,0,0,1]
        let near = 0.1, far = 100.0, z = far / (near - far)
        let camera = Scene.Camera(view: identity, projection: [2,0,0,0, 0,3,0,0, 0,0,z,-1, 0,0,z*near,0],
                                  focalMM: 36, near: near, far: far)
        let mesh = Scene.Mesh(count: 4, positions: store([Float]([-0.6,-0.5,0, 0.5,-0.5,0, 0.3,0.6,0, -0.6,0.6,0])),
                              normals: store([[Float]](repeating: [0,0,1], count: 4).flatMap { $0 }),
                              uvs: store([Float]([0,1, 1,1, 1,0, 0,0])), triangles: 2,
                              indices: store([UInt32]([0,1,2, 0,2,3])))
        let texture = Scene.Texture(width: 2, height: 2, rgba: store([UInt8]([
            255,0,0,255, 0,255,0,255, 0,0,255,255, 255,255,255,255
        ])))
        var left = identity
        left[12] = -0.7
        left[14] = -3
        var right = left
        right[0] = -1
        right[12] = 0.7
        let scene = Scene(version: 1, profile: "surface-1", shot: "Chart", frame: 0, tick: "0", fps: [24,1],
                          width: 96, height: 64, samples: 4, bounces: 4, transparent: true, camera: camera,
                          environment: [0.05,0.1,0.2], lights: [.init(position: [1,2,1], color: [1,1,1], intensity: 20)],
                          materials: [.init(color: [1,1,1], texture: texture)], meshes: [mesh],
                          instances: [.init(mesh: 0, material: 0, transform: left), .init(mesh: 0, material: 0, transform: right)])
        return Package(scene: scene, blobs: blobs)
    }

    static func refused(_ name: String, _ operation: () throws -> Void) {
        do { try operation() } catch { return }
        fatalError("Expected refusal of \(name)")
    }

    static func main() throws {
        let directory = URL(fileURLWithPath: CommandLine.arguments[1])
        let chart = chart()
        if CommandLine.arguments.contains("--generate") { try chart.write(to: directory) }
        let copy = try Package.load(directory)
        precondition(chart.scene == copy.scene && chart.blobs == copy.blobs)
        for name in ["Metal", "RTX"] {
            let fixture = URL(fileURLWithPath: "Fixtures/Distributed/\(name).json")
            let bytes = try Data(contentsOf: fixture)
            let worker = try JSONDecoder().decode(DistributedWorkerInfo.self, from: bytes)
            let backend: DistributedWorkerInfo.Backend = name == "Metal" ? .metal : .cudaOptix
            precondition(worker.tracerRevision == nil)
            try worker.check(copy.scene, expected: backend, buildID: worker.build)

            func advertised(_ revision: Any) throws -> DistributedWorkerInfo {
                var info = try JSONSerialization.jsonObject(with: bytes) as! [String: Any]
                info["tracerRevision"] = revision
                return try JSONDecoder().decode(DistributedWorkerInfo.self,
                                                from: JSONSerialization.data(withJSONObject: info))
            }
            func sampling(_ candidate: DistributedWorkerInfo, minimum: Int) throws {
                let sizes = [(3840, 2159, false), (3839, 2160, false), (3840, 2160, true),
                             (2160, 3840, true), (4096, 2160, true)]
                for (width, height, uhd) in sizes {
                    var scene = copy.scene
                    scene.width = width
                    scene.height = height
                    for samples in [1, 3, 4, 63, 64] {
                        scene.samples = samples
                        if uhd && samples < minimum {
                            refused("\(samples) samples on a \(minimum)-sample UHD worker") {
                                try candidate.check(scene, expected: backend, buildID: worker.build)
                            }
                        } else {
                            try candidate.check(scene, expected: backend, buildID: worker.build)
                        }
                    }
                }
            }
            try sampling(worker, minimum: backend == .metal ? 1 : 64)
            if backend == .cudaOptix {
                let revised = try advertised(2)
                precondition(revised.tracerRevision == 2)
                try sampling(revised, minimum: 4)
                for invalid in [NSNull(), false, "2", 1, 2.5, 3, -2] as [Any] {
                    refused("invalid tracer revision \(invalid)") { _ = try advertised(invalid) }
                }
            } else {
                refused("Metal tracer revision") { _ = try advertised(2) }
            }
            refused("wrong backend") {
                try worker.check(copy.scene, expected: backend == .metal ? .cudaOptix : .metal, buildID: worker.build)
            }
        }
        let original = try Package.manifest(chart.scene)
        var newer = chart
        newer.scene.version += 1
        refused("unknown profile") { try newer.validate() }
        var bad = chart
        bad.blobs[bad.scene.meshes[0].positions] = Data()
        refused("corrupt geometry") { try bad.validate() }
        bad = chart
        bad.scene.instances[0].mesh = Int.max
        refused("bad mesh") { try bad.validate() }
        bad = chart
        bad.scene.meshes[0].count = Int.max
        refused("allocation overflow") { try bad.validate() }
        bad = chart
        bad.scene.camera.view[1] = .nan
        refused("invalid camera") { try bad.validate() }
        for (key, value) in [(chart.scene.meshes[0].indices, UInt32.max),
                             (chart.scene.meshes[0].positions, Float.infinity.bitPattern)] {
            bad = chart
            var data = bad.blobs.removeValue(forKey: key)!
            withUnsafeBytes(of: value) { data.replaceSubrange(0..<4, with: $0) }
            let updated = Package.digest(data)
            bad.blobs[updated] = data
            if value == UInt32.max { bad.scene.meshes[0].indices = updated }
            else { bad.scene.meshes[0].positions = updated }
            refused("invalid buffer element") { try bad.validate() }
        }
        refused("unknown operation") { _ = try Package.decode(Data("{\"op\":1,".utf8) + original.dropFirst()) }
        refused("short film") { try chart.validateFilm(Data()) }
        var film = Data(count: chart.scene.width * chart.scene.height * 16)
        let receipt = try DistributedFilmReceipt(package: chart, data: film)
        try receipt.verify(package: copy, data: film)
        film[0] = 1
        refused("changed film") { try receipt.verify(package: chart, data: film) }
        var other = chart
        other.scene.frame += 1
        refused("different task") { try receipt.verify(package: other, data: Data(count: film.count)) }
        withUnsafeBytes(of: Float(1.5)) { film.replaceSubrange(12..<16, with: $0) }
        refused("invalid alpha") { try chart.validateFilm(film) }
        if CommandLine.arguments.count == 3 && CommandLine.arguments[2] != "--generate" {
            let diagnostic = try Data(contentsOf: URL(fileURLWithPath: CommandLine.arguments[2]))
            try chart.validateFilm(diagnostic)
            func pixel(_ x: Int, _ y: Int) -> SIMD4<Float> {
                diagnostic.withUnsafeBytes { $0.loadUnaligned(fromByteOffset: (96*y + x) * 16, as: SIMD4<Float>.self) }
            }
            precondition(pixel(0, 0).w == 0 && pixel(16, 22).w == 1 && pixel(79, 22).w == 1)
            precondition(pixel(16, 22).x > 0.7 && pixel(16, 40).z > 0.7)
        }
        print("surface-1 checked \(Package.digest(original))")
    }
}
