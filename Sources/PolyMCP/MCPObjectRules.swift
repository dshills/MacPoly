import Foundation
import PolyCore
import PolyEvaluation
import simd

/// Rules between objects for agents. The app's cards use the same setup.
extension MCPToolRegistry {
    static let objectRuleSchemas: [MCPToolSchema] = {
        typealias S = MCPSchemaBuilder
        func channel(_ text: String) -> JSONValue {
            S.object(properties: [
                "kind": S.string("move in meters along an axis of its parent, turn in degrees around its own axis, or size. Bones count from their rest.", enumValues: LinkedMovement.Channel.Kind.allCases.map(\.rawValue)),
                "axis": S.string("x, y or z.", enumValues: Axis3D.allCases.map(\.rawValue)),
                "start": S.number("Where the movement starts."),
                "end": S.number("Where the movement ends. A turn has to stay below 360 degrees.")
            ]).describing(text)
        }
        let part = S.object(properties: [
            "target": S.string("Name or ID of the object, or of the character when 'bone' is given."),
            "bone": S.string("Name or ID of a bone of that character."),
            "share": S.number("Its share in proportion to the others. Default 1.")
        ], required: ["target"])
        return [MCPToolSchema(
            name: "object_rule_set",
            description: "Add or edit a rule that moves an object without keys: keep a distance (rod, rope, piston), stay on a surface (as the goal of a leg, it makes the foot follow the height of the ground and its slope), match another object, limit size, follow a mix, or move along with another movement (a lid opens a latch).",
            inputSchema: S.object(properties: [
                "object": S.string("Name or ID of the object that the rule moves."),
                "rule": S.string("The kind of rule. Required for a new one.", enumValues: ["keepDistance", "stayOnSurface", "matchObject", "limitScale", "followMix", "moveInStepWith"]),
                "constraintID": S.string("Edit this rule instead of adding one. Settings that are left out stay. See constraint_list."),
                "target": S.string("What it follows: name or ID of an object, or of a character when 'bone' is given. For stayOnSurface the ground; without one it is a level floor."),
                "bone": S.string("keepDistance, matchObject and moveInStepWith: name or ID of a bone of the character 'target'."),
                "way": S.string("keepDistance: rod keeps it exactly (default), rope at most, bumper at least. stayOnSurface: rest stands on it (default), neverThrough is free above it, ride keeps its own ups and downs, such as steps.",
                                enumValues: DistanceRule.Way.allCases.map(\.rawValue) + SurfaceRule.Way.allCases.map(\.rawValue)),
                "length": S.number("keepDistance: meters between the two origins. Default the distance at 'frame'."),
                "slide": S.string("keepDistance: the only axis of its parent it slides along, as a piston does. none lets it move freely (default).", enumValues: ["none", "x", "y", "z"]),
                "gap": S.number("stayOnSurface: meters between the underside of the object and the surface. 0 touches (default). Things without a mesh, such as empties, are measured from their pivot. For the goal of a foot, the default lets its sole touch."),
                "level": S.number("stayOnSurface: height of the floor without a target. For ride, also the height that its ups and downs count from. Default 0, or the height of the ankle when the goal of a foot rides. Switching the way of a foot fits 'gap' and 'level', so that it stays as high as it was."),
                "leans": S.boolean("stayOnSurface: turn the object to the slope. Default false, but true for the goal of a foot, which then tilts with it."),
                "width": S.number("stayOnSurface: how wide it stands in meters. The slope is taken over this width. Default 0.1, or the length of a foot."),
                "headroom": S.number("stayOnSurface: surfaces higher than this above the object are passed by, such as a roof. 0 or less always takes the highest surface (default)."),
                "smallest": S.vec3("limitScale: smallest scale [x, y, z]."),
                "largest": S.vec3("limitScale: largest scale [x, y, z]."),
                "members": S.array(items: part, description: "followMix: up to 8 things to follow together. They take the place of the parent, and the object stays where it is at 'frame'."),
                "source": channel("moveInStepWith: the movement of the target that drives it."),
                "result": channel("moveInStepWith: what the object does in answer."),
                "goesOn": S.boolean("moveInStepWith: go on in proportion before the start and after the end. Default false, so it stops there."),
                "influence": S.number("Strength from 0 to 1. Default 1. It can have keys."),
                "enabled": S.boolean("Whether the rule is on. Default true."),
                "clip": S.string("Animation name or ID for the pose to go by. Default the active one."),
                "frame": S.integer("The pose to go by for the distance, for followMix and for the result. Default 0.")
            ], required: ["object"]))]
    }()

    func handleObjectRule(_ args: [String: JSONValue]) async throws -> MCPToolCallResult {
        func fail(_ message: String, _ next: String) -> MCPToolError { MCPToolError(code: "OBJECT_RULE", message: message, suggestedAction: next) }
        /// Settings by name, with a plain refusal of anything that is not what the schema says.
        struct Settings {
            let values: [String: JSONValue], path: String
            var fail: (String, String) -> MCPToolError

            init(_ values: [String: JSONValue], known: JSONValue, path: String = "", fail: @escaping (String, String) -> MCPToolError) throws {
                (self.values, self.path, self.fail) = (values.filter { !$0.value.isNull }, path, fail)
                let names = known.objectValue?["properties"]?.objectValue?.keys.sorted() ?? []
                if let stray = values.keys.sorted().first(where: { !names.contains($0) }) {
                    throw fail("object_rule_set has no setting '\(path)\(stray)'. Nothing was changed.", "Use \(names.joined(separator: ", ")).")
                }
            }
            private func read<T>(_ key: String, _ what: String, _ value: (JSONValue) -> T?) throws -> T? {
                guard let raw = values[key] else { return nil }
                guard let result = value(raw) else { throw fail("'\(path)\(key)' is not \(what).", "Give '\(path)\(key)' as \(what).") }
                return result
            }
            func text(_ key: String) throws -> String? { try read(key, "text", \.stringValue).flatMap { $0.isEmpty ? nil : $0 } }
            func number(_ key: String) throws -> Double? { try read(key, "a number") { $0.doubleValue.flatMap { $0.isFinite ? $0 : nil } } }
            func flag(_ key: String) throws -> Bool? { try read(key, "true or false", \.boolValue) }
            func vector(_ key: String) throws -> SIMD3<Double>? { try read(key, "[x, y, z]") { $0.vec3Value.flatMap { $0.isFinite ? $0 : nil } } }
            func record(_ key: String) throws -> [String: JSONValue]? { try read(key, "an object with settings", \.objectValue) }
            func list(_ key: String) throws -> [JSONValue]? { try read(key, "a list", \.arrayValue) }
            func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String {
                guard let name = try text(key) else { return nil }
                guard let value = T(rawValue: name) else {
                    throw fail("'\(path)\(key)' cannot be '\(name)' here.", "Use \(T.allCases.map(\.rawValue).joined(separator: ", ")).")
                }
                return value
            }
        }

        let schema = Self.objectRuleSchemas[0].inputSchema, given = try Settings(args, known: schema, fail: fail)
        let scene = await host.readSnapshot(), object = try resolveObject(requireString("object", in: args), in: scene)
        var old: ObjectConstraint?
        if let id = try given.text("constraintID") {
            guard let found = object.constraints.first(where: { $0.id == UUID(uuidString: id) }), found.kind.rule != nil else {
                throw fail("“\(object.name)” has no such rule.", "Use constraint_list to see its rules. The older constraints are edited with constraint_add.")
            }
            old = found
        }
        guard let kind = try given.text("rule") ?? old?.kind.schemaName else { throw fail("Which rule should it be?", "Give 'rule', such as keepDistance.") }
        guard old == nil || old?.kind.schemaName == kind else { throw fail("This is a \(old?.kind.schemaName ?? "different") rule.", "Remove it with constraint_remove and add a new one.") }

        // A setting of another rule would be lost without a word.
        let shared: Set<String> = ["object", "rule", "constraintID", "influence", "enabled", "clip", "frame"], own: Set<String>
        switch kind {
        case "keepDistance": own = ["target", "bone", "way", "length", "slide"]
        case "stayOnSurface": own = ["target", "way", "gap", "level", "leans", "width", "headroom"]
        case "matchObject": own = ["target", "bone"]
        case "limitScale": own = ["smallest", "largest"]
        case "followMix": own = ["members"]
        case "moveInStepWith": own = ["target", "bone", "source", "result", "goesOn"]
        default: throw fail("There is no rule '\(kind)'.", "Use keepDistance, stayOnSurface, matchObject, limitScale, followMix or moveInStepWith.")
        }
        if let stray = given.values.keys.sorted().first(where: { !shared.contains($0) && !own.contains($0) }) {
            throw fail("\(kind) does not use '\(stray)'. Nothing was changed.", "It uses \(own.sorted().joined(separator: ", ")).")
        }

        var frame = 0
        if let value = try given.number("frame") {
            guard let whole = Int(exactly: value) else { throw fail("'frame' is not a whole number.", "Give 'frame' as a whole number, such as 24.") }
            frame = whole
        }
        let clip = try given.text("clip"), clipID = clip == nil && scene.clips.isEmpty ? nil : try resolveClip(clip, in: scene).id
        let moment = BoneAttachmentMotion.Moment(clipID: clipID, frame: frame)

        func leader(_ settings: Settings) throws -> ObjectRuleSetup.Leader? {
            guard let name = try settings.text("target") else {
                if try settings.text("bone") != nil { throw fail("A bone needs its character.", "Give the character as 'target'.") }
                return nil
            }
            let target = try resolveObject(name, in: scene)
            guard target.id != object.id else { throw fail("An object cannot follow itself.", "Choose another target.") }
            guard let bone = try settings.text("bone") else { return .object(target.id) }
            guard let rig = target.kind.meshData?.skinBinding.flatMap({ scene.skeletons[$0.skeletonID] }) else {
                throw fail("“\(target.name)” has no bones.", "Give a character with an armature as 'target'.")
            }
            return .bone(BoneLink(skeletonID: rig.id, jointID: try resolveJoint(bone, in: rig).id, characterID: target.id))
        }
        let chosen = try leader(given)
        let follows = chosen ?? old.flatMap(ObjectRuleSetup.Leader.init)
        var constraint = old ?? ObjectConstraint(kind: .rule(.match(nil)))
        if let influence = try given.number("influence") {
            guard (0...1).contains(influence) else { throw fail("The influence goes from 0 to 1.", "Give a number from 0 to 1.") }
            constraint.influence = influence
        }
        if let enabled = try given.flag("enabled") { constraint.enabled = enabled }

        var notes = [String](), legs = [FootTilt.Leg]()
        do {
            let rule: ObjectRule
            switch kind {
            case "keepDistance":
                guard let follows else { throw fail("Keep a distance to what?", "Give 'target'.") }
                var value: DistanceRule
                if case .distance(let known, _) = old?.kind.rule { value = known } else { value = DistanceRule(length: 0) }
                if let way = try given.choice("way", DistanceRule.Way.self) { value.way = way }
                if let slide = try given.text("slide") {
                    guard slide == "none" || Axis3D(rawValue: slide) != nil else { throw fail("'slide' cannot be '\(slide)'.", "Use none, x, y or z.") }
                    value.slide = Axis3D(rawValue: slide)
                }
                if let length = try given.number("length") { value.length = length }
                else if old == nil { value.length = try ObjectRuleSetup.distance(object.id, follows, in: scene, at: moment) }
                rule = .distance(value, to: nil)
            case "stayOnSurface":
                var value: SurfaceRule, ground: ObjectID?
                if case .object(let id) = follows { ground = id }
                if case .surface(let known, let former) = old?.kind.rule {
                    value = known
                    if let way = try given.choice("way", SurfaceRule.Way.self) { value.way = way }
                    value = try FootTilt.keepingHeight(value, on: ground, after: known, on: former, object.id, in: scene, at: moment)
                } else {
                    value = SurfaceRule(way: try given.choice("way", SurfaceRule.Way.self) ?? .rest)
                    // The goal of a foot: its sole touches the ground and tilts with it, unless the agent wants something else.
                    if try given.flag("leans") != false { (value, legs) = try FootTilt.planting(value, object.id, on: ground, in: scene, at: moment) }
                }
                if let gap = try given.number("gap") { value.gap = gap }
                if let level = try given.number("level") { value.level = level }
                if let leans = try given.flag("leans") { value.leans = leans }
                if let width = try given.number("width") { value.width = width }
                if let headroom = try given.number("headroom") { value.headroom = headroom > 0 ? headroom : nil }
                rule = .surface(value, on: nil)
            case "matchObject":
                guard follows != nil else { throw fail("Match what?", "Give 'target'.") }
                rule = .match(nil)
            case "limitScale":
                var (smallest, largest): (SIMD3<Double>?, SIMD3<Double>?) = (nil, nil)
                if case .limitScale(let low, let high) = old?.kind.rule { (smallest, largest) = (low, high) }
                smallest = try given.vector("smallest") ?? smallest
                largest = try given.vector("largest") ?? largest
                guard smallest != nil || largest != nil else { throw fail("Neither a smallest nor a largest size was given.", "Give 'smallest', 'largest' or both.") }
                rule = .limitScale(smallest: smallest, largest: largest)
            case "followMix":
                guard let parts = try given.list("members") else {
                    guard let known = old?.kind.rule else { throw fail("A mix needs things to follow.", "Give 'members', such as [{\"target\": \"Left\"}, {\"target\": \"Right\"}].") }
                    rule = known
                    break
                }
                guard !parts.isEmpty else { throw fail("A mix needs things to follow.", "Give at least one in 'members'.") }
                let known = schema.objectValue?["properties"]?["members"]?["items"] ?? .null
                rule = .mix(try parts.enumerated().map { index, part in
                    guard let part = part.objectValue else { throw fail("'members' has to be a list of objects with settings.", "Give {\"target\": …} for each.") }
                    let settings = try Settings(part, known: known, path: "members[\(index)].", fail: fail)
                    guard let leader = try leader(settings) else { throw fail("'members[\(index)]' has no target.", "Give its 'target'.") }
                    return try ObjectRuleSetup.member(leader, share: settings.number("share") ?? 1, of: object.id, rule: old?.id, in: scene, at: moment)
                })
            default:
                guard follows != nil else { throw fail("Move along with what?", "Give 'target'.") }
                func channel(_ key: String, _ known: LinkedMovement.Channel?) throws -> LinkedMovement.Channel {
                    guard let record = try given.record(key) else {
                        guard let known else { throw fail("'\(key)' is missing.", "Give 'source' and 'result', each with kind, axis, start and end.") }
                        return known
                    }
                    let settings = try Settings(record, known: schema.objectValue?["properties"]?[key] ?? .null, path: key + ".", fail: fail)
                    guard let kind = try settings.choice("kind", LinkedMovement.Channel.Kind.self) ?? known?.kind, let axis = try settings.choice("axis", Axis3D.self) ?? known?.axis,
                          let start = try settings.number("start") ?? known?.start, let end = try settings.number("end") ?? known?.end else {
                        throw fail("'\(key)' is not complete.", "Give kind, axis, start and end.")
                    }
                    return .init(kind, axis, from: start, to: end)
                }
                var known: LinkedMovement?
                if case .move(let value, _) = old?.kind.rule { known = value }
                let value = try LinkedMovement(source: channel("source", known?.source), result: channel("result", known?.result), goesOn: given.flag("goesOn") ?? known?.goesOn ?? false)
                if let warning = ObjectRuleSetup.warning(value) { notes.append(warning) }
                rule = .move(value, with: nil)
            }
            try rule.validate()
            constraint.kind = .rule(rule)
            switch follows {
            case .bone(let link): constraint = constraint.following(link)
            case .object(let id): constraint = constraint.following(id)
            case nil: break
            }
        } catch let error as PolyCoreError { throw fail(error.localizedDescription, "Nothing was changed.") }

        if old == nil { constraint = ObjectConstraint(influence: constraint.influence, kind: constraint.kind, targetBone: constraint.targetBone).enabled(constraint.enabled) }
        let edit = old == nil ? DocumentCommand.addConstraint(objectID: object.id, constraint: constraint) : .updateConstraint(objectID: object.id, constraint: constraint)
        let feet = legs.map { DocumentCommand.setIKConstraint(skeletonID: $0.rig, constraint: $0.goal) }
        if !legs.isEmpty { notes.append("The foot of \(legs.map { "“\($0.goal.name)”" }.joined(separator: " and ")) now tilts with it. rig_add_ik can switch that off.") }
        let after = try await host.applyCommand(feet.isEmpty ? edit : .batch(commands: [edit] + feet, label: "Add \(constraint.kind.displayName)"),
                                                label: "\(old == nil ? "Add" : "Edit") \(constraint.kind.displayName)").snapshot
        var result = Self.ruleFields(constraint, in: after)
        result["object"] = .string(object.name)
        result["objectID"] = .string(object.id.uuidString)
        result["revision"] = .int(Int64(after.revision))
        result["frame"] = .int(Int64(frame))
        if let shown = try? ObjectRuleSetup.outcome(of: object.id, in: after, at: moment) {
            result["position"] = .from(shown.place.transformPoint(.zero))
            notes += shown.notes
        } else { notes.append("The scene cannot be shown at this frame. Undo, or look at validate_document.") }
        result["notes"] = .array(notes.map { .string($0) })
        return .json(.object(result))
    }

    /// A rule with all its settings, under the names that object_rule_set takes.
    static func ruleFields(_ constraint: ObjectConstraint, in scene: DocumentSnapshot) -> [String: JSONValue] {
        var fields: [String: JSONValue] = [
            "constraintID": .string(constraint.id.uuidString), "name": .string(constraint.name), "kind": .string(constraint.kind.schemaName),
            "enabled": .bool(constraint.enabled), "influence": .double(constraint.influence)]
        func add(_ object: ObjectID?, _ bone: BoneLink?, to fields: inout [String: JSONValue]) {
            if let id = bone?.characterID ?? object {
                fields["target"] = .string(scene.objects[id]?.name ?? "")
                fields["targetObjectID"] = .string(id.uuidString)
            }
            if let bone { fields["bone"] = .string(scene.boneName(bone)) }
        }
        guard let rule = constraint.kind.rule else { return fields }
        add(rule.target, constraint.targetBone, to: &fields)
        switch rule {
        case .distance(let rule, _):
            fields["way"] = .string(rule.way.rawValue)
            fields["length"] = .double(rule.length)
            fields["slide"] = .string(rule.slide?.rawValue ?? "none")
        case .surface(let rule, _):
            fields["way"] = .string(rule.way.rawValue)
            fields["gap"] = .double(rule.gap)
            fields["level"] = .double(rule.level)
            fields["leans"] = .bool(rule.leans)
            fields["width"] = .double(rule.width)
            fields["headroom"] = .double(rule.headroom ?? 0)
        case .match: break
        case .limitScale(let smallest, let largest):
            if let smallest { fields["smallest"] = .from(smallest) }
            if let largest { fields["largest"] = .from(largest) }
        case .mix(let members):
            fields["members"] = .array(members.map { member in
                var part: [String: JSONValue] = ["share": .double(member.share)]
                add(member.objectID, member.bone, to: &part)
                return .object(part)
            })
        case .move(let rule, _):
            func channel(_ c: LinkedMovement.Channel) -> JSONValue {
                .object(["kind": .string(c.kind.rawValue), "axis": .string(c.axis.rawValue), "start": .double(c.start), "end": .double(c.end)])
            }
            fields["source"] = channel(rule.source)
            fields["result"] = channel(rule.result)
            fields["goesOn"] = .bool(rule.goesOn)
        }
        return fields
    }
}

private extension ObjectConstraint {
    func enabled(_ on: Bool) -> ObjectConstraint {
        var result = self
        result.enabled = on
        return result
    }
}

private extension JSONValue {
    /// The same schema with a description of its own.
    func describing(_ text: String) -> JSONValue {
        guard var fields = objectValue else { return self }
        fields["description"] = .string(text)
        return .object(fields)
    }
}
