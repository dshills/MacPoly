import PolyCore
import PolyExchange
import SwiftUI

/// Says that something is new and still learning.
struct TrialBadge: View {
    @Environment(\.studioColors) private var colors
    var body: some View {
        Text("Try It").font(.system(size: 10, weight: .semibold)).foregroundStyle(colors.accent)
            .padding(.horizontal, 7).padding(.vertical, 2)
            .background(colors.accent.opacity(0.15), in: Capsule())
            .help("New and still learning. Look at the move before you use it.")
    }
}

private extension CGImage {
    func part(_ focus: CGRect) -> CGImage {
        cropping(to: CGRect(x: focus.minX * Double(width), y: focus.minY * Double(height), width: focus.width * Double(width), height: focus.height * Double(height))) ?? self
    }
}

/// A picture of a video with the joints that were found in it.
struct SeenPicture: View {
    let preview: VideoTake.Preview
    let seen: SeenBody?
    /// The part of the body that lights up.
    var lit: BodyPart?
    /// The part of the picture that is shown, from 0 to 1 and from the top left.
    var focus = CGRect(x: 0, y: 0, width: 1, height: 1)
    @Environment(\.studioColors) private var colors

    private static let limbs: [BodyPart] = [.hips, .spine, .neck, .leftShoulder, .rightShoulder, .leftUpperArm, .leftForearm, .rightUpperArm, .rightForearm, .leftThigh, .leftShin, .rightThigh, .rightShin]

    var body: some View {
        Image(decorative: preview.image.part(focus), scale: 1).resizable().aspectRatio(contentMode: .fit)
            .overlay { Canvas { canvas, size in draw(canvas, size) } }
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .accessibilityElement()
            .accessibilityLabel(seen == nil ? "A picture of the video. No person was found in it." : "A picture of the video with the joints that were found")
            .accessibilityAddTraits(.isImage)
    }

    private func draw(_ canvas: GraphicsContext, _ size: CGSize) {
        guard let seen, preview.size.x > 0, preview.size.y > 0 else { return }
        func place(_ point: BodyPoint) -> (at: CGPoint, trust: Double)? {
            seen.picture[point].map { (CGPoint(x: ($0.place.x / preview.size.x - focus.minX) / focus.width * size.width, y: (1 - $0.place.y / preview.size.y - focus.minY) / focus.height * size.height), $0.trust) }
        }
        let wide = max(2.5, size.height * 0.016), chosen = lit.flatMap { VideoMotion.points(of: $0) }
        for limb in Self.limbs {
            guard let ends = VideoMotion.points(of: limb), let from = place(ends.from), let to = place(ends.to) else { continue }
            var path = Path()
            path.move(to: from.at)
            path.addLine(to: to.at)
            // What was only guessed is paler.
            let sure = 0.3 + 0.7 * min(1, min(from.trust, to.trust) * 1.6), isLit = chosen.map { $0.from == ends.from && $0.to == ends.to } ?? false
            canvas.stroke(path, with: .color(.black.opacity(0.45 * sure)), style: StrokeStyle(lineWidth: wide + 2.5, lineCap: .round))
            canvas.stroke(path, with: .color(isLit ? .orange : colors.accent.opacity(sure)), style: StrokeStyle(lineWidth: isLit ? wide * 1.6 : wide, lineCap: .round))
        }
        for point in BodyPoint.allCases where point != .chest {
            guard let spot = place(point) else { continue }
            let radius = wide * 0.95, ball = Path(ellipseIn: CGRect(x: spot.at.x - radius, y: spot.at.y - radius, width: radius * 2, height: radius * 2))
            canvas.fill(ball, with: .color(.white.opacity(0.3 + 0.7 * min(1, spot.trust * 1.6))))
        }
    }
}

/// The chosen part of a video, over and over, at the pace of the figure next to it.
struct PlayingVideo: View {
    let take: VideoTake
    let part: ClosedRange<Double>
    /// How long one round lasts.
    let seconds: Double
    /// A moment to stand still at, while the part is chosen.
    let still: Double?
    let lit: BodyPart?
    @Environment(\.accessibilityReduceMotion) private var isCalm

    var body: some View {
        TimelineView(.animation(minimumInterval: 1 / 30, paused: isCalm || still != nil)) { context in
            let share = isCalm || seconds <= 0 ? 0.25 : context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: seconds) / seconds
            if let look = take.look(at: still ?? part.lowerBound + share * (part.upperBound - part.lowerBound)) { SeenPicture(preview: look.preview, seen: look.body, lit: lit, focus: take.focus) }
        }
    }
}

/// The whole video as a strip of pictures. Two handles choose where the move starts and ends.
struct TrimStrip: View {
    let take: VideoTake
    @Binding var part: ClosedRange<Double>
    /// The moment under the hand while a handle is dragged.
    @Binding var still: Double?
    @Environment(\.studioColors) private var colors
    private enum Grip { case start, end, whole }
    @State private var grip: Grip?
    @State private var before = 0.0...0.0

    private let height = 42.0, handle = 9.0
    private var length: Double { max(take.end - take.start, 1e-6) }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            GeometryReader { space in
                let wide = space.size.width - handle * 2
                func x(_ time: Double) -> Double { handle + (time - take.start) / length * wide }
                let from = x(part.lowerBound), to = x(part.upperBound)
                return ZStack(alignment: .topLeading) {
                    pictures(wide).padding(.horizontal, handle)
                    // Outside of the part it is dim.
                    Rectangle().fill(colors.sidebar.opacity(0.72)).frame(width: max(0, from - handle), height: height).offset(x: handle)
                    Rectangle().fill(colors.sidebar.opacity(0.72)).frame(width: max(0, handle + wide - to), height: height).offset(x: to)
                    RoundedRectangle(cornerRadius: 6, style: .continuous).strokeBorder(colors.accent, lineWidth: 2).frame(width: to - from + handle * 2, height: height).offset(x: from - handle)
                    end("Start of the move", "start", part.lowerBound) { move(.start, by: $0, from: part) }.offset(x: from - handle)
                    end("End of the move", "end", part.upperBound) { move(.end, by: $0, from: part) }.offset(x: to)
                }
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
                    if grip == nil {
                        before = part
                        let at = drag.startLocation.x, toStart = abs(at - from + handle / 2), toEnd = abs(at - to - handle / 2)
                        grip = min(toStart, toEnd) > 14 && at > from && at < to ? .whole : toStart < toEnd ? .start : .end
                    }
                    if let grip { move(grip, by: drag.translation.width / wide * length, from: before); still = grip == .end ? part.upperBound : part.lowerBound }
                }.onEnded { _ in grip = nil; still = nil })
            }
            .frame(height: height)
            HStack(spacing: 6) {
                Text(String(format: "%.1f to %.1f s", part.lowerBound - take.start, part.upperBound - take.start)).monospacedDigit()
                Text(String(format: "of %.1f s", length)).monospacedDigit().foregroundStyle(.secondary)
                Spacer()
                if take.others { Text("Follows the person seen longest").foregroundStyle(.secondary); Text("·").foregroundStyle(.tertiary) }
                Text(take.share > 0.98 ? "Person found all the way" : String(format: "Person found in %.0f %% of the pictures", take.share * 100)).foregroundStyle(.secondary)
            }
            .font(.system(size: 11))
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.transfer.trim")
    }

    private func pictures(_ wide: Double) -> some View {
        let shape = take.previews.first.map { Double($0.image.width) * take.focus.width / max(Double($0.image.height) * take.focus.height, 1) } ?? 1, each = max(18, height * shape), count = max(1, Int((wide / each).rounded(.up)))
        return Canvas { canvas, size in
            for index in 0..<count {
                let time = take.start + (Double(index) + 0.5) * each / wide * length
                guard let look = take.look(at: min(time, take.end)) else { continue }
                canvas.draw(Image(decorative: look.preview.image.part(take.focus), scale: 1), in: CGRect(x: Double(index) * each, y: 0, width: each, height: size.height))
            }
            // A line where the person was found. A gap in it is a gap in the move.
            for stretch in take.stretches {
                let from = (stretch.lowerBound - take.start) / length * size.width, to = (stretch.upperBound - take.start) / length * size.width
                canvas.fill(Path(roundedRect: CGRect(x: from, y: size.height - 5, width: max(2, to - from), height: 3), cornerRadius: 1.5), with: .color(colors.accent))
            }
        }
        .frame(width: wide, height: height)
        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
        .accessibilityHidden(true)
    }

    private func end(_ name: String, _ id: String, _ time: Double, _ nudge: @escaping (Double) -> Void) -> some View {
        RoundedRectangle(cornerRadius: 4, style: .continuous).fill(colors.accent).frame(width: handle, height: height)
            .overlay { Capsule().fill(.white.opacity(0.9)).frame(width: 2, height: 14) }
            .help("Drag to choose where the move starts and ends")
            // A slider for VoiceOver and tests, so that they learn the kind of control and its time.
            .accessibilityRepresentation {
                Slider(value: Binding(get: { time - take.start }, set: { nudge($0 - (time - take.start)) }), in: 0...length)
                    .accessibilityLabel(name)
                    .accessibilityValue(String(format: "%.1f seconds", time - take.start))
                    .accessibilityAdjustableAction { nudge($0 == .increment ? 0.1 : -0.1) }
                    .accessibilityIdentifier("macpoly.transfer.trim.\(id)")
            }
    }

    private func move(_ grip: Grip, by change: Double, from old: ClosedRange<Double>) {
        let least = min(MoveTransferModel.shortest, length), long = old.upperBound - old.lowerBound
        switch grip {
        case .start: part = min(max(old.lowerBound + change, take.start), max(take.start, old.upperBound - least))...old.upperBound
        case .end: part = old.lowerBound...max(min(old.upperBound + change, take.end), min(take.end, old.lowerBound + least))
        case .whole:
            let from = min(max(old.lowerBound + change, take.start), take.end - long)
            part = from...(from + long)
        }
    }
}
