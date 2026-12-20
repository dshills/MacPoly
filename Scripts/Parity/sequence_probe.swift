import Foundation
import PolyCore
import PolyJobs
import PolyMetal

@main enum SequenceProbe {
    static func main() async throws {
        let args = CommandLine.arguments
        guard args.count == 3, let numerator = Int(args[2]) else { throw SequenceError("Expected fixture root and rate.") }
        let rate = try RationalRate(numerator,1001)
        let frames = Int(ceil(600*rate.value)) + 2
        let root = URL(fileURLWithPath: args[1], isDirectory:true)
        let sound = SequenceAsset("sync.wav",kind:.sound)
        let source = SequenceAsset("offline.png",kind:.still)
        let width = 32
        let image = (0..<(width*width)).map { i in
            SIMD4<Float>(i.isMultiple(of:2) ? 1 : 0.12,0.01,0.01,1)
        }
        let red = SequenceMedia.film(width:width,height:width,pixels:image)
        try CompositeIO.write(red,to:root.appendingPathComponent("red.png"))
        let sub = SequenceEdit(name:"Nested",duration:100,strips:[
            .init("Plate",source:.asset(source.id),start:0,duration:50),
            .init("Green",source:.solid(SIMD4(0,1,0,1)),start:50,duration:50)])
        var layer = SequenceStrip("Twice",source:.nested(sub.id),start:0,duration:50,channel:2)
        layer.speed = try RationalRate(2)
        try layer.trim(to:10..<50)
        let right = try layer.split(at:30)
        var edit = SequenceEdit(name:"Ten minute sync",duration:frames+2,strips:[
            .init("Blue",source:.solid(SIMD4(0,0,1,1)),start:0,duration:frames+2),layer,right],
            markers:[.init(25,"Green"),.init(82,"After ripple")])
        try edit.rippleDelete(52..<54)
        var audio = SequenceStrip("Pulse",source:.asset(sound.id),start:0,duration:frames,channel:3)
        audio.speed = try RationalRate(1,2)
        let audioTail = try audio.split(at:frames/2)
        edit.strips += [audio,audioTail]
        var timeline = SequenceTimeline(width:width,height:width,rate:rate,root:edit,assets:[sound,source],nested:[sub])
        try timeline.relink(source.id,to:"red.png")
        let path = root.appendingPathComponent("test.mpsequence")
        try timeline.encoded().write(to:path)
        let restored = try SequenceTimeline.load(path)
        guard restored == timeline, restored.root.markers.last?.frame == 80 else { throw SequenceError("Broken edit reload.") }
        let proxy = try SequenceProxy(directory:root.appendingPathComponent("proxies"))
        let low = try await SequenceRenderer(timeline:restored,root:root,preview:proxy).frame(12)
        let full = try await SequenceRenderer(timeline:restored,root:root).frame(12)
        guard low != full else { throw SequenceError("Proxy substitution did not occur.") }
        let result = try await SequenceExporter.export(restored,root:root,directory:root.appendingPathComponent("final"))
        print("Frames",result.frames,"samples",result.samples,"unique",result.uniqueRenders,"seconds",result.elapsed)
    }
}
