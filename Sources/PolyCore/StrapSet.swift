import Foundation
import simd

/// Straps that go well together, as a start.
public enum StrapSet: String, Sendable, CaseIterable, Codable, Identifiable {
    case corset, shoulders, belt, thigh, cuffs, bracers, boots
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .corset: "Corset"
        case .shoulders: "Shoulder Straps"
        case .belt: "Tool Belt"
        case .thigh: "Thigh Straps"
        case .cuffs: "Cuffs"
        case .bracers: "Bracers"
        case .boots: "Laced Boots"
        }
    }

    /// Sizes suit a figure of 1.75 meters.
    public var pieces: [(name: String, strap: Strap)] {
        plainPieces.map { piece in
            var strap = piece.strap
            // Stitches on straps are too small to see from afar. Those along the bones of a corset are not.
            strap.isStitched = strap.form == .corset
            return (piece.name, strap)
        }
    }

    /// The same for a figure in these clothes. Boots with a block heel have a sole of their own, and laces end above their toe cap.
    func pieces(over worn: [Garment]) -> [(name: String, strap: Strap)] {
        guard self == .boots, let boots = worn.first(where: { $0.kind == .boots }) else { return pieces }
        return pieces.compactMap { piece in
            if boots.isHeeled && piece.strap.form == .sole { return nil }
            var strap = boots.isHeeled ? Self.shortened(piece.strap) : piece.strap
            // Short boots end partway up the shin. Keep the buckle below the
            // cuff and leave the start of the lacing fixed on the foot.
            if boots.length < 1 {
                let cuff = boots.bootHeight
                if strap.form == .lacing {
                    let span = cuff * 0.76 - strap.route.height
                    strap.eyelets = max(2, Int((Double(strap.eyelets) * span / strap.route.span).rounded()))
                    strap.route.span = span
                } else if strap.form == .strap {
                    strap.route.height = cuff * (strap.route.height > 0.5 ? 0.84 : 0.32)
                    strap.width *= min(1, boots.length / 0.52)
                }
            }
            return (piece.name, strap)
        }
    }

    /// Laces that begin at the tip of the toe, as the ready set has them, begin above the toe cap instead.
    static func shortened(_ strap: Strap) -> Strap {
        guard strap.form == .lacing, strap.route.height == bootLaces.from else { return strap }
        var strap = strap
        strap.route.height = -0.14
        strap.route.span = bootLaces.from + bootLaces.span + 0.14
        strap.eyelets = max(2, strap.eyelets - 2)
        return strap
    }

    private static let bootLaces = (from: -0.24, span: 0.84)

    private var plainPieces: [(name: String, strap: Strap)] {
        func pair(_ name: String, _ make: (Bool) -> Strap) -> [(String, Strap)] { [("Left \(name)", make(true)), ("Right \(name)", make(false))] }
        switch self {
        case .corset:
            // The bodice first, because the straps go over it. They cross only its front.
            return [("Corset", Strap.usual(.corset, .init(around: .waist, height: 0.85)))] + [0.24, 0.50, 0.76].enumerated().map { i, height in
                ("Corset Strap \(i + 1)", Strap(route: .init(around: .corset, height: height, sweep: 84), width: 0.024, thickness: 0.003, overlap: 0.055, holes: 3,
                                                fittings: [.init(.buckle, at: 0.46), .init(.loop, at: 0.62), .init(.rivet, at: 0.06, size: 0.8, count: 2, spacing: 0.88)]))
            }
        case .shoulders:
            return pair("Shoulder Strap") { left in
                Strap(route: .init(up: left ? .leftShoulder : .rightShoulder, from: 0.70, span: 0.45), width: 0.022, thickness: 0.003, overlap: 0.05, holes: 3, fittings: [.init(.buckle, at: 0.10), .init(.rivet, at: 0.02, size: 0.8)])
            }
        case .belt:
            // What hangs on it stays in front, where a hanging arm does not reach it. StrapArmTests measures that.
            return [("Belt", Strap(route: .init(around: .hips, height: 0.92, tilt: 12, turn: 63), width: 0.050, thickness: 0.005, overlap: 0.20, holes: 5,
                                   fittings: [.init(.buckle), .init(.loop, at: 0.065), .init(.rivet, at: 0.30, count: 4, spacing: 0.1),
                                              .init(.tail, at: 0.06, size: 0.68), .init(.pouch, at: 0.832, size: 0.9), .init(.vial, at: 0.911), .init(.key, at: 0.932), .init(.watch, at: 0.954)]))]
        case .thigh:
            return [0.42, 0.58].enumerated().map { i, height in
                ("Thigh Strap \(i + 1)", Strap(route: .init(around: .leftThigh, height: height, tilt: 4, turn: 25), width: 0.026, thickness: 0.003, overlap: 0.07, holes: 3,
                                                fittings: [.init(.buckle), .init(.loop, at: 0.08)] + (i == 1 ? [.init(.pouch, at: 0.19, size: 1.1)] : [])))
            }
        case .cuffs:
            return pair("Cuff") { left in
                Strap(route: .init(around: left ? .leftForearm : .rightForearm, height: 0.20), width: 0.055, thickness: 0.004, overlap: 0.03, holes: 1, fittings: [.init(.buckle, size: 0.55), .init(.rivet, at: 0.25, size: 0.6, count: 5, spacing: 0.125)])
            }
        case .bracers:
            // The wide leather first, because the straps go over it.
            return pair("Bracer") { left in
                Strap(route: .init(around: left ? .leftForearm : .rightForearm, height: 0.30, turn: 180), width: 0.095, thickness: 0.003, overlap: 0, holes: 0, fittings: [])
            } + [("Lower", 0.18), ("Upper", 0.42)].flatMap { name, height in
                pair("\(name) Bracer Strap") { left in
                    Strap(route: .init(around: left ? .leftForearm : .rightForearm, height: height), width: 0.020, thickness: 0.003, overlap: 0.04, holes: 2, fittings: [.init(.buckle), .init(.loop, at: 0.13)])
                }
            }
        case .boots:
            // The lacing comes before the straps, because they go over it.
            return pair("Boot Sole") { left in Strap.usual(.sole, .init(around: left ? .leftFoot : .rightFoot)) } + pair("Boot Lacing") { left in
                Strap(.lacing, route: .init(up: left ? .leftShin : .rightShin, from: Self.bootLaces.from, span: Self.bootLaces.span), width: 0.042, thickness: 0.0045, eyelets: 12, thread: [0.16, 0.075, 0.035])
            } + pair("Boot Strap") { left in
                Strap(route: .init(around: left ? .leftShin : .rightShin, height: 0.66, turn: left ? 28 : -28), width: 0.030, thickness: 0.004, overlap: 0.07, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.09)])
            } + pair("Ankle Strap") { left in
                Strap(route: .init(around: left ? .leftShin : .rightShin, height: 0.20, turn: left ? 28 : -28), width: 0.028, thickness: 0.004, overlap: 0.06, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.10)])
            }
        }
    }
}

public extension Strap {
    /// Usual sizes for a form.
    static func usual(_ form: Form, _ route: Route) -> Strap {
        switch form {
        case .strap: Strap(route: route)
        case .lacing: Strap(.lacing, route: route, width: 0.045, thickness: 0.006)
        case .corset: Strap(.corset, route: route, width: 0.185, thickness: 0.004, panels: 14, fittings: [], leather: [0.088, 0.005, 0.011])
        case .sole: Strap(.sole, route: route, width: 0.035, thickness: 0.006, fittings: [], leather: [0.030, 0.016, 0.012])
        }
    }

    /// The same strap for a larger or smaller figure.
    func scaled(by size: Double) -> Strap {
        var strap = self
        strap.width *= size
        strap.thickness *= size
        strap.overlap *= size
        return strap
    }
}

public extension DocumentSnapshot {
    /// Puts a ready set on a figure, in sizes that suit it, in one undo step.
    func strapSetCommand(_ set: StrapSet, on wearer: ObjectID) throws -> (command: DocumentCommand, objects: [ObjectID], triangles: Int) {
        let ground = StrapGround(), surface = try strapSurface(of: wearer, ground: ground), size = min(8, max(0.1, surface.body.height / surface.meter / 1.75)), title = objects[wearer]?.name ?? ""
        var scene = self, commands = [DocumentCommand](), made = [ObjectID](), triangles = 0
        for piece in set.pieces(over: wardrobe(on: wearer)) {
            let one = try scene.strapCommand(piece.strap.scaled(by: size), on: wearer, name: "\(title) \(piece.name)", ground: ground)
            scene = try DocumentReducer.apply(command: one.command, to: scene, selection: .init()).get().snapshot
            commands.append(one.command)
            made.append(one.objectID)
            triangles += one.triangles
        }
        return (.batch(commands: commands, label: "Add \(set.title)"), made, triangles)
    }
}
