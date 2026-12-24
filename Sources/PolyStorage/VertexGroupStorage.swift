import Foundation
import PolyCore

/// Vertex groups, and the area and visibility of modifiers, in scene.json.
extension PackageCodec {
    static func encodeVertexGroup(_ group: VertexGroup) -> CanonicalJSONValue {
        // IDs are text because a JSON number cannot hold every 64-bit value.
        .object(["id": .string(group.id.uuidString), "name": .string(group.name),
                 "vertices": .array(group.weights.ids.map { .string(String($0)) }),
                 "weights": .array(group.weights.values.map { .double(Double($0)) })])
    }

    static func decodeVertexGroups(_ value: CanonicalJSONValue?, member: String) throws -> [VertexGroup] {
        guard let value, !value.isNull else { return [] }
        func invalid(_ detail: String) -> StorageError { .schemaValidationFailed(member: member, detail: detail) }
        guard let list = value.arrayValue else { throw invalid("'vertexGroups' must be an array.") }
        let groups = try list.map { item -> VertexGroup in
            guard let fields = item.objectValue, fields.count == 4, let id = fields["id"]?.stringValue.flatMap(VertexGroupID.init(uuidString:)),
                  let name = fields["name"]?.stringValue, let vertices = fields["vertices"]?.arrayValue,
                  let weights = fields["weights"]?.arrayValue, vertices.count == weights.count else { throw invalid("Invalid vertex group.") }
            var map = [UInt64: Float](minimumCapacity: vertices.count)
            for (vertex, weight) in zip(vertices, weights) {
                guard let key = vertex.stringValue.flatMap(CanonicalJSONValue.parseUInt64DecimalString), let number = weight.doubleValue,
                      number > 0, number <= 1, map.updateValue(Float(number), forKey: key) == nil else {
                    throw invalid("Invalid weight in vertex group '\(name)'.")
                }
            }
            return VertexGroup(id: id, name: name, weights: VertexWeights(map))
        }
        do { try VertexGroup.validate(groups) } catch { throw invalid(error.localizedDescription) }
        return groups
    }

    static func encodeReach(of modifier: ModifierSpec, into fields: inout [String: CanonicalJSONValue]) {
        if let reach = modifier.reach {
            var area: [String: CanonicalJSONValue] = ["inverted": .bool(reach.inverted)]
            switch reach.source {
            case .group(let id): area["group"] = .string(id.uuidString)
            case .bone(let id): area["bone"] = .string(id.uuidString)
            case .mask: area["mask"] = .bool(true)
            }
            fields["reach"] = .object(area)
        }
        if let places = modifier.hiddenIn { fields["hiddenIn"] = .int64(Int64(places.rawValue)) }
    }

    static func decodeReach(_ fields: [String: CanonicalJSONValue], member: String) throws -> (ModifierReach?, ModifierPlaces?) {
        var reach: ModifierReach?, places: ModifierPlaces?
        if let value = fields["reach"] {
            guard let area = value.objectValue, area.count == 2, let inverted = area["inverted"]?.boolValue else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Invalid modifier area.")
            }
            if let id = area["group"]?.stringValue.flatMap(VertexGroupID.init(uuidString:)) { reach = .init(.group(id), inverted: inverted) }
            else if let id = area["bone"]?.stringValue.flatMap(JointID.init(uuidString:)) { reach = .init(.bone(id), inverted: inverted) }
            else if area["mask"]?.boolValue == true { reach = .init(.mask, inverted: inverted) }
            else { throw StorageError.schemaValidationFailed(member: member, detail: "Unknown modifier area.") }
        }
        if let value = fields["hiddenIn"] {
            guard let raw = value.intValue, ModifierPlaces.all.isSuperset(of: ModifierPlaces(rawValue: raw)) else {
                throw StorageError.schemaValidationFailed(member: member, detail: "Unknown modifier visibility.")
            }
            places = ModifierPlaces(rawValue: raw)
        }
        return (reach, places)
    }
}
