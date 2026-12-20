import Foundation
import PolyCore
import XCTest

final class SequenceTimelineTests: XCTestCase {
    func testRetimingSplitAndRipplePreserveSourcePhase() throws {
        let rate = try RationalRate(30_000,1001)
        var strip = SequenceStrip("Layer",source:.solid(.one),start:10,duration:80)
        strip.sourceIn = 12
        strip.speed = try RationalRate(3,2)
        strip.curves["gain"] = [.init(0,0.5),.init(40,1)]
        let original = strip
        let tail = try strip.split(at:27)
        XCTAssertEqual(try tail.sourceFrame(at:31,timelineRate:rate),try original.sourceFrame(at:31,timelineRate:rate))
        XCTAssertEqual(tail.value(.gain,at:20),0.75)
        var edit = SequenceEdit(name:"Edit",duration:100,strips:[strip,tail],markers:[.init(90,"End")])
        try edit.rippleDelete(20..<40)
        XCTAssertEqual(edit.duration,80)
        XCTAssertEqual(edit.markers.first?.frame,70)
        XCTAssertEqual(edit.snapped(69),70)
        XCTAssertEqual(try edit.strips[1].sourceFrame(at:20,timelineRate:rate),57)
        let timeline = SequenceTimeline(width:64,height:64,rate:rate,root:edit)
        XCTAssertEqual(timeline.timecode(30),"00:00:01:00")
        XCTAssertNoThrow(try timeline.validate())
    }

    func testMissingAssetCyclesAndBadTiming() throws {
        let id = UUID()
        var timeline = SequenceTimeline(width:64,height:64,rate:try RationalRate(24),
            root:.init(name:"Edit",duration:100,strips:[.init("A",source:.asset(id),start:0,duration:10)]))
        XCTAssertThrowsError(try timeline.validate())
        timeline.root.strips[0].source = .nested(timeline.root.id)
        XCTAssertThrowsError(try timeline.validate())
        timeline.root.strips[0].source = .solid(.one)
        timeline.root.strips[0].duration = .max
        XCTAssertThrowsError(try timeline.validate())
        timeline.root.strips[0].duration = 10
        timeline.root.strips[0].curves["gain"] = [.init(3,0.6),.init(2,0.4)]
        XCTAssertThrowsError(try timeline.validate())
    }
}
