import AppKit
import PolyCore
import SwiftUI

/// Where everything on a node card lies, so that wires, drops and free places can be worked out without drawing it.
struct MaterialNodeLayout {
    enum Content {
        case setting(ShaderNodeSetting)
        /// A socket on the left edge, with the value that counts while nothing is connected.
        case input(ShaderNodeSocket, ShaderNodeSetting?)
        case ramp, curves, image
    }

    struct Row: Identifiable {
        let id: String
        let content: Content
        let y: CGFloat
        let height: CGFloat
    }

    static let width: CGFloat = 244
    static let ramp: CGFloat = 104
    static let curves: CGFloat = 214
    static let header: CGFloat = 32
    static let outputRow: CGFloat = 22
    static let picture: CGFloat = 60
    static let inset: CGFloat = 12

    let outputs: [ShaderNodeSocket]
    let rows: [Row]
    /// Height of the part that holds the picture and the outputs.
    let top: CGFloat
    let size: CGSize

    init(_ node: ShaderNode, linked: Set<String>, picture: Bool) {
        outputs = node.kind.outputs
        top = max(CGFloat(outputs.count) * Self.outputRow, picture || outputs.isEmpty ? Self.picture : 0) + 10
        let active = Set(node.activeSettings(linked: []).map(\.key))
        var content: [Content] = switch node.kind {
        case .colorRamp: [.ramp]
        case .colorCurves: [.curves]
        case .imageTexture: [.image]
        default: []
        }
        let settings = node.kind.settings, inputs = node.kind.inputs
        let plain = inputs.filter { socket in !settings.contains { $0.socket == socket.name } }.map { Content.input($0, nil) }
        func isLast(_ item: Content) -> Bool { if case .input(let socket, _) = item { socket.name == "Normal" } else { false } }
        content += plain.filter { !isLast($0) }
        for setting in settings {
            if let socket = inputs.first(where: { $0.name == setting.socket }) {
                if active.contains(setting.key) || linked.contains(socket.name) { content.append(.input(socket, setting)) }
            } else if active.contains(setting.key) { content.append(.setting(setting)) }
        }
        content += plain.filter(isLast)

        var y = Self.header + top + 2
        var rows: [Row] = []
        for item in content {
            let (id, height): (String, CGFloat) = switch item {
            case .setting(let setting): (setting.key, Self.height(setting))
            case .input(let socket, let setting): ("in." + socket.name, linked.contains(socket.name) ? 24 : setting.map(Self.height) ?? 24)
            case .ramp: ("ramp", Self.ramp)
            case .curves: ("curves", Self.curves)
            case .image: ("image", 50)
            }
            rows.append(Row(id: id, content: item, y: y, height: height))
            y += height
        }
        self.rows = rows
        size = CGSize(width: Self.width, height: y + (rows.isEmpty ? 0 : 8))
    }

    private static func height(_ setting: ShaderNodeSetting) -> CGFloat {
        if case .vec3 = setting.standard { 50 } else { 27 }
    }

    func outputY(_ index: Int) -> CGFloat {
        Self.header + (top - CGFloat(outputs.count) * Self.outputRow) / 2 + (CGFloat(index) + 0.5) * Self.outputRow
    }

    static func socketY(in row: Row) -> CGFloat { row.height > 40 ? 13 : row.height / 2 }

    /// The end of a wire, measured from the top left of the card.
    func point(of socket: String, output: Bool) -> CGPoint {
        if output { return CGPoint(x: Self.width, y: outputY(outputs.firstIndex { $0.name == socket } ?? 0)) }
        for row in rows { if case .input(let item, _) = row.content, item.name == socket { return CGPoint(x: 0, y: row.y + Self.socketY(in: row)) } }
        return CGPoint(x: 0, y: Self.header + 12)
    }

    /// The same places, in the form the board works with.
    func card(_ id: NodeID, at position: SIMD2<Double>) -> NodeBoardCard {
        let ins = rows.compactMap { row -> NodeBoardCard.Socket? in
            guard case .input(let socket, _) = row.content else { return nil }
            return .init(name: socket.name, color: socket.type.wire, point: CGPoint(x: 0, y: row.y + Self.socketY(in: row)), row: row.y..<row.y + row.height)
        }
        let outs = outputs.enumerated().map { i, socket in
            NodeBoardCard.Socket(name: socket.name, color: socket.type.wire, point: CGPoint(x: Self.width, y: outputY(i)))
        }
        return NodeBoardCard(id: id, position: position, size: size, inputs: ins, outputs: outs)
    }

    var inputs: [ShaderNodeSocket] {
        rows.compactMap { if case .input(let socket, _) = $0.content { socket } else { nil } }
    }
}

extension ShaderNodeCategory {
    var symbol: String {
        switch self {
        case .input: "arrow.right.circle"
        case .texture: "circle.hexagongrid"
        case .color: "paintpalette"
        case .bumps: "mountain.2"
        case .vector: "move.3d"
        case .numbers: "function"
        case .output: "circle.lefthalf.filled"
        }
    }

    var tint: Color {
        switch self {
        case .input: Color(red: 0.36, green: 0.53, blue: 0.93)
        case .texture: Color(red: 0.92, green: 0.52, blue: 0.20)
        case .color: Color(red: 0.86, green: 0.66, blue: 0.10)
        case .bumps: Color(red: 0.62, green: 0.42, blue: 0.90)
        case .vector: Color(red: 0.42, green: 0.46, blue: 0.90)
        case .numbers: Color(red: 0.16, green: 0.68, blue: 0.48)
        case .output: Color(red: 0.90, green: 0.32, blue: 0.44)
        }
    }
}

extension ShaderNodeKind {
    var symbol: String {
        switch self {
        case .imageTexture: "photo"
        case .noiseTexture: "cloud"
        case .waveTexture: "water.waves"
        case .checkerTexture: "checkerboard.rectangle"
        case .brickTexture: "square.split.bottomrightquarter"
        case .whiteNoiseTexture: "circle.dotted"
        case .colorCurves: "point.topleft.down.to.point.bottomright.curvepath"
        case .value: "number"
        case .rgb: "eyedropper"
        default: category.symbol
        }
    }

    /// Where a wire goes when it is dropped on the card itself.
    func mainInput(for type: NodeSocketType, from source: ShaderNodeKind) -> ShaderNodeSocket? {
        func named(_ name: String) -> ShaderNodeSocket? { inputs.first { $0.name == name } }
        let bends = source.category == .bumps
        switch self {
        case .principledOutput: return bends ? named("Normal") : type == .float ? named("Roughness") : named("BaseColor")
        case .mixColor: return type == .float ? named("Fac") : named("ColorA")
        case .colorCurves, .invertColor: return named("Color")
        case .bump: return bends ? named("Normal") : named("Height")
        case .checkerTexture, .brickTexture: return type == .color ? named("ColorA") : named("Vector")
        default: return inputs.first
        }
    }

    func mainOutput(for type: NodeSocketType?) -> ShaderNodeSocket? { outputs.first { $0.type == type } ?? outputs.first }
}

extension NodeSocketType {
    /// Wires and dots. Dark enough for a light canvas and bright enough for a dark one.
    var wire: Color {
        switch self {
        case .color: Color(red: 0.93, green: 0.66, blue: 0.12)
        case .vec3: Color(red: 0.50, green: 0.52, blue: 0.96)
        default: Color(red: 0.18, green: 0.74, blue: 0.52)
        }
    }

    var plainName: String {
        switch self { case .color: "color"; case .vec3: "position or direction"; default: "number" }
    }
}

/// Graphs store linear light. Everything on screen is sRGB.
extension Color {
    init(graph color: SIMD4<Double>) {
        self.init(.sRGBLinear, red: min(1, max(0, color.x)), green: min(1, max(0, color.y)), blue: min(1, max(0, color.z)),
                  opacity: min(1, max(0, color.w)))
    }

    /// Nil when the color cannot be read.
    var graphColor: SIMD4<Double>? {
        guard let space = CGColorSpace(name: CGColorSpace.linearSRGB).flatMap(NSColorSpace.init(cgColorSpace:)),
              let color = NSColor(self).usingColorSpace(space) else { return nil }
        func tidy(_ x: CGFloat) -> Double { min(1, max(0, (Double(x) * 1e6).rounded() / 1e6)) }
        return SIMD4(tidy(color.redComponent), tidy(color.greenComponent), tidy(color.blueComponent), tidy(color.alphaComponent))
    }
}

/// Light and dark squares behind a color that may be see-through.
struct CheckerPattern: View {
    var square: CGFloat = 5
    var body: some View {
        Canvas { context, size in
            context.fill(Path(CGRect(origin: .zero, size: size)), with: .color(Color(white: 0.82)))
            for row in 0...Int(size.height / square) {
                for column in 0...Int(size.width / square) where (row + column) % 2 == 1 {
                    context.fill(Path(CGRect(x: CGFloat(column) * square, y: CGFloat(row) * square, width: square, height: square)), with: .color(Color(white: 0.6)))
                }
            }
        }
        .accessibilityHidden(true)
    }
}
