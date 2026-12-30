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
            let worker = try JSONDecoder().decode(DistributedWorkerInfo.self, from: Data(contentsOf: fixture))
            let backend: DistributedWorkerInfo.Backend = name == "Metal" ? .metal : .cudaOptix
            try worker.check(copy.scene, expected: backend, buildID: worker.build)
            var uhd = copy.scene
            uhd.width = 3840
            uhd.height = 2160
            if backend == .cudaOptix {
                for low in [4, 63] {
                    uhd.samples = low
                    refused("low-sample UHD on RTX") {
                        try worker.check(uhd, expected: backend, buildID: worker.build)
                    }
                }
                uhd.samples = 64
            }
            try worker.check(uhd, expected: backend, buildID: worker.build)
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
