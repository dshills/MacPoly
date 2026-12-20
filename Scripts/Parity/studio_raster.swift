// Export the live raster lighting result in scene-linear floats for W07.
import Foundation
import PolyCore
import PolyEvaluation
import PolyStorage
import PolyMetal

let folder = URL(fileURLWithPath:CommandLine.arguments[1],isDirectory:true)
let doc = try PackageReader().read(at:folder.appendingPathComponent("Solstice.macpoly")).snapshot
let packet = SceneEvaluator().evaluate(snapshot:doc,quality:.full,aspectRatio:800.0/560)
let start = ProcessInfo.processInfo.systemUptime
let renderer = try OffscreenRenderer()
let w = 800, h = 560
for i in 0...1 {
    let t = ProcessInfo.processInfo.systemUptime
    let linear = try renderer.renderDiagnosticLinear(packet:packet,width:w,height:h,mode:.none)
    print(i == 0 ? "Cold" : "Warm",ProcessInfo.processInfo.systemUptime - (i == 0 ? start : t))
    if i == 1 {
        var film = FilmTile(width:w,height:h)
        film.setRGBA("ViewLayer.Combined",linear)
        let writer = try EXRFilmWriter(url:folder.appendingPathComponent("Raster.exr"),width:w,height:h,
                                      metadata:doc.filmColor?.metadata ?? [:])
        try writer.append(x:0,y:0,tile:film)
        try writer.finish()
    }
}
let result = try renderer.renderFrame(packet:packet,settings:.init(width:w,height:h,samplesPerPixel:4))
try result.pngData.write(to:folder.appendingPathComponent("Raster.png"))
