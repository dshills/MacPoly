import Foundation
import PolyCore

// Particles, force fields and shattered pieces live in scene.json. Solved particles are never stored.

extension PackageCodec {
    static func encodeEffect<T: Encodable>(_ value: T, member: String, limits: StorageLimits) throws -> CanonicalJSONValue {
        try CanonicalJSONParser.parse(data: JSONEncoder().encode(value), memberName: member, limits: limits)
    }

    /// `lossless` turns false when a newer writer added fields that the next save would drop.
    static func decodeEffect<T: Codable>(_ type: T.Type, from value: CanonicalJSONValue, what: String, member: String,
                                         lossless: inout Bool, limits: StorageLimits) throws -> T {
        do {
            let decoded = try JSONDecoder().decode(type, from: CanonicalJSONEncoder.encode(value, memberName: member, limits: limits))
            if !value.hasOnlyKeys(of: try encodeEffect(decoded, member: member, limits: limits)) { lossless = false }
            return decoded
        } catch {
            throw StorageError.schemaValidationFailed(member: member, detail: "Malformed \(what).")
        }
    }
}
