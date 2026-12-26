import Foundation
import simd

// MARK: - What a node board needs to know about a setting

/// Shared by the settings of compositing operations and of material nodes, so that one card can show both.
/// `ShaderNodeSetting` has the same members and only needs to declare that it conforms.
public protocol NodeSettingChoice: Hashable, Sendable {
    var value: String { get }
    var label: String { get }
}

public protocol NodeSetting: Identifiable, Hashable, Sendable {
    associatedtype Choice: NodeSettingChoice
    var key: String { get }
    var label: String { get }
    var help: String { get }
    var standard: NodeValue { get }
    var range: ClosedRange<Double>? { get }
    var choices: [Choice] { get }
    /// A connected input of this name replaces the setting.
    var socket: String? { get }
    /// The setting only matters while another setting has one of these values.
    var needs: (key: String, values: [String])? { get }
}

public struct CompositeSetting: NodeSetting {
    public struct Choice: NodeSettingChoice {
        public let value: String
        public let label: String
    }

    /// Controls that the kind of value alone does not say.
    public enum Control: Sendable, Hashable {
        /// A slider, switch, color well, menu or text field, by the type of `standard`.
        case plain
        /// Edits `CompositeEffect.stops`.
        case ramp
        /// Edits `CompositeEffect[curve:]`.
        case curves
        /// Edit `CompositeEffect.targets`.
        case objects, materials
        /// The name of an entry in `CompositeGraph.sources`.
        case source
    }

    public let key: String
    public let label: String
    public let standard: NodeValue
    public var range: ClosedRange<Double>?
    public var choices: [Choice] = []
    public var help = ""
    public var socket: String?
    public var control = Control.plain
    /// A length on the graph's canvas. It grows with the size of the render.
    public var isPixels = false
    private var needsKey: String?
    private var needsValues: [String] = []

    public var needs: (key: String, values: [String])? { needsKey.map { ($0, needsValues) } }
    public var id: String { key }

    static func number(_ key: String, _ label: String, _ standard: Double, _ range: ClosedRange<Double>, help: String = "") -> Self {
        .init(key: key, label: label, standard: .float(standard), range: range, help: help)
    }
    static func pixels(_ key: String, _ label: String, _ standard: Double, _ range: ClosedRange<Double>, help: String = "") -> Self {
        .init(key: key, label: label, standard: .float(standard), range: range, help: help, isPixels: true)
    }
    static func whole(_ key: String, _ label: String, _ standard: Int, _ range: ClosedRange<Double>, help: String = "") -> Self {
        .init(key: key, label: label, standard: .int(standard), range: range, help: help)
    }
    static func toggle(_ key: String, _ label: String, _ standard: Bool, help: String = "") -> Self {
        .init(key: key, label: label, standard: .bool(standard), help: help)
    }
    static func color(_ key: String, _ label: String, _ standard: SIMD4<Double>, _ range: ClosedRange<Double> = 0...100, help: String = "") -> Self {
        .init(key: key, label: label, standard: .color(standard), range: range, help: help)
    }
    static func vector(_ key: String, _ label: String, _ standard: SIMD3<Double>, _ range: ClosedRange<Double>, help: String = "") -> Self {
        .init(key: key, label: label, standard: .vec3(standard), range: range, help: help)
    }
    static func choice(_ key: String, _ label: String, _ standard: String, _ choices: [(String, String)], help: String = "") -> Self {
        .init(key: key, label: label, standard: .string(standard), choices: choices.map { Choice(value: $0.0, label: $0.1) }, help: help)
    }
    static func text(_ key: String, _ label: String, _ standard: String, help: String = "", control: Control = .plain) -> Self {
        .init(key: key, label: label, standard: .string(standard), help: help, control: control)
    }

    func when(_ key: String, _ values: String...) -> Self {
        var copy = self
        (copy.needsKey, copy.needsValues) = (key, values)
        return copy
    }
    func from(_ socket: String) -> Self {
        var copy = self
        copy.socket = socket
        return copy
    }
    var inPixels: Self {
        var copy = self
        copy.isPixels = true
        return copy
    }

    /// The same value in the type of this setting, or nil.
    func converted(_ value: NodeValue) -> NodeValue? {
        switch (standard, value) {
        case (.float, _): value.floatValue.flatMap { $0.isFinite ? .float($0) : nil }
        case (.int, .float(let x)): Int(exactly: x).map { .int($0) }
        case (.color, .vec3(let v)): .color(SIMD4(v, 1))
        case (.int, .int), (.bool, .bool), (.color, .color), (.vec3, .vec3), (.string, .string): value
        default: nil
        }
    }

    func check(_ value: NodeValue, in title: String, stored: Bool = true) throws {
        func refuse(_ reason: String) -> CompositeError { CompositeError("\(label) in \(title) \(reason)") }
        guard let good = converted(value) else { throw refuse("does not take this kind of value.") }
        func inside(_ x: Double) -> Bool {
            guard x.isFinite else { return false }
            guard let range else { return abs(x) <= 1e9 }
            // Pixel lengths of a render may be larger than those anyone typed, and shorter in a small preview.
            guard isPixels, !stored else { return range.contains(x) }
            return min(0, range.lowerBound * Self.growth) <= x && x <= range.upperBound * Self.growth
        }
        func short(_ x: Double) -> String { x == x.rounded() && abs(x) < 1e15 ? String(Int(x)) : String(x) }
        let limits = range.map { "goes from \(short($0.lowerBound)) to \(short($0.upperBound))." } ?? "is not a usable number."
        switch good {
        case .float(let x): guard inside(x) else { throw refuse(limits) }
        case .int(let n): guard inside(Double(n)) else { throw refuse(limits) }
        case .vec3(let v): guard (0..<3).allSatisfy({ inside(v[$0]) }) else { throw refuse(limits) }
        case .color(let c): guard (0..<3).allSatisfy({ inside(c[$0]) }), (0...1).contains(c.w) else { throw refuse(limits) }
        case .string(let text):
            guard choices.isEmpty || choices.contains(where: { $0.value == text }) else {
                throw refuse("is one of \(choices.map(\.value).joined(separator: ", ")).")
            }
            guard text.utf8.count <= 255, !text.utf8.contains(0) else { throw refuse("takes up to 255 bytes of text.") }
        case .bool: break
        }
    }

    /// The largest factor from the graph's canvas to a render.
    static let growth = 8.0
}

// MARK: - What a node board needs to know about an operation

public enum CompositeCategory: String, CaseIterable, Sendable, Hashable, Identifiable {
    case input = "Inputs"
    case color = "Color"
    case light = "Light and Blur"
    case mask = "Masks"
    case combine = "Combine"
    case place = "Placement"
    /// Kept for older graphs. Not in menus.
    case older = "Older"
    public var id: String { rawValue }
}

public struct CompositePort: Sendable, Hashable, Identifiable {
    /// Stored in links.
    public let name: String
    public let socket: CompositeSocket
    public let label: String
    public var id: String { name }
    init(_ name: String, _ socket: CompositeSocket, _ label: String? = nil) {
        self.name = name
        self.socket = socket
        self.label = label ?? name
    }
}

public struct CompositeNodeInfo: Sendable {
    public let title, help: String
    public let category: CompositeCategory
    public let ports: [CompositePort]
    public let output: CompositeSocket
    public let settings: [CompositeSetting]
}

public extension CompositeSocket {
    /// Equal results connect as they are. The others are converted by `CompositeGraph.resolution`:
    /// a color becomes a mask by its brightness, and anything that can be shown becomes a color.
    func connects(to input: CompositeSocket) -> Bool {
        if self == input { return true }
        switch (self, input) {
        case (.color, .mask), (.mask, .color), (.albedo, .color), (.normal, .color), (.depth, .color), (.motion, .color), (.id, .color): return true
        default: return false
        }
    }

    var title: String {
        switch self {
        case .color: "Picture"
        case .straight: "Picture without opacity applied"
        case .depth: "Distance"
        case .mask: "Mask"
        case .motion: "Motion"
        case .id: "Number of each object"
        case .crypto: "Named masks"
        case .display8: "8-bit picture"
        case .normal: "Surface direction"
        case .albedo: "Surface color"
        }
    }
}

public extension CompositeEffectKind {
    var title: String {
        switch self {
        case .colorBalance: "Color Balance"
        case .liftGammaGain: "Lift, Gamma, Gain"
        case .offsetPowerSlope: "Offset, Power, Slope"
        case .hueSaturation: "Hue and Saturation"
        case .brightnessContrast: "Brightness and Contrast"
        case .curves: "Curves"
        case .colorRamp: "Color Ramp"
        case .blend: "Blend"
        case .filter: "Filter"
        case .gaussianBlur: "Gaussian Blur"
        case .sharpen: "Sharpen"
        case .vignette: "Vignette"
        case .lens: "Lens"
        case .glare: "Glare"
        case .defocus: "Defocus"
        case .greenScreen: "Green Screen"
        case .brightnessKey: "Brightness Key"
        case .combineMasks: "Combine Masks"
        case .refineMask: "Grow, Shrink, Soften"
        case .separateChannel: "Separate Channel"
        case .combineChannels: "Combine Channels"
        case .filmGrain: "Film Grain"
        case .depthMask: "Distance Mask"
        case .evenMask: "Even Mask"
        case .objectMask: "Object Mask"
        case .materialMask: "Material Mask"
        case .toColor: "Show as Colors"
        }
    }

    /// One plain sentence for menus.
    var help: String {
        switch self {
        case .colorBalance: "Tints shadows, middle tones and highlights."
        case .liftGammaGain: "Balance black, middle and white levels like Blender. Each row controls red, green and blue."
        case .offsetPowerSlope: "Use ASC CDL numbers to grade a shot. Each row controls red, green and blue."
        case .hueSaturation: "Shifts hue, strength of color and brightness."
        case .brightnessContrast: "Makes the picture lighter, darker, stronger or flatter."
        case .curves: "Reshapes brightness or each color channel with a curve."
        case .colorRamp: "Turns dark to light into colors along a gradient."
        case .blend: "Lays one picture over another, such as Multiply, Screen or Overlay."
        case .gaussianBlur: "Softens edges and highlights with a smooth falloff."
        case .filter: "Draws edges, brings out detail or softens the image. Adjust Amount or connect a mask to blend with the original."
        case .sharpen: "Brings out fine detail."
        case .vignette: "Darkens the picture toward its edges."
        case .lens: "Bends the picture like a lens and adds color fringes."
        case .glare: "Lets bright areas glow, streak or sparkle."
        case .defocus: "Blurs what lies out of focus, by distance."
        case .greenScreen: "Removes a colored background and its reflections."
        case .brightnessKey: "Keeps only the bright or only the dark areas."
        case .combineMasks: "Adds, subtracts or overlaps two masks."
        case .refineMask: "Moves the edge of a mask out or in and softens it."
        case .separateChannel: "Takes one channel of a picture as a mask."
        case .combineChannels: "Builds a picture from up to four masks."
        case .filmGrain: "Adds grain that changes with every frame."
        case .depthMask: "White far away and black nearby. Use it for haze."
        case .evenMask: "The same strength everywhere."
        case .objectMask: "White where the chosen objects are."
        case .materialMask: "White where the chosen materials are."
        case .toColor: "Makes a mask, distances or directions visible."
        }
    }

    var category: CompositeCategory {
        switch self {
        case .colorBalance, .liftGammaGain, .offsetPowerSlope, .hueSaturation, .brightnessContrast, .curves, .colorRamp, .vignette, .filmGrain: .color
        case .filter, .gaussianBlur, .sharpen, .lens, .glare, .defocus: .light
        case .greenScreen, .brightnessKey, .combineMasks, .refineMask, .depthMask, .evenMask, .objectMask, .materialMask: .mask
        case .blend, .separateChannel, .combineChannels: .combine
        case .toColor: .older
        }
    }

    var ports: [CompositePort] {
        switch self {
        case .colorRamp: [.init("Value", .mask, "Brightness")]
        case .blend: [.init("Image", .color, "Below"), .init("Blend", .color, "Above"), .init("Mask", .mask)]
        case .defocus: [.init("Image", .color), .init("Depth", .depth, "Distance"), .init("Mask", .mask)]
        case .combineMasks: [.init("A", .mask), .init("B", .mask)]
        case .refineMask: [.init("Mask", .mask)]
        case .separateChannel: [.init("Image", .color)]
        case .combineChannels: [.init("Red", .mask), .init("Green", .mask), .init("Blue", .mask), .init("Alpha", .mask, "Opacity")]
        case .depthMask: [.init("Depth", .depth, "Distance")]
        case .evenMask, .objectMask, .materialMask: []
        case .toColor: [.init("Value", .mask)]
        default: [.init("Image", .color), .init("Mask", .mask)]
        }
    }

    /// In the order a card shows them.
    var settings: [CompositeSetting] {
        let own: [CompositeSetting]
        switch self {
        case .liftGammaGain:
            own = [.vector("lift", "Lift", .one, 0...2, help: "Raise a black channel above 1 to tint the shadows."),
                   .vector("gamma", "Gamma", .one, 0.25...4, help: "Above 1 brightens middle tones."),
                   .vector("gain", "Gain", .one, 0...4, help: "Multiply the lifted channels before applying gamma.")]
        case .offsetPowerSlope:
            own = [.vector("offset", "Offset", .zero, -2...2, help: "Shift each channel after applying slope."),
                   .vector("power", "Power", .one, 0.25...4, help: "Above 1 darkens middle tones."),
                   .vector("slope", "Slope", .one, 0...4, help: "Multiply each linear channel before applying offset.")]
        case .colorBalance:
            own = [.number("warmth", "Warmth", 0, -1...1, help: "Right is warmer, like evening sun. Left is cooler."),
                   .color("shadows", "Shadows", .one, 0...2, help: "White changes nothing."), .color("midtones", "Middle Tones", .one, 0.1...4),
                   .color("highlights", "Highlights", .one, 0...4)]
        case .hueSaturation:
            own = [.number("hue", "Hue", 0, -180...180, help: "Degrees around the color wheel."), .number("saturation", "Saturation", 1, 0...4),
                   .number("brightness", "Brightness", 1, 0...4)]
        case .brightnessContrast:
            own = [.number("brightness", "Brightness", 0, -5...5, help: "Each whole step doubles or halves the light."), .number("contrast", "Contrast", 0, -1...1)]
        case .curves:
            own = [.init(key: "curves", label: "Curves", standard: .bool(true), control: .curves)]
        case .colorRamp:
            own = [.init(key: "ramp", label: "Colors", standard: .bool(true), control: .ramp),
                   .choice("interpolation", "Blend", "linear", [("linear", "Linear"), ("ease", "Smooth"), ("constant", "Steps")])]
        case .blend:
            own = [.choice("mode", "Mode", "normal", PaintBlend.allCases.map { ($0.rawValue, $0.displayName) }), .number("amount", "Amount", 1, 0...1)]
        case .filter:
            own = [.choice("type", "Type", "sobel", [
                ("sobel", "Sobel"), ("prewitt", "Prewitt"), ("kirsch", "Kirsch"), ("laplace", "Laplace"),
                ("soften", "Soften"), ("boxSharpen", "Box Sharpen"), ("diamondSharpen", "Diamond Sharpen"), ("shadow", "Shadow")
            ])]
        case .gaussianBlur:
            own = [.pixels("radiusX", "Horizontal Size", 8, 0...128, help: "Radius in pixels. Set to zero for vertical blur only."),
                   .pixels("radiusY", "Vertical Size", 8, 0...128, help: "Radius in pixels. Set to zero for horizontal blur only.")]
        case .sharpen:
            own = [.number("strength", "Strength", 0.5, 0...5), .pixels("radius", "Detail Size", 1.5, 0.5...32)]
        case .vignette:
            own = [.number("strength", "Darkness", 0.4, 0...1), .number("size", "Size", 1.1, 0.1...2, help: "1 reaches the corners."),
                   .number("softness", "Softness", 0.6, 0...1), .number("roundness", "Roundness", 0.5, 0...1, help: "0 follows the shape of the picture."),
                   .number("centerX", "Center Across", 0.5, 0...1), .number("centerY", "Center Down", 0.5, 0...1)]
        case .lens:
            own = [.number("distortion", "Distortion", 0, -1...1, help: "Above 0 bulges out, below 0 pinches in."), .number("fringing", "Color Fringes", 0.2, 0...1),
                   .toggle("fit", "Fill the Frame", true, help: "Enlarges the picture until no empty corners show.")]
        case .glare:
            own = [.choice("type", "Type", "bloom", [("bloom", "Bloom"), ("streaks", "Streaks"), ("star", "Star")]),
                   .number("threshold", "Glows Above", 1, 0...100, help: "1 is the white of a sheet of paper."), .number("strength", "Strength", 0.5, 0...10),
                   .pixels("size", "Size", 40, 1...256), .whole("points", "Points", 4, 2...16).when("type", "star"),
                   .number("angle", "Angle", 0, -180...180).when("type", "streaks", "star"), .color("tint", "Tint", .one, 0...4)]
        case .defocus:
            own = [.number("focus", "Focus Distance", 5, 0.001...100_000, help: "In meters from the camera."),
                   .number("sharp", "Sharp Range", 0, 0...100_000, help: "Depth in meters around the focus that stays sharp."),
                   .pixels("blur", "Blur", 16, 0...64, help: "Size of the blur far behind the focus."),
                   .pixels("limit", "Largest Blur", 32, 0...64, help: "Things close to the camera would blur without end.")]
        case .greenScreen:
            own = [.color("key", "Background Color", [0.03, 0.45, 0.06, 1], 0...100), .number("tolerance", "Tolerance", 0.15, 0...1),
                   .number("softness", "Softness", 0.1, 0...1), .number("spill", "Remove Reflections", 1, 0...1)]
        case .brightnessKey:
            own = [.choice("keep", "Keep", "bright", [("bright", "Bright Areas"), ("dark", "Dark Areas")]),
                   .number("low", "From", 0.1, 0...100), .number("high", "To", 0.5, 0...100)]
        case .combineMasks:
            return [.choice("mode", "Mode", "add", [("add", "Add"), ("subtract", "Subtract"), ("intersect", "Overlap"), ("difference", "Difference")])]
        case .refineMask:
            return [.pixels("grow", "Grow", 0, -64...64, help: "Below 0 shrinks."), .pixels("soften", "Soften", 4, 0...64), .toggle("invert", "Invert", false)]
        case .separateChannel:
            return [.choice("channel", "Channel", "brightness", [("red", "Red"), ("green", "Green"), ("blue", "Blue"), ("alpha", "Opacity"),
                                                                  ("brightness", "Brightness"), ("hue", "Hue"), ("saturation", "Saturation")])]
        case .combineChannels:
            return [.number("red", "Red", 0, 0...100).from("Red"), .number("green", "Green", 0, 0...100).from("Green"),
                    .number("blue", "Blue", 0, 0...100).from("Blue"), .number("alpha", "Opacity", 1, 0...1).from("Alpha")]
        case .filmGrain:
            own = [.number("strength", "Strength", 0.15, 0...1), .pixels("size", "Grain Size", 1.5, 0.5...16), .toggle("colored", "Colored", false),
                   .whole("seed", "Variation", 0, 0...9999)]
        case .depthMask:
            return [.number("near", "Starts At", 2, 0...100_000, help: "In meters from the camera."), .number("far", "Full At", 30, 0...100_000),
                    .toggle("invert", "Nearby Instead", false)]
        case .evenMask: return [.number("value", "Strength", 1, 0...1)]
        case .objectMask, .materialMask:
            let objects = self == .objectMask
            return [.init(key: "targets", label: objects ? "Objects" : "Materials", standard: .bool(true), control: objects ? .objects : .materials),
                    .text("source", "Render", "Render", control: .source), .whole("offset", "Frame Offset", 0, -10_000...10_000),
                    .toggle("invert", "Everything Else", false)]
        case .toColor:
            let sockets: [CompositeSocket] = [.mask, .depth, .normal, .albedo, .motion, .id]
            return [.choice("from", "Shows", "mask", sockets.map { ($0.rawValue, $0.title) })]
        }
        return own + [.number("amount", "Amount", 1, 0...1)].filter { _ in isLimited }
    }
}

// MARK: - Every operation, old and new

public extension CompositeOperation {
    var info: CompositeNodeInfo {
        if case .effect(let effect) = self {
            return .init(title: effect.kind.title, help: effect.kind.help, category: effect.kind.category, ports: effect.ports,
                         output: effect.kind.output, settings: effect.kind.settings)
        }
        let (title, help, category) = summary
        return .init(title: title, help: help, category: category, ports: ports.map { CompositePort($0.name, $0.socket, $0.name.label) },
                     output: socket, settings: fields.map(\.setting))
    }

    /// Current value of a setting that `info` lists.
    func value(_ key: String) -> NodeValue {
        if case .effect(let effect) = self { return effect.value(key) }
        return fields.first { $0.setting.key == key }?.value ?? .float(0)
    }

    /// Refuses unknown settings and values outside the range, and then changes nothing.
    mutating func set(_ key: String, _ value: NodeValue) throws {
        if case .effect(var effect) = self {
            try effect.set(key, value)
            self = .effect(effect)
            return
        }
        guard let field = fields.first(where: { $0.setting.key == key }) else {
            throw CompositeError("\(info.title) has no setting ‘\(key)’. It has \(fields.map(\.setting.key).joined(separator: ", ")).")
        }
        try field.setting.check(value, in: info.title)
        guard let good = field.setting.converted(value) else { return }
        let next = field.change(good)
        try next.validate()
        self = next
    }

    /// Stable name for automation. New operations are named by their kind.
    var typeName: String {
        switch self {
        case .input: "input"
        case .solid: "solid"
        case .ellipse: "ellipse"
        case .alpha: "opacityMask"
        case .matte: "numberMask"
        case .crypto: "namedMask"
        case .mask: "cutOut"
        case .invert: "invertMask"
        case .over: "over"
        case .depthCombine: "depthCombine"
        case .mix: "mix"
        case .exposure: "exposure"
        case .grade: "grade"
        case .key: "simpleKey"
        case .despill: "despill"
        case .blur: "blur"
        case .glare: "simpleGlare"
        case .defocus: "simpleDefocus"
        case .vectorBlur: "motionBlur"
        case .transform: "transform"
        case .track: "track"
        case .distortion: "simpleDistortion"
        case .unpremultiply: "removeOpacity"
        case .premultiply: "applyOpacity"
        case .straightGrade: "gradeWithoutOpacity"
        case .group: "group"
        case .toDisplay8: "toDisplay"
        case .legacyGrade: "classicGrade"
        case .fromDisplay8: "fromDisplay"
        case .denoise: "denoise"
        case .effect(let effect): effect.kind.rawValue
        }
    }

    /// New nodes for menus and automation, in menu order. `canvas` gives shapes a sensible start.
    static func menu(canvas: CompositeCanvas) -> [CompositeOperation] {
        let size = SIMD2(Float(canvas.width), Float(canvas.height))
        func effect(_ kind: CompositeEffectKind) -> CompositeOperation { .effect(.init(kind)) }
        return [.input(.init("Render")), .solid([0.18, 0.18, 0.18, 1]),
                effect(.colorBalance), effect(.liftGammaGain), effect(.offsetPowerSlope), effect(.hueSaturation), effect(.brightnessContrast), .exposure(stops: 0), effect(.curves), effect(.colorRamp),
                effect(.vignette), effect(.filmGrain),
                effect(.glare), effect(.defocus), effect(.sharpen), effect(.filter), effect(.gaussianBlur), .blur(radius: 8, edge: .clamp), effect(.lens),
                .vectorBlur(samples: 16, shutter: 0.5, radius: 32), .denoise(radius: 2, strength: 1, guidance: .both),
                effect(.objectMask), effect(.materialMask), effect(.depthMask), .ellipse(center: size / 2, radii: size * 0.4, feather: 0.3, velocity: .zero),
                effect(.evenMask), effect(.combineMasks), effect(.refineMask), .invert, .alpha, effect(.greenScreen), effect(.brightnessKey),
                effect(.blend), .over, .mix(factor: 0.5), .mask, .depthCombine, effect(.separateChannel), effect(.combineChannels),
                .transform(translation: .zero, rotation: 0, scale: 1, edge: .transparent)]
    }

    /// Any operation by its `typeName`, also those that menus leave out.
    static func named(_ name: String, canvas: CompositeCanvas) -> CompositeOperation? {
        let older: [CompositeOperation] = [.matte(id: 1), .crypto(name: "Object"), .grade(gain: .one, offset: .zero, saturation: 1),
            .key(color: [0, 1, 0], tolerance: 0.2, softness: 0.1), .despill(strength: 1), .glare(radius: 16, threshold: 1, intensity: 0.5),
            .defocus(focus: 5, aperture: 1, radius: 8), .track(origin: .zero, velocity: .zero), .distortion(radial: 0), .unpremultiply, .premultiply,
            .straightGrade(gain: .one, offset: .zero), .toDisplay8, .legacyGrade(.studioDefault), .fromDisplay8, .effect(.init(.toColor))]
        return (menu(canvas: canvas) + older).first { $0.typeName == name }
    }
}

private extension String {
    /// Labels of older ports.
    var label: String {
        switch self {
        case "DepthA": "Distance A"
        case "DepthB": "Distance B"
        case "Depth": "Distance"
        case "Vector": "Motion"
        case "Albedo": "Surface Color"
        case "Normal": "Direction"
        default: self
        }
    }
}

private extension NodeValue {
    var single: Float { Float(floatValue ?? 0) }
    var whole: Int { intValue ?? 0 }
    var text: String { stringValue ?? "" }
    var rgb: SIMD3<Float> { colorValue.map { SIMD3(Float($0.x), Float($0.y), Float($0.z)) } ?? vector }
    var vector: SIMD3<Float> { vec3Value.map { SIMD3<Float>($0) } ?? .zero }
    static func of(_ x: Float) -> NodeValue { .float(Double(x)) }
    static func of(_ c: SIMD3<Float>) -> NodeValue { .color(SIMD4(SIMD3<Double>(c), 1)) }
}

/// A setting of an older operation: what it is, its value, and the operation with another value.
private struct Field {
    let setting: CompositeSetting
    let value: NodeValue
    let change: (NodeValue) -> CompositeOperation
    init(_ setting: CompositeSetting, _ value: NodeValue, _ change: @escaping (NodeValue) -> CompositeOperation) {
        self.setting = setting
        self.value = value
        self.change = change
    }
}

private extension CompositeOperation {
    var summary: (String, String, CompositeCategory) {
        switch self {
        case .input: ("Source", "A render, one of its passes, or a picture of this project.", .input)
        case .solid: ("Color", "One color everywhere.", .input)
        case .ellipse: ("Ellipse Mask", "White inside an ellipse.", .mask)
        case .alpha: ("Opacity as Mask", "White where the picture is solid.", .mask)
        case .matte: ("Mask by Number", "White where a pass has this number.", .older)
        case .crypto: ("Mask by Name", "White where the object or material with this name is.", .older)
        case .mask: ("Cut Out", "Keeps the picture where the mask is white.", .combine)
        case .invert: ("Invert Mask", "Swaps black and white.", .mask)
        case .over: ("Place Over", "Lays the front picture over the back one.", .combine)
        case .depthCombine: ("Combine by Distance", "Puts whatever is closer to the camera in front.", .combine)
        case .mix: ("Mix", "Fades from one picture to another.", .combine)
        case .exposure: ("Exposure", "Brightens or darkens like a camera.", .color)
        case .grade: ("Simple Grade", "Multiplies, raises and saturates colors.", .older)
        case .key: ("Simple Color Key", "Removes one color.", .older)
        case .despill: ("Remove Green Reflections", "Lowers green that exceeds red and blue.", .older)
        case .blur: ("Blur", "Averages the picture in a square box.", .light)
        case .glare: ("Simple Glare", "Lets bright areas glow in a square.", .older)
        case .defocus: ("Simple Defocus", "Blurs by distance in squares.", .older)
        case .vectorBlur: ("Motion Blur from Pass", "Smears the picture along the motion pass.", .light)
        case .transform: ("Move, Turn, Scale", "Places the picture.", .place)
        case .track: ("Steady Movement", "Moves the picture at a constant speed.", .older)
        case .distortion: ("Simple Distortion", "Bends the picture like a lens.", .older)
        case .unpremultiply: ("Remove Opacity from Colors", "For grading see-through edges.", .older)
        case .premultiply: ("Apply Opacity to Colors", "Reverses Remove Opacity from Colors.", .older)
        case .straightGrade: ("Grade Without Opacity", "Multiplies and raises colors.", .older)
        case .group: ("Group", "Several effects in a row.", .older)
        case .toDisplay8: ("To 8-Bit", "Turns linear light into display colors.", .older)
        case .legacyGrade: ("Classic Grade", "The effects of the earlier compositor.", .older)
        case .fromDisplay8: ("From 8-Bit", "Turns display colors into linear light.", .older)
        case .denoise: ("Denoise", "Removes speckles and keeps edges.", .light)
        case .effect(let effect): (effect.kind.title, effect.kind.help, effect.kind.category)
        }
    }

    var fields: [Field] {
        let wide = -1e6...1e6
        func edge(_ now: CompositeEdge, standard: CompositeEdge = .clamp, _ change: @escaping (CompositeEdge) -> CompositeOperation) -> Field {
            Field(.choice("edge", "Edges", standard.rawValue, [("clamp", "Repeat Border"), ("transparent", "Transparent")]), .string(now.rawValue)) {
                change(CompositeEdge(rawValue: $0.text) ?? now)
            }
        }
        switch self {
        case .input(let ref):
            func changed(_ body: (inout CompositeReference) -> Void) -> CompositeOperation {
                var next = ref
                body(&next)
                return .input(next)
            }
            let sockets: [CompositeSocket] = [.color, .depth, .mask, .normal, .albedo, .motion, .id, .crypto]
            return [Field(.text("source", "Source", "Render", control: .source), .string(ref.source)) { v in changed { $0.source = v.text } },
                    Field(.text("pass", "Pass", "Combined"), .string(ref.pass)) { v in changed { $0.pass = v.text } },
                    Field(.choice("socket", "Holds", "color", sockets.map { ($0.rawValue, $0.title) }), .string(ref.socket.rawValue)) { v in
                        changed { $0.socket = CompositeSocket(rawValue: v.text) ?? ref.socket }
                    },
                    Field(.text("layer", "Layer in File", "ViewLayer"), .string(ref.layer)) { v in changed { $0.layer = v.text } },
                    Field(.whole("offset", "Frame Offset", 0, -10_000...10_000), .int(ref.frameOffset)) { v in changed { $0.frameOffset = v.whole } }]
        case .solid(let c):
            return [Field(.color("color", "Color", [0.18, 0.18, 0.18, 1], 0...1000), .color(SIMD4<Double>(c))) { .solid(SIMD4<Float>($0.colorValue ?? .one)) }]
        case .ellipse(let c, let r, let f, let v):
            return [Field(.number("centerX", "Center Across", 0, wide).inPixels, .of(c.x)) { .ellipse(center: [$0.single, c.y], radii: r, feather: f, velocity: v) },
                    Field(.number("centerY", "Center Down", 0, wide).inPixels, .of(c.y)) { .ellipse(center: [c.x, $0.single], radii: r, feather: f, velocity: v) },
                    Field(.pixels("radiusX", "Width", 100, 0.01...16384), .of(r.x)) { .ellipse(center: c, radii: [$0.single, r.y], feather: f, velocity: v) },
                    Field(.pixels("radiusY", "Height", 100, 0.01...16384), .of(r.y)) { .ellipse(center: c, radii: [r.x, $0.single], feather: f, velocity: v) },
                    Field(.number("feather", "Softness", 0.3, 0...1), .of(f)) { .ellipse(center: c, radii: r, feather: $0.single, velocity: v) },
                    Field(.number("moveX", "Moves Across per Frame", 0, wide).inPixels, .of(v.x)) { .ellipse(center: c, radii: r, feather: f, velocity: [$0.single, v.y]) },
                    Field(.number("moveY", "Moves Down per Frame", 0, wide).inPixels, .of(v.y)) { .ellipse(center: c, radii: r, feather: f, velocity: [v.x, $0.single]) }]
        case .matte(let id):
            return [Field(.whole("number", "Number", 1, 0...Double(UInt32.max)), .int(Int(id))) { .matte(id: UInt32(clamping: $0.whole)) }]
        case .crypto(let name): return [Field(.text("name", "Name", "Object"), .string(name)) { .crypto(name: $0.text) }]
        case .mix(let f): return [Field(.number("amount", "Amount", 0.5, 0...1), .of(f)) { .mix(factor: $0.single) }]
        case .exposure(let e):
            return [Field(.number("stops", "Exposure", 0, -32...32, help: "Each whole step doubles or halves the light."), .of(e)) { .exposure(stops: $0.single) }]
        case .grade(let gain, let offset, let saturation):
            return [Field(.vector("gain", "Multiply", .one, -64...64), .vec3(SIMD3<Double>(gain))) { .grade(gain: $0.vector, offset: offset, saturation: saturation) },
                    Field(.vector("offset", "Raise", .zero, -64...64), .vec3(SIMD3<Double>(offset))) { .grade(gain: gain, offset: $0.vector, saturation: saturation) },
                    Field(.number("saturation", "Saturation", 1, -64...64), .of(saturation)) { .grade(gain: gain, offset: offset, saturation: $0.single) }]
        case .straightGrade(let gain, let offset):
            return [Field(.vector("gain", "Multiply", .one, -64...64), .vec3(SIMD3<Double>(gain))) { .straightGrade(gain: $0.vector, offset: offset) },
                    Field(.vector("offset", "Raise", .zero, -64...64), .vec3(SIMD3<Double>(offset))) { .straightGrade(gain: gain, offset: $0.vector) }]
        case .key(let color, let tolerance, let softness):
            return [Field(.color("color", "Color", [0, 1, 0, 1]), .of(color)) { .key(color: $0.rgb, tolerance: tolerance, softness: softness) },
                    Field(.number("tolerance", "Tolerance", 0.2, 0...32), .of(tolerance)) { .key(color: color, tolerance: $0.single, softness: softness) },
                    Field(.number("softness", "Softness", 0.1, 0...32), .of(softness)) { .key(color: color, tolerance: tolerance, softness: $0.single) }]
        case .despill(let s): return [Field(.number("strength", "Strength", 1, 0...1), .of(s)) { .despill(strength: $0.single) }]
        case .blur(let r, let e):
            return [Field(.whole("radius", "Size", 8, 0...256).inPixels, .int(r)) { .blur(radius: $0.whole, edge: e) }, edge(e) { .blur(radius: r, edge: $0) }]
        case .glare(let r, let t, let i):
            return [Field(.whole("radius", "Size", 16, 0...256).inPixels, .int(r)) { .glare(radius: $0.whole, threshold: t, intensity: i) },
                    Field(.number("threshold", "Glows Above", 1, 0...1e6), .of(t)) { .glare(radius: r, threshold: $0.single, intensity: i) },
                    Field(.number("strength", "Strength", 0.5, 0...256), .of(i)) { .glare(radius: r, threshold: t, intensity: $0.single) }]
        case .defocus(let f, let a, let r):
            return [Field(.number("focus", "Focus Distance", 5, 0...1e6), .of(f)) { .defocus(focus: $0.single, aperture: a, radius: r) },
                    Field(.number("blur", "Blur per Meter", 1, 0...256).inPixels, .of(a)) { .defocus(focus: f, aperture: $0.single, radius: r) },
                    Field(.whole("limit", "Largest Blur", 8, 0...32).inPixels, .int(r)) { .defocus(focus: f, aperture: a, radius: $0.whole) }]
        case .vectorBlur(let n, let s, let r):
            return [Field(.whole("samples", "Smoothness", 16, 1...128), .int(n)) { .vectorBlur(samples: $0.whole, shutter: s, radius: r) },
                    Field(.number("shutter", "Shutter", 0.5, 0...64), .of(s)) { .vectorBlur(samples: n, shutter: $0.single, radius: r) },
                    Field(.whole("limit", "Longest Smear", 32, 0...256).inPixels, .int(r)) { .vectorBlur(samples: n, shutter: s, radius: $0.whole) }]
        case .transform(let t, let angle, let scale, let e):
            let degrees = Double(angle) * 180 / .pi
            return [Field(.number("moveX", "Move Across", 0, wide).inPixels, .of(t.x)) { .transform(translation: [$0.single, t.y], rotation: angle, scale: scale, edge: e) },
                    Field(.number("moveY", "Move Down", 0, wide).inPixels, .of(t.y)) { .transform(translation: [t.x, $0.single], rotation: angle, scale: scale, edge: e) },
                    Field(.number("angle", "Turn", 0, wide, help: "In degrees."), .float(degrees)) {
                        .transform(translation: t, rotation: Float(($0.floatValue ?? 0) * .pi / 180), scale: scale, edge: e)
                    },
                    Field(.number("scale", "Scale", 1, -10_000...10_000), .of(scale)) { .transform(translation: t, rotation: angle, scale: $0.single, edge: e) },
                    edge(e, standard: .transparent) { .transform(translation: t, rotation: angle, scale: scale, edge: $0) }]
        case .track(let o, let v):
            return [Field(.number("moveX", "Move Across", 0, wide).inPixels, .of(o.x)) { .track(origin: [$0.single, o.y], velocity: v) },
                    Field(.number("moveY", "Move Down", 0, wide).inPixels, .of(o.y)) { .track(origin: [o.x, $0.single], velocity: v) },
                    Field(.number("speedX", "Across per Frame", 0, wide).inPixels, .of(v.x)) { .track(origin: o, velocity: [$0.single, v.y]) },
                    Field(.number("speedY", "Down per Frame", 0, wide).inPixels, .of(v.y)) { .track(origin: o, velocity: [v.x, $0.single]) }]
        case .distortion(let r): return [Field(.number("distortion", "Distortion", 0, -32...32), .of(r)) { .distortion(radial: $0.single) }]
        case .denoise(let r, let s, let g):
            let guides: [(String, String)] = [("image", "Picture Only"), ("albedo", "Surface Color"), ("normal", "Direction"), ("both", "Color and Direction"),
                                              ("suppressOutliers", "Both, and Remove Bright Dots")]
            return [Field(.whole("radius", "Size", 2, 1...8), .int(r)) { .denoise(radius: $0.whole, strength: s, guidance: g) },
                    Field(.number("strength", "Strength", 1, 0...1), .of(s)) { .denoise(radius: r, strength: $0.single, guidance: g) },
                    Field(.choice("guidance", "Guided By", "image", guides), .string(g.rawValue)) {
                        .denoise(radius: r, strength: s, guidance: CompositeGuidance(rawValue: $0.text) ?? g)
                    }]
        case .group(let name, let operations):
            return [Field(.text("name", "Name", "Group"), .string(name)) { .group(name: $0.text, operations: operations) }]
                + operations.enumerated().flatMap { i, operation in
                    operation.fields.map { field in
                        Field(field.setting.inside(i, operation.summary.0), field.value) {
                            var next = operations
                            next[i] = field.change($0)
                            return .group(name: name, operations: next)
                        }
                    }
                }
        case .legacyGrade(let pipeline):
            return [Field(.toggle("enabled", "On", true), .bool(pipeline.enabled)) {
                var next = pipeline
                next.enabled = $0.boolValue ?? true
                return .legacyGrade(next)
            }] + pipeline.nodes.enumerated().flatMap { i, node in
                ([ClassicField(.toggle("on", "On", true), .bool(node.enabled)) { value in
                    var next = node
                    next.enabled = value.boolValue ?? true
                    return next
                }] + node.fields).map { field in
                    Field(field.setting.inside(i, node.name), field.value) {
                        var next = pipeline
                        next.nodes[i] = field.change($0)
                        return .legacyGrade(next)
                    }
                }
            }
        case .alpha, .mask, .invert, .over, .depthCombine, .unpremultiply, .premultiply, .toDisplay8, .fromDisplay8, .effect: return []
        }
    }
}

extension CompositeOperation {
    /// The same look on a canvas that is `factor` times as large. Limits of older operations still hold.
    func scaled(by factor: Double, from old: CompositeCanvas, to new: CompositeCanvas) -> CompositeOperation {
        guard factor != 1 || old != new else { return self }
        var next = self
        if case .effect(var effect) = self {
            for setting in effect.kind.settings where setting.isPixels {
                let most = CompositeSetting.growth * max(abs(setting.range?.lowerBound ?? 0), abs(setting.range?.upperBound ?? 0))
                effect.values[setting.key] = .float(min(most, max(-most, effect.number(setting.key) * factor)))
            }
            return .effect(effect)
        }
        for key in fields.filter(\.setting.isPixels).map(\.setting.key) {
            guard let field = next.fields.first(where: { $0.setting.key == key }), let now = field.value.floatValue else { continue }
            let range = field.setting.range ?? -1e6...1e6
            var value = min(range.upperBound, max(range.lowerBound, now * factor))
            // The center of the picture stays the center when its shape changes.
            if case .ellipse = self {
                if key == "centerX" { value += (Double(new.width) - Double(old.width) * factor) / 2 }
                if key == "centerY" { value += (Double(new.height) - Double(old.height) * factor) / 2 }
            }
            if case .int = field.setting.standard { next = field.change(.int(Int(value.rounded()))) } else { next = field.change(.float(value)) }
        }
        return next
    }
}

private extension CompositeSetting {
    /// The setting of one member of a group.
    func inside(_ index: Int, _ title: String) -> Self {
        Self(key: "\(index).\(key)", label: "\(title): \(label)", standard: standard, range: range, choices: choices, help: help, control: control, isPixels: isPixels)
    }
}

/// A setting of the earlier compositor's effects.
private struct ClassicField {
    let setting: CompositeSetting
    let value: NodeValue
    let change: (NodeValue) -> CompositorNode
    init(_ setting: CompositeSetting, _ value: NodeValue, _ change: @escaping (NodeValue) -> CompositorNode) {
        self.setting = setting
        self.value = value
        self.change = change
    }
}

private extension CompositorNode {
    var fields: [ClassicField] {
        func with(_ kind: CompositorNodeKind) -> CompositorNode {
            var next = self
            next.kind = kind
            return next
        }
        func number(_ key: String, _ label: String, _ standard: Double, _ range: ClosedRange<Double>, _ now: Double,
                    _ change: @escaping (Double) -> CompositorNodeKind) -> ClassicField {
            ClassicField(.number(key, label, standard, range), .float(now)) { with(change($0.floatValue ?? now)) }
        }
        func vector(_ key: String, _ label: String, _ standard: SIMD3<Double>, _ now: SIMD3<Double>,
                    _ change: @escaping (SIMD3<Double>) -> CompositorNodeKind) -> ClassicField {
            ClassicField(.vector(key, label, standard, -256...256), .vec3(now)) { with(change($0.vec3Value ?? now)) }
        }
        switch kind {
        case .colorBalance(let lift, let gamma, let gain):
            return [vector("shadows", "Shadows", .zero, lift) { .colorBalance(lift: $0, gamma: gamma, gain: gain) },
                    vector("midtones", "Middle Tones", .one, gamma) { .colorBalance(lift: lift, gamma: $0, gain: gain) },
                    vector("highlights", "Highlights", .one, gain) { .colorBalance(lift: lift, gamma: gamma, gain: $0) }]
        case .hueSaturation(let h, let s, let v):
            return [number("hue", "Hue", 0, -36_000...36_000, h) { .hueSaturation(hueDegrees: $0, saturation: s, value: v) },
                    number("saturation", "Saturation", 1, -256...256, s) { .hueSaturation(hueDegrees: h, saturation: $0, value: v) },
                    number("brightness", "Brightness", 1, -256...256, v) { .hueSaturation(hueDegrees: h, saturation: s, value: $0) }]
        case .glareBloom(let t, let i, let r):
            return [number("threshold", "Glows Above", 0.78, -256...256, t) { .glareBloom(threshold: $0, intensity: i, radius: r) },
                    number("strength", "Strength", 0.25, -256...256, i) { .glareBloom(threshold: t, intensity: $0, radius: r) },
                    ClassicField(.whole("size", "Size", 6, 0...512).inPixels, .int(r)) { with(.glareBloom(threshold: t, intensity: i, radius: $0.whole)) }]
        case .sharpen(let i): return [number("strength", "Strength", 0.18, -256...256, i) { .sharpen(intensity: $0) }]
        case .lensDistortion(let b, let d):
            return [number("distortion", "Distortion", 0, -256...256, b) { .lensDistortion(barrel: $0, dispersion: d) },
                    number("fringing", "Color Fringes", 0, -256...256, d) { .lensDistortion(barrel: b, dispersion: $0) }]
        case .vignette(let i, let s):
            return [number("strength", "Darkness", 0.16, -256...256, i) { .vignette(intensity: $0, softness: s) },
                    number("softness", "Softness", 0.55, -256...256, s) { .vignette(intensity: i, softness: $0) }]
        case .exposureContrast(let ev, let c):
            return [number("exposure", "Exposure", 0, -32...32, ev) { .exposureContrast(exposureEV: $0, contrast: c) },
                    number("contrast", "Contrast", 1, -256...256, c) { .exposureContrast(exposureEV: ev, contrast: $0) }]
        }
    }
}
