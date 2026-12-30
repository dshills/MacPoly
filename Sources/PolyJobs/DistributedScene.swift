import CryptoKit
import Foundation

/// The wire model intentionally has no dependency on the editor, Metal, or native SIMD layout.
public struct DistributedScene: Codable, Sendable, Equatable {
    public var version: Int
    public var profile: String
    public var shot: String
    public var frame: Int
    public var tick: String
    public var fps: [Int]
    public var width: Int
    public var height: Int
    public var samples: Int
    public var bounces: Int
    public var transparent: Bool
    public var camera: Camera
    public var environment: [Double]
    public var lights: [Light]
    public var materials: [Material]
    public var meshes: [Mesh]
    public var instances: [Instance]

    public init(version: Int, profile: String, shot: String, frame: Int, tick: String, fps: [Int], width: Int, height: Int, samples: Int, bounces: Int, transparent: Bool, camera: Camera, environment: [Double], lights: [Light], materials: [Material], meshes: [Mesh], instances: [Instance]) {
        self.version = version
        self.profile = profile
        self.shot = shot
        self.frame = frame
        self.tick = tick
        self.fps = fps
        self.width = width
        self.height = height
        self.samples = samples
        self.bounces = bounces
        self.transparent = transparent
        self.camera = camera
        self.environment = environment
        self.lights = lights
        self.materials = materials
        self.meshes = meshes
        self.instances = instances
    }

    public struct Camera: Codable, Sendable, Equatable {
        public var view: [Double]
        public var projection: [Double]
        public var focalMM: Double
        public var near: Double
        public var far: Double

        public init(view: [Double], projection: [Double], focalMM: Double, near: Double, far: Double) {
            self.view = view
            self.projection = projection
            self.focalMM = focalMM
            self.near = near
            self.far = far
        }
    }

    public struct Light: Codable, Sendable, Equatable {
        public var position: [Double]
        public var color: [Double]
        public var intensity: Double

        public init(position: [Double], color: [Double], intensity: Double) {
            self.position = position
            self.color = color
            self.intensity = intensity
        }
    }

    public struct Texture: Codable, Sendable, Equatable {
        public var width: Int
        public var height: Int
        public var rgba: String

        public init(width: Int, height: Int, rgba: String) {
            self.width = width
            self.height = height
            self.rgba = rgba
        }
    }

    public struct Material: Codable, Sendable, Equatable {
        public var color: [Double]
        public var texture: Texture?

        public init(color: [Double], texture: Texture?) {
            self.color = color
            self.texture = texture
        }
    }

    public struct Mesh: Codable, Sendable, Equatable {
        public var count: Int
        public var positions: String
        public var normals: String
        public var uvs: String
        public var triangles: Int
        public var indices: String

        public init(count: Int, positions: String, normals: String, uvs: String, triangles: Int, indices: String) {
            self.count = count
            self.positions = positions
            self.normals = normals
            self.uvs = uvs
            self.triangles = triangles
            self.indices = indices
        }
    }

    public struct Instance: Codable, Sendable, Equatable {
        public var mesh: Int
        public var material: Int
        public var transform: [Double]

        public init(mesh: Int, material: Int, transform: [Double]) {
            self.mesh = mesh
            self.material = material
            self.transform = transform
        }
    }
}

public struct DistributedError: LocalizedError, Sendable {
    public let errorDescription: String?
    public init(_ message: String) { errorDescription = message }
}

public struct DistributedPackage: Sendable {
    public var scene: DistributedScene
    public var blobs: [String: Data]
    public init(scene: DistributedScene, blobs: [String: Data]) {
        self.scene = scene
        self.blobs = blobs
    }

    public static func digest(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func require(_ valid: Bool, _ reason: String) throws {
        if !valid { throw DistributedError(reason) }
    }

    /// Validate every size and digest before using an input as a path or allocating a GPU buffer.
    public static func inventory(_ s: DistributedScene) throws -> [String: Int] {
        try require(s.version == 1 && s.profile == "surface-1", "Unsupported scene profile.")
        try require(!s.shot.isEmpty && s.shot.utf8.count <= 128 && s.shot.utf8.allSatisfy { (32...126).contains($0) },
                    "Invalid shot identifier.")
        try require((-1_000_000_000...1_000_000_000).contains(s.frame) &&
                    Int64(s.tick).map { String($0) == s.tick } == true &&
                    s.fps.count == 2 && s.fps.allSatisfy { (1...1_000_000).contains($0) } &&
                    s.fps[0] >= s.fps[1] && s.fps[0] <= 120 * s.fps[1], "Invalid frame time.")
        try require((16...4096).contains(s.width) && (16...4096).contains(s.height) &&
                    (1...4096).contains(s.samples) && (1...16).contains(s.bounces), "Invalid film or sampling limits.")
        func vector(_ value: [Double], _ n: Int, color: Bool = false) -> Bool {
            value.count == n && value.allSatisfy { $0.isFinite && abs($0) <= 1e12 && (!color || $0 >= 0) }
        }
        func affine(_ m: [Double]) -> Bool {
            guard vector(m, 16), m[3] == 0, m[7] == 0, m[11] == 0, m[15] == 1 else { return false }
            let a = m[0] * (m[5] * m[10] - m[9] * m[6])
            let b = m[4] * (m[1] * m[10] - m[9] * m[2])
            let c = m[8] * (m[1] * m[6] - m[5] * m[2])
            return abs(a - b + c) > 1e-18
        }
        let camera = s.camera, p = camera.projection
        try require(affine(camera.view) && vector(p, 16) && p[0] > 0 && p[5] > 0 &&
                    p[11] == -1 && p[15] == 0 && p[14] != 0 &&
                    camera.near > 0 && camera.far > camera.near && camera.far.isFinite &&
                    camera.focalMM.isFinite && camera.focalMM > 0, "Invalid perspective camera.")
        try require(vector(s.environment, 3, color: true) && s.lights.count <= 65536, "Invalid environment.")
        for l in s.lights {
            try require(vector(l.position, 3) && vector(l.color, 3, color: true) &&
                        (0...1e12).contains(l.intensity), "Invalid point light.")
        }
        try require([s.materials.count, s.meshes.count, s.instances.count].allSatisfy { (1...65536).contains($0) },
                    "Invalid scene table size.")
        var files = [String: Int](), bytes = 0
        func include(_ key: String, _ size: Int) throws {
            try require(key.utf8.count == 64 && key.utf8.allSatisfy { (48...57).contains($0) || (97...102).contains($0) },
                        "Invalid blob identifier.")
            if let existing = files[key] {
                try require(existing == size, "Conflicting blob lengths.")
            } else {
                bytes += size
                try require(bytes <= 512 << 20, "Scene exceeds 512 MiB.")
                files[key] = size
            }
        }
        for m in s.materials {
            try require(vector(m.color, 3, color: true), "Invalid material.")
            if let image = m.texture {
                try require((1...8192).contains(image.width) && (1...8192).contains(image.height), "Invalid texture size.")
                try include(image.rgba, image.width * image.height * 4)
            }
        }
        for m in s.meshes {
            try require((1...8_000_000).contains(m.count) && (1...8_000_000).contains(m.triangles), "Invalid geometry size.")
            try include(m.positions, m.count * 12)
            try include(m.normals, m.count * 12)
            try include(m.uvs, m.count * 8)
            try include(m.indices, m.triangles * 12)
        }
        for i in s.instances {
            try require(s.meshes.indices.contains(i.mesh) && s.materials.indices.contains(i.material) &&
                        affine(i.transform), "Invalid instance.")
        }
        return files
    }

    public func validate() throws {
        let files = try Self.inventory(scene)
        try Self.require(files.count == blobs.count, "Missing or extraneous buffers.")
        for (key, size) in files {
            guard let data = blobs[key], data.count == size, Self.digest(data) == key else {
                throw DistributedError("Missing or corrupt blob \(key).")
            }
        }
        for mesh in scene.meshes {
            for key in [mesh.positions, mesh.normals, mesh.uvs] {
                let valid = blobs[key]!.withUnsafeBytes { raw in
                    (0..<(raw.count / 4)).allSatisfy { raw.loadUnaligned(fromByteOffset: 4 * $0, as: Float.self).isFinite }
                }
                try Self.require(valid, "Nonfinite vertex component.")
            }
            let valid = blobs[mesh.indices]!.withUnsafeBytes { raw in
                (0..<(raw.count / 4)).allSatisfy {
                    raw.loadUnaligned(fromByteOffset: 4 * $0, as: UInt32.self) < UInt32(mesh.count)
                }
            }
            try Self.require(valid, "Triangle index outside vertex buffer.")
        }
    }

    // All v1 keys and string values are ASCII. JSONEncoder supplies shortest round-trip
    // digits. Normalize negative zero, exponent spelling and ECMAScript decimal cutoffs.
    public static func manifest(_ scene: DistributedScene) throws -> Data {
        _ = try inventory(scene)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let input = Array(try encoder.encode(scene))
        try require(input.count <= 8 << 20, "Oversized scene manifest.")
        var output = Data(), i = 0, quoted = false
        while i < input.count {
            let b = input[i]
            if quoted && b == 92 {
                output.append(contentsOf: input[i...i+1])
                i += 2
            } else if !quoted && (b == 45 || (48...57).contains(b)) {
                let start = i
                while i < input.count && (input[i] == 101 || input[i] == 69 || input[i] == 43 ||
                                           input[i] == 45 || input[i] == 46 || (48...57).contains(input[i])) { i += 1 }
                let token = String(decoding: input[start..<i], as: UTF8.self)
                output.append(contentsOf: canonicalNumber(token).utf8)
            } else {
                if b == 34 { quoted.toggle() }
                output.append(b)
                i += 1
            }
        }
        return output
    }

    private static func canonicalNumber(_ token: String) -> String {
        if token == "-0" { return "0" }
        let parts = token.lowercased().split(separator: "e")
        guard parts.count == 2, let power = Int(parts[1]) else { return token }
        if power < -6 || power >= 21 { return "\(parts[0])e\(power >= 0 ? "+" : "")\(power)" }
        let sign = token.hasPrefix("-") ? "-" : ""
        let digits = parts[0].filter(\.isNumber)
        if power < 0 { return sign + "0." + String(repeating: "0", count: -1 - power) + digits }
        if digits.count <= power + 1 { return sign + digits + String(repeating: "0", count: power + 1 - digits.count) }
        return sign + digits.prefix(power + 1) + "." + digits.dropFirst(power + 1)
    }

    public static func decode(_ data: Data) throws -> DistributedScene {
        try require(data.count <= 8 << 20, "Oversized scene manifest.")
        let scene = try JSONDecoder().decode(DistributedScene.self, from: data)
        // Reject extra keys, duplicate keys, alternate encodings and unknown operations.
        try require(try manifest(scene) == data, "Scene is not a canonical v1 manifest.")
        return scene
    }

    public static func load(_ directory: URL) throws -> Self {
        func read(_ file: URL, limit: Int) throws -> Data {
            let values = try file.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey])
            try require(values.isRegularFile == true && values.isSymbolicLink != true &&
                        (values.fileSize ?? Int.max) <= limit, "Unexpected input file.")
            let handle = try FileHandle(forReadingFrom: file)
            defer { try? handle.close() }
            return try handle.read(upToCount: limit + 1) ?? Data()
        }
        let scene = try decode(read(directory.appendingPathComponent("scene.json"), limit: 8 << 20))
        let root = directory.appendingPathComponent("blobs")
        try require(try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true, "Invalid blob directory.")
        var blobs = [String: Data]()
        for (key, size) in try inventory(scene) {
            blobs[key] = try read(root.appendingPathComponent(key), limit: size)
        }
        let package = Self(scene: scene, blobs: blobs)
        try package.validate()
        return package
    }

    public func write(to directory: URL) throws {
        try validate()
        let bytes = try Self.manifest(scene)
        let fm = FileManager.default
        try fm.createDirectory(at: directory, withIntermediateDirectories: false)
        do {
            let folder = directory.appendingPathComponent("blobs")
            try fm.createDirectory(at: folder, withIntermediateDirectories: false)
            for (key, blob) in blobs { try blob.write(to: folder.appendingPathComponent(key), options: .withoutOverwriting) }
            try bytes.write(to: directory.appendingPathComponent("scene.json"), options: .withoutOverwriting)
        } catch {
            try? fm.removeItem(at: directory)
            throw error
        }
    }

    public func validateFilm(_ data: Data) throws {
        try Self.require(data.count == scene.width * scene.height * 16, "Film length mismatch.")
        try data.withUnsafeBytes { raw in
            for i in 0..<(raw.count / 4) {
                let value = raw.loadUnaligned(fromByteOffset: i * 4, as: Float.self)
                if !value.isFinite || (i % 4 == 3 && !(0...1).contains(value)) {
                    throw DistributedError("Invalid linear film value at component \(i).")
                }
            }
        }
    }
}

public struct DistributedFilmReceipt: Sendable, Codable, Equatable {
    public let version: Int
    public let scene: String
    public let width, height: Int
    public let encoding: String
    public let bytes: Int
    public let sha256: String

    public init(package: DistributedPackage, data: Data) throws {
        try package.validateFilm(data)
        version = 1
        scene = DistributedPackage.digest(try DistributedPackage.manifest(package.scene))
        width = package.scene.width
        height = package.scene.height
        encoding = "linear-premultiplied-rgba32f-le"
        bytes = data.count
        sha256 = DistributedPackage.digest(data)
    }

    public func verify(package: DistributedPackage, data: Data) throws {
        guard try self == Self(package: package, data: data) else {
            throw DistributedError("The returned film does not match its task or receipt.")
        }
    }
}

/// An advertisement is a capability claim only. Authentication and job grants are separate.
public struct DistributedWorkerInfo: Codable, Sendable, Equatable {
    public enum Backend: String, Codable, Sendable { case metal, cudaOptix }
    public let version: Int
    public let workerID: String
    public let backend: Backend
    public let build, profile: String
    public let busy: Bool
    public let maxBytes: Int
    /// Older RTX advertisements omit the tracer revision. Only CUDA can claim it.
    public let tracerRevision: Int?

    public init(from decoder: any Decoder) throws {
        let fields = try decoder.container(keyedBy: CodingKeys.self)
        version = try fields.decode(Int.self, forKey: .version)
        workerID = try fields.decode(String.self, forKey: .workerID)
        backend = try fields.decode(Backend.self, forKey: .backend)
        build = try fields.decode(String.self, forKey: .build)
        profile = try fields.decode(String.self, forKey: .profile)
        busy = try fields.decode(Bool.self, forKey: .busy)
        maxBytes = try fields.decode(Int.self, forKey: .maxBytes)
        if fields.contains(.tracerRevision) {
            let revision = try fields.decode(Int.self, forKey: .tracerRevision)
            guard backend == .cudaOptix, revision == 2 else {
                throw DecodingError.dataCorruptedError(forKey: .tracerRevision, in: fields,
                                                       debugDescription: "Unsupported worker tracer revision.")
            }
            tracerRevision = revision
        } else {
            tracerRevision = nil
        }
    }

    public func check(_ scene: DistributedScene, expected: Backend, buildID: String) throws {
        guard version == 1, backend == expected, build == buildID, !build.isEmpty, build.utf8.count <= 128,
              profile == scene.profile, (1...64).contains(workerID.utf8.count),
              workerID.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) ||
                  (48...57).contains($0) || $0 == 45 || $0 == 95 }) else {
            throw DistributedError("Worker or render profile mismatch.")
        }
        let input = try DistributedPackage.inventory(scene).values.reduce(0, +)
        if backend == .cudaOptix {
            let textures = scene.materials.compactMap(\.texture)
            guard scene.lights.count <= 16,
                  textures.allSatisfy({ $0.width == textures.first?.width && $0.height == textures.first?.height }) else {
                throw DistributedError("UNSUPPORTED_FEATURE: RTX requires equal texture dimensions and at most 16 lights.")
            }
            // Preserve the stricter UHD gate for legacy tracers and the reviewed sample count.
            let minimum = tracerRevision == 2 ? 4 : 64
            guard scene.width * scene.height < 3840 * 2160 || scene.samples >= minimum else {
                throw DistributedError("UNSUPPORTED_FEATURE: For UHD or larger on RTX, select at least \(minimum) samples or use Metal.")
            }
        }
        guard !busy, input + scene.width * scene.height * 16 <= maxBytes else {
            throw DistributedError("Worker is busy or the task exceeds its transfer budget.")
        }
    }
}
