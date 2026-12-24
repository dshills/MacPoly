import CoreGraphics
import Foundation
import PolyCore
import SwiftUI

/// Where everything on a compositing card lies.
struct CompositeCardLayout {
    enum Content {
        case setting(CompositeSetting)
        /// A socket on the left edge, with the value that counts while nothing is connected.
        case input(CompositePort, CompositeSetting?)
        case ramp, curves
        case targets(CompositeSetting)
        case source(CompositeSetting)
        /// Which part of a render the source reads.
        case pass
        /// What the finished picture is made from.
        case output(String)
    }

    struct Row: Identifiable {
        let id: String
        let content: Content
        let y: CGFloat
        let height: CGFloat
    }

    static let width: CGFloat = 244
    static let header: CGFloat = 32
    static let picture = CGSize(width: 136, height: 76)
    static let inset: CGFloat = 12
    static let resultName = "Result"

    let rows: [Row]
    let top: CGFloat
    let size: CGSize
    let output: CompositeSocket?

    /// Some rows look at more than their own card.
    var readsProject: Bool {
        rows.contains { row in
            switch row.content {
            case .targets, .source, .pass: true
            default: false
            }
        }
    }

    init(_ node: CompositeNode, linked: Set<String>, isPictureSource: Bool = false, picture: Bool) {
        let info = node.operation.info
        var content = info.ports.filter { port in !info.settings.contains { $0.socket == port.name } }.map { Content.input($0, nil) }
        for setting in info.settings {
            if let port = info.ports.first(where: { $0.name == setting.socket }) {
                content.append(.input(port, setting))
                continue
            }
            if let needs = setting.needs, !needs.values.contains(node.operation.value(needs.key).stringValue ?? "") { continue }
            switch setting.control {
            case .ramp: content.append(.ramp)
            case .curves: content.append(.curves)
            case .objects, .materials: content.append(.targets(setting))
            case .source: content.append(.source(setting))
            case .plain:
                if case .input(let reference) = node.operation {
                    // Kind and layer follow from the pass, unless an older graph names something of its own.
                    if setting.key == "pass" { if !isPictureSource { content.append(.pass) }; continue }
                    if setting.key == "socket" || (setting.key == "layer" && reference.layer == "ViewLayer") || (setting.key == "offset" && isPictureSource) { continue }
                }
                content.append(.setting(setting))
            }
        }
        self.init(content, linked: linked, output: info.output, picture: picture)
    }

    /// The card at the end that stands for the finished picture.
    init(outputs: [String], picture: Bool) {
        self.init(outputs.map(Content.output), linked: [], output: nil, picture: picture)
    }

    private init(_ content: [Content], linked: Set<String>, output: CompositeSocket?, picture: Bool) {
        self.output = output
        top = (picture ? Self.picture.height : 26) + 12
        var y = Self.header + top + 2, rows: [Row] = []
        for item in content {
            let (id, height): (String, CGFloat) = switch item {
            case .setting(let setting): (setting.key, Self.height(setting))
            case .input(let port, let setting): ("in." + port.name, linked.contains(port.name) ? 24 : setting.map(Self.height) ?? 24)
            case .ramp: ("ramp", MaterialNodeLayout.ramp)
            case .curves: ("curves", MaterialNodeLayout.curves)
            case .targets(let setting): (setting.key, 56)
            case .source(let setting): (setting.key, 28)
            case .pass: ("pass", 28)
            case .output(let name): ("out." + name, 24)
            }
            rows.append(Row(id: id, content: item, y: y, height: height))
            y += height
        }
        self.rows = rows
        size = CGSize(width: Self.width, height: y + (rows.isEmpty ? 0 : 8))
    }

    private static func height(_ setting: CompositeSetting) -> CGFloat {
        if case .vec3 = setting.standard { 50 } else { 27 }
    }

    /// The middle of the only output.
    var resultY: CGFloat { Self.header + 6 + 13 }

    static func socketY(in row: Row) -> CGFloat { row.height > 40 ? 13 : row.height / 2 }

    func card(_ id: NodeID, at position: SIMD2<Double>) -> NodeBoardCard {
        let ins = rows.compactMap { row -> NodeBoardCard.Socket? in
            let (name, color): (String, Color)
            switch row.content {
            case .input(let port, _): (name, color) = (port.name, port.socket.wire)
            case .output(let output): (name, color) = (output, CompositeSocket.color.wire)
            default: return nil
            }
            return .init(name: name, color: color, point: CGPoint(x: 0, y: row.y + Self.socketY(in: row)), row: row.y..<row.y + row.height)
        }
        let outs = output.map { [NodeBoardCard.Socket(name: Self.resultName, color: $0.wire, point: CGPoint(x: Self.width, y: resultY))] } ?? []
        return NodeBoardCard(id: id, position: position, size: size, inputs: ins, outputs: outs)
    }
}

extension CompositeCategory {
    var symbol: String {
        switch self {
        case .input: "photo"
        case .color: "paintpalette"
        case .light: "sun.max"
        case .mask: "circle.lefthalf.filled.inverse"
        case .combine: "square.on.square"
        case .place: "arrow.up.and.down.and.arrow.left.and.right"
        case .older: "clock.arrow.circlepath"
        }
    }

    var tint: Color {
        switch self {
        case .input: Color(red: 0.36, green: 0.53, blue: 0.93)
        case .color: Color(red: 0.86, green: 0.62, blue: 0.10)
        case .light: Color(red: 0.92, green: 0.48, blue: 0.22)
        case .mask: Color(red: 0.42, green: 0.46, blue: 0.56)
        case .combine: Color(red: 0.62, green: 0.42, blue: 0.90)
        case .place: Color(red: 0.16, green: 0.66, blue: 0.56)
        case .older: Color(red: 0.52, green: 0.50, blue: 0.48)
        }
    }
}

extension CompositeOperation {
    var symbol: String {
        switch self {
        case .input: "photo"
        case .solid: "paintbrush.pointed"
        case .ellipse: "oval"
        case .exposure: "plusminus.circle"
        case .blur: "drop"
        case .denoise: "sparkles"
        case .vectorBlur: "wind"
        case .invert: "circle.righthalf.filled"
        case .alpha: "checkerboard.rectangle"
        case .mask: "scissors"
        case .over: "square.2.layers.3d.top.filled"
        case .mix: "circle.grid.cross"
        case .depthCombine: "square.3.layers.3d"
        case .effect(let effect):
            switch effect.kind {
            case .colorBalance: "circle.hexagongrid"
            case .hueSaturation: "paintpalette"
            case .brightnessContrast: "circle.lefthalf.filled"
            case .curves: "point.topleft.down.to.point.bottomright.curvepath"
            case .colorRamp: "rectangle.lefthalf.inset.filled"
            case .vignette: "camera.metering.center.weighted"
            case .filmGrain: "film"
            case .glare: "sun.max"
            case .defocus: "camera.aperture"
            case .sharpen: "triangle"
            case .lens: "circle.circle"
            case .greenScreen: "person.crop.rectangle"
            case .brightnessKey: "sun.min"
            case .objectMask: "cube"
            case .materialMask: "circle.lefthalf.filled.inverse"
            case .depthMask: "mountain.2"
            case .evenMask: "circle.fill"
            case .combineMasks: "circle.grid.2x1"
            case .refineMask: "arrow.up.left.and.arrow.down.right"
            case .blend: "square.on.square"
            case .separateChannel, .combineChannels: "square.stack.3d.up"
            case .toColor: "eye"
            }
        default: info.category.symbol
        }
    }
}

extension CompositeSocket {
    /// Wires and dots. Dark enough for a light canvas and bright enough for a dark one.
    var wire: Color {
        switch self {
        case .color, .straight, .display8, .albedo: Color(red: 0.93, green: 0.66, blue: 0.12)
        case .mask, .crypto: Color(red: 0.55, green: 0.60, blue: 0.68)
        case .depth: Color(red: 0.18, green: 0.74, blue: 0.72)
        case .normal, .motion: Color(red: 0.50, green: 0.52, blue: 0.96)
        case .id: Color(red: 0.86, green: 0.42, blue: 0.62)
        }
    }

    /// Completes "takes a …".
    var plainName: String {
        switch self {
        case .color, .albedo, .straight, .display8: "picture"
        case .mask, .crypto: "mask"
        case .depth: "distance"
        case .normal: "direction"
        case .motion: "motion"
        case .id: "number"
        }
    }
}
