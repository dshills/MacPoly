import AppKit
import SwiftUI
import PolyCore

// MARK: - The document behind the key editors

extension DocumentEditorState: KeyEditHost {
    var timeline: TimelineViewState { keys.timeline }

    var keyScene: DocumentSnapshot { history.effectiveSnapshot }

    func beginKeyEdit(_ label: String) -> Bool {
        guard !hasActivePreview else {
            reportTransientError("Apply or cancel the active preview first.")
            return false
        }
        guard personMayEdit() else { return false }
        stopPlayback()
        if case .failure(let error) = history.beginPreview(label: label) {
            reportTransientError(error.localizedDescription)
            return false
        }
        statusBannerMessage = nil
        return true
    }

    /// The canvas draws first. `followKeys` brings the 3D view along afterwards.
    func previewKeys(_ command: DocumentCommand) -> Result<DocumentSnapshot, PolyCoreError> {
        history.updatePreview(command: command).map(\.snapshot)
    }

    func resetKeyEdit(_ label: String) {
        history.cancelPreview()
        _ = history.beginPreview(label: label)
    }

    func endKeyEdit() -> Bool {
        guard history.previewSession?.latestOutcome != nil else { cancelKeyEdit(); return false }
        let done = handleHistoryCommitResult(history.commitPreview(policy: .warn), retryCommand: nil)
        if !done { cancelKeyEdit() }
        return done
    }

    func cancelKeyEdit() {
        history.cancelPreview()
        reevaluateScene()
    }

    func commitKeys(_ command: DocumentCommand) -> Bool { commit(command) }
    func refuseKeyEdit(_ message: String) { reportTransientError(message) }

    func followKeys() { if keys.isDragging { reevaluateScene() } }

    // MARK: Rows

    /// Rows that belong to what is selected in the scene, or nil to show all.
    private var keyFilter: KeyFilter? {
        guard keys.showsOnlySelected else { return nil }
        if rig.isPosing(self) { return KeyFilter(bones: rig.bones) }
        var owners = Set(selection.selectedObjectIDs.map(\.rawValue))
        for id in selection.selectedObjectIDs {
            guard let mesh = snapshot.objects[id]?.kind.meshData else { continue }
            owners.formUnion(mesh.materialSlots.compactMap { $0?.rawValue })
            if let rig = mesh.skinBinding?.skeletonID { owners.insert(rig.rawValue) }
        }
        return KeyFilter(owners: owners)
    }

    /// Brings the key editors up to date with the document. During a drag they lead and the document follows.
    func syncKeys() {
        guard !keys.isDragging else { return }
        let stamp = KeyStamp(request: history.request, clip: TimelineSource.keys(self)?.clip.id, filter: keyFilter)
        guard stamp != keyStamp else { return }
        keyStamp = stamp
        keys.sync(keyScene, clipID: stamp.clip, filter: stamp.filter)
    }

    /// For the exact value sheet and the mixer, which work on one track of the clip.
    var selectedTrackID: TrackID? {
        get { keys.focusCurve?.id.trackID ?? keys.selection.first?.curve.trackID }
        set { syncKeys(); keys.choose(newValue.map { [.track($0)] } ?? [], toggles: false) }
    }
    var selectedKeyIDs: Set<KeyID> {
        get { Set(keys.selection.map(\.key)) }
        set { syncKeys(); keys.select(ids: newValue) }
    }

    // MARK: Clipboard

    static let keyboardType = NSPasteboard.PasteboardType("com.macpoly.keys")

    @discardableResult
    func copyKeys(to board: NSPasteboard = .general) -> Bool {
        guard let copied = keys.copy(host: self), let data = try? JSONEncoder().encode(copied) else { return false }
        board.clearContents()
        guard board.setData(data, forType: Self.keyboardType) else { return false }
        keys.copiedWith = Set(selection.selectedObjectIDs)
        return true
    }

    func cutKeys() { if copyKeys() { keys.delete(host: self) } }

    var hasCopiedKeys: Bool { NSPasteboard.general.availableType(from: [Self.keyboardType]) != nil }

    /// `sameChannels` pastes back where the keys came from, whatever is selected.
    func pasteKeys(sameChannels: Bool = false, from board: NSPasteboard = .general) {
        guard let data = board.data(forType: Self.keyboardType) else { return reportTransientError("Copy some keys first.") }
        guard let copied = try? JSONDecoder().decode(KeyClipboard.self, from: data) else {
            return reportTransientError("The copied keys cannot be read. Copy them again.")
        }
        guard let source = TimelineSource.keys(self) else { return reportTransientError("Start an animation before pasting keys.") }
        syncKeys()
        let target = sameChannels ? nil : keys.pasteTarget(copied, selected: Set(selection.selectedObjectIDs))
        let tick = source.clip.tick(atFrame: Int(source.playhead.rounded()))
        guard keys.paste(copied, at: tick, onto: target, host: self), statusBannerMessage == nil, let target else { return }
        let count = keys.selection.count
        statusBannerMessage = "Pasted \(count == 1 ? "1 key" : "\(count.formatted()) keys") onto “\(snapshot.objects[target]?.name ?? "the object")”."
    }
}

struct KeyStamp: Equatable {
    let request: HistoryRequest
    let clip: ClipID?
    let filter: KeyFilter?
}

// MARK: - The canvas

/// Pointer, keys and drawing of the Keys and Curves tabs. `KeyEditSession` decides what everything means.
final class KeyCanvasNSView: NSView, NSMenuItemValidation {
    private let editor: DocumentEditorState
    private var session: KeyEditSession { editor.keys }
    var colors = KeyCanvasColors() { didSet { needsDisplay = true } }

    init(editor: DocumentEditorState) {
        self.editor = editor
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityIdentifier("macpoly.timeline.canvas")
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .cursorUpdate, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var isOpaque: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { false }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        session.resize(size)
        needsDisplay = true
    }

    override func viewWillMove(toWindow window: NSWindow?) {
        super.viewWillMove(toWindow: window)
        if window == nil { session.abandon(host: editor) }
    }

    private var playhead: Double { TimelineSource.keys(editor)?.playhead ?? Double(editor.currentFrame) }

    override func draw(_ dirtyRect: NSRect) {
        guard let context = NSGraphicsContext.current?.cgContext else { return }
        if editor.timeline.tab == .curves {
            CurveGraphPainter(session: session, colors: colors, playhead: playhead).paint(context)
        } else {
            DopeSheetPainter(session: session, colors: colors, playhead: playhead).paint(context)
        }
    }

    // MARK: Pointer

    private func position(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    static func modifiers(_ event: NSEvent) -> PointerModifiers {
        var result = PointerModifiers()
        if event.modifierFlags.contains(.shift) { result.insert(.shift) }
        if event.modifierFlags.contains(.command) { result.insert(.command) }
        if event.modifierFlags.contains(.option) { result.insert(.option) }
        return result
    }

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        editor.syncKeys()
        session.pointerDown(position(event), Self.modifiers(event), host: editor)
        needsDisplay = true
    }

    override func mouseDragged(with event: NSEvent) {
        session.pointerMoved(position(event), Self.modifiers(event), host: editor)
        needsDisplay = true
        // The keys follow the pointer at once, also when the scene takes longer.
        displayIfNeeded()
        editor.followKeys()
    }

    override func mouseUp(with event: NSEvent) {
        session.pointerUp(host: editor)
        needsDisplay = true
    }

    override func mouseMoved(with event: NSEvent) { showCursor(position(event)) }
    override func cursorUpdate(with event: NSEvent) { showCursor(position(event)) }

    private func showCursor(_ p: CGPoint) {
        switch session.hit(p) {
        case .edge: NSCursor.resizeLeftRight.set()
        case .keys where p.x > session.labelWidth, .handle: NSCursor.pointingHand.set()
        default: NSCursor.arrow.set()
        }
    }

    override func otherMouseDown(with event: NSEvent) {}
    override func otherMouseUp(with event: NSEvent) {}
    override func otherMouseDragged(with event: NSEvent) { scroll(event.deltaX, event.deltaY, overNames: false) }

    private func scroll(_ dx: CGFloat, _ dy: CGFloat, overNames: Bool) {
        editor.timeline.pan(by: dx)
        if editor.timeline.tab == .curves, !overNames { session.panValues(by: dy) } else { session.scrollRows(by: -dy) }
        needsDisplay = true
    }

    override func scrollWheel(with event: NSEvent) {
        let p = position(event), rough: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
        if event.modifierFlags.contains(.command) {
            zoom(exp(Double(event.scrollingDeltaY * rough) * 0.01), at: p, values: event.modifierFlags.contains(.option))
        } else { scroll(event.scrollingDeltaX * rough, event.scrollingDeltaY * rough, overNames: p.x < session.labelWidth) }
    }

    override func magnify(with event: NSEvent) {
        zoom(1 + event.magnification, at: position(event), values: event.modifierFlags.contains(.option))
    }

    private func zoom(_ factor: Double, at p: CGPoint, values: Bool) {
        if values, editor.timeline.tab == .curves { session.zoomValues(by: factor, around: p.y) }
        else { editor.timeline.zoom(by: factor, around: max(0, p.x - session.labelWidth)) }
        needsDisplay = true
    }

    // MARK: Keys

    override func keyDown(with event: NSEvent) {
        let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
        let chars = (event.charactersIgnoringModifiers ?? "").lowercased()
        defer { needsDisplay = true }
        if event.keyCode == 53 {
            if !session.cancel(host: editor) { session.select([]) }
            return
        }
        // Nothing else may change the keys while they hang on the pointer.
        if session.isDragging { return }
        switch (mods, event.keyCode) {
        case ([], 51), ([], 117): return session.delete(host: editor)
        case ([], 123): return editor.stepFrame(by: -1)
        case ([], 124): return editor.stepFrame(by: 1)
        case (.option, 123): return session.nudge(by: -1, host: editor)
        case (.option, 124): return session.nudge(by: 1, host: editor)
        case ([], 48): window?.selectNextKeyView(self); return
        case (.shift, 48): window?.selectPreviousKeyView(self); return
        default: break
        }
        switch (mods, chars) {
        case ([], "f"): session.fitSelection()
        case (.shift, "f"): session.fitAll()
        case ([], "k"): editor.insertKeyframeForActiveSelection()
        case ([], " "): editor.togglePlayback()
        default: super.keyDown(with: event)
        }
    }

    // The Edit menu reaches these while the canvas has focus.
    @objc func copy(_ sender: Any?) { editor.copyKeys() }
    @objc func cut(_ sender: Any?) { editor.cutKeys(); needsDisplay = true }
    @objc func paste(_ sender: Any?) { editor.pasteKeys(); needsDisplay = true }
    @objc func pasteInPlace(_ sender: Any?) { editor.pasteKeys(sameChannels: true); needsDisplay = true }
    @objc func selectAllAction(_ sender: Any?) { session.selectAll(); needsDisplay = true }
    @objc func deleteSelectionAction(_ sender: Any?) { session.delete(host: editor); needsDisplay = true }
    @objc func duplicateObjectsAction(_ sender: Any?) { session.duplicate(host: editor); needsDisplay = true }
    @objc private func alignHandlesAction(_ sender: Any?) { session.alignHandles(host: editor); needsDisplay = true }
    @objc private func speedAction(_ sender: NSMenuItem) {
        switch sender.representedObject {
        case let mode as InterpolationMode: session.interpolate(mode, host: editor)
        case let ease as KeyEaseCurve: session.ease(ease, host: editor)
        default: break
        }
        needsDisplay = true
    }

    func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if session.isDragging { return false }
        switch item.action {
        case #selector(copy(_:)), #selector(cut(_:)), #selector(deleteSelectionAction(_:)), #selector(duplicateObjectsAction(_:)): return !session.selection.isEmpty
        case #selector(paste(_:)), #selector(pasteInPlace(_:)): return editor.hasCopiedKeys && session.clip != nil
        case #selector(alignHandlesAction(_:)): return session.canAlignHandles
        case #selector(speedAction(_:)): return !session.easedSegments.isEmpty
        default: return true
        }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        editor.syncKeys()
        if case .keys(let keys, _, _) = session.hit(position(event)), !keys.isSubset(of: session.selection) { session.select(keys) }
        needsDisplay = true
        let menu = NSMenu()
        func add(_ title: String, _ action: Selector, _ value: Any? = nil, to menu: NSMenu) {
            let item = NSMenuItem(title: title, action: action, keyEquivalent: "")
            item.target = self
            item.representedObject = value
            if let speed = value as? InterpolationMode { item.state = session.speed == (speed == .step ? .step : speed == .linear ? .linear : .smooth) ? .on : .off }
            if let ease = value as? KeyEaseCurve { item.state = session.speed == .eased(ease) ? .on : .off }
            menu.addItem(item)
        }
        add("Jump to the Next Key", #selector(speedAction(_:)), InterpolationMode.step, to: menu)
        add("Move at an Even Speed", #selector(speedAction(_:)), InterpolationMode.linear, to: menu)
        if !session.selectsOnlyRotation { add("Smooth, with Handles", #selector(speedAction(_:)), InterpolationMode.cubicHermite, to: menu) }
        let easing = NSMenu()
        for shape in KeyEaseCurve.Shape.allCases {
            if shape != .sine { easing.addItem(.separator()) }
            for direction in KeyEaseCurve.Direction.allCases {
                let ease = KeyEaseCurve(shape, direction)
                add(ease.displayName, #selector(speedAction(_:)), ease, to: easing)
            }
        }
        let item = NSMenuItem(title: "Easing", action: nil, keyEquivalent: "")
        item.submenu = easing
        menu.addItem(item)
        if session.canAlignHandles { add("Line Up Handles", #selector(alignHandlesAction(_:)), to: menu) }
        menu.addItem(.separator())
        add("Cut", #selector(cut(_:)), to: menu)
        add("Copy", #selector(copy(_:)), to: menu)
        add("Paste at the Playhead", #selector(paste(_:)), to: menu)
        add("Paste to the Same Channels", #selector(pasteInPlace(_:)), to: menu)
        add("Duplicate", #selector(duplicateObjectsAction(_:)), to: menu)
        menu.addItem(.separator())
        add("Delete", #selector(deleteSelectionAction(_:)), to: menu)
        return menu
    }

    // MARK: VoiceOver

    private enum PartID: Hashable {
        case row(KeyRow.ID), key(KeyRef)
        /// `handle` is 0 for the point itself, 1 for the left handle and 2 for the right one.
        case point(KeyRef, axis: Int, handle: Int)
    }
    private var parts = AccessibilityParts<PartID>()

    /// Where a row, a key or a point is drawn now. Nil when it is gone.
    private func place(_ id: PartID) -> CGRect? {
        let session = session
        func find(_ ref: KeyRef) -> (curve: Int, key: Int)? {
            guard let i = session.curves.firstIndex(where: { $0.id == ref.curve }), let k = session.curves[i].keys.firstIndex(where: { $0.id == ref.key }) else { return nil }
            return (i, k)
        }
        switch id {
        case .row(let row):
            guard let r = session.rows.firstIndex(where: { $0.id == row }) else { return nil }
            return CGRect(x: 0, y: session.rowTop(r), width: session.labelWidth, height: KeyEditSession.rowHeight)
        case .key(let ref):
            guard let (i, k) = find(ref), let r = session.rows.firstIndex(where: { !$0.isOwner && $0.curves.first == i }) else { return nil }
            return CGRect(x: session.x(session.curves[i].keys[k].tick) - 8, y: session.rowTop(r), width: 16, height: KeyEditSession.rowHeight)
        case .point(let ref, let axis, let handle):
            guard let (i, k) = find(ref) else { return nil }
            let plot = session.plot(i)
            guard axis < plot.axisCount,
                  let p = handle == 0 ? CGPoint(x: session.x(session.curves[i].keys[k].tick), y: session.y(plot.shown(k, axis))) : session.handlePlace(i, k, axis, incoming: handle == 1)
            else { return nil }
            return CGRect(x: p.x - 6, y: p.y - 6, width: 12, height: 12)
        }
    }

    override func accessibilityLabel() -> String? { editor.timeline.tab == .curves ? "Curves" : "Keys" }
    override func accessibilityValue() -> Any? {
        "Frame \(Int(playhead.rounded())), " + (session.selection.isEmpty ? "no keys selected" : "\(session.selection.count) keys selected")
    }
    override func accessibilityHelp() -> String? {
        "Drag keys to move them. Drag from an empty place to select a box. Exact Values lists every key with its numbers."
    }

    override func accessibilityChildren() -> [Any]? {
        var left = 400
        parts.start()
        func part(_ id: PartID, _ label: String, _ isSelected: Bool, _ press: @escaping () -> Void) {
            let part = parts.part(id, of: self, role: .button, label: label) { [weak self] in self?.place(id) }
            part.setAccessibilitySelected(isSelected)
            part.press = { [weak self] in press(); self?.needsDisplay = true }
        }
        let session = session, (low, high) = session.ticks(session.labelWidth, bounds.width)
        var owner = ""
        if let first = session.visibleRows.first {
            owner = session.rows[...first].last { $0.isOwner }?.title ?? ""
        }
        for r in session.visibleRows {
            let row = session.rows[r]
            if row.isOwner { owner = row.title }
            part(.row(row.id), row.isOwner ? row.title : "\(owner), \(row.title)", session.isChosen(row)) {
                session.choose(Set(row.curves.map { session.curves[$0].id }))
            }
            guard !row.isOwner, let i = row.curves.first, let clip = session.clip, editor.timeline.tab == .keys else { continue }
            let curve = session.curves[i]
            for k in KeyEditSession.range(curve.keys, low, high) {
                guard left > 0 else { break }
                left -= 1
                let key = curve.keys[k], ref = KeyRef(curve: curve.id, key: key.id)
                part(.key(ref),
                     "\(owner), \(row.title), frame \(KeyEditSession.number(clip.frame(atTick: key.tick))), \(key.interpolation.rawValue)",
                     session.selection.contains(ref)) { session.select([ref]) }
            }
        }
        if editor.timeline.tab == .curves, let clip = session.clip {
            for i in session.shownCurves {
                let curve = session.curves[i], plot = session.plot(i), name = "\(KeyEditSession.name(curve.owner, in: editor.snapshot)), \(curve.label)"
                for k in KeyEditSession.range(curve.keys, low, high) {
                    let ref = KeyRef(curve: curve.id, key: curve.keys[k].id), isSelected = session.selection.contains(ref)
                    let when = "frame \(KeyEditSession.number(clip.frame(atTick: curve.keys[k].tick)))"
                    for axis in 0..<plot.axisCount where session.showsAxis(axis, of: curve) {
                        guard left > 0 else { return parts.finish() }
                        left -= 1
                        let letter = plot.axisCount == 1 ? "" : " " + ["X", "Y", "Z"][axis]
                        func spot(_ p: CGPoint, _ handle: Int, _ label: String) {
                            if bounds.contains(p), p.x > session.labelWidth { part(.point(ref, axis: axis, handle: handle), label, isSelected) { session.select([ref]) } }
                        }
                        spot(CGPoint(x: session.x(curve.keys[k].tick), y: session.y(plot.shown(k, axis))), 0, "\(name)\(letter), \(when)")
                        guard isSelected, session.showsHandles else { continue }
                        for incoming in [true, false] {
                            if let end = session.handlePlace(i, k, axis, incoming: incoming) { spot(end, incoming ? 1 : 2, "\(name)\(letter), \(when), \(incoming ? "left" : "right") handle") }
                        }
                    }
                }
            }
        }
        return parts.finish()
    }
}

struct KeyCanvas: NSViewRepresentable {
    let editor: DocumentEditorState
    let colors: StudioColors

    func makeNSView(context: Context) -> KeyCanvasNSView { KeyCanvasNSView(editor: editor) }

    func updateNSView(_ view: KeyCanvasNSView, context: Context) {
        // Reading these here makes SwiftUI call again when they change.
        let keys = editor.keys
        _ = (editor.snapshot.revision, editor.selection, editor.currentFrame, editor.timeline.axis, editor.timeline.tab, editor.rig.bones, editor.rig.stage)
        _ = (keys.rows, keys.selection, keys.chosen, keys.axes, keys.isNormalized, keys.value, keys.scroll, keys.showsOnlySelected)
        editor.syncKeys()
        view.colors = KeyCanvasColors(back: NSColor(colors.sidebar), field: NSColor(colors.field), ink: colors.isLight ? .black : .white,
                                      accent: NSColor(colors.accent), isLight: colors.isLight)
    }
}
