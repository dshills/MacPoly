import CoreGraphics
import Foundation
import Observation
import PolyCore
import SwiftUI

/// The end of a wire on a card.
struct NodeSocketID: Hashable {
    let node: NodeID
    let socket: String
    let output: Bool
}

/// How far along a change is that comes from a control.
enum NodeEditPhase {
    /// A slider or stop is held. Another change with `done` follows.
    case moving
    /// Changes arrive in a stream without an end, as from the color panel.
    case streaming
    case done
}

/// What a node board has to know about a card: where it lies, and where wires meet it.
struct NodeBoardCard: Identifiable {
    struct Socket {
        let name: String
        let color: Color
        /// Measured from the top left of the card.
        let point: CGPoint
        /// The part of the card that means this socket when a wire is dropped there.
        var row: Range<CGFloat>?
    }

    let id: NodeID
    var position: SIMD2<Double>
    let size: CGSize
    let inputs: [Socket]
    let outputs: [Socket]

    var frame: CGRect { CGRect(origin: CGPoint(x: position.x, y: position.y), size: size) }

    func socket(_ name: String, output: Bool) -> Socket? { (output ? outputs : inputs).first { $0.name == name } }
}

/// A connection, drawn from the color of what it carries to the color of what the input takes.
struct NodeBoardWire: Identifiable {
    let link: NodeLink
    let colors: [Color]
    var id: UUID { link.id }
}

/// What the artist sees of a board and is doing on it. The graph itself belongs to the editor around the board.
@MainActor @Observable final class NodeBoardState {
    nonisolated static let space = "nodeBoard"
    nonisolated static let zooms: ClosedRange<CGFloat> = 0.15...1.6

    struct Wire {
        var source: NodeSocketID
        var color: Color
        var name: String
        /// The loose end while it is dragged, or the pointer after a click.
        var end: CGPoint?
        /// A wire that was pulled off this input.
        var taken: NodeLink?
        var isDragged = false
    }

    struct Drop: Identifiable {
        let id = UUID()
        let point: CGPoint
        let source: NodeSocketID
    }

    /// What a click or a drag on the sockets asks for.
    enum Request {
        case connect(NodeSocketID, NodeSocketID, removing: NodeLink?)
        case disconnect(NodeLink)
    }

    var pan = CGSize(width: 24, height: 18)
    var panDrag = CGSize.zero
    var zoom: CGFloat = 1
    var pinch: CGFloat?
    var canvas = CGSize.zero
    var chosen: NodeID?
    var dragged: (id: NodeID, by: CGSize)?
    var wire: Wire?
    var drop: Drop?
    /// The cards are brought into view when another set of them appears.
    var fitted: AnyHashable?

    var offset: CGSize { CGSize(width: pan.width + panDrag.width, height: pan.height + panDrag.height) }
    var middle: CGPoint { CGPoint(x: canvas.width / 2, y: canvas.height / 2) }

    func forget() { (wire, drop, chosen) = (nil, nil, nil) }

    // MARK: - Places

    /// The top left of a card on screen.
    func place(_ card: NodeBoardCard) -> CGPoint {
        let moved = dragged?.id == card.id ? dragged?.by ?? .zero : .zero
        return CGPoint(x: card.position.x * zoom + offset.width + moved.width, y: card.position.y * zoom + offset.height + moved.height)
    }

    func box(_ card: NodeBoardCard) -> CGRect {
        CGRect(origin: place(card), size: CGSize(width: card.size.width * zoom, height: card.size.height * zoom))
    }

    func onScreen(_ card: NodeBoardCard, _ point: CGPoint) -> CGPoint {
        let origin = place(card)
        return CGPoint(x: origin.x + point.x * zoom, y: origin.y + point.y * zoom)
    }

    func canvasPoint(_ point: CGPoint) -> CGPoint { CGPoint(x: (point.x - offset.width) / zoom, y: (point.y - offset.height) / zoom) }

    /// Where a new card of this size should go: at the loose end of a wire, or in the middle.
    func wish(for size: CGSize, at drop: Drop?) -> CGPoint {
        if let drop {
            let point = canvasPoint(drop.point)
            return CGPoint(x: drop.source.output ? point.x : point.x - size.width, y: point.y - 40)
        }
        let center = canvasPoint(middle)
        return CGPoint(x: center.x - size.width / 2, y: center.y - size.height / 2)
    }

    // MARK: - View

    func setZoom(_ value: CGFloat, around point: CGPoint) {
        let next = min(Self.zooms.upperBound, max(Self.zooms.lowerBound, value))
        pan.width = point.x - (point.x - pan.width) * next / zoom
        pan.height = point.y - (point.y - pan.height) * next / zoom
        zoom = next
    }

    func fitOnce(_ cards: [NodeBoardCard], of graph: AnyHashable, anchor: NodeID?) {
        guard fitted != graph, canvas.width > 0, !cards.isEmpty else { return }
        fitted = graph
        fit(cards, anchor: anchor, smallest: 0.6)
    }

    /// Shows every card, clear of the controls along the bottom. Cards stay readable when the editor opens by itself,
    /// even if some of a large graph is then out of sight.
    func fit(_ cards: [NodeBoardCard], anchor: NodeID?, smallest: CGFloat = zooms.lowerBound) {
        guard let all = cards.map(\.frame).reduce(nil, { (sum: CGRect?, next) in sum?.union(next) ?? next }) else { return }
        let room = CGSize(width: max(80, canvas.width - 56), height: max(80, canvas.height - 82))
        zoom = min(1, max(smallest, min(room.width / all.width, room.height / all.height)))
        // Too many cards to show at once: keep the result in sight, on the right.
        let left = all.width * zoom > room.width ? canvas.width - 28 - all.maxX * zoom : (canvas.width - all.width * zoom) / 2 - all.minX * zoom
        let result = cards.first { $0.id == anchor }?.frame ?? all
        let centered = 16 + room.height / 2 - result.midY * zoom
        let top = all.height * zoom > room.height ? min(16 - all.minY * zoom, max(16 + room.height - all.maxY * zoom, centered)) : 16 + (room.height - all.height * zoom) / 2 - all.minY * zoom
        (pan, panDrag) = (CGSize(width: left, height: top), .zero)
    }

    /// Slides the canvas just far enough to show a card.
    func reveal(_ card: CGRect) {
        guard canvas.width > 0 else { return }
        let box = CGRect(x: card.minX * zoom + offset.width, y: card.minY * zoom + offset.height, width: card.width * zoom, height: card.height * zoom)
        if box.maxX > canvas.width - 16 { pan.width -= box.maxX - canvas.width + 16 }
        if box.minX + min(0, pan.width - offset.width) < 16 { pan.width += 16 - box.minX }
        if box.maxY > canvas.height - 56 { pan.height -= min(box.maxY - canvas.height + 56, max(0, box.minY - 16)) }
        if box.minY < 16 { pan.height += 16 - box.minY }
    }

    // MARK: - Moving cards

    /// The new place of the card once the drag has ended. The caller stores it and then calls `finishMove`,
    /// so that the card does not jump back for a moment.
    func move(_ card: NodeBoardCard, by translation: CGSize, ended: Bool) -> SIMD2<Double>? {
        chosen = card.id
        guard ended else {
            dragged = (card.id, translation)
            return nil
        }
        return (card.position + SIMD2(Double(translation.width / zoom), Double(translation.height / zoom))).rounded(.toNearestOrAwayFromZero)
    }

    func finishMove() { dragged = nil }

    // MARK: - Wires

    /// A click on a socket: starts a wire, finishes one, or takes one away.
    func press(_ id: NodeSocketID, links: [NodeLink], start: (NodeSocketID) -> Wire?) -> Request? {
        if let wire {
            self.wire = nil
            if wire.source.output != id.output, wire.source.node != id.node { return .connect(wire.source, id, removing: nil) }
            if wire.source == id { return nil }
        }
        if !id.output, let link = links.first(where: { $0.toNodeID == id.node && $0.toSocket == id.socket }) { return .disconnect(link) }
        wire = start(id)
        return nil
    }

    /// A drag from a socket. A connected input gives its wire back.
    func pull(_ id: NodeSocketID, to point: CGPoint, ended: Bool, cards: [NodeBoardCard], links: [NodeLink],
              start: (NodeSocketID) -> Wire?, main: (NodeSocketID, NodeID) -> String?) -> Request? {
        if wire?.isDragged != true {
            let taken = id.output ? nil : links.first { $0.toNodeID == id.node && $0.toSocket == id.socket }
            wire = start(taken.map { .init(node: $0.fromNodeID, socket: $0.fromSocket, output: true) } ?? id)
            wire?.taken = taken
            wire?.isDragged = true
        }
        wire?.end = point
        guard ended, let wire else { return nil }
        if let target = target(at: point, from: wire.source, cards: cards, main: main) {
            self.wire = nil
            if let taken = wire.taken, target == NodeSocketID(node: taken.toNodeID, socket: taken.toSocket, output: false) { return nil }
            return .connect(wire.source, target, removing: wire.taken)
        }
        if let taken = wire.taken {
            self.wire = nil
            return .disconnect(taken)
        }
        self.wire?.isDragged = false
        drop = Drop(point: point, source: wire.source)
        return nil
    }

    /// The socket under the pointer, or the most useful one of the card under it.
    func target(at point: CGPoint, from source: NodeSocketID, cards: [NodeBoardCard], main: (NodeSocketID, NodeID) -> String?) -> NodeSocketID? {
        let others = cards.filter { $0.id != source.node }
        var best: (id: NodeSocketID, distance: CGFloat)?
        for card in others {
            for socket in source.output ? card.inputs : card.outputs {
                let spot = onScreen(card, socket.point), distance = hypot(spot.x - point.x, spot.y - point.y)
                if distance < max(12, 14 * zoom), distance < best?.distance ?? .infinity {
                    best = (.init(node: card.id, socket: socket.name, output: !source.output), distance)
                }
            }
        }
        if let best { return best.id }
        guard let card = others.last(where: { box($0).contains(point) }) else { return nil }
        if source.output {
            // Dropped on a row means that row.
            let y = (point.y - place(card).y) / zoom
            if let socket = card.inputs.first(where: { $0.row?.contains(y) == true }) { return .init(node: card.id, socket: socket.name, output: false) }
        }
        return main(source, card.id).map { .init(node: card.id, socket: $0, output: !source.output) }
    }
}

enum NodeBoardPlacement {
    /// The free place for a card of this size that is nearest to `point`.
    static func freeSpot(near point: CGPoint, for size: CGSize, among frames: [CGRect]) -> SIMD2<Double> {
        let taken = frames.map { $0.insetBy(dx: -18, dy: -18) }
        func isFree(_ p: CGPoint) -> Bool { !taken.contains { $0.intersects(CGRect(origin: p, size: size)) } }
        func distance(_ p: CGPoint) -> CGFloat { hypot(p.x - point.x, p.y - point.y) }
        var best = point
        search: if !isFree(point) {
            for ring in 1...60 {
                let reach = CGFloat(ring) * 32
                var free: [CGPoint] = []
                for offset in stride(from: -reach, through: reach, by: 32) {
                    for way in [CGSize(width: offset, height: reach), CGSize(width: offset, height: -reach),
                                CGSize(width: reach, height: offset), CGSize(width: -reach, height: offset)] {
                        let spot = CGPoint(x: point.x + way.width, y: point.y + way.height)
                        if isFree(spot) { free.append(spot) }
                    }
                }
                if let nearest = free.min(by: { distance($0) < distance($1) }) {
                    best = nearest
                    break search
                }
            }
        }
        return SIMD2(Double(best.x.rounded()), Double(best.y.rounded()))
    }
}
