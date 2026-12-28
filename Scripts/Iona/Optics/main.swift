import Foundation
import Metal
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal
import simd

let args=CommandLine.arguments
guard (4...5).contains(args.count), args.dropFirst(3).allSatisfy({ $0 == "--save" || $0 == "--test" }) else {
    FileHandle.standardError.write(Data("Usage: opticpass Source.macpoly DestinationFolder [--save] [--test]\n".utf8))
    exit(64)
}
let source=try PackageReader().read(at:URL(fileURLWithPath:args[1])).snapshot
let scene=try refine(source)
let dir=URL(fileURLWithPath:args[2])
if args.contains("--save"){
    let url=dir.appendingPathComponent(dir.lastPathComponent+".macpoly")
    _ = try PackageWriter().write(snapshot:scene,to:url)
    let saved=try PackageReader().read(at:url).snapshot
    try require(saved.semanticHash()==scene.semanticHash() && saved.clips==source.clips,"Reopen mismatch")
    print("PASS reopened",url.path)
}
if args.contains("--test"){
    let evaluator=SceneEvaluator(),tracer=try MetalPathTracer(device:MTLCreateSystemDefaultDevice()!)
    for frame in [24,80] {
        var d=scene
        d.renderSettings.activeCameraID=d.objects.values.first{$0.name==(frame==24 ? "08   Orbit":"04   Eyes")}!.id
        let packet=evaluator.evaluate(snapshot:d,frame:frame,quality:.full,aspectRatio:5/3)
        precondition(!packet.hasBlockingErrors)
        let film=try tracer.renderFrame(packet:packet,width:1000,height:600,settings:.init(samplesPerPixel:64,maxBounces:4,enableDenoiser:true))
        try film.pngData.write(to:dir.appendingPathComponent("probe-\(frame).png"))
        print("Probe",frame,packet.diagnostics.map(\.code))
        fflush(stdout)
    }
}
