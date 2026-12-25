import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import SwiftUI
import UniformTypeIdentifiers
import simd

/// One video in, and a scene that moves with it out. A grid on the floor shows at once whether it fits.
struct FootageMatchView: View {
    @State var model: FootageMatchModel
    let close: () -> Void
    @Environment(\.colorScheme) private var scheme
    private var colors: StudioColors { model.editor.preferences.appearance.palette(scheme: scheme) }
    private static let stage = CGSize(width: 680, height: 383)

    init(model: FootageMatchModel, close: @escaping () -> Void) {
        _model = State(initialValue: model)
        self.close = close
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 13) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Match Video").font(.system(size: 17, weight: .semibold))
                    StudioHint("Put 3D objects into your own video. MacPoly finds out how the camera moved.")
                }
                Spacer()
                TrialBadge()
            }
            stage
            if model.match != nil { player; tools }
            if let problem = model.problem, model.match != nil || model.watching != nil { note(problem, "exclamationmark.triangle.fill", .orange, "macpoly.footage.problem") }
            Divider()
            footer
        }
        .font(.system(size: 12))
        .padding(20)
        .frame(width: Self.stage.width + 40)
        .background(colors.sidebar)
        .tint(colors.accent)
        .environment(\.studioColors, colors)
        .onDisappear { model.stop() }
        .dropDestination(for: URL.self) { urls, _ in
            guard let url = urls.first(where: FootageMatchModel.canRead) else { return false }
            model.read(url)
            return true
        }
    }

    // MARK: The picture

    private var stage: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 12, style: .continuous).fill(colors.field)
            if let watching = model.watching { following(watching) } else if let match = model.match { result(match) } else { empty }
        }
        .frame(width: Self.stage.width, height: Self.stage.height)
        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.primary.opacity(0.08)).allowsHitTesting(false))
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("macpoly.footage.stage")
    }

    private var empty: some View {
        VStack(spacing: 13) {
            Image(systemName: "video.badge.plus").font(.system(size: 46, weight: .light)).foregroundStyle(.tertiary).accessibilityHidden(true)
            if let problem = model.problem {
                note(problem, "exclamationmark.triangle.fill", .orange, "macpoly.footage.problem").frame(maxWidth: 460)
            } else {
                Text("Drop a video here").font(.system(size: 14, weight: .medium))
            }
            Button("Choose a Video…") { choose() }.controlSize(.large).accessibilityIdentifier("macpoly.footage.choose")
            StudioHint("Film a place where nothing moves, and walk a step or two sideways. The video stays on this Mac.")
        }
        .padding(30)
    }

    private func following(_ watching: FootageMatchModel.Watching) -> some View {
        ZStack(alignment: .bottom) {
            if let picture = watching.picture {
                let size = fitted(Double(picture.width) / Double(picture.height))
                Image(decorative: picture, scale: 1).resizable().frame(width: size.width, height: size.height)
                    .overlay {
                        Canvas { canvas, size in
                            // The places are in pixels of the movie, which may be larger than this picture.
                            let k = size.width / Double(max(1, watching.width))
                            for p in watching.places {
                                let dot = CGRect(x: p.x * k - 2, y: p.y * k - 2, width: 4, height: 4)
                                canvas.fill(Path(ellipseIn: dot.insetBy(dx: -1, dy: -1)), with: .color(.black.opacity(0.45)))
                                canvas.fill(Path(ellipseIn: dot), with: .color(.yellow))
                            }
                        }
                    }
            } else { ProgressView().controlSize(.small).frame(maxHeight: .infinity) }
            HStack(spacing: 10) {
                Text(watching.isSolving ? "Finding the camera" : "Following points").frame(width: 112, alignment: .leading)
                ProgressView(value: watching.share).accessibilityLabel(watching.isSolving ? "Finding the camera" : "Following points")
                Text("\(Int(watching.share * 100)) %").monospacedDigit().foregroundStyle(.secondary).frame(width: 40, alignment: .trailing)
                Button("Stop") { model.stop() }.controlSize(.small).accessibilityIdentifier("macpoly.footage.stop")
            }
            .padding(.horizontal, 14).padding(.vertical, 9).studioGlassCapsule().padding(12)
        }
    }

    private func result(_ match: FootageMatch) -> some View {
        let size = fitted(Double(match.width) / Double(match.height)), k = Double(match.width) / size.width
        func pixel(_ p: CGPoint) -> SIMD2<Double> { SIMD2(min(max(p.x, 0), size.width), min(max(p.y, 0), size.height)) * k }
        return ZStack {
            if let picture = model.picture { Image(decorative: picture, scale: 1).resizable() } else { ProgressView().controlSize(.small) }
            if let placed = model.placed { FloorGrid(solution: placed, frame: model.frame) }
            if model.tool == .size, let line = model.line, line.frame == model.frame { measure(line.0, k) }
        }
        .frame(width: size.width, height: size.height)
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0)
            .onChanged { if model.tool == .size { model.measure(from: pixel($0.startLocation), to: pixel($0.location), isDone: false) } }
            .onEnded { model.tool == .size ? model.measure(from: pixel($0.startLocation), to: pixel($0.location), isDone: true) : model.pick(pixel($0.location)) })
        .onHover { $0 ? NSCursor.crosshair.push() : NSCursor.pop() }
        .accessibilityElement()
        .accessibilityLabel(model.placed == nil ? "The clip. No floor yet." : "The clip with a grid on its floor")
        .accessibilityAddTraits(.isImage)
    }

    private func measure(_ line: FootageMatchModel.Line, _ k: Double) -> some View {
        Canvas { canvas, _ in
            let a = CGPoint(x: line.from.x / k, y: line.from.y / k), b = CGPoint(x: line.to.x / k, y: line.to.y / k)
            var path = Path()
            path.move(to: a)
            path.addLine(to: b)
            canvas.stroke(path, with: .color(.black.opacity(0.5)), style: StrokeStyle(lineWidth: 5, lineCap: .round))
            canvas.stroke(path, with: .color(.yellow), style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
            for p in [a, b] { canvas.fill(Path(ellipseIn: CGRect(x: p.x - 5, y: p.y - 5, width: 10, height: 10)), with: .color(.yellow)) }
        }
        .allowsHitTesting(false)
    }

    private func fitted(_ aspect: Double) -> CGSize {
        let box = Self.stage
        return aspect > box.width / box.height ? CGSize(width: box.width, height: box.width / aspect) : CGSize(width: box.height * aspect, height: box.height)
    }

    // MARK: Below the picture

    private var player: some View {
        HStack(spacing: 10) {
            Button { model.togglePlay() } label: { Image(systemName: model.isPlaying ? "pause.fill" : "play.fill").frame(width: 18) }
                .help(model.isPlaying ? "Pause" : "Play the clip. The grid should stay on the floor.").accessibilityLabel(model.isPlaying ? "Pause" : "Play").accessibilityIdentifier("macpoly.footage.play")
            Slider(value: Binding(get: { Double(model.frame) }, set: { model.pause(); model.frame = Int($0.rounded()) }), in: Double(model.frames.lowerBound)...Double(max(model.frames.upperBound, model.frames.lowerBound + 1)))
                .accessibilityLabel("Picture of the clip").accessibilityIdentifier("macpoly.footage.frame")
            if let quality = model.match?.solution.quality { verdict(quality) }
        }
    }

    private func verdict(_ quality: FootageQuality) -> some View {
        let (title, symbol, color): (String, String, Color) = switch quality.grade {
        case .good: ("Good match", "checkmark.circle.fill", .green)
        case .fair: ("Fair match", "exclamationmark.circle.fill", .orange)
        case .poor: ("Poor match", "exclamationmark.triangle.fill", .red)
        }
        return HStack(spacing: 5) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(title).fontWeight(.medium)
            Text("off by \(quality.checkError.formatted(.number.precision(.fractionLength(1)))) px").foregroundStyle(.secondary).monospacedDigit()
        }
        .help("Points that MacPoly set aside for this check are this far from where they should be, in pixels of the video.")
        .accessibilityElement(children: .combine).accessibilityIdentifier("macpoly.footage.quality")
    }

    private var tools: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 12) {
                StudioSegments(items: [.init(value: .floor, title: "Floor", systemImage: "square.grid.3x3", help: "Click where the floor is", identifier: "macpoly.footage.floor"),
                                       .init(value: .size, title: "Size", systemImage: "ruler", help: "Drag along something whose length you know", identifier: "macpoly.footage.size")],
                               selection: model.tool) { model.tool = $0 }
                    .frame(width: 190).disabled(model.placed == nil)
                if model.tool == .floor {
                    StudioHint(model.placed == nil ? "Click on the ground in the picture." : "Does the grid lie on the floor? If not, click on the floor. The small box marks the middle of your scene.")
                } else if model.line == nil {
                    StudioHint("Drag along something on the floor whose length you know, such as a rug or a board.")
                } else {
                    Text("This is")
                    TextField("Length", value: Binding(get: { model.length }, set: { model.size($0) }), format: .number.precision(.fractionLength(0...3)))
                        .textFieldStyle(.roundedBorder).frame(width: 70).multilineTextAlignment(.trailing).accessibilityIdentifier("macpoly.footage.length")
                    Text("meters long")
                }
                Spacer(minLength: 0)
            }
            if let solution = model.match?.solution {
                if !solution.quality.advice.isEmpty { note(solution.quality.advice, "lightbulb.fill", .yellow, "macpoly.footage.advice") } else if solution.cornerSlip > Double(max(solution.camera.width, solution.camera.height)) * 0.004 {
                    note("This lens bends straight lines. Objects near the edge of the picture may slip a little.", "lightbulb.fill", .yellow, "macpoly.footage.advice")
                }
            }
        }
    }

    private func note(_ text: String, _ symbol: String, _ color: Color, _ identifier: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 7) {
            Image(systemName: symbol).foregroundStyle(color).accessibilityHidden(true)
            Text(text).fixedSize(horizontal: false, vertical: true)
        }
        .accessibilityElement(children: .combine).accessibilityIdentifier(identifier)
    }

    private var footer: some View {
        HStack(spacing: 10) {
            if model.match != nil { Button("Another Video…") { choose() }.accessibilityIdentifier("macpoly.footage.another") }
            Spacer()
            Button("Cancel") { close() }.keyboardShortcut(.cancelAction).accessibilityIdentifier("macpoly.footage.cancel")
            Button("Set Up Scene") { if model.setUp() { close() } }.keyboardShortcut(.defaultAction).disabled(model.placed == nil)
                .help("Adds a camera that moves as in the clip, with the clip behind your objects").accessibilityIdentifier("macpoly.footage.setUp")
        }
    }

    private func choose() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = FootageMatchModel.formats.compactMap { UTType(filenameExtension: $0) }
        panel.message = "Choose a video of a place where nothing moves, filmed while walking a step or two."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        model.read(url)
    }
}

/// A grid on the floor and a box that stands on it, drawn as the found camera sees them.
private struct FloorGrid: View {
    let solution: FootageSolution
    let frame: Int
    @Environment(\.studioColors) private var colors

    var body: some View {
        Canvas { canvas, size in
            guard let pose = solution.pose(at: frame) else { return }
            let k = size.width / Double(solution.camera.width), eye = pose.translation, back = pose.rotation.conjugate
            func point(_ p: SIMD3<Double>) -> CGPoint? {
                guard back.rotate(p - eye).z < -0.05, let q = try? solution.camera.project(p, pose: pose) else { return nil }
                let at = CGPoint(x: q.x * k, y: q.y * k)
                return abs(at.x) < size.width * 4 && abs(at.y) < size.height * 4 ? at : nil
            }
            func draw(_ a: SIMD3<Double>, _ b: SIMD3<Double>, _ pieces: Int, _ color: Color, _ width: Double) {
                var path = Path(), last: CGPoint?
                for i in 0...pieces {
                    let next = point(a + (b - a) * (Double(i) / Double(pieces)))
                    if let next { if last == nil { path.move(to: next) } else { path.addLine(to: next) } }
                    last = next
                }
                canvas.stroke(path, with: .color(.black.opacity(0.35)), lineWidth: width + 1.5)
                canvas.stroke(path, with: .color(color), lineWidth: width)
            }
            // A step that suits the place, from a desk to a yard.
            let wanted: Double = simd_length(eye) / 9, steps: [Double] = [0.05, 0.1, 0.25, 0.5, 1, 2, 5, 10, 25]
            func away(_ step: Double) -> Double { abs(log(step / wanted)) }
            let step: Double = steps.min { away($0) < away($1) } ?? 0.5, reach: Double = step * 6
            for i in -6...6 {
                let at = Double(i) * step, color = Color.white.opacity(i == 0 ? 0.95 : 0.55)
                draw([at, 0, -reach], [at, 0, reach], 24, color, i == 0 ? 1.6 : 0.9)
                draw([-reach, 0, at], [reach, 0, at], 24, color, i == 0 ? 1.6 : 0.9)
            }
            let s = step / 2, low: [SIMD3<Double>] = [[-s, 0, -s], [s, 0, -s], [s, 0, s], [-s, 0, s]]
            for i in 0..<4 {
                let up = SIMD3<Double>(0, step, 0), a = low[i], b = low[(i + 1) % 4]
                draw(a, b, 4, colors.accent, 2.2)
                draw(a + up, b + up, 4, colors.accent, 2.2)
                draw(a, a + up, 4, colors.accent, 2.2)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }
}
