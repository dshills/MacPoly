// Native editorial exercise. Run from the root with a folder of milestone renders.
import Foundation
import PolyCore
import PolyJobs
import PolyMetal

@main enum Showcase {
    static func main() async throws {
        let root = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
        let destination = URL(fileURLWithPath:CommandLine.arguments[2],isDirectory:true)
        let editURL = root.appendingPathComponent("P16-Showcase.mpsequence")
        let rate = try RationalRate(24)
        let sources: [(String,Int)] = [
            ("P16-Slate.png",0), ("P15-Matinee.mp4",6), ("P05-SideA.png",0), ("P07-Daybreak.png",0),
            ("P08-Hazel.mp4",14), ("P06-AutumnIsland.png",0), ("P14-Summit.mp4",5), ("P12-Regatta.mp4",8),
            ("P09-Medusa.mp4",61), ("P11-Drift.mov",4), ("P13-Signal.mp4",57), ("P04-orrery.mp4",24),
            ("P04-Kyoto.png",0), ("P10-Dayroom.png",0), ("P10-Solstice.png",0), ("P15-Matinee.png",0)
        ]
        let beat = 36, count = beat*sources.count
        var assets = [SequenceAsset](), cuts = [SequenceStrip](), cues = [SequenceMarker]()
        for (i,(name,offset)) in sources.enumerated() {
            let still = name.hasSuffix(".png")
            let asset = SequenceAsset(name,kind:still ? .still:.movie,rate:rate)
            let label = String(name.split(separator:".")[0].dropFirst(4))
            var cut = SequenceStrip(label,source:.asset(asset.id),start:i*beat,duration:beat)
            cut.sourceIn = offset
            cut.framing = .fill
            if still {
                let zoomIn = [0,3,5,12,14].contains(i)
                cut.curves["scale"] = [.init(0,zoomIn ? 1.012:1.084),.init(beat-1,zoomIn ? 1.084:1.012)]
            }
            if i == 0 { cut.fadeIn = 5 }
            if i+1 == sources.count { cut.fadeOut = 9 }
            cues.append(.init(cut.start,label))
            cuts.append(cut)
            assets.append(asset)
        }
        let sound = SequenceAsset("P16-Score.wav",kind:.sound)
        assets.append(sound)
        cuts.append(.init("Score",source:.asset(sound.id),start:0,duration:count,channel:2))
        var edit = SequenceTimeline(width:1280,height:800,rate:rate,
            root:.init(name:"MacPoly",duration:count,strips:cuts,markers:cues),assets:assets)
        edit.formatVersion = 2
        try edit.encoded().write(to:editURL,options:.withoutOverwriting)
        var saved = try SequenceTimeline.load(editURL)
        guard saved == edit else { throw CocoaError(.fileReadCorruptFile) }
        // Verify that a different source-in point stays inside just one shot.
        saved.root.strips[6].sourceIn += 24
        let first = try SequenceRenderer(timeline:edit,root:root)
        let second = try SequenceRenderer(timeline:saved,root:root)
        for frame in [6*beat-1,6*beat,7*beat-1,7*beat] {
            let before = try await first.frame(frame)
            let after = try await second.frame(frame)
            guard (before != after) == (6*beat..<7*beat).contains(frame) else { throw CocoaError(.fileReadCorruptFile) }
        }
        let result = try await SequenceExporter.export(edit,root:root,directory:destination) { frame, _ in
            if frame.isMultiple(of:beat) { FileHandle.standardError.write(Data("Rendered \(frame)\n".utf8)) }
        }
        guard result.frames == count, result.samples == count*2000 else { throw CocoaError(.fileWriteUnknown) }
        print(result.movie.path,result.frames,result.samples,result.uniqueRenders,result.elapsed)
    }
}
