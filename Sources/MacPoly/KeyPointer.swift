import Foundation
import PolyCore

struct PointerModifiers: OptionSet, Sendable {
    let rawValue: Int
    static let shift = PointerModifiers(rawValue: 1), command = PointerModifiers(rawValue: 2), option = PointerModifiers(rawValue: 4)
}

/// What is under the pointer.
enum KeyHit {
    case empty
    case label(Int, disclosure: Bool)
    /// Keys at one moment: one key of a channel, or all keys of an owner. In the curve editor also the axis.
    case keys(Set<KeyRef>, tick: Int64, axis: Int?)
    /// The start or end of the selection.
    case edge(end: Bool)
    case handle(KeyRef, axis: Int, incoming: Bool)
}

/// One drag that changes keys.
struct KeyDrag {
    enum Kind {
        /// Along time in the keys tab. The curve editor adds the axis and the height of one unit on it.
        case move(tick: Int64, axis: Int?, height: Double)
        case copy(KeyClipboard, first: Int64, tick: Int64)
        case scale(edge: Int64, pivot: Int64)
        case handle(KeyRef, axis: Int, incoming: Bool, broken: Bool, height: Double)
    }
    let kind: Kind
    let start: CGPoint
    let keys: Set<KeyRef>
    let label: String
    /// The scene and the curves the drag started with.
    let base: DocumentSnapshot
    let curves: [CurveID: [Keyframe]]
    let heights: [CurveID: (low: SIMD3<Double>, height: SIMD3<Double>)]
    /// Rotation keys whose Y runs the other way. See `CurvePlot.flipped`.
    let flipped: Set<KeyRef>
}

extension KeyEditSession {
    nonisolated static let reach: CGFloat = 7
    /// Distance of the time handles from the first and last selected key.
    nonisolated static let edgeGap: CGFloat = 13

    // MARK: - Finding things

    func hit(_ p: CGPoint) -> KeyHit {
        if p.x < labelWidth {
            guard let row = row(at: p.y) else { return .empty }
            return .label(row, disclosure: rows[row].isOwner && p.x < 24)
        }
        return timeline.tab == .curves ? curveHit(p) : sheetHit(p)
    }

    /// Positions in `keys` of the ones between two ticks.
    static func range(_ keys: [Keyframe], _ low: Int64, _ high: Int64) -> Range<Int> {
        func first(_ isPast: (Int64) -> Bool) -> Int {
            var a = 0, b = keys.count
            while a < b { let middle = (a + b) / 2; if isPast(keys[middle].tick) { b = middle } else { a = middle + 1 } }
            return a
        }
        let start = first { $0 >= low }
        return start..<max(start, first { $0 > high })
    }

    /// The ticks between two x positions.
    func ticks(_ low: CGFloat, _ high: CGFloat) -> (Int64, Int64) {
        let time = time
        func tick(_ x: CGFloat) -> Int64 { Int64(min(max((Double(x) - time.offset) / time.scale, -9e18), 9e18)) }
        return (tick(low), tick(high))
    }

    private func sheetHit(_ p: CGPoint) -> KeyHit {
        guard let row = row(at: p.y) else { return edge(at: p) ?? .empty }
        let (low, high) = ticks(p.x - Self.reach, p.x + Self.reach)
        var best: (tick: Int64, distance: CGFloat)?
        for i in rows[row].curves {
            for k in Self.range(curves[i].keys, low, high) {
                let tick = curves[i].keys[k].tick, distance = abs(x(tick) - p.x)
                if distance < best?.distance ?? .infinity { best = (tick, distance) }
            }
        }
        guard let tick = best?.tick else { return edge(at: p) ?? .empty }
        var found = Set<KeyRef>()
        for i in rows[row].curves {
            for k in Self.range(curves[i].keys, tick, tick) { found.insert(.init(curve: curves[i].id, key: curves[i].keys[k].id)) }
        }
        return .keys(found, tick: tick, axis: nil)
    }

    /// The box around the selected keys, when it can be stretched.
    var selectionBox: CGRect? {
        guard let span, span.lowerBound < span.upperBound else { return nil }
        let left = x(span.lowerBound) - Self.edgeGap, right = x(span.upperBound) + Self.edgeGap
        if timeline.tab == .curves { return CGRect(x: left, y: 0, width: right - left, height: size.height) }
        let picked = rows.indices.filter { row in rows[row].curves.contains { marks[curves[$0].id] != nil } }
        guard let first = picked.first(where: { !rows[$0].isOwner || collapsedRow($0) }) ?? picked.first, let last = picked.last else { return nil }
        return CGRect(x: left, y: rowTop(first), width: right - left, height: rowTop(last) + Self.rowHeight - rowTop(first))
    }

    private func collapsedRow(_ row: Int) -> Bool { if case .owner(let id) = rows[row].id { collapsed.contains(id) } else { false } }

    private func edge(at p: CGPoint) -> KeyHit? {
        guard let box = selectionBox, p.y >= box.minY, p.y <= box.maxY else { return nil }
        if abs(p.x - box.maxX) <= 5 { return .edge(end: true) }
        return abs(p.x - box.minX) <= 5 ? .edge(end: false) : nil
    }

    /// Selected keys show their handles while there are few enough to tell apart.
    var showsHandles: Bool { selection.count <= 400 }

    private func curveHit(_ p: CGPoint) -> KeyHit {
        let shown = shownCurves
        var best: (hit: KeyHit, distance: CGFloat)?
        func offer(_ hit: KeyHit, _ at: CGPoint) {
            let distance = hypot(at.x - p.x, at.y - p.y)
            if distance <= Self.reach + 1, distance < best?.distance ?? .infinity { best = (hit, distance) }
        }
        let (low, high) = ticks(p.x - Self.reach, p.x + Self.reach)
        for i in shown {
            let curve = curves[i], plot = plot(i)
            for k in Self.range(curve.keys, low, high) {
                for axis in 0..<plot.axisCount where showsAxis(axis, of: curve) {
                    offer(.keys([.init(curve: curve.id, key: curve.keys[k].id)], tick: curve.keys[k].tick, axis: axis),
                          CGPoint(x: x(curve.keys[k].tick), y: y(plot.shown(k, axis))))
                }
            }
        }
        if let best { return best.hit }
        if showsHandles {
            for i in shown where marks[curves[i].id] != nil {
                let curve = curves[i]
                for k in curve.keys.indices where marks[curve.id]!.contains(curve.keys[k].id) {
                    for axis in 0..<curve.componentCount where showsAxis(axis, of: curve) {
                        for incoming in [true, false] {
                            guard let at = handlePlace(i, k, axis, incoming: incoming) else { continue }
                            offer(.handle(.init(curve: curve.id, key: curve.keys[k].id), axis: axis, incoming: incoming), at)
                        }
                    }
                }
            }
        }
        return best?.hit ?? edge(at: p) ?? .empty
    }

    /// Where the end of a handle is drawn.
    func handlePlace(_ i: Int, _ k: Int, _ axis: Int, incoming: Bool) -> CGPoint? {
        guard let end = curves[i].handleOffset(k, axis: axis, incoming: incoming) else { return nil }
        let plot = plot(i)
        return CGPoint(x: x(curves[i].keys[k].tick) + CGFloat(end.ticks * time.scale), y: y(plot.shown(value: plot.values[k][axis] + end.value, axis)))
    }

    /// Every key inside a box.
    func keys(in box: CGRect) -> Set<KeyRef> {
        let (low, high) = ticks(box.minX, box.maxX)
        var found = Set<KeyRef>()
        // Ticks are whole numbers, so far zoomed in the range can reach a little past the box.
        func isInside(_ key: Keyframe) -> Bool { (box.minX...box.maxX).contains(x(key.tick)) }
        if timeline.tab == .curves {
            for i in shownCurves {
                let curve = curves[i], plot = plot(i)
                for k in Self.range(curve.keys, low, high) where (0..<plot.axisCount).contains(where: { axis in
                    isInside(curve.keys[k]) && showsAxis(axis, of: curve) && (box.minY...box.maxY).contains(y(plot.shown(k, axis)))
                }) { found.insert(.init(curve: curve.id, key: curve.keys[k].id)) }
            }
            return found
        }
        for (r, row) in rows.enumerated() where !row.isOwner || collapsedRow(r) {
            let middle = rowTop(r) + Self.rowHeight / 2
            guard box.maxY >= middle - 6, box.minY <= middle + 6 else { continue }
            for i in row.curves {
                for k in Self.range(curves[i].keys, low, high) where isInside(curves[i].keys[k]) { found.insert(.init(curve: curves[i].id, key: curves[i].keys[k].id)) }
            }
        }
        return found
    }

    // MARK: - Pointer

    func pointerDown(_ p: CGPoint, _ mods: PointerModifiers, host: any KeyEditHost) {
        guard case .none = press else { return }
        problem = nil
        readout = nil
        let hit = hit(p)
        switch hit {
        case .label(let row, let disclosure):
            if disclosure, case .owner(let id) = rows[row].id { toggleOpen(id); return }
            choose(Set(rows[row].curves.map { curves[$0].id }), extending: !mods.isDisjoint(with: [.shift, .command]))
        case .keys(let keys, _, _):
            // A plain press selects at once. Adding and removing waits for the release, because the press may start a drag.
            if mods.isDisjoint(with: [.shift, .command]), !keys.isSubset(of: selection) { select(keys) }
            press = .pending(p, hit, mods)
        case .empty, .edge, .handle: press = .pending(p, hit, mods)
        }
    }

    func pointerMoved(_ p: CGPoint, _ mods: PointerModifiers, host: any KeyEditHost) {
        switch press {
        case .none, .ignored: break
        case .pending(let start, let hit, let first):
            guard hypot(p.x - start.x, p.y - start.y) > 3 else { return }
            if case .empty = hit {
                press = .box(start, p, base: first.isDisjoint(with: [.shift, .command]) ? [] : selection, removes: first.contains(.command))
                pointerMoved(p, mods, host: host)
                return
            }
            guard let drag = begin(hit, at: start, first, host: host) else { press = .ignored; return }
            press = .edit(drag)
            update(drag, to: p, mods, host: host)
        case .box(let start, _, let base, let removes):
            press = .box(start, p, base: base, removes: removes)
            let found = keys(in: Self.rect(start, p))
            select(removes ? base.subtracting(found) : base.union(found))
        case .edit(let drag): update(drag, to: p, mods, host: host)
        }
    }

    func pointerUp(host: any KeyEditHost) {
        let ended = press
        switch ended {
        case .none, .ignored, .box: press = .none
        case .pending(_, let hit, let mods):
            press = .none
            switch hit {
            case .keys(let keys, _, _):
                if mods.isDisjoint(with: [.shift, .command]) { select(keys) }
                else { select(keys.isSubset(of: selection) ? selection.subtracting(keys) : selection.union(keys)) }
            case .empty: if mods.isDisjoint(with: [.shift, .command]) { select([]) }
            default: break
            }
        case .edit(let drag):
            let copied: Bool = if case .copy = drag.kind { true } else { false }
            let done = host.endKeyEdit()
            finish()
            show(host.keyScene)
            if copied, done, let clip { select(drag.base.keysAdded(in: host.keyScene, clipID: clip.id)) }
        }
    }

    /// Escape, or anything that takes the pointer away. True when there was something to stop.
    @discardableResult
    func cancel(host: any KeyEditHost) -> Bool {
        switch press {
        case .none, .ignored: return false
        case .pending: press = .ignored
        case .box(_, _, let base, _):
            press = .ignored
            select(base)
        case .edit:
            host.cancelKeyEdit()
            finish()
            press = .ignored
            show(host.keyScene)
        }
        return true
    }

    /// The canvas is going away, so no release will come.
    func abandon(host: any KeyEditHost) {
        cancel(host: host)
        press = .none
    }

    private func finish() {
        press = .none
        lost = [:]
        problem = nil
        readout = nil
    }

    static func rect(_ a: CGPoint, _ b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y))
    }

    // MARK: - Dragging

    private func begin(_ hit: KeyHit, at p: CGPoint, _ mods: PointerModifiers, host: any KeyEditHost) -> KeyDrag? {
        let kind: KeyDrag.Kind, keys: Set<KeyRef>, label: String
        switch hit {
        case .empty, .label: return nil
        case .keys(let grabbed, let tick, let axis):
            if !grabbed.isSubset(of: selection) { select(mods.contains(.shift) ? selection.union(grabbed) : grabbed) }
            keys = selection
            if mods.contains(.option), let span {
                guard let copy = copy(host: host) else { return nil }
                kind = .copy(copy, first: span.lowerBound, tick: tick)
                label = "Copy Keys"
            } else {
                let height = axis.flatMap { axis in grabbed.first.flatMap { indices[$0.curve] }.map { plot($0).frames.height[axis] } } ?? 1
                kind = .move(tick: tick, axis: axis, height: height)
                label = "Move Keys"
            }
        case .edge(let end):
            guard let span else { return nil }
            keys = selection
            kind = .scale(edge: end ? span.upperBound : span.lowerBound, pivot: end ? span.lowerBound : span.upperBound)
            label = "Scale Key Timing"
        case .handle(let key, let axis, let incoming):
            guard let i = indices[key.curve], let k = curves[i].keys.firstIndex(where: { $0.id == key.key }) else { return nil }
            keys = [key]
            kind = .handle(key, axis: axis, incoming: incoming, broken: curves[i].isBroken(k, axis), height: plot(i).frames.height[axis])
            label = "Edit Curve Handle"
        }
        guard editable(keys, host: host) != nil, host.beginKeyEdit(label) else { return nil }
        let touched = Set(keys.map(\.curve))
        var heights = [CurveID: (low: SIMD3<Double>, height: SIMD3<Double>)]()
        if isNormalized { for i in shownCurves { heights[curves[i].id] = plot(i).frames } }
        var flipped = Set<KeyRef>()
        if case .move(_, axis: 1, _) = kind {
            for id in touched {
                guard let i = indices[id], curves[i].isRotation else { continue }
                for k in plot(i).flipped { flipped.insert(.init(curve: id, key: curves[i].keys[k].id)) }
            }
        }
        return KeyDrag(kind: kind, start: p, keys: keys, label: label, base: host.keyScene,
                       curves: Dictionary(uniqueKeysWithValues: touched.compactMap { id in indices[id].map { (id, curves[$0].keys) } }), heights: heights,
                       flipped: flipped.intersection(keys))
    }

    /// The time under a pointer that grabbed something at `tick`, on a frame unless Command is down.
    private func moved(_ tick: Int64, by points: CGFloat, _ mods: PointerModifiers, _ clip: AnimationClip) -> Int64 {
        let axis = timeline.axis
        return axis.tick(axis.x(tick, clip) + points, clip, snap: !mods.contains(.command))
    }

    private func update(_ drag: KeyDrag, to p: CGPoint, _ mods: PointerModifiers, host: any KeyEditHost) {
        guard let clip = drag.base.clips[clip?.id ?? ClipID()] else { return }
        var dx = p.x - drag.start.x, dy = p.y - drag.start.y
        let edit: KeyCurveEdit?
        switch drag.kind {
        case .move(let tick, let axis, let height):
            // Shift keeps to one direction. A few points of the other one are never meant.
            if axis == nil { dy = 0 } else if mods.contains(.shift) { if abs(dx) > abs(dy) { dy = 0 } else { dx = 0 } }
            if abs(dx) < 3 { dx = 0 }
            if abs(dy) < 3 { dy = 0 }
            let to = dx == 0 ? tick : moved(tick, by: dx, mods, clip)
            let change = -Double(dy) * value.unitsPerPoint * height
            edit = to == tick && change == 0 ? nil : .move(drag.keys, ticks: to - tick, value: change, axes: axis.map { [$0] } ?? [])
            readout = Self.time(to, from: tick, clip) + (change == 0 ? "" : "   \(Self.number(change, signed: true))")
        case .copy(let keys, let first, let tick):
            let to = moved(tick, by: dx, mods, clip)
            edit = to == tick ? nil : .paste(keys, at: first + (to - tick), onto: nil)
            readout = "Copy to " + Self.time(to, from: tick, clip)
        case .scale(let edge, let pivot):
            let one = max(1, clip.tick(atFrame: 1) - clip.tick(atFrame: 0)) / (mods.contains(.command) ? 8 : 1)
            var to = moved(edge, by: dx, mods, clip)
            to = edge > pivot ? max(to, pivot + one) : min(to, pivot - one)
            let factor = Double(to - pivot) / Double(edge - pivot)
            edit = to == edge ? nil : .scaleTime(drag.keys, pivot: pivot, factor: factor)
            readout = "\(Self.number(factor * 100)) %   \(Self.number(abs(clip.frame(atTick: to) - clip.frame(atTick: pivot)))) frames"
        case .handle(let key, let axis, let incoming, let broken, let height):
            guard let i = indices[key.curve], let k = curves[i].keys.firstIndex(where: { $0.id == key.key }) else { return }
            let keys = drag.curves[key.curve]!, other = incoming ? k - 1 : k + 1
            guard keys.indices.contains(other) else { return }
            let length = Double(abs(keys[other].tick - keys[k].tick)), side = incoming ? -1.0 : 1.0
            let plot = plot(i)
            // From the key to the pointer, with the handle kept on its own side.
            let ticks = min(max(side * Double(p.x - x(keys[k].tick)) / time.scale, length * 0.02), length)
            let rise = Double(y(plot.shown(k, axis)) - p.y) * value.unitsPerPoint * height
            let slope = side * rise / (ticks / Double(TimeClock.ticksPerSecond))
            edit = .tangent(key, axis: axis, incoming: incoming, slope: slope, weight: ticks / length,
                            aligned: !broken && !mods.contains(.option))
            readout = "\(Self.number(slope, signed: true)) a second"
        }
        guard let edit else {
            host.resetKeyEdit(drag.label)
            problem = nil
            lost = [:]
            show(drag.base)
            return
        }
        switch host.previewKeys(command(edit, drag, clip.id)) {
        case .success(let next):
            problem = nil
            show(next)
            findLost(drag)
        case .failure(let error): problem = error.localizedDescription
        }
    }

    /// Y of a flipped rotation key runs the other way in the document, so those keys take the opposite change.
    private func command(_ edit: KeyCurveEdit, _ drag: KeyDrag, _ clip: ClipID) -> DocumentCommand {
        guard case .move(let keys, let ticks, let change, axes: [1]) = edit, change != 0, !drag.flipped.isEmpty else { return .editCurves(clipID: clip, edit: edit) }
        var edits = [KeyCurveEdit]()
        if ticks != 0 { edits.append(.move(keys, ticks: ticks, value: 0, axes: [])) }
        let straight = keys.subtracting(drag.flipped)
        if !straight.isEmpty { edits.append(.move(straight, ticks: 0, value: change, axes: [1])) }
        edits.append(.move(drag.flipped, ticks: 0, value: -change, axes: [1]))
        return .batch(commands: edits.map { .editCurves(clipID: clip, edit: $0) }, label: drag.label)
    }

    /// Only a curve with fewer keys than before has lost some. Copies add keys, so they compare with the sum.
    private func findLost(_ drag: KeyDrag) {
        var found = [CurveID: [Keyframe]]()
        var added = [CurveTarget: Int]()
        if case .copy(let keys, _, _) = drag.kind { for channel in keys.channels { added[channel.target] = channel.keys.count } }
        for (id, before) in drag.curves {
            guard let i = indices[id], curves[i].keys.count < before.count + (added[curves[i].target] ?? 0) else { continue }
            let kept = Set(curves[i].keys.map(\.id))
            found[id] = before.filter { !kept.contains($0.id) }
        }
        if !(found.isEmpty && lost.isEmpty) { lost = found }
    }

    // MARK: - Words

    static func number(_ value: Double, signed: Bool = false) -> String {
        let digits = abs(value) >= 100 ? 1 : abs(value) >= 1 ? 2 : 3
        return value.formatted(.number.precision(.fractionLength(0...digits)).sign(strategy: signed ? .always(includingZero: false) : .automatic))
    }

    private static func time(_ tick: Int64, from start: Int64, _ clip: AnimationClip) -> String {
        let to = clip.frame(atTick: tick), by = to - clip.frame(atTick: start)
        return "Frame \(number(to))" + (tick == start ? "" : " (\(number(by, signed: true)))")
    }
}
