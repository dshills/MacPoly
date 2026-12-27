import Foundation
@_spi(Automation) import PolyCore

extension Ruffle {
    /// A recipe with some settings changed. Unknown names and values out of range are refused.
    static func changing(_ old: Ruffle, with values: [String: AutomationValue]?, context: String) throws -> Ruffle {
        var ruffle = old, s = AutomationSettings(values, context: context)
        if let name = try s.optionalText("style") {
            guard let style = RuffleStyle(rawValue: name) else { throw AutomationError("\(context): 'style' must be one of \(RuffleStyle.known).") }
            guard style.ruffle.place == old.place else { throw AutomationError("\(context): The style \(name) is for the place \(style.ruffle.place.rawValue).") }
            ruffle = style.laid(on: old)
        }
        ruffle.layers = try s.integer("layers", ruffle.layers, in: 1...8)
        for setting in numbers { ruffle[keyPath: setting.path] = try s.number(setting.key, ruffle[keyPath: setting.path], in: setting.range) }
        ruffle.print = try s.choice("print", ruffle.print)
        ruffle.edge = try s.choice("edge", ruffle.edge)
        if let texts = try s.optionalTexts("symbols") {
            ruffle.symbols = try texts.map { text in
                guard let symbol = Symbol(text), texts.count <= 60 else { throw AutomationError("\(context): 'symbols' takes up to 60 texts such as \"heart 1 -20 0.5 0.8\": heart, club, diamond or spade, tier 1 to 8, angle -180 to 180, height 0 to 1, size 0.3 to 2.") }
                return symbol
            }
            // They need a print that has them.
            if !texts.isEmpty, values?["print"] == nil { ruffle.print = .cardSuits }
        }
        ruffle.isStitched = try s.flag("stitches", ruffle.isStitched)
        ruffle.hasBloomers = try s.flag("bloomers", ruffle.hasBloomers)
        func color(_ name: String, _ old: SIMD3<Double>) throws -> SIMD3<Double> { let c = try s.color(name, SIMD4(old, 1)); return [c.x, c.y, c.z] }
        ruffle.color = try color("color", ruffle.color)
        ruffle.trim = try color("trim", ruffle.trim)
        ruffle.seed = UInt64(try s.integer("seed", Int(min(ruffle.seed, 1_000_000)), in: 0...1_000_000))
        if let limit = try s.optionalInteger("triangles", in: 0...10_000_000) { ruffle.triangles = limit == 0 ? nil : limit }
        try s.finish()
        return ruffle
    }

    /// The same for settings that arrive as JSON.
    public static func changing(_ old: Ruffle, json: Data, context: String) throws -> Ruffle {
        guard let values = try? JSONDecoder().decode([String: AutomationValue].self, from: json) else { throw AutomationError("\(context): The settings could not be read.") }
        return try changing(old, with: values, context: context)
    }
}

/// The script command for ruffles.
enum AutomationRuffle {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot, services: AutomationServices) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id else { throw AutomationError("\(a.op): 'id' is required.") }
        guard let rig = a.skeletonID, let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): 'skeletonID' must name the armature of a character.") }
        let old = scene.objects[id]
        if let old, old.ruffle == nil || !scene.ruffles(on: wearer).contains(id) { throw AutomationError("\(a.op): 'id' must be new, or name a ruffle on this character.") }
        var named: Ruffle.Place?
        if case .text(let style)? = a.settings?["style"] { named = RuffleStyle.place(of: style) }
        guard let place = Ruffle.Place(rawValue: a.place ?? old?.ruffle?.place.rawValue ?? named?.rawValue ?? "waist") else {
            throw AutomationError("\(a.op): 'place' must be one of \(Ruffle.Place.allCases.map(\.rawValue).joined(separator: ", ")).")
        }
        if let old = old?.ruffle, old.place != place { throw AutomationError("\(a.op): A ruffle stays where it is. Make a new one for another place.") }
        let ruffle = try Ruffle.changing(old?.ruffle ?? Ruffle(place), with: a.settings, context: a.op)
        do {
            let made = try scene.ruffleCommand(ruffle, on: wearer, id: id, replacing: old?.id)
            return .init(output: ["id": made.id.uuidString, "triangles": made.triangles, "newBones": made.newBones], command: try services.swingHair?(made.command, rig, scene) ?? made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
