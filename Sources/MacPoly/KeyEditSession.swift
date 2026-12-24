import Foundation
import Observation
import PolyCore

/// What the key editors need from the document. A drag is one preview, always computed from the scene it started with.
@MainActor
protocol KeyEditHost: AnyObject {
    /// The committed scene, or the preview while one is live.
    var keyScene: DocumentSnapshot { get }
    /// Opens a preview. False when the document refuses, after telling the artist why.
    func beginKeyEdit(_ label: String) -> Bool
    func previewKeys(_ command: DocumentCommand) -> Result<DocumentSnapshot, PolyCoreError>
    /// Back to the start of the drag, with the preview still open.
    func resetKeyEdit(_ label: String)
    @discardableResult func endKeyEdit() -> Bool
    func cancelKeyEdit()
    @discardableResult func commitKeys(_ command: DocumentCommand) -> Bool
    func refuseKeyEdit(_ message: String)
}

/// Rows to show. Pose mode narrows to bones, other modes to selected things.
struct KeyFilter: Equatable {
    var owners: Set<UUID> = []
    var bones: Set<JointID>?

    func shows(_ curve: AnimationCurve) -> Bool {
        guard let bones else { return owners.contains(curve.owner) }
        return curve.target.joint.map { bones.contains($0.joint) } ?? false
    }
}

struct KeyRow: Equatable {
    enum ID: Hashable { case owner(UUID), curve(CurveID) }
    let id: ID
    let title: String
    /// Positions in `KeyEditSession.curves`: one for a channel, all of them for an owner.
    let curves: [Int]
    let isLocked: Bool

    var isOwner: Bool { if case .owner = id { true } else { false } }
}

/// Values on the vertical axis of the curve editor.
struct ValueAxis: Equatable {
    var middle = 0.0
    var unitsPerPoint = 0.02
}

/// Selection, filters and edits of keys. Both canvases draw from this and hand their pointer to it, so all of it
/// works without a window.
@MainActor @Observable
final class KeyEditSession {
    let timeline: TimelineViewState

    /// More curves than this at once are unreadable and slow.
    nonisolated static let maximumShown = 64

    init(timeline: TimelineViewState = TimelineViewState()) { self.timeline = timeline }

    // MARK: What is shown

    private(set) var clip: AnimationClip?
    private(set) var curves: [AnimationCurve] = []
    private(set) var rows: [KeyRow] = []
    private(set) var refusal: String?
    private(set) var filter: KeyFilter?
    private(set) var collapsed = Set<UUID>()
    /// Rows clicked in the list. The curve editor shows these, or everything when none is chosen.
    private(set) var chosen = Set<CurveID>()
    /// Narrows the rows to what is selected in the scene.
    var showsOnlySelected = false
    var axes: Set<Int> = [0, 1, 2]
    var isNormalized = false { didSet { if isNormalized != oldValue { plots = [:]; fitValues() } } }
    var value = ValueAxis()
    var scroll: CGFloat = 0
    /// Size of the canvas, with the names.
    private(set) var size = CGSize.zero
    @ObservationIgnored private(set) var fitsValues = true
    @ObservationIgnored private var shownBefore: [CurveID] = []
    @ObservationIgnored var plots = [Int: CurvePlot]()
    @ObservationIgnored private(set) var indices = [CurveID: Int]()
    @ObservationIgnored private var scene: DocumentSnapshot?

    // MARK: Selection

    private(set) var selection = Set<KeyRef>() { didSet { regroup() } }
    /// The same selection by curve, for drawing.
    @ObservationIgnored private(set) var marks = [CurveID: Set<KeyID>]()
    @ObservationIgnored private(set) var span: ClosedRange<Int64>?

    // MARK: The drag

    enum Press {
        case none
        case pending(CGPoint, KeyHit, PointerModifiers)
        case box(CGPoint, CGPoint, base: Set<KeyRef>, removes: Bool)
        case edit(KeyDrag)
        /// Escape ended the drag. The button is still down.
        case ignored
    }
    var press = Press.none
    /// Unselected keys the drag would replace, at the places they had.
    var lost: [CurveID: [Keyframe]] = [:]
    /// Why the last step was refused. The step before it stays.
    var problem: String?
    var readout: String?
    @ObservationIgnored var names: NamesPicture?
    @ObservationIgnored var copiedWith: Set<ObjectID> = []

    var isDragging: Bool { if case .edit = press { true } else { false } }
    var lostCount: Int { lost.values.reduce(0) { $0 + $1.count } }

    // MARK: - Following the document

    /// Call whenever the scene, the clip or the filter may have changed.
    func sync(_ scene: DocumentSnapshot, clipID: ClipID?, filter: KeyFilter? = nil) {
        if clipID != clip?.id {
            selection = []
            chosen = []
            collapsed = []
            lost = [:]
            scroll = 0
        }
        self.filter = filter
        self.scene = scene
        clip = clipID.flatMap { scene.clips[$0] }
        refusal = clip.flatMap { scene.keyEditRefusal(clipID: $0.id) }
        let before = curves, known = plots
        curves = clip.map { scene.animationCurves(clipID: $0.id) } ?? []
        indices = Dictionary(curves.enumerated().map { ($0.element.id, $0.offset) }) { a, _ in a }
        // Curves that still share the memory of their keys have not changed.
        plots = isNormalized ? [:] : known.filter { i, _ in
            i < curves.count && i < before.count && curves[i].id == before[i].id && curves[i].keys.count == before[i].keys.count
                && curves[i].keys.withUnsafeBufferPointer { a in before[i].keys.withUnsafeBufferPointer { a.baseAddress == $0.baseAddress } }
        }
        if !isDragging { prune() }
        rebuildRows()
    }

    private func prune() {
        chosen = chosen.filter { indices[$0] != nil }
        guard !selection.isEmpty else { return }
        var kept = Set<KeyRef>()
        kept.reserveCapacity(selection.count)
        for (id, keys) in marks {
            guard let i = indices[id] else { continue }
            for key in curves[i].keys where keys.contains(key.id) { kept.insert(.init(curve: id, key: key.id)) }
        }
        selection = kept
    }

    private func regroup() {
        var next = [CurveID: Set<KeyID>]()
        for ref in selection { next[ref.curve, default: []].insert(ref.key) }
        marks = next
        measureSpan()
    }

    /// The first and last selected tick.
    private func measureSpan() {
        var low = Int64.max, high = Int64.min
        for (id, keys) in marks {
            guard let i = indices[id] else { continue }
            // Keys are in time order, so the first and last hits are enough.
            if let first = curves[i].keys.first(where: { keys.contains($0.id) }) { low = min(low, first.tick) }
            if let last = curves[i].keys.last(where: { keys.contains($0.id) }) { high = max(high, last.tick) }
        }
        span = low <= high ? low...high : nil
    }

    private func rebuildRows() {
        measureSpan()
        guard let scene else { rows = []; return }
        var order = [UUID](), groups = [UUID: [Int]]()
        for (i, curve) in curves.enumerated() where filter?.shows(curve) ?? true {
            if groups[curve.owner] == nil { order.append(curve.owner) }
            groups[curve.owner, default: []].append(i)
        }
        var next = [KeyRow]()
        for owner in order {
            let members = groups[owner]!, locked = scene.effectiveLocked(objectID: ObjectID(rawValue: owner))
            next.append(KeyRow(id: .owner(owner), title: Self.name(owner, in: scene), curves: members, isLocked: locked))
            guard !collapsed.contains(owner) else { continue }
            for i in members { next.append(KeyRow(id: .curve(curves[i].id), title: curves[i].label, curves: [i], isLocked: locked)) }
        }
        rows = next
        clampScroll()
        let shown = shownCurves.map { curves[$0].id }
        if shown != shownBefore {
            shownBefore = shown
            fitValues()
        }
    }

    static func name(_ owner: UUID, in scene: DocumentSnapshot) -> String {
        scene.objects[ObjectID(rawValue: owner)]?.name ?? scene.skeletons[SkeletonID(rawValue: owner)]?.name
            ?? scene.materials[MaterialID(rawValue: owner)]?.name ?? "Missing item"
    }

    // MARK: - Layout

    nonisolated static let rowHeight: CGFloat = 24
    var labelWidth: CGFloat { TimelineViewState.labelWidth }

    func resize(_ size: CGSize) {
        guard size != self.size else { return }
        self.size = size
        clampScroll()
        if fitsValues { fitValues() }
    }

    func scrollRows(by points: CGFloat) {
        scroll += points
        clampScroll()
    }

    private func clampScroll() {
        let limit = max(0, CGFloat(rows.count) * Self.rowHeight + 6 - size.height)
        let next = min(max(scroll, 0), limit)
        if next != scroll { scroll = next }
    }

    var visibleRows: Range<Int> {
        let first = min(rows.count, max(0, Int(scroll / Self.rowHeight)))
        let last = min(rows.count, Int(((scroll + size.height) / Self.rowHeight).rounded(.up)))
        return first..<max(first, last)
    }

    func rowTop(_ row: Int) -> CGFloat { CGFloat(row) * Self.rowHeight - scroll }

    func row(at y: CGFloat) -> Int? {
        let row = Int(((y + scroll) / Self.rowHeight).rounded(.down))
        return rows.indices.contains(row) ? row : nil
    }

    /// Multiply a tick by `scale` and add `offset` to get its x. One conversion for the whole canvas keeps drawing fast.
    var time: (scale: Double, offset: Double) {
        let axis = timeline.axis, fps = clip?.preciseFPS ?? 24
        return (fps / Double(TimeClock.ticksPerSecond) / axis.framesPerPoint, Double(labelWidth) - axis.firstFrame / axis.framesPerPoint)
    }

    func x(_ tick: Int64) -> CGFloat { let time = time; return CGFloat(Double(tick) * time.scale + time.offset) }
    func y(_ shown: Double) -> CGFloat { size.height / 2 - CGFloat((shown - value.middle) / value.unitsPerPoint) }
    func shownValue(_ y: CGFloat) -> Double { value.middle + Double(size.height / 2 - y) * value.unitsPerPoint }

    // MARK: - Curves in view

    /// Positions of the curves the curve editor draws.
    var shownCurves: [Int] {
        let visible = curves.indices.filter { (filter?.shows(curves[$0]) ?? true) }
        let picked = visible.filter { chosen.contains(curves[$0].id) }
        return Array((picked.isEmpty ? visible : picked).prefix(Self.maximumShown))
    }

    /// How many curves would show without the limit.
    var wantedCurves: Int {
        let visible = curves.filter { filter?.shows($0) ?? true }
        let picked = visible.filter { chosen.contains($0.id) }.count
        return picked == 0 ? visible.count : picked
    }

    /// The curve that extrapolation and modifiers apply to: the row clicked last, or the only one with selected keys.
    var focusCurve: AnimationCurve? {
        if chosen.count == 1, let id = chosen.first, let i = indices[id] { return curves[i] }
        let picked = marks.keys.filter { chosen.isEmpty || chosen.contains($0) }
        if picked.count == 1, let i = indices[picked.first!] { return curves[i] }
        return curves.indices.filter { filter?.shows(curves[$0]) ?? true }.count == 1 ? shownCurves.first.map { curves[$0] } : nil
    }

    func showsAxis(_ axis: Int, of curve: AnimationCurve) -> Bool { curve.componentCount == 1 || axes.contains(axis) }

    func plot(_ i: Int) -> CurvePlot {
        if let plot = plots[i] { return plot }
        var plot = CurvePlot(curves[i])
        if isNormalized {
            // Heights stay still during a drag, or the grabbed key would run from the pointer.
            if case .edit(let drag) = press, let frame = drag.heights[curves[i].id] { plot.frames = frame } else { plot.normalize() }
        }
        plots[i] = plot
        return plot
    }

    /// Fits the values of some keys, or of all shown curves with their overshoot.
    func fitValues(selected: Bool = false) {
        var low = Double.infinity, high = -Double.infinity
        for i in shownCurves {
            let curve = curves[i], plot = plot(i)
            for axis in 0..<plot.axisCount where showsAxis(axis, of: curve) {
                for k in curve.keys.indices {
                    if selected {
                        guard marks[curve.id]?.contains(curve.keys[k].id) == true else { continue }
                        let v = plot.shown(k, axis)
                        low = min(low, v); high = max(high, v)
                    } else {
                        let range = plot.reach(k, axis, curve)
                        low = min(low, plot.shown(value: range.lowerBound, axis)); high = max(high, plot.shown(value: range.upperBound, axis))
                    }
                }
            }
        }
        fitsValues = !selected
        guard low.isFinite, high.isFinite, high - low < 1e200 else { value = ValueAxis(); return }
        let room = Double(max(20, size.height - 44)), least = max(1e-3, max(abs(low), abs(high)) * 0.02)
        value = ValueAxis(middle: (low + high) / 2, unitsPerPoint: max(high - low, least) / room)
    }

    func panValues(by points: CGFloat) {
        guard points != 0 else { return }
        value.middle = min(max(value.middle + Double(points) * value.unitsPerPoint, -1e200), 1e200)
        fitsValues = false
    }

    func zoomValues(by factor: Double, around y: CGFloat) {
        guard factor.isFinite, factor > 0 else { return }
        let held = shownValue(y), next = min(max(value.unitsPerPoint / factor, 1e-9), 1e9)
        value.unitsPerPoint = next
        value.middle = held - Double(size.height / 2 - y) * next
        fitsValues = false
    }

    func fitAll() {
        timeline.showWholeClip()
        fitValues()
    }

    /// Frames the selected keys, or everything when nothing is selected.
    func fitSelection() {
        guard let clip, let span else { return fitAll() }
        let a = clip.frame(atTick: span.lowerBound), b = clip.frame(atTick: span.upperBound)
        timeline.show(b - a < 4 ? (a + b) / 2 - 6...(a + b) / 2 + 6 : a...b)
        fitValues(selected: true)
    }

    // MARK: - Choosing

    func select(_ keys: Set<KeyRef>) { if keys != selection { selection = keys } }

    /// For the exact value sheet, which knows only key IDs.
    func select(ids: Set<KeyID>) {
        var found = Set<KeyRef>()
        for curve in curves { for key in curve.keys where ids.contains(key.id) { found.insert(.init(curve: curve.id, key: key.id)) } }
        select(found)
    }

    /// Every key of the rows in view, or of the drawn curves.
    func selectAll() {
        let which = timeline.tab == .curves ? shownCurves : curves.indices.filter { filter?.shows(curves[$0]) ?? true }
        select(Set(which.flatMap { i in curves[i].keys.map { KeyRef(curve: curves[i].id, key: $0.id) } }))
    }

    /// Clicking the only chosen row again lets go of it.
    func choose(_ ids: Set<CurveID>, extending: Bool = false, toggles: Bool = true) {
        if !extending { chosen = toggles && chosen == ids ? [] : ids }
        else if ids.isSubset(of: chosen) { chosen.subtract(ids) }
        else { chosen.formUnion(ids) }
        rebuildRows()
    }

    func toggleOpen(_ owner: UUID) {
        if collapsed.remove(owner) == nil { collapsed.insert(owner) }
        rebuildRows()
    }

    func isChosen(_ row: KeyRow) -> Bool { !row.curves.isEmpty && row.curves.allSatisfy { chosen.contains(curves[$0].id) } }

    // MARK: - Edits without a drag

    /// Shows a scene that came out of an edit before the document reports it.
    func show(_ next: DocumentSnapshot) { sync(next, clipID: clip?.id, filter: filter) }

    /// The keys that an edit may change, or nil after saying why not.
    func editable(_ keys: Set<KeyRef>, host: any KeyEditHost) -> ClipID? {
        guard let clip, let scene else { return nil }
        if let refusal { host.refuseKeyEdit(refusal); return nil }
        for id in Set(keys.map(\.curve)) {
            guard let i = indices[id] else { continue }
            let owner = curves[i].owner
            if scene.effectiveLocked(objectID: ObjectID(rawValue: owner)) {
                host.refuseKeyEdit("Unlock “\(Self.name(owner, in: scene))” before changing its keys.")
                return nil
            }
        }
        return clip.id
    }

    @discardableResult
    func apply(_ edit: KeyCurveEdit, to keys: Set<KeyRef>, host: any KeyEditHost) -> Bool {
        guard case .none = press, let id = editable(keys, host: host) else { return false }
        guard host.commitKeys(.editCurves(clipID: id, edit: edit)) else { return false }
        show(host.keyScene)
        return true
    }

    /// The segments an easing changes: those between selected keys, or the one after a key that is selected alone.
    var easedSegments: Set<KeyRef> {
        var result = Set<KeyRef>()
        for (id, picked) in marks {
            guard let i = indices[id] else { continue }
            let keys = curves[i].keys
            for k in keys.indices.dropLast() where picked.contains(keys[k].id) && (picked.count == 1 || picked.contains(keys[k + 1].id)) {
                result.insert(.init(curve: id, key: keys[k].id))
            }
        }
        return result
    }

    func ease(_ curve: KeyEaseCurve, host: any KeyEditHost) {
        let segments = easedSegments
        guard !segments.isEmpty else { return host.refuseKeyEdit(Self.noSegment) }
        apply(.ease(segments, curve), to: segments, host: host)
    }

    func interpolate(_ mode: InterpolationMode, host: any KeyEditHost) {
        let segments = easedSegments
        guard !segments.isEmpty else { return host.refuseKeyEdit(Self.noSegment) }
        apply(.interpolation(segments, mode), to: segments, host: host)
    }

    private static let noSegment = "Easing shapes the motion from one key to the next. Select a key that has another key after it."

    /// What the selected segments have in common, for the easing picker.
    enum Speed: Hashable { case step, linear, smooth, eased(KeyEaseCurve), mixed }
    var speed: Speed? {
        var found: Speed?
        for (id, keys) in Dictionary(grouping: easedSegments, by: \.curve) {
            guard let i = indices[id] else { continue }
            let wanted = Set(keys.map(\.key))
            let eases = Dictionary((curves[i].channel?.eases ?? []).map { ($0.keyID, $0.curve) }) { a, _ in a }
            for key in curves[i].keys where wanted.contains(key.id) {
                let next: Speed = switch key.interpolation {
                case .step: .step
                case .cubicHermite: .smooth
                case .linear: eases[key.id].map { .eased($0) } ?? .linear
                }
                if let found, found != next { return .mixed }
                found = next
            }
        }
        return found
    }

    var selectsOnlyRotation: Bool { !marks.isEmpty && marks.keys.allSatisfy { indices[$0].map { curves[$0].isRotation } ?? true } }

    func delete(host: any KeyEditHost) {
        guard !selection.isEmpty else { return }
        apply(.delete(selection), to: selection, host: host)
    }

    /// Moves the selected keys by whole frames.
    func nudge(by frames: Int, host: any KeyEditHost) {
        guard let clip, !selection.isEmpty else { return }
        apply(.move(selection, ticks: clip.tick(atFrame: frames) - clip.tick(atFrame: 0), value: 0, axes: []), to: selection, host: host)
    }

    /// Selected keys whose two handles point in different directions, on any axis.
    private var brokenHandles: [(KeyRef, axis: Int, slope: Double, weight: Double)] {
        marks.flatMap { id, picked -> [(KeyRef, axis: Int, slope: Double, weight: Double)] in
            guard let i = indices[id], !curves[i].isRotation else { return [] }
            let keys = curves[i].keys
            return keys.indices.filter { picked.contains(keys[$0].id) }.flatMap { k in
                (0..<curves[i].componentCount).compactMap { axis in
                    guard curves[i].isBroken(k, axis), let a = keys[k].inTangent, let b = keys[k].outTangent else { return nil }
                    return (KeyRef(curve: id, key: keys[k].id), axis, (a[axis] + b[axis]) / 2, curves[i].handle(k).outgoing)
                }
            }
        }
    }
    var canAlignHandles: Bool { selection.count <= 2_000 && !brokenHandles.isEmpty }

    func alignHandles(host: any KeyEditHost) {
        guard case .none = press, let id = editable(selection, host: host) else { return }
        let edits = brokenHandles.map {
            DocumentCommand.editCurves(clipID: id, edit: .tangent($0.0, axis: $0.axis, incoming: false, slope: $0.slope, weight: $0.weight, aligned: true))
        }
        guard !edits.isEmpty, host.commitKeys(.batch(commands: edits, label: "Align Curve Handles")) else { return }
        show(host.keyScene)
    }

    // MARK: - Clipboard

    func copy(host: any KeyEditHost) -> KeyClipboard? {
        guard let clip, let scene, !selection.isEmpty else { return nil }
        do { return try scene.copyingKeys(selection, clipID: clip.id) } catch {
            host.refuseKeyEdit(error.localizedDescription)
            return nil
        }
    }

    /// Pastes at a tick and selects what arrived. Channels that do not fit are named by the document.
    @discardableResult
    func paste(_ keys: KeyClipboard, at tick: Int64, onto object: ObjectID? = nil, host: any KeyEditHost) -> Bool {
        guard case .none = press, let before = scene, let id = editable([], host: host) else { return false }
        guard host.commitKeys(.editCurves(clipID: id, edit: .paste(keys, at: tick, onto: object))) else { return false }
        show(host.keyScene)
        select(before.keysAdded(in: host.keyScene, clipID: id))
        return true
    }

    /// Where a plain Paste goes. Choosing another single object since the copy means "put them on this one".
    func pasteTarget(_ keys: KeyClipboard, selected: Set<ObjectID>) -> ObjectID? {
        guard keys.owners.count == 1, selected.count == 1, let object = selected.first, object.rawValue != keys.owners.first else { return nil }
        let isKnown = scene.map { scene in
            keys.owners.allSatisfy { scene.objects[ObjectID(rawValue: $0)] != nil || scene.skeletons[SkeletonID(rawValue: $0)] != nil || scene.materials[MaterialID(rawValue: $0)] != nil }
        } ?? false
        return isKnown && selected == copiedWith ? nil : object
    }

    /// Copies the selected keys to one frame after the last of them.
    func duplicate(host: any KeyEditHost) {
        guard let clip, let span, let keys = copy(host: host) else { return }
        paste(keys, at: span.upperBound + clip.tick(atFrame: 1) - clip.tick(atFrame: 0), host: host)
    }
}

extension AnimationCurve {
    /// Handle weights of a key, a third of the segment when none are stored.
    func handle(_ k: Int) -> (incoming: Double, outgoing: Double) {
        guard let stored = channel?.handles.first(where: { $0.keyID == keys[k].id }) else { return (1 / 3, 1 / 3) }
        return (stored.incoming, stored.outgoing)
    }

    /// The end of a handle in ticks and units from its key, or nil when the segment on that side has no handles.
    func handleOffset(_ k: Int, axis: Int, incoming: Bool) -> (ticks: Double, value: Double)? {
        let segment = incoming ? k - 1 : k
        guard !isRotation, segment >= 0, segment + 1 < keys.count, keys[segment].interpolation == .cubicHermite else { return nil }
        let length = Double(keys[segment + 1].tick - keys[segment].tick), weights = handle(k)
        let tangent = incoming ? keys[k].inTangent : keys[k].outTangent
        let slope = tangent?.indices.contains(axis) == true ? tangent![axis] : 0
        let ticks = (incoming ? -weights.incoming : weights.outgoing) * length
        return (ticks, slope * ticks / Double(TimeClock.ticksPerSecond))
    }

    /// Both handles show and point in different directions.
    func isBroken(_ k: Int, _ axis: Int) -> Bool {
        guard handleOffset(k, axis: axis, incoming: true) != nil, handleOffset(k, axis: axis, incoming: false) != nil else { return false }
        let a = keys[k].inTangent.map { $0[axis] } ?? 0, b = keys[k].outTangent.map { $0[axis] } ?? 0
        return abs(a - b) > 1e-9 * max(1, abs(a), abs(b))
    }
}

/// The values of one curve as the curve editor shows them: rotation in degrees without jumps, and optionally each axis
/// stretched to the same height.
struct CurvePlot {
    /// One entry a key. A single value uses X only.
    let values: [SIMD3<Double>]
    let axisCount: Int
    /// Rotation keys shown as the equal turn (x + 180, 180 - y, z + 180), whose Y runs the other way.
    let flipped: Set<Int>
    /// What to subtract and divide by, for each axis.
    var frames: (low: SIMD3<Double>, height: SIMD3<Double>) = (.zero, .one)

    init(_ curve: AnimationCurve) {
        axisCount = min(3, curve.componentCount)
        var result = [SIMD3<Double>]()
        result.reserveCapacity(curve.keys.count)
        var previous: (turn: Quatd, degrees: SIMD3<Double>)?, flips = Set<Int>()
        for (k, key) in curve.keys.enumerated() {
            switch key.value {
            case .scalar(let v): result.append(SIMD3(v, 0, 0))
            case .vec3(let v): result.append(v)
            case .quat(let turn):
                var degrees = turn.toEulerXYZDegrees()
                if let previous {
                    let straight = Self.unwrap(degrees, near: previous.degrees)
                    if (straight - previous.degrees).largest > 90 {
                        // Follow the turn itself, so that the line between two keys ends on the next key.
                        degrees = (1...16).reduce(previous.degrees) {
                            Self.unwrap(Quatd.turning(previous.turn, turn, share: Double($1) / 16).toEulerXYZDegrees(), near: $0)
                        }
                    } else { degrees = straight }
                }
                let apart = (degrees.y - turn.toEulerXYZDegrees().y) / 360
                if abs(apart - apart.rounded()) * 360 > 1e-6 { flips.insert(k) }
                previous = (turn, degrees)
                result.append(degrees)
            }
        }
        values = result
        flipped = flips
    }

    /// The same turn in the angles closest to `other`. Two sets of angles describe every turn, and whole turns can be added,
    /// so a turn past 90 degrees about Y stays on Y instead of jumping to X and Z.
    static func unwrap(_ degrees: SIMD3<Double>, near other: SIMD3<Double>) -> SIMD3<Double> {
        func near(_ v: SIMD3<Double>) -> SIMD3<Double> { v + ((other - v) / 360).rounded(.toNearestOrEven) * 360 }
        let same = near(degrees), equal = near(SIMD3(degrees.x + 180, 180 - degrees.y, degrees.z + 180))
        func distance(_ v: SIMD3<Double>) -> Double { abs(v.x - other.x) + abs(v.y - other.y) + abs(v.z - other.z) }
        return distance(equal) + 1e-6 < distance(same) ? equal : same
    }

    mutating func normalize() {
        guard var low = values.first else { return }
        var high = low
        for v in values { low = pointwiseMin(low, v); high = pointwiseMax(high, v) }
        var height = high - low
        for axis in 0..<3 where !(height[axis] > 1e-9) { low[axis] -= 0.5; height[axis] = 1 }
        frames = (low, height)
    }

    func shown(value: Double, _ axis: Int) -> Double { (value - frames.low[axis]) / frames.height[axis] }
    func shown(_ k: Int, _ axis: Int) -> Double { shown(value: values[k][axis], axis) }

    /// Values the segment after a key may pass through, before it is stretched.
    func reach(_ k: Int, _ axis: Int, _ curve: AnimationCurve) -> ClosedRange<Double> {
        let a = values[k][axis]
        guard k + 1 < values.count else { return a...a }
        let b = values[k + 1][axis]
        var low = min(a, b), high = max(a, b)
        let key = curve.keys[k]
        if key.interpolation == .cubicHermite, let out = curve.handleOffset(k, axis: axis, incoming: false)?.value,
           let into = curve.handleOffset(k + 1, axis: axis, incoming: true)?.value {
            for step in 1..<8 {
                let u = Double(step) / 8, w = 1 - u
                let v = w * w * w * a + 3 * w * w * u * (a + out) + 3 * w * u * u * (b + into) + u * u * u * b
                low = min(low, v); high = max(high, v)
            }
        } else if key.interpolation == .linear, let ease = curve.channel?.eases?.first(where: { $0.keyID == key.id })?.curve {
            for share in [ease.range.lowerBound, ease.range.upperBound] {
                low = min(low, a + (b - a) * share); high = max(high, a + (b - a) * share)
            }
        }
        return low...high
    }
}

private extension SIMD3<Double> {
    var largest: Double { Swift.max(abs(x), abs(y), abs(z)) }
}
