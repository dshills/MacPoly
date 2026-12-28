import Foundation

/// One setting of a node, described once for validation, the interface and automation.
public struct GeometryNodeParameter: Sendable, Hashable, Identifiable {
    public enum Reference: String, Sendable, Hashable { case object, curve, collection }

    public let key: String
    public let label: String
    public let value: NodeValue
    public let range: ClosedRange<Double>?
    public let choices: [Choice]
    public let reference: Reference?
    public let help: String
    public var id: String { key }

    public struct Choice: Sendable, Hashable {
        public let value: String
        public let label: String
    }

    init(_ key: String, _ label: String, _ value: NodeValue, _ range: ClosedRange<Double>? = nil,
         choices: [Choice] = [], reference: Reference? = nil, help: String = "") {
        self.key = key
        self.label = label
        self.value = value
        self.range = range
        self.choices = choices
        self.reference = reference
        self.help = help
    }
}

/// Where a node belongs in the Add Node menu.
public enum GeometryNodeCategory: String, CaseIterable, Sendable, Identifiable {
    case shapes = "Shapes"
    case curves = "Curves"
    case scene = "From the Scene"
    case edit = "Edit Geometry"
    case select = "Choose Parts"
    case points = "Points and Instances"
    case utility = "Combine and Switch"

    public var id: String { rawValue }
}

public extension GeometryNodeKind {
    /// Added with the curve, scene and field nodes. Older readers cannot open them.
    var needsSceneGraph: Bool {
        switch self {
        case .curveLine, .curveCircle, .objectCurve, .resampleCurve, .trimCurve, .setCurveRadius, .curveToPoints,
             .curveToMesh, .meshEdgesToCurve, .objectInfo, .collectionInfo, .setPosition, .deleteGeometry,
             .separateGeometry, .switchGeometry, .translateInstances, .rotateInstances, .scaleInstances,
             .boundingBox, .convexHull, .triangulate, .flipFaces, .shadeSmooth, .storeValue, .storeOnPoints, .storeOnCurve: true
        default: false
        }
    }

    var title: String {
        switch self {
        case .groupInput: "Group Input"
        case .groupOutput: "Group Output"
        case .primitiveCube: "Cube"
        case .primitiveSphere: "Sphere"
        case .primitiveCone: "Cone"
        case .primitiveCylinder: "Cylinder"
        case .primitiveGrid: "Grid"
        case .primitiveTorus: "Torus"
        case .curveSpline: "Spiral Tube"
        case .transform: "Transform"
        case .setPositionNoise: "Noise Displace"
        case .extrudeMesh: "Extrude"
        case .mergeByDistance: "Merge by Distance"
        case .hairStrands: "Hair Strands"
        case .distributePointsOnFaces: "Distribute Points on Faces"
        case .instanceOnPoints: "Instance on Points"
        case .realizeInstances: "Realize Instances"
        case .joinGeometry: "Join Geometry"
        case .booleanOp: "Boolean"
        case .subdivide: "Subdivide"
        case .setMaterial: "Set Material"
        case .curveLine: "Curve Line"
        case .curveCircle: "Curve Circle"
        case .objectCurve: "Object Curve"
        case .resampleCurve: "Resample Curve"
        case .trimCurve: "Trim Curve"
        case .setCurveRadius: "Set Curve Radius"
        case .curveToPoints: "Curve to Points"
        case .curveToMesh: "Curve to Mesh"
        case .meshEdgesToCurve: "Mesh Edges to Curve"
        case .objectInfo: "Object Info"
        case .collectionInfo: "Collection Info"
        case .setPosition: "Set Position"
        case .deleteGeometry: "Delete Geometry"
        case .separateGeometry: "Separate Geometry"
        case .switchGeometry: "Switch"
        case .translateInstances: "Translate Instances"
        case .rotateInstances: "Rotate Instances"
        case .scaleInstances: "Scale Instances"
        case .boundingBox: "Bounding Box"
        case .convexHull: "Convex Hull"
        case .triangulate: "Triangulate"
        case .flipFaces: "Flip Faces"
        case .shadeSmooth: "Shade Smooth"
        case .storeValue: "Store Value"
        case .storeOnPoints: "Store Value on Points"
        case .storeOnCurve: "Store Value on Curve"
        case .group: "Group"
        }
    }

    /// Nil for the fixed input and output of a graph.
    var category: GeometryNodeCategory? {
        switch self {
        case .groupInput, .groupOutput, .group: nil
        case .primitiveCube, .primitiveSphere, .primitiveCone, .primitiveCylinder, .primitiveGrid, .primitiveTorus: .shapes
        case .curveSpline, .curveLine, .curveCircle, .objectCurve, .resampleCurve, .trimCurve, .setCurveRadius,
             .curveToPoints, .curveToMesh, .meshEdgesToCurve, .storeOnCurve: .curves
        case .objectInfo, .collectionInfo: .scene
        case .transform, .setPositionNoise, .setPosition, .extrudeMesh, .mergeByDistance, .subdivide, .hairStrands,
             .triangulate, .flipFaces, .shadeSmooth, .setMaterial, .boundingBox, .convexHull, .storeValue: .edit
        case .deleteGeometry, .separateGeometry: .select
        case .distributePointsOnFaces, .instanceOnPoints, .realizeInstances, .translateInstances, .rotateInstances,
             .scaleInstances, .storeOnPoints: .points
        case .joinGeometry, .booleanOp, .switchGeometry: .utility
        }
    }

    /// One plain sentence for tooltips, search and automation.
    var summary: String {
        switch self {
        case .groupInput: "This object's own mesh."
        case .groupOutput: "The result shown on the object."
        case .primitiveCube: "Make a cube with one size or a box with separate X, Y and Z dimensions."
        case .primitiveSphere, .primitiveCone, .primitiveCylinder, .primitiveGrid, .primitiveTorus:
            "Makes a new \(title.lowercased())."
        case .curveSpline: "Makes a tube along a spiral."
        case .transform: "Moves, turns and scales everything that comes in."
        case .setPositionNoise: "Pushes the surface in and out with noise."
        case .extrudeMesh: "Pulls faces out. Fields choose the faces and how far."
        case .mergeByDistance: "Joins points that nearly touch."
        case .hairStrands: "Grows strands from the surface."
        case .distributePointsOnFaces: "Scatters points over a surface."
        case .instanceOnPoints: "Place copies with individual rotation, scale axes and color on selected points."
        case .realizeInstances: "Choose which copies become editable mesh. Other copies keep sharing their source."
        case .joinGeometry: "Puts two results together."
        case .booleanOp: "Adds, cuts or intersects two solids."
        case .subdivide: "Splits and smooths faces."
        case .setMaterial: "Chooses a material slot for every face."
        case .curveLine: "Makes a straight curve between two points."
        case .curveCircle: "Makes a round closed curve."
        case .objectCurve: "Brings in a curve object. Leave the object empty to use this object's own curve."
        case .resampleCurve: "Make a polyline using the evaluated vertices or evenly spaced samples."
        case .trimCurve: "Keeps the part of a curve between two places."
        case .setCurveRadius: "Sets the thickness of a curve in meters."
        case .curveToPoints: "Place copies along a curve or directly on its evaluated vertices."
        case .curveToMesh: "Sweeps a round tube or a profile curve along a curve."
        case .meshEdgesToCurve: "Turns connected edges into curves."
        case .objectInfo: "Brings in another object's finished geometry."
        case .collectionInfo: "Brings in every object in a collection."
        case .setPosition: "Moves points to a new position, by an offset or both."
        case .deleteGeometry: "Removes the selected parts."
        case .separateGeometry: "Splits geometry into the selected parts and the rest."
        case .switchGeometry: "Chooses between two results."
        case .translateInstances: "Move copies along their own axes or the object’s axes."
        case .rotateInstances: "Turn each copy around a local or shared pivot."
        case .scaleInstances: "Scale copies along individual axes around a local or shared pivot."
        case .boundingBox: "Makes the smallest box around the geometry."
        case .convexHull: "Wraps the geometry in a tight shape without hollows."
        case .triangulate: "Splits every face into triangles."
        case .flipFaces: "Turns the selected faces around."
        case .shadeSmooth: "Shades the selected faces smooth or flat."
        case .storeValue: "Gives points, faces or copies a named value that later nodes can read."
        case .storeOnPoints: "Gives scattered points a named value. Copies placed on them keep it."
        case .storeOnCurve: "Gives places along a curve a named value. A tube or points made from the curve keep it."
        case .group: "Several nodes as one, with settings of their own."
        }
    }

    /// The field results this node reads, with their types. Empty means the node takes no fields.
    var fieldOutputs: [String: GeometryFieldType] {
        switch self {
        case .distributePointsOnFaces: ["selection": .bool, "density": .float, "scale": .float, "color": .color]
        case .instanceOnPoints: ["selection": .bool, "scale": .float, "color": .color, "rotation": .vec3, "axes": .vec3]
        case .setPosition: ["selection": .bool, "position": .vec3, "offset": .vec3]
        case .extrudeMesh: ["selection": .bool, "distance": .float]
        case .deleteGeometry, .separateGeometry, .meshEdgesToCurve, .flipFaces, .shadeSmooth: ["selection": .bool]
        case .setCurveRadius: ["selection": .bool, "radius": .float]
        case .storeValue, .storeOnPoints, .storeOnCurve: ["selection": .bool, "value": .float]
        case .realizeInstances: ["selection": .bool, "depth": .int]
        case .translateInstances: ["selection": .bool, "translation": .vec3, "local": .bool]
        case .rotateInstances: ["selection": .bool, "rotation": .vec3, "pivot": .vec3, "local": .bool]
        case .scaleInstances: ["selection": .bool, "scale": .float, "axes": .vec3, "pivot": .vec3, "local": .bool]
        default: [:]
        }
    }

    private static func space(_ what: String) -> GeometryNodeParameter {
        .init("space", "Space", .string("relative"), choices: [
            .init(value: "relative", label: "Where It Is in the Scene"), .init(value: "original", label: "Its Own Space")
        ], help: "Choose whether \(what) stays where it is in the scene or uses its own coordinates.")
    }

    private static func domain(_ choices: [GeometryNodeParameter.Choice]) -> GeometryNodeParameter {
        .init("domain", "Select", .string("face"), choices: choices, help: "What the selection field chooses.")
    }

    /// Every setting of a node added with scene graphs, and the numeric
    /// settings of older nodes that can be offered as an input.
    var parameterList: [GeometryNodeParameter] {
        typealias P = GeometryNodeParameter
        let far = -1e6...1e6, size = 1e-5...1e6
        switch self {
        case .groupInput, .groupOutput, .boundingBox, .convexHull, .triangulate, .flipFaces, .joinGeometry: return []
        case .primitiveCube: return [P("size", "Size", .float(2), size, help: "Use one number or [x, y, z]. An exposed input keeps its original type.")]
        case .primitiveSphere: return [P("radius", "Radius", .float(1), size), P("segments", "Segments", .int(24), 3...256),
                                       P("rings", "Rings", .int(12), 3...128)]
        case .primitiveCone, .primitiveCylinder:
            return [P("radius", "Radius", .float(1), size), P("height", "Height", .float(2), size),
                    P("segments", "Segments", .int(24), 3...256)]
        case .primitiveGrid: return [P("width", "Width", .float(4), 0.05...1e6), P("depth", "Depth", .float(4), 0.05...1e6),
                                     P("segX", "Columns", .int(8), 1...64), P("segZ", "Rows", .int(8), 1...64)]
        case .primitiveTorus: return [P("majorRadius", "Major Radius", .float(1), 0.05...1e6),
                                      P("minorRadius", "Minor Radius", .float(0.25), 0.01...1e6),
                                      P("majorSegments", "Major Segments", .int(24), 6...64),
                                      P("minorSegments", "Minor Segments", .int(12), 4...32)]
        case .curveSpline: return [P("radius", "Radius", .float(1.2), 0.1...1e6), P("turns", "Turns", .float(2), 0.5...6),
                                   P("height", "Height", .float(2.2), far), P("bevelRadius", "Tube Radius", .float(0.08), 0.01...1e6),
                                   P("samples", "Samples", .int(20), 8...48)]
        case .transform: return [P("translation", "Move", .vec3(.zero), far), P("rotationDegrees", "Turn", .vec3(.zero), far),
                                 P("scale", "Scale", .vec3(SIMD3(1, 1, 1)), far)]
        case .setPositionNoise: return [P("seed", "Seed", .int(42)), P("scale", "Scale", .float(1.5), far),
                                        P("amplitude", "Amplitude", .float(0.25), far), P("detail", "Detail", .int(3), 1...8)]
        case .extrudeMesh: return [P("distance", "Distance", .float(0.2), far),
                                   P("individual", "Each Face Alone", .bool(false),
                                     help: "Pull each face out by itself. A distance field always does this.")]
        case .mergeByDistance: return [P("distance", "Distance", .float(0.01), 1e-6...1e6)]
        case .hairStrands: return [P("count", "Count", .int(160), 8...1000), P("length", "Length", .float(0.35), 0.05...1e6),
                                   P("rootRadius", "Root Radius", .float(0.025), 0.005...1e6), P("curl", "Curl", .float(0.14), far)]
        case .distributePointsOnFaces:
            return [P("count", "Count", .int(24), 0...1_000_000), P("seed", "Seed", .int(421)),
                    P("distanceMin", "Minimum Distance", .float(0), 0...1e6), P("minScale", "Minimum Scale", .float(0.85), 1e-4...1e6),
                    P("maxScale", "Maximum Scale", .float(1.15), 1e-4...1e6)]
        case .instanceOnPoints:
            return [P("minScale", "Minimum Scale", .float(1), 1e-4...1e6), P("maxScale", "Maximum Scale", .float(1), 1e-4...1e6),
                    P("seed", "Seed", .int(17)), P("alignNormal", "Follow Point Direction", .bool(true))]
        case .realizeInstances: return [P("start", "First Copy", .int(0), 0...1_000_000), P("count", "Copies", .int(1), 0...1_000_000),
                                        P("depth", "Levels", .int(1), 0...16384)]
        case .booleanOp:
            return [P("operation", "Operation", .string("union"), choices: [
                .init(value: "union", label: "Union"), .init(value: "difference", label: "Difference"),
                .init(value: "intersection", label: "Intersection")])]
        case .subdivide: return [P("levels", "Levels", .int(1), 0...6), P("preserveBoundaries", "Keep Borders", .bool(true))]
        case .setMaterial: return [P("materialSlot", "Material Slot", .int(0), 0...255)]

        case .curveLine: return [P("start", "Start", .vec3(.zero), far), P("end", "End", .vec3(SIMD3(0, 0, 2)), far),
                                 P("radius", "Thickness", .float(0.05), size)]
        case .curveCircle:
            return [P("radius", "Circle Radius", .float(1), size), P("thickness", "Thickness", .float(0.05), size),
                    P("plane", "Lies", .string("flat"), choices: [
                        .init(value: "flat", label: "Flat on the Ground"), .init(value: "upright", label: "Upright")],
                      help: "Use Upright for a profile curve.")]
        case .objectCurve: return [P("object", "Curve", .string(""), reference: .curve), Self.space("the curve")]
        case .resampleCurve:
            return [P("mode", "Space By", .string("count"), choices: [
                        .init(value: "count", label: "Count"), .init(value: "length", label: "Length"),
                        .init(value: "blenderLength", label: "Blender Length"), .init(value: "evaluated", label: "Evaluated")],
                      help: "Evaluated keeps each vertex at display resolution. Blender Length counts whole intervals and adds one point, even on loops."),
                    P("count", "Points", .int(16), 2...4096), P("length", "Length", .float(0.25), 1e-4...1e6, help: "Length rounds to the nearest fit. Blender Length uses the evaluated segments and rounds down.")]
        case .trimCurve:
            return [P("mode", "Measure", .string("factor"), choices: [
                        .init(value: "factor", label: "Part of the Whole"), .init(value: "length", label: "Meters")]),
                    P("start", "Start", .float(0), 0...1e6), P("end", "End", .float(1), 0...1e6)]
        case .setCurveRadius: return [P("radius", "Thickness", .float(0.05), size)]
        case .curveToPoints:
            return [P("mode", "Space By", .string("count"), choices: [
                        .init(value: "count", label: "Count"), .init(value: "length", label: "Length"),
                        .init(value: "blenderLength", label: "Blender Length"), .init(value: "evaluated", label: "Evaluated")],
                      help: "Evaluated keeps each vertex at display resolution. Blender Length counts whole intervals and adds one point, even on loops."),
                    P("count", "Points", .int(16), 1...1_000_000), P("length", "Length", .float(0.5), 1e-4...1e6, help: "Length rounds to the nearest fit. Blender Length uses the evaluated segments and rounds down."),
                    P("upright", "Keep Upright", .bool(true),
                      help: "Copies stand straight up and face along the curve. Turn this off to lean with the curve.")]
        case .curveToMesh:
            return [P("sides", "Tube Sides", .int(12), 3...128, help: "Used when no profile curve is connected."),
                    P("capEnds", "Close Ends", .bool(true)),
                    P("scaleProfile", "Scale Profile by Thickness", .bool(false),
                      help: "Multiply the profile curve by the thickness of the curve it follows."),
                    P("smooth", "Smooth Shading", .bool(true)), P("materialSlot", "Material Slot", .int(0), 0...255)]
        case .meshEdgesToCurve: return [P("radius", "Thickness", .float(0.05), size)]
        case .objectInfo:
            return [P("object", "Object", .string(""), reference: .object), Self.space("the object"),
                    P("asInstance", "Shared Copy", .bool(true),
                      help: "Share the object's mesh, which saves memory. Turn this off to edit the geometry here.")]
        case .collectionInfo:
            return [P("collection", "Collection", .string(""), reference: .collection), Self.space("the collection"),
                    P("asInstance", "Shared Copies", .bool(true),
                      help: "Share the objects' meshes, which saves memory. Turn this off to edit the geometry here.")]
        case .setPosition: return [P("offset", "Offset", .vec3(.zero), far, help: "Used when no offset field is set.")]
        case .deleteGeometry, .separateGeometry:
            return [Self.domain([.init(value: "face", label: "Faces"), .init(value: "edge", label: "Edges"),
                                 .init(value: "vertex", label: "Points"), .init(value: "instance", label: "Copies")])]
        case .switchGeometry: return [P("switch", "Use Second Input", .bool(false))]
        case .translateInstances:
            return [P("translation", "Move", .vec3(.zero), far),
                    P("local", "Local Space", .bool(true), help: "Use each copy’s rotation and scale. Turn off for the host object’s axes.")]
        case .rotateInstances:
            return [P("rotation", "Turn", .vec3(.zero), far),
                    P("pivot", "Pivot", .vec3(.zero), far, help: "The point that stays still as the copy turns."),
                    P("local", "Local Space", .bool(true), help: "Use each copy’s axes and pivot. Turn off for the host object's space.")]
        case .scaleInstances:
            return [P("scale", "Scale", .vec3(SIMD3(1, 1, 1)), far),
                    P("pivot", "Pivot", .vec3(.zero), far, help: "The point that stays still as the copy changes size."),
                    P("local", "Local Space", .bool(true), help: "Use each copy’s axes and pivot. Turn off for the host object's space.")]
        case .shadeSmooth: return [P("smooth", "Smooth", .bool(true))]
        case .storeValue: return GeometryStoredValue.settings
        case .storeOnPoints, .storeOnCurve: return GeometryStoredValue.settings.filter { $0.key == "name" || $0.key == "value" }
        case .group: return []
        }
    }

    func parameter(_ key: String) -> GeometryNodeParameter? { parameterList.first { $0.key == key } }
}

extension GeometryNode {
    /// New nodes reject what they would otherwise ignore.
    func validateSettings() throws {
        guard kind.needsSceneGraph else { return }
        let known = Dictionary(uniqueKeysWithValues: kind.parameterList.map { ($0.key, $0) })
        for (key, value) in parameters.sorted(by: { $0.key < $1.key }) {
            guard let setting = known[key] else {
                throw PolyCoreError.invalidOperation("“\(name)” has no setting named “\(key)”. Use \(known.keys.sorted().joined(separator: ", ")).")
            }
            try setting.check(value, on: name)
        }
        if kind.storesValue { try GeometryStoredValue.check(self) }
    }

    /// The stored value, or the default when a key is missing.
    public func setting(_ key: String) -> NodeValue {
        parameters[key] ?? kind.parameter(key)?.value ?? .string("")
    }
}

extension GeometryNodeParameter {
    func check(_ value: NodeValue, on name: String) throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation("\(label) on “\(name)” \(text)") }
        switch (self.value, value) {
        case (.float, .float), (.float, .int), (.int, .int):
            if let range, !range.contains(value.floatValue!) {
                throw fail("must be from \(range.lowerBound.formatted()) to \(range.upperBound.formatted()).")
            }
        case (.vec3, .vec3(let v)):
            if let range, !range.contains(v.min()) || !range.contains(v.max()) {
                throw fail("must be from \(range.lowerBound.formatted()) to \(range.upperBound.formatted()) on each axis.")
            }
        case (.bool, .bool), (.color, .color): break
        case (.string, .string(let text)):
            if reference != nil {
                guard text.isEmpty || UUID(uuidString: text) != nil else { throw fail("must name an item by its ID.") }
            } else if !choices.isEmpty, !choices.contains(where: { $0.value == text }) {
                throw fail("must be one of \(choices.map(\.value).joined(separator: ", ")).")
            }
        default: throw fail("has the wrong kind of value.")
        }
    }
}
