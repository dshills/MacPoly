import Foundation
import PolyCore

/// One entry of `meshCaches` in scene.json. The points are in `caches/<object UUID>.mpmotion`.
struct MeshCacheRecord: Codable, Sendable {
    var objectID: String
    var digest: String
    var name: String
    var playing: Bool
    var delay: Double
    var speed: Double
    var repeats: Bool

    init(_ id: ObjectID, _ cache: MeshCache) {
        objectID = id.uuidString
        digest = cache.motion.digest
        name = cache.name
        playing = cache.isPlaying
        delay = cache.delay
        speed = cache.speed
        repeats = cache.repeats
    }

    func cache(_ motion: MeshMotion) -> MeshCache {
        MeshCache(motion: motion, name: name, isPlaying: playing, delay: delay, speed: speed, repeats: repeats)
    }
}

extension PackageCodec {
    static func encodeMeshCaches(_ caches: [ObjectID: MeshCache], member: String, limits: StorageLimits) throws -> CanonicalJSONValue {
        .array(try caches.sorted { $0.key < $1.key }.map {
            try CanonicalJSONParser.parse(data: JSONEncoder().encode(MeshCacheRecord($0.key, $0.value)), memberName: member, limits: limits)
        })
    }

    static func decodeMeshCaches(_ value: CanonicalJSONValue?, objects: [ObjectID: SceneObject], member: String, limits: StorageLimits) throws -> [ObjectID: MeshCacheRecord] {
        guard let value else { return [:] }
        func invalid(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let rows = value.arrayValue, !rows.isEmpty, rows.count <= objects.count else { throw invalid("Invalid list of motion caches.") }
        var result = [ObjectID: MeshCacheRecord]()
        for row in rows {
            guard row.objectValue?.count == 7, let bytes = try? CanonicalJSONEncoder.encode(row, memberName: member, limits: limits),
                  let record = try? JSONDecoder().decode(MeshCacheRecord.self, from: bytes),
                  let id = ObjectID(uuidString: record.objectID), let object = objects[id], isValidSHA256Hex(record.digest) else { throw invalid("Malformed motion cache entry.") }
            guard object.kind.meshData != nil, result.updateValue(record, forKey: id) == nil else {
                throw invalid("A motion cache is repeated or has no mesh on \(object.name).")
            }
        }
        return result
    }
}
