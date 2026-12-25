import Foundation
import PolyCore

extension PackageCodec {
    /// Retain a portable, validated mesh alongside every authored payload.
    /// A newer writer may add fields. Detect those at every level before
    /// publication so an older editor cannot silently discard source data.
    static func encodeGeometrySources(_ snapshot: DocumentSnapshot, limits: StorageLimits) throws -> CanonicalJSONValue {
        var values: [String: CanonicalJSONValue] = [:]
        for id in snapshot.geometrySources.keys where snapshot.meshes[id] == nil {
            throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Missing generated geometry for \(id.uuidString).")
        }
        try StoragePipeline.process(Array(snapshot.geometrySources), work: { id, source in
            try source.validate()
            return CanonicalJSONValue.object(try CanonicalJSONParser.parseObject(data: source.encoded(), memberName: "scene.json", limits: limits))
        }, consume: { values[$0.key.uuidString] = $1 })
        return .object(values)
    }

    static func decodeGeometrySources(_ value: CanonicalJSONValue?, declared: [MeshID],
                                      limits: StorageLimits, lossless: inout Bool) throws -> [MeshID: GeometrySource] {
        guard let value else { return [:] }
        let declaredIDs = Set(declared)
        guard let values = value.objectValue, !values.isEmpty, values.count <= limits.maxInventoryEntries else {
            throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Invalid geometry source inventory.")
        }
        var inputs: [(key: String, id: MeshID, value: CanonicalJSONValue)] = []
        var seen: Set<MeshID> = []
        for key in values.keys.sorted() {
            guard let id = MeshID(uuidString: key), declaredIDs.contains(id), seen.insert(id).inserted,
                  let source = values[key] else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Duplicate or unknown source mesh \(key).")
            }
            inputs.append((key, id, source))
        }
        var sources: [MeshID: GeometrySource] = [:]
        try StoragePipeline.process(inputs, work: { input in
            do {
                let bytes = try CanonicalJSONEncoder.encode(input.value, memberName: "scene.json", limits: limits)
                let decoded = try JSONDecoder().decode(GeometrySource.self, from: bytes)
                let encoded = try CanonicalJSONParser.parseObject(data: decoded.encoded(), memberName: "scene.json", limits: limits)
                let same = try CanonicalJSONEncoder.encode(.object(encoded), memberName: "scene.json", limits: limits) == bytes
                return (decoded, same)
            } catch {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Invalid geometry source \(input.key). \(error.localizedDescription)")
            }
        }, consume: { input, result in
            sources[input.id] = result.0
            if !result.1 { lossless = false }
        })
        return sources
    }
}
