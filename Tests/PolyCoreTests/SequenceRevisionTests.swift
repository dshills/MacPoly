import Foundation
import PolyCore
import XCTest

final class SequenceRevisionTests: XCTestCase {
    func testRevisionInNestedEditPreservesTimeAndFadeAndRejectsBadReplacements() throws {
        let rate = try RationalRate(24000,1001)
        let original = SequenceAsset("A-{frame}.png", kind: .imageSequence, rate: try RationalRate(30), firstFrame: 32)
        var strip = SequenceStrip("Actor", source: .asset(original.id), start: 3, duration: 45)
        strip.speed = try RationalRate(3,2)
        strip.fadeIn = 13
        strip.fadeOut = 11
        strip.sourceIn = 21
        try strip.trim(to: 6..<46)
        let edit = SequenceEdit(name: "Shot", duration: 50, strips: [strip])
        let root = SequenceEdit(name: "Film", duration: 50, strips: [
            .init("Shot", source: .nested(edit.id), start: 0, duration: 50)
        ])
        var sequence = SequenceTimeline(width: 640, height: 480, rate: rate, root: root, assets: [original], nested: [edit])
        let before = sequence
        XCTAssertThrowsError(try sequence.replaceFrames(of: strip.id, in: 4..<22, from: "B-{frame}.png"))
        XCTAssertThrowsError(try sequence.replaceFrames(of: strip.id, in: 9..<42, from: "bad.png"))
        XCTAssertEqual(sequence, before)
        let segment = try sequence.replaceFrames(of: strip.id, in: 9..<42, from: "B-{frame}.png")
        XCTAssertEqual(sequence.nested[0].strips.count, 3)
        XCTAssertEqual(sequence.assets.last?.firstFrame, 32)
        let media = URL(fileURLWithPath: "/film/plates", isDirectory: true)
        let folder = URL(fileURLWithPath: "/film/edits", isDirectory: true)
        let repathed = try sequence.rebased(from: media, to: folder)
        XCTAssertEqual(repathed.assets.last?.path, "../plates/B-{frame}.png")
        XCTAssertEqual(try repathed.assets.last?.url(root: folder, index: 2).path, "/film/plates/B-0034.png")
        for frame in 6..<46 {
            let revised = try XCTUnwrap(sequence.nested[0].strips.first { $0.start <= frame && $0.end > frame })
            XCTAssertEqual(revised.id == segment, (9..<42).contains(frame))
            XCTAssertEqual(revised.source == strip.source, !(9..<42).contains(frame))
            XCTAssertEqual(try revised.sourceFrame(at: frame, timelineRate: rate, mediaRate: original.frameRate),
                           try strip.sourceFrame(at: frame, timelineRate: rate, mediaRate: original.frameRate))
            XCTAssertEqual(strip.envelope(at: Double(frame-strip.start+strip.trimOffset)),
                           revised.envelope(at: Double(frame-revised.start+revised.trimOffset)))
        }
    }
}
