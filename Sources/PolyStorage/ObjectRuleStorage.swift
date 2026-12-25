import Foundation
import PolyCore
import simd

/// Rules between objects in scene.json. Every setting is written and has to be there, so that a damaged rule is noticed instead of guessed.
enum ObjectRuleStorage {
    typealias Record = [String: CanonicalJSONValue]

    /// Records of these kinds are read completely or the project is refused. Nobody should lose a rule without noticing.
    static let kinds: Set<String> = ["keepDistance", "stayOnSurface", "matchObject", "limitScale", "followMix", "moveInStepWith"]

    static func encode(_ rule: ObjectRule) -> Record {
        var record = Record()
        switch rule {
        case .distance(let rule, _):
            record["way"] = .string(rule.way.rawValue)
            record["length"] = .double(rule.length)
            if let slide = rule.slide { record["slide"] = .string(slide.rawValue) }
        case .surface(let rule, _):
            record["way"] = .string(rule.way.rawValue)
            record["gap"] = .double(rule.gap)
            record["level"] = .double(rule.level)
            record["leans"] = .bool(rule.leans)
            record["width"] = .double(rule.width)
            if let headroom = rule.headroom { record["headroom"] = .double(headroom) }
        case .match: break
        case .limitScale(let smallest, let largest):
            if let smallest { record["smallest"] = .vec3(smallest) }
            if let largest { record["largest"] = .vec3(largest) }
        case .mix(let members):
            record["members"] = .array(members.map { member in
                var part: Record = ["share": .double(member.share), "offset": .array(member.offset.values.map { .double($0) })]
                if let id = member.objectID { part["objectID"] = .string(id.uuidString) }
                if let bone = member.bone { part["bone"] = encode(bone) }
                return .object(part)
            })
        case .move(let rule, _):
            func channel(_ c: LinkedMovement.Channel) -> CanonicalJSONValue {
                .object(["kind": .string(c.kind.rawValue), "axis": .string(c.axis.rawValue), "start": .double(c.start), "end": .double(c.end)])
            }
            record["source"] = channel(rule.source)
            record["result"] = channel(rule.result)
            record["goesOn"] = .bool(rule.goesOn)
        }
        if let id = rule.target { record["targetObjectID"] = .string(id.uuidString) }
        return record
    }

    static func encode(_ bone: BoneLink) -> CanonicalJSONValue {
        var record: Record = ["skeletonID": .string(bone.skeletonID.uuidString), "jointID": .string(bone.jointID.uuidString)]
        if let character = bone.characterID { record["characterID"] = .string(character.uuidString) }
        return .object(record)
    }

    static func bone(_ value: CanonicalJSONValue) -> BoneLink? {
        guard let record = value.objectValue, let skeleton = record["skeletonID"]?.stringValue.flatMap(SkeletonID.init(uuidString:)),
              let joint = record["jointID"]?.stringValue.flatMap(JointID.init(uuidString:)) else { return nil }
        let character = record["characterID"]?.stringValue.flatMap(ObjectID.init(uuidString:))
        guard record["characterID"] == nil || character != nil else { return nil }
        return BoneLink(skeletonID: skeleton, jointID: joint, characterID: character)
    }

    /// Nil when anything is missing or makes no sense.
    static func decode(_ kind: String, _ record: Record) -> ObjectRule? {
        guard record["id"]?.stringValue.flatMap(UUID.init(uuidString:)) != nil, record["name"]?.stringValue != nil, record["enabled"]?.boolValue != nil,
              let influence = record["influence"]?.doubleValue, (0...1).contains(influence) else { return nil }
        let id = record["targetObjectID"]?.stringValue.flatMap(ObjectID.init(uuidString:))
        guard record["targetObjectID"] == nil || id != nil else { return nil }

        // A setting that may be left out still has to be right when it is there.
        func optional<T>(_ key: String, _ read: (CanonicalJSONValue) -> T?) -> T?? {
            guard let value = record[key] else { return .some(nil) }
            return read(value).map { .some($0) }
        }
        func vector(_ value: CanonicalJSONValue) -> SIMD3<Double>? {
            guard let numbers = value.arrayValue?.compactMap(\.doubleValue), numbers.count == 3, value.arrayValue?.count == 3 else { return nil }
            return SIMD3(numbers[0], numbers[1], numbers[2])
        }
        let rule: ObjectRule
        switch kind {
        case "keepDistance":
            guard let way = record["way"]?.stringValue.flatMap(DistanceRule.Way.init(rawValue:)), let length = record["length"]?.doubleValue,
                  let slide = optional("slide", { $0.stringValue.flatMap(Axis3D.init(rawValue:)) }) else { return nil }
            rule = .distance(DistanceRule(way: way, length: length, slide: slide), to: id)
        case "stayOnSurface":
            guard let way = record["way"]?.stringValue.flatMap(SurfaceRule.Way.init(rawValue:)), let gap = record["gap"]?.doubleValue, let level = record["level"]?.doubleValue,
                  let leans = record["leans"]?.boolValue, let width = record["width"]?.doubleValue, let headroom = optional("headroom", \.doubleValue) else { return nil }
            rule = .surface(SurfaceRule(way: way, gap: gap, level: level, leans: leans, width: width, headroom: headroom), on: id)
        case "matchObject": rule = .match(id)
        case "limitScale":
            guard let smallest = optional("smallest", vector), let largest = optional("largest", vector) else { return nil }
            rule = .limitScale(smallest: smallest, largest: largest)
        case "followMix":
            guard let parts = record["members"]?.arrayValue else { return nil }
            var members = [MixMember]()
            for part in parts {
                guard let part = part.objectValue, let share = part["share"]?.doubleValue, let values = part["offset"]?.arrayValue, values.count == 16,
                      let offset = try? ChildOfInverse(values: values.compactMap(\.doubleValue)) else { return nil }
                if let object = part["objectID"]?.stringValue.flatMap(ObjectID.init(uuidString:)), part["bone"] == nil {
                    members.append(MixMember(object, share: share, offset: offset))
                } else if let link = part["bone"].flatMap(bone), part["objectID"] == nil {
                    members.append(MixMember(link, share: share, offset: offset))
                } else { return nil }
            }
            rule = .mix(members)
        case "moveInStepWith":
            func channel(_ key: String) -> LinkedMovement.Channel? {
                guard let item = record[key]?.objectValue, let kind = item["kind"]?.stringValue.flatMap(LinkedMovement.Channel.Kind.init(rawValue:)),
                      let axis = item["axis"]?.stringValue.flatMap(Axis3D.init(rawValue:)), let start = item["start"]?.doubleValue, let end = item["end"]?.doubleValue else { return nil }
                return .init(kind, axis, from: start, to: end)
            }
            guard let source = channel("source"), let result = channel("result"), let goesOn = record["goesOn"]?.boolValue else { return nil }
            rule = .move(LinkedMovement(source: source, result: result, goesOn: goesOn), with: id)
        default: return nil
        }
        return (try? rule.validate()) == nil ? nil : rule
    }
}
