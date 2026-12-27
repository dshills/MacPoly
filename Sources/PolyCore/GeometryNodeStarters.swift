import Foundation
import simd

/// A ready field program for one node, small enough to read and change.
public struct GeometryFieldStarter: Sendable, Identifiable {
    public let title: String
    public let program: GeometryFieldProgram
    public var id: String { title }
}

public extension GeometryNodeKind {
    /// Field programs that make sense on this node. The first is used when a node needs one to work.
    var fieldStarters: [GeometryFieldStarter] {
        typealias N = GeometryFieldNode
        typealias S = GeometryFieldSocket
        func make(_ title: String, _ sockets: [S], _ nodes: [N], _ outputs: [String: String]) -> GeometryFieldStarter {
            .init(title: title, program: .init(sockets: sockets, nodes: sockets.map { N($0.id, .input, key: $0.id) } + nodes, outputs: outputs))
        }
        let above = make("Above a Height", [S(id: "height", name: "Height", value: .float(0))], [
            N("place", .position), N("up", .y, inputs: ["vector": "place"]),
            N("above", .greaterThan, inputs: ["a": "up", "b": "height"])
        ], ["selection": "above"])
        let share = make("Random Share", [S(id: "share", name: "Share", value: .float(0.5)), S(id: "seed", name: "Seed", value: .int(1))], [
            N("chance", .random, inputs: ["seed": "seed"]),
            N("chosen", .lessThan, inputs: ["a": "chance", "b": "share"])
        ], ["selection": "chosen"])
        let seeded = S(id: "seed", name: "Seed", value: .int(1))
        func alternateSpace() -> GeometryFieldStarter {
            make("Alternate Local Space", [S(id: "step", name: "Local Every", value: .int(2))], [
                N("index", .index), N("one", .constant, value: .int(1)),
                N("period", .maximum, inputs: ["a": "one", "b": "step"]),
                N("remainder", .modulo, inputs: ["a": "index", "b": "period"]),
                N("local", .lessThan, inputs: ["a": "remainder", "b": "one"])
            ], ["local": "local"])
        }
        switch self {
        case .deleteGeometry, .separateGeometry, .meshEdgesToCurve, .flipFaces, .shadeSmooth: return [above, share]
        case .setPosition:
            return [make("Waves", [
                S(id: "size", name: "Waves per Meter", value: .float(1)), S(id: "amount", name: "Height", value: .float(0.1)),
                S(id: "turn", name: "Full Turn", value: .float(2 * .pi)), S(id: "zero", name: "Zero", value: .float(0))
            ], [
                N("place", .position), N("across", .x, inputs: ["vector": "place"]),
                N("cycles", .multiply, inputs: ["a": "across", "b": "size"]), N("angle", .multiply, inputs: ["a": "cycles", "b": "turn"]),
                N("wave", .sine, inputs: ["value": "angle"]), N("lift", .multiply, inputs: ["a": "wave", "b": "amount"]),
                N("offset", .combine, inputs: ["x": "zero", "y": "lift", "z": "zero"])
            ], ["offset": "offset"]), make("Noise along the Surface", [
                S(id: "scale", name: "Scale", value: .float(2)), S(id: "amount", name: "Amount", value: .float(0.1)), seeded
            ], [
                N("place", .position), N("bumps", .noise, inputs: ["vector": "place", "scale": "scale", "seed": "seed"]),
                N("height", .multiply, inputs: ["a": "bumps", "b": "amount"]), N("out", .normal),
                N("offset", .scaleVector, inputs: ["vector": "out", "scale": "height"])
            ], ["offset": "offset"])]
        case .extrudeMesh:
            return [make("Random Heights", [S(id: "low", name: "Shortest", value: .float(0.05)), S(id: "high", name: "Tallest", value: .float(0.4)), seeded,
                                            S(id: "zero", name: "Zero", value: .float(0)), S(id: "one", name: "One", value: .float(1))], [
                N("chance", .random, inputs: ["seed": "seed"]),
                N("height", .mapRange, inputs: ["value": "chance", "fromLow": "zero", "fromHigh": "one", "toLow": "low", "toHigh": "high"])
            ], ["distance": "height"]), above, share]
        case .setCurveRadius:
            return [make("Taper", [S(id: "start", name: "At the Start", value: .float(0.1)), S(id: "end", name: "At the End", value: .float(0.01)),
                                   S(id: "zero", name: "Zero", value: .float(0)), S(id: "one", name: "One", value: .float(1))], [
                N("along", .curveParameter),
                N("radius", .mapRange, inputs: ["value": "along", "fromLow": "zero", "fromHigh": "one", "toLow": "start", "toHigh": "end"], key: "smooth")
            ], ["radius": "radius"])]
        case .realizeInstances:
            return [make("Every Nth Copy", [
                S(id: "step", name: "Every", value: .int(2))
            ], [
                N("index", .index), N("one", .constant, value: .int(1)),
                N("stride", .maximum, inputs: ["a": "one", "b": "step"]),
                N("remainder", .modulo, inputs: ["a": "index", "b": "stride"]),
                N("take", .lessThan, inputs: ["a": "remainder", "b": "one"])
            ], ["selection": "take"]), share, above, make("Alternating Depth", [
                S(id: "base", name: "First Depth", value: .int(1)),
                S(id: "second", name: "Second Depth", value: .int(2))
            ], [
                N("index", .index), N("two", .constant, value: .int(2)),
                N("one", .constant, value: .int(1)),
                N("odd", .modulo, inputs: ["a": "index", "b": "two"]),
                N("initial", .lessThan, inputs: ["a": "odd", "b": "one"]),
                N("levels", .select, inputs: ["condition": "initial", "a": "base", "b": "second"])
            ], ["depth": "levels"])]
        case .rotateInstances:
            return [make("Random Turn", [S(id: "most", name: "Most Degrees", value: .float(360)), S(id: "zero", name: "Zero", value: .float(0)), seeded], [
                N("chance", .random, inputs: ["seed": "seed"]), N("turn", .multiply, inputs: ["a": "chance", "b": "most"]),
                N("rotation", .combine, inputs: ["x": "zero", "y": "turn", "z": "zero"])
            ], ["rotation": "rotation"]), share, make("Fan at the Base", [
                S(id: "pivot", name: "Hinge", value: .vec3([0, -0.5, 0])),
                S(id: "angle", name: "Degrees per Copy", value: .float(5))
            ], [
                N("index", .index), N("zero", .constant, value: .float(0)),
                N("sweep", .multiply, inputs: ["a": "index", "b": "angle"]),
                N("fan", .combine, inputs: ["x": "zero", "y": "zero", "z": "sweep"])
            ], ["rotation": "fan", "pivot": "pivot"]), alternateSpace()]
        case .scaleInstances:
            return [make("Random Size", [S(id: "low", name: "Smallest", value: .float(0.6)), S(id: "high", name: "Largest", value: .float(1.4)), seeded,
                                         S(id: "zero", name: "Zero", value: .float(0)), S(id: "one", name: "One", value: .float(1))], [
                N("chance", .random, inputs: ["seed": "seed"]),
                N("size", .mapRange, inputs: ["value": "chance", "fromLow": "zero", "fromHigh": "one", "toLow": "low", "toHigh": "high"])
            ], ["scale": "size"]), share, make("Stepped Heights", [
                S(id: "pivot", name: "Base", value: .vec3([0, -0.5, 0])),
                S(id: "steps", name: "Steps", value: .int(8)),
                S(id: "rise", name: "Growth per Step", value: .float(0.5))
            ], [
                N("index", .index), N("one", .constant, value: .float(1)),
                N("period", .maximum, inputs: ["a": "steps", "b": "one"]),
                N("step", .modulo, inputs: ["a": "index", "b": "period"]),
                N("extra", .multiply, inputs: ["a": "step", "b": "rise"]),
                N("height", .add, inputs: ["a": "extra", "b": "one"]),
                N("axes", .combine, inputs: ["x": "one", "y": "height", "z": "one"])
            ], ["axes": "axes", "pivot": "pivot"]), alternateSpace()]
        case .translateInstances:
            return [make("Random Lift", [S(id: "most", name: "Highest", value: .float(0.5)), S(id: "zero", name: "Zero", value: .float(0)), seeded], [
                N("chance", .random, inputs: ["seed": "seed"]), N("lift", .multiply, inputs: ["a": "chance", "b": "most"]),
                N("translation", .combine, inputs: ["x": "zero", "y": "lift", "z": "zero"])
            ], ["translation": "translation"]), alternateSpace(), share,
                .init(title: "Radial Array", program: .radialPlacement())]
        case .instanceOnPoints:
            return [Self.keepClear(of: nil), above, share, make("Twisting Blades", [
                S(id: "angle", name: "Degrees per Point", value: .float(15)),
                S(id: "axes", name: "Scale XYZ", value: .vec3([0.35, 2, 0.6]))
            ], [
                N("index", .index), N("zero", .constant, value: .float(0)),
                N("twist", .multiply, inputs: ["a": "index", "b": "angle"]),
                N("turn", .combine, inputs: ["x": "twist", "y": "zero", "z": "zero"])
            ], ["rotation": "turn", "axes": "axes"]), make("Swaying Reeds", [
                S(id: "lean", name: "Lean in Degrees", value: .float(18)),
                S(id: "height", name: "Height", value: .float(2)),
                S(id: "width", name: "Width", value: .float(0.25)), seeded
            ], [
                N("random", .random, inputs: ["seed": "seed"]), N("zero", .constant, value: .float(0)),
                N("half", .constant, value: .float(0.5)), N("two", .constant, value: .float(2)),
                N("center", .subtract, inputs: ["a": "random", "b": "half"]),
                N("span", .multiply, inputs: ["a": "center", "b": "two"]),
                N("angle", .multiply, inputs: ["a": "span", "b": "lean"]),
                N("rise", .add, inputs: ["a": "half", "b": "random"]),
                N("length", .multiply, inputs: ["a": "height", "b": "rise"]),
                N("turn", .combine, inputs: ["x": "zero", "y": "zero", "z": "angle"]),
                N("size", .combine, inputs: ["x": "width", "y": "length", "z": "width"])
            ], ["rotation": "turn", "axes": "size"]), .init(title: "Grow Along Curve", program: .growingAlongCurve())]
        case .distributePointsOnFaces: return [.init(title: "Seeded Scatter", program: .scatter())]
        default: return []
        }
    }

    /// Choose the points that keep a distance from another object's surface.
    static func keepClear(of object: ObjectID?, distance: Double = 0.3) -> GeometryFieldStarter {
        .init(title: "Avoid an Object", program: .init(sockets: [
            .init(id: "clearance", name: "Clearance", value: .float(distance))
        ], nodes: [
            .init("clearance", .input, key: "clearance"), .init("place", .position),
            .init("gap", .nearestDistance, inputs: ["vector": "place"], key: object?.uuidString),
            .init("clear", .greaterThan, inputs: ["a": "gap", "b": "clearance"])
        ], outputs: ["selection": "clear"]))
    }
}

public extension GeometryFieldProgram {
    /// A moving front measured in fractions of the path. Each point keeps its
    /// own age so baking and seeking can reuse the existing field checkpoints.
    static func growingAlongCurve() -> Self {
        let advance = GeometryFieldGroup(id: "advance", name: "Advance Growth", sockets: [
            .init(id: "state", name: "Prior Age", value: .float(0)),
            .init(id: "step", name: "Step", value: .int(0)),
            .init(id: "speed", name: "Speed", value: .float(0.025))
        ], nodes: [
            .init("state", .input, key: "state"), .init("speed", .input, key: "speed"),
            .init("next", .add, inputs: ["a": "state", "b": "speed"])
        ], output: "next")
        return .init(sockets: [
            .init(id: "speed", name: "Path Fraction per Frame", value: .float(0.025)),
            .init(id: "fade", name: "Growth Distance", value: .float(0.15))
        ], nodes: [
            .init("zero", .constant, value: .float(0)), .init("one", .constant, value: .float(1)),
            .init("speed", .input, key: "speed"), .init("fade", .input, key: "fade"),
            .init("along", .curveParameter),
            .init("start", .subtract, inputs: ["a": "zero", "b": "along"]),
            .init("age", .simulationZone, inputs: ["initial": "start", "speed": "speed"], key: "advance"),
            .init("grown", .mapRange, inputs: ["value": "age", "fromLow": "zero", "fromHigh": "fade",
                                              "toLow": "zero", "toHigh": "one"], key: "smooth"),
            // Roundoff at the front can leave a positive scale too small for a placement.
            // Keep the smooth field intact and include the exact transform minimum.
            .init("minimumScale", .constant, value: .float(Transform.minScaleMagnitude)),
            .init("tooSmall", .lessThan, inputs: ["a": "grown", "b": "minimumScale"]),
            .init("visible", .not, inputs: ["value": "tooSmall"])
        ], groups: [advance], outputs: ["scale": "grown", "selection": "visible"])
    }
}

public extension GeometryNode {
    /// What the node's fields run on. Nil when they run on a curve, which has no table of its own.
    var fieldDomain: GeometryFieldDomain? {
        switch kind {
        case .distributePointsOnFaces, .extrudeMesh, .flipFaces, .shadeSmooth: .face
        case .setPosition: .vertex
        case .meshEdgesToCurve: .edge
        case .storeValue: setting("on").stringValue.flatMap(GeometryFieldDomain.init(rawValue:)) ?? .face
        case .deleteGeometry, .separateGeometry: setting("domain").stringValue.flatMap(GeometryFieldDomain.init(rawValue:)) ?? .face
        case .instanceOnPoints, .realizeInstances, .translateInstances, .rotateInstances, .scaleInstances: .instance
        case .storeOnPoints: .point
        default: nil
        }
    }

    /// A node as the editor and automation add it. It works at once where that is possible.
    static func fresh(_ kind: GeometryNodeKind, at position: SIMD2<Double> = .zero) -> GeometryNode {
        var node = GeometryNode(name: kind.title, kind: kind, canvasPosition: position)
        guard kind.needsSceneGraph else { return node }
        node.parameters = Dictionary(uniqueKeysWithValues: kind.parameterList.map { ($0.key, $0.value) })
        if kind == .deleteGeometry || kind == .separateGeometry { node.fields = kind.fieldStarters[0].program }
        return node
    }
}

/// A complete graph that shows how the curve, scene and field nodes work together.
public enum GeometryStarter: String, CaseIterable, Sendable, Identifiable {
    case vine, fence, scatterAvoiding, building, radial

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .vine: "Cable or Vine"
        case .fence: "Fence along a Curve"
        case .scatterAvoiding: "Scatter around an Object"
        case .building: "Building"
        case .radial: "Radial Array"
        }
    }

    public var summary: String {
        switch self {
        case .vine: "Runs a tube along a curve, with leaves you can turn off for a plain cable."
        case .fence: "Sets posts and two rails along a curve."
        case .scatterAvoiding: "Scatters stones on this object and keeps clear of another one."
        case .radial: "Repeats this shape in a ring. Add growth for a spiral or rise for stairs."
        case .building: "Makes a house with floors, a front door, balconies and lit windows. Every window can be different."
        }
    }

    /// Without a curve, the graph starts from a straight line that can be swapped for Object Curve.
    public enum Path: Sendable, Hashable {
        case own, object(ObjectID), line
    }

    /// `avoiding` is used only by the scatter, which needs it before it can run.
    public func graph(path: Path = .own, avoiding: ObjectID? = nil) -> GeometryNodeGraph {
        var build = Builder()
        func source() -> NodeID {
            switch path {
            case .line: build.add("Path", .curveLine, 0, 0, ["start": .vec3(SIMD3(-2, 0, 0)), "end": .vec3(SIMD3(2, 0, 0))])
            case .own: build.add("Path", .objectCurve, 0, 0)
            case .object(let id): build.add("Path", .objectCurve, 0, 0, ["object": .string(id.uuidString)])
            }
        }
        switch self {
        case .building: return GeometryBuildingStarter.graph()
        case .radial:
            let shape = build.add("Shape", .groupInput, 1, 1)
            let axis = build.add("Axis", .curveLine, 0, 0, ["start": .vec3(.zero), "end": .vec3(SIMD3(0, 1, 0))])
            let places = build.add("Copies", .curveToPoints, 1, 0, ["mode": .string("count"), "count": .int(16)])
            let turn = build.add("Face Outward", .instanceOnPoints, 2, 0,
                                 ["alignNormal": .bool(false), "minScale": .float(0.32), "maxScale": .float(0.32)],
                                 .radialPlacement(turning: true))
            let ring = build.add("Spiral", .translateInstances, 3, 0, ["local": .bool(false)], .radialPlacement())
            build.link(axis, "Curve", places, "Curve")
            build.link(places, "Points", turn, "Points")
            build.link(shape, "Geometry", turn, "Instance")
            build.link(turn, "Geometry", ring, "Geometry")
            build.finish(ring, column: 4)
            build.offer("count", "Copies", .int(16), 1...4096,
                        [.init(places, key: "count"), .init(turn, .field, key: "count"), .init(ring, .field, key: "count")])
            build.offer("radius", "Radius", .float(2.5), 0...100, [.init(ring, .field, key: "radius")])
            build.offer("sweep", "Sweep Degrees", .float(360), -36000...36000,
                        [.init(turn, .field, key: "sweep"), .init(ring, .field, key: "sweep")])
            build.offer("start", "Start Degrees", .float(0), -360...360,
                        [.init(turn, .field, key: "start"), .init(ring, .field, key: "start")])
            build.offer("spread", "Growth per Copy", .float(0), -1...1, [.init(ring, .field, key: "spread")])
            build.offer("rise", "Rise per Copy", .float(0), -1...1, [.init(ring, .field, key: "rise")])
            build.offer("size", "Copy Scale", .float(0.32), 0.001...10, [.init(turn, key: "minScale"), .init(turn, key: "maxScale")])
            build.offer("facing", "Face Outward", .bool(true), nil, [.init(turn, .field, key: "facing")])
        case .vine:
            let path = source()
            let even = build.add("Even Points", .resampleCurve, 1, 0, ["mode": .string("length"), "length": .float(0.1)])
            let thick = build.add("Taper", .setCurveRadius, 2, 0, [:], .init(sockets: [
                .init(id: "thickness", name: "Thickness", value: .float(0.04)), .init(id: "taper", name: "Taper", value: .float(0.5)),
                .init(id: "zero", name: "Zero", value: .float(0)), .init(id: "one", name: "One", value: .float(1))
            ], nodes: [
                .init("thickness", .input, key: "thickness"), .init("taper", .input, key: "taper"), .init("zero", .input, key: "zero"),
                .init("one", .input, key: "one"), .init("along", .curveParameter), .init("left", .subtract, inputs: ["a": "one", "b": "taper"]),
                .init("fade", .mapRange, inputs: ["value": "along", "fromLow": "zero", "fromHigh": "one", "toLow": "one", "toHigh": "left"], key: "smooth"),
                .init("radius", .multiply, inputs: ["a": "thickness", "b": "fade"])
            ], outputs: ["radius": "radius"]))
            let tube = build.add("Stem", .curveToMesh, 3, 0, ["sides": .int(10)])
            let spots = build.add("Leaf Places", .curveToPoints, 1, 1, ["mode": .string("length"), "length": .float(0.2), "upright": .bool(false)])
            let ball = build.add("Leaf Shape", .primitiveSphere, 0, 2, ["radius": .float(1), "segments": .int(8), "rings": .int(6)])
            let leaf = build.add("Flatten", .transform, 1, 2, ["translation": .vec3(SIMD3(0, 0.95, 0)), "scale": .vec3(SIMD3(0.42, 1, 0.08))])
            let place = build.add("Leaves", .instanceOnPoints, 2, 1, ["seed": .int(3), "minScale": .float(0.08), "maxScale": .float(0.14), "alignNormal": .bool(true)])
            let turn = build.add("Turn Leaves", .rotateInstances, 3, 1, ["local": .bool(true)], .init(sockets: [
                .init(id: "seed", name: "Seed", value: .int(5)), .init(id: "circle", name: "Around", value: .float(360)),
                .init(id: "spiral", name: "Spiral Step", value: .float(0)),
                .init(id: "lean", name: "Lean", value: .float(55)), .init(id: "zero", name: "Zero", value: .float(0))
            ], nodes: [
                .init("seed", .input, key: "seed"), .init("circle", .input, key: "circle"), .init("lean", .input, key: "lean"),
                .init("zero", .input, key: "zero"), .init("chance", .random, inputs: ["seed": "seed"]),
                .init("randomAngle", .multiply, inputs: ["a": "chance", "b": "circle"]),
                .init("step", .input, key: "spiral"), .init("number", .index),
                .init("angle", .multiply, inputs: ["a": "number", "b": "step"]),
                .init("ordered", .greaterThan, inputs: ["a": "step", "b": "zero"]),
                .init("around", .select, inputs: ["condition": "ordered", "a": "angle", "b": "randomAngle"]),
                .init("rotation", .combine, inputs: ["x": "lean", "y": "around", "z": "zero"])
            ], outputs: ["rotation": "rotation"]))
            let both = build.add("Stem and Leaves", .joinGeometry, 4, 1)
            let choice = build.add("Leaves On", .switchGeometry, 5, 0, ["switch": .bool(true)])
            build.link(path, "Curve", even, "Curve")
            build.link(even, "Curve", thick, "Curve")
            build.link(thick, "Curve", tube, "Curve")
            build.link(path, "Curve", spots, "Curve")
            build.link(ball, "Geometry", leaf, "Geometry")
            build.link(spots, "Points", place, "Points")
            build.link(leaf, "Geometry", place, "Instance")
            build.link(place, "Geometry", turn, "Geometry")
            build.link(tube, "Geometry", both, "GeometryA")
            build.link(turn, "Geometry", both, "GeometryB")
            build.link(tube, "Geometry", choice, "GeometryA")
            build.link(both, "Geometry", choice, "GeometryB")
            build.finish(choice, column: 6)
            build.offer("thickness", "Thickness", .float(0.04), 0.002...1, [.init(thick, .field, key: "thickness")])
            build.offer("taper", "Taper", .float(0.5), 0...0.95, [.init(thick, .field, key: "taper")])
            build.offer("leaves", "Leaves", .bool(true), nil, [.init(choice, key: "switch")])
            build.offer("leaf-spacing", "Leaf Spacing", .float(0.2), 0.02...5, [.init(spots, key: "length")])
            build.offer("leaf-spiral", "Spiral Step (°)", .float(0), 0...360, [.init(turn, .field, key: "spiral")])
            build.offer("leaf-lean", "Leaf Lean", .float(55), 0...90, [.init(turn, .field, key: "lean")])
            build.offer("seed", "Seed", .int(5), 0...9999, [.init(turn, .field, key: "seed"), .init(place, key: "seed")])

        case .fence:
            let path = source()
            // Every part reads the same height, so one input raises the whole fence.
            func raise(_ share: Double) -> GeometryFieldProgram {
                .init(sockets: [
                    .init(id: "height", name: "Height", value: .float(1)), .init(id: "share", name: "Part of the Height", value: .float(share)),
                    .init(id: "zero", name: "Zero", value: .float(0))
                ], nodes: [
                    .init("height", .input, key: "height"), .init("share", .input, key: "share"), .init("zero", .input, key: "zero"),
                    .init("lift", .multiply, inputs: ["a": "height", "b": "share"]),
                    .init("offset", .combine, inputs: ["x": "zero", "y": "lift", "z": "zero"])
                ], outputs: ["offset": "offset"])
            }
            let spots = build.add("Post Places", .curveToPoints, 1, 1, ["mode": .string("length"), "length": .float(0.8), "upright": .bool(true)])
            let block = build.add("Post Shape", .primitiveCylinder, 0, 2, ["radius": .float(0.05), "height": .float(1), "segments": .int(10)])
            let post = build.add("Post Height", .setPosition, 1, 2, [:], .init(sockets: [
                .init(id: "height", name: "Height", value: .float(1)), .init(id: "half", name: "Half", value: .float(0.5))
            ], nodes: [
                .init("height", .input, key: "height"), .init("half", .input, key: "half"), .init("place", .position),
                .init("x", .x, inputs: ["vector": "place"]), .init("y", .y, inputs: ["vector": "place"]), .init("z", .z, inputs: ["vector": "place"]),
                .init("up", .add, inputs: ["a": "y", "b": "half"]), .init("tall", .multiply, inputs: ["a": "up", "b": "height"]),
                .init("position", .combine, inputs: ["x": "x", "y": "tall", "z": "z"])
            ], outputs: ["position": "position"]))
            let posts = build.add("Posts", .instanceOnPoints, 2, 1, ["minScale": .float(1), "maxScale": .float(1), "alignNormal": .bool(true)])
            let thin = build.add("Rail Thickness", .setCurveRadius, 1, 0, ["radius": .float(0.03)])
            let rail = build.add("Rail", .curveToMesh, 2, 0, ["sides": .int(8)])
            let top = build.add("Top Rail", .setPosition, 3, 0, [:], raise(0.9))
            let low = build.add("Lower Rail", .setPosition, 3, 1, [:], raise(0.45))
            let rails = build.add("Both Rails", .joinGeometry, 4, 0)
            let all = build.add("Fence", .joinGeometry, 5, 0)
            build.link(path, "Curve", thin, "Curve")
            build.link(thin, "Curve", rail, "Curve")
            build.link(rail, "Geometry", top, "Geometry")
            build.link(rail, "Geometry", low, "Geometry")
            build.link(top, "Geometry", rails, "GeometryA")
            build.link(low, "Geometry", rails, "GeometryB")
            build.link(path, "Curve", spots, "Curve")
            build.link(block, "Geometry", post, "Geometry")
            build.link(spots, "Points", posts, "Points")
            build.link(post, "Geometry", posts, "Instance")
            build.link(rails, "Geometry", all, "GeometryA")
            build.link(posts, "Geometry", all, "GeometryB")
            build.finish(all, column: 6)
            build.offer("height", "Height", .float(1), 0.05...20, [
                .init(post, .field, key: "height"), .init(top, .field, key: "height"), .init(low, .field, key: "height")])
            build.offer("spacing", "Post Spacing", .float(0.8), 0.05...50, [.init(spots, key: "length")])
            build.offer("post", "Post Thickness", .float(0.05), 0.005...2, [.init(block, key: "radius")])
            build.offer("rail", "Rail Thickness", .float(0.03), 0.002...2, [.init(thin, key: "radius")])

        case .scatterAvoiding:
            let ground = build.add("Surface", .groupInput, 0, 0)
            let spots = build.add("Scatter", .distributePointsOnFaces, 1, 0, ["count": .int(200), "seed": .int(12)])
            let ball = build.add("Stone Shape", .primitiveSphere, 0, 1, ["radius": .float(1), "segments": .int(8), "rings": .int(5)])
            let stone = build.add("Uneven", .setPositionNoise, 1, 1, ["seed": .int(9), "scale": .float(1.4), "amplitude": .float(0.25), "detail": .int(2)])
            let stones = build.add("Stones", .instanceOnPoints, 2, 0,
                                   ["seed": .int(12), "minScale": .float(0.03), "maxScale": .float(0.09), "alignNormal": .bool(true)],
                                   GeometryNodeKind.keepClear(of: avoiding).program)
            let all = build.add("Surface and Stones", .joinGeometry, 3, 0)
            build.link(ground, "Geometry", spots, "Geometry")
            build.link(ball, "Geometry", stone, "Geometry")
            build.link(spots, "Points", stones, "Points")
            build.link(stone, "Geometry", stones, "Instance")
            build.link(ground, "Geometry", all, "GeometryA")
            build.link(stones, "Geometry", all, "GeometryB")
            build.finish(all, column: 4)
            build.offer("avoid", "Keep Clear Of", .string(avoiding?.uuidString ?? ""), nil, [.init(stones, .lookup, key: "gap")], .object)
            build.offer("clearance", "Clearance", .float(0.3), 0...100, [.init(stones, .field, key: "clearance")])
            build.offer("count", "Stones", .int(200), 0...20_000, [.init(spots, key: "count")])
            build.offer("smallest", "Smallest", .float(0.03), 0.001...10, [.init(stones, key: "minScale")])
            build.offer("largest", "Largest", .float(0.09), 0.001...10, [.init(stones, key: "maxScale")])
            build.offer("seed", "Seed", .int(12), 0...9999, [.init(spots, key: "seed"), .init(stones, key: "seed")])
        }
        return GeometryNodeGraph(name: title, nodes: build.nodes, links: build.links, formatVersion: 2, inputs: build.inputs)
    }

    struct Builder {
        var nodes: [GeometryNode] = []
        var links: [NodeLink] = []
        var inputs: [GeometryGraphInput] = []

        mutating func add(_ name: String, _ kind: GeometryNodeKind, _ column: Double, _ row: Double,
                          _ parameters: [String: NodeValue] = [:], _ fields: GeometryFieldProgram? = nil) -> NodeID {
            // Copies take their identity from the node's ID. A fixed one gives the same result every time.
            let role = UInt8(nodes.count + 1)
            let id = NodeID(rawValue: UUID(uuid: (0x4D, 0x50, 0x53, 0x54, 0, 0, 0x40, 0, 0x80, 0, 0, 0, 0, 0, 0, role)))
            var node = GeometryNode(id: id, name: name, kind: kind, canvasPosition: SIMD2(30 + column * 262, 20 + row * 250),
                                    parameters: parameters, fields: fields)
            if kind.needsSceneGraph {
                for setting in kind.parameterList where node.parameters[setting.key] == nil {
                    // The vine turns each leaf in place. Writing even a zero pivot would
                    // opt its original rotation into the newer instance-axes format.
                    if kind == .rotateInstances && setting.key == "pivot" { continue }
                    node.parameters[setting.key] = setting.value
                }
            }
            nodes.append(node)
            return id
        }

        mutating func link(_ from: NodeID, _ output: String, _ to: NodeID, _ input: String) {
            links.append(NodeLink(fromNodeID: from, fromSocket: output, toNodeID: to, toSocket: input))
        }

        mutating func finish(_ last: NodeID, column: Double) {
            let output = add("Group Output", .groupOutput, column, 0)
            link(last, "Geometry", output, "Geometry")
        }

        mutating func offer(_ id: String, _ name: String, _ value: NodeValue, _ range: ClosedRange<Double>?,
                            _ targets: [GeometryGraphInput.Target], _ kind: GeometryGraphInput.Kind? = nil) {
            let kind = kind ?? { switch value { case .int: .int; case .bool: .bool; case .vec3: .vec3; default: .float } }()
            inputs.append(.init(id: id, name: name, kind: kind, value: value, minimum: range?.lowerBound, maximum: range?.upperBound, targets: targets))
        }
    }
}

public extension DocumentSnapshot {
    /// The graph a starter gives an object: its own curve when it is one, otherwise the
    /// first other selected curve or object, then the first one in the scene.
    func geometryStarter(_ starter: GeometryStarter, for host: ObjectID, selected: Set<ObjectID> = []) throws -> GeometryNodeGraph {
        guard objects[host]?.kind.meshData != nil else { throw PolyCoreError.invalidOperation("Select an object with geometry first.") }
        if starter == .building || starter == .radial { return starter.graph() }
        let others = objectOrder.filter { $0 != host }
        let order = others.filter(selected.contains) + others.filter { !selected.contains($0) }
        if starter == .scatterAvoiding {
            guard let other = order.first(where: { id in
                guard let data = objects[id]?.kind.meshData else { return false }
                return data.geometryGraph.map { !geometrySources(of: $0).contains(host) } ?? true && (meshes[data.meshID]?.faceCount ?? 0) > 0
            }) else {
                throw PolyCoreError.invalidOperation("Add a second object first. The stones keep clear of it.")
            }
            return starter.graph(avoiding: other)
        }
        if curveSource(for: host) != nil { return starter.graph(path: .own) }
        if let curve = order.first(where: { curveSource(for: $0) != nil }) { return starter.graph(path: .object(curve)) }
        return starter.graph(path: .line)
    }
}

private extension GeometryFieldProgram {
    /// Build the two fields from one angular convention. Count excludes a duplicate end point.
    static func radialPlacement(turning: Bool = false) -> Self {
        typealias N = GeometryFieldNode
        var sockets: [GeometryFieldSocket] = [
            .init(id: "count", name: "Copies", value: .int(16)),
            .init(id: "start", name: "Start Degrees", value: .float(0)),
            .init(id: "sweep", name: "Sweep Degrees", value: .float(360))
        ]
        var nodes = [
            N("number", .index), N("one", .constant, value: .int(1)),
            N("total", .maximum, inputs: ["a": "one", "b": "count"]),
            N("step", .divide, inputs: ["a": "sweep", "b": "total"]),
            N("offset", .multiply, inputs: ["a": "step", "b": "number"]),
            N("degrees", .add, inputs: ["a": "start", "b": "offset"])
        ]
        let outputs: [String: String]
        if turning {
            sockets.append(.init(id: "facing", name: "Face Outward", value: .bool(true)))
            nodes += [
                N("zero", .constant, value: .float(0)),
                N("angle", .select, inputs: ["condition": "facing", "a": "degrees", "b": "zero"]),
                N("turn", .combine, inputs: ["x": "zero", "y": "angle", "z": "zero"])
            ]
            outputs = ["rotation": "turn"]
        } else {
            sockets += [
                .init(id: "radius", name: "Radius", value: .float(2.5)),
                .init(id: "spread", name: "Growth per Copy", value: .float(0)),
                .init(id: "rise", name: "Rise per Copy", value: .float(0))
            ]
            nodes += [
                N("conversion", .constant, value: .float(.pi / 180)),
                N("radians", .multiply, inputs: ["a": "degrees", "b": "conversion"]),
                N("cos", .cosine, inputs: ["value": "radians"]), N("sin", .sine, inputs: ["value": "radians"]),
                N("growth", .multiply, inputs: ["a": "number", "b": "spread"]),
                N("distance", .add, inputs: ["a": "radius", "b": "growth"]),
                N("x", .multiply, inputs: ["a": "cos", "b": "distance"]),
                N("y", .multiply, inputs: ["a": "rise", "b": "number"]),
                N("depth", .multiply, inputs: ["a": "sin", "b": "distance"]),
                N("minusOne", .constant, value: .float(-1)),
                N("z", .multiply, inputs: ["a": "depth", "b": "minusOne"]),
                N("target", .combine, inputs: ["x": "x", "y": "y", "z": "z"]),
                N("current", .position), N("move", .subtractVectors, inputs: ["a": "target", "b": "current"]),
                N("world", .constant, value: .bool(false))
            ]
            outputs = ["translation": "move", "local": "world"]
        }
        return .init(sockets: sockets, nodes: sockets.map { N($0.id, .input, key: $0.id) } + nodes, outputs: outputs)
    }
}
