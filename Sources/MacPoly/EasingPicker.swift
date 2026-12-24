import SwiftUI
import PolyCore

/// How the motion gets from one key to the next, each choice drawn as the curve it makes.
struct EasingPicker: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState

    private var keys: KeyEditSession { editor.keys }

    var body: some View {
        let speed = keys.speed, onlyOne = keys.selection.count == 1
        VStack(alignment: .leading, spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Easing").font(.system(size: 13, weight: .semibold))
                Text(onlyOne ? "From the selected key to the next one" : "Between the selected keys")
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                tile("Jump", isOn: speed == .step, help: "Stay still, then jump at the next key", curve: { $0 < 1 ? 0 : 1 }) { keys.interpolate(.step, host: editor) }
                tile("Even", isOn: speed == .linear, help: "The same speed all the way", curve: { $0 }) { keys.interpolate(.linear, host: editor) }
                tile("Smooth", isOn: speed == .smooth, help: keys.selectsOnlyRotation ? "Rotation has no handles. Choose an easing below." : "A curve with handles that you can drag", curve: { $0 * $0 * (3 - 2 * $0) }) {
                    keys.interpolate(.cubicHermite, host: editor)
                }
                .disabled(keys.selectsOnlyRotation)
            }
            Divider()
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                GridRow {
                    Color.clear.frame(width: 50, height: 1)
                    ForEach(["Slow start", "Slow end", "Both"], id: \.self) { Text($0).font(.system(size: 10.5)).foregroundStyle(.secondary) }
                }
                ForEach(KeyEaseCurve.Shape.allCases, id: \.self) { shape in
                    GridRow {
                        Text(shape.displayName).font(.system(size: 11.5)).frame(width: 50, alignment: .leading)
                        ForEach(KeyEaseCurve.Direction.allCases, id: \.self) { direction in
                            let ease = KeyEaseCurve(shape, direction)
                            tile(nil, isOn: speed == .eased(ease), help: ease.displayName, curve: ease.value) { keys.ease(ease, host: editor) }
                        }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 292)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.timeline.easingPicker")
    }

    private func tile(_ title: String?, isOn: Bool, help: String, curve: @escaping (Double) -> Double, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Canvas { context, size in
                    var line = Path()
                    let box = CGRect(origin: .zero, size: size).insetBy(dx: 9, dy: 8)
                    for i in 0...40 {
                        let t = Double(i) / 40
                        let p = CGPoint(x: box.minX + box.width * t, y: box.maxY - box.height * curve(t))
                        if i == 0 { line.move(to: p) } else {
                            // A jump is a corner, not a slope.
                            if curve(t) - curve(t - 1 / 40) > 0.9 { line.addLine(to: CGPoint(x: p.x, y: box.maxY)) }
                            line.addLine(to: p)
                        }
                    }
                    context.stroke(line, with: .color(isOn ? colors.onAccent : colors.accent), style: StrokeStyle(lineWidth: 1.75, lineCap: .round, lineJoin: .round))
                }
                .frame(height: 34)
                if let title {
                    Text(title).font(.system(size: 11, weight: isOn ? .semibold : .regular)).foregroundStyle(isOn ? colors.onAccent : .primary).padding(.bottom, 5)
                }
            }
            .frame(maxWidth: .infinity)
            .background(isOn ? AnyShapeStyle(colors.accent) : AnyShapeStyle(Color.primary.opacity(0.06)), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .help(help)
        .accessibilityLabel(title ?? help)
        .accessibilityAddTraits(isOn ? .isSelected : [])
    }
}
