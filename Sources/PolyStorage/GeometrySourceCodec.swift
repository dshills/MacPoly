import Foundation
import PolyCore

extension PackageCodec {
    /// Retain a portable, validated mesh alongside every authored payload.
    /// A newer writer may add fields. Detect those at every level before
    /// publication so an older editor cannot silently discard source data.
    static func encodeGeometrySources(_ snapshot: DocumentSnapshot, limits: StorageLimits) throws -> CanonicalJSONValue {
        var values: [String: CanonicalJSONValue] = [:]
        for (id, source) in snapshot.geometrySources {
            guard snapshot.meshes[id] != nil else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Missing generated geometry for \(id.uuidString).")
            }
            try source.validate()
            values[id.uuidString] = .object(try CanonicalJSONParser.parseObject(data: source.encoded(), memberName: "scene.json", limits: limits))
        }
        return .object(values)
    }

    static func decodeGeometrySources(_ value: CanonicalJSONValue?, declared: [MeshID],
                                      limits: StorageLimits, lossless: inout Bool) throws -> [MeshID: GeometrySource] {
        guard let value else { return [:] }
        let declaredIDs = Set(declared)
        guard let values = value.objectValue, !values.isEmpty, values.count <= limits.maxInventoryEntries else {
            throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Invalid geometry source inventory.")
        }
        var sources: [MeshID: GeometrySource] = [:]
        for key in values.keys.sorted() {
            guard let id = MeshID(uuidString: key), declaredIDs.contains(id), sources[id] == nil,
                  let source = values[key] else {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Duplicate or unknown source mesh \(key).")
            }
            do {
                let bytes = try CanonicalJSONEncoder.encode(source, memberName: "scene.json", limits: limits)
                let decoded = try JSONDecoder().decode(GeometrySource.self, from: bytes)
                let encoded = try CanonicalJSONParser.parseObject(data: decoded.encoded(), memberName: "scene.json", limits: limits)
                if try CanonicalJSONEncoder.encode(.object(encoded), memberName: "scene.json", limits: limits) != bytes {
                    lossless = false
                }
                sources[id] = decoded
            } catch {
                throw StorageError.schemaValidationFailed(member: "scene.json", detail: "Invalid geometry source \(key). \(error.localizedDescription)")
            }
        }
        return sources
    }
}
