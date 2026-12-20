import Foundation
import PolyCore
import PolyExchange

private func verify(_ timeline: SequenceTimeline) throws {
    guard timeline.rate == (try RationalRate(24000, 1001)), timeline.timecodeStart == 48,
          timeline.root.duration == 21, timeline.root.strips.map(\.channel) == [1,1,2],
          timeline.root.strips.map(\.start) == [2,9,3],
          timeline.root.strips.map(\.duration) == [7,12,18],
          timeline.root.strips.map(\.sourceIn) == [5,12,1],
          timeline.root.markers == [SequenceMarker(8, "Beat")],
          timeline.assets.map(\.kind) == [.movie, .sound] else {
        throw SequenceError("Unexpected OTIO cuts, source ranges, timecode, media or markers.")
    }
}

private func run() throws {
    let args = CommandLine.arguments
    guard args.count == 3 else { throw SequenceError("Use otio <write|move|read> FOLDER.") }
    let root = URL(fileURLWithPath: args[2], isDirectory: true)
    func file(_ name: String) -> URL { root.appendingPathComponent(name + ".otio") }
    switch args[1] {
    case "write":
        let movie = SequenceAsset("Media/Angle 1.mov", kind: .movie)
        let song = SequenceAsset("Media/Warm.wav", kind: .sound)
        var first = SequenceStrip("A", source: .asset(movie.id), start: 2, duration: 19)
        first.sourceIn = 5
        var second = try first.split(at: 9)
        second.name = "B"
        var music = SequenceStrip("Music", source: .asset(song.id), start: 3, duration: 18, channel: 2)
        music.sourceIn = 1
        let rootEdit = SequenceEdit(name: "River", duration: 21, strips: [first, second, music],
                                    markers: [.init(8, "Beat")])
        var timeline = try SequenceTimeline(width: 1920, height: 1080, rate: .init(24000, 1001),
                                            root: rootEdit, assets: [movie, song])
        timeline.timecodeStart = 48
        try OTIOExchange.write(timeline, mediaRoot: root, to: file("portable"))
        try OTIOExchange.write(timeline, mediaRoot: root, to: file("old"), paths: .absolute)
    case "move":
        let portable = try OTIOExchange.load(from: file("portable"))
        try verify(portable.timeline)
        if (try? OTIOExchange.load(from: file("old"))) != nil {
            throw SequenceError("Stale absolute references must fail.")
        }
        let relinked = try OTIOExchange.load(from: file("old"), mediaRoot: root.appendingPathComponent("Media"),
                                              relinkByName: true)
        try verify(relinked.timeline)
        try OTIOExchange.write(relinked.timeline, mediaRoot: root, to: file("local"), paths: .absolute)
    case "blender":
        try verify(OTIOExchange.load(from: file("blender")).timeline)
    case "read":
        try verify(OTIOExchange.load(from: file("independent")).timeline)
    default: throw SequenceError("Unknown OTIO probe action.")
    }
}

do { try run() }
catch { FileHandle.standardError.write(Data((error.localizedDescription + "\n").utf8)); exit(1) }
