import Foundation
import PolyCore

/// The newer modifiers in the vocabulary of commands and agents. Numbers keep the names they are keyed by.
enum AutomationShaping {
    static let kinds = ["body", "build", "follow", "hide", "project", "relief", "span", "triangulate", "waves"]

    static func describe(_ operation: ShapingModifier) -> (kind: String, settings: [String: AutomationValue]?) {
        var values = [String: AutomationValue]()
        for number in operation.numbers { values[number.key] = operation[number.key].map { .number($0) } }
        switch operation {
        case .relief(let s):
            values["direction"] = .text(s.direction.rawValue)
            if let image = s.image { values["image"] = .text(image.uuidString) }
            if let layer = s.uvLayer { values["uvLayer"] = .number(Double(layer)) }
            return ("relief", values)
        case .waves(let s):
            values["shape"] = .text(s.shape.rawValue)
            values["up"] = .text(s.up.rawValue)
            if let center = s.center { values["center"] = .text(center.uuidString) }
            return ("waves", values)
        case .span(let s):
            values["axis"] = .text(s.axis.rawValue)
            values["leaving"] = .text(s.leaving.rawValue)
            values["arriving"] = .text(s.arriving.rawValue)
            values["stretch"] = .flag(s.stretch)
            if let from = s.from { values["from"] = .text(from.uuidString) }
            if let to = s.to { values["to"] = .text(to.uuidString) }
            return ("span", values)
        case .build(let s):
            values["order"] = .text(s.order.rawValue)
            values["axis"] = .text(s.axis.rawValue)
            values["reversed"] = .flag(s.reversed)
            values["wholeParts"] = .flag(s.wholeParts)
            values["seed"] = .number(Double(s.seed))
            return ("build", values)
        case .follow(let s):
            values["manner"] = .text(s.manner.rawValue)
            values["smoothing"] = .number(Double(s.smoothing))
            values["fit"] = .text(s.fit.map { String($0) }.joined(separator: " "))
            if let target = s.target { values["targetObject"] = .text(target.uuidString) }
            return ("follow", values)
        case .body(let s):
            values["detail"] = .number(Double(s.detail))
            values["smoothing"] = .number(Double(s.smoothing))
            return ("body", values)
        case .project(let s):
            if let source = s.source { values["source"] = .text(source.uuidString) }
            if let layer = s.uvLayer { values["uvLayer"] = .number(Double(layer)) }
            return ("project", values)
        case .hide: return ("hide", values)
        case .triangulate: return ("triangulate", values)
        }
    }

    /// Nil when `name` is not one of these kinds.
    static func make(_ name: String, settings s: inout AutomationSettings, target: (String) throws -> ObjectID) throws -> ShapingModifier? {
        func object(_ key: String) throws -> ObjectID? { try s.optionalText(key).map(target) }
        var operation: ShapingModifier
        switch name {
        case "relief":
            let image = try s.optionalText("image").map { text in
                guard let id = ImageID(uuidString: text) else { throw AutomationError("relief: 'image' must be the ID of a picture in this project.") }
                return id
            }
            operation = .relief(.init(image: image, direction: try s.choice("direction", .outward),
                                      uvLayer: try s.optionalInteger("uvLayer", in: 0...Int(UInt32.max)).map { UInt32($0) }))
        case "waves":
            operation = .waves(.init(shape: try s.choice("shape", .rows), up: try s.choice("up", .y), center: try object("center")))
        case "span":
            operation = .span(.init(from: try object("from"), to: try object("to"), axis: try s.choice("axis", .x),
                                    leaving: try s.choice("leaving", .posX), arriving: try s.choice("arriving", .posX), stretch: try s.flag("stretch", true)))
        case "build":
            operation = .build(.init(order: try s.choice("order", .rise), axis: try s.choice("axis", .y), reversed: try s.flag("reversed", false),
                                     wholeParts: try s.flag("wholeParts", false), seed: UInt32(try s.integer("seed", 1, in: 0...Int(UInt32.max)))))
        case "follow":
            var settings = FollowSettings(target: try object("targetObject"), manner: try s.choice("manner", .surface),
                                          smoothing: try s.integer("smoothing", 4, in: 0...100))
            // Without a fit, the caller fits the two objects where they stand.
            settings.fit = try (s.optionalText("fit") ?? "").split(separator: " ").map { text in
                guard let value = Double(text) else { throw AutomationError("follow: 'fit' holds 12 numbers, or is left out to fit the objects where they are.") }
                return value
            }
            operation = .follow(settings)
        case "body":
            operation = .body(.init(detail: try s.integer("detail", 10, in: 4...48), smoothing: try s.integer("smoothing", 6, in: 0...100)))
        case "project":
            operation = .project(.init(source: try object("source"), uvLayer: try s.optionalInteger("uvLayer", in: 0...Int(UInt32.max)).map { UInt32($0) }))
        case "hide": operation = .hide
        case "triangulate": operation = .triangulate
        default: return nil
        }
        for number in operation.numbers { operation[number.key] = try s.number(number.key, operation[number.key] ?? 0, in: number.range) }
        return operation
    }
}

/// The newer modifiers for callers outside this module, by the names and settings that commands use.
public enum ModifierRequest {
    public static let kinds = AutomationShaping.kinds

    /// What a modifier of these kinds is set to, as a JSON object.
    public static func settings(of kind: ModifierKind) -> (kind: String, settings: Data)? {
        guard let operation = kind.shaping else { return nil }
        let (name, values) = AutomationShaping.describe(operation)
        guard let data = try? JSONSerialization.data(withJSONObject: (values ?? [:]).mapValues(\.json)) else { return nil }
        return (name, data)
    }

    /// `settings` is a JSON object. A setting that the kind does not have is refused.
    public static func make(_ kind: String, settings: Data, target: (String) throws -> ObjectID) throws -> ModifierKind {
        guard kinds.contains(kind) else { throw AutomationError("Use one of \(kinds.joined(separator: ", ")).") }
        return try AutomationModifiers.make(kind, settings: JSONDecoder().decode([String: AutomationValue].self, from: settings), context: "modifier_shape", target: target)
    }
}
