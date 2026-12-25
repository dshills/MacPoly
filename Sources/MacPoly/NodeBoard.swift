import AppKit
import PolyCore
import SwiftUI

/// The surface that cards lie on and wires run across. It moves, zooms and draws, and leaves the graph to the editor around it.
struct NodeBoard<Card: View, Menu: View, Notices: View, Status: View>: View {
    @Environment(\.studioColors) private var colors
    @Bindable var board: NodeBoardState
    /// Identifiers start with this, such as `macpoly.nodeEditor`.
    let name: String
    /// Another graph is brought into view when it appears.
    let graph: AnyHashable
    let cards: [NodeBoardCard]
    let wires: [NodeBoardWire]
    /// The card that stays in sight when not all of them fit.
    var anchor: NodeID?
    /// Cards that would form a circle.
    var loop: Set<NodeID> = []
    let takeKeyboard: () -> Void
    @ViewBuilder let card: (NodeBoardCard) -> Card
    /// What to add where a wire was dropped on empty space.
    @ViewBuilder let menu: (NodeBoardState.Drop) -> Menu
    @ViewBuilder let notices: Notices
    @ViewBuilder let status: Status

    var body: some View {
        let seen = CGRect(origin: .zero, size: board.canvas).insetBy(dx: -260, dy: -260)
        // An overlay, because cards taller than the canvas would otherwise push it out of its place.
        Color.clear.overlay(alignment: .topLeading) {
            ZStack(alignment: .topLeading) {
                grid
                    .contentShape(Rectangle())
                    .onTapGesture { takeKeyboard(); (board.wire, board.chosen) = (nil, nil) }
                    .gesture(DragGesture(minimumDistance: 2).onChanged { board.panDrag = $0.translation }.onEnded {
                        board.pan.width += $0.translation.width
                        board.pan.height += $0.translation.height
                        board.panDrag = .zero
                    })
                lines
                ForEach(cards) { item in
                    let box = board.box(item)
                    if board.canvas == .zero || board.dragged?.id == item.id || seen.intersects(box) {
                        card(item)
                            .scaleEffect(board.zoom, anchor: .topLeading)
                            .offset(x: box.minX, y: box.minY)
                            .zIndex(item.id == board.dragged?.id ? 2 : item.id == board.chosen ? 1 : 0)
                    }
                }
                // Always there, because a popover opens from a view that is already on screen.
                Color.clear.frame(width: 1, height: 1)
                    .popover(item: Binding(get: { board.drop }, set: { board.drop = $0; if $0 == nil { board.wire = nil } }), arrowEdge: .trailing) { menu($0) }
                    .offset(x: board.drop?.point.x ?? 0, y: board.drop?.point.y ?? 0)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .coordinateSpace(name: NodeBoardState.space)
        .simultaneousGesture(MagnifyGesture()
            .onChanged { value in
                if board.pinch == nil { board.pinch = board.zoom }
                board.setZoom((board.pinch ?? 1) * value.magnification, around: value.startLocation)
            }
            .onEnded { _ in board.pinch = nil })
        .background(NodeBoardScroll { delta in
            board.pan.width += delta.width
            board.pan.height += delta.height
        } zoom: { factor, point in board.setZoom(board.zoom * factor, around: point) })
        .onContinuousHover(coordinateSpace: .named(NodeBoardState.space)) { phase in
            if case .active(let point) = phase, board.wire?.isDragged == false, board.drop == nil { board.wire?.end = point }
        }
        .onGeometryChange(for: CGSize.self) { $0.size } action: { size in
            board.canvas = size
            fitOnce()
        }
        .onChange(of: graph) { fitOnce() }
        .onChange(of: board.fitted) { fitOnce() }
        .overlay(alignment: .topLeading) { notices.padding(12) }
        .overlay(alignment: .bottomLeading) { if board.wire != nil, board.drop == nil { NodeWireHint(board: board).padding(12) } else {
            status.padding(.horizontal, 12).frame(height: 34).studioGlassCapsule().padding(12)
        } }
        .overlay(alignment: .bottomTrailing) { zoomControls.padding(12) }
    }

    private func fitOnce() { board.fitOnce(cards, of: graph, anchor: anchor) }

    private var grid: some View {
        let light = colors.isLight, zoom = board.zoom, offset = board.offset
        return ZStack {
            colors.field
            Canvas { context, size in
                var step = 24 * zoom
                while step < 15 { step *= 2 }
                var dots = Path()
                var y = offset.height.truncatingRemainder(dividingBy: step)
                while y < size.height {
                    var x = offset.width.truncatingRemainder(dividingBy: step)
                    while x < size.width {
                        dots.addEllipse(in: CGRect(x: x - 0.9, y: y - 0.9, width: 1.8, height: 1.8))
                        x += step
                    }
                    y += step
                }
                context.fill(dots, with: .color(.primary.opacity(light ? 0.16 : 0.13)))
            }
        }
        .accessibilityHidden(true)
    }

    private var lines: some View {
        let known = Dictionary(cards.map { ($0.id, $0) }) { a, _ in a }
        func end(_ node: NodeID, _ socket: String, output: Bool) -> CGPoint? {
            known[node].map { card in board.onScreen(card, (card.socket(socket, output: output) ?? (output ? card.outputs.first : nil))?.point ?? CGPoint(x: output ? card.size.width : 0, y: 44)) }
        }
        return Canvas { context, _ in
            for wire in wires where wire.id != board.wire?.taken?.id {
                let link = wire.link
                guard let a = end(link.fromNodeID, link.fromSocket, output: true), let b = end(link.toNodeID, link.toSocket, output: false) else { continue }
                let isLoop = loop.contains(link.fromNodeID) && loop.contains(link.toNodeID)
                draw(&context, from: a, to: b, colors: isLoop ? [.red, .red] : wire.colors, strong: board.chosen == link.fromNodeID || board.chosen == link.toNodeID)
            }
            if let wire = board.wire, let loose = wire.end, let start = end(wire.source.node, wire.source.socket, output: wire.source.output) {
                draw(&context, from: wire.source.output ? start : loose, to: wire.source.output ? loose : start, colors: [wire.color, wire.color], strong: true)
                context.fill(Path(ellipseIn: CGRect(x: loose.x - 4, y: loose.y - 4, width: 8, height: 8)), with: .color(wire.color))
            }
        }
        .allowsHitTesting(false).accessibilityHidden(true)
    }

    private func draw(_ context: inout GraphicsContext, from a: CGPoint, to b: CGPoint, colors: [Color], strong: Bool) {
        let zoom = board.zoom, reach = max(36 * zoom, min(160 * zoom, abs(b.x - a.x) * 0.5))
        let path = Path { path in
            path.move(to: a)
            path.addCurve(to: b, control1: CGPoint(x: a.x + reach, y: a.y), control2: CGPoint(x: b.x - reach, y: b.y))
        }
        context.stroke(path, with: .color(self.colors.field.opacity(0.9)), style: StrokeStyle(lineWidth: max(4, 6 * zoom), lineCap: .round))
        context.stroke(path, with: .linearGradient(Gradient(colors: colors), startPoint: a, endPoint: b),
                       style: StrokeStyle(lineWidth: max(1.6, (strong ? 3.2 : 2.3) * zoom), lineCap: .round))
    }

    private var zoomControls: some View {
        HStack(spacing: 2) {
            StudioDockIconButton(systemImage: "minus", label: "Zoom Out", size: 24) { board.setZoom(board.zoom / 1.2, around: board.middle) }
            Text("\(Int((board.zoom * 100).rounded()))%").font(.system(size: 11).monospacedDigit()).foregroundStyle(.secondary).frame(width: 38)
            StudioDockIconButton(systemImage: "plus", label: "Zoom In", size: 24) { board.setZoom(board.zoom * 1.2, around: board.middle) }
            StudioDockIconButton(systemImage: "arrow.up.left.and.down.right.magnifyingglass", label: "Show All Nodes", size: 24) { board.fit(cards, anchor: anchor) }
                .accessibilityIdentifier("\(name).resetView")
        }
        .padding(.horizontal, 6).frame(height: 34).studioGlassCapsule()
    }
}

/// Says what to do with a wire that has one end.
struct NodeWireHint: View {
    let board: NodeBoardState

    var body: some View {
        HStack(spacing: 8) {
            Circle().fill(board.wire?.color ?? .gray).frame(width: 9, height: 9)
            Text("Connecting \(board.wire?.name ?? "")").fontWeight(.semibold)
            Text(board.wire?.isDragged == true ? "Drop it on a card, or on empty space to add a node" : "Click where it should go")
                .foregroundStyle(.secondary)
            Button("Cancel") { board.wire = nil }.controlSize(.small).keyboardShortcut(.cancelAction).accessibilityLabel("Cancel connection")
        }
        .font(.system(size: 11.5)).padding(.horizontal, 12).frame(height: 34).studioGlassCapsule()
    }
}

/// Two fingers move the canvas; with Command they zoom. SwiftUI has no scroll event for a plain view.
private struct NodeBoardScroll: NSViewRepresentable {
    let scroll: @MainActor (CGSize) -> Void
    let zoom: @MainActor (CGFloat, CGPoint) -> Void

    final class Catcher: NSView {
        var scroll: (@MainActor (CGSize) -> Void)?
        var zoom: (@MainActor (CGFloat, CGPoint) -> Void)?
        private var monitor: Any?
        override var isFlipped: Bool { true }
        /// It only listens. The mouse belongs to the cards and the canvas.
        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            stop()
            guard window != nil else { return }
            monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak self] event in
                MainActor.assumeIsolated { self?.take(event) == true } ? nil : event
            }
        }

        private func take(_ event: NSEvent) -> Bool {
            guard let window, event.window === window, window.attachedSheet == nil else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard visibleRect.contains(point) else { return false }
            let step: CGFloat = event.hasPreciseScrollingDeltas ? 1 : 12
            if event.modifierFlags.contains(.command) { zoom?(exp(event.scrollingDeltaY * step * 0.006), point) } else {
                scroll?(CGSize(width: event.scrollingDeltaX * step, height: event.scrollingDeltaY * step))
            }
            return true
        }

        func stop() {
            if let monitor { NSEvent.removeMonitor(monitor) }
            monitor = nil
        }
    }

    func makeNSView(context: Context) -> Catcher { Catcher() }
    func updateNSView(_ view: Catcher, context: Context) { (view.scroll, view.zoom) = (scroll, zoom) }
    static func dismantleNSView(_ view: Catcher, coordinator: ()) { view.stop() }
}
