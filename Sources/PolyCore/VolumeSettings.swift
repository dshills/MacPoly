import Foundation
import simd

// The settings of smoke, fire and fog by name. `scene_volume` and the script commands both read them here, so they accept and refuse the same.

/// Named values from an agent or a script. Reading one that has the wrong type throws; one that is not there gives nil.
public protocol VolumeSettingsSource {
    func has(_ key: String) -> Bool
    /// True when the value is there and empty, which clears a frame limit.
    func isNull(_ key: String) -> Bool
    func number(_ key: String) throws -> Double?
    func whole(_ key: String) throws -> Int?
    func flag(_ key: String) throws -> Bool?
    func vector(_ key: String) throws -> SIMD3<Double>?
    func texts(_ key: String) throws -> [String]?
    func choice<T: RawRepresentable & CaseIterable>(_ key: String, _ type: T.Type) throws -> T? where T.RawValue == String
}

public struct VolumeRefusal: LocalizedError, Sendable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

extension VolumeSettingsSource {
    public func sides(_ key: String) throws -> Set<GasSettings.Side>? {
        try texts(key).map { names in
            Set(try names.map { name in
                guard let side = GasSettings.Side(rawValue: name) else {
                    throw VolumeRefusal("'\(name.prefix(64))' is not a side. Use left, right, bottom, top, back or front.")
                }
                return side
            })
        }
    }
}

extension SceneVolume {
    private static let gasOnly = ["emitters", "obstacles", "detail", "cells", "startFrame", "endFrame", "buoyancy", "weight", "swirl", "turbulence", "fade",
                                  "cooling", "burn", "openSides"]
    private static let fogOnly = ["falloff", "height", "edge", "noise", "noiseSize", "drift"]

    /// This volume with the settings that are named, all but its emitters and obstacles. The project checks the values when they arrive.
    public func applying(_ s: some VolumeSettingsSource) throws -> SceneVolume {
        var v = self
        v.size = try s.vector("size") ?? v.size
        v.look.density = try s.number("density") ?? v.look.density
        v.look.color = try s.vector("color") ?? v.look.color
        v.look.anisotropy = try s.number("anisotropy") ?? v.look.anisotropy
        v.look.glow = try s.number("glow") ?? v.look.glow
        v.look.temperature = try s.number("temperature") ?? v.look.temperature
        if let detail = try s.number("flameDetail") {
            guard v.kind == .fire else { throw VolumeRefusal("Only fire has 'flameDetail'.") }
            v.look.flameDetail = detail
        }
        if let light = try s.number("firelight") {
            guard v.kind == .fire else { throw VolumeRefusal("Only fire has 'firelight'.") }
            v.look.firelight = light
        }
        if let stray = (v.kind == .fog ? Self.gasOnly : Self.fogOnly).first(where: s.has) {
            throw VolumeRefusal(v.kind == .fog ? "Fog has no '\(stray)'. Use smoke or fire." : "Only fog has '\(stray)'.")
        }
        let seed = try s.whole("seed").map { value -> UInt32 in
            guard let seed = UInt32(exactly: value) else { throw VolumeRefusal("Give 'seed' as a whole number from 0 to 4294967295.") }
            return seed
        }
        if var fog = v.fog {
            fog.falloff = try s.choice("falloff", FogShape.Falloff.self) ?? fog.falloff
            fog.height = try s.number("height") ?? fog.height
            fog.edge = try s.number("edge") ?? fog.edge
            fog.noise = try s.number("noise") ?? fog.noise
            fog.noiseSize = try s.number("noiseSize") ?? fog.noiseSize
            fog.drift = try s.vector("drift") ?? fog.drift
            fog.seed = seed ?? fog.seed
            v.fog = fog
        }
        guard var gas = v.simulation else { return v }
        if let detail = try s.choice("detail", VolumeDetail.self) {
            guard !s.has("cells") else { throw VolumeRefusal("Give 'detail' or 'cells', not both.") }
            gas.cells = detail.cells(for: v.size)
        } else if let cells = try s.whole("cells") {
            gas.cells = cells
        } else if s.has("size") {
            gas.cells = min(gas.cells, VolumeDetail.largestCells(for: v.size))
        }
        gas.startFrame = try s.whole("startFrame") ?? gas.startFrame
        gas.endFrame = try s.whole("endFrame") ?? gas.endFrame
        // Whole numbers near the limits of Int would overflow the frame count before the document can refuse them.
        guard (-1_000_000...1_000_000).contains(gas.startFrame), (-2_000_000...2_000_000).contains(gas.endFrame) else {
            throw VolumeRefusal("Choose from 1 to 2,000 frames.")
        }
        gas.buoyancy = try s.number("buoyancy") ?? gas.buoyancy
        gas.weight = try s.number("weight") ?? gas.weight
        gas.swirl = try s.number("swirl") ?? gas.swirl
        gas.turbulence = try s.number("turbulence") ?? gas.turbulence
        gas.fade = try s.number("fade") ?? gas.fade
        gas.cooling = try s.number("cooling") ?? gas.cooling
        gas.burn = try s.number("burn") ?? gas.burn
        gas.seed = seed ?? gas.seed
        gas.openSides = try s.sides("openSides") ?? gas.openSides
        v.simulation = gas
        return v
    }

    /// The steps that turn a volume into `next`. `keeping` names sides of the box that stay where they are.
    public static func edit(_ id: ObjectID, to next: SceneVolume, keeping: Set<GasSettings.Side>?, hasSize: Bool, position: SIMD3<Double>? = nil,
                            in snapshot: DocumentSnapshot) throws -> DocumentCommand {
        guard let object = snapshot.objects[id] else { throw PolyCoreError.objectNotFound(id) }
        var commands = [DocumentCommand.setVolume(objectID: id, next)]
        if let keeping {
            guard hasSize, position == nil else { throw VolumeRefusal("'keep' needs a new 'size' and goes without 'position'.") }
            guard Set(keeping.map(\.axis)).count == keeping.count else { throw VolumeRefusal("'keep' names two sides across from each other. Keep one of them.") }
            guard !VolumeResize.keepsMiddle(id, in: snapshot) else {
                throw VolumeRefusal("An animation, a constraint or a locked child holds the middle of ‘\(object.name)’ in place. Leave out 'keep'.")
            }
            let moved = VolumeResize.transforms(id, to: next.size, keeping: keeping, in: snapshot)
            if !moved.isEmpty { commands.append(.transformObjects(transforms: moved, label: "Edit Volume")) }
        }
        if let position {
            var transform = object.transform
            transform.translation = position
            commands.append(.transformObjects(transforms: [id: transform], label: "Edit Volume"))
        }
        return .batch(commands: commands, label: "Edit Volume")
    }

    /// A new object with this volume. By default its box stands on the ground.
    public func object(id: ObjectID = ObjectID(), name: String, at position: SIMD3<Double>? = nil, in snapshot: DocumentSnapshot) -> SceneObject {
        SceneObject(id: id, name: name, collectionID: snapshot.rootCollectionID, transform: Transform(translation: position ?? [0, size.y / 2, 0]), kind: .empty,
                    volume: self)
    }
}

extension GasEmitter {
    public func applying(_ s: some VolumeSettingsSource) throws -> GasEmitter {
        var e = self
        e.isEnabled = try s.flag("enabled") ?? e.isEnabled
        e.smoke = try s.number("smoke") ?? e.smoke
        e.heat = try s.number("heat") ?? e.heat
        e.fuel = try s.number("fuel") ?? e.fuel
        e.speed = try s.number("speed") ?? e.speed
        e.inheritsMotion = try s.number("inheritsMotion") ?? e.inheritsMotion
        e.startFrame = s.isNull("startFrame") ? nil : try s.whole("startFrame") ?? e.startFrame
        e.endFrame = s.isNull("endFrame") ? nil : try s.whole("endFrame") ?? e.endFrame
        return e
    }
}
