import Foundation
import PolyCore

/// The modifier vocabulary of the automation registry. Kinds and settings use
/// the names of the MCP `modifier_add` tool.
enum AutomationModifiers {
    static let kinds = (["array", "bevel", "boolean", "curve", "curveArray", "decimate", "displace", "mirror", "remesh", "screw", "shrinkwrap",
                        "simpleDeform", "smooth", "solidify", "subdivide", "transfer", "weightedNormal", "weld", "wireframe"] + AutomationShaping.kinds).sorted()

    private static let channels: [(String, SurfaceTransferChannels)] = [
        ("uv", .uv), ("mask", .mask), ("normal", .normal), ("materialSlot", .materialSlot)
    ]

    /// Nil settings mark a modifier that commands can list, move, enable, apply
    /// and remove but not configure.
    static func describe(_ kind: ModifierKind) -> (kind: String, settings: [String: AutomationValue]?) {
        switch kind {
        case .mirror(let axis, let weld, let tolerance, let bisect):
            return ("mirror", ["axis": .text(axis.rawValue), "weldCenter": .flag(weld), "weldTolerance": .number(tolerance),
                               "bisect": .flag(bisect)])
        case .array(let count, let offset, let rotation, let scale, let relative):
            var values: [String: AutomationValue] = ["count": .number(Double(count)), "offset": .vector(offset),
                                                     "rotationDegrees": .vector(rotation), "scale": .vector(scale)]
            if let relative { values["relativeOffset"] = .vector(relative) }
            return ("array", values)
        case .bevel(let width, let segments, let filter, let angle, let shape):
            return ("bevel", ["width": .number(width), "segments": .number(Double(segments)),
                              "filter": .text(filter.rawValue), "angleDegrees": .number(angle), "points": .flag(shape.points),
                              "profile": .number(shape.profile), "corner": .text(shape.corner.rawValue),
                              "earlierCorners": .flag(shape.earlierCorners)])
        case .solidify(let thickness, let offset, let rim):
            return ("solidify", ["thickness": .number(thickness), "offset": .number(offset), "createRim": .flag(rim)])
        case .subdivide(let levels, let viewport, let boundaries, let corners):
            var values: [String: AutomationValue] = ["levels": .number(Double(levels)),
                "preserveBoundaries": .flag(boundaries), "pinBoundaryCorners": .flag(corners)]
            if let viewport { values["viewportLevels"] = .number(Double(viewport)) }
            return ("subdivide", values)
        case .simpleDeform(let mode, let axis, let angle, let factor):
            return ("simpleDeform", ["deformMode": .text(mode.rawValue), "axis": .text(axis.rawValue),
                                     "angleDegrees": .number(angle), "factor": .number(factor)])
        case .displace(let strength, let scale, let octaves, let seed):
            return ("displace", ["strength": .number(strength), "noiseScale": .number(scale),
                                 "octaves": .number(Double(octaves)), "seed": .number(Double(seed))])
        case .boolean(let operation, let target):
            var values: [String: AutomationValue] = ["booleanOp": .text(operation.schemaName)]
            if let target { values["targetObject"] = .text(target.uuidString) }
            return ("boolean", values)
        case .remesh(let size, let resolution):
            return ("remesh", ["voxelSize": .number(size), "maxResolution": .number(Double(resolution))])
        case .decimate(let ratio, let boundaries):
            return ("decimate", ["ratio": .number(ratio), "preserveBoundaries": .flag(boundaries)])
        case .smooth(let factor, let iterations):
            return ("smooth", ["factor": .number(factor), "iterations": .number(Double(iterations))])
        case .wireframe(let thickness, let replace):
            return ("wireframe", ["thickness": .number(thickness), "replaceOriginal": .flag(replace)])
        case .screw(let angle, let steps, let offset, let axis):
            return ("screw", ["angleDegrees": .number(angle), "steps": .number(Double(steps)),
                              "screwOffset": .number(offset), "axis": .text(axis.rawValue)])
        case .surface(.weightedNormal(let s)):
            return ("weightedNormal", ["normalMode": .text(s.mode.rawValue), "normalWeight": .number(s.weight),
                                       "normalThreshold": .number(s.threshold), "keepSharp": .flag(s.keepSharp)])
        case .surface(.weld(let s)):
            return ("weld", ["weldTolerance": .number(s.distance), "connectedOnly": .flag(s.connectedOnly)])
        case .surface(.shrinkwrap(let s)):
            var values: [String: AutomationValue] = ["negativeDirection": .flag(s.negativeDirection),
                "bidirectional": .flag(s.bidirectional), "surfaceOffset": .number(s.offset),
                "maxDistance": .number(s.maxDistance), "strength": .number(s.strength),
                "axis": .text(s.projectionAxis?.rawValue ?? "none")]
            if let target = s.target { values["targetObject"] = .text(target.uuidString) }
            return ("shrinkwrap", values)
        case .surface(.transfer(let s)):
            // One command names one channel. A combined transfer stays intact.
            guard let channel = channels.first(where: { $0.1 == s.channels })?.0 else { return ("transfer", nil) }
            var values: [String: AutomationValue] = ["transferChannel": .text(channel), "maxDistance": .number(s.maxDistance)]
            if let target = s.target { values["targetObject"] = .text(target.uuidString) }
            return ("transfer", values)
        case .surface(.curve(let s)):
            var values: [String: AutomationValue] = ["axis": .text(s.axis.rawValue), "curveOffset": .number(s.offset),
                "rollDegrees": .number(s.rollDegrees), "stretch": .flag(s.stretch)]
            if let target = s.target { values["targetObject"] = .text(target.uuidString) }
            return ("curve", values)
        case .surface(.curveArray(let s)):
            var values: [String: AutomationValue] = ["axis": .text(s.axis.rawValue), "curveOffset": .number(s.offset),
                "rollDegrees": .number(s.rollDegrees), "spacing": .text(s.spacing.rawValue), "count": .number(Double(s.count)),
                "distance": .number(s.distance), "gap": .number(s.gap)]
            if let target = s.target { values["targetObject"] = .text(target.uuidString) }
            return ("curveArray", values)
        case .surface(.shape(let operation)): return AutomationShaping.describe(operation)
        case .surface(.lattice): return ("lattice", nil)
        case .hairStrands: return ("hairStrands", nil)
        case .particleEmitter: return ("particleEmitter", nil)
        }
    }

    /// The document reducer still applies its own limits to the result.
    static func make(_ name: String, settings: [String: AutomationValue], context: String,
                     target: (String) throws -> ObjectID) throws -> ModifierKind {
        var s = AutomationSettings(settings, context: "\(context) \(name.prefix(32))")
        func object() throws -> ObjectID {
            guard let text = try s.optionalText("targetObject") else {
                throw AutomationError("\(context) \(name): 'targetObject' is required.")
            }
            return try target(text)
        }
        let kind: ModifierKind
        switch name {
        case "mirror":
            kind = .mirror(axis: try s.choice("axis", .x), weldCenter: try s.flag("weldCenter", true),
                           weldTolerance: try s.number("weldTolerance", 0.001, in: 0...1e6), bisect: try s.flag("bisect", true))
        case "array":
            let relative = settings["relativeOffset"] == nil ? nil : try s.vector3("relativeOffset", .zero)
            kind = .array(count: try s.integer("count", 3, in: 1...MeshBudget.arrayCopies),
                          offset: try s.vector3("offset", relative == nil ? SIMD3(2.5, 0, 0) : .zero),
                          rotationDegrees: try s.vector3("rotationDegrees", .zero), scale: try s.vector3("scale", SIMD3(1, 1, 1)), relativeOffset: relative)
        case "bevel":
            kind = .bevel(width: try s.number("width", 0.05, in: 0...1e6), segments: try s.integer("segments", 2, in: BevelShape.segmentRange),
                          filter: try s.choice("filter", .angle), angleDegrees: try s.number("angleDegrees", 30, in: 0...180),
                          shape: BevelShape(points: try s.flag("points", false), profile: try s.number("profile", 0.5, in: 0...1),
                                            corner: try s.choice("corner", .smooth), earlierCorners: try s.flag("earlierCorners", false)))
        case "solidify":
            kind = .solidify(thickness: try s.number("thickness", 0.05), offset: try s.number("offset", 0),
                             createRim: try s.flag("createRim", true))
        case "subdivide":
            let levels = 0...MeshBudget.subdivisionLevels
            kind = .subdivide(levels: try s.integer("levels", 1, in: levels),
                              viewportLevels: try s.optionalInteger("viewportLevels", in: levels),
                              preserveBoundaries: try s.flag("preserveBoundaries", true),
                              pinBoundaryCorners: try s.flag("pinBoundaryCorners", false))
        case "simpleDeform":
            let mode: SimpleDeformMode = try s.choice("deformMode", .twist)
            kind = .simpleDeform(mode: mode, axis: try s.choice("axis", .y),
                                 angleDegrees: try s.number("angleDegrees", mode == .taper ? 0 : 90, in: -720...720),
                                 factor: try s.number("factor", mode == .taper ? -0.45 : 0, in: -0.95...4))
        case "displace":
            kind = .displace(strength: try s.number("strength", 0.12, in: -20...20),
                             scale: try s.number("noiseScale", 2.5, in: 0...1000), octaves: try s.integer("octaves", 4, in: 1...8),
                             seed: UInt32(try s.integer("seed", 421, in: 0...Int(UInt32.max))))
        case "boolean":
            guard let operation = BooleanOperation.fromSchemaName(try s.optionalText("booleanOp") ?? "difference") else {
                throw AutomationError("\(context) boolean: 'booleanOp' must be one of union, difference, intersection.")
            }
            kind = .boolean(operation: operation, targetObjectID: try object())
        case "remesh":
            kind = .remesh(voxelSize: try s.number("voxelSize", 0.08, in: 0.0001...10),
                           maxResolution: try s.integer("maxResolution", 96, in: 16...192))
        case "decimate":
            kind = .decimate(ratio: try s.number("ratio", 0.5, in: 0.02...1), preserveBoundaries: try s.flag("preserveBoundaries", true))
        case "smooth":
            kind = .smooth(factor: try s.number("factor", 0.5, in: 0...1), iterations: try s.integer("iterations", 3, in: 1...50))
        case "wireframe":
            kind = .wireframe(thickness: try s.number("thickness", 0.05, in: 0.0001...2),
                              replaceOriginal: try s.flag("replaceOriginal", true))
        case "screw":
            kind = .screw(angleDegrees: try s.number("angleDegrees", 360, in: -3600...3600),
                          steps: try s.integer("steps", 24, in: 3...128),
                          screwOffset: try s.number("screwOffset", 0, in: -100...100), axis: try s.choice("axis", .y))
        case "weightedNormal":
            kind = .surface(.weightedNormal(.init(mode: try s.choice("normalMode", .faceArea),
                weight: try s.number("normalWeight", 50, in: 1...100), threshold: try s.number("normalThreshold", 0.01, in: 0...1e6),
                keepSharp: try s.flag("keepSharp", true))))
        case "weld":
            kind = .surface(.weld(.init(distance: try s.number("weldTolerance", 0.001, in: 0...1e6),
                                        connectedOnly: try s.flag("connectedOnly", false))))
        case "shrinkwrap":
            var axis: Axis3D?
            if let text = try s.optionalText("axis"), text != "none" {
                axis = Axis3D(rawValue: text)
                guard axis != nil else { throw AutomationError("\(context) shrinkwrap: 'axis' must be one of x, y, z, none.") }
            }
            kind = .surface(.shrinkwrap(.init(target: try object(), projectionAxis: axis,
                negativeDirection: try s.flag("negativeDirection", false), bidirectional: try s.flag("bidirectional", true),
                offset: try s.number("surfaceOffset", 0), maxDistance: try s.number("maxDistance", 0, in: 0...1e9),
                strength: try s.number("strength", 1, in: 0...1))))
        case "curve":
            kind = .surface(.curve(.init(target: try object(), axis: try s.choice("axis", .x),
                offset: try s.number("curveOffset", 0, in: -1e6...1e6), rollDegrees: try s.number("rollDegrees", 0, in: -36_000...36_000),
                stretch: try s.flag("stretch", false))))
        case "curveArray":
            kind = .surface(.curveArray(.init(target: try object(), axis: try s.choice("axis", .x),
                spacing: try s.choice("spacing", .count), count: try s.integer("count", 8, in: 1...CurveArraySettings.maxCopies),
                distance: try s.number("distance", 1, in: 1e-6...1e6), gap: try s.number("gap", 0, in: -1e6...1e6),
                offset: try s.number("curveOffset", 0, in: -1e6...1e6), rollDegrees: try s.number("rollDegrees", 0, in: -36_000...36_000))))
        case "transfer":
            let text = try s.optionalText("transferChannel") ?? "uv"
            guard let channel = channels.first(where: { $0.0 == text })?.1 else {
                throw AutomationError("\(context) transfer: 'transferChannel' must be one of uv, mask, normal, materialSlot.")
            }
            kind = .surface(.transfer(.init(target: try object(), channels: channel,
                                            maxDistance: try s.number("maxDistance", 0, in: 0...1e9))))
        default:
            if let operation = try AutomationShaping.make(name, settings: &s, target: target) {
                kind = .shape(operation)
                break
            }
            throw AutomationError("\(context): unknown modifier kind '\(name.prefix(64))'. Supported: \(kinds.joined(separator: ", ")).")
        }
        try s.finish()
        return kind
    }
}
