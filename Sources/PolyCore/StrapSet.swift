import Foundation
import simd

/// Straps that go well together, as a start.
public enum StrapSet: String, Sendable, CaseIterable, Codable, Identifiable {
    case corset, belt, thigh, cuffs, boots
    public var id: String { rawValue }
    public var title: String {
        switch self {
        case .corset: "Corset Straps"
        case .belt: "Tool Belt"
        case .thigh: "Thigh Straps"
        case .cuffs: "Cuffs"
        case .boots: "Laced Boots"
        }
    }

    /// Sizes suit a figure of 1.75 meters.
    public var pieces: [(name: String, strap: Strap)] {
        func pair(_ name: String, _ make: (Bool) -> Strap) -> [(String, Strap)] { [("Left \(name)", make(true)), ("Right \(name)", make(false))] }
        switch self {
        case .corset:
            return [0.24, 0.55, 0.86].enumerated().map { i, height in
                ("Corset Strap \(i + 1)", Strap(route: .init(around: .waist, height: height), width: 0.026, thickness: 0.003, overlap: 0.075, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.045)]))
            }
        case .belt:
            return [("Belt", Strap(route: .init(around: .hips, height: 0.74, tilt: -7), width: 0.042, thickness: 0.0045, overlap: 0.20, holes: 6,
                                   fittings: [.init(.buckle, size: 1.1), .init(.loop, at: 0.055), .init(.rivet, at: 0.30, count: 4, spacing: 0.1),
                                              .init(.pouch, at: 0.78), .init(.vial, at: 0.865), .init(.key, at: 0.90), .init(.watch, at: 0.94)]))]
        case .thigh:
            return [0.62, 0.78].enumerated().map { i, height in
                ("Thigh Strap \(i + 1)", Strap(route: .init(around: .leftThigh, height: height, tilt: 4, turn: 25), width: 0.026, thickness: 0.003, overlap: 0.07, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.08)]))
            }
        case .cuffs:
            return pair("Cuff") { left in
                Strap(route: .init(around: left ? .leftForearm : .rightForearm, height: 0.20), width: 0.055, thickness: 0.004, overlap: 0.03, holes: 1, fittings: [.init(.buckle, size: 0.55), .init(.rivet, at: 0.25, size: 0.6, count: 5, spacing: 0.125)])
            }
        case .boots:
            // The lacing comes first, because the straps go over it.
            return pair("Boot Lacing") { left in
                Strap(.lacing, route: .init(up: left ? .leftShin : .rightShin, from: 0.10, span: 0.52), width: 0.045, thickness: 0.006, eyelets: 7)
            } + pair("Boot Strap") { left in
                Strap(route: .init(around: left ? .leftShin : .rightShin, height: 0.50, turn: left ? 70 : -70), width: 0.030, thickness: 0.004, overlap: 0.07, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.09)])
            } + pair("Ankle Strap") { left in
                Strap(route: .init(around: left ? .leftShin : .rightShin, height: 0.20, turn: left ? 70 : -70), width: 0.028, thickness: 0.004, overlap: 0.06, holes: 3, fittings: [.init(.buckle), .init(.loop, at: 0.10)])
            }
        }
    }
}

public extension Strap {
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
        let surface = try strapSurface(of: wearer), size = min(8, max(0.1, surface.body.height / surface.meter / 1.75)), title = objects[wearer]?.name ?? ""
        var scene = self, commands = [DocumentCommand](), made = [ObjectID](), triangles = 0
        for piece in set.pieces {
            let one = try scene.strapCommand(piece.strap.scaled(by: size), on: wearer, name: "\(title) \(piece.name)")
            scene = try DocumentReducer.apply(command: one.command, to: scene, selection: .init()).get().snapshot
            commands.append(one.command)
            made.append(one.objectID)
            triangles += one.triangles
        }
        return (.batch(commands: commands, label: "Add \(set.title)"), made, triangles)
    }
}
