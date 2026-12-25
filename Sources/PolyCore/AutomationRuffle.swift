import Foundation

/// The script command for ruffles.
enum AutomationRuffle {
    static func perform(_ a: AutomationRegistry.Action, scene: DocumentSnapshot) throws -> AutomationAuthoring.Outcome {
        guard let id = a.id else { throw AutomationError("\(a.op): 'id' is required.") }
        guard let rig = a.skeletonID, let wearer = scene.wearer(following: rig) else { throw AutomationError("\(a.op): 'skeletonID' must name the armature of a character.") }
        guard scene.objects[id] == nil else { throw AutomationError("\(a.op): 'id' is taken.") }
        guard let place = Ruffle.Place(rawValue: a.place ?? "waist") else { throw AutomationError("\(a.op): 'place' must be one of \(Ruffle.Place.allCases.map(\.rawValue).joined(separator: ", ")).") }
        var ruffle = Ruffle(place), s = AutomationSettings(a.settings, context: a.op)
        ruffle.layers = try s.integer("layers", ruffle.layers, in: 1...8)
        ruffle.length = try s.number("length", ruffle.length, in: 0.3...2)
        ruffle.fullness = try s.number("fullness", ruffle.fullness, in: 1.1...4)
        ruffle.depth = try s.number("depth", ruffle.depth, in: 0...1)
        ruffle.evenness = try s.number("evenness", ruffle.evenness, in: 0...1)
        ruffle.flare = try s.number("flare", ruffle.flare, in: 0...1)
        ruffle.rise = try s.number("rise", ruffle.rise, in: 0...0.8)
        ruffle.opening = try s.number("opening", ruffle.opening, in: 0...0.7)
        ruffle.points = try s.number("points", ruffle.points, in: 0...1)
        ruffle.edge = try s.choice("edge", ruffle.edge)
        ruffle.isStitched = try s.flag("stitches", ruffle.isStitched)
        func color(_ name: String, _ old: SIMD3<Double>) throws -> SIMD3<Double> { let c = try s.color(name, SIMD4(old, 1)); return [c.x, c.y, c.z] }
        ruffle.color = try color("color", ruffle.color)
        ruffle.trim = try color("trim", ruffle.trim)
        ruffle.seed = UInt64(try s.integer("seed", Int(ruffle.seed), in: 0...1_000_000))
        try s.finish()
        do {
            let made = try scene.ruffleCommand(ruffle, on: wearer, id: id)
            return .init(output: ["id": made.id.uuidString, "triangles": made.triangles], command: made.command)
        } catch let error as PolyCoreError { throw AutomationError("\(a.op): \(error.localizedDescription)") }
    }
}
