import PolyCore

extension MCPToolRegistry {
    /// The `curve` and `curveArray` kinds of `modifier_add`. `kind` is lowercased.
    func curveModifier(_ kind: String, args: [String: JSONValue], host: SceneObject,
                       in snapshot: DocumentSnapshot) throws -> ModifierKind {
        let (target, _, _) = try resolveMeshObject(try requireString("targetObject", in: args), in: snapshot)
        guard target.id != host.id, snapshot.curveSource(for: target.id) != nil else {
            throw MCPToolError(code: "INVALID_TARGET", message: "'\(target.name)' is not another editable curve.",
                               suggestedAction: "Name a curve object, or add one with object_add_curve_sweep.")
        }
        func invalid(_ name: String, _ choices: [String]) -> MCPToolError {
            MCPToolError(code: "INVALID_ARGUMENT", message: "'\(name)' must be one of \(choices.joined(separator: ", ")).")
        }
        func number(_ name: String, _ standard: Double) throws -> Double {
            guard let value = args[name] else { return standard }
            guard let result = value.doubleValue else {
                throw MCPToolError(code: "INVALID_ARGUMENT", message: "'\(name)' must be a number.")
            }
            return result
        }
        guard let axis = Axis3D(rawValue: args["axis"]?.stringValue ?? "x") else { throw invalid("axis", ["x", "y", "z"]) }
        let offset = try number("curveOffset", 0), roll = try number("rollDegrees", 0)
        if kind == "curve" {
            return .surface(.curve(.init(target: target.id, axis: axis, offset: offset, rollDegrees: roll,
                                         stretch: args["stretch"]?.boolValue ?? false)))
        }
        guard let spacing = CurveArraySettings.Spacing(rawValue: args["spacing"]?.stringValue ?? "count") else {
            throw invalid("spacing", CurveArraySettings.Spacing.allCases.map(\.rawValue))
        }
        return .surface(.curveArray(.init(target: target.id, axis: axis, spacing: spacing, count: args["count"]?.intValue ?? 8,
                                          distance: try number("distance", 1), gap: try number("gap", 0),
                                          offset: offset, rollDegrees: roll)))
    }
}
