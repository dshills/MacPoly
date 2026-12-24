import PolyCore
import XCTest

final class BlinkingTests: XCTestCase {
    private func eyes(_ owner: UUID, seconds: Double?, fps: Double, frames: Int) -> [Double] {
        (0...frames).map { Blinking.amount(at: Double($0) / fps, length: seconds, fps: fps, owner: owner) }
    }

    func testBlinksCloseTheEyesFullyAndComeEveryFewSeconds() {
        for fps in [12.0, 24, 30, 60] {
            for _ in 0..<20 {
                let all = eyes(UUID(), seconds: 60, fps: fps, frames: Int(60 * fps))
                let closed = all.indices.filter { all[$0] == 1 && ($0 == 0 || all[$0 - 1] < 1) }
                XCTAssertEqual(closed.count, 15, "\(fps) frames per second")
                for (a, b) in zip(closed, closed.dropFirst()) { XCTAssertTrue((2.2...5.8).contains(Double(b - a) / fps), "\(Double(b - a) / fps) seconds apart") }
                XCTAssertTrue(all.allSatisfy { (0...1).contains($0) })
            }
        }
    }

    func testEveryClipBeginsAndEndsWithOpenEyes() {
        for tenths in stride(from: 2, through: 130, by: 1) {
            let seconds = Double(tenths) / 10, frames = Int((seconds * 30).rounded())
            for _ in 0..<10 {
                let all = eyes(UUID(), seconds: seconds, fps: 30, frames: frames)
                XCTAssertEqual(all.first, 0)
                XCTAssertEqual(all.last ?? 1, 0, accuracy: 1e-9, "\(seconds) seconds")
                XCTAssertEqual(all.max(), seconds < Blinking.shortestClip ? 0 : 1, "\(seconds) seconds")
            }
        }
    }

    func testTheRhythmBelongsToTheObject() {
        let a = UUID(), b = UUID(), one = eyes(a, seconds: nil, fps: 24, frames: 2000)
        XCTAssertEqual(one, eyes(a, seconds: nil, fps: 24, frames: 2000))
        XCTAssertNotEqual(one, eyes(b, seconds: nil, fps: 24, frames: 2000))
        XCTAssertEqual(Blinking.amount(at: .nan, length: nil, fps: 24, owner: a), 0)
        XCTAssertEqual(Blinking.amount(at: -1, length: nil, fps: 24, owner: a), 0)
    }

    func testNewHeroesBlinkAndTheSwitchFollowsCopiesAndRemovedKeys() throws {
        let empty = DocumentSnapshot.makeEmpty(), id = ObjectID()
        func apply(_ command: DocumentCommand, _ scene: DocumentSnapshot) throws -> DocumentSnapshot { try DocumentReducer.apply(command: command, to: scene, selection: .init()).get().snapshot }
        let scene = try apply(try empty.characterCommand(.init(), name: "Hero", objectID: id, moves: .init(moves: [])).command, empty)
        let data = try XCTUnwrap(scene.objects[id]?.kind.meshData)
        XCTAssertEqual(Set(data.blinking?.keys.compactMap { data.shapeKeys.key($0)?.name } ?? []), ["eyeBlinkLeft", "eyeBlinkRight"])
        for (expressions, blinks) in [(false, true), (true, false)] {
            let other = try apply(try empty.characterCommand(.init(), name: "Hero", objectID: id, expressions: expressions, blinks: blinks, moves: .init(moves: [])).command, empty)
            XCTAssertNil(other.objects[id]?.kind.meshData?.blinking)
        }

        let off = try apply(try scene.blinkingCommand(false, for: id), scene)
        XCTAssertFalse(off.hasBlinking)
        XCTAssertNotEqual(off.semanticHash(), scene.semanticHash())
        XCTAssertEqual(try apply(try off.blinkingCommand(true, for: id), off).objects[id], scene.objects[id])
        XCTAssertEqual(scene.withoutBlinking().objects, off.objects)

        var copy = data
        let new = copy.renewShapeKeys()
        XCTAssertEqual(copy.blinking?.keys, data.blinking?.keys.compactMap { new[$0] })
        XCTAssertNoThrow(try copy.validateBlinking())

        var less = scene
        for (left, key) in [(1, data.blinkKeys[0]), (0, data.blinkKeys[1])] {
            less = try apply(.removeShapeKey(objectID: id, shapeKeyID: key), less)
            XCTAssertEqual(less.objects[id]?.kind.meshData?.blinking?.keys.count ?? 0, left)
        }
        XCTAssertThrowsError(try less.blinkingCommand(true, for: id))
    }
}
