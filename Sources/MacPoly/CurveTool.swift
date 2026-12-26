import AppKit
import PolyCore
import PolyEvaluation
import PolyMetal
import simd

/// Edits the points of a curve object in Edit mode. The rules live in PolyCore.
/// This type keeps the selection, shows changes through the document's preview and stores one undo step for each.
@MainActor @Observable
final class CurveTool: PointTool {
    /// Radius, tilt and taper follow the pointer or typed numbers.
    enum Adjustment: Equatable { case radius, tilt, taper(isEnd: Bool) }

    private struct Chosen { let object: ObjectID; let count: Int; let items: CurveSelection }
    private struct Live { let source: CurveSource; let selection: CurveSelection; let isReduced: Bool; let label: String }
    private struct Adjust {
        let kind: Adjustment
        let isHeld: Bool
        let base: CurveSource
        let selection: CurveSelection
        let ring: CurveRing?
        let grip: CurveTaperGrip?
        let start: SIMD2<Double>
        var last: SIMD2<Double>
        var turned = 0.0
        var text = ""
        var problem: String?
    }

    let draw = CurveDrawTool()
    let pieces = PieceDrawTool()
    /// A curve or a finished thing is being drawn, so the canvas belongs to the pointer.
    var isDrawing: Bool { draw.isActive || pieces.isActive }
    /// Shows the handles of every point. Otherwise only chosen points show theirs.
    var showsAllHandles = false
    /// What a radius, tilt or taper change stands at, for the canvas.
    private(set) var readout: String?
    private var chosen: Chosen?
    private var live: Live?
    @ObservationIgnored private var detail = CurvePreviewDetail()
    private var adjust: Adjust?
    @ObservationIgnored private var isExtruding = false
    @ObservationIgnored private var pressed: CurveSelection.Item?

    let pointsName = "Curve Points"

    // MARK: - What is edited

    /// The active object when it is a curve, in any mode.
    func objectID(in editor: DocumentEditorState) -> ObjectID? {
        guard let id = editor.selection.activeObjectID, editor.snapshot.curveSource(for: id) != nil else { return nil }
        return id
    }

    /// The curve as it looks now, in full detail also during a drag.
    func source(in editor: DocumentEditorState) -> CurveSource? {
        live?.source ?? objectID(in: editor).flatMap { editor.snapshot.curveSource(for: $0) }
    }

    /// True while Edit mode shows the points of a curve.
    func owns(_ editor: DocumentEditorState) -> Bool {
        editor.selection.mode == .edit && editor.workspace != .render && objectID(in: editor) != nil
    }

    /// Undo can bring back another number of points. Old indices mean nothing then.
    func selection(in editor: DocumentEditorState) -> CurveSelection {
        if let live { return live.selection }
        guard let chosen, let id = objectID(in: editor), chosen.object == id, let curve = editor.snapshot.curveSource(for: id),
              curve.points.count == chosen.count else { return CurveSelection() }
        if curve.basis == .bezier || chosen.items.items.allSatisfy({ $0.part == .point }) { return chosen.items }
        return CurveSelection(items: chosen.items.items.filter { $0.part == .point }, active: chosen.items.active)
    }

    /// The active point, for exact fields.
    func activePoint(in editor: DocumentEditorState) -> CurvePoint? {
        guard owns(editor), let curve = source(in: editor) else { return nil }
        let selection = selection(in: editor)
        guard let i = selection.active ?? selection.touched.first, curve.points.indices.contains(i) else { return nil }
        return curve.points[i]
    }

    func hasSelection(_ editor: DocumentEditorState) -> Bool { owns(editor) && !selection(in: editor).isEmpty }

    func select(_ items: CurveSelection, editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let id = objectID(in: editor), let curve = editor.snapshot.curveSource(for: id) else { return }
        var items = items
        items.items = items.items.filter { curve.position(of: $0) != nil }
        let touched = items.touched
        if items.active.map(touched.contains) != true { items.active = touched.last }
        chosen = Chosen(object: id, count: curve.points.count, items: items)
        editor.onRequestViewportRedraw?()
    }

    func selectAll(_ editor: DocumentEditorState) { if let curve = source(in: editor) { select(.all(of: curve), editor: editor) } }
    func clear(_ editor: DocumentEditorState) { select(CurveSelection(), editor: editor) }
    func invert(_ editor: DocumentEditorState) {
        guard let curve = source(in: editor) else { return }
        select(CurveSelection(points: Set(curve.points.indices).subtracting(selection(in: editor).points)), editor: editor)
    }

    private func world(_ editor: DocumentEditorState) -> simd_double4x4 {
        guard let id = objectID(in: editor) else { return matrix_identity_double4x4 }
        return editor.currentPacket?.worldMatrices[id] ?? editor.snapshot.worldMatrix(objectID: id)
    }

    func chosenPlaces(_ editor: DocumentEditorState) -> (all: [SIMD3<Double>], active: SIMD3<Double>?) {
        guard let curve = source(in: editor) else { return ([], nil) }
        let world = world(editor), selection = selection(in: editor)
        // A chosen point carries its handles, so they do not count again.
        let points = Set(selection.points)
        let items = selection.items.filter { $0.part == .point || !points.contains($0.index) }
        let active = selection.active.flatMap { i in points.contains(i) ? curve.points[i].position : items.first { $0.index == i }.flatMap(curve.position) }
        return (items.compactMap(curve.position).map(world.transformPoint), active.map(world.transformPoint))
    }

    // MARK: - Commands

    static let commands: Set<String> = ["curve.draw", "curve.drawPiece", "curve.extrude", "curve.insert", "curve.delete", "curve.split", "curve.join",
                                        "curve.toggleClosed", "curve.reverse", "curve.radius", "curve.tilt", "curve.handles.free",
                                        "curve.handles.aligned", "curve.handles.smooth", "curve.handles.straight"]

    func run(_ command: String, editor: DocumentEditorState) {
        switch command {
        case "curve.drawPiece": pieces.isActive ? pieces.stop(editor: editor) : pieces.start(editor: editor)
        case "curve.draw": draw.isActive ? draw.stop(editor: editor) : startDrawing(editor: editor)
        case "curve.extrude": extrude(editor: editor)
        case "curve.insert": insertPoint(editor: editor)
        case "curve.delete": deletePoints(editor: editor)
        case "curve.split": split(editor: editor)
        case "curve.join": join(editor: editor)
        case "curve.toggleClosed": toggleClosed(editor: editor)
        case "curve.reverse": reverse(editor: editor)
        case "curve.radius": adjust(.radius, from: nil, editor: editor)
        case "curve.tilt": adjust(.tilt, from: nil, editor: editor)
        default: if let kind = command.split(separator: ".").last.flatMap({ CurveHandle(rawValue: String($0)) }) { setHandles(kind, editor: editor) }
        }
    }

    /// Mesh commands would act on the tube, which the next edit makes anew. True when the command must stop here.
    func refusesMeshTools(_ editor: DocumentEditorState) -> Bool {
        guard owns(editor) else { return false }
        editor.reportTransientError("This works on meshes. A curve has points and handles. Leave Edit mode and convert the curve to a mesh to use it.")
        return true
    }

    /// Continues the end that is chosen alone, or starts a new curve.
    func startDrawing(editor: DocumentEditorState) {
        pieces.stop(editor: editor)
        draw.start(curve: self, editor: editor)
    }

    func stopDrawing(editor: DocumentEditorState) {
        draw.stop(editor: editor)
        pieces.stop(editor: editor)
    }

    /// Stores one change of the curve as one undo step. False when nothing changed.
    @discardableResult
    func edit(_ label: String, editor: DocumentEditorState,
              _ change: (CurveSource, CurveSelection) throws -> (CurveSource, CurveSelection)) -> Bool {
        guard !editor.hasActivePreview else { editor.reportTransientError("Apply or cancel the active preview first."); return false }
        guard let id = objectID(in: editor), let curve = editor.snapshot.curveSource(for: id) else {
            editor.reportTransientError("Select a curve object first.")
            return false
        }
        do {
            // Outside Edit mode no points are chosen, and a change is for all of them.
            let (next, items) = try change(curve, owns(editor) ? selection(in: editor) : .all(of: curve))
            guard next != curve else { return false }
            guard editor.commit(.batch(commands: [.reviseGeometry(objectID: id, source: .curve(next))], label: label)) else { return false }
            chosen = Chosen(object: id, count: next.points.count, items: items)
            editor.onRequestViewportRedraw?()
            return true
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    private func apply(_ edit: CurveEdit, _ label: String, _ editor: DocumentEditorState) {
        self.edit(label, editor: editor) { try $0.applying(edit, to: $1) }
    }

    /// Settings of the whole curve: profile, taper, trim, resolution and the rest.
    @discardableResult
    func revise(_ label: String, editor: DocumentEditorState, _ change: (inout CurveSource) throws -> Void) -> Bool {
        edit(label, editor: editor) { curve, items in
            var next = curve
            try change(&next)
            return (next, items)
        }
    }

    func setHandles(_ kind: CurveHandle, editor: DocumentEditorState) { apply(.handles(kind), "Set Handles to \(kind.rawValue.capitalized)", editor) }
    func deletePoints(editor: DocumentEditorState) { apply(.delete, "Delete Curve Points", editor) }
    func reverse(editor: DocumentEditorState) { apply(.reverse, "Reverse Curve", editor) }
    func toggleClosed(editor: DocumentEditorState) {
        let closes = source(in: editor)?.cyclic == false
        apply(.close(closes), closes ? "Close Curve" : "Open Curve", editor)
    }

    private func setPoints(_ label: String, editor: DocumentEditorState, _ change: (inout CurvePoint) -> Void) {
        edit(label, editor: editor) { curve, items in
            guard !items.isEmpty else { throw PolyCoreError.invalidOperation("Select curve points first.") }
            var next = curve
            for i in items.touched { change(&next.points[i]) }
            return (next, items)
        }
    }

    /// Exact values for every chosen point.
    func setRadius(_ value: Double, editor: DocumentEditorState) { setPoints("Set Point Radius", editor: editor) { $0.radius = value } }
    func setTilt(degrees: Double, editor: DocumentEditorState) { setPoints("Set Point Tilt", editor: editor) { $0.tilt = degrees * .pi / 180 } }

    func insertPoint(editor: DocumentEditorState) {
        edit("Insert Curve Point", editor: editor) { curve, items in
            guard let segment = curve.segment(for: items) else {
                throw PolyCoreError.invalidOperation("Select a point first, or double-click the curve where the new point should go.")
            }
            return try curve.applying(.insert(segment: segment, at: 0.5), to: items)
        }
    }

    /// The new end follows the pointer like a move.
    func extrude(editor: DocumentEditorState) {
        guard owns(editor), !editor.hasActivePreview, let curve = source(in: editor) else { return }
        do {
            // Find out now, not at the end of the drag, that these points cannot be extruded.
            _ = try curve.applying(.extrude([1, 0, 0]), to: selection(in: editor))
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return
        }
        isExtruding = true
        editor.beginModalTransform(.move)
        if editor.modalSession == nil { isExtruding = false }
    }

    func split(editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let id = objectID(in: editor) else { return }
        let points = selection(in: editor).touched
        guard owns(editor), points.count == 1 else { editor.reportTransientError("Select the one point to split at."); return }
        do {
            let before = editor.selection
            let (command, created) = try editor.snapshot.splitCurve(id, at: points[0])
            guard editor.commit(command) else { return }
            // The new object took the selection. Go on with the first part.
            if editor.selection != before { editor.updateSelection { $0 = before } }
            chosen = nil
            if let name = created.flatMap({ editor.snapshot.objects[$0]?.name }) { editor.statusBannerMessage = "The second part is now “\(name)”." }
        } catch { editor.reportTransientError(error.localizedDescription) }
    }

    /// Two ends of this curve close it. In Object mode, two chosen curves are joined where they are closest.
    func join(editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let id = objectID(in: editor), let curve = source(in: editor) else {
            editor.reportTransientError("Select a curve object first.")
            return
        }
        if owns(editor) {
            guard !curve.cyclic, selection(in: editor).touched == [0, curve.points.count - 1] else {
                editor.reportTransientError("Select both ends of this curve. To join two curves, leave Edit mode and select both objects.")
                return
            }
            return apply(.close(true), "Close Curve", editor)
        }
        let others = editor.selection.selectedObjectIDs.filter { $0 != id }
        guard others.count == 1, let ends = editor.snapshot.nearestCurveEnds(id, others[0]) else {
            editor.reportTransientError("Select exactly two curve objects to join.")
            return
        }
        join(end: ends.end, to: others[0], otherEnd: ends.otherEnd, editor: editor)
    }

    /// True stands for the last point of a curve.
    func join(end: Bool, to other: ObjectID, otherEnd: Bool, editor: DocumentEditorState) {
        guard !editor.hasActivePreview, let id = objectID(in: editor) else { return }
        do { if editor.commit(try editor.snapshot.joinCurves(id, end: end, to: other, otherEnd: otherEnd)) { chosen = nil } }
        catch { editor.reportTransientError(error.localizedDescription) }
    }

    // MARK: - Live changes

    private func base(_ editor: DocumentEditorState) throws -> (ObjectID, CurveSource) {
        guard let id = editor.selection.activeObjectID, let curve = editor.committedSnapshot.curveSource(for: id) else {
            throw PolyCoreError.invalidOperation("The curve no longer exists.")
        }
        return (id, curve)
    }

    private func show(_ next: CurveSource, _ items: CurveSelection, label: String, editor: DocumentEditorState) throws -> String? {
        let (id, start) = try base(editor)
        if next == start {
            // Coming back to where the drag began must leave nothing behind, not the step before.
            editor.history.cancelPreview()
            _ = editor.history.beginPreview(label: label)
            live = Live(source: next, selection: items, isReduced: false, label: label)
            return nil
        }
        let shown = detail.shown(next)
        live = Live(source: next, selection: items, isReduced: shown != next, label: label)
        let command = DocumentCommand.batch(commands: [.reviseGeometry(objectID: id, source: .curve(shown))], label: label)
        switch detail.measuring(shown, { editor.history.updatePreview(command: command) }) {
        case .success(let outcome): return outcome.diagnostics.first?.message
        case .failure(let error): throw error
        }
    }

    func preview(_ request: MeshEditTransform, editor: DocumentEditorState) throws -> String? {
        pressed = nil
        let (id, start) = try base(editor)
        let items = chosen.map { $0.object == id && $0.count == start.points.count ? $0.items : CurveSelection() } ?? CurveSelection()
        let world = world(editor)
        if isExtruding {
            let made = try start.extruded(by: request, world: world, items) ?? (start, items)
            return try show(made.0, made.1, label: "Extrude Curve", editor: editor)
        }
        let made = try start.applying(.transform(request, world: world), to: items)
        let verb = switch request.motion { case .move: "Move"; case .rotate: "Rotate"; case .scale: "Scale" }
        return try show(made.0, made.1, label: "\(verb) Curve Points", editor: editor)
    }

    func settle(_ editor: DocumentEditorState) throws {
        guard let live else { return }
        let (id, _) = try base(editor)
        if live.isReduced {
            _ = try editor.history.updatePreview(command: .batch(commands: [.reviseGeometry(objectID: id, source: .curve(live.source))], label: live.label)).get()
        }
        chosen = Chosen(object: id, count: live.source.points.count, items: live.selection)
    }

    func previewEnded() {
        if live != nil { live = nil }
        detail = CurvePreviewDetail()
        if adjust != nil { adjust = nil }
        if readout != nil { readout = nil }
        isExtruding = false
    }

    // MARK: - Radius, tilt and taper

    var isAdjusting: Bool { adjust != nil }
    var adjustment: Adjustment? { adjust?.kind }

    /// Follows the pointer without a button, like G, until a click or Return.
    func adjust(_ kind: Adjustment, from pointer: NSPoint?, editor: DocumentEditorState) {
        guard owns(editor) else { return }
        guard hasSelection(editor) else { editor.reportTransientError("Select curve points first."); return }
        guard let lens = editor.canvasLens, let ring = ring(editor, lens) else {
            editor.reportTransientError("The active point is outside the view. Press F to frame it.")
            return
        }
        begin(kind, at: pointer.map(place) ?? ring.center + SIMD2(60, 0), isHeld: false, ring: ring, grip: nil, editor: editor)
    }

    private func place(_ p: NSPoint) -> SIMD2<Double> { SIMD2(Double(p.x), Double(p.y)) }

    private func ring(_ editor: DocumentEditorState, _ lens: CanvasLens) -> CurveRing? {
        guard let curve = source(in: editor) else { return nil }
        let items = selection(in: editor)
        return (items.active ?? items.touched.first).flatMap { CurveRing(curve, at: $0, world: world(editor), lens: lens) }
    }

    private func begin(_ kind: Adjustment, at start: SIMD2<Double>, isHeld: Bool, ring: CurveRing?, grip: CurveTaperGrip?, editor: DocumentEditorState) {
        guard !editor.hasActivePreview, editor.isMetalAvailable, let (id, curve) = try? base(editor) else { return }
        guard !editor.snapshot.effectiveLocked(objectID: id) else { editor.reportTransientError("Unlock the curve before editing it."); return }
        let items = selection(in: editor)
        guard editor.personMayEdit(), case .success = editor.history.beginPreview(label: "Edit Curve") else { return }
        adjust = Adjust(kind: kind, isHeld: isHeld, base: curve, selection: items, ring: ring, grip: grip, start: start, last: start)
        editor.onRequestViewportRedraw?()
    }

    private func follow(_ p: SIMD2<Double>, editor: DocumentEditorState) {
        guard var now = adjust else { return }
        if let ring = now.ring { now.turned += ring.turn(from: now.last, to: p) }
        now.last = p
        adjust = now
        guard now.text.isEmpty else { return }
        switch now.kind {
        case .radius:
            guard let ring = now.ring else { return }
            show(CurveGrip.factor(from: simd_distance(now.start, ring.center), to: simd_distance(p, ring.center)), editor)
        case .tilt: show(now.turned, editor)
        case .taper:
            guard let grip = now.grip else { return }
            show(CurveGrip.factor(from: grip.reach(now.start), to: grip.reach(p)), editor)
        }
    }

    /// `value` is a factor, or an angle in radians for tilt.
    private func show(_ value: Double, _ editor: DocumentEditorState) {
        guard let now = adjust else { return }
        do {
            var next = now.base
            let label: String
            switch now.kind {
            case .radius:
                next = try next.applying(.radius(factor: value), to: now.selection).0
                label = "Change Point Radius"
                readout = "Radius ×\(value.formatted(.number.precision(.fractionLength(2))))"
            case .tilt:
                next = try next.applying(.tilt(radians: value), to: now.selection).0
                label = "Tilt Curve Points"
                readout = "Tilt \((value * 180 / .pi).formatted(.number.precision(.fractionLength(1))))°"
            case .taper(let isEnd):
                let taper = (isEnd ? next.taperEnd : next.taperStart) * value
                if isEnd { next.taperEnd = taper } else { next.taperStart = taper }
                label = isEnd ? "Change End Taper" : "Change Start Taper"
                readout = "\(isEnd ? "End" : "Start") taper \(taper.formatted(.number.precision(.fractionLength(2))))"
            }
            editor.statusBannerMessage = try show(next, now.selection, label: label, editor: editor)
            adjust?.problem = nil
        } catch {
            adjust?.problem = error.localizedDescription
            editor.statusBannerMessage = error.localizedDescription
        }
        editor.reevaluateScene()
    }

    /// Digits replace the pointer. True when the key was used.
    func type(_ characters: String, keyCode: UInt16, editor: DocumentEditorState) -> Bool {
        guard let now = adjust, !now.isHeld else { return false }
        var text = now.text
        if keyCode == 51 { text = String(text.dropLast()) }
        else if let c = characters.first, "0123456789.-".contains(c) { text.append(c) }
        else { return false }
        adjust?.text = text
        if text.isEmpty { follow(now.last, editor: editor) }
        else if let value = Double(text), value.isFinite { show(now.kind == .tilt ? value * .pi / 180 : value, editor) }
        else {
            adjust?.problem = "Enter a complete number or resume dragging."
            editor.statusBannerMessage = adjust?.problem
        }
        return true
    }

    @discardableResult
    func finishAdjusting(editor: DocumentEditorState) -> Bool {
        guard let now = adjust else { return false }
        var problem = now.problem
        if problem == nil { do { try settle(editor) } catch { problem = error.localizedDescription } }
        if let problem {
            // A held grip has nowhere to go back to. Typed numbers can still be corrected.
            if now.isHeld { editor.cancelModalSession() }
            editor.reportTransientError(problem)
            return false
        }
        previewEnded()
        let result = editor.history.commitPreview(policy: .warn)
        switch result {
        case .committed, .requiresConfirmation: return editor.handleHistoryCommitResult(result, retryCommand: nil)
        case .failed:
            // A click without a drag changes nothing.
            editor.cancelModalSession()
            editor.reevaluateScene()
            return false
        }
    }

    // MARK: - Pointer

    /// True while a button holds the ring, a taper grip or the drawing.
    var isHolding: Bool { adjust?.isHeld == true || draw.isHolding || pieces.isHolding }

    private func picker(_ view: QuadDrawTool.Lens?, _ editor: DocumentEditorState) -> CurvePicker? {
        guard let view, let curve = source(in: editor) else { return nil }
        return CurvePicker(source: curve, world: world(editor), viewProjection: view.viewProjection, viewport: view.size,
                           handles: showsAllHandles ? nil : Set(selection(in: editor).touched))
    }

    func hover(_ p: NSPoint, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) -> Bool {
        if pieces.owns(editor) { return true }
        if draw.owns(editor) { draw.hover(p, view: view, surface: surface, editor: editor); return true }
        guard let adjust, !adjust.isHeld else { return false }
        follow(place(p), editor: editor)
        return true
    }

    /// Drawing and the small grips come before the gizmo.
    func pressGrip(_ p: NSPoint, pressure: Double, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) -> Bool {
        if pieces.owns(editor) { pieces.press(p, view: view, editor: editor); return true }
        if draw.owns(editor) { draw.press(p, pressure: pressure, view: view, surface: surface, editor: editor); return true }
        if adjust != nil { finishAdjusting(editor: editor); return true }
        guard owns(editor), !editor.hasActivePreview, let lens = view?.canvas, let curve = source(in: editor) else { return false }
        if let ring = ring(editor, lens), ring.part(at: place(p)) == .tilt {
            begin(.tilt, at: place(p), isHeld: true, ring: ring, grip: nil, editor: editor)
            return true
        }
        if let grip = CurveTaperGrip.all(curve, world: world(editor), lens: lens).first(where: { $0.contains(place(p)) }) {
            begin(.taper(isEnd: grip.isEnd), at: place(p), isHeld: true, ring: nil, grip: grip, editor: editor)
            return true
        }
        return false
    }

    /// Points, handles and the edge of the ring, after the gizmo.
    func press(_ p: NSPoint, toggle: Bool, clicks: Int, view: QuadDrawTool.Lens?, editor: DocumentEditorState) -> PointPress? {
        pressed = nil
        guard let picker = picker(view, editor), let curve = source(in: editor) else { return nil }
        var items = selection(in: editor)
        if let item = picker.item(at: place(p)) {
            if toggle {
                if items.items.remove(item) == nil { items.items.insert(item); items.active = item.index }
                select(items, editor: editor)
                return .handled
            }
            if items.items.contains(item) {
                pressed = item
                items.active = item.index
            } else { items = CurveSelection(items: [item], active: item.index) }
            select(items, editor: editor)
            return curve.position(of: item).map { .grab(world(editor).transformPoint($0)) } ?? .handled
        }
        if let lens = view?.canvas, let ring = ring(editor, lens), ring.part(at: place(p)) == .radius {
            begin(.radius, at: place(p), isHeld: true, ring: ring, grip: nil, editor: editor)
            return .handled
        }
        if clicks == 2, let (segment, at) = picker.segment(at: place(p)) {
            edit("Insert Curve Point", editor: editor) { try $0.applying(.insert(segment: segment, at: at), to: $1) }
            return .handled
        }
        return nil
    }

    func clicked(_ editor: DocumentEditorState) {
        guard let item = pressed else { return }
        pressed = nil
        select(CurveSelection(items: [item], active: item.index), editor: editor)
    }

    func drag(_ p: NSPoint, pressure: Double, view: QuadDrawTool.Lens?, surface: () -> CurveDrawing.Hit?, editor: DocumentEditorState) {
        if pieces.isHolding { pieces.drag(p, view: view, editor: editor) }
        else if draw.isHolding { draw.drag(p, pressure: pressure, view: view, surface: surface, editor: editor) }
        else { follow(place(p), editor: editor) }
    }

    func release(_ p: NSPoint, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        if pieces.isHolding { pieces.release(p, view: view, editor: editor) }
        else if draw.isHolding { draw.release(p, view: view, editor: editor) } else { finishAdjusting(editor: editor) }
    }

    func select(in areas: [ScreenRegion], _ way: SelectionCombine, view: QuadDrawTool.Lens?, editor: DocumentEditorState) {
        guard let picker = picker(view, editor) else { return }
        var found = picker.items { p in areas.contains { $0.contains(p) } }
        if way == .subtract {
            var left = selection(in: editor)
            left.items.subtract(found.items)
            select(left, editor: editor)
            return
        }
        // A box around a point is about the point. Its handles come along anyway.
        let points = Set(found.points)
        found.items = found.items.filter { $0.part == .point || !points.contains($0.index) }
        if way == .add { found.items.formUnion(selection(in: editor).items) }
        select(found, editor: editor)
    }

    /// Keys while points or a drawing own the canvas. Everything else stays with the canvas.
    func key(_ code: UInt16, _ characters: String, _ flags: NSEvent.ModifierFlags, pointer: NSPoint?, editor: DocumentEditorState) -> Bool {
        if pieces.isActive, flags.isEmpty, pieces.key(code, editor: editor) { return true }
        if draw.isActive, flags.isEmpty, draw.key(code, editor: editor) { return true }
        guard owns(editor), !editor.hasActivePreview else { return false }
        switch (characters, flags) {
        case ("e", []): extrude(editor: editor)
        case ("s", .option): adjust(.radius, from: pointer, editor: editor)
        case ("t", .control): adjust(.tilt, from: pointer, editor: editor)
        case ("1", []), ("2", []), ("3", []): break // Curves have one kind of point.
        default: return false
        }
        return true
    }

    func leave(editor: DocumentEditorState) { draw.leave(editor: editor) }

    // MARK: - Drawing

    func summary(in editor: DocumentEditorState) -> String {
        let count = selection(in: editor).touched.count
        return "\(editor.activeObject?.name ?? "Curve"): \(count) curve \(count == 1 ? "point" : "points") selected"
    }

    func overlay(editor: DocumentEditorState) -> SketchOverlayState? {
        guard let lens = editor.canvasLens else { return nil }
        if draw.isActive { return draw.overlay(lens: lens, editor: editor) }
        guard owns(editor), let curve = source(in: editor) else { return nil }
        let items = selection(in: editor), world = world(editor)
        let isMoving = editor.activeGizmoDrag != nil || editor.modalSession != nil
        return SketchOverlayState(curve: curve, selection: items, world: world, lens: lens, allHandles: showsAllHandles,
                                  ring: isMoving || items.isEmpty ? nil : ring(editor, lens),
                                  grips: isMoving ? [] : CurveTaperGrip.all(curve, world: world, lens: lens))
    }
}
