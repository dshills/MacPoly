import SwiftUI
import PolyCore
import simd

/// How a number of a curve is shown and typed.
struct CurveNumber: Sendable {
    var show: @Sendable (Double) -> String
    var read: @Sendable (String) -> Double?

    static func length(_ unit: LengthUnit) -> CurveNumber {
        CurveNumber(show: { unit.format($0, maxFractionDigits: unit == .meters ? 4 : 2) }, read: { LengthUnit.parse($0, defaultUnit: unit) })
    }
    static let percent = suffixed("%", scale: 100, digits: 0)
    static let degrees = suffixed("°", scale: 180 / .pi, digits: 1)
    static let plain = suffixed("", scale: 1, digits: 2)

    private static func suffixed(_ suffix: String, scale: Double, digits: Int) -> CurveNumber {
        CurveNumber(show: { value in
            var text = String(format: "%.\(digits)f", value * scale)
            if digits > 0 { while text.last == "0" { text.removeLast() }; if text.last == "." { text.removeLast() } }
            return (text == "-0" ? "0" : text) + suffix
        }, read: { text in
            let digits = suffix.isEmpty ? text : text.replacingOccurrences(of: suffix, with: "")
            return Double(digits.trimmingCharacters(in: .whitespaces)).flatMap { $0.isFinite ? $0 / scale : nil }
        })
    }
}

/// A number to type. Return or leaving the field applies it, and a refused value goes back to the stored one.
struct CurveField: View {
    let title: String
    let value: Double
    let number: CurveNumber
    var axis: Int?
    let identifier: String
    let apply: (Double) -> Void
    @State private var text = ""
    @FocusState private var focused: Bool

    private var shown: String { number.show(value) }

    var body: some View {
        HStack(spacing: 4) {
            if let axis {
                StudioAxisTag(["X", "Y", "Z"][axis], color: [AppleStudioPalette.axisX, AppleStudioPalette.axisY, AppleStudioPalette.axisZ][axis])
            }
            TextField(title, text: $text)
                .textFieldStyle(.plain)
                .font(.system(size: 11.5).monospacedDigit())
                .multilineTextAlignment(axis == nil ? .trailing : .leading)
                .focused($focused)
                .onAppear { text = shown }
                .onChange(of: shown) { text = shown }
                .onSubmit(submit)
                .onChange(of: focused) { if !focused { submit() } }
                .accessibilityLabel(title)
                .accessibilityIdentifier(identifier)
        }
        .padding(.horizontal, 6).frame(height: 22)
        .background(Color.primary.opacity(0.055), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(Color.primary.opacity(focused ? 0.3 : 0.08), lineWidth: 0.6) }
        .help(title)
    }

    private func submit() {
        guard text != shown else { return }
        if let next = number.read(text) { apply(next) }
        text = shown
    }
}

/// A named slider with a field for exact values. The change shows while the slider is held and is one undo step.
struct CurveSlider: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    /// Small and large values get equal room.
    var isLogarithmic = false
    var step: Double?
    /// Typed values may leave the range of the slider.
    let number: CurveNumber
    var help = ""
    let identifier: String
    let apply: (_ value: Double, _ moving: Bool) -> Void
    let release: () -> Void
    @State private var held = false

    private func track(_ value: Double) -> Double { isLogarithmic ? log(value) : value }

    var body: some View {
        HStack(spacing: 8) {
            Text(title).font(.system(size: 12)).frame(width: 74, alignment: .leading).lineLimit(1)
            Slider(value: Binding(get: { track(min(range.upperBound, max(range.lowerBound, value))) }, set: { position in
                var next = isLogarithmic ? exp(position) : position
                if let step { next = min(max((next / step).rounded() * step, range.lowerBound), range.upperBound) }
                // Arrow keys and VoiceOver change the value without holding the slider.
                if next != value { apply(next, held) }
            }), in: track(range.lowerBound)...track(range.upperBound)) { now in
                held = now
                if !now { release() }
            }
            .controlSize(.small).accessibilityLabel(title).accessibilityValue(number.show(value))
            CurveField(title: title, value: value, number: number, identifier: identifier) { apply($0, false) }.frame(width: 62)
        }
        .help(help)
    }
}

/// The curve laid out straight: how thick it is along its length, and which part of it is shown.
struct CurveThicknessStrip: View {
    let curve: CurveSource
    let change: (_ edit: (inout CurveSource) -> Void, _ moving: Bool) -> Void
    @Environment(\.studioColors) private var colors
    @State private var grabbed: Grip?
    /// The taper that fills the strip, fixed during a drag so that the grip stays under the pointer.
    @State private var heldPeak: Double?

    private enum Grip { case start, end, from, to }
    private static let height: CGFloat = 74, inset: CGFloat = 12, foot: CGFloat = 14

    /// Point thickness along the curve, without taper.
    private var radii: [Double] {
        let points = curve.points, segments = curve.cyclic ? points.count : points.count - 1, count = 64
        return (0...count).map { k in
            let u = Double(k) / Double(count) * Double(segments), i = min(segments - 1, Int(u)), f = u - Double(i)
            return points[i].radius * (1 - f) + points[(i + 1) % points.count].radius * f
        }
    }

    private func taper(_ t: Double) -> Double { curve.taperStart * (1 - t) + curve.taperEnd * t }

    var body: some View {
        GeometryReader { area in
            let radii = radii, widest = max(radii.max() ?? 1, 1e-9)
            let peak = heldPeak ?? max(1.25, curve.taperStart, curve.taperEnd)
            let left = Self.inset, width = area.size.width - 2 * Self.inset
            let middle = (Self.height - Self.foot) / 2, reach = Double(middle - 4)
            let x = { (t: Double) in left + CGFloat(t) * width }
            let half = { (t: Double, radius: Double) in CGFloat(taper(t) / peak * radius / widest * reach) }
            let edge = { (t: Double) in half(t, t == 0 ? radii[0] : radii[radii.count - 1]) }
            let body = Path { path in
                for (k, r) in radii.enumerated() {
                    let t = Double(k) / Double(radii.count - 1), p = CGPoint(x: x(t), y: middle - half(t, r))
                    k == 0 ? path.move(to: p) : path.addLine(to: p)
                }
                for (k, r) in radii.enumerated().reversed() {
                    let t = Double(k) / Double(radii.count - 1)
                    path.addLine(to: CGPoint(x: x(t), y: middle + half(t, r)))
                }
                path.closeSubpath()
            }
            ZStack(alignment: .topLeading) {
                body.fill(Color.primary.opacity(0.10))
                body.fill(LinearGradient(colors: [colors.accent.opacity(0.75), colors.accent.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                    .mask(alignment: .topLeading) {
                        Rectangle().frame(width: max(0, x(curve.trimEnd) - x(curve.trimStart)), height: Self.height).offset(x: x(curve.trimStart))
                    }
                body.stroke(colors.accent, lineWidth: 1)
                Path { $0.move(to: CGPoint(x: left, y: Self.height - 6)); $0.addLine(to: CGPoint(x: left + width, y: Self.height - 6)) }
                    .stroke(Color.primary.opacity(0.18), style: StrokeStyle(lineWidth: 3, lineCap: .round))
                Path { $0.move(to: CGPoint(x: x(curve.trimStart), y: Self.height - 6)); $0.addLine(to: CGPoint(x: x(curve.trimEnd), y: Self.height - 6)) }
                    .stroke(colors.accent, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                ForEach([curve.trimStart, curve.trimEnd].indices, id: \.self) { i in
                    grip(i == 0 ? .from : .to, at: CGPoint(x: x(i == 0 ? curve.trimStart : curve.trimEnd), y: Self.height - 6), size: 11)
                }
                if !curve.cyclic {
                    grip(.start, at: CGPoint(x: x(0), y: middle - edge(0)), size: 12)
                    grip(.end, at: CGPoint(x: x(1), y: middle - edge(1)), size: 12)
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                if grabbed == nil {
                    grabbed = nearest(drag.startLocation, [
                        (.from, CGPoint(x: x(curve.trimStart), y: Self.height - 6)), (.to, CGPoint(x: x(curve.trimEnd), y: Self.height - 6))
                    ] + (curve.cyclic ? [] : [(.start, CGPoint(x: x(0), y: middle - edge(0))), (.end, CGPoint(x: x(1), y: middle - edge(1)))]))
                    heldPeak = peak
                }
                guard let grabbed, drag.translation != .zero else { return }
                let place = min(1, max(0, Double((drag.location.x - left) / width)))
                let share = max(0.01, min(peak, Double(middle - drag.location.y) / reach * peak))
                change({ curve in
                    switch grabbed {
                    case .start: curve.taperStart = share * widest / max(radii[0], 1e-9)
                    case .end: curve.taperEnd = share * widest / max(radii[radii.count - 1], 1e-9)
                    case .from: curve.trimStart = min(place, curve.trimEnd - 0.01)
                    case .to: curve.trimEnd = max(place, curve.trimStart + 0.01)
                    }
                }, true)
            }.onEnded { drag in
                if grabbed != nil, drag.translation != .zero { change({ _ in }, false) }
                grabbed = nil
                heldPeak = nil
            })
        }
        .frame(height: Self.height)
        .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
        .help(curve.cyclic ? "Drag the lower dots to show a part of the curve" : "Drag the upper dots to taper the ends, and the lower dots to show a part of the curve")
        // The fields below offer the same values to VoiceOver.
        .accessibilityHidden(true)
    }

    private func grip(_ kind: Grip, at place: CGPoint, size: CGFloat) -> some View {
        Circle().fill(grabbed == kind ? colors.accent : Color.white)
            .overlay { Circle().strokeBorder(colors.accent, lineWidth: 2) }
            .shadow(color: .black.opacity(0.3), radius: 1.5, y: 0.5)
            .frame(width: size, height: size).position(place)
    }

    private func nearest(_ point: CGPoint, _ grips: [(Grip, CGPoint)]) -> Grip? {
        grips.map { ($0.0, hypot($0.1.x - point.x, $0.1.y - point.y)) }.filter { $0.1 < 18 }.min { $0.1 < $1.1 }?.0
    }
}

/// A choice shown by its outline.
struct CurveOutlineTile: View {
    let title: String
    /// Nil shows the symbol.
    let outline: [SIMD2<Double>]?
    var closed = true
    var symbol = ""
    let chosen: Bool
    let help: String
    let identifier: String
    let action: () -> Void
    @Environment(\.studioColors) private var colors
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            CurveTileFace(title: title, outline: outline, closed: closed, symbol: symbol, chosen: chosen, hovering: hovering)
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .help(help)
        .accessibilityLabel(title)
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }
}

struct CurveTileFace: View {
    let title: String
    let outline: [SIMD2<Double>]?
    var closed = true
    var symbol = ""
    let chosen: Bool
    var hovering = false
    @Environment(\.studioColors) private var colors

    var body: some View {
        let ink = chosen ? colors.onAccent : Color.primary.opacity(0.85)
        VStack(spacing: 4) {
            ZStack {
                if let outline, let path = Self.path(outline, closed: closed, in: 26) {
                    if closed { path.fill(ink.opacity(0.22)) }
                    path.stroke(ink, style: StrokeStyle(lineWidth: closed ? 1.6 : 2.4, lineCap: .round, lineJoin: .round))
                } else { Image(systemName: symbol).font(.system(size: 16, weight: .medium)).foregroundStyle(ink) }
            }
            .frame(width: 26, height: 26)
            .frame(maxWidth: .infinity).frame(height: 42)
            .background(chosen ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(hovering ? 0.11 : 0.055)),
                        in: RoundedRectangle(cornerRadius: 9, style: .continuous))
            Text(title).font(.system(size: 10.5, weight: chosen ? .semibold : .medium)).lineLimit(1).minimumScaleFactor(0.85)
                .foregroundStyle(chosen || hovering ? .primary : .secondary)
        }
        .contentShape(Rectangle())
    }

    /// Fits the outline into a square and keeps its proportions.
    static func path(_ outline: [SIMD2<Double>], closed: Bool, in size: CGFloat) -> Path? {
        guard let first = outline.first, outline.count > 1 else { return nil }
        let low = outline.reduce(first, simd_min), high = outline.reduce(first, simd_max)
        let span = simd_reduce_max(high - low)
        guard span > 1e-9 else { return nil }
        let middle = (low + high) / 2, scale = Double(size) / span
        return Path { path in
            path.addLines(outline.map { CGPoint(x: Double(size) / 2 + ($0.x - middle.x) * scale, y: Double(size) / 2 - ($0.y - middle.y) * scale) })
            if closed { path.closeSubpath() }
        }
    }
}
