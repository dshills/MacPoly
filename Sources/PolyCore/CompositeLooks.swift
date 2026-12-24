import Foundation
import simd

/// Ready looks. Each makes an ordinary graph that can be edited further.
public enum CompositeLook: String, CaseIterable, Codable, Sendable, Identifiable {
    case studio, softGlow, cinema, crisp, noir, dreamy, depthHaze, shallowFocus, objectInColor

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .studio: "Studio"
        case .softGlow: "Soft Glow"
        case .cinema: "Cinema"
        case .crisp: "Crisp"
        case .noir: "Noir"
        case .dreamy: "Dreamy"
        case .depthHaze: "Depth Haze"
        case .shallowFocus: "Shallow Focus"
        case .objectInColor: "Object in Color"
        }
    }

    public var help: String {
        switch self {
        case .studio: "A gentle finish: a little contrast, glow and detail, with slightly darker edges."
        case .softGlow: "Bright areas shine gently into their surroundings."
        case .cinema: "Cool shadows, warm highlights and darker edges."
        case .crisp: "More detail, contrast and color."
        case .noir: "Black and white with deep shadows and film grain."
        case .dreamy: "Pale, hazy and glowing."
        case .depthHaze: "Distant things fade into bluish air."
        case .shallowFocus: "Sharp at one distance, blurred in front and behind."
        case .objectInColor: "The chosen objects keep their color, the rest turns gray."
        }
    }

    public struct Options: Sendable, Hashable {
        /// Distance from the camera to the subject in meters. Haze starts and focus lies there.
        public var distance: Double
        /// What Object in Color keeps. Without any, everything keeps its color.
        public var objects: [ObjectID]
        public init(distance: Double = 5, objects: [ObjectID] = []) {
            self.distance = distance
            self.objects = objects
        }
    }

    public func graph(canvas: CompositeCanvas, options: Options = .init()) throws -> CompositeGraph {
        guard options.distance.isFinite, (0.001...100_000).contains(options.distance) else {
            throw CompositeError("The distance to the subject goes from 0.001 to 100000 meters.")
        }
        var graph = CompositeGraph.starter(canvas: canvas)
        let render = graph.nodes[0].id
        var last = render
        func color(_ r: Double, _ g: Double, _ b: Double) -> NodeValue { .color([r, g, b, 1]) }
        // Lengths were chosen on a picture 540 pixels high.
        func length(_ x: Double, _ range: ClosedRange<Double>) -> NodeValue {
            .float(min(range.upperBound, max(range.lowerBound, x * Double(canvas.height) / 540)))
        }
        func place(_ operation: CompositeOperation, _ name: String, _ inputs: [(String, NodeID)] = []) throws -> NodeID {
            let id = try graph.add(operation, name: name)
            for (port, from) in inputs { try graph.connect(from, to: id, port: port) }
            return id
        }
        func apply(_ kind: CompositeEffectKind, _ values: [String: NodeValue], _ more: [(String, NodeID)] = []) throws {
            last = try place(.effect(.init(kind, values)), kind.title, [("Image", last)] + more)
        }
        func depth() throws -> NodeID { try place(.input(.init("Render", pass: "Depth", socket: .depth)), "Distance") }
        switch self {
        case .studio:
            try apply(.sharpen, ["strength": .float(0.25), "radius": length(1.2, 0.5...32)])
            try apply(.brightnessContrast, ["brightness": .float(0.05), "contrast": .float(0.08)])
            try apply(.glare, ["threshold": .float(0.78), "strength": .float(0.2), "size": length(36, 1...256)])
            try apply(.vignette, ["strength": .float(0.2)])
        case .softGlow:
            try apply(.glare, ["threshold": .float(0.7), "strength": .float(0.45), "size": length(60, 1...256)])
        case .cinema:
            try apply(.brightnessContrast, ["contrast": .float(0.15)])
            try apply(.colorBalance, ["shadows": color(0.95, 1.0, 1.04), "midtones": color(0.97, 1.0, 1.04), "highlights": color(1.07, 1.01, 0.92)])
            try apply(.hueSaturation, ["saturation": .float(1.1)])
            try apply(.vignette, ["strength": .float(0.45)])
        case .crisp:
            try apply(.sharpen, ["strength": .float(0.7), "radius": length(1.4, 0.5...32)])
            try apply(.brightnessContrast, ["contrast": .float(0.12)])
            try apply(.hueSaturation, ["saturation": .float(1.12)])
        case .noir:
            try apply(.hueSaturation, ["saturation": .float(0)])
            try apply(.brightnessContrast, ["contrast": .float(0.4)])
            try apply(.vignette, ["strength": .float(0.7), "size": .float(1.05)])
            try apply(.filmGrain, ["strength": .float(0.18), "size": length(1.5, 0.5...16)])
        case .dreamy:
            try apply(.brightnessContrast, ["contrast": .float(-0.15), "brightness": .float(0.15)])
            try apply(.glare, ["threshold": .float(0.25), "strength": .float(0.5), "size": length(90, 1...256)])
            try apply(.colorBalance, ["shadows": color(1.05, 1.02, 1.07), "highlights": color(1.03, 0.99, 1.02)])
            try apply(.hueSaturation, ["saturation": .float(0.9)])
        case .depthHaze:
            let mask = try place(.effect(.init(.depthMask, ["near": .float(options.distance), "far": .float(min(100_000, options.distance * 8))])), "Haze by Distance",
                                 [("Depth", depth())])
            let air = try place(.solid([0.55, 0.66, 0.78, 1]), "Air")
            try apply(.blend, ["amount": .float(0.75)], [("Blend", air), ("Mask", mask)])
        case .shallowFocus:
            try apply(.defocus, ["focus": .float(options.distance), "sharp": .float(options.distance * 0.1), "blur": length(18, 0...64), "limit": length(24, 0...64)],
                      [("Depth", depth())])
        case .objectInColor:
            var chosen = CompositeEffect(.objectMask)
            chosen.targets = options.objects.map(\.rawValue)
            let mask = try place(.effect(chosen), "Chosen Objects")
            try apply(.hueSaturation, ["saturation": .float(0)])
            try apply(.blend, [:], [("Blend", render), ("Mask", mask)])
        }
        graph.outputs[0].node = last
        graph.tidy()
        try graph.validateStructure()
        return graph
    }
}
