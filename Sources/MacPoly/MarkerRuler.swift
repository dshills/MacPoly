import AppKit
import PolyCore
import SwiftUI

/// The markers of a clip, in a lane below the frame numbers. A marker with a camera switches the shot to it.
struct MarkerRuler: View {
    @Environment(\.studioColors) private var colors
    let editor: DocumentEditorState
    let source: TimelineSource

    var body: some View {
        HStack(spacing: 0) {
            MarkerLane(editor: editor, source: source, colors: colors)
            Button { MarkerEdit.add(at: Int(source.playhead.rounded()), clip: source.clip, editor: editor) } label: {
                Label("Marker", systemImage: "plus").font(.system(size: 10.5, weight: .semibold))
                    .padding(.horizontal, 8).frame(maxHeight: .infinity).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(.secondary)
            .help("Add a marker at the playhead")
            .accessibilityLabel("Add Marker")
            .accessibilityIdentifier("macpoly.markers.add")
        }
        .frame(height: MarkerLaneNSView.height)
        .background(colors.field.opacity(0.6))
    }
}

@MainActor
enum MarkerEdit {
    @discardableResult
    static func set(_ markers: [ActionMarker], clip: AnimationClip, editor: DocumentEditorState) -> Bool {
        if let refusal = editor.snapshot.markerEditRefusal { editor.reportTransientError(refusal); return false }
        do {
            _ = try editor.snapshot.settingMarkers(markers, clipID: clip.id)
            return editor.commit(.setMarkers(clipID: clip.id, markers: markers))
        } catch {
            editor.reportTransientError(error.localizedDescription)
            return false
        }
    }

    @discardableResult
    static func add(at frame: Int, clip: AnimationClip, editor: DocumentEditorState) -> UUID? {
        let markers = clip.action?.markers ?? [], tick = clip.tick(atFrame: frame)
        if let there = markers.first(where: { $0.tick == tick }) { return there.id }
        var number = markers.count + 1
        while markers.contains(where: { $0.name == "Marker \(number)" }) { number += 1 }
        let marker = ActionMarker(name: "Marker \(number)", tick: tick)
        return set(markers + [marker], clip: clip, editor: editor) ? marker.id : nil
    }

    static func change(_ id: UUID, clip: AnimationClip, editor: DocumentEditorState, _ body: (inout ActionMarker) -> Void) {
        var markers = clip.action?.markers ?? []
        guard let index = markers.firstIndex(where: { $0.id == id }) else { return }
        body(&markers[index])
        if markers != clip.action?.markers { set(markers, clip: clip, editor: editor) }
    }

    static func delete(_ id: UUID, clip: AnimationClip, editor: DocumentEditorState) {
        set((clip.action?.markers ?? []).filter { $0.id != id }, clip: clip, editor: editor)
    }
}

final class MarkerLaneNSView: NSView, NSPopoverDelegate {
    static let height: CGFloat = 24
    private let editor: DocumentEditorState
    var source: TimelineSource
    var colors = StudioColors(0, 0, 0, 0)
    private(set) var selected: UUID?
    private var press: (from: CGPoint, id: UUID, start: [ActionMarker], moved: Bool)?
    private(set) var popover: NSPopover?
    /// The marker the popover belongs to.
    private var edited: UUID?
    private var parts = AccessibilityParts<UUID>()

    init(editor: DocumentEditorState, source: TimelineSource) {
        self.editor = editor
        self.source = source
        super.init(frame: .zero)
        setAccessibilityElement(true)
        setAccessibilityRole(.layoutArea)
        setAccessibilityLabel("Markers")
        setAccessibilityHelp("Double-click to add a marker or to change one. Drag a marker to move it.")
        setAccessibilityIdentifier("macpoly.markers.lane")
    }
    required init?(coder: NSCoder) { nil }

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }
    private var clip: AnimationClip { editor.snapshot.clips[source.clip.id] ?? source.clip }
    private var axis: TimelineAxis { editor.timeline.axis }
    private var markers: [ActionMarker] { (clip.action?.markers ?? []).sorted { $0.tick < $1.tick } }
    private func position(_ event: NSEvent) -> CGPoint { convert(event.locationInWindow, from: nil) }

    private func name(_ marker: ActionMarker) -> String {
        guard let camera = marker.camera.flatMap({ editor.snapshot.objects[$0]?.name }) else { return marker.name }
        return marker.name.isEmpty ? camera : "\(marker.name) · \(camera)"
    }

    private func font(_ marker: ActionMarker) -> NSFont { .systemFont(ofSize: 10.5, weight: marker.camera == nil ? .medium : .semibold) }

    /// Each flag starts at its frame and gets shorter when the next one is close.
    private func flags() -> [(marker: ActionMarker, rect: CGRect)] {
        let all = markers
        return all.enumerated().map { index, marker in
            let x = axis.x(marker.tick, clip)
            let wanted = min(170, (name(marker) as NSString).size(withAttributes: [.font: font(marker)]).width + (marker.camera == nil ? 14 : 30))
            let room = index + 1 < all.count ? axis.x(all[index + 1].tick, clip) - x - 2 : .greatestFiniteMagnitude
            return (marker, CGRect(x: x, y: 2, width: max(9, min(wanted, room)), height: 16))
        }
    }

    func rect(of id: UUID) -> CGRect? { flags().first { $0.marker.id == id }?.rect }
    private func hit(_ p: CGPoint) -> UUID? { flags().last { $0.rect.insetBy(dx: -3, dy: -4).contains(p) }?.marker.id }

    func refresh() {
        // The popover stays with its marker when the frame changes in it, or the timeline moves.
        if let popover, popover.isShown, let edited {
            if let place = anchor(edited) { if popover.positioningRect != place { popover.positioningRect = place } } else { popover.close() }
        }
        parts.start()
        for flag in flags() {
            let element = parts.part(flag.marker.id, of: self, role: .staticText, label: "Marker \(name(flag.marker)), frame \(clip.nearestFrame(atTick: flag.marker.tick))")
            element.setAccessibilityFrameInParentSpace(CGRect(x: flag.rect.minX, y: bounds.height - flag.rect.maxY, width: flag.rect.width, height: flag.rect.height))
        }
        setAccessibilityChildren(parts.finish())
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        let accent = NSColor(colors.accent), ink = NSColor.labelColor, all = flags()
        if all.isEmpty {
            // Clear of the playhead at the first frame, which would cross out the first letter.
            let first = axis.x(frame: Double(clip.startFrame)), x = (0...60).contains(first) ? max(14, first + 8) : 14
            NSAttributedString(string: "Double-click to add a marker. Markers name moments and can switch cameras.", attributes: [
                .font: NSFont.systemFont(ofSize: 10.5), .foregroundColor: NSColor.tertiaryLabelColor]).draw(at: CGPoint(x: x, y: 5))
        }
        // A band under the flags shows how long each camera stays on.
        let cuts = editor.snapshot.cameraCuts(clipID: clip.id)
        for (index, cut) in cuts.enumerated() {
            let from = axis.x(cut.tick, clip), to = index + 1 < cuts.count ? axis.x(cuts[index + 1].tick, clip) : axis.x(max(clip.endTick, cut.tick), clip)
            accent.withAlphaComponent(index % 2 == 0 ? 0.75 : 0.4).setFill()
            CGRect(x: from, y: bounds.height - 4, width: max(2, to - from), height: 3).fill()
        }
        accent.withAlphaComponent(0.8).setFill()
        CGRect(x: axis.x(frame: source.playhead) - 0.75, y: 0, width: 1.5, height: bounds.height).fill()
        for (marker, rect) in all {
            let camera = marker.camera != nil, chosen = marker.id == selected
            let shape = NSBezierPath(roundedRect: rect, xRadius: 4, yRadius: 4)
            NSColor(colors.sidebar).setFill()
            shape.fill()
            (camera ? accent : ink.withAlphaComponent(0.16)).setFill()
            shape.fill()
            (camera ? accent : ink.withAlphaComponent(0.55)).setFill()
            CGRect(x: rect.minX, y: 2, width: 1.5, height: bounds.height - 2).fill()
            let color = camera ? NSColor(colors.onAccent) : ink
            var x = rect.minX + 6
            if camera, rect.width > 22, let icon = NSImage(systemSymbolName: "video.fill", accessibilityDescription: nil)?
                .withSymbolConfiguration(.init(pointSize: 8.5, weight: .semibold).applying(.init(paletteColors: [color]))) {
                icon.draw(in: CGRect(x: x, y: rect.midY - icon.size.height / 2, width: icon.size.width, height: icon.size.height),
                          from: .zero, operation: .sourceOver, fraction: 1, respectFlipped: true, hints: nil)
                x += icon.size.width + 3
            }
            if rect.maxX - x > 12 {
                let style = NSMutableParagraphStyle()
                style.lineBreakMode = .byTruncatingTail
                NSAttributedString(string: name(marker), attributes: [.font: font(marker), .foregroundColor: color, .paragraphStyle: style])
                    .draw(in: CGRect(x: x, y: rect.minY + 1, width: rect.maxX - x - 3, height: 14))
            }
            if chosen {
                ink.setStroke()
                let ring = NSBezierPath(roundedRect: rect.insetBy(dx: 0.5, dy: 0.5), xRadius: 4, yRadius: 4)
                ring.lineWidth = 1.5
                ring.stroke()
            }
        }
        if let press, press.moved, let rect = rect(of: press.id), let marker = markers.first(where: { $0.id == press.id }) {
            let label = NSAttributedString(string: "Frame \(clip.nearestFrame(atTick: marker.tick))", attributes: [
                .font: NSFont.monospacedDigitSystemFont(ofSize: 10.5, weight: .medium), .foregroundColor: NSColor.white])
            let size = label.size(), x = rect.maxX + size.width + 22 < bounds.width ? rect.maxX + 10 : rect.minX - size.width - 10
            NSColor.black.withAlphaComponent(0.78).setFill()
            NSBezierPath(roundedRect: CGRect(x: x - 6, y: 2, width: size.width + 12, height: 17), xRadius: 5, yRadius: 5).fill()
            label.draw(at: CGPoint(x: x, y: 4))
        }
    }

    // MARK: - Pointer and keys

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        guard press == nil else { return }
        let p = position(event), found = hit(p)
        selected = found
        if event.clickCount == 2 {
            let id = found ?? MarkerEdit.add(at: clip.nearestFrame(atTick: axis.tick(p.x, clip, snap: true)), clip: clip, editor: editor)
            selected = id
            if let id { edit(id) }
        } else if let found { press = (p, found, markers, false) }
        refresh()
    }

    override func mouseDragged(with event: NSEvent) {
        guard var now = press, let marker = now.start.first(where: { $0.id == now.id }) else { return }
        let p = position(event)
        if !now.moved {
            guard abs(p.x - now.from.x) > 3 else { return }
            if let refusal = editor.snapshot.markerEditRefusal { press = nil; return editor.reportTransientError(refusal) }
            guard !editor.hasActivePreview, editor.personMayEdit(), case .success = editor.history.beginPreview(label: "Move Marker") else { press = nil; return }
            editor.stopPlayback()
            now.moved = true
            press = now
        }
        let tick = axis.tick(axis.x(marker.tick, clip) + p.x - now.from.x, clip, snap: !event.modifierFlags.contains(.command))
        let markers = now.start.map { old in
            var new = old
            if new.id == now.id { new.tick = tick }
            return new
        }
        _ = editor.history.updatePreview(command: .batch(commands: [.setMarkers(clipID: clip.id, markers: markers)], label: "Move Marker"))
        editor.reevaluateScene()
        refresh()
    }

    override func mouseUp(with event: NSEvent) {
        guard let now = press else { return }
        press = nil
        defer { refresh() }
        guard now.moved else {
            if let marker = now.start.first(where: { $0.id == now.id }) { editor.stopPlayback(); source.seek(clip.nearestFrame(atTick: marker.tick)) }
            return
        }
        if markers == now.start { editor.history.cancelPreview(); return editor.reevaluateScene() }
        if !editor.handleHistoryCommitResult(editor.history.commitPreview(policy: .warn), retryCommand: nil) {
            editor.history.cancelPreview()
            editor.reevaluateScene()
        }
    }

    func cancelDrag() {
        guard let now = press else { return }
        press = nil
        if now.moved { editor.history.cancelPreview(); editor.reevaluateScene() }
        refresh()
    }

    override func keyDown(with event: NSEvent) {
        switch event.keyCode {
        case 53 where press != nil: cancelDrag()
        case 53 where selected != nil: selected = nil; refresh()
        case 51 where selected != nil && press == nil, 117 where selected != nil && press == nil:
            MarkerEdit.delete(selected!, clip: clip, editor: editor)
            selected = nil
        case 36 where selected != nil, 76 where selected != nil: edit(selected!)
        default: super.keyDown(with: event)
        }
    }

    override func scrollWheel(with event: NSEvent) {
        if abs(event.scrollingDeltaX) > abs(event.scrollingDeltaY) { editor.timeline.pan(by: event.scrollingDeltaX) } else { super.scrollWheel(with: event) }
    }

    override func menu(for event: NSEvent) -> NSMenu? {
        guard press == nil else { return nil }
        let p = position(event), menu = NSMenu()
        func item(_ title: String, _ action: @escaping @MainActor @Sendable () -> Void) { menu.addItem(ClosureMenuItem(title, action)) }
        guard let id = hit(p), let marker = markers.first(where: { $0.id == id }) else {
            let frame = clip.nearestFrame(atTick: axis.tick(p.x, clip, snap: true))
            item("Add Marker at Frame \(frame)") { [self] in if let id = MarkerEdit.add(at: frame, clip: clip, editor: editor) { selected = id; edit(id) } }
            return menu
        }
        selected = id
        refresh()
        item("Edit Marker…") { [self] in edit(id) }
        let cameras = NSMenuItem(title: "Camera", action: nil, keyEquivalent: ""), list = NSMenu()
        for choice in [nil] + MarkerForm.cameras(editor.snapshot).map(Optional.some) {
            let entry = ClosureMenuItem(choice.flatMap { editor.snapshot.objects[$0]?.name } ?? "Keep the Same Camera") { [self] in
                MarkerEdit.change(id, clip: clip, editor: editor) { $0.camera = choice }
            }
            entry.state = marker.camera == choice ? .on : .off
            list.addItem(entry)
        }
        cameras.submenu = list
        menu.addItem(cameras)
        menu.addItem(.separator())
        item("Delete Marker") { [self] in MarkerEdit.delete(id, clip: clip, editor: editor) }
        return menu
    }

    override func viewWillMove(toWindow newWindow: NSWindow?) {
        super.viewWillMove(toWindow: newWindow)
        if newWindow == nil { popover?.close(); popover = nil; edited = nil }
    }

    /// The visible part of a flag, or the end of the lane nearest to a flag that is out of sight.
    private func anchor(_ id: UUID) -> CGRect? {
        guard let flag = rect(of: id) else { return nil }
        let shown = flag.intersection(bounds)
        return shown.width >= 1 ? shown : CGRect(x: flag.midX < bounds.midX ? 0 : max(0, bounds.maxX - 1), y: flag.minY, width: 1, height: flag.height)
    }

    /// AppKit stops the app when a popover opens from a view without a window. A menu can still call this after the timeline is gone.
    func edit(_ id: UUID) {
        guard window?.isVisible == true, let place = anchor(id) else { return }
        popover?.close()
        let next = NSPopover()
        next.behavior = .transient
        let form = NSHostingController(rootView: MarkerForm(editor: editor, clipID: clip.id, id: id) { [weak next] in next?.close() }
            .environment(\.studioColors, colors).escapeCloses { [weak next] in next?.close() })
        // The popover has to know the size of the form. Otherwise it is placed for a larger one and floats too high once its marker moves.
        form.sizingOptions = .preferredContentSize
        next.contentViewController = form
        // Above the lane (this view is flipped), so that the strips and keys below stay in sight.
        next.show(relativeTo: place, of: self, preferredEdge: .minY)
        popover = next
        edited = id
    }
}

private struct MarkerLane: NSViewRepresentable {
    let editor: DocumentEditorState
    let source: TimelineSource
    let colors: StudioColors

    func makeNSView(context: Context) -> MarkerLaneNSView { MarkerLaneNSView(editor: editor, source: source) }
    static func dismantleNSView(_ view: MarkerLaneNSView, coordinator: ()) { view.cancelDrag() }

    func updateNSView(_ view: MarkerLaneNSView, context: Context) {
        _ = (editor.snapshot.revision, editor.snapshot.clips[source.clip.id]?.action?.markers, editor.timeline.axis, editor.currentFrame)
        if view.source.clip.id != source.clip.id { view.cancelDrag() }
        view.source = source
        view.colors = colors
        view.refresh()
    }
}

/// Name, frame and camera of one marker.
struct MarkerForm: View {
    let editor: DocumentEditorState
    let clipID: ClipID
    let id: UUID
    let close: () -> Void
    @State private var name = ""
    @FocusState private var naming: Bool

    static func cameras(_ scene: DocumentSnapshot) -> [ObjectID] {
        scene.objectOrder.filter { scene.objects[$0]?.kind.cameraData != nil && scene.belongsToSelectedScene($0) }
    }

    var body: some View {
        if let clip = editor.snapshot.clips[clipID], let marker = clip.action?.markers.first(where: { $0.id == id }) {
            VStack(alignment: .leading, spacing: 11) {
                TextField("Name", text: $name)
                    .textFieldStyle(.roundedBorder).focused($naming)
                    .onSubmit { rename(clip); close() }
                    .onAppear { name = marker.name; naming = true }
                    .onDisappear { rename(clip) }
                    .accessibilityIdentifier("macpoly.markers.name")
                HStack {
                    Text("Frame").foregroundStyle(.secondary)
                    Spacer()
                    TextField("Frame", value: Binding(get: { clip.nearestFrame(atTick: marker.tick) }, set: { frame in
                        guard frame != clip.nearestFrame(atTick: marker.tick) else { return }
                        MarkerEdit.change(id, clip: clip, editor: editor) { $0.tick = clip.tick(atFrame: min(max(frame, -1_000_000), 1_000_000_000)) }
                    }), format: .number.grouping(.never)).textFieldStyle(.roundedBorder).monospacedDigit().frame(width: 74)
                }
                HStack {
                    Text("Camera").foregroundStyle(.secondary)
                    Spacer()
                    Picker("Camera", selection: Binding(get: { marker.camera }, set: { camera in
                        MarkerEdit.change(id, clip: clip, editor: editor) { $0.camera = camera }
                    })) {
                        Text("Keep the Same").tag(ObjectID?.none)
                        ForEach(Self.cameras(editor.snapshot), id: \.self) { Text(editor.snapshot.objects[$0]?.name ?? "Camera").tag(Optional($0)) }
                    }
                    .labelsHidden().fixedSize().accessibilityIdentifier("macpoly.markers.camera")
                }
                StudioHint(marker.camera == nil ? "Choose a camera to switch the shot here." : "From this frame on, the shot and every render use this camera.")
                HStack {
                    Button("Delete", role: .destructive) { close(); MarkerEdit.delete(id, clip: clip, editor: editor) }
                    Spacer()
                    Button("Done") { rename(clip); close() }.buttonStyle(.studioPrimary).keyboardShortcut(.defaultAction)
                }
            }
            .font(.system(size: 12)).controlSize(.small)
            .padding(14).frame(width: 260)
        }
    }

    private func rename(_ clip: AnimationClip) {
        guard editor.snapshot.clips[clipID]?.action?.markers.contains(where: { $0.id == id }) == true, let now = editor.snapshot.clips[clipID] else { return }
        MarkerEdit.change(id, clip: now, editor: editor) { $0.name = name }
    }
}
