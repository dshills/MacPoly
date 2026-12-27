import Foundation
import simd

/// Everything the editor, the evaluator, storage and automation need to know about each material node:
/// what it is for, what it connects to and which settings it has.
public enum ShaderNodeCategory: String, CaseIterable, Sendable, Hashable, Identifiable {
    case input = "Inputs"
    case texture = "Patterns and Images"
    case color = "Color"
    case bumps = "Bumps"
    case vector = "Placement"
    case numbers = "Numbers"
    case output = "Surface"

    public var id: String { rawValue }
}

public struct ShaderNodeSocket: Sendable, Hashable, Identifiable {
    public let name: String
    public let type: NodeSocketType
    public let label: String
    public var id: String { name }

    init(_ name: String, _ type: NodeSocketType, _ label: String? = nil) {
        self.name = name
        self.type = type
        self.label = label ?? name
    }
}

public struct ShaderNodeSetting: Sendable, Hashable, Identifiable {
    public struct Choice: Sendable, Hashable {
        public let value: String
        public let label: String
    }

    /// Stored in `ShaderNode.parameters`.
    public let key: String
    public let label: String
    /// Used when a node does not store the setting. Older projects rely on these, so they never change.
    public let standard: NodeValue
    public var range: ClosedRange<Double>?
    public var choices: [Choice] = []
    public var help = ""
    /// A connected input of this name replaces the setting.
    public var socket: String?
    /// Older names of the same setting, read in this order.
    public var olderKeys: [String] = []
    /// The setting only matters while another setting has one of these values.
    public var needs: (key: String, values: [String])? {
        needsKey.map { ($0, needsValues) }
    }
    private var needsKey: String?
    private var needsValues: [String] = []

    public var id: String { key }

    static func number(_ key: String, _ label: String, _ standard: Double, _ range: ClosedRange<Double>, socket: String? = nil,
                       older: [String] = [], help: String = "") -> Self {
        .init(key: key, label: label, standard: .float(standard), range: range, help: help, socket: socket, olderKeys: older)
    }

    static func whole(_ key: String, _ label: String, _ standard: Int, _ range: ClosedRange<Double>, help: String = "") -> Self {
        .init(key: key, label: label, standard: .int(standard), range: range, help: help)
    }

    static func toggle(_ key: String, _ label: String, _ standard: Bool, help: String = "") -> Self {
        .init(key: key, label: label, standard: .bool(standard), help: help)
    }

    static func color(_ key: String, _ label: String, _ standard: SIMD4<Double>, socket: String? = nil, older: [String] = []) -> Self {
        .init(key: key, label: label, standard: .color(standard), socket: socket, olderKeys: older)
    }

    static func vector(_ key: String, _ label: String, _ standard: SIMD3<Double>, socket: String? = nil, help: String = "") -> Self {
        .init(key: key, label: label, standard: .vec3(standard), help: help, socket: socket)
    }

    static func choice(_ key: String, _ label: String, _ standard: String, _ choices: [(String, String)], older: [String] = [],
                       help: String = "") -> Self {
        .init(key: key, label: label, standard: .string(standard), choices: choices.map { Choice(value: $0.0, label: $0.1) },
              help: help, olderKeys: older)
    }

    func when(_ key: String, _ values: String...) -> Self {
        var copy = self
        copy.needsKey = key
        copy.needsValues = values
        return copy
    }
}

public extension ShaderNodeKind {
    var category: ShaderNodeCategory {
        switch self {
        case .texCoord, .value, .rgb, .fresnel: .input
        case .imageTexture, .noiseTexture, .voronoiTexture, .waveTexture, .checkerTexture, .gradientTexture, .brickTexture,
             .magicTexture, .whiteNoiseTexture: .texture
        case .colorRamp, .mixColor, .colorCurves, .hueSaturation, .brightnessContrast, .gamma, .invertColor, .separateColor,
             .combineColor, .colorToValue: .color
        case .bump, .normalMap: .bumps
        case .mapping, .separateVector, .combineVector, .vectorMath: .vector
        case .math, .mapRange, .clamp: .numbers
        case .principledOutput: .output
        }
    }

    var title: String {
        switch self {
        case .principledOutput: "Surface"
        case .texCoord: "Texture Coordinates"
        case .noiseTexture: "Noise"
        case .voronoiTexture: "Voronoi Cells"
        case .checkerTexture: "Checker"
        case .waveTexture: "Wave"
        case .colorRamp: "Color Ramp"
        case .mixColor: "Mix Colors"
        case .math: "Math"
        case .fresnel: "Fresnel"
        case .value: "Number"
        case .rgb: "Color"
        case .mapping: "Mapping"
        case .imageTexture: "Image"
        case .gradientTexture: "Gradient"
        case .brickTexture: "Bricks"
        case .magicTexture: "Magic"
        case .whiteNoiseTexture: "White Noise"
        case .colorCurves: "Color Curves"
        case .hueSaturation: "Hue and Saturation"
        case .brightnessContrast: "Brightness and Contrast"
        case .gamma: "Gamma"
        case .invertColor: "Invert"
        case .separateColor: "Separate Color"
        case .combineColor: "Combine Color"
        case .colorToValue: "Color to Gray"
        case .separateVector: "Separate XYZ"
        case .combineVector: "Combine XYZ"
        case .vectorMath: "Vector Math"
        case .mapRange: "Map Range"
        case .clamp: "Clamp"
        case .bump: "Bump"
        case .normalMap: "Normal Map"
        }
    }

    /// One plain sentence for menus.
    var summary: String {
        switch self {
        case .principledOutput: "The finished surface: color, metal, roughness, bumps, glow and see-through areas."
        case .texCoord: "Where a point lies, on the UV map or on the object itself."
        case .noiseTexture: "Soft clouds, grime and natural variation."
        case .voronoiTexture: "Cells, scales, cracks, pebbles and dots."
        case .checkerTexture: "Two colors in alternating squares."
        case .waveTexture: "Bands or rings, for wood grain, marble and ripples."
        case .colorRamp: "Turns a number into colors along a gradient."
        case .mixColor: "Blends two colors, such as Multiply, Screen or Overlay."
        case .math: "One calculation on up to three numbers."
        case .fresnel: "How strongly a surface facing you reflects."
        case .value: "One number to use in several places."
        case .rgb: "One color to use in several places."
        case .mapping: "Moves, turns and stretches a pattern."
        case .imageTexture: "A picture from this project."
        case .gradientTexture: "A smooth fade in a line, a circle or a ball."
        case .brickTexture: "Rows of bricks or tiles with mortar."
        case .magicTexture: "Swirling psychedelic colors."
        case .whiteNoiseTexture: "A random number or color for every point or cell."
        case .colorCurves: "Reshapes brightness or each color channel with a curve."
        case .hueSaturation: "Shifts hue, strength of color and brightness."
        case .brightnessContrast: "Makes a color lighter, darker, stronger or flatter."
        case .gamma: "Darkens or lightens the middle tones."
        case .invertColor: "Swaps light and dark."
        case .separateColor: "Splits a color into three numbers."
        case .combineColor: "Builds a color from three numbers."
        case .colorToValue: "The brightness of a color as a number."
        case .separateVector: "Splits a position into X, Y and Z."
        case .combineVector: "Builds a position from X, Y and Z."
        case .vectorMath: "One calculation on positions or directions."
        case .mapRange: "Stretches one range of numbers onto another."
        case .clamp: "Keeps a number between two limits."
        case .bump: "Raises and lowers the surface from light and dark."
        case .normalMap: "Reads fine surface detail from a normal map image."
        }
    }

    var inputs: [ShaderNodeSocket] {
        switch self {
        case .texCoord, .value, .rgb: []
        case .fresnel: [.init("IOR", .float)]
        case .noiseTexture:
            [.init("Vector", .vec3), .init("Scale", .float), .init("Roughness", .float), .init("Distortion", .float)]
        case .voronoiTexture: [.init("Vector", .vec3), .init("Scale", .float), .init("Randomness", .float)]
        case .waveTexture: [.init("Vector", .vec3), .init("Scale", .float), .init("Distortion", .float), .init("Phase", .float)]
        case .checkerTexture:
            [.init("Vector", .vec3), .init("ColorA", .color, "Color A"), .init("ColorB", .color, "Color B"), .init("Scale", .float)]
        case .gradientTexture, .imageTexture: [.init("Vector", .vec3)]
        case .whiteNoiseTexture: [.init("Vector", .vec3), .init("Scale", .float)]
        case .magicTexture: [.init("Vector", .vec3), .init("Scale", .float), .init("Distortion", .float)]
        case .brickTexture:
            [.init("Vector", .vec3), .init("ColorA", .color, "Brick A"), .init("ColorB", .color, "Brick B"), .init("Mortar", .color),
             .init("Scale", .float)]
        case .colorRamp: [.init("Fac", .float, "Amount")]
        case .mixColor: [.init("Fac", .float, "Amount"), .init("ColorA", .color, "Color A"), .init("ColorB", .color, "Color B")]
        case .colorCurves, .invertColor: [.init("Fac", .float, "Amount"), .init("Color", .color)]
        case .hueSaturation:
            [.init("Color", .color), .init("Hue", .float), .init("Saturation", .float), .init("Value", .float, "Brightness"),
             .init("Fac", .float, "Amount")]
        case .brightnessContrast: [.init("Color", .color), .init("Brightness", .float), .init("Contrast", .float)]
        case .gamma: [.init("Color", .color), .init("Gamma", .float)]
        case .separateColor, .colorToValue: [.init("Color", .color)]
        case .combineColor: [.init("Red", .float), .init("Green", .float), .init("Blue", .float)]
        case .separateVector: [.init("Vector", .vec3)]
        case .combineVector: [.init("X", .float), .init("Y", .float), .init("Z", .float)]
        case .vectorMath: [.init("VectorA", .vec3, "A"), .init("VectorB", .vec3, "B"), .init("Scale", .float)]
        case .mapping: [.init("Vector", .vec3), .init("Location", .vec3), .init("Rotation", .vec3), .init("Scale", .vec3)]
        case .math: [.init("ValueA", .float, "A"), .init("ValueB", .float, "B"), .init("ValueC", .float, "C")]
        case .mapRange:
            [.init("Value", .float), .init("FromMin", .float, "From Min"), .init("FromMax", .float, "From Max"),
             .init("ToMin", .float, "To Min"), .init("ToMax", .float, "To Max")]
        case .clamp: [.init("Value", .float), .init("Min", .float), .init("Max", .float)]
        case .bump: [.init("Height", .float), .init("Strength", .float), .init("Normal", .vec3)]
        case .normalMap: [.init("Color", .color), .init("Strength", .float)]
        case .principledOutput:
            [.init("BaseColor", .color, "Color"), .init("Metallic", .float), .init("Roughness", .float), .init("Normal", .vec3, "Bumps"),
             .init("Emission", .color, "Glow Color"), .init("EmissionStrength", .float, "Glow Strength"), .init("Alpha", .float, "Opacity")]
        }
    }

    /// The first output is the main one.
    var outputs: [ShaderNodeSocket] {
        switch self {
        case .principledOutput: []
        case .texCoord:
            [.init("UV", .vec3), .init("Generated", .vec3, "Box (0 to 1)"), .init("Object", .vec3), .init("Normal", .vec3, "Direction")]
        case .noiseTexture, .waveTexture: [.init("Fac", .float, "Amount"), .init("Color", .color)]
        case .voronoiTexture: [.init("Distance", .float), .init("Color", .color), .init("Position", .vec3)]
        case .checkerTexture, .brickTexture, .magicTexture: [.init("Color", .color), .init("Fac", .float, "Amount")]
        case .gradientTexture: [.init("Fac", .float, "Amount"), .init("Color", .color)]
        case .whiteNoiseTexture: [.init("Value", .float), .init("Color", .color)]
        case .imageTexture, .colorRamp: [.init("Color", .color), .init("Alpha", .float, "Opacity")]
        case .rgb, .mixColor, .colorCurves, .hueSaturation, .brightnessContrast, .gamma, .invertColor, .combineColor:
            [.init("Color", .color)]
        case .separateColor: [.init("Red", .float), .init("Green", .float), .init("Blue", .float), .init("Alpha", .float, "Opacity")]
        case .colorToValue, .value, .math, .mapRange, .clamp: [.init("Value", .float)]
        case .fresnel: [.init("Fac", .float, "Amount")]
        case .separateVector: [.init("X", .float), .init("Y", .float), .init("Z", .float)]
        case .combineVector, .mapping: [.init("Vector", .vec3)]
        case .vectorMath: [.init("Vector", .vec3), .init("Value", .float)]
        case .bump, .normalMap: [.init("Normal", .vec3, "Bumps")]
        }
    }

    var settings: [ShaderNodeSetting] {
        let scale: (Double) -> ShaderNodeSetting = { .number("scale", "Scale", $0, 0...1000, socket: "Scale") }
        let amount = ShaderNodeSetting.number("fac", "Amount", 0.5, 0...1, socket: "Fac")
        let whole = ShaderNodeSetting.number("fac", "Amount", 1, 0...1, socket: "Fac")
        let input = ShaderNodeSetting.color("color", "Color", [0.8, 0.8, 0.8, 1], socket: "Color")
        switch self {
        case .texCoord: return []
        case .value: return [.number("value", "Value", 0.5, -10_000...10_000)]
        case .rgb: return [.color("color", "Color", [0.8, 0.8, 0.8, 1])]
        case .fresnel: return [.number("ior", "IOR", 1.45, 1...5, socket: "IOR", help: "Water is 1.33, glass about 1.5.")]
        case .noiseTexture:
            return [.choice("type", "Type", "fbm", [("fbm", "Clouds"), ("turbulence", "Billows"), ("ridged", "Ridges")]),
                    scale(5), .whole("detail", "Detail", 3, 1...8, help: "Layers of finer noise."),
                    .number("roughness", "Roughness", 0.5, 0...1, socket: "Roughness", help: "Strength of the finer layers."),
                    .number("lacunarity", "Fineness", 2.02, 1...4, help: "How much finer each layer is than the one before."),
                    .number("distortion", "Distortion", 0, 0...10, socket: "Distortion")]
        case .voronoiTexture:
            return [.choice("sampling", "Sampling", "native", [("native", "MacPoly"), ("blender", "Blender")],
                            help: "Blender 5.3 uses different cell centers and colors. Match 3D Voronoi at Detail 0, with Normalize off."),
                    .choice("feature", "Shows", "f1", [("f1", "Cells"), ("f2", "Second Nearest"), ("smooth", "Soft Cells"), ("edge", "Cell Borders")]),
                    .choice("metric", "Shape", "euclidean", [("euclidean", "Round"), ("manhattan", "Diamond"), ("chebychev", "Square")])
                        .when("feature", "f1", "f2", "smooth"),
                    scale(5), .number("randomness", "Randomness", 1, 0...1, socket: "Randomness"),
                    .number("smoothness", "Softness", 0.5, 0...1).when("feature", "smooth")]
        case .waveTexture:
            return [.choice("type", "Type", "bands", [("bands", "Bands"), ("rings", "Rings")]),
                    .choice("spacing", "Spacing", "native", [("native", "MacPoly"), ("blender", "Blender")],
                            help: "Blender uses the vector origin for rings and a different scale and starting phase. Set Distortion to 0 for a clean match."),
                    .choice("direction", "Direction", "diagonal", [("x", "X"), ("y", "Y"), ("z", "Z"), ("diagonal", "Diagonal")]),
                    .choice("profile", "Profile", "sine", [("sine", "Smooth"), ("saw", "Saw"), ("triangle", "Triangle")]),
                    scale(6), .number("distortion", "Distortion", 2, 0...50, socket: "Distortion"),
                    .whole("detail", "Detail", 3, 1...8), .number("phase", "Phase", 0, -100...100, socket: "Phase")]
        case .checkerTexture:
            return [.color("colorA", "Color A", [0.15, 0.16, 0.18, 1], socket: "ColorA", older: ["color1"]),
                    .color("colorB", "Color B", [0.88, 0.89, 0.91, 1], socket: "ColorB", older: ["color2"]), scale(8)]
        case .gradientTexture:
            return [.choice("type", "Type", "linear", [("linear", "Line"), ("quadratic", "Accelerating"), ("easing", "Eased"),
                                                        ("diagonal", "Diagonal"), ("radial", "Around"), ("sphere", "Ball"),
                                                        ("quadraticSphere", "Soft Ball")])]
        case .magicTexture:
            return [.whole("depth", "Depth", 2, 0...10), scale(5), .number("distortion", "Distortion", 1, 0...10, socket: "Distortion")]
        case .whiteNoiseTexture:
            return [.number("scale", "Cells", 0, 0...4096, socket: "Scale", help: "Size of the grid that shares one value. 0 gives every point its own.")]
        case .brickTexture:
            return [.color("colorA", "Brick A", [0.42, 0.13, 0.08, 1], socket: "ColorA"),
                    .color("colorB", "Brick B", [0.27, 0.08, 0.05, 1], socket: "ColorB"),
                    .color("mortar", "Mortar", [0.55, 0.52, 0.48, 1], socket: "Mortar"), scale(5),
                    .number("mortarSize", "Mortar Size", 0.02, 0...0.125), .number("mortarSmooth", "Mortar Softness", 0.1, 0...1),
                    .number("bias", "Color Balance", 0, -1...1), .number("brickWidth", "Brick Width", 0.5, 0.01...100),
                    .number("rowHeight", "Row Height", 0.25, 0.01...100), .number("offset", "Row Shift", 0.5, 0...1),
                    .whole("offsetFrequency", "Shift Every", 2, 1...99)]
        case .imageTexture:
            return [.choice("colorSpace", "Holds", "color", [("color", "Colors"), ("data", "Data")],
                            help: "Choose Data for roughness, height and normal map images."),
                    .choice("projection", "Placement", "flat", [("flat", "Flat"), ("box", "Box")],
                            help: "Box puts the picture on from all sides of the object."),
                    .number("blend", "Box Blend", 0.2, 0...1).when("projection", "box")]
        case .colorRamp:
            // Stops live in `ShaderColorRamp`.
            return [.choice("interpolation", "Blend", "linear", [("linear", "Linear"), ("ease", "Smooth"), ("constant", "Steps")]), amount]
        case .colorCurves: return [whole, input]
        case .mixColor:
            return [.choice("mode", "Mode", "mix", Self.mixModes, older: ["blendMode"]), amount,
                    .color("colorA", "Color A", [0, 0, 0, 1], socket: "ColorA", older: ["color1"]),
                    .color("colorB", "Color B", [1, 1, 1, 1], socket: "ColorB", older: ["color2"]),
                    .toggle("clamp", "Keep Between 0 and 1", false)]
        case .hueSaturation:
            return [.number("hue", "Hue", 0.5, 0...1, socket: "Hue", help: "0.5 leaves the hue as it is."),
                    .number("saturation", "Saturation", 1, 0...2, socket: "Saturation"),
                    .number("value", "Brightness", 1, 0...2, socket: "Value"), whole, input]
        case .brightnessContrast:
            return [.number("brightness", "Brightness", 0, -1...1, socket: "Brightness"),
                    .number("contrast", "Contrast", 0, -1...1, socket: "Contrast"), input]
        case .gamma: return [.number("gamma", "Gamma", 1, 0.001...10, socket: "Gamma"), input]
        case .invertColor: return [whole, input]
        case .separateColor: return [.choice("mode", "Mode", "rgb", [("rgb", "Red, Green, Blue"), ("hsv", "Hue, Saturation, Value")]), input]
        case .combineColor:
            return [.choice("mode", "Mode", "rgb", [("rgb", "Red, Green, Blue"), ("hsv", "Hue, Saturation, Value")]),
                    .number("red", "Red", 0, 0...1, socket: "Red"), .number("green", "Green", 0, 0...1, socket: "Green"),
                    .number("blue", "Blue", 0, 0...1, socket: "Blue")]
        case .colorToValue: return [input]
        case .separateVector: return [.vector("vector", "Vector", .zero, socket: "Vector")]
        case .combineVector:
            return [.number("x", "X", 0, -10_000...10_000, socket: "X"), .number("y", "Y", 0, -10_000...10_000, socket: "Y"),
                    .number("z", "Z", 0, -10_000...10_000, socket: "Z")]
        case .vectorMath:
            return [.choice("operation", "Operation", "add", Self.vectorOperations.map { ($0.value, $0.label) }),
                    .vector("vectorA", "A", .zero, socket: "VectorA"),
                    .vector("vectorB", "B", .zero, socket: "VectorB"),
                    .number("scale", "Scale", 1, -1000...1000, socket: "Scale").when("operation", "scale")]
        case .mapping:
            return [.vector("location", "Move", .zero, socket: "Location"),
                    .vector("rotation", "Turn", .zero, socket: "Rotation", help: "In degrees."),
                    .vector("scale", "Stretch", .one, socket: "Scale")]
        case .math:
            return [.choice("operation", "Operation", "add", Self.mathOperations.map { ($0.value, $0.label) }, older: ["op"]),
                    .number("valueA", "A", 0, -10_000...10_000, socket: "ValueA", older: ["a", "value"]),
                    .number("valueB", "B", 0, -10_000...10_000, socket: "ValueB", older: ["b"]),
                    .number("valueC", "C", 0, -10_000...10_000, socket: "ValueC"),
                    .toggle("clamp", "Keep Between 0 and 1", false)]
        case .mapRange:
            return [.choice("interpolation", "Blend", "linear", [("linear", "Linear"), ("smooth", "Smooth"), ("steps", "Steps")]),
                    .number("value", "Value", 0.5, -10_000...10_000, socket: "Value"),
                    .number("fromMin", "From Min", 0, -10_000...10_000, socket: "FromMin"),
                    .number("fromMax", "From Max", 1, -10_000...10_000, socket: "FromMax"),
                    .number("toMin", "To Min", 0, -10_000...10_000, socket: "ToMin"),
                    .number("toMax", "To Max", 1, -10_000...10_000, socket: "ToMax"),
                    .whole("steps", "Steps", 4, 1...256).when("interpolation", "steps"),
                    .toggle("clamp", "Stay in Range", true)]
        case .clamp:
            return [.number("value", "Value", 0.5, -10_000...10_000, socket: "Value"), .number("min", "Min", 0, -10_000...10_000, socket: "Min"),
                    .number("max", "Max", 1, -10_000...10_000, socket: "Max")]
        case .bump:
            return [.number("strength", "Strength", 0.5, 0...1, socket: "Strength"),
                    .number("distance", "Depth", 0.02, 0...10, help: "How far the lightest areas rise, in meters. A flat UV map counts as one meter wide."),
                    .toggle("invert", "Push In", false)]
        case .normalMap:
            return [.number("strength", "Strength", 1, 0...10, socket: "Strength"),
                    .color("color", "Color", [0.5, 0.5, 1, 1], socket: "Color")]
        case .principledOutput:
            return [.color("baseColor", "Color", [0.8, 0.8, 0.8, 1], socket: "BaseColor"),
                    .number("metallic", "Metallic", 0, 0...1, socket: "Metallic"),
                    .number("roughness", "Roughness", 0.5, 0...1, socket: "Roughness"),
                    .color("emission", "Glow Color", [1, 1, 1, 1], socket: "Emission"),
                    .number("emissionStrength", "Glow Strength", 0, 0...1000, socket: "EmissionStrength"),
                    .number("alpha", "Opacity", 1, 0...1, socket: "Alpha")]
        }
    }

    /// A new node as the menu adds it. Friendlier than the values that older projects fall back on.
    func fresh(at position: SIMD2<Double> = .zero) -> ShaderNode {
        var values: [String: NodeValue] = [:]
        for setting in settings { values[setting.key] = setting.standard }
        switch self {
        case .noiseTexture: values["scale"] = .float(8); values["detail"] = .int(4)
        case .voronoiTexture: values["scale"] = .float(8)
        case .waveTexture: values["distortion"] = .float(4)
        case .math: values["operation"] = .string("multiply"); values["valueA"] = .float(1); values["valueB"] = .float(1)
        case .mixColor: values["colorA"] = .color([0.2, 0.2, 0.2, 1]); values["colorB"] = .color([0.85, 0.85, 0.85, 1])
        case .principledOutput: values["roughness"] = .float(0.45)
        default: break
        }
        var node = ShaderNode(name: title, kind: self, canvasPosition: position, parameters: values)
        if self == .colorRamp { node.ramp = ShaderColorRamp(stops: [.init(0, [0.14, 0.22, 0.34, 1]), .init(1, [0.90, 0.88, 0.84, 1])]) }
        if self == .colorCurves { node.curves = ShaderColorCurves() }
        return node
    }

    struct Operation: Sendable, Hashable {
        public let value: String
        public let label: String
        /// How many of the inputs count.
        public let inputs: Int
    }

    static let mixModes: [(String, String)] = [
        ("mix", "Mix"), ("darken", "Darken"), ("multiply", "Multiply"), ("burn", "Color Burn"), ("lighten", "Lighten"), ("screen", "Screen"),
        ("dodge", "Color Dodge"), ("add", "Add"), ("overlay", "Overlay"), ("softLight", "Soft Light"), ("linearLight", "Linear Light"),
        ("difference", "Difference"), ("exclusion", "Exclusion"), ("subtract", "Subtract"), ("divide", "Divide"), ("hue", "Hue"),
        ("saturation", "Saturation"), ("color", "Color"), ("value", "Value")
    ]

    static let mathOperations: [Operation] = [
        ("add", "Add", 2), ("subtract", "Subtract", 2), ("multiply", "Multiply", 2), ("divide", "Divide", 2), ("multiplyAdd", "Multiply Add", 3),
        ("power", "Power", 2), ("logarithm", "Logarithm", 2), ("sqrt", "Square Root", 1), ("inverseSqrt", "Inverse Square Root", 1),
        ("abs", "Absolute", 1), ("exponent", "Exponent", 1), ("min", "Minimum", 2), ("max", "Maximum", 2), ("lessThan", "Less Than", 2),
        ("greaterThan", "Greater Than", 2), ("sign", "Sign", 1), ("compare", "Compare", 3), ("smoothMin", "Smooth Minimum", 3),
        ("smoothMax", "Smooth Maximum", 3), ("round", "Round", 1), ("floor", "Floor", 1), ("ceil", "Ceiling", 1), ("truncate", "Truncate", 1),
        ("fraction", "Fraction", 1), ("modulo", "Remainder", 2), ("flooredModulo", "Floored Remainder", 2), ("wrap", "Wrap", 3),
        ("snap", "Snap", 2), ("pingpong", "Ping-Pong", 2), ("sine", "Sine", 1), ("cosine", "Cosine", 1), ("tangent", "Tangent", 1),
        ("arcsine", "Arcsine", 1), ("arccosine", "Arccosine", 1), ("arctangent", "Arctangent", 1), ("arctan2", "Arctangent 2", 2),
        ("sinh", "Hyperbolic Sine", 1), ("cosh", "Hyperbolic Cosine", 1), ("tanh", "Hyperbolic Tangent", 1), ("radians", "To Radians", 1),
        ("degrees", "To Degrees", 1), ("invert", "One Minus", 1), ("smoothstep", "Smooth Step", 1)
    ].map { Operation(value: $0.0, label: $0.1, inputs: $0.2) }

    static let vectorOperations: [Operation] = [
        ("add", "Add", 2), ("subtract", "Subtract", 2), ("multiply", "Multiply", 2), ("divide", "Divide", 2), ("cross", "Cross Product", 2),
        ("project", "Project", 2), ("reflect", "Reflect", 2), ("dot", "Dot Product", 2), ("distance", "Distance", 2), ("length", "Length", 1),
        ("scale", "Scale", 1), ("normalize", "Normalize", 1), ("absolute", "Absolute", 1), ("minimum", "Minimum", 2), ("maximum", "Maximum", 2),
        ("floor", "Floor", 1), ("ceil", "Ceiling", 1), ("fraction", "Fraction", 1), ("modulo", "Remainder", 2), ("snap", "Snap", 2),
        ("sine", "Sine", 1), ("cosine", "Cosine", 1), ("tangent", "Tangent", 1)
    ].map { Operation(value: $0.0, label: $0.1, inputs: $0.2) }

    /// True for nodes that projects from before 1.14 cannot hold.
    var isRecent: Bool {
        switch self {
        case .principledOutput, .texCoord, .noiseTexture, .voronoiTexture, .checkerTexture, .waveTexture, .colorRamp, .mixColor, .math, .fresnel: false
        default: true
        }
    }
}

// MARK: - Reading and changing one node

public extension ShaderNode {
    /// Reserved for the isolated CPU evaluator. There is no live setting or
    /// reader feature for this mode yet. Unknown modes must also fail closed.
    var hasNonNativeNoiseSampling: Bool {
        kind == .noiseTexture && parameters["sampling"] != nil && parameters["sampling"] != .string("native")
    }

    /// The stored value, an older name of it, or the standard one.
    func setting(_ key: String) -> NodeValue {
        guard let setting = kind.settings.first(where: { $0.key == key }) else { return parameters[key] ?? .float(0) }
        return value(of: setting)
    }

    func value(of setting: ShaderNodeSetting) -> NodeValue {
        for key in [setting.key] + setting.olderKeys {
            guard let stored = parameters[key] else { continue }
            switch (setting.standard, stored) {
            case (.float, _): if let x = stored.floatValue, x.isFinite { return .float(x) }
            case (.int, _): if let n = stored.intValue { return .int(n) }
            case (.color, .vec3(let v)): if v.isFinite { return .color(SIMD4(v, 1)) }
            case (.color, .color(let c)): if c.isFinite { return stored }
            case (.vec3, .vec3(let v)): if v.isFinite { return stored }
            case (.bool, .bool), (.string, .string): return stored
            default: continue
            }
        }
        return setting.standard
    }

    /// Settings that change the result with the present choices and connections.
    func activeSettings(linked: Set<String>) -> [ShaderNodeSetting] {
        let count: Int? = switch kind {
        case .math: ShaderNodeKind.mathOperations.first { $0.value == setting("operation").stringValue }?.inputs
        case .vectorMath: ShaderNodeKind.vectorOperations.first { $0.value == setting("operation").stringValue }?.inputs
        default: nil
        }
        return kind.settings.filter { item in
            if let socket = item.socket, linked.contains(socket) { return false }
            if let needs = item.needs, !needs.values.contains(setting(needs.key).stringValue ?? "") { return false }
            if let count {
                if count < 2 && (item.key == "valueB" || item.key == "vectorB") { return false }
                if count < 3 && item.key == "valueC" { return false }
            }
            return true
        }
    }

    var ramp: ShaderColorRamp {
        get { ShaderColorRamp(parameters) }
        set {
            let old = parameters["stopCount"]?.intValue ?? 0
            for i in 0..<max(0, min(old, ShaderColorRamp.limit)) { parameters["stop\(i)"] = nil; parameters["at\(i)"] = nil }
            for key in ["colorA", "colorB", "posA", "posB"] { parameters[key] = nil }
            parameters["stopCount"] = .int(newValue.stops.count)
            for (i, stop) in newValue.stops.enumerated() {
                parameters["stop\(i)"] = .color(stop.color)
                parameters["at\(i)"] = .float(stop.position)
            }
        }
    }

    var curves: ShaderColorCurves {
        get { ShaderColorCurves(parameters) }
        set {
            for channel in ShaderColorCurves.Channel.allCases {
                for i in 0..<ShaderColorCurves.limit { parameters["\(channel.rawValue)\(i)"] = nil }
                for (i, point) in newValue[channel].enumerated() { parameters["\(channel.rawValue)\(i)"] = .vec3(SIMD3(point.x, point.y, 0)) }
            }
        }
    }
}

/// The stops of a Color Ramp node, in order. Colors are linear.
public struct ShaderColorRamp: Sendable, Hashable {
    public static let limit = 32

    public struct Stop: Sendable, Hashable {
        public var position: Double
        public var color: SIMD4<Double>
        public init(_ position: Double, _ color: SIMD4<Double>) {
            self.position = position
            self.color = color
        }
    }

    public private(set) var stops: [Stop]

    /// Keeps 1 to 32 stops inside 0...1, sorted by position.
    public init(stops: [Stop]) {
        let good = stops.filter { $0.position.isFinite && $0.color.isFinite }.prefix(Self.limit)
            .map { Stop(min(1, max(0, $0.position)), $0.color) }
        self.stops = good.isEmpty ? [Stop(0, [0, 0, 0, 1])] : good.enumerated()
            .sorted { ($0.element.position, $0.offset) < ($1.element.position, $1.offset) }.map(\.element)
    }

    /// Two-color ramps from before 1.14 may have stops outside 0...1, so those are read by the evaluator itself.
    init(_ parameters: [String: NodeValue]) {
        if let count = parameters["stopCount"]?.intValue, count > 0 {
            self.init(stops: (0..<min(count, Self.limit)).compactMap { i in
                guard let color = parameters["stop\(i)"]?.colorValue, let at = parameters["at\(i)"]?.floatValue else { return nil }
                return Stop(at, color)
            })
        } else {
            self.init(stops: [Stop(parameters["posA"]?.floatValue ?? 0, parameters["colorA"]?.colorValue ?? [0, 0, 0, 1]),
                              Stop(parameters["posB"]?.floatValue ?? 1, parameters["colorB"]?.colorValue ?? [1, 1, 1, 1])])
        }
    }

    public enum Blend: String, Sendable { case linear, ease, constant }

    public func color(at x: Double, blend: Blend = .linear) -> SIMD4<Double> {
        guard let next = stops.firstIndex(where: { $0.position > x }) else { return stops[stops.count - 1].color }
        guard next > 0 else { return stops[0].color }
        let a = stops[next - 1], b = stops[next]
        var t = (x - a.position) / max(1e-9, b.position - a.position)
        switch blend {
        case .constant: return a.color
        case .ease: t = t * t * (3 - 2 * t)
        case .linear: break
        }
        return a.color + (b.color - a.color) * t
    }
}

/// The curves of a Color Curves node. Each maps 0...1 to 0...1 through its points.
public struct ShaderColorCurves: Sendable, Hashable {
    public static let limit = 16

    public enum Channel: String, CaseIterable, Sendable { case combined = "all", red, green, blue }

    private var points: [Channel: [SIMD2<Double>]] = [:]

    public init() {}

    public subscript(_ channel: Channel) -> [SIMD2<Double>] {
        get { points[channel] ?? [[0, 0], [1, 1]] }
        set {
            let good = newValue.filter { $0.x.isFinite && $0.y.isFinite }.prefix(Self.limit)
                .map { simd_clamp($0, .zero, .one) }.sorted { $0.x < $1.x }
            points[channel] = good.count < 2 ? nil : good
        }
    }

    init(_ parameters: [String: NodeValue]) {
        for channel in Channel.allCases {
            let read = (0..<Self.limit).compactMap { parameters["\(channel.rawValue)\($0)"]?.vec3Value }.map { SIMD2($0.x, $0.y) }
            if read.count >= 2 { self[channel] = read }
        }
    }

    /// Passes through every point without overshooting between them.
    public func value(_ x: Double, _ channel: Channel) -> Double {
        let p = self[channel]
        guard x > p[0].x else { return p[0].y }
        guard let i = p.indices.dropFirst().first(where: { p[$0].x >= x }) else { return p[p.count - 1].y }
        func slope(_ j: Int) -> Double { (p[j + 1].y - p[j].y) / max(1e-9, p[j + 1].x - p[j].x) }
        func tangent(_ j: Int) -> Double {
            if j == 0 { return slope(0) }
            if j == p.count - 1 { return slope(j - 1) }
            let a = slope(j - 1), b = slope(j)
            return a * b <= 0 ? 0 : 2 * a * b / (a + b)
        }
        let a = p[i - 1], b = p[i], width = max(1e-9, b.x - a.x), t = (x - a.x) / width
        let t2 = t * t, t3 = t2 * t
        let y = (2 * t3 - 3 * t2 + 1) * a.y + (t3 - 2 * t2 + t) * width * tangent(i - 1) + (3 * t2 - 2 * t3) * b.y + (t3 - t2) * width * tangent(i)
        return min(1, max(0, y))
    }
}

// MARK: - Images made from the nodes

/// Describes the images a visual graph produced. A graph that has this updates its material on every change.
public struct ShaderNodeMaps: Sendable, Hashable, Codable {
    public static let resolutions = [256, 512, 1024, 2048, 4096]

    /// The object whose real shape the patterns follow. Without one they follow the flat UV map.
    public struct Surface: Sendable, Hashable, Codable {
        public var objectID: ObjectID
        /// Nil uses the UV map that renders.
        public var uvLayerID: UInt32?
        /// Changes when the shape or its UV map changes.
        public var source: String

        public init(objectID: ObjectID, uvLayerID: UInt32? = nil, source: String = "") {
            self.objectID = objectID
            self.uvLayerID = uvLayerID
            self.source = source
        }
    }

    public var resolution: Int
    public var images: [ImageID]
    public var surface: Surface?

    public init(resolution: Int = 1024, images: [ImageID] = [], surface: Surface? = nil) {
        self.resolution = resolution
        self.images = images
        self.surface = surface
    }
}

public extension ShaderNodeGraph {
    /// Needs a version of MacPoly that knows live material nodes.
    var needsMaterialNodes: Bool {
        maps != nil || colorGroup != nil || nodes.contains { $0.kind.isRecent || $0.texture != nil || $0.hasNonNativeNoiseSampling }
    }

    /// Checks everything a file or another program could get wrong.
    func validateNodes() throws {
        func fail(_ text: String) -> PolyCoreError { .invalidOperation("Material nodes. \(text)") }
        guard nodes.count <= 512, links.count <= 2048 else { throw fail("Use at most 512 nodes and 2,048 connections.") }
        guard Set(nodes.map(\.id)).count == nodes.count else { throw fail("Two nodes share an identifier.") }
        if colorGroup != nil {
            guard program == nil, maps != nil, nodes.filter({ $0.kind == .principledOutput }).count == 1 else {
                throw fail("Shared colors need a live graph with one Surface node.")
            }
        }
        if let maps {
            guard ShaderNodeMaps.resolutions.contains(maps.resolution), maps.images.count <= 4 else {
                throw fail("Choose an image size of 256, 512, 1024, 2048 or 4096.")
            }
        }
        for node in nodes {
            guard !node.hasNonNativeNoiseSampling else {
                throw fail("Non-native Noise sampling cannot be saved or applied to a live material yet.")
            }
            guard node.parameters.count <= 96 else { throw fail("‘\(node.name)’ has too many settings.") }
            guard node.texture == nil || node.kind == .imageTexture else { throw fail("Only an Image node can hold an image.") }
            guard node.texture?.udimTiles?.isEmpty != false, node.texture?.uvLayerID == nil else {
                throw fail("An Image node reads one picture. Choose a single tile.")
            }
            for (key, value) in node.parameters {
                let good = switch value {
                case .float(let x): x.isFinite && abs(x) <= 1e6
                case .int(let n): n.magnitude <= 1_000_000_000
                case .vec3(let v): v.isFinite && simd_reduce_max(abs(v)) <= 1e6
                case .color(let c): c.isFinite && simd_reduce_max(abs(c)) <= 1e6
                case .string(let s): s.utf8.count <= 256
                case .bool: true
                }
                guard good, key.utf8.count <= 64 else { throw fail("‘\(node.name)’ has a value outside its limits.") }
            }
        }
        if case .failure(let cycle) = topologicalOrder() { throw PolyCoreError.invalidOperation(cycle.message) }
    }
}

extension DocumentSnapshot {
    mutating func replaceMaterialNodes(with material: MaterialResource, images added: [ImageResource]) throws {
        guard let old = materials[material.id] else { throw PolyCoreError.materialNotFound(material.id) }
        let expected = Set(material.shaderGraph?.maps?.images ?? [])
        guard Set(added.map(\.id)).isSubset(of: expected), Set(added.map(\.id)).count == added.count else {
            throw PolyCoreError.invalidOperation("Each new image has to belong to the material nodes.")
        }
        for image in added {
            guard images[image.id] == nil else { throw PolyCoreError.duplicateIdentifier("Image \(image.id.uuidString)") }
            images[image.id] = image
        }
        materials[material.id] = material
        let stale = Set(old.shaderGraph?.maps?.images ?? []).subtracting(expected)
        guard !stale.isEmpty else { return }
        // A picture with a linked source stays until somebody makes it local.
        let used = usedImageIDs
        let linked = unknownOptionalJSON["manifest:sourceInventory"].map { String(decoding: $0, as: UTF8.self).uppercased() } ?? ""
        for id in stale where !used.contains(id) && !linked.contains(id.uuidString.uppercased()) { images[id] = nil }
    }
}

public extension ShaderNodeGraph {
    /// A reusable finish over any base texture. Each insertion creates independent,
    /// editable nodes, so changing one material never rewrites its source.
    struct EdgeFinish: Sendable, Equatable {
        public var tint: SIMD4<Double>
        public var ior: Double
        public init(tint: SIMD4<Double>, ior: Double = 1.45) {
            self.tint = tint
            self.ior = ior
        }
    }

    /// The baked image already contains the normal-incidence term F0.
    /// mix(mix(A, B, F0), B, (1 - N.V)^5) recovers the full Schlick blend.
    /// Only a constant B and an unmodified Fresnel factor permit that identity.
    var edgeFinish: EdgeFinish? {
        func source(_ node: ShaderNode, _ socket: String) -> ShaderNode? {
            guard let wire = links.first(where: { $0.toNodeID == node.id && $0.toSocket == socket }) else { return nil }
            return nodes.first { $0.id == wire.fromNodeID }
        }
        guard program == nil, let surface = nodes.first(where: { $0.kind == .principledOutput }),
              let mix = source(surface, "BaseColor"), mix.kind == .mixColor,
              mix.setting("mode").stringValue == "mix",
              let edge = source(mix, "Fac"), edge.kind == .fresnel,
              source(edge, "Normal") == nil, source(edge, "IOR") == nil else { return nil }
        let tint: SIMD4<Double>?
        if let color = source(mix, "ColorB") {
            guard color.kind == .rgb else { return nil }
            tint = color.setting("color").colorValue
        } else {
            tint = mix.setting("colorB").colorValue
        }
        guard let tint, tint.isFinite, let ior = edge.setting("ior").floatValue, ior.isFinite else { return nil }
        return EdgeFinish(tint: tint, ior: ior)
    }

    /// Insert the two nodes between the current color and the output without
    /// disturbing the other channels or any of the existing source nodes.
    mutating func addEdgeFinish(_ finish: EdgeFinish) {
        guard program == nil, edgeFinish == nil, let index = nodes.firstIndex(where: { $0.kind == .principledOutput }) else { return }
        let surface = nodes[index]
        var edge = ShaderNodeKind.fresnel.fresh(at: surface.canvasPosition + [-260, -240])
        edge.parameters["ior"] = .float(finish.ior)
        var blend = ShaderNodeKind.mixColor.fresh(at: surface.canvasPosition)
        blend.name = "Edge Tint"
        blend.parameters["colorA"] = surface.setting("baseColor")
        blend.parameters["colorB"] = .color(finish.tint)
        if let input = links.firstIndex(where: { $0.toNodeID == surface.id && $0.toSocket == "BaseColor" }) {
            links[input].toNodeID = blend.id
            links[input].toSocket = "ColorA"
        }
        nodes[index].canvasPosition.x += 300
        nodes += [edge, blend]
        links.append(NodeLink(fromNodeID: edge.id, fromSocket: "Fac", toNodeID: blend.id, toSocket: "Fac"))
        links.append(NodeLink(fromNodeID: blend.id, fromSocket: "Color", toNodeID: surface.id, toSocket: "BaseColor"))
    }
}

public extension ShaderNodeGraph {
    /// Copy only the nodes upstream of another surface's Color input. Keep
    /// image bindings, but never copy its baked maps, output or unrelated nodes.
    mutating func reuseColorNodes(from source: ShaderNodeGraph) throws {
        guard program == nil, source.program == nil,
              let target = nodes.first(where: { $0.kind == .principledOutput }),
              let surface = source.nodes.first(where: { $0.kind == .principledOutput }),
              let output = source.links.first(where: { $0.toNodeID == surface.id && $0.toSocket == "BaseColor" })
        else { throw PolyCoreError.invalidOperation("Choose a material with nodes connected to Color.") }
        try source.validateNodes()
        var pending = [output.fromNodeID], copied = [NodeID: NodeID]()
        let inputs = Dictionary(grouping: source.links, by: \.toNodeID)
        while let id = pending.popLast() {
            guard copied[id] == nil else { continue }
            copied[id] = NodeID()
            pending += (inputs[id] ?? []).map(\.fromNodeID)
        }
        var result = self
        result.colorGroup = nil
        result.links.removeAll { $0.toNodeID == target.id && $0.toSocket == "BaseColor" }
        for node in source.nodes {
            guard let id = copied[node.id] else { continue }
            result.nodes.append(ShaderNode(id: id, name: node.name, kind: node.kind,
                                           canvasPosition: node.canvasPosition - surface.canvasPosition + target.canvasPosition,
                                           parameters: node.parameters, texture: node.texture))
        }
        for link in source.links {
            guard let start = copied[link.fromNodeID], let end = link.id == output.id ? target.id : copied[link.toNodeID] else { continue }
            result.links.append(NodeLink(fromNodeID: start, fromSocket: link.fromSocket, toNodeID: end, toSocket: link.toSocket))
        }
        try result.validateNodes()
        self = result
    }
}
