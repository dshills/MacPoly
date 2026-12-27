import PolyCore
import SwiftUI

/// The front and profile maps edit the same symmetric native face.
struct StudioFaceMap: View {
    @Binding var face: FaceShape
    let profile: Bool
    let editing: (Bool) -> Void
    @Namespace private var space
    @GestureState private var origin: FaceShape?
    @State private var selected: Feature?
    @State private var hovered: Feature?
    @State private var lastEdit: (before: FaceShape, after: FaceShape)?

    private static let mint = Color(red: 0.38, green: 0.94, blue: 0.82)
    private static let ink = Color(red: 0.06, green: 0.10, blue: 0.15)
    private var active: Feature? { origin == nil ? hovered ?? selected : selected }

    var body: some View {
        let drawing = Drawing(face, profile: profile)
        let border = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 0) {
            GeometryReader { box in
                Canvas { context, size in drawing.draw(in: &context, size: size) }
                    .accessibilityHidden(true)
                ForEach(profile ? [Feature.nose, .mouth, .chin] : Feature.allCases, id: \.self) { feature in
                    let point = drawing.point(feature)
                    let middle = box.size.width / 2
                    handle(feature, side: 1)
                        .position(x: middle + point.x, y: point.y)
                    if !profile && point.x > 0 {
                        handle(feature, side: -1)
                            .position(x: middle - point.x, y: point.y)
                    }
                }
            }
            .coordinateSpace(name: space)
            .frame(height: 208)
            HStack(spacing: 8) {
                if let active {
                    Text(active.rawValue).fontWeight(.semibold).foregroundStyle(Self.mint)
                    Text(hint(active))
                } else {
                    Image(systemName: "hand.draw").foregroundStyle(Self.mint)
                    Text(profile ? "Drag outward for depth, up for height" : "Drag a point to shape the face")
                }
                Spacer(minLength: 0)
            }
            .font(.system(size: 11.5)).lineLimit(1).minimumScaleFactor(0.9)
            .foregroundStyle(.white.opacity(0.82))
            .padding(.horizontal, 12).frame(height: 32)
            .background(.white.opacity(0.045))
        }
        .background(Self.ink).clipShape(border)
        .overlay(border.strokeBorder(.white.opacity(0.1)).allowsHitTesting(false))
        .onChange(of: face) { _, next in
            if next != lastEdit?.after { lastEdit = nil }
        }
        .onChange(of: origin) { if origin == nil { editing(false) } }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.studio.faceMap")
    }

    private func hint(_ feature: Feature) -> String {
        if profile && feature == .chin { return "↔ Projection   ↕ Length" }
        if profile && feature == .mouth { return "↔ Fullness   ↕ Height" }
        return feature.hint
    }

    private func handle(_ feature: Feature, side: CGFloat) -> some View {
        let lit = active == feature
        return Circle()
            .fill(lit ? Self.mint : Self.ink)
            .overlay(Circle().strokeBorder(Self.mint.opacity(lit ? 1 : 0.8), lineWidth: 1.6))
            .frame(width: lit ? 10 : 8, height: lit ? 10 : 8)
            .frame(width: 20, height: 20)
            .background(Self.mint.opacity(lit ? 0.17 : 0), in: Circle())
            .contentShape(Circle())
            .onHover { inside in
                if inside { hovered = feature } else if hovered == feature { hovered = nil }
            }
            .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .named(space))
                .updating($origin) { _, start, _ in
                    if start == nil { start = face }
                }
                .onChanged { drag in
                    editing(true)
                    adjust(feature, side: side, from: origin ?? face, by: drag.translation)
                }
                .onEnded { drag in
                    if let origin { adjust(feature, side: side, from: origin, by: drag.translation) }
                    editing(false)
                })
            .focusable()
            .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow]) { key in
                let dx = key.key == .leftArrow ? -2.0 : key.key == .rightArrow ? 2.0 : 0
                let dy = key.key == .upArrow ? -2.0 : key.key == .downArrow ? 2.0 : 0
                adjust(feature, side: side, from: face, by: CGSize(width: dx, height: dy))
                return .handled
            }
            .accessibilityLabel(feature.rawValue)
            .accessibilityIdentifier(profile ? "studio.profile.\(feature.rawValue)" : "studio.landmark.\(feature.rawValue).\(side > 0 ? "L" : "R")")
            .accessibilityAdjustableAction { direction in
                let step = direction == .increment ? 2.0 : -2.0
                let shift = feature == .chin && !profile ? CGSize(width: 0, height: step) : CGSize(width: step * side, height: 0)
                adjust(feature, side: side, from: face, by: shift)
            }
            .accessibilityHint(hint(feature))
            .help("\(feature.rawValue)  \(hint(feature))")
    }

    // The pointer can travel farther than the anatomical range. Always measure
    // from mouse-down so returning to the start restores even a nonzero preset.
    private func adjust(_ feature: Feature, side: CGFloat, from start: FaceShape, by drag: CGSize) {
        // A replacement from elsewhere in the inspector takes precedence.
        guard face == start || (lastEdit?.before == start && lastEdit?.after == face) else { return }
        selected = feature
        let next = feature.moved(start, side: side, by: drag, profile: profile)
        guard next != face else { return }
        lastEdit = next == start ? nil : (start, next)
        face = next
    }

    private enum Feature: String, CaseIterable {
        case temples = "Temples", eyes = "Eyes", cheeks = "Cheeks", nose = "Nose"
        case mouth = "Mouth", jaw = "Jaw", chin = "Chin"

        var hint: String {
            switch self {
            case .temples: "↔ Face width"
            case .eyes: "↔ Spacing   ↕ Height"
            case .cheeks: "↔ Fullness"
            case .nose: "↔ Size   ↕ Height"
            case .mouth: "↔ Width   ↕ Height"
            case .jaw: "↔ Width"
            case .chin: "↕ Face length"
            }
        }

        func moved(_ start: FaceShape, side: CGFloat, by drag: CGSize, profile: Bool) -> FaceShape {
            var result = start
            let outward = side * drag.width, up = -drag.height
            func move(_ setting: FaceShape.Setting, _ points: CGFloat) {
                result[setting] = min(1, max(-1, start[setting] + Double(points) / 40))
            }
            switch self {
            case .temples: move(.faceWidth, outward)
            case .eyes: move(.eyeSpacing, outward); move(.eyeLevel, up)
            case .cheeks: move(.cheeks, outward)
            case .nose: move(.noseSize, outward); move(.noseLevel, up)
            case .mouth: move(profile ? .lips : .mouthWidth, outward); move(.mouthLevel, up)
            case .jaw: move(.jaw, outward)
            case .chin:
                if profile { move(.chin, outward) }
                move(.faceLength, -up)
            }
            return result
        }
    }

    /// Work in the right half of the portrait with x measured from its midline.
    /// Keep the scale fixed as the chin moves, leaving space for both extremes.
    private struct Drawing {
        let face: FaceShape
        let pins: FaceLandmarks
        let profile: Bool

        init(_ face: FaceShape, profile: Bool) {
            self.face = face
            self.profile = profile
            pins = FaceLandmarks.project(face, height: 1)
        }

        func point(_ feature: Feature) -> CGPoint {
            if profile {
                switch feature {
                case .nose: return CGPoint(x: 78 + face[.noseSize] * 12, y: 117 - face[.noseLevel] * 6)
                case .mouth: return CGPoint(x: 62 + face[.lips] * 8, y: 151 - face[.mouthLevel] * 6)
                case .chin: return CGPoint(x: 53 + face[.chin] * 13, y: 186 + face[.faceLength] * 7)
                default: break
                }
            }
            switch feature {
            case .temples: return CGPoint(x: 66 + 5 * face[.faceWidth], y: 80)
            case .eyes: return project(pins.rightEye)
            case .cheeks: return project(pins.cheek ?? [0.782, 0.69])
            case .nose: return project(pins.nose)
            case .mouth:
                // Even on a narrow anime jaw, keep a separate hit target for
                // each corner without crowding either the nose or jaw points.
                var p = project(pins.mouthRight)
                if face.style == .anime { p.x = 5 + 0.7 * p.x }
                return p
            case .jaw: return project(pins.jaw ?? [0.718, 0.84])
            case .chin: return project(pins.chin)
            }
        }

        private func project(_ p: FaceLandmarks.Point) -> CGPoint {
            CGPoint(x: (p.x - 0.5) * 206, y: 10 + p.y * 180)
        }

        private func drawProfile(_ context: inout GraphicsContext, _ size: CGSize) {
            context.translateBy(x: size.width / 2, y: 0)
            let nose = point(.nose), lips = point(.mouth), chin = point(.chin)
            let line = Color(red: 0.58, green: 0.74, blue: 0.85)
            var outline = Path()
            outline.move(to: CGPoint(x: -35, y: 192))
            outline.addCurve(to: CGPoint(x: -75, y: 88), control1: CGPoint(x: -26, y: 130), control2: CGPoint(x: -83, y: 147))
            outline.addCurve(to: CGPoint(x: 55, y: 70), control1: CGPoint(x: -82, y: -8), control2: CGPoint(x: 50, y: -16))
            outline.addCurve(to: nose, control1: CGPoint(x: 60, y: 89), control2: CGPoint(x: 47, y: 90))
            outline.addQuadCurve(to: CGPoint(x: 56, y: nose.y + 12), control: CGPoint(x: nose.x + 2, y: nose.y + 10))
            outline.addQuadCurve(to: lips, control: CGPoint(x: 53, y: lips.y - 7))
            outline.addCurve(to: chin, control1: CGPoint(x: lips.x + 4, y: lips.y + 13), control2: CGPoint(x: chin.x - 8, y: chin.y - 22))
            outline.addQuadCurve(to: CGPoint(x: -17, y: 152), control: CGPoint(x: 25, y: chin.y + 5))
            context.fill(outline, with: .color(line.opacity(0.09)))
            context.stroke(outline, with: .color(line), lineWidth: 1.6)
            var details = Path()
            details.addEllipse(in: CGRect(x: -24, y: 98, width: 20, height: 35))
            details.addLines([CGPoint(x: 28, y: 98), CGPoint(x: 44, y: 92), CGPoint(x: 43, y: 102), CGPoint(x: 28, y: 98)])
            details.move(to: CGPoint(x: 23, y: 87))
            details.addQuadCurve(to: CGPoint(x: 48, y: 85), control: CGPoint(x: 34, y: 78))
            details.move(to: lips)
            details.addLine(to: CGPoint(x: 38, y: lips.y))
            context.stroke(details, with: .color(line.opacity(0.85)), lineWidth: 1.5)
            for (name, point) in [("Nose", nose), ("Lips", lips), ("Chin", chin)] {
                context.draw(Text(name).font(.caption).foregroundColor(line),
                             at: CGPoint(x: point.x + 14, y: point.y), anchor: .leading)
            }
        }

        func draw(in context: inout GraphicsContext, size: CGSize) {
            if profile { drawProfile(&context, size); return }
            let slate = Color(red: 0.56, green: 0.70, blue: 0.84)
            let temple = point(.temples), cheek = point(.cheeks), jaw = point(.jaw), chin = point(.chin)
            let eye = point(.eyes), nose = point(.nose), mouth = point(.mouth)
            context.translateBy(x: size.width / 2, y: 0)
            var guides = Path()
            guides.addLines([CGPoint(x: 0, y: 5), CGPoint(x: 0, y: size.height - 5)])
            let edge = size.width / 2 - 16
            guides.move(to: CGPoint(x: -edge, y: eye.y))
            guides.addLine(to: CGPoint(x: edge, y: eye.y))
            context.stroke(guides, with: .color(slate.opacity(0.24)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 4]))

            var outline = Path()
            outline.move(to: CGPoint(x: 0, y: 10))
            outline.addCurve(to: temple, control1: CGPoint(x: temple.x * 0.68, y: 10), control2: CGPoint(x: temple.x, y: 36))
            outline.addCurve(to: cheek, control1: CGPoint(x: temple.x, y: 103), control2: CGPoint(x: cheek.x + 3, y: cheek.y - 14))
            outline.addQuadCurve(to: jaw, control: CGPoint(x: cheek.x - 3, y: jaw.y - 9))
            let chinWidth: CGFloat = face.style == .anime ? 9 : 20
            outline.addCurve(to: chin, control1: CGPoint(x: jaw.x * 0.78, y: jaw.y + 9), control2: CGPoint(x: chinWidth, y: chin.y))

            var lines = Path()
            lines.move(to: CGPoint(x: temple.x - 1, y: 102))
            lines.addCurve(to: cheek, control1: CGPoint(x: temple.x + 15, y: 92), control2: CGPoint(x: temple.x + 6, y: cheek.y + 3))
            if let inner = pins.innerEye, let outer = pins.outerEye, let top = pins.upperLid, let bottom = pins.lowerLid {
                let a = project(inner), b = project(outer), mid = (a.y + b.y) / 2
                let high = project(top).y, low = project(bottom).y
                lines.move(to: a)
                lines.addQuadCurve(to: b, control: CGPoint(x: eye.x, y: 2 * high - mid))
                lines.addQuadCurve(to: a, control: CGPoint(x: eye.x, y: 2 * low - mid))
                let brow = high - 10 - (face.style == .anime ? 4 * face[.browHeight] : 0)
                lines.move(to: CGPoint(x: a.x - 2, y: brow + 2))
                lines.addQuadCurve(to: CGPoint(x: b.x + 4, y: brow + 1), control: CGPoint(x: eye.x, y: brow - 6))
            }
            let wing = (face.style == .anime ? 7 : 10) * (1 + 0.35 * face[.noseSize])
            lines.move(to: CGPoint(x: 4, y: eye.y + 4))
            lines.addQuadCurve(to: CGPoint(x: wing, y: nose.y), control: CGPoint(x: 4, y: nose.y - 6))
            lines.addQuadCurve(to: CGPoint(x: 0, y: nose.y + 3), control: CGPoint(x: wing + 2, y: nose.y + 4))
            if let top = pins.upperLip, let bottom = pins.lowerLip {
                lines.move(to: project(top))
                lines.addQuadCurve(to: mouth, control: CGPoint(x: mouth.x * 0.4, y: project(top).y - 2))
                lines.addQuadCurve(to: project(bottom), control: CGPoint(x: mouth.x * 0.55, y: project(bottom).y))
                lines.move(to: CGPoint(x: 0, y: mouth.y + 0.7))
                lines.addLine(to: mouth)
            }
            for side in [1.0, -1.0] {
                var half = context
                half.scaleBy(x: side, y: 1)
                half.fill(outline, with: .linearGradient(Gradient(colors: [slate.opacity(0.13), slate.opacity(0.04)]),
                                                        startPoint: .zero, endPoint: chin))
                half.stroke(outline, with: .color(slate.opacity(0.85)), lineWidth: 1.4)
                half.stroke(lines, with: .color(slate.opacity(0.78)), style: StrokeStyle(lineWidth: 1.2, lineCap: .round))
            }
        }
    }
}
