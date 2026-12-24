import Foundation
import PolyCore

/// `motions/<object UUID>.mpmotion`: the solved vertex positions of one object, and `caches/<object UUID>.mpmotion`: recorded or
/// imported ones. `Schemas/mpmotion.layout.md` describes the bytes.
enum MotionMember {
    static let directory = "motions/", cacheDirectory = "caches/", suffix = ".mpmotion"
    static let headerBytes = 96, frameBytes = 24
    private static let magic: [UInt8] = Array("MPMO".utf8)

    /// A problem in the bytes themselves. The caller adds the name of the object.
    struct Damage: Error { let detail: String }

    enum Loaded: Sendable {
        case motion(MeshMotion)
        case damaged(String)
    }

    static func path(for id: ObjectID, isCache: Bool = false) -> String { (isCache ? cacheDirectory : directory) + id.uuidString + suffix }

    static func isMember(_ path: String) -> Bool { (path.hasPrefix(directory) || path.hasPrefix(cacheDirectory)) && path.hasSuffix(suffix) }

    static func objectID(of path: String) throws -> ObjectID {
        let isCache = path.hasPrefix(cacheDirectory)
        guard isMember(path), let id = ObjectID(uuidString: String(path.dropFirst((isCache ? cacheDirectory : directory).count).dropLast(suffix.count))),
              Self.path(for: id, isCache: isCache) == path else {
            throw StorageError.invalidPath(path: path, reason: "Invalid object UUID filename.")
        }
        return id
    }

    static var maximumBytes: UInt64 { UInt64(headerBytes + PhysicsWorld.maximumFrames * frameBytes + MeshMotion.maximumBytes) }

    static func encode(_ motion: MeshMotion, for id: ObjectID) -> Data {
        let size = headerBytes + motion.frameCount * frameBytes + motion.samples.count
        var data = Data(capacity: size)
        func put<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: magic)
        put(UInt16(1))
        put(UInt16(0))
        put(UInt32(0))
        put(UInt32(motion.frameCount))
        data.append(contentsOf: id.bytes16)
        put(UInt64(size))
        put(motion.fps.bitPattern)
        put(Int64(motion.startFrame))
        put(UInt32(motion.vertexCount))
        put(UInt32(0))
        let topology = Array(motion.topology.utf8)
        for i in stride(from: 0, to: topology.count, by: 2) { data.append(nibble(topology[i]) << 4 | nibble(topology[i + 1])) }
        for (low, high) in zip(motion.lower, motion.upper) {
            for value in [low, high] { for axis in 0..<3 { put(value[axis].bitPattern) } }
        }
        data.append(motion.samples)
        return data
    }

    private static func nibble(_ character: UInt8) -> UInt8 { character < 58 ? character - 48 : character - 87 }

    static func decode(_ data: Data, for id: ObjectID) throws -> MeshMotion {
        guard data.count >= headerBytes else { throw Damage(detail: "The file is too short.") }
        return try data.withUnsafeBytes { raw in
            func get<T: FixedWidthInteger>(_ offset: Int, _ type: T.Type) -> T {
                T(littleEndian: raw.loadUnaligned(fromByteOffset: offset, as: T.self))
            }
            guard raw.prefix(4).elementsEqual(magic) else { throw Damage(detail: "This is not a motion file.") }
            guard get(4, UInt16.self) == 1, get(6, UInt16.self) == 0, get(8, UInt32.self) == 0, get(60, UInt32.self) == 0 else {
                throw Damage(detail: "Unsupported motion version. Update MacPoly to open it.")
            }
            guard raw[16..<32].elementsEqual(id.bytes16) else { throw Damage(detail: "The file belongs to another object.") }
            let frames = Int(get(12, UInt32.self)), vertices = Int(get(56, UInt32.self))
            // Both counts fit in 32 bits, so this cannot overflow.
            let samples = headerBytes + frames * frameBytes
            guard (1...PhysicsWorld.maximumFrames).contains(frames), vertices > 0,
                  frames * vertices <= MeshMotion.maximumBytes / 6 else {
                throw Damage(detail: "It has too many frames or vertices.")
            }
            guard get(32, UInt64.self) == UInt64(data.count), data.count == samples + frames * vertices * 6 else {
                throw Damage(detail: "The file is incomplete or has extra data.")
            }
            guard let start = Int(exactly: get(48, Int64.self)) else { throw Damage(detail: "Invalid first frame.") }
            func point(_ offset: Int) -> SIMD3<Float> {
                SIMD3((0..<3).map { Float(bitPattern: get(offset + $0 * 4, UInt32.self)) })
            }
            let digits = Array("0123456789abcdef".utf8)
            let topology = String(decoding: raw[64..<96].flatMap { [digits[Int($0 >> 4)], digits[Int($0 & 15)]] }, as: UTF8.self)
            do {
                return try MeshMotion(
                    fps: Double(bitPattern: get(40, UInt64.self)), startFrame: start, vertexCount: vertices, topology: topology,
                    lower: (0..<frames).map { point(headerBytes + $0 * frameBytes) },
                    upper: (0..<frames).map { point(headerBytes + $0 * frameBytes + 12) }, samples: MappedSamples.store(data[(data.startIndex + samples)...]))
            } catch {
                throw Damage(detail: "Its frame rate, range or bounds are invalid.")
            }
        }
    }

    /// Damage is returned, because only scene.json knows the name of the object.
    static func load(_ data: Data, for id: ObjectID) -> Loaded {
        do { return .motion(try decode(data, for: id)) } catch let error as Damage { return .damaged(error.detail) } catch {
            return .damaged(error.localizedDescription)
        }
    }

    static func members(of snapshot: DocumentSnapshot) -> [(path: String, id: ObjectID, motion: MeshMotion)] {
        snapshot.meshMotions.sorted { $0.key < $1.key }.map { (path(for: $0.key), $0.key, $0.value) }
            + snapshot.meshCaches.sorted { $0.key < $1.key }.map { (path(for: $0.key, isCache: true), $0.key, $0.value.motion) }
    }
}

extension PackageCodec {
    /// Writes `value` and returns it for scene.json.
    static func encodePhysics<T: Encodable>(_ value: T, member: String, limits: StorageLimits) throws -> CanonicalJSONValue {
        try CanonicalJSONParser.parse(data: JSONEncoder().encode(value), memberName: member, limits: limits)
    }

    /// `lossless` turns false when a newer writer added fields that the next save would drop.
    static func decodePhysics<T: Codable>(_ type: T.Type, from value: CanonicalJSONValue, name: String, member: String,
                                          lossless: inout Bool, limits: StorageLimits) throws -> T {
        do {
            let decoded = try JSONDecoder().decode(type, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
            if !value.hasOnlyKeys(of: try encodePhysics(decoded, member: member, limits: limits)) { lossless = false }
            return decoded
        } catch {
            throw StorageError.schemaValidationFailed(member: member, detail: "Malformed physics settings on \(name).")
        }
    }

    /// The motion index ties each member to its object and to its exact contents.
    static func encodeMotionIndex(_ motions: [ObjectID: MeshMotion]) -> CanonicalJSONValue {
        .array(motions.keys.sorted().map { .object(["objectID": .string($0.uuidString), "digest": .string(motions[$0]!.digest)]) })
    }

    static func decodeMotionIndex(_ value: CanonicalJSONValue?, objects: [ObjectID: SceneObject], member: String) throws -> [ObjectID: String] {
        guard let value else { return [:] }
        guard let rows = value.arrayValue, !rows.isEmpty, rows.count <= objects.count else {
            throw StorageError.schemaValidationFailed(member: member, detail: "Invalid mesh motion list.")
        }
        var index = [ObjectID: String]()
        for row in rows {
            guard let fields = row.objectValue, fields.count == 2,
                  let id = fields["objectID"]?.stringValue.flatMap(ObjectID.init(uuidString:)), let object = objects[id],
                  let digest = fields["digest"]?.stringValue, isValidSHA256Hex(digest) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Malformed mesh motion entry.")
            }
            guard object.kind.meshData != nil, index.updateValue(digest, forKey: id) == nil else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Mesh motion is repeated or has no mesh on \(object.name).")
            }
        }
        return index
    }
}

extension PackageCodec.DecodedScenePayload {
    /// Checks the motion members against the index in scene.json and names the object of the first problem.
    func motions(from members: [String: MotionMember.Loaded]) throws -> [String: MeshMotion] {
        func refuse(_ path: String, _ detail: String) -> StorageError {
            let name = (try? MotionMember.objectID(of: path)).flatMap { objects[$0] }.map { "‘\($0.name)’" } ?? "an object that is not in the scene"
            return .structuralCorruption(member: path, detail: "Damaged \(path.hasPrefix(MotionMember.cacheDirectory) ? "motion cache" : "physics motion") of \(name). \(detail)",
                                         recoveryAvailable: false)
        }
        var digests = Dictionary(uniqueKeysWithValues: motionDigests.map { (MotionMember.path(for: $0.key), $0.value) })
        for (id, record) in meshCacheRecords { digests[MotionMember.path(for: id, isCache: true)] = record.digest }
        if let extra = members.keys.filter({ digests[$0] == nil }).min() {
            throw refuse(extra, "The scene does not list this file.")
        }
        var motions = [String: MeshMotion]()
        for id in digests.keys.sorted() {
            switch members[id] {
            case nil: throw refuse(id, "The file is missing.")
            case .damaged(let detail)?: throw refuse(id, detail)
            case .motion(let motion)?:
                guard motion.digest == digests[id] else { throw refuse(id, "Its contents differ from the saved scene.") }
                motions[id] = motion
            }
        }
        return motions
    }
}
