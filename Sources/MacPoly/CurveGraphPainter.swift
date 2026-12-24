import AppKit
import PolyCore
import PolyEvaluation
import simd

/// Draws the curve editor from exact segments: straight lines, Bezier curves with the stored handles, and sampled
/// easing and rotation. Modifiers and what follows the keys come from the evaluator, so they match the scene.
@MainActor
struct CurveGraphPainter {
    let session: KeyEditSession
    let colors: KeyCanvasColors
    let playhead: Double

    private var label: CGFloat { session.labelWidth }
    private var size: CGSize { session.size }

    func paint(_ context: CGContext) {
        let shared = DopeSheetPainter(session: session, colors: colors, playhead: playhead)
        guard var raster = CanvasRaster(CGRect(x: label, y: 0, width: size.width - label, height: size.height), for: context, ground: colors.field) else {
            shared.names(context)
            return
        }
        shared.ground(&raster)
        let words = values(&raster)
        shared.box(&raster)
        curves(&raster)
        raster.draw(in: context, isMoving: session.isDragging)
        context.saveGState()
        context.clip(to: CGRect(x: label, y: 0, width: size.width - label, height: size.height))
        for (text, y) in words {
            shared.text(text, .monospacedDigitSystemFont(ofSize: 9.5, weight: .regular), colors.ink.withAlphaComponent(0.6), CGRect(x: label + 5, y: y - 13, width: 90, height: 13))
        }
        shared.overlay(context)
        context.restoreGState()
        shared.names(context)
        shared.pill(context)
    }

    // MARK: Values

    /// Round steps of 1, 2 and 5 for the value lines.
    static func step(_ wanted: Double) -> Double {
        guard wanted.isFinite, wanted > 0 else { return 1 }
        let size = pow(10, log10(wanted).rounded(.down))
        return ([1, 2, 5].map { $0 * size }.first { $0 >= wanted * 0.999 } ?? 10 * size)
    }

    /// Draws the value lines and returns their labels.
    private func values(_ raster: inout CanvasRaster) -> [(String, CGFloat)] {
        let step = Self.step(session.value.unitsPerPoint * 34)
        let bottom = session.shownValue(size.height), top = session.shownValue(0)
        guard step > 0, (top - bottom) / step < 500, abs(top / step) < 1e12 else { return [] }
        let digits = max(0, min(9, Int(-log10(step).rounded(.down))))
        let zero = raster.shade(colors.ink.withAlphaComponent(0.28)), line = raster.shade(colors.ink.withAlphaComponent(0.08))
        var words = [(String, CGFloat)](), at = (bottom / step).rounded(.up) * step
        while at <= top {
            let y = session.y(at).rounded(), isZero = abs(at) < step * 0.01
            raster.fill(CGRect(x: label, y: y, width: size.width - label, height: 1), isZero ? zero : line)
            let text = session.isNormalized ? (isZero ? 0 : at * 100).formatted(.number.precision(.fractionLength(0))) + " %"
                : (isZero ? 0 : at).formatted(.number.precision(.fractionLength(digits)))
            words.append((text, y))
            at += step
        }
        return words
    }

    // MARK: Curves

    func color(_ curve: AnimationCurve, _ axis: Int, position: Int) -> NSColor {
        curve.componentCount > 1 ? colors.axis(axis) : colors.single(position)
    }

    private func curves(_ raster: inout CanvasRaster) {
        let shown = session.shownCurves, time = session.time
        let (low, high) = session.ticks(label, size.width)
        var single = 0
        var tints = [NSColor]()
        for i in shown {
            let curve = session.curves[i], plot = session.plot(i)
            if curve.componentCount == 1 { single += 1 }
            let first = tints.count
            for axis in 0..<3 { tints.append(color(curve, axis, position: single)) }
            guard !curve.keys.isEmpty else { continue }
            let line = Line(session: session, curve: curve, plot: plot, time: time, low: low, high: high, right: size.width, piece: shown.count > 16 ? 5 : 2)
            // With nothing selected every curve is equal. Otherwise the ones with selected keys stand out.
            let strong = session.marks.isEmpty || session.marks[curve.id] != nil
            let axes = (0..<plot.axisCount).filter { session.showsAxis($0, of: curve) }
            let isModified = curve.channel?.modifiers.isEmpty == false
            for axis in axes {
                raster.line(line.keyed(axis), raster.shade(colors.over(tints[first + axis], (strong ? 1 : 0.5) * (isModified ? 0.35 : 1))),
                            width: strong && !isModified ? 2 : 1.25)
            }
            for (axis, path) in isModified ? line.sampled(from: label, to: size.width, axes: axes) : line.outside(from: label, axes: axes) {
                raster.line(path, raster.shade(colors.over(tints[first + axis], strong ? (isModified ? 1 : 0.65) : 0.35)),
                            width: isModified && strong ? 2 : 1.25, dash: isModified ? 0 : 4)
            }
        }
        // Keys lie above every line.
        for (n, i) in shown.enumerated() { points(&raster, i, tints: Array(tints[(n * 3)..<(n * 3 + 3)]), low: low, high: high, time: time) }
    }

    private func points(_ raster: inout CanvasRaster, _ i: Int, tints: [NSColor], low: Int64, high: Int64, time: (scale: Double, offset: Double)) {
        let curve = session.curves[i], plot = session.plot(i), marks = session.marks[curve.id]
        let pad = Int64(min(12 / time.scale, 1e17))
        let visible = KeyEditSession.range(curve.keys, low.subtractingClamped(pad), high.addingClamped(pad))
        let field = raster.shade(colors.field), accent = raster.shade(colors.accent)
        var picked = [(InterpolationMode, CGPoint)]()
        for axis in 0..<plot.axisCount where session.showsAxis(axis, of: curve) {
            let tint = raster.shade(tints[axis])
            for k in visible {
                let key = curve.keys[k], p = CGPoint(x: CGFloat(Double(key.tick) * time.scale + time.offset), y: session.y(plot.shown(k, axis)))
                if marks?.contains(key.id) == true { picked.append((key.interpolation, p)); continue }
                raster.mark(key.interpolation, at: p, radius: 5, field)
                raster.mark(key.interpolation, at: p, radius: 4, tint)
            }
            guard let marks, session.showsHandles else { continue }
            for k in curve.keys.indices where marks.contains(curve.keys[k].id) {
                let from = CGPoint(x: session.x(curve.keys[k].tick), y: session.y(plot.shown(k, axis)))
                for incoming in [true, false] {
                    guard let end = session.handlePlace(i, k, axis, incoming: incoming) else { continue }
                    raster.line(incoming ? [end, from] : [from, end], tint, width: 1.25)
                    raster.mark(.cubicHermite, at: end, radius: 5.1, tint)
                    raster.mark(.cubicHermite, at: end, radius: 3.1, field)
                }
            }
        }
        for (mode, p) in picked {
            raster.mark(mode, at: p, radius: 6.75, field)
            raster.mark(mode, at: p, radius: 5.5, accent)
        }
        if let gone = session.lost[curve.id] {
            var before = curve
            before.keys = gone
            let old = CurvePlot(before), warning = raster.shade(colors.warning)
            for k in gone.indices {
                for axis in 0..<plot.axisCount where session.showsAxis(axis, of: curve) {
                    raster.mark(gone[k].interpolation, at: CGPoint(x: session.x(gone[k].tick), y: session.y(plot.shown(value: old.values[k][axis], axis))),
                                radius: 8.5, ring: 2, warning)
                }
            }
        }
    }
}

private extension Int64 {
    func addingClamped(_ other: Int64) -> Int64 { let r = addingReportingOverflow(other); return r.overflow ? .max : r.partialValue }
    func subtractingClamped(_ other: Int64) -> Int64 { let r = subtractingReportingOverflow(other); return r.overflow ? .min : r.partialValue }
}

/// The lines of one curve inside the visible time.
@MainActor
private struct Line {
    let session: KeyEditSession
    let curve: AnimationCurve
    let plot: CurvePlot
    let time: (scale: Double, offset: Double)
    let right: CGFloat
    let segments: Range<Int>
    let eases: [KeyID: KeyEaseCurve]
    /// The width of one straight piece of a sampled segment.
    let piece: Double
    /// Rotation between the keys, for each segment. All three axes come from the same samples.
    private var turns = [[SIMD3<Double>]]()

    init(session: KeyEditSession, curve: AnimationCurve, plot: CurvePlot, time: (scale: Double, offset: Double), low: Int64, high: Int64, right: CGFloat, piece: Double) {
        self.piece = piece
        self.session = session
        self.curve = curve
        self.plot = plot
        self.time = time
        self.right = right
        let inside = KeyEditSession.range(curve.keys, low, high)
        let start = max(0, inside.lowerBound - 1)
        segments = start..<max(start, min(curve.keys.count - 1, inside.upperBound))
        eases = Dictionary((curve.channel?.eases ?? []).map { ($0.keyID, $0.curve) }) { a, _ in a }
        guard curve.isRotation else { return }
        turns = segments.map { k in
            let from = curve.keys[k], to = curve.keys[k + 1], steps = steps(k)
            guard from.interpolation == .linear, steps > 1, case .quat(let q0) = from.value, case .quat(let q1) = to.value else { return [] }
            let ease = eases[from.id]
            var last = plot.values[k]
            return (1..<steps).map { step in
                let share = Double(step) / Double(steps)
                last = CurvePlot.unwrap(Quatd.turning(q0, q1, share: ease?.value(at: share) ?? share).toEulerXYZDegrees(), near: last)
                return last
            }
        }
    }

    /// Pieces for a segment that is not one straight line or Bezier curve: two points wide, or five among many curves.
    private func steps(_ k: Int) -> Int {
        min(400, max(1, Int(min((Double(curve.keys[k + 1].tick) - Double(curve.keys[k].tick)) * time.scale, 4000) / piece)))
    }

    func x(_ tick: Double) -> CGFloat { CGFloat(tick * time.scale + time.offset) }
    /// Core Graphics cannot draw coordinates that are far outside the canvas.
    func y(_ value: Double, _ axis: Int) -> CGFloat { min(max(session.y(plot.shown(value: value, axis)), -1e5), 1e5) }

    func keyed(_ axis: Int) -> [CGPoint] {
        let keys = curve.keys
        guard !segments.isEmpty else { return [] }
        var path = [CGPoint(x: x(Double(keys[segments.lowerBound].tick)), y: y(plot.values[segments.lowerBound][axis], axis))]
        path.reserveCapacity(segments.count * 8)
        for k in segments {
            let from = keys[k], a = plot.values[k][axis], b = plot.values[k + 1][axis]
            let start = Double(from.tick), length = Double(keys[k + 1].tick) - start, end = CGPoint(x: x(start + length), y: y(b, axis))
            switch from.interpolation {
            case .step: path.append(CGPoint(x: end.x, y: y(a, axis)))
            case .cubicHermite:
                guard let out = curve.handleOffset(k, axis: axis, incoming: false), let into = curve.handleOffset(k + 1, axis: axis, incoming: true) else { break }
                let p0 = path[path.count - 1]
                let p1 = CGPoint(x: x(start + out.ticks), y: y(a + out.value, axis)), p2 = CGPoint(x: x(start + length + into.ticks), y: y(b + into.value, axis))
                // Long and bent pieces get more points: at most a quarter of a point from the true curve.
                let bend = max(abs(p0.y - 2 * p1.y + p2.y), abs(p1.y - 2 * p2.y + end.y), abs(p0.x - 2 * p1.x + p2.x), abs(p1.x - 2 * p2.x + end.x))
                let steps = min(96, max(1, Int((min(bend, 1e6) * 3).squareRoot().rounded(.up))))
                for step in 1..<max(steps, 1) {
                    let u = CGFloat(step) / CGFloat(steps), w = 1 - u, c0 = w * w * w, c1 = 3 * w * w * u, c2 = 3 * w * u * u, c3 = u * u * u
                    path.append(CGPoint(x: c0 * p0.x + c1 * p1.x + c2 * p2.x + c3 * end.x, y: c0 * p0.y + c1 * p1.y + c2 * p2.y + c3 * end.y))
                }
            case .linear:
                let steps = steps(k)
                if curve.isRotation {
                    for (n, degrees) in turns[k - segments.lowerBound].enumerated() {
                        path.append(CGPoint(x: x(start + length * Double(n + 1) / Double(steps)), y: y(degrees[axis], axis)))
                    }
                } else if steps > 1, let ease = eases[from.id] {
                    for step in 1..<steps {
                        let share = Double(step) / Double(steps)
                        path.append(CGPoint(x: x(start + length * share), y: y(a + (b - a) * ease.value(at: share), axis)))
                    }
                }
            }
            path.append(end)
        }
        return path
    }

    /// The finished motion from the evaluator, with modifiers and what follows the keys.
    func sampled(from left: CGFloat, to right: CGFloat, axes: [Int], step: CGFloat = 2) -> [(Int, [CGPoint])] {
        guard right > left, let first = curve.keys.first else { return [] }
        let target: TrackTarget = switch curve.componentCount {
        case 1: .lightIntensity(ObjectID())
        case 3: .objectTranslation(ObjectID())
        default: .objectRotation(ObjectID())
        }
        let track = AnimationTrack(target: target, keyframes: curve.keys, extrapolation: curve.extrapolation)
        var paths = axes.map { _ in [CGPoint]() }
        // Angles continue from the key before the first sample, so that they meet the keys after any number of turns.
        let (start, _) = session.ticks(left, left), before = KeyEditSession.range(curve.keys, .min, start).upperBound - 1
        var place = left, last = plot.values[max(0, before)]
        while true {
            let tick = Int64(min(max((Double(place) - time.offset) / time.scale, -1e17), 1e17))
            let sample: SIMD3<Double>
            switch first.value {
            case .scalar: sample = SIMD3(AnimationEvaluator.sampleScalar(track: track, at: tick, defaultValue: 0, channel: curve.channel), 0, 0)
            case .vec3: sample = AnimationEvaluator.sampleVec3(track: track, at: tick, defaultValue: .zero, channel: curve.channel)
            case .quat: sample = CurvePlot.unwrap(AnimationEvaluator.sampleQuaternion(track: track, at: tick, defaultValue: .identity, channel: curve.channel).toEulerXYZDegrees(), near: last)
            }
            last = sample
            for (n, axis) in axes.enumerated() where sample[axis].isFinite {
                paths[n].append(CGPoint(x: place, y: y(sample[axis], axis)))
            }
            guard place < right else { break }
            place = min(right, place + step)
        }
        return Array(zip(axes, paths))
    }

    /// Before the first and after the last key.
    func outside(from left: CGFloat, axes: [Int]) -> [(Int, [CGPoint])] {
        guard let first = curve.keys.first, let last = curve.keys.last else { return [] }
        let start = min(x(Double(first.tick)), right), end = max(x(Double(last.tick)), left)
        if curve.extrapolation == .constant {
            return axes.flatMap { axis -> [(Int, [CGPoint])] in
                let before = y(plot.values[0][axis], axis), after = y(plot.values.last![axis], axis)
                var lines = [(Int, [CGPoint])]()
                if start > left { lines.append((axis, [CGPoint(x: left, y: before), CGPoint(x: start, y: before)])) }
                if end < right { lines.append((axis, [CGPoint(x: end, y: after), CGPoint(x: right, y: after)])) }
                return lines
            }
        }
        return (start > left ? sampled(from: left, to: start, axes: axes) : []) + (end < right ? sampled(from: end, to: right, axes: axes) : [])
    }
}
