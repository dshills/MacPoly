import Foundation

public enum StripEdge: Sendable, Hashable { case start, end }

/// One change to the strips of a clip. Drags always apply to the clip as it was when the drag began.
public enum StripEdit: Sendable {
    /// `layers` counts up from the bottom layer. One past the top makes a new layer.
    /// Layers that this empties go away, unless a drag still needs to show them.
    case move(Set<UUID>, ticks: Int64, layers: Int, keepsEmptyLayers: Bool = false)
    /// Cuts motion off or brings it back. The speed stays. A repeating strip gains or loses whole repeats.
    case trim(UUID, StripEdge, to: Int64)
    case fade(UUID, StripEdge, length: Int64)
    case split(Set<UUID>, at: Int64)
    /// Places copies after the originals, or `ticks` later when given.
    case duplicate(Set<UUID>, ticks: Int64? = nil)
    case delete(Set<UUID>)
    case mute(Set<UUID>, Bool)
    case muteLayer(UUID, Bool)
    case soloLayer(UUID, Bool)
    case renameLayer(UUID, String)
    /// A new strip on a layer, or on a new top layer.
    case add(ClipID, layer: UUID?, at: Int64)
    /// Replaces a strip with the same ID, for exact values.
    case update(ActionStrip)
    /// Plays only this strip while its keys are edited. Nil ends it.
    case editKeys(UUID?)

    public var undoLabel: String {
        switch self {
        case .move: "Move Strip"
        case .trim: "Trim Strip"
        case .fade: "Fade Strip"
        case .split: "Split Strip"
        case .duplicate: "Duplicate Strip"
        case .delete: "Delete Strip"
        case .mute(_, let on): on ? "Mute Strip" : "Unmute Strip"
        case .muteLayer(_, let on): on ? "Mute Layer" : "Unmute Layer"
        case .soloLayer(_, let on): on ? "Solo Layer" : "Unsolo Layer"
        case .renameLayer: "Rename Layer"
        case .add: "Add Strip"
        case .update: "Change Strip"
        case .editKeys(let id): id == nil ? "Finish Strip Keys" : "Edit Strip Keys"
        }
    }
}

public extension DocumentSnapshot {
    /// The clip's settings after an edit, and the strips to select then. Throws with the reason and leaves everything as it was.
    func applying(_ edit: StripEdit, clipID: ClipID) throws -> (settings: ActionSettings, selection: Set<UUID>) {
        guard let clip = clips[clipID] else { throw PolyCoreError.clipNotFound(clipID) }
        if let refusal = keyEditRefusal(clipID: clipID) { throw PolyCoreError.invalidOperation(refusal) }
        func fail(_ message: String) -> PolyCoreError { .invalidOperation(message) }
        var settings = clip.action ?? ActionSettings()
        var selection = Set<UUID>()

        func place(_ id: UUID) throws -> (layer: Int, strip: Int) {
            for (l, layer) in settings.layers.enumerated() {
                if let s = layer.strips.firstIndex(where: { $0.id == id }) { return (l, s) }
            }
            throw fail("That strip is no longer in ‘\(clip.name)’.")
        }
        func layer(_ id: UUID) throws -> Int {
            guard let index = settings.layers.firstIndex(where: { $0.id == id }) else { throw fail("That layer is no longer in ‘\(clip.name)’.") }
            return index
        }
        func known(_ ids: Set<UUID>) throws {
            guard !ids.isEmpty else { throw fail("Select a strip first.") }
            for id in ids { _ = try place(id) }
        }
        /// Where strips overlap, the one that starts later lies on top, so a fade in blends from the one before.
        func sort(_ index: Int) {
            settings.layers[index].strips = settings.layers[index].strips.enumerated()
                .sorted { ($0.element.start, $0.offset) < ($1.element.start, $1.offset) }.map(\.element)
        }
        func newLayer(_ strips: [ActionStrip] = []) {
            var number = settings.layers.count + 1
            while settings.layers.contains(where: { $0.name == "Layer \(number)" }) { number += 1 }
            settings.layers.append(ActionLayer(name: "Layer \(number)", strips: strips))
        }
        func change(_ id: UUID, _ body: (inout ActionStrip, AnimationClip?) throws -> Void) throws {
            let at = try place(id)
            try body(&settings.layers[at.layer].strips[at.strip], clips[settings.layers[at.layer].strips[at.strip].clipID])
            sort(at.layer)
            selection = [id]
        }
        func shifted(_ strip: ActionStrip, by ticks: Int64, id: UUID? = nil) throws -> ActionStrip {
            let start = strip.start.addingReportingOverflow(ticks), end = strip.end.addingReportingOverflow(ticks)
            guard !start.overflow, !end.overflow else { throw fail("A strip cannot move that far.") }
            var next = strip.copy(id: id ?? strip.id)
            next.start = start.partialValue
            next.end = end.partialValue
            return next
        }

        switch edit {
        case .move(let ids, let ticks, let up, let keepsEmpty):
            try known(ids)
            let from = settings.layers.indices.filter { settings.layers[$0].strips.contains { ids.contains($0.id) } }
            guard let low = from.first, let high = from.last else { break }
            let offset = min(max(up, -low), settings.layers.count - high)
            let hadStrips = Set(settings.layers.filter { !$0.strips.isEmpty }.map(\.id))
            var moved = [(layer: Int, strip: ActionStrip)]()
            for l in from {
                for strip in settings.layers[l].strips where ids.contains(strip.id) { moved.append((l + offset, try shifted(strip, by: ticks))) }
                settings.layers[l].strips.removeAll { ids.contains($0.id) }
            }
            if high + offset == settings.layers.count { newLayer() }
            for item in moved { settings.layers[item.layer].strips.append(item.strip) }
            for l in Set(moved.map(\.layer)) { sort(l) }
            if !keepsEmpty { settings.layers.removeAll { $0.strips.isEmpty && hadStrips.contains($0.id) } }
            selection = ids

        case .trim(let id, let edge, let tick):
            let least = max(1, clip.tick(atFrame: 1))
            try change(id) { strip, source in strip.trim(edge, to: tick, source: source, least: least) }

        case .fade(let id, let edge, let length):
            try change(id) { strip, _ in
                let duration = strip.end - strip.start
                switch edge {
                case .start: strip.blendIn = min(max(0, length), max(0, duration - strip.blendOut))
                case .end: strip.blendOut = min(max(0, length), max(0, duration - strip.blendIn))
                }
            }

        case .split(let ids, let tick):
            try known(ids)
            var cut = Set<UUID>()
            for l in settings.layers.indices {
                for strip in settings.layers[l].strips where ids.contains(strip.id) && strip.start < tick && tick < strip.end {
                    let halves = try strip.split(at: tick)
                    // A repeat snaps to a cycle boundary. On a Blender layer
                    // the left half owns this new join instead of restarting.
                    let seam = halves.0.end
                    if strip.repeats > 1, settings.layers[l].preferEndingStrip == true,
                       strip.sourceTick(at: seam) != halves.0.sourceTick(at: seam) {
                        throw fail("Splitting this repeat would change the pose at the cut. Leave the strip whole or bake its motion first.")
                    }
                    let at = try place(strip.id).strip
                    settings.layers[l].strips.replaceSubrange(at...at, with: [halves.0, halves.1])
                    cut.insert(halves.1.id)
                }
                sort(l)
            }
            guard !cut.isEmpty else { throw fail("Move the playhead inside the selected strip to split it there.") }
            selection = cut

        case .duplicate(let ids, let ticks):
            try known(ids)
            let chosen = settings.layers.flatMap(\.strips).filter { ids.contains($0.id) }
            let span = (chosen.map(\.end).max() ?? 0).subtractingReportingOverflow(chosen.map(\.start).min() ?? 0)
            guard !span.overflow else { throw fail("These strips are too far apart to duplicate together.") }
            for l in settings.layers.indices {
                for strip in settings.layers[l].strips where ids.contains(strip.id) {
                    let copy = try shifted(strip, by: ticks ?? span.partialValue, id: UUID())
                    settings.layers[l].strips.append(copy)
                    selection.insert(copy.id)
                }
                sort(l)
            }

        case .delete(let ids):
            try known(ids)
            let hadStrips = Set(settings.layers.filter { !$0.strips.isEmpty }.map(\.id))
            for l in settings.layers.indices { settings.layers[l].strips.removeAll { ids.contains($0.id) } }
            settings.layers.removeAll { $0.strips.isEmpty && hadStrips.contains($0.id) }
            if let tweak = settings.tweakStripID, ids.contains(tweak) { settings.tweakStripID = nil }

        case .mute(let ids, let on):
            try known(ids)
            for id in ids { let at = try place(id); settings.layers[at.layer].strips[at.strip].muted = on }
            selection = ids

        case .muteLayer(let id, let on): settings.layers[try layer(id)].muted = on
        case .soloLayer(let id, let on): settings.layers[try layer(id)].solo = on
        case .renameLayer(let id, let name):
            let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmed.isEmpty, trimmed.utf8.count <= 256 else { throw fail("Give the layer a name of at most 256 bytes.") }
            settings.layers[try layer(id)].name = trimmed

        case .add(let sourceID, let target, let tick):
            guard let source = clips[sourceID] else { throw PolyCoreError.clipNotFound(sourceID) }
            // A clip without layers plays its own keys. They stay as the bottom layer.
            if settings.layers.isEmpty, !clip.tracks.isEmpty {
                settings.layers = clip.layered().layers
                if sourceID == clipID, target == nil, tick <= clip.startTick { selection = Set(settings.layers[0].strips.map(\.id)); break }
            }
            let strip = ActionStrip(clip: source, start: tick)
            if let target { let l = try layer(target); settings.layers[l].strips.append(strip); sort(l) } else { newLayer([strip]) }
            selection = [strip.id]

        case .update(var strip):
            let at = try place(strip.id), old = settings.layers[at.layer].strips[at.strip]
            // A new length stretches the motion, and the strength over the strip with it.
            if strip.influenceKeys == old.influenceKeys, strip.start < strip.end, old.start < old.end {
                let scale = (Double(strip.end) - Double(strip.start)) / (Double(old.end) - Double(old.start))
                if scale != 1, scale.isFinite {
                    var keys = [ActionInfluenceKey]()
                    for key in old.influenceKeys {
                        guard let offset = Int64(exactly: (Double(key.offset) * scale).rounded()), offset > keys.last?.offset ?? -1 else { continue }
                        keys.append(.init(offset: offset, value: key.value))
                    }
                    if let last = keys.indices.last, let end = old.influenceKeys.last, end.offset == old.end &- old.start {
                        keys[last] = .init(offset: strip.end &- strip.start, value: end.value)
                    }
                    strip.influenceKeys = keys
                }
            }
            settings.layers[at.layer].strips[at.strip] = strip
            sort(at.layer)
            selection = [strip.id]

        case .editKeys(let id):
            if let id { _ = try place(id); selection = [id] }
            settings.tweakStripID = id
        }
        var checked = self
        checked.clips[clipID]?.action = settings
        try checked.validateActions()
        return (settings, selection)
    }

    /// The same edit as one undoable command.
    func command(for edit: StripEdit, clipID: ClipID) throws -> (command: DocumentCommand, selection: Set<UUID>) {
        let next = try applying(edit, clipID: clipID)
        let settings = next.settings == ActionSettings() ? nil : next.settings
        return (.batch(commands: [.setAction(clipID: clipID, settings: settings)], label: edit.undoLabel), next.selection)
    }
}

public extension AnimationClip {
    func strip(_ id: UUID) -> ActionStrip? { action?.layers.lazy.flatMap(\.strips).first { $0.id == id } }

    /// Where a dragged time lands: on a strip edge, a marker or one of `also` when that is within reach, else on a whole frame.
    func stripSnap(_ tick: Int64, reach: Int64, ignoring ids: Set<UUID> = [], also: [Int64] = []) -> (tick: Int64, isEdge: Bool) {
        let edges = (action?.layers ?? []).flatMap(\.strips).filter { !ids.contains($0.id) }.flatMap { [$0.start, $0.end] }
            + (action?.markers ?? []).map(\.tick) + also
        func far(_ other: Int64) -> UInt64 { tick >= other ? UInt64(bitPattern: tick &- other) : UInt64(bitPattern: other &- tick) }
        if let near = edges.min(by: { far($0) < far($1) }), far(near) <= UInt64(max(0, reach)) { return (near, true) }
        return (self.tick(atFrame: nearestFrame(atTick: tick)), false)
    }

    /// The strip whose keys are open, which is then the only one that plays.
    var openStrip: ActionStrip? { action?.tweakStripID.flatMap(strip) }
}

public extension ActionStrip {
    /// The source time that plays at a time inside the strip.
    func sourceTick(at tick: Int64) -> Int64 {
        let duration = Int128(end) - Int128(start), length = Int128(sourceEnd) - Int128(sourceStart)
        guard duration > 0 else { return sourceStart }
        let local = min(max(Int128(tick) - Int128(start), 0), duration)
        if repeatFrameRate != nil, local > 0, local < duration, isRepeatBoundary(at: tick) {
            return reversed ? sourceEnd : sourceStart
        }
        let phase = local == duration ? duration : (local * Int128(repeats)) % duration
        let delta = roundedQuotient(phase * length, duration)
        return reversed ? sourceEnd - delta : sourceStart + delta
    }

    internal func isRepeatBoundary(at tick: Int64) -> Bool {
        guard repeatFrameRate != nil, (1...4096).contains(repeats), start < end,
              tick >= start, tick <= end else { return false }
        // Trim and Split retain the imported clock on a single cycle.
        if tick == start || tick == end { return true }
        guard repeats > 1 else { return false }
        let local = Int128(tick) - Int128(start)
        let cycle = roundedQuotient(local * Int128(repeats), Int128(end) - Int128(start))
        return repeatBoundary(after: Int(cycle)) == tick
    }

    /// Recover the original quarter-frame indices only when both strip
    /// bounds and every cycle fit the imported grid. Off-grid edits use ticks.
    private var repeatGrid: (first: Int128, last: Int128, period: Int128, rate: Int128)? {
        guard let fps = repeatFrameRate, (1...120).contains(fps),
              (2...4096).contains(repeats), start < end else { return nil }
        let clock = Int128(TimeClock.ticksPerSecond), rate = Int128(fps) * 4
        let first = Int128(roundedQuotient(Int128(start) * rate, clock))
        let last = Int128(roundedQuotient(Int128(end) * rate, clock))
        guard roundedQuotient(first * clock, rate) == start,
              roundedQuotient(last * clock, rate) == end,
              (last - first).isMultiple(of: Int128(repeats)) else { return nil }
        return (first, last, (last - first) / Int128(repeats), rate)
    }

    /// Include extensions. A requested midpoint can be outside the old span.
    internal func isRepeatMidpoint(atEighthFrame frame: Int64) -> Bool {
        guard let grid = repeatGrid else { return false }
        let offset = abs(Int128(frame) - 2 * grid.first)
        return offset % (2 * grid.period) == grid.period
    }

    /// Round the absolute restart once, including extensions past either bound.
    private func repeatBoundary(after cycle: Int) -> Int64? {
        guard let grid = repeatGrid else { return nil }
        let quarter = grid.first + grid.period * Int128(cycle)
        return roundedQuotient(quarter * Int128(TimeClock.ticksPerSecond), grid.rate)
    }

    /// Trim and Split choose the nearest whole cycle. Halfway between
    /// quarter-frame boundaries is an eighth frame. Recover that exact
    /// position before rounding the count to even, never its adjacent ticks.
    private func nearestRepeatCount(for length: Int128, fromEnd: Bool = false) -> Int {
        guard let grid = repeatGrid else {
            return Int(roundedQuotient(length * Int128(repeats), Int128(end) - Int128(start)))
        }
        let clock = Int128(TimeClock.ticksPerSecond)
        let origin = fromEnd ? grid.last : grid.first
        let tick = fromEnd ? Int128(end) - length : Int128(start) + length
        let eighth = Int128(roundedQuotient(tick * grid.rate * 2, clock))
        if roundedQuotient(eighth * clock, grid.rate * 2) == tick {
            return Int(roundedQuotient(abs(eighth - 2 * origin), 2 * grid.period))
        }
        return Int(roundedQuotient(abs(tick * grid.rate - origin * clock), grid.period * clock))
    }

    /// The first time that a source time plays, inside the strip.
    func tick(atSource source: Int64) -> Int64 {
        let duration = Int128(end) - Int128(start), length = Int128(sourceEnd) - Int128(sourceStart)
        guard length > 0, repeats > 0 else { return start }
        let delta = reversed ? Int128(sourceEnd) - Int128(source) : Int128(source) - Int128(sourceStart)
        return start + roundedQuotient(min(max(delta, 0), length) * duration, length * Int128(repeats))
    }

    fileprivate func copy(id: UUID) -> ActionStrip {
        var next = ActionStrip(id: id, clip: AnimationClip(id: clipID, name: ""), start: start, end: end, repeats: repeats, reversed: reversed, mix: mix,
                               influence: influence, influenceKeys: influenceKeys, blendIn: blendIn, blendOut: blendOut, muted: muted, slot: slot)
        next.repeatFrameRate = repeatFrameRate
        next.sourceStart = sourceStart
        next.sourceEnd = sourceEnd
        return next
    }

    private func influence(atOffset offset: Int64) -> Double {
        guard var a = influenceKeys.first else { return 1 }
        for b in influenceKeys.dropFirst() {
            if offset <= b.offset {
                return a.value + (b.value - a.value) * min(1, max(0, Double(offset - a.offset) / Double(b.offset - a.offset)))
            }
            a = b
        }
        return a.value
    }

    /// Keeps the influence curve where it was in time while the strip covers `from...to` of its old offsets.
    private mutating func cropInfluence(from: Int64, to: Int64) {
        guard let first = influenceKeys.first, let last = influenceKeys.last else { return }
        var keys = influenceKeys.filter { $0.offset >= from && $0.offset <= to }
        if first.offset < from, keys.first?.offset != from { keys.insert(.init(offset: from, value: influence(atOffset: from)), at: 0) }
        if last.offset > to, keys.last?.offset != to { keys.append(.init(offset: to, value: influence(atOffset: to))) }
        influenceKeys = keys.map { .init(offset: $0.offset - from, value: $0.value) }
    }

    fileprivate mutating func trim(_ edge: StripEdge, to tick: Int64, source: AnimationClip?, least: Int64) {
        let duration = Int128(end) - Int128(start), length = Int128(sourceEnd) - Int128(sourceStart)
        guard duration > 0 else { return }
        let old = (start: start, end: end)
        // The strip gets this long, measured from the edge that stays.
        var wanted = max(Int128(min(Int64(clamping: duration), least)), edge == .end ? Int128(tick) - Int128(start) : Int128(end) - Int128(tick))
        if repeats > 1 {
            let count = min(4096, max(1, nearestRepeatCount(for: wanted, fromEnd: edge == .start)))
            let cut = edge == .end ? count : repeats - count
            // The requested time picks the cycle. Snap to its absolute
            // boundary even when the request falls between restarts.
            if let snapped = repeatBoundary(after: cut) {
                wanted = edge == .end ? Int128(snapped) - Int128(start) : Int128(end) - Int128(snapped)
            } else {
                wanted = Int128(roundedQuotient(duration * Int128(count), Int128(repeats)))
            }
            repeats = count
        } else if length > 0 {
            // Which end of the source this edge reveals.
            let late = (edge == .end) != reversed
            let first = min(sourceStart, source?.startTick ?? sourceStart)
            let final = max(sourceEnd, source.map { $0.terminalKeyTick ?? $0.endTick } ?? sourceEnd)
            let room = late ? Int128(final) - Int128(sourceEnd) : Int128(sourceStart) - Int128(first)
            wanted = min(wanted, duration + Int128(roundedQuotient(room * duration, length)))
            let kept = min(length + room, Int128(roundedQuotient(wanted * length, duration)))
            if late { sourceEnd = Int64(clamping: Int128(sourceStart) + kept) } else { sourceStart = Int64(clamping: Int128(sourceEnd) - kept) }
        }
        if edge == .end { end = Int64(clamping: Int128(start) + wanted) } else { start = Int64(clamping: Int128(end) - wanted) }
        cropInfluence(from: start - old.start, to: end - old.start)
        blendIn = min(blendIn, end - start)
        blendOut = min(blendOut, end - start - blendIn)
    }

    /// Two strips that play exactly what this one did. A repeating strip splits between two repeats.
    fileprivate func split(at tick: Int64) throws -> (ActionStrip, ActionStrip) {
        var cut = tick
        var left = self, right = copy(id: UUID())
        if repeats > 1 {
            let duration = Int128(end) - Int128(start)
            let done = min(repeats - 1, max(1, nearestRepeatCount(for: Int128(tick) - Int128(start))))
            cut = repeatBoundary(after: done) ??
                Int64(clamping: Int128(start) + Int128(roundedQuotient(duration * Int128(done), Int128(repeats))))
            left.repeats = done
            right.repeats = repeats - done
        } else {
            let at = sourceTick(at: tick)
            if reversed { left.sourceStart = at; right.sourceEnd = at } else { left.sourceEnd = at; right.sourceStart = at }
        }
        guard cut > start, cut < end else { throw PolyCoreError.invalidOperation("This strip is too short to split.") }
        guard cut - start >= blendIn, end - cut >= blendOut else {
            throw PolyCoreError.invalidOperation("Split outside the fades, or shorten the fade first.")
        }
        left.end = cut
        right.start = cut
        left.blendOut = 0
        right.blendIn = 0
        left.cropInfluence(from: 0, to: cut - start)
        right.cropInfluence(from: cut - start, to: end - start)
        return (left, right)
    }
}
