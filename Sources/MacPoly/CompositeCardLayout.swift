import CoreGraphics
import PolyCore
import SwiftUI

extension CompositeCardLayout {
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
            case .liftGammaGain: "circle.lefthalf.filled"
            case .offsetPowerSlope: "slider.horizontal.3"
            case .hueSaturation: "paintpalette"
            case .brightnessContrast: "circle.lefthalf.filled"
            case .curves: "point.topleft.down.to.point.bottomright.curvepath"
            case .colorRamp: "rectangle.lefthalf.inset.filled"
            case .vignette: "camera.metering.center.weighted"
            case .filmGrain: "film"
            case .glare: "sun.max"
            case .defocus: "camera.aperture"
            case .filter: "square.grid.3x3"
            case .gaussianBlur: "circle.dotted"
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
