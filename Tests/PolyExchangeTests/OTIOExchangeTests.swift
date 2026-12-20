import Foundation
import PolyCore
import PolyExchange
import XCTest

final class OTIOExchangeTests: XCTestCase {
    private typealias Object = [String: Any]

    private func workspace(_ test: (URL, SequenceTimeline) throws -> Void) throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.resolvingSymlinksInPath().appendingPathComponent(UUID().uuidString, isDirectory: true)
        let media = root.appendingPathComponent("Media")
        try fm.createDirectory(at: media, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }
        let movie = SequenceAsset("Media/A 100%.mov", kind: .movie, firstFrame: 7)
        let song = SequenceAsset("Media/B.wav", kind: .sound)
        let still = SequenceAsset("Media/Blue.png", kind: .still)
        let assets = [movie, song, still]
        for asset in assets { try Data([0,1]).write(to: asset.url(root: root)) }
        var a = SequenceStrip("Left", source: .asset(movie.id), start: 3, duration: 18)
        a.sourceIn = 8
        var b = try a.split(at: 10)
        b.name = "Right"
        var sound = SequenceStrip("Sound", source: .asset(song.id), start: 2, duration: 24, channel: 4)
        sound.sourceIn = 3
        try sound.trim(to: 7..<17)
        let bg = SequenceStrip("Plate", source: .asset(still.id), start: 4, duration: 14, channel: 2)
        var edit = try SequenceTimeline(width: 640, height: 480, rate: .init(30000, 1001),
            root: .init(name: "Cut", duration: 32, strips: [a, b, sound, bg], markers: [.init(10, "In")]),
            assets: assets)
        edit.timecodeStart = 102
        try test(root, edit)
    }

    func testTrimmedCutsFrameAndAudioPhaseSurviveRelocation() throws {
        try workspace { root, timeline in
            let path = root.appendingPathComponent("launch.otio")
            let fixed = root.appendingPathComponent("fixed.otio")
            try OTIOExchange.write(timeline, mediaRoot: root, to: path)
            try OTIOExchange.write(timeline, mediaRoot: root, to: fixed, paths: .absolute)
            XCTAssertTrue(try String(contentsOf: path, encoding: .utf8).contains("Media/A%20100%25.mov"))
            XCTAssertTrue(try String(contentsOf: fixed, encoding: .utf8).contains("file:///"))
            XCTAssertNoThrow(try OTIOExchange.load(from: fixed))
            XCTAssertThrowsError(try OTIOExchange.write(timeline, mediaRoot: root, to: path))
            let moved = root.appendingPathComponent("Moved")
            try FileManager.default.createDirectory(at: moved, withIntermediateDirectories: true)
            for file in ["launch.otio", "fixed.otio", "Media"] {
                try FileManager.default.moveItem(at: root.appendingPathComponent(file),
                                                to: moved.appendingPathComponent(file))
            }
            let offline = moved.appendingPathComponent("fixed.otio")
            XCTAssertThrowsError(try OTIOExchange.load(from: offline))
            let relink = try OTIOExchange.load(from: offline, mediaRoot: moved.appendingPathComponent("Media"),
                                                relinkByName: true)
            XCTAssertTrue(relink.warnings.contains { $0.contains("filename") })
            for result in [relink, try OTIOExchange.load(from: moved.appendingPathComponent("launch.otio"))] {
                let value = result.timeline
                XCTAssertEqual(value.width, timeline.width)
                XCTAssertEqual(value.height, timeline.height)
                XCTAssertEqual(value.rate, timeline.rate)
                XCTAssertEqual(value.timecodeStart, 102)
                XCTAssertEqual(value.root.duration, 32)
                XCTAssertEqual(value.root.markers, timeline.root.markers)
                XCTAssertEqual(value.root.strips.map(\.name), ["Left","Right","Plate","Sound"])
                XCTAssertEqual(value.root.strips.map(\.channel), [1,1,2,4])
                XCTAssertEqual(value.root.strips.map(\.start), [3,10,4,7])
                XCTAssertEqual(value.root.strips.map(\.duration), [7,11,14,10])
                XCTAssertEqual(value.root.strips.map(\.sourceIn), [15,22,0,3])
                XCTAssertEqual(value.root.strips.last?.trimOffset, 5)
                XCTAssertEqual(value.assets.count, 3)
                XCTAssertEqual(Set(value.assets.map(\.path)), Set(timeline.assets.map(\.path)))
                let history = TransactionHistory(initialSnapshot: .makeDefault())
                XCTAssertTrue(history.commit(command: .setSequenceTimeline(value)).isCommitted)
                _ = try history.undo().get()
                XCTAssertNil(history.currentSnapshot.sequenceTimeline)
                _ = try history.redo().get()
                XCTAssertEqual(history.currentSnapshot.sequenceTimeline, value)
            }
        }
    }

    func testExternalTimecodeAndRejectLossyOrMalformedItems() throws {
        try workspace { root, timeline in
            let url = root.appendingPathComponent("Edit.otio")
            try OTIOExchange.write(timeline, mediaRoot: root, to: url)
            let original = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? Object)
            func change(_ edit: (inout Object) -> Void) throws -> SequenceTimeline {
                var doc = original
                doc["metadata"] = Object()
                var tracks = try XCTUnwrap(doc["tracks"] as? Object)
                var lanes = try XCTUnwrap(tracks["children"] as? [Object])
                var items = try XCTUnwrap(lanes[0]["children"] as? [Object])
                edit(&items[1])
                lanes[0]["children"] = items
                tracks["children"] = lanes
                doc["tracks"] = tracks
                try JSONSerialization.data(withJSONObject: doc).write(to: url)
                return try OTIOExchange.load(from: url).timeline
            }
            XCTAssertEqual(try change { _ in }.rate, timeline.rate)
            let legacy = try change {
                let references = $0.removeValue(forKey: "media_references") as! Object
                $0["OTIO_SCHEMA"] = "Clip.1"
                $0["active_media_reference_key"] = nil
                $0["media_reference"] = references["DEFAULT_MEDIA"]
            }
            XCTAssertEqual(legacy.root.strips.first?.sourceIn, 15)
            XCTAssertThrowsError(try change { $0["OTIO_SCHEMA"] = "Transition.1" })
            XCTAssertThrowsError(try change { $0["enabled"] = false })
            XCTAssertThrowsError(try change { $0["effects"] = [["OTIO_SCHEMA": "LinearTimeWarp.1"]] })
            XCTAssertThrowsError(try change { $0["metadata"] = ["blender": ["strip": ["volume": 0.5]]] })
            for invalid in [0.5, -1, 1e30, true] as [Any] {
                XCTAssertThrowsError(try change {
                    var source = $0["source_range"] as! Object
                    var start = source["start_time"] as! Object
                    start["value"] = invalid
                    source["start_time"] = start
                    $0["source_range"] = source
                })
            }
            for invalid in ["https://example.org/a.mov", "file://server/x.mov", "file:///etc/x.mov",
                            "../x.mov", "Media/absent.mov", "Media/%00.mov", "Media/%2E%2E/absent.mov"] {
                XCTAssertThrowsError(try change {
                    $0["media_references"] = ["DEFAULT_MEDIA": ["OTIO_SCHEMA": "ExternalReference.1",
                                                                   "target_url": invalid]]
                })
            }
            try Data(#"{"OTIO_SCHEMA":"Timeline.1","OTIO_SCHEMA":"Timeline.1"}"#.utf8).write(to: url)
            XCTAssertThrowsError(try OTIOExchange.load(from: url))
        }
    }

    func testParentAuthorizationAndSymlinkRefusal() throws {
        try workspace { root, timeline in
            let fm = FileManager.default
            let sub = root.appendingPathComponent("Edits")
            try fm.createDirectory(at: sub, withIntermediateDirectories: true)
            let url = sub.appendingPathComponent("Cut.otio")
            try OTIOExchange.write(timeline, mediaRoot: root, to: url)
            XCTAssertThrowsError(try OTIOExchange.load(from: url))
            XCTAssertNoThrow(try OTIOExchange.load(from: url, mediaRoot: root))
            let target = root.appendingPathComponent("Media/Blue.png")
            try fm.removeItem(at: target)
            try fm.createSymbolicLink(at: target, withDestinationURL: root.appendingPathComponent("Media/B.wav"))
            XCTAssertThrowsError(try OTIOExchange.load(from: url, mediaRoot: root))
        }
    }

    func testDecimalRateDoesNotDriftToBroadcastRate() throws {
        try workspace { root, original in
            let file = root.appendingPathComponent("Decimal.otio")
            var timeline = original
            timeline.rate = try RationalRate(2997, 125)
            try OTIOExchange.write(timeline, mediaRoot: root, to: file)
            let result = try OTIOExchange.load(from: file)
            XCTAssertEqual(result.timeline.rate, timeline.rate)
            XCTAssertNotEqual(result.timeline.rate, try RationalRate(24000, 1001))
        }
    }

    func testRefusesUnsupportedNativeEditsWithoutOverwritingPreviousFile() throws {
        try workspace { root, timeline in
            let url = root.appendingPathComponent("Cut.otio")
            try OTIOExchange.write(timeline, mediaRoot: root, to: url)
            let data = try Data(contentsOf: url)
            let transforms: [(inout SequenceStrip) -> Void] = [
                { $0.muted = true }, { $0.scale = 1.1 }, { $0.fadeIn = 2 },
                { $0.channel = 2 }, { $0.duration = 9 }, { $0.source = .solid(.one) }
            ]
            for apply in transforms {
                var changed = timeline
                apply(&changed.root.strips[0])
                XCTAssertThrowsError(try OTIOExchange.write(changed, mediaRoot: root, to: url, replace: true))
                XCTAssertEqual(try Data(contentsOf: url), data)
            }
        }
    }
}
