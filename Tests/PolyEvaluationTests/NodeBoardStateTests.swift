import CoreGraphics
import PolyCore
import XCTest

/// Gestures on the board that material and compositing nodes share.
@MainActor final class NodeBoardStateTests: XCTestCase {
    private func card(_ x: Double, inputs: [String] = ["In"], outputs: [String] = ["Out"]) -> NodeBoardCard {
        NodeBoardCard(id: NodeID(), position: [x, 0], size: CGSize(width: 200, height: 100),
                      inputs: inputs.enumerated().map { .init(name: $1, color: .red, point: CGPoint(x: 0, y: 40 + 20 * $0), row: CGFloat(30 + 20 * $0)..<CGFloat(50 + 20 * $0)) },
                      outputs: outputs.map { .init(name: $0, color: .red, point: CGPoint(x: 200, y: 20)) })
    }

    private func start(_ id: NodeSocketID) -> NodeBoardState.Wire? { .init(source: id, color: .red, name: "") }

    func testDraggingAWireConnectsAtTheDotTheRowAndTheCard() {
        let board = NodeBoardState(), a = card(0), b = card(400, inputs: ["First", "Second"])
        (board.pan, board.zoom) = (CGSize(width: 10, height: 20), 0.5)
        let from = NodeSocketID(node: a.id, socket: "Out", output: true)
        for (point, socket) in [(CGPoint(x: 0, y: 60), "Second"), (CGPoint(x: 120, y: 42), "First"), (CGPoint(x: 120, y: 5), "Main")] {
            let end = board.onScreen(b, point)
            XCTAssertNil(board.pull(from, to: CGPoint(x: 50, y: 50), ended: false, cards: [], links: [], start: start) { _, _ in nil })
            XCTAssertEqual(board.wire?.end, CGPoint(x: 50, y: 50))
            guard case .connect(let source, let target, nil)? = board.pull(from, to: end, ended: true, cards: [a, b], links: [], start: start, main: { _, _ in "Main" }) else { return XCTFail(socket) }
            XCTAssertEqual(source, from)
            XCTAssertEqual(target, NodeSocketID(node: b.id, socket: socket, output: false))
            XCTAssertNil(board.wire)
        }
    }

    func testAWireDroppedOnEmptySpaceOffersCardsAndOnePulledOffIsCut() {
        let board = NodeBoardState(), a = card(0), b = card(400), link = NodeLink(fromNodeID: a.id, fromSocket: "Out", toNodeID: b.id, toSocket: "In")
        let from = NodeSocketID(node: a.id, socket: "Out", output: true), to = NodeSocketID(node: b.id, socket: "In", output: false)
        XCTAssertNil(board.pull(from, to: CGPoint(x: 300, y: 400), ended: true, cards: [a, b], links: [link], start: start) { _, _ in nil })
        XCTAssertEqual(board.drop?.source, from)
        XCTAssertEqual(board.drop?.point, CGPoint(x: 300, y: 400))
        board.forget()
        guard case .disconnect(let cut)? = board.pull(to, to: CGPoint(x: 300, y: 400), ended: true, cards: [a, b], links: [link], start: start, main: { _, _ in nil }) else { return XCTFail() }
        XCTAssertEqual(cut, link)
        // Dropped where it came from, nothing changes.
        XCTAssertNil(board.pull(to, to: board.onScreen(b, CGPoint(x: 0, y: 40)), ended: true, cards: [a, b], links: [link], start: start) { _, _ in nil })
        XCTAssertNil(board.wire)
    }

    func testClickingTwoSocketsConnectsInAnyOrder() {
        let board = NodeBoardState(), a = NodeSocketID(node: NodeID(), socket: "Out", output: true), b = NodeSocketID(node: NodeID(), socket: "In", output: false)
        for (first, second) in [(a, b), (b, a)] {
            XCTAssertNil(board.press(first, links: [], start: start))
            guard case .connect(first, second, nil)? = board.press(second, links: [], start: start) else { return XCTFail() }
            XCTAssertNil(board.wire)
        }
    }

    func testMovingACardGivesItsPlaceOnceAtAnyZoom() {
        let board = NodeBoardState(), a = card(40)
        board.zoom = 0.5
        XCTAssertNil(board.move(a, by: CGSize(width: 30, height: 10), ended: false))
        XCTAssertEqual(board.place(a).x, 40 * 0.5 + 24 + 30)
        XCTAssertEqual(board.move(a, by: CGSize(width: 30, height: 10), ended: true), [100, 20])
        board.finishMove()
        XCTAssertNil(board.dragged)
    }

    func testZoomKeepsThePointUnderThePointer() {
        let board = NodeBoardState(), point = CGPoint(x: 300, y: 200), before = board.canvasPoint(point)
        board.setZoom(0.4, around: point)
        XCTAssertEqual(board.canvasPoint(point).x, before.x, accuracy: 1e-9)
        board.setZoom(90, around: point)
        XCTAssertEqual(board.zoom, NodeBoardState.zooms.upperBound)
        XCTAssertEqual(board.canvasPoint(point).y, before.y, accuracy: 1e-9)
    }

    func testFitShowsEveryCard() {
        let board = NodeBoardState(), cards = [card(-500), card(100), card(900)]
        board.canvas = CGSize(width: 900, height: 400)
        board.fit(cards, anchor: nil)
        for item in cards { XCTAssertTrue(CGRect(origin: .zero, size: board.canvas).contains(board.box(item))) }
    }
}
