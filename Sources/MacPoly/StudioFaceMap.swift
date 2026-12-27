import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI

/// Shared face landmarks and optional, signed offsets on the front map.
struct StudioFaceMap: View {
    @Binding var face: FaceShape
    let profile: Bool
    let editing: (Bool) -> Void
    let session: CharacterStudioSession
    @Namespace private var space
    @GestureState private var origin: FaceShape?
    @State private var selected: Feature?
    @State private var hovered: Feature?
    @State private var lastEdit: (before: FaceShape, after: FaceShape)?

    private static let mint = Color(red: 0.38, green: 0.94, blue: 0.82)
    private static let ink = Color(red: 0.06, green: 0.10, blue: 0.15)
    private var active: Feature? { origin == nil ? hovered ?? selected : selected }

    var body: some View {
        let sculpt = !profile && session.contourSide != "Linked"
        let drawing = Drawing(face, profile: profile, left: session.recipe[contour: true], right: session.recipe[contour: false])
        let border = RoundedRectangle(cornerRadius: 12, style: .continuous)
        VStack(spacing: 0) {
            GeometryReader { box in
                Canvas { context, size in drawing.draw(in: &context, size: size) }
                    .accessibilityHidden(true)
                if sculpt {
                    ContourHandles(session: session, left: session.contourSide == "Left",
                                   pins: [drawing.point(.cheeks), drawing.point(.jaw),
                                          drawing.point(.cheeks, left: false), drawing.point(.jaw, left: false)])
                        .frame(width: box.size.width, height: box.size.height)
                } else {
                    ForEach(profile ? [Feature.nose, .mouth, .chin] : Feature.allCases, id: \.self) { feature in
                        let point = drawing.point(feature)
                        let middle = box.size.width / 2
                        handle(feature, side: 1)
                            .position(x: middle + point.x, y: point.y)
                        if !profile && point.x > 0 {
                            handle(feature, side: -1)
                                .position(x: middle - drawing.point(feature, left: false).x, y: point.y)
                        }
                    }
                }
            }
            .coordinateSpace(name: space)
            .frame(height: 208)
            HStack(spacing: 8) {
                if sculpt {
                    Image(systemName: "arrow.left.and.right").foregroundStyle(Self.mint)
                    Text("Drag either side • Outward to build up")
                } else if let active {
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

        let leftContour, rightContour: StudioCharacter.Contour

        init(_ face: FaceShape, profile: Bool, left: StudioCharacter.Contour, right: StudioCharacter.Contour) {
            leftContour = left
            rightContour = right
            self.face = face
            self.profile = profile
            pins = FaceLandmarks.project(face, height: 1)
        }

        func point(_ feature: Feature, left: Bool = true) -> CGPoint {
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
            case .cheeks:
                var p = project(pins.cheek ?? [0.782, 0.69])
                p.x += 206 * (left ? leftContour : rightContour).cheekWidth
                return p
            case .nose: return project(pins.nose)
            case .mouth:
                // Even on a narrow anime jaw, keep a separate hit target for
                // each corner without crowding either the nose or jaw points.
                var p = project(pins.mouthRight)
                if face.style == .anime { p.x = 5 + 0.7 * p.x }
                return p
            case .jaw:
                var p = project(pins.jaw ?? [0.718, 0.84])
                p.x += 206 * (left ? leftContour : rightContour).jawWidth
                return p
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
            let temple = point(.temples), chin = point(.chin)
            let eye = point(.eyes), nose = point(.nose), mouth = point(.mouth)
            context.translateBy(x: size.width / 2, y: 0)
            var guides = Path()
            guides.addLines([CGPoint(x: 0, y: 5), CGPoint(x: 0, y: size.height - 5)])
            let edge = size.width / 2 - 16
            guides.move(to: CGPoint(x: -edge, y: eye.y))
            guides.addLine(to: CGPoint(x: edge, y: eye.y))
            context.stroke(guides, with: .color(slate.opacity(0.24)), style: StrokeStyle(lineWidth: 0.8, dash: [3, 4]))

            for side in [1.0, -1.0] {
                let cheek = point(.cheeks, left: side > 0), jaw = point(.jaw, left: side > 0)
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

/// Shares the square image's exact layout, including its offset and crop.
struct StudioPortraitHandles: NSViewRepresentable {
    let session: CharacterStudioSession

    func makeNSView(context: Context) -> StudioContourCanvas { StudioContourCanvas() }
    func updateNSView(_ view: StudioContourCanvas, context: Context) {
        view.session = session
        view.projected = Dictionary(uniqueKeysWithValues: session.portraitMarks.map { pin, mark in
            (pin.rawValue, CGPoint(x: mark.point.x, y: mark.point.y))
        })
        view.left = session.contourSide == "Left"
        view.linked = session.contourSide == "Linked"
        view.selected = session.activePin?.rawValue
        view.occluded = Set(session.portraitMarks.compactMap { pin, mark in mark.occluded ? pin.rawValue : nil })
        view.ready = !session.updating && session.error.isEmpty
        view.window?.invalidateCursorRects(for: view)
        view.needsDisplay = true
    }
}

private struct ContourHandles: NSViewRepresentable {
    let session: CharacterStudioSession
    let left: Bool
    let pins: [CGPoint]
    func makeNSView(context: Context) -> StudioContourCanvas { StudioContourCanvas() }
    func updateNSView(_ view: StudioContourCanvas, context: Context) {
        view.session = session
        view.left = left
        view.pins = pins
        view.needsDisplay = true
    }
}

/// The face drawing is centered. Positive X is the wearer's left in front view.
/// Drag from the original coordinate so a moving handle cannot accumulate error.
final class StudioContourCanvas: NSView {
    weak var session: CharacterStudioSession?
    var left = true
    var pins = [CGPoint]()
    var projected: [Int: CGPoint]?
    var selected: Int?
    var occluded = Set<Int>()
    var linked = false
    var ready = true
    private var drag: (index: Int, x: CGFloat, scale: CGFloat)?
    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    func marker(_ i: Int) -> NSPoint {
        if let point = projected?[i] {
            return NSPoint(x: point.x * bounds.width, y: point.y * bounds.height)
        }
        let p = pins[i]
        return NSPoint(x: bounds.midX + (i < 2 ? p.x : -p.x), y: p.y)
    }

    private func drawPortrait(_ points: [Int: CGPoint]) {
        let accent = NSColor(srgbRed: 0.38, green: 0.94, blue: 0.82, alpha: 1)
        let dark = NSColor(srgbRed: 0.055, green: 0.08, blue: 0.11, alpha: 0.92)
        for i in points.keys.sorted() {
            guard let pin = StudioCharacter.FacePin(rawValue: i) else { continue }
            let p = marker(i)
            let sign: CGFloat = (pin.profile ? p.x + 78 < bounds.width : pin.left) ? 1 : -1
            let active = pin.profile || linked || pin.left == left
            let ink: NSColor = drag?.index == i ? .systemOrange : active ? accent : .white
            let name = pin.profile ? (pin == .nose ? "Nose" : "Chin")
                : (pin.left ? "L  " : "R  ") + (pin.cheek ? "Cheek" : "Jaw")
            let label = name as NSString
            let style: [NSAttributedString.Key: Any] = [.foregroundColor: ink, .font: NSFont.systemFont(ofSize: 13, weight: .semibold)]
            let size = label.size(withAttributes: style)
            let leaderLength = pin.profile ? min(40, max(14, bounds.width - p.x - size.width - 26)) : 40
            let x = p.x + sign * leaderLength - (sign > 0 ? 0 : size.width + 20)
            let rect = CGRect(x: x, y: p.y - 13, width: size.width + 20, height: 26)
            let leader = NSBezierPath()
            leader.move(to: CGPoint(x: p.x + sign * 8, y: p.y))
            leader.line(to: CGPoint(x: p.x + sign * (leaderLength + 3), y: p.y))
            dark.setStroke()
            leader.lineWidth = 3
            leader.stroke()
            ink.setStroke()
            leader.lineWidth = 1
            leader.stroke()
            dark.setFill()
            NSBezierPath(roundedRect: rect, xRadius: 9, yRadius: 9).fill()
            label.draw(at: CGPoint(x: rect.minX + 10, y: p.y - size.height / 2), withAttributes: style)
            let dot = NSBezierPath(ovalIn: CGRect(x: p.x - 8, y: p.y - 8, width: 16, height: 16))
            (occluded.contains(i) ? dark : ink).setFill()
            dot.fill()
            dot.lineWidth = 2
            dot.stroke()
            if i == selected && active {
                let ring = NSBezierPath(ovalIn: CGRect(x: p.x - 12, y: p.y - 12, width: 24, height: 24))
                ring.lineWidth = 1.5
                ring.stroke()
            }
        }
    }

    override func resetCursorRects() {
        guard let projected, ready else { return }
        for i in projected.keys {
            let p = marker(i)
            addCursorRect(NSRect(x: p.x - 14, y: p.y - 14, width: 28, height: 28), cursor: .resizeLeftRight)
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        if let projected { drawPortrait(projected); return }
        let mint = NSColor(srgbRed: 0.38, green: 0.94, blue: 0.82, alpha: 1)
        let muted = NSColor(srgbRed: 0.63, green: 0.72, blue: 0.82, alpha: 1)
        for i in pins.indices {
            let p = marker(i), isLeft = i < 2, selected = isLeft == left
            let ink = drag?.index == i ? NSColor.systemOrange : (selected ? mint : muted)
            let label: NSString = i.isMultiple(of: 2) ? "Cheek" : "Jaw"
            let style: [NSAttributedString.Key: Any] = [.foregroundColor: ink, .font: NSFont.systemFont(ofSize: 12, weight: .semibold)]
            let edge = isLeft ? bounds.maxX - 12 : 12
            let x = isLeft ? edge - label.size(withAttributes: style).width : edge
            label.draw(at: NSPoint(x: x, y: p.y - 7), withAttributes: style)
            if i.isMultiple(of: 2) {
                let side: NSString = isLeft ? "L" : "R"
                side.draw(at: NSPoint(x: isLeft ? edge - 10 : edge, y: 18),
                          withAttributes: [.foregroundColor: ink, .font: NSFont.boldSystemFont(ofSize: 15)])
            }
            ink.setStroke()
            let leader = NSBezierPath()
            leader.move(to: p)
            leader.line(to: NSPoint(x: isLeft ? x - 5 : x + label.size(withAttributes: style).width + 5, y: p.y))
            leader.stroke()
            let dot = NSBezierPath(ovalIn: NSRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10))
            (selected ? ink : NSColor.black).setFill()
            dot.fill()
            dot.lineWidth = 1.8
            dot.stroke()
        }
    }

    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        func distance(_ i: Int) -> CGFloat { hypot(marker(i).x - p.x, marker(i).y - p.y) }
        let targets = projected?.keys.sorted() ?? Array(pins.indices)
        guard ready, let i = targets.min(by: { distance($0) < distance($1) }), distance(i) <= 14 else { return }
        window?.makeFirstResponder(self)
        var scale: CGFloat = 64
        if projected != nil {
            guard let pin = StudioCharacter.FacePin(rawValue: i), session?.startPin(pin) == true else { return }
            scale = max(18, bounds.width * 0.035)
            if event.modifierFlags.contains(.shift) { scale *= 4 }
        } else {
            session?.beginContour(left: i < 2)
        }
        drag = (i, event.locationInWindow.x, scale)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        guard let drag else { return }
        let delta = (event.locationInWindow.x - drag.x) / drag.scale
        let outward = (drag.index < 2 || session?.editingProfile == true) ? delta : -delta
        session?.changeContour(cheek: drag.index.isMultiple(of: 2), by: outward)
    }

    override func mouseUp(with event: NSEvent) {
        mouseDragged(with: event)
        end(cancel: false)
    }

    private func end(cancel: Bool) {
        guard drag != nil else { return }
        drag = nil
        session?.finishContour(cancel: cancel)
        needsDisplay = true
    }

    override func resignFirstResponder() -> Bool {
        end(cancel: true)
        return super.resignFirstResponder()
    }

    override func cancelOperation(_ sender: Any?) { end(cancel: true) }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 53 { cancelOperation(nil) } else { super.keyDown(with: event) }
    }
    override func viewWillMove(toWindow newWindow: NSWindow?) {
        if newWindow == nil { end(cancel: true) }
        super.viewWillMove(toWindow: newWindow)
    }
}
