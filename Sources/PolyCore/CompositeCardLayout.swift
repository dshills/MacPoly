import CoreGraphics
import Foundation

/// Where everything on a compositing card lies.
public struct CompositeCardLayout {
    public enum Content {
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
        /// How the finished picture gets its screen colors.
        case tone
    }

    public struct Row: Identifiable {
        public let id: String
        public let content: Content
        public let y: CGFloat
        public let height: CGFloat
    }

    public static let width: CGFloat = 244
    public static let header: CGFloat = 32
    public static let picture = CGSize(width: 136, height: 76)
    public static let inset: CGFloat = 12
    /// The editors of the material nodes, which ramps and curves share.
    static let ramp: CGFloat = 104, curves: CGFloat = 214
    public static let resultName = "Result"

    public let rows: [Row]
    public let top: CGFloat
    public let size: CGSize
    public let output: CompositeSocket?

    /// Some rows look at more than their own card.
    public var readsProject: Bool {
        rows.contains { row in
            switch row.content {
            case .targets, .source, .pass, .tone: true
            default: false
            }
        }
    }

    public init(_ node: CompositeNode, linked: Set<String>, isPictureSource: Bool = false, picture: Bool) {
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
    public init(outputs: [String], picture: Bool) {
        self.init(outputs.map(Content.output) + [.tone], linked: [], output: nil, picture: picture)
    }

    private init(_ content: [Content], linked: Set<String>, output: CompositeSocket?, picture: Bool) {
        self.output = output
        top = (picture ? Self.picture.height : 26) + 12
        var y = Self.header + top + 2, rows: [Row] = []
        for item in content {
            let (id, height): (String, CGFloat) = switch item {
            case .setting(let setting): (setting.key, Self.height(setting))
            case .input(let port, let setting): ("in." + port.name, linked.contains(port.name) ? 24 : setting.map(Self.height) ?? 24)
            case .ramp: ("ramp", Self.ramp)
            case .curves: ("curves", Self.curves)
            case .targets(let setting): (setting.key, 56)
            case .source(let setting): (setting.key, 28)
            case .pass: ("pass", 28)
            case .output(let name): ("out." + name, 24)
            case .tone: ("tone", 28)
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
    public var resultY: CGFloat { Self.header + 6 + 13 }

    public static func socketY(in row: Row) -> CGFloat { row.height > 40 ? 13 : row.height / 2 }

    /// The middle of the socket of an input. A card without that row takes its wires below the header, as the canvas does.
    public func inputY(_ port: String) -> CGFloat { rows.first { $0.id == "in." + port }.map { $0.y + Self.socketY(in: $0) } ?? 44 }

    /// Points along a wire as the canvas draws it at its normal size.
    public static func wire(from a: SIMD2<Double>, to b: SIMD2<Double>) -> [SIMD2<Double>] {
        let reach = max(36, min(160, abs(b.x - a.x) * 0.5)), c = a + [reach, 0], d = b - [reach, 0]
        return (0...48).map { i in
            let t = Double(i) / 48, s = 1 - t
            return s * s * s * a + 3 * s * s * t * c + (3 * s * t * t * d + t * t * t * b)
        }
    }
}
